// x-client-transaction-id for iOS 5/6, computed natively.
//
// 7.29.1 runs X's public generator script in a WKWebView. iOS 6 has no
// WKWebView and its UIWebView cannot run that script, so this file computes
// the same value directly, following the XClientTransaction algorithm
// (see HeaderRuntime/XClientTransaction-LICENSE.txt):
//   key        = <meta name="twitter-site-verification"> on https://x.com/
//   indices    = the four `x[N],16)` byte indices in the public generator
//   frames     = the four loading-x-anim SVGs on the same page
//   suffix     = "obfiowerehiring" + animation key
// Only public pages enter this file; account cookies never do.
#include <CommonCrypto/CommonDigest.h>
#include "../Compat/HeaderAnimation.h"

static NSString *T5HeaderCapture(NSString *text, NSString *pattern, NSUInteger group) {
    NSTextCheckingResult *m = T5HeaderMatches(text, pattern).firstObject;
    return m && group < m.numberOfRanges && [m rangeAtIndex:group].location != NSNotFound
               ? [text substringWithRange:[m rangeAtIndex:group]]
               : nil;
}

static NSData *T5Base64Decode(NSString *text) {
    static const char *alphabet =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    NSMutableData *out = [NSMutableData data];
    uint32_t buffer = 0;
    int bits = 0;
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == '=') break;
        const char *at = c < 128 ? strchr(alphabet, (char)c) : NULL;
        if (!at || !c) return nil;
        buffer = (buffer << 6) | (uint32_t)(at - alphabet);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            uint8_t byte = (uint8_t)(buffer >> bits);
            [out appendBytes:&byte length:1];
        }
    }
    return out;
}

static const double T5HeaderEpoch = 1682924400;
static pthread_mutex_t T5HeaderLock = PTHREAD_MUTEX_INITIALIZER;
static NSDictionary *T5HeaderMaterial; // key (NSData), suffix, created_at
static BOOL T5HeaderRunning;
static NSTimeInterval T5HeaderLastAttempt;
static NSString *const T5HeaderUA =
    @"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36";

static NSString *T5Base64Encode(NSData *data) {
    static const char *alphabet =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const uint8_t *b = data.bytes;
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < data.length; i += 3) {
        uint32_t v = (uint32_t)b[i] << 16;
        NSUInteger n = data.length - i;
        if (n > 1) v |= (uint32_t)b[i + 1] << 8;
        if (n > 2) v |= b[i + 2];
        [out appendFormat:@"%c%c", alphabet[(v >> 18) & 63], alphabet[(v >> 12) & 63]];
        if (n > 1) [out appendFormat:@"%c", alphabet[(v >> 6) & 63]];
        if (n > 2) [out appendFormat:@"%c", alphabet[v & 63]];
    }
    return out; // unpadded, like the web client
}

static BOOL T5HeaderAssetURL(NSURL *url) {
    return [url.scheme isEqual:@"https"] && [url.host isEqual:@"abs.twimg.com"] &&
           [url.path hasPrefix:@"/x-web/x-web/"] && [url.path hasSuffix:@".js"] && !url.query;
}
static NSString *T5HeaderFetch(NSURL *url) {
    if (!url) return nil;
    NSMutableURLRequest *request =
        [NSMutableURLRequest requestWithURL:url
                                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                            timeoutInterval:25];
    request.HTTPShouldHandleCookies = NO;
    [request setValue:T5HeaderUA forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
    [request setValue:[url.host isEqual:@"x.com"] ? @"text/html" : @"*/*"
        forHTTPHeaderField:@"Accept"];
    NSHTTPURLResponse *response = nil;
    NSError *error = nil;
    NSData *data = [NSURLConnection sendSynchronousRequest:request
                                         returningResponse:&response
                                                     error:&error];
    if (error || response.statusCode != 200 || !data.length || data.length > 4 * 1024 * 1024)
        return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

#pragma mark bootstrap

static NSString *T5HeaderCachePath(void) {
    return
        [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
            stringByAppendingPathComponent:@"TE5HeaderGenerator.plist"];
}

// The generator's byte indices; the asset walk is slow, so keep the
// generator URL and indices for a day.
static NSArray *T5HeaderIndices(NSString *html) {
    NSDictionary *cache = [NSDictionary dictionaryWithContentsOfFile:T5HeaderCachePath()];
    NSString *entry = T5HeaderCapture(
        html, @"https://abs\\.twimg\\.com/x-web/x-web/entry-client-[A-Za-z0-9_-]+\\.js", 0);
    if ([cache[@"entry"] isEqual:entry] && [cache[@"indices"] isKindOfClass:NSArray.class] &&
        [cache[@"indices"] count] >= 2 &&
        NSDate.date.timeIntervalSince1970 - [cache[@"created_at"] doubleValue] < 86400)
        return cache[@"indices"];
    NSURL *entryURL = entry ? [NSURL URLWithString:entry] : nil;
    if (!T5HeaderAssetURL(entryURL)) return nil;
    NSString *entrySource = T5HeaderFetch(entryURL);
    NSMutableOrderedSet *paths = [NSMutableOrderedSet orderedSet];
    for (NSTextCheckingResult *m in T5HeaderMatches(entrySource,
                                                    @"((?:\\./)?assets/[A-Za-z0-9_-]+\\.js)"))
        [paths addObject:[entrySource substringWithRange:[m rangeAtIndex:1]]];
    Log([NSString stringWithFormat:@"legacy5 header entry=%d source=%lu assets=%lu",
                                   entryURL != nil, (unsigned long)entrySource.length,
                                   (unsigned long)paths.count]);
    if (!paths.count || paths.count > 80) return nil;
    for (NSString *path in paths) {
        NSURL *url = [[NSURL URLWithString:path relativeToURL:entryURL] absoluteURL];
        if (!T5HeaderAssetURL(url)) continue;
        NSString *transport = T5HeaderFetch(url);
        NSRange header = [transport rangeOfString:@"x-client-transaction-id"];
        if (header.location == NSNotFound) continue;
        NSURL *generator = nil;
        for (NSTextCheckingResult *m in T5HeaderMatches(
                 transport,
                 @"import\\(([\"'`])([^\"'`]+\\.js)\\1\\)\\.then\\(.{0,100}?\\.default\\(\\)\\)")) {
            if (m.range.location >= header.location) break;
            NSURL *candidate =
                [[NSURL URLWithString:[transport substringWithRange:[m rangeAtIndex:2]]
                        relativeToURL:url] absoluteURL];
            if (T5HeaderAssetURL(candidate)) generator = candidate;
        }
        if (!generator) continue;
        NSString *script = T5HeaderFetch(generator);
        Log([NSString stringWithFormat:@"legacy5 header transport=%lu generator=%@ script=%lu",
                                       (unsigned long)transport.length, generator.lastPathComponent,
                                       (unsigned long)script.length]);
        NSArray *indices = T5GeneratorIndices(script);
        if (!indices) continue;
        [@{
            @"entry" : entry,
            @"indices" : indices,
            @"created_at" : @(NSDate.date.timeIntervalSince1970)
        } writeToFile:T5HeaderCachePath()
            atomically:YES];
        return indices;
    }
    return nil;
}
static NSDictionary *T5HeaderBuildMaterial(void) {
    NSString *html = T5HeaderFetch([NSURL URLWithString:@"https://x.com/"]);
    NSString *meta =
        T5HeaderCapture(html, @"<meta\\b[^>]*name=[\"']twitter-site-verification[\"'][^>]*>", 0);
    NSString *key = T5HeaderCapture(meta, @"content=[\"']([^\"']+)[\"']", 1);
    NSData *keyBytes = key ? T5Base64Decode(key) : nil;
    NSArray *frames =
        T5HeaderMatches(html, @"<svg\\b[^>]*id=[\"']loading-x-anim-[0-9]+[\"'][\\s\\S]*?</svg>");
    if (keyBytes.length < 16 || keyBytes.length > 128 || frames.count != 4) {
        Log(@"legacy5 header: public page metadata unavailable");
        return nil;
    }
    NSArray *indices = T5HeaderIndices(html);
    if (!indices) {
        Log(@"legacy5 header: generator indices unavailable");
        return nil;
    }
    NSMutableArray *svgs = [NSMutableArray array];
    for (NSTextCheckingResult *m in frames)
        [svgs addObject:[html substringWithRange:m.range]];
    NSString *suffix = T5HeaderSuffix(keyBytes, svgs, indices);
    if (!suffix.length) {
        Log(@"legacy5 header: animation key unavailable");
        return nil;
    }
    if ([NSFileManager.defaultManager
            fileExistsAtPath:
                @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.trace"]) {
        [html writeToFile:[NSHomeDirectory()
                              stringByAppendingPathComponent:@"Documents/te5_home.html"]
               atomically:YES
                 encoding:NSUTF8StringEncoding
                    error:NULL];
        Log([NSString stringWithFormat:@"legacy5 header indices=%@ suffix=%@",
                                       [indices componentsJoinedByString:@","], suffix]);
    }
    return @{
        @"key" : keyBytes,
        @"suffix" : suffix,
        @"created_at" : @(NSDate.date.timeIntervalSince1970)
    };
}
static void T5HeaderStart(void) {
    pthread_mutex_lock(&T5HeaderLock);
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    BOOL fresh = T5HeaderMaterial && now - [T5HeaderMaterial[@"created_at"] doubleValue] < 1800;
    if (T5HeaderRunning || fresh || now - T5HeaderLastAttempt < 30) {
        pthread_mutex_unlock(&T5HeaderLock);
        return;
    }
    T5HeaderRunning = YES;
    T5HeaderLastAttempt = now;
    pthread_mutex_unlock(&T5HeaderLock);
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSDictionary *material = T5HeaderBuildMaterial();
            pthread_mutex_lock(&T5HeaderLock);
            if (material) T5HeaderMaterial = material;
            T5HeaderRunning = NO;
            pthread_mutex_unlock(&T5HeaderLock);
            if (material) Log(@"legacy5 header ready");
        }
    });
}
// Waits up to `wait` seconds for the material (call off the main thread).
static NSDictionary *T5HeaderCurrent(NSTimeInterval wait) {
    T5HeaderStart();
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:wait];
    while (1) {
        pthread_mutex_lock(&T5HeaderLock);
        NSDictionary *material = T5HeaderMaterial;
        BOOL running = T5HeaderRunning;
        pthread_mutex_unlock(&T5HeaderLock);
        if (material &&
            NSDate.date.timeIntervalSince1970 - [material[@"created_at"] doubleValue] < 3600)
            return material;
        if (!running || [limit timeIntervalSinceNow] <= 0) return nil;
        usleep(100000);
    }
}
static NSString *T5ClientHeader(NSDictionary *material, NSString *method, NSString *path) {
    NSData *key = material[@"key"];
    NSString *suffix = material[@"suffix"];
    if (!key.length || !suffix.length || !path.length) return nil;
    uint32_t time = (uint32_t)floor(NSDate.date.timeIntervalSince1970 - T5HeaderEpoch);
    NSString *input = [NSString
        stringWithFormat:@"%@!%@!%u%@", method.uppercaseString ?: @"GET", path, time, suffix];
    NSData *plain = [input dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(plain.bytes, (CC_LONG)plain.length, digest);
    NSMutableData *payload = [NSMutableData dataWithData:key];
    uint8_t clock[4] = {(uint8_t)time, (uint8_t)(time >> 8), (uint8_t)(time >> 16),
                        (uint8_t)(time >> 24)};
    [payload appendBytes:clock length:4];
    [payload appendBytes:digest length:16];
    uint8_t extra = 3;
    [payload appendBytes:&extra length:1];
    uint8_t random = (uint8_t)arc4random_uniform(256);
    NSMutableData *wire = [NSMutableData dataWithLength:payload.length + 1];
    uint8_t *out = wire.mutableBytes;
    const uint8_t *in = payload.bytes;
    out[0] = random;
    for (NSUInteger i = 0; i < payload.length; i++)
        out[i + 1] = in[i] ^ random;
    return T5Base64Encode(wire);
}

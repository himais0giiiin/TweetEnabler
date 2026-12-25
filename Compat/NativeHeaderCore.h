#include <CommonCrypto/CommonDigest.h>
#include <math.h>
#include <string.h>
// Standard public-client header format. Account cookies/keys never enter this
// generator. The bootstrap supplies only public key bytes and a public suffix.
// Block, mute, follow and list reads that X answers only with a signed client header.
static NSArray *TEAccountListPaths(void) {
    return @[
        @"/1.1/blocks/list.json", @"/1.1/blocks/ids.json", @"/1.1/mutes/users/list.json",
        @"/1.1/mutes/users/ids.json", @"/1.1/friends/list.json", @"/1.1/followers/list.json",
        @"/1.1/lists/ownerships.json", @"/1.1/lists/memberships.json",
        @"/1.1/lists/subscriptions.json"
    ];
}
static const NSTimeInterval TEHeaderEpoch = 1682924400;
static pthread_mutex_t TEHeaderLock = PTHREAD_MUTEX_INITIALIZER;
static NSDictionary *TEHeaderMaterial;
static NSString *const TEHeaderReadyNotification = @"TECompatPublicHeaderReady";
static NSData *TEDecodeBase64(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length > 2048) return nil;
    NSMutableString *padded = [value mutableCopy];
    while (padded.length % 4)
        [padded appendString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:padded options:0];
}
static NSDictionary *TEValidateHeaderMaterial(NSDictionary *fixture, NSTimeInterval now) {
    if (![fixture isKindOfClass:NSDictionary.class] || ![fixture[@"method"] isEqual:@"GET"] ||
        ![fixture[@"path"] isEqual:@"/1.1/account/settings.json"])
        return nil;
    NSData *key = TEDecodeBase64(fixture[@"key"]), *encoded = TEDecodeBase64(fixture[@"header"]);
    NSString *input = fixture[@"hash_input"];
    if (key.length < 16 || key.length > 128 || encoded.length != key.length + 22 ||
        ![input isKindOfClass:NSString.class])
        return nil;
    const uint8_t *wire = encoded.bytes;
    NSMutableData *payload = [NSMutableData dataWithLength:encoded.length - 1];
    uint8_t *bytes = payload.mutableBytes;
    for (NSUInteger i = 0; i < payload.length; i++)
        bytes[i] = wire[i + 1] ^ wire[0];
    if (memcmp(bytes, key.bytes, key.length) != 0) return nil;
    NSUInteger at = key.length;
    uint32_t time = (uint32_t)bytes[at] | ((uint32_t)bytes[at + 1] << 8) |
                    ((uint32_t)bytes[at + 2] << 16) | ((uint32_t)bytes[at + 3] << 24);
    if (fabs((double)time + TEHeaderEpoch - now) > 300) return nil;
    NSString *prefix = [NSString stringWithFormat:@"GET!/1.1/account/settings.json!%u", time];
    if (![input hasPrefix:prefix]) return nil;
    NSString *suffix = [input substringFromIndex:prefix.length];
    if (!suffix.length || suffix.length > 1024) return nil;
    NSData *plain = [input dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(plain.bytes, (CC_LONG)plain.length, digest);
    if (memcmp(digest, bytes + at + 4, 16) != 0) return nil;
    return @{
        @"key" : key,
        @"suffix" : suffix,
        @"extra" : @(bytes[payload.length - 1]),
        @"created_at" : @(now)
    };
}
static NSString *TEGenerateClientHeader(NSDictionary *material, NSString *method, NSString *path,
                                        uint32_t time, uint8_t random) {
    NSData *key = material[@"key"];
    NSString *suffix = material[@"suffix"];
    if (![key isKindOfClass:NSData.class] || key.length < 16 || key.length > 128 ||
        ![suffix isKindOfClass:NSString.class] || !method.length || !path.length)
        return nil;
    NSString *input =
        [NSString stringWithFormat:@"%@!%@!%u%@", method.uppercaseString, path, time, suffix];
    NSData *plain = [input dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(plain.bytes, (CC_LONG)plain.length, digest);
    NSMutableData *payload = [NSMutableData dataWithData:key];
    uint8_t clock[4] = {(uint8_t)time, (uint8_t)(time >> 8), (uint8_t)(time >> 16),
                        (uint8_t)(time >> 24)};
    [payload appendBytes:clock length:4];
    [payload appendBytes:digest length:16];
    uint8_t extra = [material[@"extra"] unsignedCharValue];
    [payload appendBytes:&extra length:1];
    NSMutableData *wire = [NSMutableData dataWithLength:payload.length + 1];
    uint8_t *out = wire.mutableBytes;
    const uint8_t *in = payload.bytes;
    out[0] = random;
    for (NSUInteger i = 0; i < payload.length; i++)
        out[i + 1] = in[i] ^ random;
    return [[wire base64EncodedStringWithOptions:0] stringByReplacingOccurrencesOfString:@"="
                                                                              withString:@""];
}
static BOOL TEClientHeaderReady(void) {
    pthread_mutex_lock(&TEHeaderLock);
    NSDictionary *material = TEHeaderMaterial;
    pthread_mutex_unlock(&TEHeaderLock);
    NSTimeInterval age = NSDate.date.timeIntervalSince1970 - [material[@"created_at"] doubleValue];
    return material && age >= 0 && age < 3600;
}
static NSString *TEAutomaticClientHeader(NSURLRequest *request) {
    pthread_mutex_lock(&TEHeaderLock);
    NSDictionary *material = TEHeaderMaterial;
    pthread_mutex_unlock(&TEHeaderLock);
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (!material || now < [material[@"created_at"] doubleValue] ||
        now - [material[@"created_at"] doubleValue] >= 3600 || now < TEHeaderEpoch)
        return nil;
    NSString *path = [NSURLComponents componentsWithURL:request.URL resolvingAgainstBaseURL:NO]
                         .percentEncodedPath;
    return TEGenerateClientHeader(material, request.HTTPMethod ?: @"GET", path,
                                  (uint32_t)floor(now - TEHeaderEpoch),
                                  (uint8_t)arc4random_uniform(256));
}
static void TEInstallHeaderMaterial(NSDictionary *material) {
    pthread_mutex_lock(&TEHeaderLock);
    TEHeaderMaterial = [material copy];
    pthread_mutex_unlock(&TEHeaderLock);
}
static NSMutableURLRequest *TESignedAccountAPIRequest(NSURLRequest *source) {
    if (![source.URL.scheme.lowercaseString isEqual:@"https"] ||
        ![source.URL.host.lowercaseString isEqual:@"x.com"])
        return nil;
    NSURLComponents *url = [NSURLComponents componentsWithURL:source.URL
                                      resolvingAgainstBaseURL:NO];
    NSString *path = url.path;
    if ([path hasPrefix:@"/i/api/"]) path = [path substringFromIndex:6];
    NSString *method = @{
        @"/1.1/account/settings.json" : @"GET",
        @"/1.1/account/update_profile.json" : @"POST",
        @"/1.1/saved_searches/list.json" : @"GET"
    }[path];
    BOOL fixed = [source.HTTPMethod isEqual:method],
         accountList = [source.HTTPMethod isEqual:@"GET"] && [TEAccountListPaths() containsObject:path];
    if (!fixed && !accountList && !TEUseWebRESTContract(path, source.HTTPMethod)) return nil;
    url.host = @"api.x.com";
    url.path = path;
    if (!url.URL) return nil;
    NSMutableURLRequest *out = [source mutableCopy];
    out.URL = url.URL;
    NSString *header = TEAutomaticClientHeader(out);
    if (!header) return nil;
    [out setValue:nil forHTTPHeaderField:@"Host"];
    [out setValue:header forHTTPHeaderField:@"x-client-transaction-id"];
    return out;
}

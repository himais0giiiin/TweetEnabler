#import <CFNetwork/CFNetwork.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import "HeaderAnimation.h"
// The WebView below loads about 2 MB of script, starts a WebContent process
// and takes 10-20 seconds. It is only needed to confirm that X has not
// changed the algorithm: once its result equals the native one for a
// generator script, later starts with that script are computed natively.
static NSString *const TEHeaderRuntimePath =
    @"/Library/Application Support/TweetEnabler/HeaderRuntime";
typedef struct {
    __unsafe_unretained NSMutableData *data;
    BOOL done;
    BOOL failed;
} TEHTTP11FetchState;
static void TEHTTP11StreamCallback(CFReadStreamRef stream, CFStreamEventType type,
                                   void *clientCallBackInfo) {
    TEHTTP11FetchState *state = (TEHTTP11FetchState *)clientCallBackInfo;
    if (type == kCFStreamEventHasBytesAvailable) {
        UInt8 chunk[16384];
        CFIndex n = CFReadStreamRead(stream, chunk, sizeof(chunk));
        if (n > 0) {
            if (state->data.length + (NSUInteger)n > 4 * 1024 * 1024) {
                state->failed = YES;
                state->done = YES;
            } else {
                [state->data appendBytes:chunk length:(NSUInteger)n];
            }
        } else if (n == 0) {
            state->done = YES;
        } else {
            state->failed = YES;
            state->done = YES;
        }
    } else if (type == kCFStreamEventEndEncountered) {
        state->done = YES;
    } else if (type == kCFStreamEventErrorOccurred) {
        state->failed = YES;
        state->done = YES;
    }
}
static NSString *TEFetchPublicHTTP11(NSURL *url) {
    CFHTTPMessageRef msg = CFHTTPMessageCreateRequest(kCFAllocatorDefault, CFSTR("GET"),
                                                      (__bridge CFURLRef)url, kCFHTTPVersion1_1);
    if (!msg) return nil;
    // CFHTTPReadStream does not auto-decompress gzip; request identity encoding.
    CFHTTPMessageSetHeaderFieldValue(msg, CFSTR("Accept-Encoding"), CFSTR("identity"));
    CFHTTPMessageSetHeaderFieldValue(
        msg, CFSTR("Accept"), [url.host isEqual:@"x.com"] ? CFSTR("text/html") : CFSTR("*/*"));
    CFHTTPMessageSetHeaderFieldValue(
        msg, CFSTR("User-Agent"),
        CFSTR("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) "
              "Chrome/130.0.0.0 Safari/537.36"));
    CFHTTPMessageSetHeaderFieldValue(msg, CFSTR("Connection"), CFSTR("close"));
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CFReadStreamRef stream = CFReadStreamCreateForHTTPRequest(kCFAllocatorDefault, msg);
    CFRelease(msg);
    if (!stream) return nil;
    CFReadStreamSetProperty(stream, kCFStreamPropertyHTTPShouldAutoredirect, kCFBooleanFalse);
    CFReadStreamSetProperty(stream, kCFStreamPropertyHTTPAttemptPersistentConnection,
                            kCFBooleanFalse);
#pragma clang diagnostic pop
    NSMutableData *buffer = [NSMutableData data];
    TEHTTP11FetchState state = {buffer, NO, NO};
    CFStreamClientContext ctx = {0, &state, NULL, NULL, NULL};
    CFOptionFlags events = kCFStreamEventHasBytesAvailable | kCFStreamEventEndEncountered |
                           kCFStreamEventErrorOccurred;
    CFRunLoopRef rl = CFRunLoopGetCurrent();
    CFStringRef mode = CFSTR("TEPublicHTTP11FetchMode");
    CFReadStreamSetClient(stream, events, TEHTTP11StreamCallback, &ctx);
    CFReadStreamScheduleWithRunLoop(stream, rl, mode);
    NSData *resultData = nil;
    if (CFReadStreamOpen(stream)) {
        NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 25.0;
        while (!state.done) {
            NSTimeInterval remaining = deadline - NSProcessInfo.processInfo.systemUptime;
            if (remaining <= 0) {
                state.failed = YES;
                break;
            }
            CFRunLoopRunInMode(mode, remaining, true);
        }
        if (!state.failed && state.done && buffer.length > 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            CFHTTPMessageRef resp = (CFHTTPMessageRef)CFReadStreamCopyProperty(
                stream, kCFStreamPropertyHTTPResponseHeader);
#pragma clang diagnostic pop
            if (resp) {
                CFIndex status = CFHTTPMessageGetResponseStatusCode(resp);
                CFStringRef enc =
                    CFHTTPMessageCopyHeaderFieldValue(resp, CFSTR("Content-Encoding"));
                BOOL encodingOK = (!enc || CFStringCompare(enc, CFSTR("identity"),
                                                           kCFCompareCaseInsensitive) ==
                                               kCFCompareEqualTo);
                if (status == 200 && encodingOK) resultData = buffer;
                if (enc) CFRelease(enc);
                CFRelease(resp);
            }
        }
    }
    CFReadStreamSetClient(stream, kCFStreamEventNone, NULL, NULL);
    CFReadStreamUnscheduleFromRunLoop(stream, rl, mode);
    CFReadStreamClose(stream);
    CFRelease(stream);
    return resultData ? [[NSString alloc] initWithData:resultData encoding:NSUTF8StringEncoding]
                      : nil;
}
@interface TECompatPublicHeaderBroker : NSObject <WKScriptMessageHandler, WKNavigationDelegate>
@property (nonatomic, strong) NSURLSession *publicSession;
@property (nonatomic, strong) WKWebView *renderer;
@property (nonatomic, copy) NSString *publicKey;
@property (nonatomic, copy) NSString *cachePath, *generatorPath;
@property (nonatomic, strong) NSDictionary *candidate; // entry, generator, indices, suffix
@property (nonatomic, assign) BOOL running;
@property (nonatomic, assign) NSUInteger generation;
@property (nonatomic, assign) NSTimeInterval lastAttempt;
- (void)start;
@end
@implementation TECompatPublicHeaderBroker
- (instancetype)init {
    if ((self = [super init])) {
        if (kCFCoreFoundationVersionNumber > 1299.0) {
            NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
            cfg.HTTPCookieStorage = nil;
            cfg.HTTPShouldSetCookies = NO;
            cfg.HTTPAdditionalHeaders = @{};
            cfg.timeoutIntervalForRequest = 20;
            cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
            NSOperationQueue *queue = [NSOperationQueue new];
            queue.maxConcurrentOperationCount = 4;
            self.publicSession = [NSURLSession sessionWithConfiguration:cfg
                                                               delegate:nil
                                                          delegateQueue:queue];
        }
        NSString *caches =
            NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)
                .firstObject;
        self.cachePath = [caches stringByAppendingPathComponent:@"TEPublicHeaderMaterial.plist"];
        self.generatorPath =
            [caches stringByAppendingPathComponent:@"TEPublicHeaderGenerator.plist"];
        NSDictionary *cache = self.cachePath.length
                                  ? [NSDictionary dictionaryWithContentsOfFile:self.cachePath]
                                  : nil;
        if ([cache[@"key"] isKindOfClass:NSData.class] && [cache[@"key"] length] >= 16 &&
            [cache[@"key"] length] <= 128 && [cache[@"suffix"] isKindOfClass:NSString.class] &&
            [cache[@"suffix"] length] > 0 && [cache[@"suffix"] length] <= 1024 &&
            [cache[@"extra"] isKindOfClass:NSNumber.class] &&
            [cache[@"created_at"] isKindOfClass:NSNumber.class]) {
            NSTimeInterval age =
                NSDate.date.timeIntervalSince1970 - [cache[@"created_at"] doubleValue];
            if (age >= 0 && age < 3600) {
                TEInstallHeaderMaterial(cache);
                Log(@"native-header public cache restored");
                dispatch_after(
                    dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(1, 1800 - age) * NSEC_PER_SEC)),
                    dispatch_get_main_queue(), ^{
                        [self start];
                    });
            }
        }
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(becameActive:)
                                                     name:UIApplicationDidBecomeActiveNotification
                                                   object:nil];
    }
    return self;
}
- (void)becameActive:(NSNotification *)notification {
    [self start];
}
- (NSString *)fetch:(NSURL *)url {
    if (!([url.absoluteString isEqual:@"https://x.com/"] || TESafePublicAssetURL(url))) return nil;
    // iOS 9 CFNetwork's SHTTP2Stream aborts on HTTP/2 103 Early Hints from x.com.
    // Force HTTP/1.1 via CFHTTPStream on iOS 9.x so ALPN never negotiates h2.
    if (kCFCoreFoundationVersionNumber <= 1299.0) return TEFetchPublicHTTP11(url);
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPShouldHandleCookies = NO;
    [request setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
    [NSURLProtocol setProperty:@YES forKey:AppliedKey inRequest:request];
    [request setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [request setValue:[url.host isEqual:@"x.com"] ? @"text/html" : @"*/*"
        forHTTPHeaderField:@"Accept"];
    [request setValue:
                 @"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"
        forHTTPHeaderField:@"User-Agent"];
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    NSURLSessionDataTask *task = [self.publicSession
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
              NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
                                     ? [(NSHTTPURLResponse *)response statusCode]
                                     : 0;
              if (!error && status == 200 && data.length && data.length <= 4 * 1024 * 1024)
                  result[@"data"] = data;
              dispatch_semaphore_signal(semaphore);
          }];
    [task resume];
    if (dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, 25 * NSEC_PER_SEC)) !=
        0) {
        [task cancel];
        return nil;
    }
    NSData *data = result[@"data"];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}
- (void)finishFailure:(NSString *)reason {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishFailure:reason];
        });
        return;
    }
    if (!self.running) return;
    self.running = NO;
    NSString *safe = [(reason ?: @"unknown") stringByReplacingOccurrencesOfString:@"\n"
                                                                       withString:@" "];
    NSRegularExpression *opaque =
        [NSRegularExpression regularExpressionWithPattern:@"[A-Za-z0-9+/=_-]{32,}"
                                                  options:0
                                                    error:NULL];
    safe = [opaque stringByReplacingMatchesInString:safe
                                            options:0
                                              range:NSMakeRange(0, safe.length)
                                       withTemplate:@"<public-value>"];
    if (safe.length > 180) safe = [safe substringToIndex:180];
    Log([@"native-header bootstrap failed: " stringByAppendingString:safe ?: @"unknown"]);
    [self.renderer stopLoading];
    [self.renderer.configuration.userContentController
        removeScriptMessageHandlerForName:@"teHeaderBootstrap"];
    [self.renderer removeFromSuperview];
    self.renderer = nil;
    self.running = NO;
}
- (void)renderWithKey:(NSString *)key
               frames:(NSArray *)frames
               source:(NSString *)source
           generation:(NSUInteger)generation {
    if (self.generation != generation) return;
    NSMutableString *html = [NSMutableString
        stringWithFormat:
            @"<!doctype html><html><head><meta name=\"twitter-site-verification\" content=\"%@\"><style>body{margin:0;background:transparent}</style></head><body>%@",
            key, [frames componentsJoinedByString:@""]];
    for (NSString *file in
         @[ @"core-shim.js", @"sha256.js", @"web-animations.js", @"regenerator.js", @"babel.js" ]) {
        NSString *code = [NSString
            stringWithContentsOfFile:[TEHeaderRuntimePath stringByAppendingPathComponent:file]
                            encoding:NSUTF8StringEncoding
                               error:NULL];
        if (!code.length) {
            [self finishFailure:@"runtime resource missing"];
            return;
        }
        [html appendFormat:@"<script>%@</script>",
                           [code stringByReplacingOccurrencesOfString:@"</script"
                                                           withString:@"<\\/script"]];
    }
    NSString *bootstrap =
        [NSString stringWithContentsOfFile:[TEHeaderRuntimePath
                                               stringByAppendingPathComponent:@"bootstrap.js"]
                                  encoding:NSUTF8StringEncoding
                                     error:NULL];
    if (!bootstrap.length) {
        [self finishFailure:@"bootstrap resource missing"];
        return;
    }
    [html
        appendFormat:
            @"<script>window.__tePublicKey=%@;window.__teGeneratorSource=%@;</script><script>%@</script></body></html>",
            TEJSONString(key), TEJSONString(source),
            [bootstrap stringByReplacingOccurrencesOfString:@"</script" withString:@"<\\/script"]];
    self.publicKey = key;
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    Class dataStoreClass = objc_lookUpClass("WKWebsiteDataStore");
    if (dataStoreClass && [dataStoreClass respondsToSelector:@selector(nonPersistentDataStore)]) {
        config.websiteDataStore = [dataStoreClass nonPersistentDataStore];
    }
    config.processPool = [WKProcessPool new];
    [config.userContentController addScriptMessageHandler:self name:@"teHeaderBootstrap"];
    WKWebView *view = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 1, 1) configuration:config];
    view.navigationDelegate = self;
    view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
    view.alpha = 0.01;
    view.opaque = NO;
    view.backgroundColor = UIColor.clearColor;
    view.scrollView.backgroundColor = UIColor.clearColor;
    self.renderer = view;
    UIWindow *window = UIApplication.sharedApplication.keyWindow;
    if (window) [window addSubview:view];
    [view loadHTMLString:html baseURL:[NSURL URLWithString:@"https://x.com/"]];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_SEC), dispatch_get_main_queue(),
                   ^{
                       if (self.running && self.generation == generation)
                           [self finishFailure:@"browser initialization timeout"];
                   });
}
- (void)start {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self start];
        });
        return;
    }
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (self.running || now - self.lastAttempt < 30) return;
    pthread_mutex_lock(&TEHeaderLock);
    NSDictionary *cached = TEHeaderMaterial;
    pthread_mutex_unlock(&TEHeaderLock);
    if (cached && now - [cached[@"created_at"] doubleValue] < 1800) return;
    self.running = YES;
    self.lastAttempt = now;
    NSUInteger generation = ++self.generation;
    Log(@"native-header anonymous public bootstrap started");
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSString *html = [self fetch:[NSURL URLWithString:@"https://x.com/"]];
            NSString *meta =
                TECapture(html, @"<meta\\b[^>]*name=[\"']twitter-site-verification[\"'][^>]*>", 0);
            NSString *key = TECapture(meta, @"content=[\"']([^\"']+)[\"']", 1);
            NSString *entry = TEPublicEntry(html);
            NSMutableArray *frames = [NSMutableArray array];
            for (NSTextCheckingResult *m in TEMatches(
                     html, @"<svg\\b[^>]*id=[\"']loading-x-anim-[0-9]+[\"'][\\s\\S]*?</svg>"))
                [frames addObject:[html substringWithRange:m.range]];
            if (!key.length || !entry.length || frames.count != 4 || !TEDecodeBase64(key)) {
                [self finishFailure:@"public page metadata unavailable"];
                return;
            }
            NSData *keyBytes = TEDecodeBase64(key);
            NSDictionary *known =
                self.generatorPath.length
                    ? [NSDictionary dictionaryWithContentsOfFile:self.generatorPath]
                    : nil;
            if ([known[@"entry"] isEqual:entry] &&
                [self finishNative:keyBytes
                            suffix:T5HeaderSuffix(keyBytes, frames, known[@"indices"])
                             extra:known[@"extra"]])
                return;
            NSURL *entryURL = [NSURL URLWithString:entry];
            if (!TESafePublicAssetURL(entryURL)) {
                [self finishFailure:@"public entry URL rejected"];
                return;
            }
            NSString *entrySource = [self fetch:entryURL];
            NSArray *paths = TEPublicAssetPaths(entrySource);
            if (!paths.count || paths.count > 60) {
                [self finishFailure:@"public asset map unavailable"];
                return;
            }
            NSURL *generator = nil;
            for (NSString *path in paths) {
                NSURL *url = [[NSURL URLWithString:path relativeToURL:entryURL] absoluteURL];
                if (!TESafePublicAssetURL(url)) continue;
                NSString *transport = [self fetch:url];
                if ([transport containsString:@"x-client-transaction-id"]) {
                    generator = TEPublicGeneratorURL(transport, url);
                    if (generator) break;
                }
            }
            NSString *script = generator ? [self fetch:generator] : nil;
            NSString *prepared = script ? TEPrepareGenerator(script, generator) : nil;
            if (!prepared.length) {
                [self finishFailure:@"current public generator unavailable"];
                return;
            }
            NSArray *indices = T5GeneratorIndices(script);
            NSString *suffix = T5HeaderSuffix(keyBytes, frames, indices);
            if (suffix && [known[@"generator"] isEqual:generator.absoluteString] &&
                [known[@"indices"] isEqual:indices] &&
                [self finishNative:keyBytes suffix:suffix extra:known[@"extra"]]) {
                NSMutableDictionary *moved = [known mutableCopy];
                moved[@"entry"] = entry;
                [moved writeToFile:self.generatorPath atomically:YES];
                return;
            }
            // iOS 9's JavaScriptCore cannot run babel.js in WKWebView; compute the
            // header natively with HeaderAnimation.h (same extra byte as Legacy5).
            if (kCFCoreFoundationVersionNumber <= 1299.0 && suffix &&
                [self finishNative:keyBytes suffix:suffix extra:@3]) {
                if (self.generatorPath.length)
                    [@{
                        @"entry" : entry,
                        @"generator" : generator.absoluteString,
                        @"indices" : indices,
                        @"extra" : @3
                    } writeToFile:self.generatorPath
                        atomically:YES];
                return;
            }
            self.candidate = suffix ? @{
                @"entry" : entry,
                @"generator" : generator.absoluteString,
                @"indices" : indices,
                @"suffix" : suffix
            }
                                    : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                [self renderWithKey:key frames:frames source:prepared generation:generation];
            });
        }
    });
}
- (void)userContentController:(WKUserContentController *)controller
      didReceiveScriptMessage:(WKScriptMessage *)message {
    if (!self.running || ![message.body isKindOfClass:NSDictionary.class]) return;
    NSDictionary *body = message.body;
    NSString *stage = body[@"stage"];
    if ([stage isEqual:@"capabilities"]) {
        Log([NSString
            stringWithFormat:@"native-header renderer promise=%@ animate=%@ native-subtle=%@",
                             body[@"promise"], body[@"animate"], body[@"native_subtle"]]);
        return;
    }
    if ([stage isEqual:@"error"]) {
        [self finishFailure:[body[@"reason"] isKindOfClass:NSString.class]
                                ? body[@"reason"]
                                : @"public script error"];
        return;
    }
    if (![stage isEqual:@"ready"]) return;
    NSDictionary *material = [body[@"key"] isEqual:self.publicKey]
                                 ? TEValidateHeaderMaterial(body, NSDate.date.timeIntervalSince1970)
                                 : nil;
    if (!material) {
        [self finishFailure:@"public header validation failed"];
        return;
    }
    BOOL same = [self.candidate[@"suffix"] isEqual:material[@"suffix"]];
    Log([NSString stringWithFormat:@"native-header renderer and native result match=%d", same]);
    if (same && self.generatorPath.length)
        [@{
            @"entry" : self.candidate[@"entry"],
            @"generator" : self.candidate[@"generator"],
            @"indices" : self.candidate[@"indices"],
            @"extra" : material[@"extra"]
        } writeToFile:self.generatorPath
            atomically:YES];
    self.candidate = nil;
    [self.renderer.configuration.userContentController
        removeScriptMessageHandlerForName:@"teHeaderBootstrap"];
    [self.renderer removeFromSuperview];
    self.renderer = nil;
    [self finishMaterial:material];
}
- (BOOL)finishNative:(NSData *)key suffix:(NSString *)suffix extra:(NSNumber *)extra {
    if (key.length < 16 || key.length > 128 || !suffix.length ||
        ![extra isKindOfClass:NSNumber.class])
        return NO;
    NSDictionary *material = @{
        @"key" : key,
        @"suffix" : suffix,
        @"extra" : extra,
        @"created_at" : @(NSDate.date.timeIntervalSince1970)
    };
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.running) {
            Log(@"native-header computed without renderer");
            [self finishMaterial:material];
        }
    });
    return YES;
}
- (void)finishMaterial:(NSDictionary *)material {
    TEInstallHeaderMaterial(material);
    if (self.cachePath.length) {
        [material writeToFile:self.cachePath atomically:YES];
        [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions : @0600}
                                         ofItemAtPath:self.cachePath
                                                error:NULL];
    }
    Log(@"native-header ready; per-request generation is native; no account data entered renderer");
    self.running = NO;
    [[NSNotificationCenter defaultCenter] postNotificationName:TEHeaderReadyNotification
                                                        object:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1800 * NSEC_PER_SEC), dispatch_get_main_queue(),
                   ^{
                       [self start];
                   });
}
- (void)webView:(WKWebView *)webView
    didFailNavigation:(WKNavigation *)navigation
            withError:(NSError *)error {
    if (webView == self.renderer) [self finishFailure:@"public renderer navigation failed"];
}
- (void)webView:(WKWebView *)webView
    didFailProvisionalNavigation:(WKNavigation *)navigation
                       withError:(NSError *)error {
    if (webView == self.renderer) [self finishFailure:@"public renderer initial load failed"];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    if (webView == self.renderer) [self finishFailure:@"public renderer process terminated"];
}
@end
static void TEEnsureHeaderBootstrap(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            TEEnsureHeaderBootstrap();
        });
        return;
    }
    static TECompatPublicHeaderBroker *broker;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        broker = [TECompatPublicHeaderBroker new];
    });
    [broker start];
}

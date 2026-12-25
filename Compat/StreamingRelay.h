// Incremental transport for a live stream claimed by the original URLProtocol.
// Ordinary JSON requests continue through the original completion-handler path.
static NSString *const TEStreamOwnerScope = @"TECompatLiveStreamOwnerScope";
static const char TEStreamBridgeKey, TEStreamStoppedKey;
static BOOL TEIsLiveEventURL(NSURL *url) {
    return
        [url.scheme isEqual:@"https"] &&
        [@[ @"x.com", @"api.x.com", @"api.twitter.com" ] containsObject:url.host.lowercaseString] &&
        [@[
            @"/live_pipeline/events", @"/1.1/live_pipeline/events",
            @"/i/api/1.1/live_pipeline/events"
        ] containsObject:url.path];
}
@interface TECompatPipelineStream : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, weak) NSURLProtocol *owner;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDataTask *task;
@property (nonatomic, strong) id originalDelegate;
@property (nonatomic, strong) NSRecursiveLock *deliveryLock;
@property (nonatomic, assign) BOOL stopped;
@property (nonatomic, assign) BOOL finished;
- (void)stop;
@end
@implementation TECompatPipelineStream
- (instancetype)init {
    if ((self = [super init])) _deliveryLock = [NSRecursiveLock new];
    return self;
}
- (void)stop {
    [self.deliveryLock lock];
    self.stopped = YES;
    [self.task cancel];
    [self.deliveryLock unlock];
}
- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    [self.deliveryLock lock];
    NSURLProtocol *owner = self.owner;
    if (!self.stopped && !self.finished && owner) {
        [owner.client URLProtocol:owner
               didReceiveResponse:response
               cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
                               ? [(NSHTTPURLResponse *)response statusCode]
                               : 0;
        Log([NSString stringWithFormat:@"pipeline-relay response=%ld", (long)status]);
    }
    BOOL cancel = self.stopped || self.finished || !owner;
    [self.deliveryLock unlock];
    completion(cancel ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)task
    didReceiveData:(NSData *)data {
    [self.deliveryLock lock];
    NSURLProtocol *owner = self.owner;
    if (!self.stopped && !self.finished && owner) [owner.client URLProtocol:owner didLoadData:data];
    [self.deliveryLock unlock];
}
- (void)URLSession:(NSURLSession *)session
                    task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error {
    [self.deliveryLock lock];
    if (self.finished) {
        [self.deliveryLock unlock];
        return;
    }
    self.finished = YES;
    NSURLProtocol *owner = self.owner;
    if (!self.stopped && owner) {
        if (error)
            [owner.client URLProtocol:owner didFailWithError:error];
        else
            [owner.client URLProtocolDidFinishLoading:owner];
    }
    if (owner)
        objc_setAssociatedObject(owner, &TEStreamBridgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self.deliveryLock unlock];
    Log([NSString stringWithFormat:@"pipeline-relay completed error=%ld", (long)error.code]);
    [session finishTasksAndInvalidate];
    self.task = nil;
    self.session = nil;
    self.originalDelegate = nil;
}
- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completion {
    completion([request.URL.host isEqual:@"api.x.com"] && [request.HTTPMethod isEqual:@"GET"] &&
                       TEIsLiveEventURL(request.URL)
                   ? request
                   : nil);
}
- (void)URLSession:(NSURLSession *)session
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:
          (void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completion {
    if ([self.originalDelegate respondsToSelector:_cmd])
        [self.originalDelegate URLSession:session
                      didReceiveChallenge:challenge
                        completionHandler:completion];
    else
        completion(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}
- (void)URLSession:(NSURLSession *)session
                   task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
      completionHandler:
          (void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completion {
    if ([self.originalDelegate respondsToSelector:_cmd])
        [self.originalDelegate URLSession:session
                                     task:task
                      didReceiveChallenge:challenge
                        completionHandler:completion];
    else
        completion(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}
@end
static NSURLSessionDataTask *TEPipelineRelayTask(NSURLSession *sourceSession,
                                                 NSURLRequest *request) {
    id candidate = NSThread.currentThread.threadDictionary[TEStreamOwnerScope];
    if (![candidate isKindOfClass:NSURLProtocol.class] || ![request.HTTPMethod isEqual:@"GET"] ||
        request.HTTPBody.length || request.HTTPBodyStream ||
        ![request.URL.host isEqual:@"api.x.com"] ||
        ![request.URL.path isEqual:@"/live_pipeline/events"] || !SessionCookie(request) ||
        ![[request valueForHTTPHeaderField:@"X-TweetEnabler-Internal"] isEqual:@"1"])
        return nil;
    NSURLProtocol *owner = candidate;
    if (!TEIsLiveEventURL(owner.request.URL) ||
        objc_getAssociatedObject(owner, &TEStreamStoppedKey))
        return nil;
    NSURLSessionConfiguration *config = [sourceSession.configuration copy];
    if (!config) return nil;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    for (id key in config.HTTPAdditionalHeaders)
        if ([key isKindOfClass:NSString.class] &&
            ![@[ @"authorization", @"cookie", @"x-csrf-token" ]
                containsObject:[key lowercaseString]])
            headers[key] = config.HTTPAdditionalHeaders[key];
    headers[@"X-TweetEnabler-Internal"] = @"1";
    config.HTTPAdditionalHeaders = headers;
    NSMutableArray *protocols = [NSMutableArray array];
    Class original = objc_lookUpClass("TETweetProtocol");
    for (Class cls in config.protocolClasses)
        if (cls != original) [protocols addObject:cls];
    config.protocolClasses = protocols;
    TECompatPipelineStream *bridge = [TECompatPipelineStream new];
    bridge.owner = owner;
    bridge.originalDelegate = sourceSession.delegate;
    bridge.session = [NSURLSession sessionWithConfiguration:config
                                                   delegate:bridge
                                              delegateQueue:nil];
    NSMutableURLRequest *stream = [request mutableCopy];
    [stream setValue:@"text/event-stream" forHTTPHeaderField:@"Accept"];
    // The original delegate factory re-enters the public completion selector.
    // Call the saved completion factory with nil to retain delegate delivery.
    bridge.task = OrigDataCompletion(
        bridge.session, @selector(dataTaskWithRequest:completionHandler:), stream, nil);
    if (!bridge.task) {
        [bridge.session invalidateAndCancel];
        bridge.session = nil;
        return nil;
    }
    objc_setAssociatedObject(owner, &TEStreamBridgeKey, bridge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    Log(@"pipeline-relay incremental stream created");
    return bridge.task;
}
static void (*TEOriginalProtocolStart)(id, SEL);
static void (*TEOriginalProtocolStop)(id, SEL);
static void TEStreamProtocolStartBody(id self, SEL command) {
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    id previous = thread[TEStreamOwnerScope];
    if (TEIsLiveEventURL([(NSURLProtocol *)self request].URL))
        thread[TEStreamOwnerScope] = self;
    else
        [thread removeObjectForKey:TEStreamOwnerScope];
    TEOriginalProtocolStart(self, command);
    if (previous)
        thread[TEStreamOwnerScope] = previous;
    else
        [thread removeObjectForKey:TEStreamOwnerScope];
}
static void TEStreamProtocolStopBody(id self, SEL command) {
    objc_setAssociatedObject(self, &TEStreamStoppedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TECompatPipelineStream *bridge = objc_getAssociatedObject(self, &TEStreamBridgeKey);
    [bridge stop];
    TEOriginalProtocolStop(self, command);
    objc_setAssociatedObject(self, &TEStreamBridgeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void TEStreamProtocolStart(id self, SEL command) {
    if (TEWaitForSettingsHeader(self, TEStreamProtocolStartBody)) return;
    TEStreamProtocolStartBody(self, command);
}
static void TEStreamProtocolStop(id self, SEL command) {
    if (TEStopWaitingSettingsHeader(self, command, TEStreamProtocolStopBody)) return;
    TEStreamProtocolStopBody(self, command);
}
static void TEInstallStreamingRelay(void) {
    Class protocol = objc_lookUpClass("TETweetProtocol");
    for (NSString *name in @[ @"startLoading", @"stopLoading" ]) {
        SEL selector = NSSelectorFromString(name);
        Method method = protocol ? class_getInstanceMethod(protocol, selector) : NULL;
        char type[8] = {0};
        if (method) method_getReturnType(method, type, sizeof(type));
        if (method && type[0] == 'v' && method_getNumberOfArguments(method) == 2) {
            if ([name isEqual:@"startLoading"])
                MSHookMessageEx(protocol, selector, (IMP)TEStreamProtocolStart,
                                (IMP *)&TEOriginalProtocolStart);
            else
                MSHookMessageEx(protocol, selector, (IMP)TEStreamProtocolStop,
                                (IMP *)&TEOriginalProtocolStop);
        }
    }
}

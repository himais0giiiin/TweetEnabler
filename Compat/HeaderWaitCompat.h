// Delay only the original authenticated settings GET until public headers exist.
// No replacement NSURLSessionTask, replay, or mutation of the original request.
typedef void (*TEHeaderProtocolAction)(id, SEL);
static char TEHeaderWaitKey, TEHeaderOwnerStoppedKey;
static BOOL TEHeaderWaitEligible(NSURLRequest *request) {
    if (![request.HTTPMethod isEqual:@"GET"] || request.HTTPBody.length || request.HTTPBodyStream ||
        ![request.URL.scheme.lowercaseString isEqual:@"https"])
        return NO;
    if (![@[ @"x.com", @"api.x.com", @"api.twitter.com" ]
            containsObject:request.URL.host.lowercaseString] ||
        ![@[ @"/1.1/account/settings.json", @"/i/api/1.1/account/settings.json" ]
            containsObject:request.URL.path])
        return NO;
    return ([[request valueForHTTPHeaderField:@"X-TweetEnabler-Internal"] isEqual:@"1"] &&
            SessionCookie(request)) ||
           TECardOAuthToken([request valueForHTTPHeaderField:@"Authorization"]).length > 0;
}
static void TEHeaderWaitOnMain(dispatch_block_t block) {
    if (NSThread.isMainThread)
        block();
    else
        dispatch_async(dispatch_get_main_queue(), block);
}
@interface TEHeaderWaitingRead : NSObject
@property (nonatomic, weak) NSURLProtocol *owner;
@property (nonatomic, assign) TEHeaderProtocolAction startAction;
@property (nonatomic, assign) BOOL started, cancelled, finished;
@property (nonatomic, assign) NSTimeInterval waitInterval;
@property (nonatomic, assign) BOOL observing;
- (void)begin;
- (void)startIfReady;
- (void)failTimeout;
- (void)stopWithAction:(TEHeaderProtocolAction)action command:(SEL)command;
@end
@implementation TEHeaderWaitingRead
- (void)clearObserver {
    if (self.observing) {
        self.observing = NO;
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:TEHeaderReadyNotification
                                                      object:nil];
    }
}
- (void)dealloc {
    if (_observing)
        [[NSNotificationCenter defaultCenter] removeObserver:self
                                                        name:TEHeaderReadyNotification
                                                      object:nil];
}
- (void)headerReady:(NSNotification *)note {
    TEHeaderWaitOnMain(^{
        [self startIfReady];
    });
}
- (void)startIfReady {
    if (self.started || self.cancelled || self.finished || !TEClientHeaderReady()) return;
    NSURLProtocol *owner = self.owner;
    if (owner && objc_getAssociatedObject(owner, &TEHeaderOwnerStoppedKey)) {
        self.cancelled = YES;
        [self clearObserver];
        return;
    }
    if (!owner) {
        self.finished = YES;
        [self clearObserver];
        return;
    }
    self.started = YES;
    [self clearObserver];
    Log(@"native-header settings read released after initialization");
    self.startAction(owner, @selector(startLoading));
}
- (void)failTimeout {
    if (self.started || self.cancelled || self.finished) return;
    self.finished = YES;
    [self clearObserver];
    NSURLProtocol *owner = self.owner;
    if (owner) {
        BOOL ja = [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"];
        [owner.client URLProtocol:owner
                 didFailWithError:[NSError errorWithDomain:NSURLErrorDomain
                                                      code:NSURLErrorTimedOut
                                                  userInfo:@{
                                                      NSLocalizedDescriptionKey :
                                                          ja ? @"接続の準備が完了しませんでした。"
                                                             : @"Could not finish preparing the connection."
                                                  }]];
    }
}
- (void)begin {
    if (self.started || self.cancelled || self.finished) return;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(headerReady:)
                                                 name:TEHeaderReadyNotification
                                               object:nil];
    self.observing = YES;
    [self startIfReady];
    if (self.started || self.cancelled || self.finished) return;
    NSTimeInterval interval = self.owner.request.timeoutInterval;
    self.waitInterval = interval > 0 ? MIN(interval, 40) : 40;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(self.waitInterval * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                       [self failTimeout];
                   });
    TEEnsureHeaderBootstrap();
    Log(@"native-header settings read waits for public initialization");
}
- (void)stopWithAction:(TEHeaderProtocolAction)action command:(SEL)command {
    if (self.cancelled) return;
    self.cancelled = YES;
    [self clearObserver];
    NSURLProtocol *owner = self.owner;
    if (self.started && !self.finished && owner) action(owner, command);
}
@end
static BOOL TEWaitForSettingsHeader(NSURLProtocol *owner, TEHeaderProtocolAction originalStart) {
    if (objc_getAssociatedObject(owner, &TEHeaderOwnerStoppedKey)) return YES;
    if (objc_getAssociatedObject(owner, &TEHeaderWaitKey)) return YES;
    if (!TEHeaderWaitEligible(owner.request) || TEClientHeaderReady()) return NO;
    TEHeaderWaitingRead *state = [TEHeaderWaitingRead new];
    state.owner = owner;
    state.startAction = originalStart;
    objc_setAssociatedObject(owner, &TEHeaderWaitKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TEHeaderWaitOnMain(^{
        [state begin];
    });
    return YES;
}
static BOOL TEStopWaitingSettingsHeader(NSURLProtocol *owner, SEL command,
                                        TEHeaderProtocolAction originalStop) {
    objc_setAssociatedObject(owner, &TEHeaderOwnerStoppedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TEHeaderWaitingRead *state = objc_getAssociatedObject(owner, &TEHeaderWaitKey);
    if (!state) return NO;
    TEHeaderWaitOnMain(^{
        [state stopWithAction:originalStop command:command];
    });
    return YES;
}

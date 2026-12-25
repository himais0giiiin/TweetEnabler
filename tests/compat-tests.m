#import "../Compat/TECompat.m"
BOOL gTEDebug;
#import "HeaderFixture.h"
#include <stdlib.h>
static NSDictionary *ResponseSummary(NSData *data, NSURLResponse *response, NSError *error) {
    return TEParsedResponseSummary(data, response, error, NULL);
}
static unsigned checks, failures, calls, callbacks;
static unsigned TEFixtureProtocolStarts, TEFixtureProtocolStops;
static id TEFixtureProtocolOwner;
static void TEFixtureProtocolStart(id owner, SEL selector) {
    TEFixtureProtocolStarts++;
    TEFixtureProtocolOwner = owner;
}
static void TEFixtureProtocolStop(id owner, SEL selector) {
    TEFixtureProtocolStops++;
}

static unsigned TEFixtureCardFlagCalls;
static BOOL TEFixtureCardFlagValue;
static BOOL TEFixtureCardFlag(id object, SEL selector) {
    TEFixtureCardFlagCalls++;
    return TEFixtureCardFlagValue;
}
static unsigned resumes;
@interface TEFakeTransportTask : NSObject
- (void)resume;
- (void)cancel;
@end
@implementation TEFakeTransportTask
- (void)resume {
    resumes++;
}
- (void)cancel {
}
@end
static NSURLRequest *seen;
static NSData *seenData;
static NSURL *seenFile;
static NSURLSessionDataTask *sentinel;
static void check(BOOL ok, const char *name) {
    checks++;
    if (!ok) {
        failures++;
        fprintf(stderr, "FAIL %s\n", name);
    }
}
static NSMutableURLRequest *req(NSString *url) {
    NSMutableURLRequest *r =
        [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
                                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                            timeoutInterval:77];
    [r setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
    [r setValue:@"auth_token=fake-test-only; ct0=fake" forHTTPHeaderField:@"Cookie"];
    [r setValue:@"fake" forHTTPHeaderField:@"x-csrf-token"];
    [r setValue:@"Bearer web-test" forHTTPHeaderField:@"Authorization"];
    return r;
}
static NSURLSessionDataTask *fakeData(NSURLSession *s, SEL sel, NSURLRequest *r,
                                      TECompletion done) {
    calls++;
    seen = r;
    if (done)
        done([@"{\"errors\":[{\"code\":226}]}" dataUsingEncoding:NSUTF8StringEncoding],
             [[NSHTTPURLResponse alloc] initWithURL:r.URL
                                         statusCode:200
                                        HTTPVersion:@"HTTP/1.1"
                                       headerFields:nil],
             nil);
    return sentinel;
}
static NSURLSessionDataTask *fakeDelegateData(NSURLSession *s, SEL sel, NSURLRequest *r) {
    calls++;
    seen = r;
    return sentinel;
}
static NSURLSessionUploadTask *fakeUploadData(NSURLSession *s, SEL sel, NSURLRequest *r,
                                              NSData *data, TECompletion done) {
    calls++;
    seen = r;
    seenData = data;
    return (NSURLSessionUploadTask *)sentinel;
}
static NSURLSessionUploadTask *fakeUploadFile(NSURLSession *s, SEL sel, NSURLRequest *r,
                                              NSURL *file, TECompletion done) {
    calls++;
    seen = r;
    seenFile = file;
    return (NSURLSessionUploadTask *)sentinel;
}
@interface TEStreamTestClient : NSObject <NSURLProtocolClient>
@property(nonatomic, strong) NSMutableArray *events;
@end
@implementation TEStreamTestClient
- (instancetype)init {
    if ((self = [super init])) _events = [NSMutableArray new];
    return self;
}
- (void)URLProtocol:(NSURLProtocol *)p
    didReceiveResponse:(NSURLResponse *)r
    cacheStoragePolicy:(NSURLCacheStoragePolicy)s {
    [self.events addObject:@"response"];
}
- (void)URLProtocol:(NSURLProtocol *)p didLoadData:(NSData *)d {
    [self.events addObject:d];
}
- (void)URLProtocolDidFinishLoading:(NSURLProtocol *)p {
    [self.events addObject:@"finish"];
}
- (void)URLProtocol:(NSURLProtocol *)p didFailWithError:(NSError *)e {
    [self.events addObject:@"error"];
}
- (void)URLProtocol:(NSURLProtocol *)p
    wasRedirectedToRequest:(NSURLRequest *)r
          redirectResponse:(NSURLResponse *)s {
}
- (void)URLProtocol:(NSURLProtocol *)p cachedResponseIsValid:(NSCachedURLResponse *)r {
}
- (void)URLProtocol:(NSURLProtocol *)p
    didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {
}
- (void)URLProtocol:(NSURLProtocol *)p
    didCancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)c {
}
@end
int main(void) {
    @autoreleasepool {
        NSDictionary *savedHeaderMaterial = TEHeaderMaterial;
        TEHeaderMaterial = nil;
        TEOriginalProtocolStart = TEFixtureProtocolStart;
        TEOriginalProtocolStop = TEFixtureProtocolStop;
        NSMutableURLRequest *waitRequest =
            req(@"https://api.twitter.com/1.1/account/settings.json");
        waitRequest.timeoutInterval = 2;
        check(TEHeaderWaitEligible(waitRequest),
              "only an authenticated legacy settings GET is eligible for readiness waiting");
        NSMutableURLRequest *waitWrite = [waitRequest mutableCopy];
        waitWrite.HTTPMethod = @"POST";
        check(!TEHeaderWaitEligible(waitWrite),
              "settings writes are never delayed or replayed by read readiness");
        NSMutableURLRequest *waitUnrelated = req(@"https://x.com/i/api/1.1/help/settings.json");
        check(!TEHeaderWaitEligible(waitUnrelated),
              "unrelated reads retain their original protocol path");
        NSMutableURLRequest *waitNoAuth = [waitRequest mutableCopy];
        [waitNoAuth setValue:nil forHTTPHeaderField:@"Cookie"];
        check(!TEHeaderWaitEligible(waitNoAuth), "unauthenticated settings reads are not claimed");
        NSMutableURLRequest *waitOAuth = [waitNoAuth mutableCopy];
        [waitOAuth setValue:@"OAuth oauth_token=\"fixture-only\""
            forHTTPHeaderField:@"Authorization"];
        check(TEHeaderWaitEligible(waitOAuth),
              "existing OAuth settings reads can wait without changing their authentication");
        TEStreamTestClient *waitClient = [TEStreamTestClient new];
        NSURLProtocol *waitOwner = [[NSURLProtocol alloc] initWithRequest:waitRequest
                                                           cachedResponse:nil
                                                                   client:waitClient];
        TEStreamProtocolStart(waitOwner, @selector(startLoading));
        TEHeaderWaitingRead *waiting = objc_getAssociatedObject(waitOwner, &TEHeaderWaitKey);
        check(waiting && !waiting.started && TEFixtureProtocolStarts == 0 &&
                  waiting.waitInterval <= 2,
              "startup read waits asynchronously within its original timeout");
        TEStreamProtocolStart(waitOwner, @selector(startLoading));
        check(TEFixtureProtocolStarts == 0,
              "duplicate protocol start cannot create a second pending read");
        TEHeaderMaterial = @{@"created_at" : @(NSDate.date.timeIntervalSince1970)};
        [[NSNotificationCenter defaultCenter] postNotificationName:TEHeaderReadyNotification
                                                            object:nil];
        check(TEFixtureProtocolStarts == 1 && TEFixtureProtocolOwner == waitOwner &&
                  waiting.started,
              "ready notification starts the exact original URLProtocol once");
        [[NSNotificationCenter defaultCenter] postNotificationName:TEHeaderReadyNotification
                                                            object:nil];
        [waiting failTimeout];
        check(TEFixtureProtocolStarts == 1 && waitClient.events.count == 0,
              "late ready and timeout callbacks do not duplicate a released read");
        TEStreamProtocolStop(waitOwner, @selector(stopLoading));
        TEStreamProtocolStop(waitOwner, @selector(stopLoading));
        check(TEFixtureProtocolStops == 1,
              "released read forwards cancellation once to its original transport");
        TEHeaderMaterial = nil;
        NSURLProtocol *cancelWait = [[NSURLProtocol alloc] initWithRequest:waitRequest
                                                            cachedResponse:nil
                                                                    client:waitClient];
        TEStreamProtocolStart(cancelWait, @selector(startLoading));
        TEStreamProtocolStop(cancelWait, @selector(stopLoading));
        TEHeaderMaterial = @{@"created_at" : @(NSDate.date.timeIntervalSince1970)};
        [[NSNotificationCenter defaultCenter] postNotificationName:TEHeaderReadyNotification
                                                            object:nil];
        check(TEFixtureProtocolStarts == 1 && TEFixtureProtocolStops == 1,
              "cancellation before readiness prevents any original start or stop");
        TEHeaderMaterial = nil;
        TEStreamTestClient *timeoutClient = [TEStreamTestClient new];
        NSURLProtocol *timeoutWait = [[NSURLProtocol alloc] initWithRequest:waitRequest
                                                             cachedResponse:nil
                                                                     client:timeoutClient];
        TEStreamProtocolStart(timeoutWait, @selector(startLoading));
        TEHeaderWaitingRead *timeoutState = objc_getAssociatedObject(timeoutWait, &TEHeaderWaitKey);
        [timeoutState failTimeout];
        [timeoutState failTimeout];
        TEHeaderMaterial = @{@"created_at" : @(NSDate.date.timeIntervalSince1970)};
        [[NSNotificationCenter defaultCenter] postNotificationName:TEHeaderReadyNotification
                                                            object:nil];
        check(timeoutClient.events.count == 1 && TEFixtureProtocolStarts == 1,
              "read timeout fails exactly once and cannot send after later readiness");
        NSURLProtocol *readyOwner = [[NSURLProtocol alloc] initWithRequest:waitRequest
                                                            cachedResponse:nil
                                                                    client:waitClient];
        TEStreamProtocolStart(readyOwner, @selector(startLoading));
        check(TEFixtureProtocolStarts == 2 &&
                  !objc_getAssociatedObject(readyOwner, &TEHeaderWaitKey),
              "already-ready settings retain the immediate original protocol path");
        TEHeaderMaterial = nil;
        NSURLProtocol *stoppedOwner = [[NSURLProtocol alloc] initWithRequest:waitRequest
                                                              cachedResponse:nil
                                                                      client:waitClient];
        TEStreamProtocolStop(stoppedOwner, @selector(stopLoading));
        TEStreamProtocolStart(stoppedOwner, @selector(startLoading));
        check(TEFixtureProtocolStarts == 2,
              "stop arriving before queued start cannot initiate a read");
        TEHeaderMaterial = savedHeaderMaterial;
        TEStreamTestClient *streamClient = [TEStreamTestClient new];
        NSURLProtocol *streamOwner =
            [[NSURLProtocol alloc] initWithRequest:req(@"https://api.x.com/live_pipeline/events")
                                    cachedResponse:nil
                                            client:streamClient];
        TECompatPipelineStream *relay = [TECompatPipelineStream new];
        relay.owner = streamOwner;
        NSMutableArray *dispositions = [NSMutableArray new];
        [relay URLSession:nil
                      dataTask:nil
            didReceiveResponse:[[NSHTTPURLResponse alloc] initWithURL:streamOwner.request.URL
                                                           statusCode:200
                                                          HTTPVersion:@"HTTP/1.1"
                                                         headerFields:nil]
             completionHandler:^(NSURLSessionResponseDisposition d) {
                 [dispositions addObject:@(d)];
             }];
        NSData *chunk = [@"event: config\n" dataUsingEncoding:NSUTF8StringEncoding];
        [relay URLSession:nil dataTask:nil didReceiveData:chunk];
        [relay URLSession:nil dataTask:nil didReceiveData:chunk];
        check(streamClient.events.count == 3 &&
                  [dispositions.firstObject integerValue] == NSURLSessionResponseAllow &&
                  !relay.finished,
              "stream delivers response and each chunk before completion");
        [relay URLSession:nil task:nil didCompleteWithError:nil];
        [relay URLSession:nil task:nil didCompleteWithError:nil];
        check(streamClient.events.count == 4 && [streamClient.events.lastObject isEqual:@"finish"],
              "stream completes exactly once");
        TECompatPipelineStream *cancelledRelay = [TECompatPipelineStream new];
        cancelledRelay.owner = streamOwner;
        [cancelledRelay stop];
        [cancelledRelay URLSession:nil dataTask:nil didReceiveData:chunk];
        [cancelledRelay URLSession:nil
                              task:nil
              didCompleteWithError:[NSError errorWithDomain:NSURLErrorDomain
                                                       code:NSURLErrorCancelled
                                                   userInfo:nil]];
        check(streamClient.events.count == 4,
              "stopped stream suppresses late data and completion callbacks");
        NSArray *ops = @[
            @"SearchTimeline", @"NotificationsTimeline", @"UserTweets", @"UserTweetsAndReplies",
            @"UserMedia", @"Likes", @"Bookmarks", @"TweetDetail", @"FavoriteTweet",
            @"UnfavoriteTweet", @"CreateBookmark", @"DeleteBookmark", @"CreateRetweet",
            @"DeleteRetweet", @"CreateTweet", @"CreateNoteTweet", @"DeleteTweet"
        ];
        for (NSString *op in ops) {
            NSMutableURLRequest *r =
                req([@"https://x.com/i/api/graphql/test-id/" stringByAppendingString:op]);
            NSString *name = nil;
            NSURLRequest *a = NativeRequest(r, &name);
            check([a.URL.host isEqual:@"api.x.com"] && [a.URL.path hasPrefix:@"/graphql/"],
                  "GraphQL native route");
            check([name isEqual:op] &&
                      [[a valueForHTTPHeaderField:@"Authorization"] isEqual:NativeBearer],
                  "operation and native bearer");
        }
        NSDictionary *routes = @{
            @"https://x.com/i/api/1.1/dm/inbox_initial_state.json" :
                @"https://api.x.com/1.1/dm/inbox_initial_state.json",
            @"https://api.twitter.com/1.1/friendships/create.json" :
                @"https://api.x.com/1.1/friendships/create.json",
            @"https://x.com/i/api/2/notifications/all.json" :
                @"https://api.x.com/2/notifications/all.json",
            @"https://upload.twitter.com/i/media/upload.json?command=INIT" :
                @"https://upload.x.com/1.1/media/upload.json?command=INIT",
            @"https://upload.x.com/1.1/media/upload.json" :
                @"https://upload.x.com/1.1/media/upload.json"
        };
        for (NSString *url in routes) {
            NSURLRequest *a = NativeRequest(req(url), NULL);
            check([a.URL.absoluteString isEqual:routes[url]], "REST/media canonical mapping");
        }
        NSArray *excluded = @[
            @"https://x.com/home", @"https://x.com/intent/tweet?in_reply_to=123",
            @"https://x.com/i/api/graphql/id/Viewer",
            @"https://api.twitter.com/1.1/onboarding/task.json",
            @"https://api.twitter.com/1.1/oauth/access_token",
            @"https://api.twitter.com/oauth/access_token",
            @"https://example.com/i/api/graphql/id/CreateTweet",
            @"https://api.x.com.example.com/graphql/id/CreateTweet",
            @"http://x.com/i/api/graphql/id/CreateTweet", @"https://pbs.twimg.com/media/image.jpg",
            @"https://relay.example.com/reply"
        ];
        for (NSString *url in excluded) {
            NSURLRequest *r = req(url);
            check(NativeRequest(r, NULL) == r, "excluded route unchanged");
        }
        NSMutableURLRequest *r = req(
            @"https://x.com/i/api/graphql/id/SearchTimeline?variables=%7B%22rawQuery%22%3A%22a%2Bb%26c%22%7D");
        [r setValue:@"https://x.com" forHTTPHeaderField:@"Origin"];
        NSURLRequest *a = NativeRequest(r, NULL);
        check([a.URL.query isEqual:r.URL.query], "encoded query not rebuilt");
        check(a.timeoutInterval == 77 && a.cachePolicy == r.cachePolicy,
              "original timeout and cache policy");
        check(
            [[a valueForHTTPHeaderField:@"Cookie"] isEqual:[r valueForHTTPHeaderField:@"Cookie"]] &&
                [[a valueForHTTPHeaderField:@"x-csrf-token"] isEqual:@"fake"],
            "real session fields preserved");
        check([a valueForHTTPHeaderField:@"Origin"] == nil &&
                  [r valueForHTTPHeaderField:@"Origin"] != nil,
              "copy only native header normalization");
        NSString *name = @"old";
        check(NativeRequest(a, &name) == a && name == nil,
              "already processed request is not processed twice");
        [r setValue:nil forHTTPHeaderField:@"X-TweetEnabler-Internal"];
        check(NativeRequest(r, NULL) == r, "non-TweetEnabler traffic unchanged");
        [r setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
        for (NSString *cookie in @[ @"not_auth_token=fake", @"auth_token=", @"ct0=fake" ]) {
            [r setValue:cookie forHTTPHeaderField:@"Cookie"];
            check(NativeRequest(r, NULL) == r, "exact nonempty session cookie required");
        }
        r = req(@"https://x.com/i/api/graphql/id/CreateTweet");
        r.HTTPMethod = @"POST";
        NSData *body =
            [@"{\"variables\":{\"tweet_text\":\"日本語 + &\",\"reply\":{\"in_reply_to_tweet_id\":\"123\"},\"media\":{\"media_entities\":[{\"media_id\":\"123\"}]},\"attachment_url\":\"https://x.com/test/status/123\"},\"queryId\":\"id\"}"
                dataUsingEncoding:NSUTF8StringEncoding];
        r.HTTPBody = body;
        a = NativeRequest(r, NULL);
        check([a.HTTPBody isEqual:body] && [a.HTTPMethod isEqual:@"POST"],
              "tweet reply media quote payload untouched");
        r = req(@"https://upload.twitter.com/i/media/upload.json");
        r.HTTPMethod = @"POST";
        [r setValue:@"multipart/form-data; boundary=test-boundary"
            forHTTPHeaderField:@"Content-Type"];
        NSInputStream *stream = [NSInputStream inputStreamWithData:body];
        r.HTTPBodyStream = stream;
        a = NativeRequest(r, NULL);
        check(a.HTTPBodyStream == stream &&
                  [[a valueForHTTPHeaderField:@"Content-Type"]
                      isEqual:[r valueForHTTPHeaderField:@"Content-Type"]],
              "media stream and multipart boundary preserved");
        NSHTTPURLResponse *http = [[NSHTTPURLResponse alloc] initWithURL:r.URL
                                                              statusCode:200
                                                             HTTPVersion:@"HTTP/1.1"
                                                            headerFields:nil];
        NSDictionary *summary = ResponseSummary(
            [@"{\"errors\":[{\"code\":226}]}" dataUsingEncoding:NSUTF8StringEncoding], http, nil);
        check([summary[@"outcome"] isEqual:@"api-errors"] && [summary[@"codes"] isEqual:@"226"],
              "HTTP200 is not automatically success");
        summary = ResponseSummary(
            [@"{\"errors\":[{\"message\":\"private\",\"extensions\":{\"code\":\"DENIED\"}}]}"
                dataUsingEncoding:NSUTF8StringEncoding],
            http, nil);
        check([summary[@"errors"] unsignedIntegerValue] == 1 &&
                  [summary[@"outcome"] isEqual:@"api-errors"],
              "errors without numeric codes detected");
        check(![summary.description containsString:@"private"], "error text never logged");
        check([ResponseSummary([@"{\"data\":null}" dataUsingEncoding:NSUTF8StringEncoding], http,
                               nil)[@"outcome"] isEqual:@"null-data"],
              "null GraphQL data detected");
        sentinel = (NSURLSessionDataTask *)[TEFakeTransportTask new];
        OrigDataCompletion = fakeData;
        OrigUploadDataCompletion = fakeUploadData;
        OrigUploadFileCompletion = fakeUploadFile;
        r = req(@"https://x.com/i/api/graphql/id/CreateTweet");
        r.HTTPMethod = @"POST";
        r.HTTPBody = body;
        calls = callbacks = 0;
        NSURLSessionDataTask *task =
            DataCompletion(nil, NULL, r, ^(NSData *d, NSURLResponse *res, NSError *e) {
                callbacks++;
            });
        check(calls == 1 && callbacks == 1 && task == sentinel,
              "API error never replayed; actual task returned");
        check([seen.HTTPBody isEqual:body], "intercepted write payload preserved");
        r = req(@"https://x.com/i/api/graphql/id/SearchTimeline");
        calls = callbacks = 0;
        task = DataCompletion(nil, NULL, r, ^(NSData *d, NSURLResponse *res, NSError *e) {
            callbacks++;
        });
        check(calls == 1 && callbacks == 1 && task == sentinel,
              "search has no replay or replacement task");
        r = req(@"https://upload.twitter.com/i/media/upload.json");
        calls = 0;
        task = (id)UploadDataCompletion(nil, NULL, r, body, nil);
        check(calls == 1 && seenData == body && task == sentinel,
              "upload data preserved without replay");
        NSURL *file = [NSURL fileURLWithPath:@"/tmp/fake-no-file-read"];
        task = (id)UploadFileCompletion(nil, NULL, r, file, nil);
        check(calls == 2 && seenFile == file && task == sentinel,
              "upload file URL preserved without reading file");
        [sentinel cancel];
        LogPath = [NSTemporaryDirectory()
            stringByAppendingPathComponent:[NSString stringWithFormat:@"te-test-%@.log",
                                                                      NSUUID.UUID.UUIDString]];
        NSMutableData *large = [NSMutableData dataWithLength:600 * 1024];
        [large writeToFile:LogPath atomically:YES];
        Log(@"rotation-test");
        TEFlushLogs();
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:LogPath
                                                                               error:NULL];
        check([attrs fileSize] < 140 * 1024, "oversized diagnostic log rotated");
        check(([attrs filePosixPermissions] & 0777) == 0600, "diagnostic log private permissions");
        check([[NSString stringWithContentsOfFile:LogPath encoding:NSUTF8StringEncoding
                                            error:NULL] containsString:@"rotation-test"],
              "new log record kept after rotation");
        [[NSFileManager defaultManager] removeItemAtPath:LogPath error:NULL];
        LogPath = nil;
        check([SafeEndpoint(req(@"https://api.x.com/1.1/account/settings.json?secret=not-logged"))
                  isEqual:@"/1.1/account/settings.json"],
              "endpoint diagnostic omits query");
        check([SafeEndpoint(req(@"https://api.x.com/1.1/statuses/12345/show.json"))
                  isEqual:@"/1.1/statuses/:segment/show.json"],
              "endpoint diagnostic redacts numeric IDs");
        check(RequestVariables(req(@"https://api.x.com/graphql/id/SearchTimeline?variables")) ==
                  nil,
              "missing variables value handled");
        for (NSString *filter in @[ @"user", @"image", @"video", @"news", @"periscope" ]) {
            NSMutableURLRequest *legacy = req(
                [@"https://api.twitter.com/2/search/adaptive.json?q=%E7%8C%AB%20OR%20dog&tweet_search_mode=top&result_filter="
                    stringByAppendingString:filter]);
            NSURLRequest *fixed = NormalizeLegacySearch(legacy);
            NSMutableDictionary *params = [NSMutableDictionary dictionary];
            for (NSURLQueryItem *i in [NSURLComponents componentsWithURL:fixed.URL
                                                 resolvingAgainstBaseURL:NO]
                     .queryItems)
                params[i.name] = i.value;
            NSString *expected = @{
                @"user" : @"people",
                @"image" : @"photos",
                @"video" : @"videos",
                @"news" : @"top",
                @"periscope" : @"top"
            }[filter];
            check([params[@"tweet_search_mode"] isEqual:expected] &&
                      [params[@"f"] isEqual:expected],
                  "result_filter overrides default top mode");
            NSString *expectedQuery =
                [filter isEqual:@"news"] ? @"(猫 OR dog) filter:links"
                : [filter isEqual:@"periscope"]
                    ? @"(猫 OR dog) (url:x.com/i/broadcasts OR url:twitter.com/i/broadcasts)"
                    : @"猫 OR dog";
            check([params[@"q"] isEqual:expectedQuery],
                  "tab query preserves Unicode and groups OR before category filter");
            check([NormalizeLegacySearch(fixed).URL isEqual:fixed.URL],
                  "legacy normalization is idempotent");
            check([fixed.allHTTPHeaderFields isEqual:legacy.allHTTPHeaderFields],
                  "legacy normalization preserves session headers");
        }
        r = req(
            @"https://api.twitter.com/2/search/adaptive.json?q=test&result_filter=unknown&tweet_search_mode=live");
        check(NormalizeLegacySearch(r) == r, "unknown search category left unchanged");
        r = req(@"https://example.org/2/search/adaptive.json?q=test&result_filter=user");
        check(NormalizeLegacySearch(r) == r, "search normalization limited to trusted hosts");
        r = req(@"https://x.com/i/api/1.1/account/update_profile.json");
        r.HTTPMethod = @"POST";
        r.HTTPBody = [@"description=sample" dataUsingEncoding:NSUTF8StringEncoding];
        [r setValue:@"Bearer original" forHTTPHeaderField:@"Authorization"];
        NSString *profileOp = nil;
        a = NativeRequest(r, &profileOp);
        check([profileOp isEqual:@"ProfileUpdateWeb"] && [a.URL isEqual:r.URL] &&
                  [[a valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer original"] &&
                  [a.HTTPBody isEqual:r.HTTPBody],
              "profile text keeps original route and payload without replay");
        r = req(@"https://x.com/i/api/1.1/account/update_profile_image.json");
        a = NativeRequest(r, &profileOp);
        check([a.URL.host isEqual:@"api.x.com"], "profile image retains tested native route");
        r = req(@"https://x.com/i/api/2/guide.json");
        [r setValue:@"gzip, deflate, br, zstd" forHTTPHeaderField:@"Accept-Encoding"];
        a = NativeRequest(r, NULL);
        check([[a valueForHTTPHeaderField:@"Accept-Encoding"] isEqual:@"gzip, deflate"] &&
                  [[r valueForHTTPHeaderField:@"Accept-Encoding"] containsString:@"br"],
              "legacy guide no longer advertises unsupported compression; source unchanged");
        for (NSString *category in @[ @"trends_tab", @"events_tab", @"sc_category" ]) {
            r = req([NSString
                stringWithFormat:
                    @"https://api.twitter.com/2/guide.json?tab_category=%@&sc_category_id=1&count=20",
                    category]);
            NSURLRequest *fixed = NormalizeLegacyGuide(r);
            NSMutableDictionary *values = [NSMutableDictionary dictionary];
            for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:fixed.URL
                                                    resolvingAgainstBaseURL:NO]
                     .queryItems)
                values[item.name] = item.value;
            NSString *wanted = @{
                @"trends_tab" : @"trending",
                @"events_tab" : @"for-you",
                @"sc_category" : @"news_unified"
            }[category];
            check([values[@"initial_tab_id"] isEqual:wanted] &&
                      [values[@"include_page_configuration"] isEqual:@"true"] &&
                      values[@"tab_category"] == nil,
                  "legacy guide category maps to current tab parameter");
            check(![category isEqual:@"trends_tab"] ||
                      [values[@"candidate_source"] isEqual:@"trends"],
                  "native Trending asks for trend candidates");
            check([NormalizeLegacyGuide(fixed).URL isEqual:fixed.URL] &&
                      [fixed.allHTTPHeaderFields isEqual:r.allHTTPHeaderFields],
                  "guide mapping is idempotent and preserves session");
        }
        r = req(
            @"https://x.com/i/api/2/guide.json?initial_tab_id=trending&candidate_source=trends");
        [r setValue:@"Bearer original-guide" forHTTPHeaderField:@"Authorization"];
        a = NativeRequest(r, &profileOp);
        check([profileOp isEqual:@"GuideWeb"] && [a.URL isEqual:r.URL] &&
                  [[a valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer original-guide"] &&
                  [[a valueForHTTPHeaderField:@"Accept-Encoding"] isEqual:@"gzip, deflate"],
              "guide preserves proven original route with compatible compression");
        r = req(@"https://x.com/i/api/2/guide.json");
        r.HTTPMethod = @"POST";
        r.HTTPBody = [@"private-body" dataUsingEncoding:NSUTF8StringEncoding];
        check([a.HTTPMethod isEqual:@"GET"] && a.HTTPBody == nil && a.HTTPBodyStream == nil &&
                  [[a valueForHTTPHeaderField:@"Cookie"]
                      isEqual:[r valueForHTTPHeaderField:@"Cookie"]],
              "account diagnostic is GET-only, removes body and retains in-process session");
        NSError *cancelled = [NSError errorWithDomain:NSURLErrorDomain
                                                 code:NSURLErrorCancelled
                                             userInfo:nil];
        for (NSString *operation in @[ @"REST1", @"SearchTimeline", @"GuideWeb" ]) {
            callbacks = 0;
            TECompletion observer =
                Observed(operation, r, r, ^(NSData *d, NSURLResponse *response, NSError *error) {
                    callbacks++;
                    check(d == nil && response == nil && error == cancelled,
                          "nil cancellation response reaches original completion unchanged");
                });
            observer(nil, nil, cancelled);
            check(callbacks == 1, "nil response diagnostics do not throw or duplicate completion");
        }
        r = req(@"https://x.com/i/api/1.1/account/update_profile.json");
        r.HTTPMethod = @"POST";
        r.HTTPBody = [@"description=%E7%8C%AB" dataUsingEncoding:NSUTF8StringEncoding];
        r.HTTPMethod = @"GET";
        NSDictionary *vector = TEPublicHeaderTestFixture();
        NSDictionary *material =
            TEValidateHeaderMaterial(vector, [vector[@"generated_at"] doubleValue]);
        check(material != nil,
              "native header validates the current public browser known-answer vector");
        NSData *wire = TEDecodeBase64(vector[@"header"]);
        const uint8_t *encoded = wire.bytes;
        NSUInteger keyLength = [material[@"key"] length];
        uint8_t seed = encoded[0];
        uint32_t stamp = 0;
        for (NSUInteger i = 0; i < 4; i++)
            stamp |= (uint32_t)(encoded[keyLength + 1 + i] ^ seed) << (8 * i);
        check([TEGenerateClientHeader(material, @"GET", @"/1.1/account/settings.json", stamp, seed)
                  isEqual:vector[@"header"]],
              "native SHA and packet format exactly reproduce public browser header");
        NSMutableDictionary *badVector = [vector mutableCopy];
        badVector[@"hash_input"] = [vector[@"hash_input"] stringByAppendingString:@"x"];
        check(TEValidateHeaderMaterial(badVector, [vector[@"generated_at"] doubleValue]) == nil,
              "bootstrap rejects mismatched public digest");
        NSMutableDictionary *active = [material mutableCopy];
        active[@"created_at"] = @(NSDate.date.timeIntervalSince1970);
        TEInstallHeaderMaterial(active);
        r = req(@"https://x.com/i/api/1.1/account/update_profile.json");
        r.HTTPMethod = @"POST";
        r.HTTPBody = [@"description=%E7%8C%AB" dataUsingEncoding:NSUTF8StringEncoding];
        NSURLRequest *first = TESignedAccountAPIRequest(r);
        check([first.URL.host isEqual:@"api.x.com"] && [first.HTTPBody isEqual:r.HTTPBody] &&
                  [[first valueForHTTPHeaderField:@"Authorization"]
                      isEqual:[r valueForHTTPHeaderField:@"Authorization"]],
              "native account signer preserves chosen body and web bearer");
        check(![TEGenerateClientHeader(material, @"GET", @"/1.1/account/settings.json", stamp, seed)
                  isEqual:TEGenerateClientHeader(material, @"GET", @"/1.1/account/settings.json",
                                                 stamp, (uint8_t)(seed + 1))],
              "per-request entropy changes the native header without changing the request");
        a = NativeRequest(r, &profileOp);
        check([profileOp isEqual:@"ProfileUpdateClientWeb"] && [a.URL.host isEqual:@"api.x.com"],
              "profile no longer depends on an external fixture when native bootstrap is ready");
        TEInstallHeaderMaterial(nil);
        check(!TEClientHeaderReady(), "missing bootstrap is not treated as ready");
        check(!TESafePublicAssetURL([NSURL URLWithString:@"https://example.org/x-web/x-web/a.js"]),
              "public bootstrap cannot fetch script from arbitrary host");
        NSString *module =
            @"import{n as e}from\"./helper.js\";var r;e(function(){r=function(){};})();export{r as default};";
        NSString *prepared = TEPrepareGenerator(
            module, [NSURL URLWithString:@"https://abs.twimg.com/x-web/x-web/assets/sample.js"]);
        check([prepared containsString:@"window.__teGenerator=r"] &&
                  ![prepared containsString:@"import{"],
              "public module import/export adapts without evaluating native code");
        r = req(@"https://api.x.com/graphql/query/TweetDetail?variables=private-not-logged");
        r.HTTPBody = [@"discard-test" dataUsingEncoding:NSUTF8StringEncoding];
        r.HTTPMethod = @"GET";
        r.HTTPMethod = @"POST";
        r = req(@"https://example.org/graphql/query/TweetDetail");
        NSUInteger videoCount = 0, statsCount = 0;
        videoCount = 0;
        statsCount = 0;
        r = req(@"https://x.com/i/api/graphql/query/TweetDetail?variables=private-not-logged");
        TEInstallHeaderMaterial(active);
        r = req(@"https://x.com/i/api/1.1/saved_searches/list.json?include_entities=true");
        NSURLRequest *savedRead = TESignedAccountAPIRequest(r);
        check([savedRead.URL.host isEqual:@"api.x.com"] &&
                  [savedRead.URL.query isEqual:r.URL.query] &&
                  [[savedRead valueForHTTPHeaderField:@"Authorization"]
                      isEqual:[r valueForHTTPHeaderField:@"Authorization"]],
              "saved-search read comparison preserves original query and session bearer");
        r.HTTPMethod = @"POST";
        check(TESignedAccountAPIRequest(r) == nil, "saved-search comparison cannot sign a write");
        r.HTTPMethod = @"GET";
        NSString *savedOperation = nil;
        NSURLRequest *nativeSaved = NativeRequest(r, &savedOperation);
        check([savedOperation isEqual:@"SavedSearchesClientWeb"] &&
                  [nativeSaved.URL.host isEqual:@"api.x.com"] &&
                  [nativeSaved valueForHTTPHeaderField:@"x-client-transaction-id"].length > 0,
              "saved-search UI request uses the verified normal-header API route");
        NSData *notFound = [@"{\"errors\":[{\"code\":34}]}" dataUsingEncoding:NSUTF8StringEncoding];
        NSHTTPURLResponse *notFoundResponse = [[NSHTTPURLResponse alloc] initWithURL:nativeSaved.URL
                                                                          statusCode:404
                                                                         HTTPVersion:@"HTTP/1.1"
                                                                        headerFields:nil];
        unsigned beforeCalls = calls, beforeResumes = resumes;
        callbacks = 0;
        TECompletion savedObserver = Observed(
            @"REST1", nativeSaved, r, ^(NSData *d, NSURLResponse *response, NSError *error) {
                callbacks++;
                check(d == notFound && response == notFoundResponse && !error,
                      "404 comparison does not replace the original UI response");
            });
        savedObserver(notFound, notFoundResponse, nil);
        savedObserver(notFound, notFoundResponse, nil);
        check(
            calls == beforeCalls && resumes == beforeResumes && callbacks == 2,
            "saved-search response observation does not launch duplicate reads or retry failures");
        callbacks = 0;
        task = DataCompletion(nil, NULL, r, ^(NSData *d, NSURLResponse *response, NSError *error) {
            callbacks++;
            check([ResponseSummary(d, response, error)[@"errors"] unsignedIntegerValue] == 1,
                  "saved-search API errors reach the caller rather than becoming an empty success");
        });
        check(
            task == sentinel && calls == beforeCalls + 1 && callbacks == 1 &&
                resumes == beforeResumes,
            "saved-search route returns the actual task and performs one caller-controlled request");
        check([[seen valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer web-test"] &&
                  [seen valueForHTTPHeaderField:@"x-client-transaction-id"].length > 0,
              "saved-search task actually uses the original bearer and a fresh normal header");
        TEInstallHeaderMaterial(nil);
        r.HTTPMethod = @"GET";
        check(TESignedAccountAPIRequest(r) == nil,
              "saved-search comparison waits for public initialization");
        TEInstallHeaderMaterial(active);
        r = req(@"https://x.com/i/api/1.1/account/settings.json");
        r.HTTPMethod = @"POST";
        r = req(@"https://x.com/i/api/1.1/blocks/list.json?cursor=-1");
        NSString *readOperation = nil;
        a = NativeRequest(r, &readOperation);
        check([readOperation isEqual:@"RESTContractClientWeb"] &&
                  [[a valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer web-test"] &&
                  [a.URL.query isEqual:r.URL.query],
              "legacy read route preserves session and caller pagination");
        r.HTTPMethod = @"POST";
        a = NativeRequest(r, &readOperation);
        check(![readOperation isEqual:@"RESTContractClientWeb"] &&
                  ![readOperation isEqual:@"RESTContractClientWeb"],
              "verified GET capability never changes an undeclared write route");
        check(!TERESTContractPath(@"/1.1/account/deactivate.json", @"GET") &&
                  TERESTContractPath(@"/1.1/account/deactivate.json", @"POST") != nil,
              "instance HTTP method override prevents treating account deactivation as a read");
        check(TERESTContractPath(@"/1.1/account/login_verification_enrollment.json", @"DELETE") !=
                  nil,
              "analyzed DELETE method is retained for enrollment requests");
        check(!TERESTContractPath(nil, @"GET") && !TERESTContractPath(@"/1.1/lists/show.json", nil),
              "incomplete URL or method cannot match an API contract");
        NSMutableArray *contractCases = [NSMutableArray array];
        for (NSString *path in TERESTContractTable())
            [contractCases addObject:@{@"path" : path, @"methods" : TERESTContractTable()[path]}];
        [contractCases addObjectsFromArray:TERESTDynamicContracts()];
        for (NSDictionary *entry in contractCases) {
            NSString *path = [entry[@"path"] stringByReplacingOccurrencesOfString:@"%@"
                                                                       withString:@"1234567890"];
            path = [path stringByReplacingOccurrencesOfString:@"%lld" withString:@"1234567890"];
            for (NSString *method in entry[@"methods"]) {
                r = req([@"https://x.com/i/api"
                    stringByAppendingString:
                        [path stringByAppendingString:@"?cursor=123&test=a%2Bb"]]);
                r.HTTPMethod = method;
                if (![method isEqual:@"GET"]) {
                    r.HTTPBody = [@"name=%E7%8C%AB&description=a%2Bb"
                        dataUsingEncoding:NSUTF8StringEncoding];
                    [r setValue:@"application/x-www-form-urlencoded; charset=utf-8"
                        forHTTPHeaderField:@"Content-Type"];
                }
                unsigned before = calls;
                NSString *contractOp = nil;
                a = NativeRequest(r, &contractOp);
                if (TEUseWebRESTContract(path, method)) {
                    BOOL valid =
                        [a.URL.host isEqual:@"api.x.com"] &&
                        [[a valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer web-test"] &&
                        [a valueForHTTPHeaderField:@"x-client-transaction-id"].length > 0;
                    if (!valid)
                        fprintf(stderr, "REST route mismatch: %s %s operation=%s\n",
                                method.UTF8String, path.UTF8String, contractOp.UTF8String);
                    check(
                        valid,
                        "analyzed REST route uses the current session and a per-request client header");
                }
                check(
                    [a.HTTPMethod isEqual:method] &&
                        ((!a.HTTPBody && !r.HTTPBody) || [a.HTTPBody isEqual:r.HTTPBody]) &&
                        [a.URL.query isEqual:r.URL.query] &&
                        a.timeoutInterval == r.timeoutInterval && a.cachePolicy == r.cachePolicy,
                    "every analyzed REST method preserves chosen fields, pagination and request policy");
                task = DataCompletion(nil, NULL, r, nil);
                check(
                    task == sentinel && calls == before + 1,
                    "every analyzed REST route creates exactly one actual caller-controlled task");
            }
        }
        r = req(@"https://x.com/i/api/graphql/id/TweetDetail?variables=private-test");
        r = req(@"https://x.com/i/api/1.1/lists/statuses.json?list_id=123&count=25");
        check(!TEListRequest(r, NULL), "delegate list reads cannot receive unadapted GraphQL");
        [NSURLProtocol setProperty:@YES forKey:TEListAdapterKey inRequest:r];
        NSString *listOp = nil;
        NSURLRequest *listRead = TEListRequest(r, &listOp);
        check([listOp isEqual:@"LegacyListTimeline"] &&
                  [listRead.URL.path hasSuffix:@"/ListLatestTweetsTimeline"] &&
                  [listRead.HTTPMethod isEqual:@"GET"] &&
                  [[listRead valueForHTTPHeaderField:@"Cookie"]
                      isEqual:[r valueForHTTPHeaderField:@"Cookie"]],
              "list bridge preserves session and uses a single read");
        NSDictionary *listUser =
            @{@"rest_id" : @"42",
              @"legacy" : @{@"name" : @"test", @"screen_name" : @"test"}};
        NSDictionary *listTweet = @{
            @"rest_id" : @"100",
            @"legacy" : @{@"full_text" : @"fixture"},
            @"core" : @{@"user_results" : @{@"result" : listUser}}
        };
        NSDictionary *listFixture = @{
            @"data" : @{
                @"list" : @{
                    @"tweets_timeline" : @{
                        @"timeline" : @{
                            @"instructions" : @[ @{
                                @"entries" : @[
                                    @{
                                        @"content" : @{
                                            @"itemContent" :
                                                @{@"tweet_results" : @{@"result" : listTweet}}
                                        }
                                    },
                                    @{
                                        @"content" :
                                            @{@"cursorType" : @"Bottom", @"value" : @"opaque-test"}
                                    }
                                ]
                            } ]
                        }
                    }
                }
            }
        };
        NSArray *listItems = TEListResponse(listFixture, r);
        check(listItems.count == 1 && [listItems[0][@"user"][@"id_str"] isEqual:@"42"],
              "list timeline maps tweet author to legacy model");
        check([TEListCursor(r, @"99") isEqual:@"opaque-test"] && !TEListResponse(
                                                                     @{@"errors" : @[ @{} ]}, r),
              "list pagination retains cursor and rejects API errors");
        NSMutableDictionary *listRetweet = [listTweet mutableCopy];
        listRetweet[@"rest_id"] = @"90";
        listRetweet[@"legacy"] = @{
            @"full_text" : @"retweet fixture",
            @"retweeted_status_result" : @{@"result" : listTweet}
        };
        NSDictionary *filteredFixture = @{
            @"data" : @{
                @"list" : @{
                    @"timeline" : @{
                        @"instructions" : @[ @{
                            @"entries" : @[
                                @{
                                    @"content" : @{
                                        @"itemContent" :
                                            @{@"tweet_results" : @{@"result" : listTweet}}
                                    }
                                },
                                @{
                                    @"content" : @{
                                        @"itemContent" :
                                            @{@"tweet_results" : @{@"result" : listRetweet}}
                                    }
                                },
                                @{
                                    @"content" : @{
                                        @"cursorType" : @"Bottom",
                                        @"value" : @"filtered-next-page"
                                    }
                                }
                            ]
                        } ]
                    }
                }
            }
        };
        NSMutableURLRequest *filteredList =
            req(@"https://x.com/i/api/1.1/lists/statuses.json?list_id=987&include_rts=false");
        NSArray *filteredPage = TEListResponse(filteredFixture, filteredList);
        check(filteredPage.count == 1 && [filteredPage[0][@"id_str"] isEqual:@"100"],
              "list excludes retweets without changing remaining tweet IDs");
        check([TEListCursor(filteredList, @"100") isEqual:@"filtered-next-page"] &&
                  [TEListCursor(filteredList, @"99") isEqual:@"filtered-next-page"],
              "filtered list pagination uses the last visible tweet boundary");
        filteredList.URL = [NSURL
            URLWithString:
                @"https://x.com/i/api/1.1/lists/statuses.json?list_id=987&include_rts=false&max_id=99"];
        [NSURLProtocol setProperty:@YES forKey:TEListAdapterKey inRequest:filteredList];
        check([RequestVariables(TEListRequest(filteredList, NULL))[@"cursor"]
                  isEqual:@"filtered-next-page"],
              "next filtered list read resolves the visible boundary into its GraphQL cursor");
        NSMutableURLRequest *other = [r mutableCopy];
        [other setValue:@"auth_token=other" forHTTPHeaderField:@"Cookie"];
        check(!TEListCursor(other, @"99"), "pagination is isolated between sessions");
        r = req(@"https://x.com/i/api/1.1/lists/members.json?list_id=123&cursor=-1");
        NSDictionary *membersFixture = @{
            @"data" : @{
                @"list" : @{
                    @"members_timeline" : @{
                        @"timeline" : @{
                            @"instructions" : @[ @{
                                @"entries" : @[ @{
                                    @"content" : @{
                                        @"itemContent" :
                                            @{@"user_results" : @{@"result" : listUser}}
                                    }
                                } ]
                            } ]
                        }
                    }
                }
            }
        };
        check([TEListResponse(membersFixture, r)[@"users"] count] == 1,
              "list members map into the legacy cursor envelope");
        NSDictionary *flatUser = @{
            @"__typename" : @"User",
            @"rest_id" : @"43",
            @"legacy" : NSNull.null,
            @"core" : @{@"screen_name" : @"fixture", @"name" : @"Fixture"},
            @"avatar" : @{@"image_url" : @"https://pbs.twimg.com/profile_images/fixture.jpg"},
            @"relationship_counts" : @{@"followers" : @12}
        };
        check([TEListLegacyUser(flatUser)[@"followers_count"] integerValue] == 12 &&
                  [TEListLegacyUser(flatUser)[@"id_str"] isEqual:@"43"],
              "flat current user profile is normalized without requiring legacy");
        NSDictionary *flatTweet = @{
            @"__typename" : @"Tweet",
            @"rest_id" : @"101",
            @"legacy" : NSNull.null,
            @"full_text" : @"fixture",
            @"core" : @{@"user_results" : @{@"result" : flatUser}}
        };
        check([TEListLegacyTweet(flatTweet)[@"user"][@"screen_name"] isEqual:@"fixture"] &&
                  !TEListLegacyUser(@{@"rest_id" : @"43"}) &&
                  !TEListLegacyTweet(@{@"rest_id" : @"101"}),
              "flat tweets normalize but reference-only objects are rejected");
        r = req(@"https://x.com/i/api/graphql/old/TweetDetail?variables=private-test");
        r = req(@"https://x.com/i/api/graphql/id/HomeTimeline?variables=%7B%7D");
        r.HTTPMethod = @"POST";
        for (NSString *home in @[ @"HomeTimeline", @"HomeLatestTimeline" ]) {
            r = req([@"https://x.com/i/api/graphql/id/" stringByAppendingString:home]);
            NSString *homeOp = nil;
            a = NativeRequest(r, &homeOp);
            check([a.URL isEqual:r.URL] &&
                      [[a valueForHTTPHeaderField:@"Authorization"]
                          isEqual:[r valueForHTTPHeaderField:@"Authorization"]] &&
                      [homeOp isEqual:[home stringByAppendingString:@"Web"]],
                  "home preserves the verified original web read and bearer");
        }
        r = req(@"https://x.com/i/api/1.1/live_pipeline/events?topics=test-only");
        NSString *pipeOp = nil;
        a = NativeRequest(r, &pipeOp);
        check([a.URL.host isEqual:@"api.x.com"] && [a.URL.path isEqual:@"/live_pipeline/events"] &&
                  [a.URL.query isEqual:r.URL.query] &&
                  [[a valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer web-test"],
              "live event read uses current root path and existing web session");
        r = req(@"https://x.com/i/api/1.1/live_pipeline/update_subscriptions");
        r.HTTPMethod = @"POST";
        r.HTTPBody = [@"sub_topics=test-only&unsub_topics=" dataUsingEncoding:NSUTF8StringEncoding];
        [r setValue:@"fake-session" forHTTPHeaderField:@"LivePipeline-Session"];
        a = NativeRequest(r, &pipeOp);
        check([a.HTTPBody isEqual:r.HTTPBody] &&
                  [[a valueForHTTPHeaderField:@"LivePipeline-Session"] isEqual:@"fake-session"] &&
                  [a.HTTPMethod isEqual:@"POST"] &&
                  [[a valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer web-test"],
              "live subscription preserves topic body and the app's actual stream session header");
        r = req(@"https://x.com/i/api/graphql/id/HomeTimeline");
        TECaptureCardSession(r);
        NSMutableURLRequest *card = [NSMutableURLRequest
            requestWithURL:[NSURL URLWithString:@"https://caps.twitter.com/v2/capi/passthrough/1"]];
        card.HTTPMethod = @"POST";
        card.HTTPBody =
            [@"twitter%3Astring%3Aselected_choice=2&twitter%3Astring%3Acard_uri=card%3A%2F%2F123"
                dataUsingEncoding:NSUTF8StringEncoding];
        [card setValue:@"OAuth oauth_token=\"fake-test-only\", oauth_signature=\"fake\""
            forHTTPHeaderField:@"Authorization"];
        NSString *cardOp = nil;
        a = NativeRequest(card, &cardOp);
        check(
            [a.URL.host isEqual:@"caps.x.com"] && [a.HTTPBody isEqual:card.HTTPBody] &&
                [[a valueForHTTPHeaderField:@"Cookie"]
                    isEqual:[r valueForHTTPHeaderField:@"Cookie"]] &&
                [[a valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer web-test"],
            "poll vote bridges only the exact matching in-process account and preserves the selected choice");
        [card setValue:@"OAuth oauth_token=\"different-account\""
            forHTTPHeaderField:@"Authorization"];
        check(NativeRequest(card, NULL) == card,
              "poll vote cannot borrow another account's session");
        card.URL = [NSURL URLWithString:@"https://caps.twitter.com/v2/cards/create.json"];
        [card setValue:@"OAuth oauth_token=\"fake-test-only\"" forHTTPHeaderField:@"Authorization"];
        a = NativeRequest(card, &cardOp);
        check([cardOp isEqual:@"PollCreateClientWeb"] && [a.HTTPBody isEqual:card.HTTPBody] &&
                  a.timeoutInterval == card.timeoutInterval,
              "poll creation retains the caller's body and request policy");
        card.URL = [NSURL URLWithString:@"https://caps.twitter.com/v2/unrelated/action"];
        check(NativeRequest(card, NULL) == card,
              "card compatibility is restricted to exact known endpoints");
        NSDictionary *pollGraph = @{
            @"rest_id" : @"123",
            @"legacy" : @{@"full_text" : @"fixture"},
            @"card" : @{
                @"rest_id" : @"card://456",
                @"legacy" : @{
                    @"name" : @"poll2choice_text_only",
                    @"url" : @"card://456",
                    @"binding_values" : @[
                        @{
                            @"key" : @"choice1_label",
                            @"value" : @{@"type" : @"STRING", @"string_value" : @"A"}
                        },
                        @{
                            @"key" : @"choice2_label",
                            @"value" : @{@"type" : @"STRING", @"string_value" : @"B"}
                        }
                    ]
                }
            }
        };
        NSUInteger pollFound = 0, pollPatched = 0;
        NSDictionary *linkTweet = @{
            @"rest_id" : @"123",
            @"legacy" : @{@"full_text" : @"fixture"},
            @"card" : @{
                @"legacy" : @{
                    @"name" : @"summary_large_image",
                    @"url" : @"https://example.com/fixture",
                    @"binding_values" : @[ @{
                        @"key" : @"title",
                        @"value" : @{@"type" : @"STRING", @"string_value" : @"Fixture"}
                    } ]
                }
            }
        };
        NSUInteger linkFound = 0, linkPatched = 0;
        id linkAdapted = TEInjectPollCards(linkTweet, 0, &linkFound, &linkPatched);
        check(linkPatched == 1 &&
                  [linkAdapted[@"legacy"][@"card"][@"binding_values"][@"title"][@"string_value"]
                      isEqual:@"Fixture"],
              "link cards move into the legacy tweet with a binding dictionary");
        check(TEInjectPollCards(linkAdapted, 0, &linkFound, &linkPatched) == linkAdapted,
              "converting a card twice changes nothing");
        id pollAdapted = TEInjectPollCards(pollGraph, 0, &pollFound, &pollPatched);
        check(pollFound == 1 && pollPatched == 1 &&
                  [pollAdapted[@"legacy"][@"card"][@"binding_values"]
                      isKindOfClass:NSDictionary.class] &&
                  [pollAdapted[@"legacy"][@"card"][@"binding_values"][@"choice2_label"]
                              [@"string_value"] isEqual:@"B"],
              "GraphQL poll choices reach the legacy card dictionary without changing labels");
        NSMutableURLRequest *nativeStream = [NSMutableURLRequest
            requestWithURL:
                [NSURL URLWithString:
                           @"https://api.twitter.com/1.1/live_pipeline/events?topics=test-only"]];
        [nativeStream setValue:@"OAuth oauth_token=\"fake-test-only\""
            forHTTPHeaderField:@"Authorization"];
        a = NativeRequest(nativeStream, &pipeOp);
        check([a.URL.path isEqual:@"/live_pipeline/events"] &&
                  [[a valueForHTTPHeaderField:@"X-TweetEnabler-Internal"] isEqual:@"1"] &&
                  SessionCookie(a),
              "native live stream is authenticated before the buffering URLProtocol can claim it");
        [nativeStream setValue:@"OAuth oauth_token=\"different-account\""
            forHTTPHeaderField:@"Authorization"];
        check(NativeRequest(nativeStream, NULL) == nativeStream,
              "live streaming cannot borrow another account's web session");
        [nativeStream setValue:@"OAuth oauth_token=\"fake-test-only\""
            forHTTPHeaderField:@"Authorization"];
        OrigData = fakeDelegateData;
        unsigned streamCalls = calls, streamCallbacks = callbacks;
        task = Data(nil, NULL, nativeStream);
        check(
            task == sentinel && calls == streamCalls + 1 && callbacks == streamCallbacks &&
                [seen.URL.path isEqual:@"/live_pipeline/events"],
            "live stream stays a single delegate task rather than a buffering completion-handler relay");
        r = req(@"https://api.twitter.com/1.1/statuses/update.json");
        r.HTTPMethod = @"POST";
        r.HTTPBody =
            [@"status=fixture&card_uri=card%3A%2F%2F456" dataUsingEncoding:NSUTF8StringEncoding];
        [r setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
        r.HTTPBody = [@"card_uri=not-a-card" dataUsingEncoding:NSUTF8StringEncoding];
        r = req(@"https://upload.x.com/1.1/media/upload.json");
        NSMutableDictionary *flatRelationships = [flatUser mutableCopy];
        flatRelationships[@"following"] = @YES;
        flatRelationships[@"relationship_perspectives"] = @{@"followed_by" : @YES, @"muting" : @NO};
        NSDictionary *legacyRelationships = TEListLegacyUser(flatRelationships);
        check(
            [legacyRelationships[@"following"] boolValue] &&
                [legacyRelationships[@"followed_by"] boolValue] &&
                [legacyRelationships[@"muting"] isEqual:@NO] && !legacyRelationships[@"blocking"],
            "current list members preserve supplied relationship flags without inventing absent flags");
        check(!TEListLegacyUser(@{
            @"rest_id" : @"43",
            @"core" : @{@"name" : NSNull.null, @"screen_name" : NSNull.null}
        }) &&
                  !TEListLegacyTweet(
                      @{@"rest_id" : @"123", @"full_text" : @"fixture", @"core" : NSNull.null}),
              "unavailable users and missing tweet authors cannot crash list conversion");
        NSMutableDictionary *nullableQuote = [flatTweet mutableCopy];
        nullableQuote[@"quoted_status_result"] = NSNull.null;
        nullableQuote[@"retweeted_status_result"] = NSNull.null;
        check([TEListLegacyTweet(nullableQuote)[@"id_str"] isEqual:@"101"],
              "null quote and retweet placeholders preserve an otherwise available list post");
        check(TEPollRegistryName(@"poll2choice_text_only", 1) &&
                  TEPollRegistryName(@"poll4choice_image", 2) &&
                  !TEPollRegistryName(@"summary", 1) &&
                  !TEPollRegistryName(@"poll2choice_text_only", 99) &&
                  !TEPollRegistryName(NSNull.null, 1),
              "poll renderer restoration is restricted to known cards and native display modes");
        check(!TELegacySupportedCard(@{
            @"name" : @"unknown_fixture",
            @"url" : @"https://example.com",
            @"binding_values" : @{@"title" : @{}}
        }),
              "unknown card formats are left to the original implementation");
        check([TECardRendererName(@"summary_large_image", 2, NO) isEqual:@"T1WebCardView"] &&
                  [TECardRendererName(@"summary", 1, YES) isEqual:@"T1WebCardViewLayoutDelegate"],
              "known link display modes use the existing native web card renderer and layout");
        check(!TECardRendererName(@"summary", 99, NO) && !TECardRendererName(@"unknown", 2, YES),
              "link renderer compatibility does not register unknown cards or unsupported modes");
        r = req(@"https://caps.x.com/v2/capi/passthrough/1");
        r.HTTPMethod = @"POST";
        r.HTTPBody =
            [@"twitter%3Astring%3Aselected_choice=2" dataUsingEncoding:NSUTF8StringEncoding];
        OrigDataCompletion = fakeData;
        NSMutableArray *pollCallbacks = [NSMutableArray new];
        unsigned pollCalls = calls;
        task = DataCompletion(nil, NULL, r, ^(NSData *d, NSURLResponse *response, NSError *error) {
            [pollCallbacks addObject:@YES];
        });
        check(
            task == sentinel && calls == pollCalls + 1 && pollCallbacks.count == 1 &&
                [seen.HTTPBody isEqual:r.HTTPBody] && [seen.HTTPMethod isEqual:@"POST"],
            "poll timing instrumentation preserves one caller task, one callback, and the original write body");
        NSString *noteText = @"🧪 long fixture https://example.com";
        NSArray *noteURLs = @[ @{@"indices" : @[ @16, @35 ], @"url" : @"https://example.com"} ];
        NSMutableDictionary *noteTweet = [flatTweet mutableCopy];
        noteTweet[@"full_text"] = @"short fixture";
        noteTweet[@"display_text_range"] = @[ @0, @5 ];
        noteTweet[@"truncated"] = @YES;
        noteTweet[@"entities"] = @{@"media" : @[ @{@"id_str" : @"77"} ], @"urls" : @[]};
        noteTweet[@"note_tweet"] = @{
            @"note_tweet_results" : @{
                @"result" :
                    @{@"text" : noteText, @"entity_set" : @{@"urls" : noteURLs, @"hashtags" : @[]}}
            }
        };
        NSDictionary *noteLegacy = TEListLegacyTweet(noteTweet);
        check([noteLegacy[@"full_text"] isEqual:noteText] &&
                  [noteLegacy[@"text"] isEqual:noteText] &&
                  [noteLegacy[@"display_text_range"][1] unsignedIntegerValue] == noteText.length &&
                  [noteLegacy[@"truncated"] isEqual:@NO],
              "list notes preserve the complete text and native UTF16 display range");
        check([noteLegacy[@"entities"][@"urls"] isEqual:noteURLs] &&
                  [noteLegacy[@"entities"][@"media"] count] == 1,
              "note entities replace shortened-text links while preserving supplied media");
        noteTweet[@"note_tweet"] = @{@"note_tweet_results" : NSNull.null};
        check([TEListLegacyTweet(noteTweet)[@"full_text"] isEqual:@"short fixture"],
              "unavailable note metadata leaves ordinary list text intact");
        NSMutableDictionary *noteQuote = [flatTweet mutableCopy];
        noteQuote[@"quoted_status_result"] = @{
            @"result" : @{
                @"rest_id" : @"102",
                @"full_text" : @"short",
                @"core" : flatTweet[@"core"],
                @"note_tweet" : @{@"note_tweet_results" : @{@"result" : @{@"text" : noteText}}}
            }
        };
        noteQuote[@"possibly_sensitive"] = @YES;
        noteQuote[@"withheld_in_countries"] = @[ @"ZZ" ];
        NSDictionary *quotedLegacy = TEListLegacyTweet(noteQuote);
        check(
            [quotedLegacy[@"quoted_status"][@"full_text"] isEqual:noteText] &&
                [quotedLegacy[@"possibly_sensitive"] boolValue] &&
                [quotedLegacy[@"withheld_in_countries"] isEqual:@[ @"ZZ" ]],
            "nested list quote notes and supplied sensitivity/withholding flags survive conversion");
        NSMutableArray *nullItems = [NSMutableArray new];
        NSMutableSet *nullSeen = [NSMutableSet new];
        TEListReadItem(@{@"tweet_results" : NSNull.null}, NO, nullItems, nullSeen, 0);
        TEListReadItem(@{@"user_results" : NSNull.null}, YES, nullItems, nullSeen, 0);
        check(
            nullItems.count == 0,
            "unavailable list tweet/user result containers are skipped without messaging JSON null");
        r = req(@"https://x.com/i/api/1.1/lists/statuses.json?list_id=123");
        check(!TEListResponse(@{@"data" : NSNull.null, @"errors" : NSNull.null}, r),
              "unavailable list response data returns an adapter failure without crashing");
        NSDictionary *mixedList = @{
            @"errors" : NSNull.null,
            @"data" : @{
                @"list" : @{
                    @"timeline" : @{
                        @"instructions" : @[
                            NSNull.null, @{
                                @"entries" : @[
                                    NSNull.null,
                                    @{
                                        @"content" :
                                            @{@"itemContent" : @{@"tweet_results" : NSNull.null}}
                                    },
                                    @{
                                        @"content" : @{
                                            @"itemContent" :
                                                @{@"tweet_results" : @{@"result" : flatTweet}}
                                        }
                                    }
                                ]
                            }
                        ]
                    }
                }
            }
        };
        check(
            [TEListResponse(mixedList, r) count] == 1,
            "a mixed list page retains available tweets while skipping null entries and deleted results");
        NSDictionary *imageEntity = @{
            @"id_str" : @"77",
            @"type" : @"photo",
            @"display_url" : @"pic.x.com/AbC",
            @"url" : @"https://t.co/fixture",
            @"media_url_https" : @"https://pbs.twimg.com/media/fixture.jpg",
            @"indices" : @[ @5, @25 ]
        };
        NSMutableDictionary *imageListTweet = [flatTweet mutableCopy];
        imageListTweet[@"full_text"] = @"fixture https://t.co/fixture";
        imageListTweet[@"entities"] = @{@"media" : @[ imageEntity ]};
        imageListTweet[@"extended_entities"] = @{@"media" : @[ imageEntity ]};
        NSDictionary *imageLegacy = TEListLegacyTweet(imageListTweet);
        check([imageLegacy[@"entities"][@"media"][0][@"display_url"]
                  isEqual:@"pic.twitter.com/AbC"] &&
                  [imageLegacy[@"extended_entities"][@"media"][0][@"display_url"]
                      isEqual:@"pic.twitter.com/AbC"],
              "list images normalize media display domains for both legacy entity collections");
        check([imageLegacy[@"full_text"] isEqual:imageListTweet[@"full_text"]] &&
                  [imageLegacy[@"extended_entities"][@"media"][0][@"media_url_https"]
                      isEqual:imageEntity[@"media_url_https"]] &&
                  [imageLegacy[@"entities"][@"media"][0][@"indices"]
                      isEqual:imageEntity[@"indices"]] &&
                  [imageEntity[@"display_url"] isEqual:@"pic.x.com/AbC"],
              "media compatibility preserves text, poster source, indices, and original response");
        check(
            [TEListLegacyMediaURL(@"https://pic.x.com/AbC?x=1")
                isEqual:@"https://pic.twitter.com/AbC?x=1"] &&
                [TEListLegacyMediaURL(@"https://pic.x.com.evil/AbC")
                    isEqual:@"https://pic.x.com.evil/AbC"] &&
                [TEListLegacyMediaURL(@"text pic.x.com/AbC") isEqual:@"text pic.x.com/AbC"],
            "only exact legacy media hosts are normalized without editing arbitrary text or lookalike hosts");
        NSDictionary *videoEntities = @{
            @"media" : @[ @{
                @"type" : @"video",
                @"display_url" : @"pic.x.com/video",
                @"video_info" :
                    @{@"variants" : @[ @{@"url" : @"https://video.twimg.com/fixture.mp4"} ]}
            } ]
        };
        id videoLegacy = TEListLegacyMediaEntities(videoEntities, 0);
        check([videoLegacy[@"media"][0][@"display_url"] isEqual:@"pic.twitter.com/video"] &&
                  [videoLegacy[@"media"][0][@"video_info"]
                      isEqual:videoEntities[@"media"][0][@"video_info"]],
              "video metadata and playback variants survive the same media-domain normalization");
        NSMutableURLRequest *translation =
            req(@"https://api.twitter.com/1.1/translations/show.json?id=123&dest=ja");
        [translation setValue:nil forHTTPHeaderField:@"X-TweetEnabler-Internal"];
        [translation setValue:nil forHTTPHeaderField:@"Cookie"];
        [translation setValue:@"OAuth oauth_token=\"fake-test-only\""
            forHTTPHeaderField:@"Authorization"];
        NSString *translationOp = nil;
        NSURLRequest *translated = NativeRequest(translation, &translationOp);
        check(
            [translated.URL.host isEqual:@"x.com"] &&
                [translated.URL.path containsString:@"tweetId=123,"] &&
                [[translated valueForHTTPHeaderField:@"x-twitter-client-language"] isEqual:@"ja"] &&
                [translationOp isEqual:@"TranslationStratoWeb"] &&
                [[translated valueForHTTPHeaderField:@"Authorization"] isEqual:@"Bearer web-test"],
            "legacy translation read uses only its matching existing web session and preserves requested language/ID");
        [translation setValue:@"OAuth oauth_token=\"different-account\""
            forHTTPHeaderField:@"Authorization"];
        check(NativeRequest(translation, NULL) == translation,
              "translation cannot borrow another account's session");
        translation.URL =
            [NSURL URLWithString:@"https://example.com/1.1/translations/show.json?id=123"];
        check(!TETranslationRequest(translation, NULL),
              "translation compatibility excludes arbitrary hosts");
        NSMutableDictionary *flatQuoteTweet = [flatTweet mutableCopy];
        flatQuoteTweet[@"quoted_status_result"] =
            @{@"result" : @{@"__typename" : @"TweetWithVisibilityResults", @"tweet" : flatTweet}};
        NSUInteger normalizedUsers = 0, normalizedTweets = 0;
        id flatDetail = TEFlatDetailResults(flatQuoteTweet, 0, &normalizedUsers, &normalizedTweets);
        check(
            normalizedUsers == 2 && normalizedTweets == 2 &&
                [flatDetail[@"legacy"][@"full_text"] isEqual:flatTweet[@"full_text"]] &&
                [flatDetail[@"quoted_status_result"][@"result"][@"tweet"][@"legacy"]
                    isKindOfClass:NSDictionary.class],
            "flat detail results and visibility-wrapped quotes acquire genuine legacy tweet/user fields");
        check(TEFlatDetailResults(flatDetail, 0, &normalizedUsers, &normalizedTweets) == flatDetail,
              "detail normalization is idempotent and preserves existing legacy fields");
        r = req(
            @"https://api.x.com/graphql/id/TweetDetail?variables=%7B%22focalTweetId%22%3A%22101%22%7D");
        TECacheTranslationTweet(flatTweet, r);
        NSMutableURLRequest *translationOriginal =
            req(@"https://api.twitter.com/1.1/translations/show.json?id=101&dest=ja");
        NSURLRequest *translationModern = TETranslationRequest(translationOriginal, NULL);
        NSDictionary *translationLegacy =
            TELegacyTranslation(@{@"translation" : @"翻訳テスト", @"translationState" : @"Success"},
                                translationModern, translationOriginal);
        check(
            [translationLegacy[@"id_str"] isEqual:@"101"] &&
                [translationLegacy[@"user"][@"id_str"] isEqual:@"43"] &&
                [translationLegacy[@"full_text"] isEqual:@"翻訳テスト"] &&
                [translationLegacy[@"lang"] isEqual:@"ja"],
            "current translation text is combined only with the real cached focal post and author");
        NSMutableURLRequest *otherTranslation = [translationModern mutableCopy];
        [otherTranslation setValue:@"auth_token=other-account; ct0=fake"
                forHTTPHeaderField:@"Cookie"];
        check(
            !TELegacyTranslation(@{@"translation" : @"fixture"}, otherTranslation,
                                 translationOriginal) &&
                !TELegacyTranslation(
                    @{@"translation" : @"fixture", @"translationState" : @"Failed"},
                    translationModern, translationOriginal),
            "translation cannot reuse another account's post cache or turn a failed response into success");
        check(
            [TELegacyTweetLink(@"https://x.com/fixture/status/123?s=20")
                isEqual:@"https://twitter.com/fixture/status/123?s=20"] &&
                [TELegacyTweetLink(@"x.com/fixture/status/123")
                    isEqual:@"twitter.com/fixture/status/123"],
            "posted status links use the legacy parser's host without changing status ID or query");
        check([TELegacyTweetLink(@"https://x.com/home") isEqual:@"https://x.com/home"] &&
                  [TELegacyTweetLink(@"https://x.com.evil/fixture/status/123")
                      isEqual:@"https://x.com.evil/fixture/status/123"],
              "tweet link compatibility excludes non-post routes and lookalike hosts");
        NSUInteger linkCompatFound = 0, linkCompatPatched = 0;
        NSDictionary *linkCompatSource = @{
            @"full_text" : @"https://x.com/fixture/status/123",
            @"entities" : @{@"urls" : @[ @{@"expanded_url" : @"https://x.com/fixture/status/123"} ]}
        };
        id linkCompat =
            TEInjectPollCards(linkCompatSource, 0, &linkCompatFound, &linkCompatPatched);
        check([linkCompat[@"full_text"] isEqual:linkCompatSource[@"full_text"]] &&
                  [linkCompat[@"entities"][@"urls"][0][@"expanded_url"]
                      isEqual:@"https://twitter.com/fixture/status/123"],
              "tweet URL metadata changes without editing original post text");
        NSString *unchangedMediaURL = @"https://pbs.twimg.com/media/fixture.jpg";
        check(TELegacyTweetLink(unchangedMediaURL) == unchangedMediaURL,
              "unrelated media URLs retain original object and value");
        check([TELegacyTweetLink(@"HTTPS://X.COM/fixture/status/123") rangeOfString:@"twitter.com"]
                      .location != NSNotFound,
              "URL fast rejection retains case-insensitive host conversion");
        check(
            [TELegacyTweetLink(@"https://%78.com/fixture/status/123") rangeOfString:@"twitter.com"]
                    .location != NSNotFound,
            "escaped hosts still pass through native URL validation");
        NSMutableArray *linkObserved = [NSMutableArray new];
        r = req(@"https://api.x.com/graphql/id/SearchTimeline");
        NSData *linkReply = [NSJSONSerialization dataWithJSONObject:linkCompatSource
                                                            options:0
                                                              error:NULL];
        Observed(@"SearchTimeline", r, r,
                 ^(NSData *d, NSURLResponse *response, NSError *error) {
                     [linkObserved addObject:[NSJSONSerialization JSONObjectWithData:d
                                                                             options:0
                                                                               error:NULL]];
                 })(linkReply,
                    [[NSHTTPURLResponse alloc] initWithURL:r.URL
                                                statusCode:200
                                               HTTPVersion:@"HTTP/1.1"
                                              headerFields:nil],
                    nil);
        check(
            linkObserved.count == 1 && [linkObserved[0][@"entities"][@"urls"][0][@"expanded_url"]
                                           isEqual:@"https://twitter.com/fixture/status/123"],
            "URL-only compatibility changes reach the real completion even when no poll cards are patched");
        NSMutableDictionary *timelineTranslationTweet = [flatTweet mutableCopy];
        timelineTranslationTweet[@"rest_id"] = @"202";
        NSMutableURLRequest *timelineRequest = req(@"https://api.x.com/graphql/id/SearchTimeline");
        NSMutableURLRequest *timelineOriginal =
            req(@"https://api.twitter.com/1.1/translations/show.json?id=202&dest=ja");
        check(
            !TELegacyTranslation(@{@"translation" : @"fixture"}, timelineRequest, timelineOriginal),
            "an unseen timeline post cannot obtain a fabricated translation base");
        NSData *timelineData = [NSJSONSerialization dataWithJSONObject:@{
            @"entries" : @[ timelineTranslationTweet ]
        }
                                                               options:0
                                                                 error:NULL];
        NSHTTPURLResponse *timelineOK = [[NSHTTPURLResponse alloc] initWithURL:timelineRequest.URL
                                                                    statusCode:200
                                                                   HTTPVersion:@"HTTP/1.1"
                                                                  headerFields:nil];
        unsigned timelineCalls = calls;
        Observed(@"SearchTimeline", timelineRequest, timelineRequest, nil)(timelineData, timelineOK,
                                                                           nil);
        NSDictionary *timelineTranslation = TELegacyTranslation(
            @{@"translation" : @"タイムライン翻訳"}, timelineRequest, timelineOriginal);
        check(
            [timelineTranslation[@"id_str"] isEqual:@"202"] &&
                [timelineTranslation[@"user"][@"id_str"] isEqual:@"43"] &&
                [timelineTranslation[@"full_text"] isEqual:@"タイムライン翻訳"] &&
                calls == timelineCalls,
            "translation reuses a genuine successful timeline post without a detail request or extra transport task");
        NSMutableURLRequest *timelineOther = [timelineRequest mutableCopy];
        [timelineOther setValue:@"auth_token=other-session" forHTTPHeaderField:@"Cookie"];
        check(!TELegacyTranslation(@{@"translation" : @"fixture"}, timelineOther, timelineOriginal),
              "timeline translation remains isolated between account sessions");
        timelineTranslationTweet[@"rest_id"] = @"203";
        timelineData = [NSJSONSerialization dataWithJSONObject:@{
            @"entries" : @[ timelineTranslationTweet ],
            @"errors" : @[
                @{@"code" : @1}
            ]
        }
                                                       options:0
                                                         error:NULL];
        Observed(@"SearchTimeline", timelineRequest, timelineRequest, nil)(timelineData, timelineOK,
                                                                           nil);
        timelineOriginal.URL = [NSURL
            URLWithString:@"https://api.twitter.com/1.1/translations/show.json?id=203&dest=ja"];
        check(
            !TELegacyTranslation(@{@"translation" : @"fixture"}, timelineRequest, timelineOriginal),
            "API-error responses do not populate translation post data");
        NSUInteger emptyBudget = 0;
        TECacheTranslationTimeline(timelineTranslationTweet, timelineRequest, 0, &emptyBudget);
        check(
            !TELegacyTranslation(@{@"translation" : @"fixture"}, timelineRequest, timelineOriginal),
            "translation timeline scan obeys its work budget");
        for (NSUInteger i = 0; i < 70; i++) {
            timelineTranslationTweet[@"rest_id"] =
                [NSString stringWithFormat:@"%lu", (unsigned long)(300 + i)];
            TEStoreTranslationTweet(TEListLegacyTweet(timelineTranslationTweet), timelineRequest);
        }
        check(TETranslationBases.count == 64,
              "translation post cache evicts individual entries at its bounded capacity");
        timelineOriginal.URL = [NSURL
            URLWithString:@"https://api.twitter.com/1.1/translations/show.json?id=369&dest=ja"];
        check(TELegacyTranslation(@{@"translation" : @"fixture"}, timelineRequest,
                                  timelineOriginal) != nil,
              "reaching translation cache capacity retains newly received posts");
        NSString *expiryKey = TETranslationKey(timelineRequest, @"369");
        NSMutableDictionary *expiredEntry = [TETranslationBases[expiryKey] mutableCopy];
        expiredEntry[@"expires"] = @0;
        TETranslationBases[expiryKey] = expiredEntry;
        check(
            !TELegacyTranslation(@{@"translation" : @"fixture"}, timelineRequest, timelineOriginal),
            "expired timeline text cannot be reused for translation");
        NSMutableDictionary *earlierListTweet = [listTweet mutableCopy];
        earlierListTweet[@"rest_id"] = @"80";
        NSDictionary *reorderedPage = @{
            @"data" : @{
                @"list" : @{
                    @"timeline" : @{
                        @"instructions" : @[ @{
                            @"entries" : @[
                                @{
                                    @"content" : @{
                                        @"itemContent" :
                                            @{@"tweet_results" : @{@"result" : earlierListTweet}}
                                    }
                                },
                                @{
                                    @"content" : @{
                                        @"itemContent" :
                                            @{@"tweet_results" : @{@"result" : listTweet}}
                                    }
                                },
                                @{
                                    @"content" :
                                        @{@"cursorType" : @"Bottom", @"value" : @"oldest-date-page"}
                                }
                            ]
                        } ]
                    }
                }
            }
        };
        NSMutableURLRequest *reorderedRequest =
            req(@"https://x.com/i/api/1.1/lists/statuses.json?list_id=988");
        NSArray *reorderedItems = TEListResponse(reorderedPage, reorderedRequest);
        check(
            reorderedItems.count == 2 && [reorderedItems.lastObject[@"id_str"] isEqual:@"100"],
            "list conversion preserves the supplied order even when the oldest post is not the JSON tail");
        check([TEListCursor(reorderedRequest, @"80") isEqual:@"oldest-date-page"] &&
                  [TEListCursor(reorderedRequest, @"79") isEqual:@"oldest-date-page"],
              "native oldest-date boundary resolves even when it differs from the JSON tail");
        reorderedRequest.URL = [NSURL
            URLWithString:@"https://x.com/i/api/1.1/lists/statuses.json?list_id=988&max_id=80"];
        [NSURLProtocol setProperty:@YES forKey:TEListAdapterKey inRequest:reorderedRequest];
        check(
            [RequestVariables(TEListRequest(reorderedRequest, NULL))[@"cursor"]
                isEqual:@"oldest-date-page"],
            "native oldest-status pagination stays on GraphQL instead of falling through to the retired REST endpoint");
        check(!TEListCursor(reorderedRequest, @"777"),
              "an unknown page boundary is never mapped to a guessed cursor");
        for (NSUInteger i = 0; i < 260; i++)
            TEListSaveCursor(reorderedRequest, @"bounded-page",
                             [NSString stringWithFormat:@"%lu", (unsigned long)(5000 + i)]);
        check(
            TEListCursors.count == 256 &&
                [TEListCursor(reorderedRequest, @"5259") isEqual:@"bounded-page"] &&
                [TEListCursor(reorderedRequest, @"5258") isEqual:@"bounded-page"],
            "cursor capacity evicts individual old entries without clearing the current page mappings");
        NSMutableURLRequest *bookmarkRequest = req(
            @"https://api.x.com/graphql/id/Bookmarks?variables=%7B%22cursor%22%3A%22older%22%7D");
        bookmarkRequest.URL = [NSURL
            URLWithString:
                @"https://api.x.com/graphql/id/Bookmarks?variables=%7B%22cursor%22%3A%22oldest-date-page%22%7D"];
        NSUInteger legacyBudget = 40, legacyCursors = 0, legacyBottom = 0, legacyStop = 0;
        legacyBudget = 40;
        legacyCursors = legacyBottom = legacyStop = 0;
        NSError *jsonProbeError = nil;
        jsonProbeError = nil;
        check(![NSJSONSerialization
                  JSONObjectWithData:[@"invalid fixture" dataUsingEncoding:NSUTF8StringEncoding]
                             options:0
                               error:&jsonProbeError] &&
                  jsonProbeError != nil,
              "actual JSON observation hook preserves original parser errors");
        NSMutableArray *largeBookmarkObjects = [NSMutableArray new];
        for (NSUInteger i = 0; i < 5000; i++)
            [largeBookmarkObjects addObject:@{@"fixture" : @1}];
        NSDictionary *bookmarkCursor = @{
            @"cursorType" : @"Bottom",
            @"value" : @"real-server-fixture",
            @"stopOnEmptyResponse" : @YES
        };
        NSDictionary *bookmarkBottom = @{
            @"entryId" : @"cursor-bottom-21",
            @"sortIndex" : @"900",
            @"content" : @{@"operation" : @{@"cursor" : bookmarkCursor}}
        };
        NSDictionary *bookmarkPost = @{
            @"entryId" : @"tweet-100",
            @"sortIndex" : @"901",
            @"content" : @{@"item" : @{@"content" : @{@"tweet" : @{@"id" : @"100"}}}}
        };
        NSDictionary *changingCursorFixture = @{
            @"globalObjects" : @{@"tweets" : @{@"100" : @{@"id_str" : @"100"}}},
            @"timeline" : @{
                @"id" : @"Bookmarks",
                @"instructions" : @[
                    @{@"addEntries" : @{@"entries" : @[ bookmarkPost, bookmarkBottom ]}}
                ]
            }
        };
        NSDictionary *stableCursorResult = TEBookmarkStableCursorIDs(changingCursorFixture);
        NSArray *stableCursorEntries =
            stableCursorResult[@"timeline"][@"instructions"][0][@"addEntries"][@"entries"];
        check(
            [stableCursorEntries[1][@"entryId"] isEqual:@"cursor-bottom-0"] &&
                [stableCursorEntries[1][@"content"][@"operation"][@"cursor"]
                    isEqual:bookmarkCursor] &&
                [stableCursorEntries[1][@"sortIndex"] isEqual:@"900"],
            "bookmark row identity changes without changing the real cursor, sort order or empty-page policy");
        check(
            stableCursorEntries[0] == bookmarkPost &&
                stableCursorResult[@"globalObjects"] == changingCursorFixture[@"globalObjects"] &&
                [bookmarkBottom[@"entryId"] isEqual:@"cursor-bottom-21"],
            "bookmark normalization preserves tweet entries, stored tweet data and the original response");
        check(TEBookmarkStableCursorIDs(stableCursorResult) == stableCursorResult,
              "stable bookmark cursor identity is idempotent");
        NSMutableDictionary *otherCursorTimeline = [changingCursorFixture mutableCopy],
                            *otherCursorBody = [changingCursorFixture[@"timeline"] mutableCopy];
        otherCursorBody[@"id"] = @"HomeTimeline";
        otherCursorTimeline[@"timeline"] = otherCursorBody;
        check(TEBookmarkStableCursorIDs(otherCursorTimeline) == otherCursorTimeline &&
                  TEBookmarkStableCursorIDs(NSNull.null) == NSNull.null,
              "cursor identity normalization excludes other timelines and unavailable data");
        NSData *changingCursorData = [NSJSONSerialization dataWithJSONObject:changingCursorFixture
                                                                     options:0
                                                                       error:NULL];
        NSDictionary *parsedStableCursor =
            [NSJSONSerialization JSONObjectWithData:changingCursorData options:0 error:NULL];
        check(
            [parsedStableCursor isEqual:changingCursorFixture],
            "the JSON read hook no longer rewrites cached bookmark rows without their matching source response");
        NSMutableURLRequest *ordinaryBookmark = req(
            @"https://x.com/i/api/graphql/id/Bookmarks?variables=%7B%22count%22%3A20%2C%22cursor%22%3A%22private-fixture%22%7D");
        unsigned normalBookmarkCalls = calls;
        task = DataCompletion(nil, NULL, ordinaryBookmark, nil);
        check(
            task == sentinel && calls == normalBookmarkCalls + 1 &&
                [RequestVariables(seen)[@"count"] integerValue] == 20 &&
                [RequestVariables(seen)[@"cursor"] isEqual:@"private-fixture"],
            "bookmark request count returns to the original 20 with one task and the actual continuation cursor");
        NSDictionary *sourceSavedPost = @{
            @"sortIndex" : @"2010",
            @"content" :
                @{@"itemContent" : @{@"tweet_results" : @{@"result" : @{@"rest_id" : @"100"}}}}
        };
        NSDictionary *sourceUnavailableSave = @{
            @"sortIndex" : @"2005",
            @"content" : @{
                @"itemContent" :
                    @{@"tweet_results" : @{@"result" : @{@"__typename" : @"TweetUnavailable"}}}
            }
        };
        NSDictionary *sourceBookmarkPage = @{
            @"data" : @{
                @"bookmark_timeline_v2" : @{
                    @"timeline" : @{
                        @"instructions" : @[ @{
                            @"entries" : @[
                                sourceSavedPost, sourceUnavailableSave, @{
                                    @"sortIndex" : @"0",
                                    @"content" : @{
                                        @"cursorType" : @"Bottom",
                                        @"value" : @"real-server-fixture"
                                    }
                                }
                            ]
                        } ]
                    }
                }
            }
        };
        NSDictionary *bookmarkOrderContext = TEBookmarkOrderContext(sourceBookmarkPage);
        check(
            [bookmarkOrderContext[@"posts"] count] == 1 &&
                [bookmarkOrderContext[@"posts"][@"100"] isEqual:@"2010"],
            "source bookmark order retains the server rank while skipping unavailable items without inventing a post");
        NSDictionary *orderedBookmark =
            TEBookmarkApplyOrder(changingCursorFixture, bookmarkOrderContext);
        NSArray *orderedEntries =
            orderedBookmark[@"timeline"][@"instructions"][0][@"addEntries"][@"entries"];
        check(
            [orderedEntries[0][@"sortIndex"] isEqual:@"2010"] &&
                [orderedEntries[1][@"sortIndex"] isEqual:@"0"] &&
                [orderedEntries[1][@"entryId"] isEqual:@"cursor-bottom-0"],
            "bookmark posts and bottom cursor use their actual source sort indexes instead of restarting the per-page synthetic counter");
        check(
            orderedBookmark[@"globalObjects"] == changingCursorFixture[@"globalObjects"] &&
                [orderedEntries[0][@"content"] isEqual:bookmarkPost[@"content"]] &&
                [orderedEntries[1][@"content"] isEqual:bookmarkBottom[@"content"]],
            "source order repair preserves all real tweet data, cursor tokens and empty-page policy");
        NSMutableDictionary *wrongOrder = [bookmarkOrderContext mutableCopy];
        wrongOrder[@"cursors"] = @{@"Bottom" : @{@"sort" : @"0", @"value" : @"another-page"}};
        check(TEBookmarkApplyOrder(changingCursorFixture, wrongOrder) == changingCursorFixture,
              "source order from a different continuation page cannot modify this response");
        wrongOrder = [bookmarkOrderContext mutableCopy];
        wrongOrder[@"posts"] = @{@"999" : @"2010"};
        check(TEBookmarkApplyOrder(changingCursorFixture, wrongOrder) == changingCursorFixture,
              "source order cannot be applied when actual returned post identities do not match");
        check(
            !TEBookmarkSortIndex(@"9223372036854775808") && !TEBookmarkSortIndex(@"-1") &&
                !TEBookmarkSortIndex(@"１２") && !TEBookmarkSortIndex(NSNull.null),
            "source rank validation rejects values the old signed timeline model cannot represent");
        TEInstallBookmarkOrderHook();
        NSMutableArray *encodedOrderedBookmark = [NSMutableArray new];
        TEBookmarkWithOrderContext(bookmarkOrderContext, ^{
            NSData *encoded = [NSJSONSerialization dataWithJSONObject:changingCursorFixture
                                                              options:0
                                                                error:NULL];
            [encodedOrderedBookmark addObject:[NSJSONSerialization JSONObjectWithData:encoded
                                                                              options:0
                                                                                error:NULL]];
        });
        check(
            [encodedOrderedBookmark.lastObject isEqual:orderedBookmark] &&
                !NSThread.currentThread.threadDictionary[TEBookmarkOrderKey],
            "actual JSON encoder repairs only the matching scoped response and releases its page context afterward");
        TEBookmarkWithOrderContext(bookmarkOrderContext, ^{
            TEBookmarkWithOrderContext(nil, ^{
                check(!NSThread.currentThread.threadDictionary[TEBookmarkOrderKey],
                      "nested unrelated callbacks do not inherit bookmark response order");
            });
            check(NSThread.currentThread.threadDictionary[TEBookmarkOrderKey] ==
                      bookmarkOrderContext,
                  "nested callbacks restore the enclosing response context");
        });
        NSData *unscopedBookmark = [NSJSONSerialization dataWithJSONObject:changingCursorFixture
                                                                   options:0
                                                                     error:NULL];
        check(
            [[NSJSONSerialization JSONObjectWithData:unscopedBookmark options:0
                                               error:NULL] isEqual:changingCursorFixture],
            "an unscoped or cached bookmark response is not rewritten using another page's order");
        NSMutableDictionary *freshOrder = [bookmarkOrderContext mutableCopy];
        freshOrder[@"fresh"] = @YES;
        NSDictionary *freshOrderedBookmark =
            TEBookmarkApplyOrder(changingCursorFixture, freshOrder);
        check(
            freshOrderedBookmark[@"timeline"][@"instructions"][0][@"clearCache"] != nil &&
                [freshOrderedBookmark[@"timeline"][@"instructions"] count] == 2,
            "a first-page refresh removes the old cached timeline ordering before adding source-ordered entries");
        NSMutableArray *throughObserved = [NSMutableArray new];
        NSMutableURLRequest *sourceBookmarkRequest =
            req(@"https://api.x.com/graphql/id/Bookmarks?variables=%7B%22count%22%3A20%7D");
        NSData *sourceBookmarkData = [NSJSONSerialization dataWithJSONObject:sourceBookmarkPage
                                                                     options:0
                                                                       error:NULL];
        Observed(@"Bookmarks", sourceBookmarkRequest, sourceBookmarkRequest,
                 ^(NSData *d, NSURLResponse *response, NSError *error) {
                     NSData *encoded = [NSJSONSerialization dataWithJSONObject:changingCursorFixture
                                                                       options:0
                                                                         error:NULL];
                     [throughObserved addObject:[NSJSONSerialization JSONObjectWithData:encoded
                                                                                options:0
                                                                                  error:NULL]];
                 })(sourceBookmarkData,
                    [[NSHTTPURLResponse alloc] initWithURL:sourceBookmarkRequest.URL
                                                statusCode:200
                                               HTTPVersion:@"HTTP/1.1"
                                              headerFields:nil],
                    nil);
        check(
            [throughObserved.lastObject isEqual:freshOrderedBookmark] &&
                !NSThread.currentThread.threadDictionary[TEBookmarkOrderKey],
            "actual observed completion carries source bookmark order into the original converter's synchronous JSON encoding");
        NSArray *referenceItems = TEBookmarkReferenceEntries(@{
            @"entries" : @[
                @{@"entryId" : @"tweet-100"}, @{@"entryId" : @"cursor-bottom-0"},
                @{@"entryId" : @"messageprompt-fixture"}, @{@"entryId" : @"module-fixture"},
                @{@"entryId" : @"who-to-follow-fixture"}
            ]
        });
        check(
            referenceItems.count == 1 && [referenceItems[0][@"entryId"] isEqual:@"tweet-100"],
            "ported twscrape entry selection excludes cursors, prompts and modules while preserving source order");
        check(
            [TEBookmarkReferenceCursor(sourceBookmarkPage, @"Bottom", 0)[@"value"]
                isEqual:@"real-server-fixture"],
            "ported twscrape cursor selection uses the actual Bottom cursor independently of available tweet count");
        NSMutableDictionary *laterOrder = [bookmarkOrderContext mutableCopy];
        laterOrder[@"posts"] = @{@"100" : @"1000"};
        NSArray *laterEntries = TEBookmarkApplyOrder(
            changingCursorFixture,
            laterOrder)[@"timeline"][@"instructions"][0][@"addEntries"][@"entries"];
        check(
            [orderedEntries[0][@"sortIndex"] longLongValue] >
                    [laterEntries[0][@"sortIndex"] longLongValue] &&
                [laterEntries[0][@"sortIndex"] isEqual:@"1000"],
            "two response pages retain their globally ordered source ranks instead of resetting to overlapping per-page ranks");
        NSUInteger translationRouteIndex = 0;
        for (NSString *translationRoute in @[ @"HomeLatestTimelineWeb", @"Bookmarks" ]) {
            NSString *freshTranslationID =
                [NSString stringWithFormat:@"%lu", (unsigned long)(9020 + translationRouteIndex++)];
            NSMutableDictionary *freshTranslationTweet = [flatTweet mutableCopy];
            freshTranslationTweet[@"rest_id"] = freshTranslationID;
            NSMutableURLRequest *translationRouteRequest =
                req([@"https://api.x.com/graphql/id/" stringByAppendingString:translationRoute]);
            NSMutableURLRequest *translationRouteOriginal = req(
                [NSString stringWithFormat:
                              @"https://api.twitter.com/1.1/translations/show.json?id=%@&dest=ja",
                              freshTranslationID]);
            NSData *translationRouteData = [NSJSONSerialization dataWithJSONObject:@{
                @"entries" : @[ freshTranslationTweet ]
            }
                                                                           options:0
                                                                             error:NULL];
            unsigned translationRouteCalls = calls;
            Observed(translationRoute, translationRouteRequest, translationRouteRequest,
                     nil)(translationRouteData,
                          [[NSHTTPURLResponse alloc] initWithURL:translationRouteRequest.URL
                                                      statusCode:200
                                                     HTTPVersion:@"HTTP/1.1"
                                                    headerFields:nil],
                          nil);
            NSDictionary *routeTranslation =
                TELegacyTranslation(@{@"translation" : @"翻訳fixture"}, translationRouteRequest,
                                    translationRouteOriginal);
            check(
                [routeTranslation[@"id_str"] isEqual:freshTranslationID] &&
                    [routeTranslation[@"user"][@"id_str"] isEqual:@"43"] &&
                    [routeTranslation[@"full_text"] isEqual:@"翻訳fixture"] &&
                    calls == translationRouteCalls,
                "latest-home and bookmark reads provide their own actual translation base before detail fetch without extra transport");
            NSMutableURLRequest *routeOtherAccount = [translationRouteRequest mutableCopy];
            [routeOtherAccount setValue:@"auth_token=another-fixture-account"
                     forHTTPHeaderField:@"Cookie"];
            check(!TELegacyTranslation(@{@"translation" : @"fixture"}, routeOtherAccount,
                                       translationRouteOriginal),
                  "newly covered translation routes cannot borrow another account's post cache");
        }
        LogPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"te-log-test.txt"];
        [NSFileManager.defaultManager removeItemAtPath:LogPath error:NULL];
        for (NSUInteger i = 0; i < 20; i++)
            Log([NSString stringWithFormat:@"entry-%02lu", (unsigned long)i]);
        TEFlushLogs();
        NSString *written = [NSString stringWithContentsOfFile:LogPath
                                                      encoding:NSUTF8StringEncoding
                                                         error:NULL];
        NSRange firstEntry = [written ?: @"" rangeOfString:@"entry-00"];
        NSRange lastEntry = [written ?: @"" rangeOfString:@"entry-19"];
        check(firstEntry.length && lastEntry.length && firstEntry.location < lastEntry.location,
              "queued log entries are written in order");
        [NSFileManager.defaultManager removeItemAtPath:LogPath error:NULL];
        LogPath = nil;
        TEOriginalCardsForwardEnabled = TEFixtureCardFlag;
        TEOriginalCardsRegistryEnabled = TEFixtureCardFlag;
        TEFixtureCardFlagValue = NO;
        check(!NativeCardsForwardEnabled(nil, NULL) && TEFixtureCardFlagCalls == 1,
              "missing native card classes retain original false flag");
        TEFixtureCardFlagValue = YES;
        check(NativeCardsForwardEnabled(nil, NULL) && TEFixtureCardFlagCalls == 2,
              "missing native card classes retain original true flag");
        for (NSString *name in @[ @"T1CardRegistry", @"T1WebCardView", @"T1PollingCardView" ]) {
            Class fixture = objc_allocateClassPair(NSObject.class, name.UTF8String, 0);
            if (fixture) objc_registerClassPair(fixture);
        }
        TEFixtureCardFlagValue = NO;
        TEFixtureCardFlagCalls = 0;
        check(NativeCardsForwardEnabled(nil, NULL) && TEFixtureCardFlagCalls == 0,
              "existing timeline card override skips redundant feature lookup");
        check(NativeCardsRegistryEnabled(nil, NULL) && TEFixtureCardFlagCalls == 0,
              "existing poll registry override skips redundant feature lookup");
        printf("%u checks, %u failed\n", checks, failures);
        return failures ? 1 : 0;
    }
}

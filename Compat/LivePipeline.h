// Current source: mautrix/twitter pkg/twittermeow/data/endpoints/endpoints.go.
// Keep the existing web session and the app's own LivePipeline-Session header.
static NSURLRequest *TEPipelineRequest(NSURLRequest *source, NSString **operation) {
    if (![source.URL.scheme isEqual:@"https"] ||
        ![@[ @"x.com", @"api.x.com", @"api.twitter.com" ]
            containsObject:source.URL.host.lowercaseString])
        return nil;
    NSString *path = TECanonicalRESTPath(source.URL.path);
    BOOL events = [source.HTTPMethod isEqual:@"GET"] && [path isEqual:@"/1.1/live_pipeline/events"];
    BOOL update = [source.HTTPMethod isEqual:@"POST"] &&
                  [path isEqual:@"/1.1/live_pipeline/update_subscriptions"];
    if (!events && !update) return nil;
    NSDictionary *context = TEExistingWebSession(source);
    if (!context) return nil;
    NSMutableURLRequest *out = [source mutableCopy];
    NSURLComponents *url = [NSURLComponents componentsWithURL:source.URL
                                      resolvingAgainstBaseURL:NO];
    url.host = @"api.x.com";
    url.path = events ? @"/live_pipeline/events" : @"/1.1/live_pipeline/update_subscriptions";
    if (!url.URL) return nil;
    out.URL = url.URL;
    [out setValue:TEAutomaticClientHeader(out) forHTTPHeaderField:@"x-client-transaction-id"];
    [out setValue:nil forHTTPHeaderField:@"Host"];
    [out setValue:context[@"cookie"] forHTTPHeaderField:@"Cookie"];
    [out setValue:context[@"csrf"] forHTTPHeaderField:@"x-csrf-token"];
    [out setValue:context[@"bearer"] forHTTPHeaderField:@"Authorization"];
    [out setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
    [out setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [NSURLProtocol setProperty:@YES forKey:AppliedKey inRequest:out];
    if (operation) *operation = @"LivePipelineClientWeb";
    return out;
}
static NSString *TEPipelineErrorLabels(id obj) {
    NSMutableSet *labels = [NSMutableSet set];
    id errors = [obj isKindOfClass:NSDictionary.class] ? obj[@"errors"] : nil;
    if ([errors isKindOfClass:NSArray.class])
        for (id item in errors) {
            id message = [item isKindOfClass:NSDictionary.class] ? item[@"message"] : nil;
            if (![message isKindOfClass:NSString.class]) continue;
            for (NSString *word in @[
                     @"session", @"topic", @"permission", @"unsupported", @"expired", @"disabled",
                     @"rate", @"stream", @"parameter", @"missing", @"invalid", @"limit"
                 ]) {
                if ([message rangeOfString:word options:NSCaseInsensitiveSearch].location !=
                    NSNotFound)
                    [labels addObject:word];
            }
        }
    return [[labels.allObjects sortedArrayUsingSelector:@selector(compare:)]
        componentsJoinedByString:@","];
}

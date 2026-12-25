// Poll card creation/voting lives on caps.x.com, outside the API host family.
// A legacy OAuth request may use only a matching in-process web session.
static pthread_mutex_t TECardLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary *TECardSessions;
static NSString *TECardCookieToken(NSURLRequest *r) {
    for (NSString *piece in
         [[r valueForHTTPHeaderField:@"Cookie"] componentsSeparatedByString:@";"]) {
        NSString *part =
            [piece stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([part hasPrefix:@"auth_token="] && part.length > 11)
            return [part substringFromIndex:11];
    }
    return nil;
}
static NSString *TECardSessionKey(NSString *token) {
    if (!token.length || token.length > 2048) return nil;
    NSData *data = [token dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *key = [NSMutableString string];
    for (NSUInteger i = 0; i < sizeof(digest); i++)
        [key appendFormat:@"%02x", digest[i]];
    return key;
}
static void TECaptureCardSession(NSURLRequest *r) {
    if (![r.URL.scheme isEqual:@"https"] || ![r.URL.host isEqual:@"x.com"] ||
        ![[r valueForHTTPHeaderField:@"X-TweetEnabler-Internal"] isEqual:@"1"] || !SessionCookie(r))
        return;
    NSString *bearer = [r valueForHTTPHeaderField:@"Authorization"],
             *csrf = [r valueForHTTPHeaderField:@"x-csrf-token"],
             *key = TECardSessionKey(TECardCookieToken(r));
    if (!key || ![bearer hasPrefix:@"Bearer "] || [bearer isEqual:NativeBearer] || !csrf.length)
        return;
    pthread_mutex_lock(&TECardLock);
    if (!TECardSessions) TECardSessions = [NSMutableDictionary dictionary];
    if (TECardSessions.count >= 16 && !TECardSessions[key]) [TECardSessions removeAllObjects];
    TECardSessions[key] = @{
        @"cookie" : [r valueForHTTPHeaderField:@"Cookie"],
        @"csrf" : csrf,
        @"bearer" : bearer,
        @"expires" : @(NSDate.date.timeIntervalSince1970 + 3600)
    };
    pthread_mutex_unlock(&TECardLock);
}
static NSString *TECardOAuthToken(NSString *authorization) {
    if (![authorization hasPrefix:@"OAuth "] || authorization.length > 16384) return nil;
    for (NSString *piece in
         [[authorization substringFromIndex:6] componentsSeparatedByString:@","]) {
        NSString *part =
            [piece stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([part hasPrefix:@"oauth_token=\""] && [part hasSuffix:@"\""] && part.length > 14) {
            NSString *value = [part substringWithRange:NSMakeRange(13, part.length - 14)];
            return value.stringByRemovingPercentEncoding;
        }
    }
    return nil;
}
static NSDictionary *TEExistingWebSession(NSURLRequest *source) {
    NSString *authorization = [source valueForHTTPHeaderField:@"Authorization"];
    BOOL marked = [[source valueForHTTPHeaderField:@"X-TweetEnabler-Internal"] isEqual:@"1"] &&
                  SessionCookie(source);
    if (marked && [authorization hasPrefix:@"Bearer "] && ![authorization isEqual:NativeBearer]) {
        NSString *csrf = [source valueForHTTPHeaderField:@"x-csrf-token"];
        if (csrf.length)
            return @{
                @"cookie" : [source valueForHTTPHeaderField:@"Cookie"],
                @"csrf" : csrf,
                @"bearer" : authorization
            };
    }
    NSString *key =
        TECardSessionKey(marked ? TECardCookieToken(source) : TECardOAuthToken(authorization));
    if (!key) return nil;
    pthread_mutex_lock(&TECardLock);
    NSDictionary *entry = TECardSessions[key];
    NSDictionary *context =
        [entry[@"expires"] doubleValue] > NSDate.date.timeIntervalSince1970 ? entry : nil;
    pthread_mutex_unlock(&TECardLock);
    return context;
}
static NSURLRequest *TECardRequest(NSURLRequest *source, NSString **operation) {
    if (![source.URL.scheme isEqual:@"https"] ||
        ![@[ @"caps.twitter.com", @"caps.x.com" ] containsObject:source.URL.host.lowercaseString])
        return nil;
    BOOL create =
        [source.URL.path isEqual:@"/v2/cards/create.json"] && [source.HTTPMethod isEqual:@"POST"];
    BOOL vote = [source.URL.path isEqual:@"/v2/capi/passthrough/1"] &&
                [@[ @"GET", @"POST" ] containsObject:source.HTTPMethod];
    if (!create && !vote) return nil;
    NSDictionary *context = TEExistingWebSession(source);
    if (!context) return nil;
    NSMutableURLRequest *out = [source mutableCopy];
    NSURLComponents *u = [NSURLComponents componentsWithURL:source.URL resolvingAgainstBaseURL:NO];
    u.host = @"caps.x.com";
    if (!u.URL) return nil;
    out.URL = u.URL;
    if (context) {
        [out setValue:context[@"cookie"] forHTTPHeaderField:@"Cookie"];
        [out setValue:context[@"csrf"] forHTTPHeaderField:@"x-csrf-token"];
        [out setValue:context[@"bearer"] forHTTPHeaderField:@"Authorization"];
        [out setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
    }
    [out setValue:nil forHTTPHeaderField:@"Host"];
    [out setValue:TEAutomaticClientHeader(out) forHTTPHeaderField:@"x-client-transaction-id"];
    [out setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [NSURLProtocol setProperty:@YES forKey:AppliedKey inRequest:out];
    if (operation) *operation = create ? @"PollCreateClientWeb" : @"PollCAPIClientWeb";
    return out;
}

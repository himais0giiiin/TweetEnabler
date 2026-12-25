// Only bridge the legacy translation read using this account's existing session.
#include <float.h>
static pthread_mutex_t TETranslationLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary *TETranslationBases;
static NSString *TETranslationKey(NSURLRequest *request, NSString *ident) {
    NSString *scope = TECardSessionKey(TECardCookieToken(request));
    return scope && TEListNumeric(ident) ? [scope stringByAppendingFormat:@"|%@", ident] : nil;
}
static id TETranslationFocalTweet(id value, NSString *ident, NSUInteger depth) {
    if (!ident.length || depth > 35) return nil;
    if ([value isKindOfClass:NSDictionary.class]) {
        if ([value[@"rest_id"] isEqual:ident] &&
            ([value[@"__typename"] isEqual:@"Tweet"] ||
             [value[@"full_text"] isKindOfClass:NSString.class]))
            return value;
        for (id key in value) {
            id found = TETranslationFocalTweet(value[key], ident, depth + 1);
            if (found) return found;
        }
    } else if ([value isKindOfClass:NSArray.class])
        for (id item in value) {
            id found = TETranslationFocalTweet(item, ident, depth + 1);
            if (found) return found;
        }
    return nil;
}
static void TEStoreTranslationTweet(NSDictionary *legacy, NSURLRequest *request) {
    NSString *key = TETranslationKey(request, legacy[@"id_str"]);
    if (!key || ![legacy[@"user"] isKindOfClass:NSDictionary.class]) return;
    // Kept as JSON text: 64 expanded posts would hold megabytes for ten minutes.
    NSData *packed = [NSJSONSerialization isValidJSONObject:legacy]
                         ? [NSJSONSerialization dataWithJSONObject:legacy options:0 error:NULL]
                         : nil;
    if (!packed) return;
    pthread_mutex_lock(&TETranslationLock);
    if (!TETranslationBases) TETranslationBases = [NSMutableDictionary new];
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    for (NSString *candidate in [TETranslationBases allKeys])
        if ([TETranslationBases[candidate][@"expires"] doubleValue] <= now)
            [TETranslationBases removeObjectForKey:candidate];
    if (TETranslationBases.count >= 64 && !TETranslationBases[key]) {
        NSString *oldest = nil;
        double expiry = DBL_MAX;
        for (NSString *candidate in TETranslationBases) {
            double stamp = [TETranslationBases[candidate][@"expires"] doubleValue];
            if (stamp < expiry) {
                oldest = candidate;
                expiry = stamp;
            }
        }
        if (oldest) [TETranslationBases removeObjectForKey:oldest];
    }
    TETranslationBases[key] = @{@"tweet" : packed, @"expires" : @(now + 600)};
    pthread_mutex_unlock(&TETranslationLock);
}
static void TECacheTranslationTweet(id response, NSURLRequest *request) {
    NSDictionary *vars = RequestVariables(request);
    id ident = vars[@"focalTweetId"] ?: vars[@"tweetId"];
    if (![ident isKindOfClass:NSString.class]) return;
    NSDictionary *legacy = TEListLegacyTweet(TETranslationFocalTweet(response, ident, 0));
    if (legacy) TEStoreTranslationTweet(legacy, request);
}
// Reuse posts already returned by the requested timeline; never fetch missing text.
static void TECacheTranslationTimeline(id value, NSURLRequest *request, NSUInteger depth,
                                       NSUInteger *budget) {
    if (depth > 35 || !*budget) return;
    (*budget)--;
    if ([value isKindOfClass:NSDictionary.class]) {
        if ([value[@"__typename"] isEqual:@"Tweet"]) {
            NSDictionary *legacy = TEListLegacyTweet(value);
            if (legacy) TEStoreTranslationTweet(legacy, request);
        }
        for (id key in value) {
            if (!*budget) break;
            TECacheTranslationTimeline(value[key], request, depth + 1, budget);
        }
    } else if ([value isKindOfClass:NSArray.class])
        for (id item in value) {
            if (!*budget) break;
            TECacheTranslationTimeline(item, request, depth + 1, budget);
        }
}
static BOOL TETranslationTimelineOperation(NSString *op) {
    return [@[
        @"HomeTimelineWeb", @"HomeLatestTimelineWeb", @"Bookmarks", @"SearchTimeline",
        @"UserTweets", @"UserRepliesTimeline", @"UserMedia", @"LegacyListTimeline", @"TweetDetail"
    ] containsObject:op];
}
static NSDictionary *TELegacyTranslation(id response, NSURLRequest *request,
                                         NSURLRequest *original) {
    if (![response isKindOfClass:NSDictionary.class] ||
        [response[@"translationState"] isEqual:@"Failed"] ||
        ![response[@"translation"] isKindOfClass:NSString.class] ||
        ![response[@"translation"] length])
        return nil;
    NSDictionary *params = TEListParameters(original);
    NSString *key = TETranslationKey(request, params[@"id"]);
    if (!key) return nil;
    pthread_mutex_lock(&TETranslationLock);
    NSDictionary *entry = TETranslationBases[key];
    NSData *packed =
        [entry[@"expires"] doubleValue] > NSDate.date.timeIntervalSince1970 ? entry[@"tweet"] : nil;
    pthread_mutex_unlock(&TETranslationLock);
    NSDictionary *base =
        packed ? [NSJSONSerialization JSONObjectWithData:packed options:0 error:NULL] : nil;
    if (!base) return nil;
    NSMutableDictionary *out = [base mutableCopy];
    NSString *text = response[@"translation"];
    out[@"text"] = text;
    out[@"full_text"] = text;
    out[@"display_text_range"] = @[ @0, @(text.length) ];
    out[@"truncated"] = @NO;
    if ([params[@"dest"] isKindOfClass:NSString.class]) out[@"lang"] = params[@"dest"];
    out[@"entities"] =
        [response[@"entities"] isKindOfClass:NSDictionary.class] ? response[@"entities"] : @{};
    [out removeObjectForKey:@"extended_entities"];
    return out;
}
static NSURLRequest *TETranslationRequest(NSURLRequest *source, NSString **operation) {
    if (![source.URL.scheme isEqual:@"https"] || ![source.HTTPMethod isEqual:@"GET"] ||
        ![@[ @"x.com", @"api.x.com", @"api.twitter.com" ]
            containsObject:source.URL.host.lowercaseString] ||
        ![@[ @"/1.1/translations/show.json", @"/i/api/1.1/translations/show.json" ]
            containsObject:source.URL.path])
        return nil;
    NSDictionary *context = TEExistingWebSession(source);
    if (!context) {
        Log(@"translation session_available=0");
        return nil;
    }
    NSDictionary *params = TEListParameters(source);
    NSString *ident = params[@"id"], *language = params[@"dest"];
    NSCharacterSet *badLanguage = [[NSCharacterSet
        characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-"]
        invertedSet];
    if (!TEListNumeric(ident) || !language.length || language.length > 16 ||
        [language rangeOfCharacterFromSet:badLanguage].location != NSNotFound)
        return nil;
    NSMutableURLRequest *out = [source mutableCopy];
    NSURLComponents *url = [NSURLComponents componentsWithURL:source.URL
                                      resolvingAgainstBaseURL:NO];
    url.host = @"x.com";
    url.path = [NSString
        stringWithFormat:
            @"/i/api/1.1/strato/column/None/tweetId=%@,destinationLanguage=None,translationSource=Some(Google),feature=None,timeout=None,onlyCached=None/translation/service/translateTweet",
            ident];
    url.query = nil;
    if (!url.URL) return nil;
    out.URL = url.URL;
    [out setValue:language.lowercaseString forHTTPHeaderField:@"x-twitter-client-language"];
    [out setValue:context[@"cookie"] forHTTPHeaderField:@"Cookie"];
    [out setValue:context[@"csrf"] forHTTPHeaderField:@"x-csrf-token"];
    [out setValue:context[@"bearer"] forHTTPHeaderField:@"Authorization"];
    [out setValue:@"OAuth2Session" forHTTPHeaderField:@"X-Twitter-Auth-Type"];
    [out setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
    [out setValue:nil forHTTPHeaderField:@"Host"];
    [out setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [out setValue:TEAutomaticClientHeader(out) forHTTPHeaderField:@"x-client-transaction-id"];
    [NSURLProtocol setProperty:@YES forKey:AppliedKey inRequest:out];
    if (operation) *operation = @"TranslationStratoWeb";
    return out;
}

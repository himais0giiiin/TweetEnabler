#pragma once
// Builds the GraphQL requests (URL, variables, features, Web session headers).
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import "OperationData.h"
#import "RequestMetadata.h"
#import "WebSessionInput.h"
static NSString *const TECoreWebBearer =
    @"Bearer AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA";
static NSString *TECoreEncode(NSString *value) {
    return
        [value stringByAddingPercentEncodingWithAllowedCharacters:
                   [NSCharacterSet
                       characterSetWithCharactersInString:
                           @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"]];
}
static BOOL TECoreSafeHeaderValue(id value) {
    if (![value isKindOfClass:NSString.class] || ![value length] || [value length] > 4096)
        return NO;
    for (NSUInteger i = 0; i < [value length]; i++) {
        unichar c = [value characterAtIndex:i];
        if (c < 0x21 || c > 0x7e || c == 34 || c == 44 || c == 59 || c == 92) return NO;
    }
    return YES;
}

static BOOL TECoreApplyWebSession(NSMutableURLRequest *request, NSDictionary *session) {
    NSString *token = session[@"auth_token"], *csrf = session[@"ct0"];
    if (!TEWebAuthTokenShape(token)) return NO;
    // Tweak.xm does the same: a per-request nonce for older records without ct0.
    if (!csrf || ([csrf isKindOfClass:NSString.class] && !csrf.length)) {
        unsigned char bytes[16];
        if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) return NO;
        NSMutableString *nonce = [NSMutableString new];
        for (NSUInteger i = 0; i < sizeof(bytes); i++)
            [nonce appendFormat:@"%02x", bytes[i]];
        csrf = nonce;
    }
    if (!TECoreSafeHeaderValue(csrf)) return NO;
    request.HTTPShouldHandleCookies = NO;
    [request setValue:TECoreWebBearer forHTTPHeaderField:@"Authorization"];
    [request setValue:[NSString stringWithFormat:@"auth_token=%@; ct0=%@", token, csrf]
        forHTTPHeaderField:@"Cookie"];
    [request setValue:csrf forHTTPHeaderField:@"x-csrf-token"];
    [request setValue:@"OAuth2Session" forHTTPHeaderField:@"x-twitter-auth-type"];
    [request setValue:@"yes" forHTTPHeaderField:@"x-twitter-active-user"];
    [request setValue:TEPreferredClientLanguage(request) forHTTPHeaderField:@"x-twitter-client-language"];
    [request setValue:@"https://x.com" forHTTPHeaderField:@"Origin"];
    [request setValue:@"https://x.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"cors" forHTTPHeaderField:@"sec-fetch-mode"];
    [request setValue:@"empty" forHTTPHeaderField:@"sec-fetch-dest"];
    [request setValue:[request.URL.host isEqual:@"x.com"] ? @"same-origin" : @"same-site"
        forHTTPHeaderField:@"sec-fetch-site"];
    [request setValue:
                 @"Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
    [request setValue:nil forHTTPHeaderField:@"X-Twitter-Client"];
    [request setValue:nil forHTTPHeaderField:@"X-Twitter-Client-Version"];
    [request setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    return YES;
}
static NSMutableURLRequest *TECoreGraphQLRequest(NSURLRequest *original, NSString *operation,
                                                       NSDictionary *variables,
                                                       NSDictionary *preferences,
                                                       NSDictionary *session, BOOL mutation) {
    NSArray *definition = TECoreOperations()[operation];
    if (!definition || ![variables isKindOfClass:NSDictionary.class] ||
        ![NSJSONSerialization isValidJSONObject:variables])
        return nil;
    id queryId = preferences[definition[0]];
    if (![queryId isKindOfClass:NSString.class] || ![queryId length]) queryId = definition[1];
    NSCharacterSet *allowed =
        [NSCharacterSet characterSetWithCharactersInString:
                            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"];
    if ([queryId length] > 128 ||
        [queryId rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound)
        return nil;
    NSString *url =
        [NSString stringWithFormat:@"https://x.com/i/api/graphql/%@/%@", queryId, operation];
    NSDictionary *features = TECoreFeatures(preferences);
    if ([operation isEqual:@"TweetResultByRestId"] &&
        [preferences[@"show_features"] isKindOfClass:NSString.class]) {
        id override =
            [NSJSONSerialization JSONObjectWithData:[preferences[@"show_features"]
                                                        dataUsingEncoding:NSUTF8StringEncoding]
                                            options:0
                                              error:NULL];
        if ([override isKindOfClass:NSDictionary.class]) features = override;
    }
    NSMutableDictionary *payload = [@{
        @"variables" : variables,
        @"features" : features,
        @"fieldToggles" : TECoreFieldToggles()
    } mutableCopy];
    NSMutableURLRequest *request = original ? [original mutableCopy] : [NSMutableURLRequest new];
    request.HTTPBodyStream = nil;
    request.HTTPBody = nil;
    [NSURLProtocol removePropertyForKey:TECoreOriginalBodyKey inRequest:request];
    [NSURLProtocol removePropertyForKey:TECoreOriginalFileKey inRequest:request];
    [request setValue:nil forHTTPHeaderField:@"Content-Length"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    if (mutation) {
        payload[@"queryId"] = queryId;
        request.HTTPMethod = @"POST";
        request.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
        if (!request.HTTPBody) return nil;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    } else {
        NSMutableArray *query = [NSMutableArray new];
        for (NSString *key in @[ @"variables", @"features", @"fieldToggles" ]) {
            NSData *data = [NSJSONSerialization dataWithJSONObject:payload[key]
                                                           options:0
                                                             error:NULL];
            if (!data) return nil;
            NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            [query addObject:[NSString stringWithFormat:@"%@=%@", key, TECoreEncode(json)]];
        }
        url = [url stringByAppendingFormat:@"?%@", [query componentsJoinedByString:@"&"]];
        request.HTTPMethod = @"GET";
        [request setValue:nil forHTTPHeaderField:@"Content-Type"];
    }
    request.URL = [NSURL URLWithString:url];
    return request.URL && TECoreApplyWebSession(request, session) ? request : nil;
}

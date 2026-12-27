// TELogin.h - Web session (auth_token + ct0) login emulation for /auth/1/xauth_password.json
// and transparent Web-session request signing / CSRF refresh.

#import <Foundation/Foundation.h>
#import "TEConfig.h"
#import "TELog.h"

static NSString *const kTEWebUserAgent =
    @"Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1";

static inline NSString *TEExtractCookieValue(NSString *cookieHeader, NSString *name) {
    if (![cookieHeader isKindOfClass:[NSString class]] || !cookieHeader.length) return nil;
    NSString *prefix = [name stringByAppendingString:@"="];
    // Split on ';' and ',' (Set-Cookie headers can be comma-joined by Foundation).
    NSCharacterSet *seps = [NSCharacterSet characterSetWithCharactersInString:@";,"];
    for (NSString *part in [cookieHeader componentsSeparatedByCharactersInSet:seps]) {
        NSString *t = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([t hasPrefix:prefix]) {
            NSString *val = [t substringFromIndex:prefix.length];
            val = [val stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"'"]];
            if (val.length) return val;
        }
    }
    return nil;
}

static inline NSString *TEExtractCt0FromResponse(NSURLResponse *resp) {
    if (![resp isKindOfClass:[NSHTTPURLResponse class]]) return nil;
    NSDictionary *headers = [(NSHTTPURLResponse *)resp allHeaderFields];
    for (NSString *k in headers) {
        if ([k.lowercaseString isEqualToString:@"set-cookie"]) {
            NSString *v = TEExtractCookieValue(headers[k], @"ct0");
            if (v.length >= 16) return v;
        }
    }
    return nil;
}

static inline NSString *TEGenerateRandomHex(NSUInteger byteLen) {
    uint8_t buf[32];
    if (byteLen > sizeof(buf)) byteLen = sizeof(buf);
    arc4random_buf(buf, byteLen);
    NSMutableString *hex = [NSMutableString stringWithCapacity:byteLen * 2];
    for (NSUInteger i = 0; i < byteLen; i++) [hex appendFormat:@"%02x", buf[i]];
    return hex;
}

// Parses auth_token (and optional ct0) from a raw token string or Cookie header snippet.
static inline BOOL TEParseAuthTokenInput(NSString *input, NSString **outAuthToken, NSString **outCt0) {
    if (![input isKindOfClass:[NSString class]]) return NO;
    NSString *trimmed = [input stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length) return NO;

    NSString *fromCookie = TEExtractCookieValue(trimmed, @"auth_token");
    if (fromCookie.length && TELooksLikeAuthToken(fromCookie)) {
        if (outAuthToken) *outAuthToken = fromCookie;
        if (outCt0) *outCt0 = TEExtractCookieValue(trimmed, @"ct0");
        return YES;
    }
    if (TELooksLikeAuthToken(trimmed)) {
        if (outAuthToken) *outAuthToken = trimmed;
        if (outCt0) *outCt0 = nil;
        return YES;
    }
    return NO;
}

// Rewrites URL host + auth headers on `req` to use an X Web session (Bearer + auth_token + ct0).
static inline void TEApplyWebSessionToRequest(NSMutableURLRequest *req,
                                              NSString *authToken,
                                              NSString *ct0) {
    if (!req || !authToken.length) return;
    NSString *csrf = ct0.length ? ct0 : TEGenerateRandomHex(16);

    NSURL *url = req.URL;
    NSString *host = url.host.lowercaseString;
    NSString *secFetchSite = @"same-origin";
    if ([host isEqualToString:@"api.twitter.com"] || [host isEqualToString:@"api.x.com"]) {
        NSString *path = url.path ?: @"";
        if ([path hasPrefix:@"/graphql/"] || [path hasPrefix:@"/1.1/"] || [path hasPrefix:@"/2/"]) {
            NSURLComponents *comps = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
            comps.scheme = @"https";
            comps.host = @"x.com";
            comps.path = [@"/i/api" stringByAppendingString:path];
            if (comps.URL) req.URL = comps.URL;
        }
    } else if ([host isEqualToString:@"upload.twitter.com"] || [host isEqualToString:@"upload.x.com"]) {
        NSString *path = url.path ?: @"";
        NSURLComponents *comps = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
        comps.scheme = @"https";
        comps.host = @"upload.x.com";
        if ([path hasPrefix:@"/1.1/media/"]) {
            comps.path = [@"/i/media/" stringByAppendingString:[path substringFromIndex:11]];
        }
        if (comps.URL) req.URL = comps.URL;
        secFetchSite = @"same-site";
    }

    req.HTTPShouldHandleCookies = NO;
    [req setValue:[@"Bearer " stringByAppendingString:kTEWebBearerToken]
        forHTTPHeaderField:@"authorization"];
    [req setValue:[NSString stringWithFormat:@"auth_token=%@; ct0=%@", authToken, csrf]
        forHTTPHeaderField:@"Cookie"];
    [req setValue:csrf forHTTPHeaderField:@"x-csrf-token"];
    [req setValue:@"OAuth2Session" forHTTPHeaderField:@"x-twitter-auth-type"];
    [req setValue:@"yes" forHTTPHeaderField:@"x-twitter-active-user"];
    [req setValue:TEPreferredClientLanguage(req) forHTTPHeaderField:@"x-twitter-client-language"];
    [req setValue:@"https://x.com" forHTTPHeaderField:@"Origin"];
    [req setValue:@"https://x.com/" forHTTPHeaderField:@"Referer"];
    [req setValue:secFetchSite forHTTPHeaderField:@"sec-fetch-site"];
    [req setValue:@"cors" forHTTPHeaderField:@"sec-fetch-mode"];
    [req setValue:@"empty" forHTTPHeaderField:@"sec-fetch-dest"];
    [req setValue:kTEWebUserAgent forHTTPHeaderField:@"User-Agent"];
    [req setValue:nil forHTTPHeaderField:@"X-Twitter-Client"];
    [req setValue:nil forHTTPHeaderField:@"X-Twitter-Client-Version"];
    // iOS 9 cannot decode Brotli, so never let X choose it.
    [req setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
}

// Exchanges an `auth_token` (and optional `ct0`) against X's Viewer GraphQL endpoint
// to verify the session and obtain {user_id, screen_name, ct0}. Runs asynchronously on `session`.
static inline void TEPerformWebSessionLogin(NSURLSession *session,
                                            NSString *authToken,
                                            NSString *initialCt0,
                                            NSString *viewerQueryId,
                                            NSString *internalHeader,
                                            void (^completion)(NSDictionary *xauthPayload, NSInteger httpStatus, NSString *errMsg)) {
    void (^runViewer)(NSString *) = ^(NSString *ct0ToUse) {
        NSString *csrf = ct0ToUse.length ? ct0ToUse : TEGenerateRandomHex(16);
        NSString *qid = viewerQueryId.length ? viewerQueryId : kQueryIdViewer;
        NSString *vars = @"{\"withCommunitiesMemberships\":false}";
        NSCharacterSet *unres = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
        NSString *urlStr = [NSString stringWithFormat:
            @"https://x.com/i/api/graphql/%@/Viewer?variables=%@&features=%@&fieldToggles=%@",
            qid,
            [vars stringByAddingPercentEncodingWithAllowedCharacters:unres],
            [kTEFullFeaturesJSON stringByAddingPercentEncodingWithAllowedCharacters:unres],
            [kTEFullFieldTogglesJSON stringByAddingPercentEncodingWithAllowedCharacters:unres]];

        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
        req.HTTPMethod = @"GET";
        [req setValue:@"1" forHTTPHeaderField:internalHeader];
        [req setValue:@"application/json" forHTTPHeaderField:@"accept"];
        TEApplyWebSessionToRequest(req, authToken, csrf);

        [[session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            if (err) {
                completion(nil, 502, err.localizedDescription ?: @"Network error");
                return;
            }
            NSInteger st = [resp isKindOfClass:[NSHTTPURLResponse class]]
                ? [(NSHTTPURLResponse *)resp statusCode] : 0;
            NSString *freshCt0 = TEExtractCt0FromResponse(resp) ?: csrf;

            NSDictionary *json = data.length
                ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            NSDictionary *userRes = [json isKindOfClass:[NSDictionary class]]
                ? json[@"data"][@"viewer"][@"user_results"][@"result"] : nil;
            NSString *restId = [userRes isKindOfClass:[NSDictionary class]] ? userRes[@"rest_id"] : nil;
            NSString *screenName = [userRes isKindOfClass:[NSDictionary class]]
                ? (userRes[@"core"][@"screen_name"] ?: userRes[@"legacy"][@"screen_name"]) : nil;

            if ([restId isKindOfClass:[NSString class]] && restId.length &&
                [screenName isKindOfClass:[NSString class]] && screenName.length) {
                if (!TESaveWebSession(restId, authToken, freshCt0)) {
                    TE_LOG(@"web-session login: could not save the session to the keychain");
                    completion(nil, 500, @"Could not save the session to the keychain.");
                    return;
                }
                TESaveWebSession(@"default", authToken, freshCt0);
                TE_LOG(@"web-session login succeeded for @%@ (id=%@)", screenName, restId);
                NSDictionary *xauth = @{
                    @"oauth_token":        [restId stringByAppendingString:kTEWebSessionTokenSuffix],
                    @"oauth_token_secret": kTEWebSessionDummySecret,
                    @"user_id":            restId,
                    @"screen_name":        screenName,
                };
                completion(xauth, 200, nil);
                return;
            }
            TE_LOG(@"web-session login failed (HTTP=%ld, len=%lu)", (long)st, (unsigned long)data.length);
            if (st == 401 || st == 403) {
                completion(nil, st,
                    @"Invalid or expired auth_token. Copy a fresh auth_token cookie from x.com.");
            } else {
                completion(nil, (st >= 400 && st <= 599) ? st : 502,
                    @"X returned an unexpected response. Try again later.");
            }
        }] resume];
    };

    if (initialCt0.length >= 16) {
        runViewer(initialCt0);
        return;
    }

    // Bootstrap ct0 from x.com so CSRF matches the server cookie jar.
    NSMutableURLRequest *boot = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:@"https://x.com/i/api/1.1/account/settings.json"]];
    boot.HTTPMethod = @"GET";
    boot.HTTPShouldHandleCookies = NO;
    [boot setValue:@"1" forHTTPHeaderField:internalHeader];
    [boot setValue:[@"Bearer " stringByAppendingString:kTEWebBearerToken] forHTTPHeaderField:@"authorization"];
    [boot setValue:[NSString stringWithFormat:@"auth_token=%@", authToken] forHTTPHeaderField:@"Cookie"];
    [boot setValue:kTEWebUserAgent forHTTPHeaderField:@"User-Agent"];
    [boot setValue:@"https://x.com" forHTTPHeaderField:@"Origin"];
    [boot setValue:@"https://x.com/" forHTTPHeaderField:@"Referer"];
    [boot setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];

    [[session dataTaskWithRequest:boot completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSString *ct0 = TEExtractCt0FromResponse(r);
        TE_DBG(@"web-session bootstrap ct0=%@", ct0.length ? @"obtained" : @"fallback-random");
        runViewer(ct0);
    }] resume];
}

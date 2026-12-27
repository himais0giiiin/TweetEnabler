// TweetEnabler - Restores login, posting, replies, quotes, likes, retweets,
// tweet deletion, conversations, search, profiles, media/likes tabs, bookmarks,
// and pinning in Twitter for iPhone 7.29.1 on iOS 9.
//
// Supports both legacy OAuth 1.0a accounts (re-signed with the legacy iPhone
// consumer key and token secret from Twitter's keychain) and newly logged-in
// Web-session accounts (auth_token + ct0 via /auth/1/xauth_password.json).

#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonHMAC.h>
#import <Security/Security.h>
#import <sys/stat.h>
#import <errno.h>
#import <notify.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <substrate.h>
#import "TELog.h"
#import "TEConfig.h"
#import "TEReplyRelay.h"
#import "TEResponse.h"
#import "TELogin.h"

BOOL gTEDebug = TE_DEBUG_FORCED;
static BOOL gTEHasWebSession = NO;
static BOOL gTEActive = YES;
static BOOL gTEIsV6 = NO;
static NSInteger TEAppMajorVersion(void) {
    static NSInteger major = 0;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        id v = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        major = [v isKindOfClass:[NSString class]] ? [v integerValue] : 0;
    });
    return major;
}
#if TE_LOGIN_DIAG
NSTimeInterval gTELoginTraceUntil;
#endif

static NSString *const kXAuthLoginPath         = @"/auth/1/xauth_password.json";
static NSString *const kTweetPath              = @"/statuses/update.json";
static NSString *const kDestroyMarker          = @"/statuses/destroy";
static NSString *const kFavoritePath           = @"/favorites/create.json";
static NSString *const kUnfavoritePath         = @"/favorites/destroy.json";
static NSString *const kFavoritesListPath      = @"/favorites/list.json";
static NSString *const kRetweetMarker          = @"/statuses/retweet/";
static NSString *const kUnretweetMarker        = @"/statuses/unretweet/";
static NSString *const kShowMarker             = @"/statuses/show";
static NSString *const kConversationMarker     = @"/timeline/conversation/";
static NSString *const kConversationShowPath   = @"/conversation/show.json";
static NSString *const kUserShowPath           = @"/users/show.json";
static NSString *const kUsersLookupPath        = @"/users/lookup.json";
static NSString *const kVerifyCredentialsPath  = @"/account/verify_credentials.json";
static NSString *const kAccountSettingsPath    = @"/account/settings.json";
static NSString *const kPinTweetPath           = @"/account/pin_tweet.json";
static NSString *const kUnpinTweetPath         = @"/account/unpin_tweet.json";
static NSString *const kUserTimelinePath       = @"/timeline/user.json";
static NSString *const kStatusesUserTlPath     = @"/statuses/user_timeline.json";
static NSString *const kStatusesHomeTlPath     = @"/statuses/home_timeline.json";
static NSString *const kHomeTimelinePath       = @"/timeline/home.json";
static NSString *const kHomeLatestTimelinePath = @"/timeline/home_latest.json";
static NSString *const kStatusesMentionsTlPath = @"/statuses/mentions_timeline.json";
static NSString *const kStatusesMediaTlPath    = @"/statuses/media_timeline.json";
static NSString *const kActivityAboutMePath    = @"/activity/about_me.json";
static NSString *const kActivityUnreadPath     = @"/activity/about_me/unread.json";
static NSString *const kHelpConfigPath         = @"/help/configuration.json";
static NSString *const kProfileTimelineMarker  = @"/timeline/profile/";
static NSString *const kMediaTimelineMarker    = @"/timeline/media/";
static NSString *const kFavTimelineMarker      = @"/timeline/favorites/";
static NSString *const kBookmarkTimelinePath   = @"/timeline/bookmark.json";
static NSString *const kBookmarkAddPath        = @"/bookmark/entries/add.json";
static NSString *const kBookmarkRemovePath     = @"/bookmark/entries/remove.json";
static NSString *const kBookmarkDestroyPath    = @"/bookmark/destroy.json";
static NSString *const kSearchAdaptivePath     = @"/search/adaptive.json";
static NSString *const kSearchTweetsPath       = @"/search/tweets.json";
static NSString *const kSearchUniversalPath    = @"/search/universal.json";

typedef NS_ENUM(NSInteger, TEOperation) {
    TEOperationNone = 0,
    TEOperationXAuthLogin,
    TEOperationTweet,
    TEOperationDeleteTweet,
    TEOperationFavorite,
    TEOperationUnfavorite,
    TEOperationRetweet,
    TEOperationUnretweet,
    TEOperationShow,
    TEOperationConversation,
    TEOperationUserShow,
    TEOperationUsersLookup,
    TEOperationVerifyCredentials,
    TEOperationAccountSettings,
    TEOperationUserTimeline,
    TEOperationUserMedia,
    TEOperationUserLikes,
    TEOperationSearch,
    TEOperationBookmarks,
    TEOperationBookmarkAdd,
    TEOperationBookmarkRemove,
    TEOperationPinTweet,
    TEOperationUnpinTweet,
    TEOperationHomeTimeline,
    TEOperationNotifications,
    TEOperationActivityAboutMe,
    TEOperationHelpConfig,
    TEOperationWebPassthrough,
};

// Lightweight thread-safe caches for Twitter v6 pagination (max_id -> cursor),
// unretweet mapping (retweet_id -> source_tweet_id), and Viewer user profile.
static NSMutableDictionary *TEV6CursorStore(void) {
    static NSMutableDictionary *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSMutableDictionary dictionary]; });
    return s;
}
static void TEV6SaveCursorForItems(NSString *scope, NSString *cursor, NSArray *ids) {
    if (!scope.length || !cursor.length || cursor.length > 4096 || !ids.count) return;
    NSMutableDictionary *store = TEV6CursorStore();
    @synchronized (store) {
        if (store.count > 2048) [store removeAllObjects];
        for (id rawId in ids) {
            NSString *ident = [rawId isKindOfClass:[NSString class]] ? rawId : [rawId description];
            if (!ident.length) continue;
            store[[scope stringByAppendingFormat:@"|%@", ident]] = cursor;
            unsigned long long n = strtoull(ident.UTF8String, NULL, 10);
            if (n > 0) store[[scope stringByAppendingFormat:@"|%llu", n - 1]] = cursor;
        }
    }
}
static NSString *TEV6LookupCursor(NSString *scope, NSString *maxId) {
    if (!scope.length || !maxId.length) return nil;
    NSMutableDictionary *store = TEV6CursorStore();
    @synchronized (store) {
        return store[[scope stringByAppendingFormat:@"|%@", maxId]];
    }
}
static NSMutableDictionary *TEV6RetweetMap(void) {
    static NSMutableDictionary *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSMutableDictionary dictionary]; });
    return s;
}
static void TEV6NoteRetweet(NSString *retweetId, NSString *sourceId) {
    if (!retweetId.length || !sourceId.length) return;
    NSMutableDictionary *map = TEV6RetweetMap();
    @synchronized (map) {
        if (map.count > 2048) [map removeAllObjects];
        map[retweetId] = sourceId;
    }
}
static NSString *TEV6LookupRetweetSource(NSString *retweetId) {
    if (!retweetId.length) return nil;
    NSMutableDictionary *map = TEV6RetweetMap();
    @synchronized (map) { return map[retweetId]; }
}
static void TEV6NoteRetweetsInTweets(id tweetsObj, NSString *accountId) {
    if (!accountId.length) return;
    NSArray *arr = nil;
    if ([tweetsObj isKindOfClass:[NSArray class]]) arr = tweetsObj;
    else if ([tweetsObj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *twDict = TEDict(TEDict(tweetsObj[@"twitter_objects"])[@"tweets"]);
        if (twDict) arr = twDict.allValues;
    }
    for (NSDictionary *t in arr ?: @[]) {
        if (![t isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *rt = TEDict(t[@"retweeted_status"]);
        NSString *uid = TEStr(TEDict(t[@"user"])[@"id_str"]) ?: TEStr(t[@"user_id_str"]);
        if (rt && [uid isEqualToString:accountId]) {
            TEV6NoteRetweet(TEStr(t[@"id_str"]), TEStr(rt[@"id_str"]));
        }
    }
}
static NSMutableDictionary *TEV6ViewerStore(void) {
    static NSMutableDictionary *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [NSMutableDictionary dictionary]; });
    return s;
}
static void TEV6SaveViewer(NSString *accountId, NSDictionary *user) {
    if (!accountId.length || ![user isKindOfClass:[NSDictionary class]]) return;
    NSMutableDictionary *store = TEV6ViewerStore();
    @synchronized (store) { store[accountId] = user; }
}
static NSDictionary *TEV6GetViewer(NSString *accountId) {
    if (!accountId.length) return nil;
    NSMutableDictionary *store = TEV6ViewerStore();
    @synchronized (store) { return store[accountId]; }
}
static NSArray *TEV6ExtractTweetIDs(id translated) {
    NSMutableArray *ids = [NSMutableArray array];
    if ([translated isKindOfClass:[NSArray class]]) {
        for (NSDictionary *t in (NSArray *)translated) {
            NSString *tid = [t isKindOfClass:[NSDictionary class]] ? TEStr(t[@"id_str"]) : nil;
            if (tid.length) [ids addObject:tid];
        }
    } else if ([translated isKindOfClass:[NSDictionary class]]) {
        NSArray *tl = TEArr(TEDict(translated[@"response"])[@"timeline"]);
        for (NSDictionary *e in tl ?: @[]) {
            NSString *tid = TEStr(TEDict(e[@"tweet"])[@"id"]);
            if (tid.length) [ids addObject:tid];
        }
    }
    return ids;
}

// Marks a request we rewrote so the protocol below claims it, and carries the
// key to its stashed context. Stripped before the request goes out.
static NSString *const kTEBodyHeader = @"X-TweetEnabler-Body";
// Marks the protocol's own request so it doesn't re-enter.
static NSString *const kTEInternalHeader = @"X-TweetEnabler-Internal";
static NSString *const kTERelayRequest   = @"X-TweetEnabler-Relay";

static NSDictionary *TELoadPrefs(NSString **why) {
    NSError *err = nil;
    NSDictionary *prefs = nil;
    NSData *raw = [NSData dataWithContentsOfFile:TE_PREFS_PATH options:0 error:&err];
    if (raw) {
        id plist = [NSPropertyListSerialization propertyListWithData:raw
            options:NSPropertyListImmutable format:NULL error:&err];
        if ([plist isKindOfClass:[NSDictionary class]]) prefs = plist;
    }
    if (why) {
        if (prefs) {
            *why = nil;
        } else {
            struct stat st;
            BOOL statOK = stat([TE_PREFS_PATH fileSystemRepresentation], &st) == 0;
            *why = [NSString stringWithFormat:@"%@ | stat=%@ uid=%d gid=%d mode=%o size=%lld",
                err.localizedDescription ?: @"not a dictionary",
                statOK ? @"ok" : [NSString stringWithFormat:@"errno %d", errno],
                statOK ? (int)st.st_uid : -1,
                statOK ? (int)st.st_gid : -1,
                statOK ? (unsigned)(st.st_mode & 07777) : 0,
                statOK ? (long long)st.st_size : -1LL];
        }
    }
    gTEDebug = TE_DEBUG_FORCED || [prefs[@"debug"] boolValue];
    return prefs;
}

static NSCharacterSet *TEUnreservedSet(void) {
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    });
    return set;
}

static NSString *TEPctEncode(NSString *s) {
    if (!s) return @"";
    return [s stringByAddingPercentEncodingWithAllowedCharacters:TEUnreservedSet()] ?: @"";
}

static NSString *TEHmacSha1Base64(NSString *data, NSString *key) {
    NSData *k = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSData *d = [data dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char buf[CC_SHA1_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA1, k.bytes, k.length, d.bytes, d.length, buf);
    return [[NSData dataWithBytes:buf length:sizeof(buf)]
        base64EncodedStringWithOptions:0];
}

static NSString *TEOAuthParam(NSString *header, NSString *key) {
    if (!header) return nil;
    NSRange r = [header rangeOfString:[NSString stringWithFormat:@"%@=\"", key]];
    if (r.location == NSNotFound) return nil;
    NSUInteger start = NSMaxRange(r);
    NSRange end = [header rangeOfString:@"\"" options:0
                                  range:NSMakeRange(start, header.length - start)];
    if (end.location == NSNotFound) return nil;
    NSString *v = [header substringWithRange:NSMakeRange(start, end.location - start)];
    return [v stringByRemovingPercentEncoding] ?: v;
}

static NSDictionary *TEParseForm(NSData *body) {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    if (!body.length) return m;
    NSString *s = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
    for (NSString *pair in [s componentsSeparatedByString:@"&"]) {
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *k = [pair substringToIndex:eq.location];
        NSString *v = [pair substringFromIndex:NSMaxRange(eq)];
        v = [v stringByReplacingOccurrencesOfString:@"+" withString:@" "];
        m[[k stringByRemovingPercentEncoding] ?: k] = [v stringByRemovingPercentEncoding] ?: v;
    }
    return m;
}

static NSDictionary *TEParseQuery(NSURL *url) {
    if (!url.query.length) return @{};
    return TEParseForm([url.query dataUsingEncoding:NSUTF8StringEncoding]);
}

static NSString *TEJSONString(id obj) {
    if (!obj || ![NSJSONSerialization isValidJSONObject:obj]) return nil;
    NSData *d = [NSJSONSerialization dataWithJSONObject:obj options:0 error:NULL];
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
}

static NSString *TEBuildOAuthHeader(NSString *method, NSString *baseURL,
                                    NSDictionary *queryParams,
                                    NSString *consumerKey, NSString *consumerSecret,
                                    NSString *token, NSString *tokenSecret) {
    NSString *ts = [NSString stringWithFormat:@"%ld",
        (long)[[NSDate date] timeIntervalSince1970]];
    NSString *keys[]   = { @"oauth_consumer_key", @"oauth_nonce",
                           @"oauth_signature_method", @"oauth_timestamp",
                           @"oauth_token", @"oauth_version" };
    NSString *values[] = { consumerKey, [[NSUUID UUID] UUIDString],
                           @"HMAC-SHA1", ts,
                           token, @"1.0" };
    const NSUInteger count = sizeof(keys) / sizeof(keys[0]);

    NSMutableString *paramString = [NSMutableString string];
    NSMutableString *header = [NSMutableString stringWithString:@"OAuth "];
    for (NSUInteger i = 0; i < count; i++) {
        NSString *k = TEPctEncode(keys[i]);
        NSString *v = TEPctEncode(values[i]);
        if (i > 0) {
            [paramString appendString:@"&"];
            [header appendString:@", "];
        }
        [paramString appendFormat:@"%@=%@", k, v];
        [header appendFormat:@"%@=\"%@\"", k, v];
    }

    if (queryParams.count) {
        NSMutableArray *pairs = [NSMutableArray arrayWithCapacity:queryParams.count + count];
        for (NSUInteger i = 0; i < count; i++) {
            [pairs addObject:[NSString stringWithFormat:@"%@=%@",
                TEPctEncode(keys[i]), TEPctEncode(values[i])]];
        }
        for (NSString *k in queryParams) {
            [pairs addObject:[NSString stringWithFormat:@"%@=%@",
                TEPctEncode(k), TEPctEncode(queryParams[k])]];
        }
        [pairs sortUsingSelector:@selector(compare:)];
        paramString = [[pairs componentsJoinedByString:@"&"] mutableCopy];
    }

    NSString *base = [NSString stringWithFormat:@"%@&%@&%@",
        method, TEPctEncode(baseURL), TEPctEncode(paramString)];
    NSString *signingKey = [NSString stringWithFormat:@"%@&%@",
        TEPctEncode(consumerSecret), TEPctEncode(tokenSecret)];
    [header appendFormat:@", oauth_signature=\"%@\"",
        TEPctEncode(TEHmacSha1Base64(base, signingKey))];
    return header;
}

static NSDictionary *TEFeatures(NSDictionary *prefs) {
    id override = prefs[@"features"];
    if ([override isKindOfClass:[NSString class]] && [override length]) {
        NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:
            [override dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        if ([parsed isKindOfClass:[NSDictionary class]]) return parsed;
        TE_LOG(@"WARN: `features` override is not valid JSON; using built-in set");
    }

    static NSDictionary *features;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        features = [NSJSONSerialization JSONObjectWithData:
            [kTEFullFeaturesJSON dataUsingEncoding:NSUTF8StringEncoding]
            options:0 error:NULL];
    });
    return features;
}

static NSString *TEFeaturesJSONString(NSDictionary *prefs, NSString *specificOverrideKey) {
    if (specificOverrideKey.length) {
        id specific = prefs[specificOverrideKey];
        if ([specific isKindOfClass:[NSString class]] && [specific length]) return specific;
    }
    id override = prefs[@"features"];
    if ([override isKindOfClass:[NSString class]] && [override length]) return override;
    return kTEFullFeaturesJSON;
}

static void TEDumpKeychain(void) {
    NSMutableString *out = [NSMutableString string];
    NSArray *classes = @[(__bridge id)kSecClassGenericPassword,
                         (__bridge id)kSecClassInternetPassword];
    for (id cls in classes) {
        NSDictionary *q = @{
            (__bridge id)kSecClass:            cls,
            (__bridge id)kSecReturnAttributes: @YES,
            (__bridge id)kSecReturnData:       @YES,
            (__bridge id)kSecMatchLimit:       (__bridge id)kSecMatchLimitAll,
        };
        CFTypeRef res = NULL;
        OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &res);
        [out appendFormat:@"=== class=%@ status=%d ===\n", cls, (int)st];
        if (st != errSecSuccess || !res) continue;
        for (NSDictionary *it in (__bridge_transfer NSArray *)res) {
            id svc = it[(__bridge id)kSecAttrService];
            if ([svc isEqual:@"com.himais0giiiin.twenabler.reply-relay"] ||
                [svc isEqual:kTEWebSessionService])
                continue;
            NSData *data = it[(__bridge id)kSecValueData];
            NSString *asStr = data ? [[NSString alloc] initWithData:data
                                encoding:NSUTF8StringEncoding] : nil;
            [out appendFormat:@"svc=%@\n  acct=%@\n  grp=%@\n",
                svc,
                it[(__bridge id)kSecAttrAccount],
                it[(__bridge id)kSecAttrAccessGroup]];
            if (asStr) {
                [out appendFormat:@"  data(utf8)=%@\n\n", asStr];
            } else if (data) {
                [out appendFormat:@"  data(base64)=%@\n\n",
                    [data base64EncodedStringWithOptions:0]];
            } else {
                [out appendString:@"\n"];
            }
        }
    }
    NSString *path = @"/var/mobile/te_keychain_dump.txt";
    [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    TE_LOG(@"keychain dumped to %@ (%lu bytes)", path, (unsigned long)out.length);
}

static NSString *TESecretFromKeychain(NSString *oauthToken) {
    if (oauthToken.length == 0) return nil;
    if (TEIsWebSessionToken(oauthToken)) return kTEWebSessionDummySecret;

    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSString *hit = cache[oauthToken];
        if (hit) return hit;
    }

    NSArray *queries = @[
        @{ (__bridge id)kSecAttrService: @"com.twitter.twitter-iphone",
           (__bridge id)kSecAttrAccount: oauthToken },
        @{ (__bridge id)kSecAttrAccount: oauthToken },
    ];
    for (NSDictionary *extra in queries) {
        NSMutableDictionary *q = [@{
            (__bridge id)kSecClass:      (__bridge id)kSecClassGenericPassword,
            (__bridge id)kSecReturnData: @YES,
            (__bridge id)kSecMatchLimit: (__bridge id)kSecMatchLimitOne,
        } mutableCopy];
        [q addEntriesFromDictionary:extra];

        CFTypeRef res = NULL;
        OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &res);
        if (st != errSecSuccess || !res) continue;

        NSData *data = (__bridge_transfer NSData *)res;
        NSString *secret = [[NSString alloc] initWithData:data
                                                 encoding:NSUTF8StringEncoding];
        if (secret.length == 0) continue;

        @synchronized (cache) { cache[oauthToken] = secret; }
        TE_DBG(@"token_secret resolved from keychain (%lu chars)",
            (unsigned long)secret.length);
        return secret;
    }
    return nil;
}

// Builds a GraphQL GET request signed with either OAuth 1.0a or Web Session auth.
static NSMutableURLRequest *TEBuildGraphQLGet(NSString *operation,
                                              NSString *queryId,
                                              NSString *variablesJSON,
                                              NSString *featuresJSON,
                                              NSString *fieldTogglesJSON,
                                              NSString *token,
                                              NSString *tokenSecret,
                                              NSDictionary *webSession) {
    if (queryId.length == 0 || variablesJSON.length == 0) return nil;
    BOOL useWeb = (webSession != nil);
    if (!useWeb && (token.length == 0 || tokenSecret.length == 0)) return nil;

    NSMutableDictionary *query = [@{ @"variables": variablesJSON } mutableCopy];
    if (featuresJSON.length)     query[@"features"] = featuresJSON;
    if (fieldTogglesJSON.length) query[@"fieldToggles"] = fieldTogglesJSON;

    NSString *baseURL = [NSString stringWithFormat:
        @"https://api.twitter.com/graphql/%@/%@", queryId, operation];

    NSArray *orderedKeys = @[@"variables", @"features", @"fieldToggles"];
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *k in orderedKeys) {
        if (query[k]) {
            [parts addObject:[NSString stringWithFormat:@"%@=%@",
                TEPctEncode(k), TEPctEncode(query[k])]];
        }
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:[baseURL stringByAppendingFormat:@"?%@",
            [parts componentsJoinedByString:@"&"]]]];
    req.HTTPMethod = @"GET";
    [req setValue:@"application/json" forHTTPHeaderField:@"accept"];

    if (useWeb) {
        [req setValue:@"application/json" forHTTPHeaderField:@"content-type"];
        TEApplyWebSessionToRequest(req, webSession[@"auth_token"], webSession[@"ct0"]);
    } else {
        NSString *auth = TEBuildOAuthHeader(@"GET", baseURL, query,
            kConsumerKey, kConsumerSecret, token, tokenSecret);
        [req setValue:auth forHTTPHeaderField:@"authorization"];
    }
    return req;
}

static NSMutableURLRequest *TEBuildShowRequest(NSString *tweetId,
                                               NSString *token,
                                               NSString *tokenSecret,
                                               NSDictionary *webSession,
                                               NSDictionary *prefs) {
    if (tweetId.length == 0) return nil;
    NSString *queryId = TEQueryIdForKey(prefs, @"show_query_id", kQueryIdShow);
    NSString *features = TEFeaturesJSONString(prefs, @"show_features");
    NSString *vars = TEJSONString(@{
        @"tweetId": tweetId,
        @"withCommunity": @NO,
        @"includePromotedContent": @NO,
        @"withVoice": @NO,
    });
    return TEBuildGraphQLGet(@"TweetResultByRestId", queryId, vars,
        features, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
}

static NSMutableDictionary *TEBodyStash(void) {
    static NSMutableDictionary *stash;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ stash = [NSMutableDictionary dictionary]; });
    return stash;
}

// Tasks that never start leave their context behind, so the oldest one is
// dropped once the stash is full. Requests still in flight keep theirs.
static NSString *TEStashContext(NSDictionary *context) {
    static NSMutableArray *order;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ order = [NSMutableArray array]; });

    NSString *key = [[NSUUID UUID] UUIDString];
    NSMutableDictionary *stash = TEBodyStash();
    @synchronized (stash) {
        stash[key] = context;
        [order addObject:key];
        while (order.count > 256) {
            [stash removeObjectForKey:order[0]];
            [order removeObjectAtIndex:0];
        }
    }
    return key;
}

static NSDictionary *TETakeContext(NSURLRequest *request) {
    NSString *key = [request valueForHTTPHeaderField:kTEBodyHeader];
    if (!key.length) return nil;
    NSMutableDictionary *stash = TEBodyStash();
    @synchronized (stash) {
        NSDictionary *context = stash[key];
        [stash removeObjectForKey:key];
        return context;
    }
}

static NSMutableURLRequest *TEBuildRewrite(NSURLRequest *request, NSData *formBody);

static NSURLSession *TEInternalSession(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg =
            [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.HTTPAdditionalHeaders = @{ kTEInternalHeader: @"1" };
        session = [NSURLSession sessionWithConfiguration:cfg];
    });
    return session;
}

@interface TERelaySessionDelegate : NSObject<NSURLSessionTaskDelegate>
@end
@implementation TERelaySessionDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))handler {
    handler(nil);
}
@end

static NSURLSession *TERelaySession(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.HTTPShouldSetCookies = NO;
        cfg.URLCredentialStorage = nil;
        cfg.timeoutIntervalForRequest = 35;
        session = [NSURLSession sessionWithConfiguration:cfg delegate:[TERelaySessionDelegate new] delegateQueue:nil];
    });
    return session;
}

static void TELogReplyResult(NSData *data, NSURLResponse *response, NSError *error) {
    if (error) {
        TE_LOG(@"reply transport code=%ld", (long)error.code);
        return;
    }
    NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
        ? [(NSHTTPURLResponse *)response statusCode] : 0;
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    id errors = [json isKindOfClass:[NSDictionary class]] ? json[@"errors"] : nil;
    NSMutableArray *codes = [NSMutableArray array];
    if ([errors isKindOfClass:[NSArray class]]) {
        for (id entry in errors) {
            id code = [entry isKindOfClass:[NSDictionary class]] ? entry[@"code"] : nil;
            if ([code isKindOfClass:[NSNumber class]]) [codes addObject:[code stringValue]];
        }
    }
    TE_LOG(@"reply HTTP=%ld codes=%@", (long)status,
        codes.count ? [codes componentsJoinedByString:@","] : @"none");
}

@interface TETweetProtocol : NSURLProtocol
- (void)te_finishRelay:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error;
- (void)te_finishWithData:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error;
- (BOOL)te_fallbackSearchTypeahead:(NSString *)query;
@end

static NSData *TEReadRequestBody(NSURLRequest *request) {
    if (request.HTTPBody.length) return request.HTTPBody;
    NSInputStream *stream = request.HTTPBodyStream;
    if (!stream) return nil;
    NSMutableData *out = [NSMutableData data];
    uint8_t buf[16384];
    const NSUInteger kMaxBytes = 32 * 1024 * 1024;
    [stream open];
    while ([stream hasBytesAvailable]) {
        NSInteger n = [stream read:buf maxLength:sizeof(buf)];
        if (n <= 0) break;
        if (out.length + (NSUInteger)n > kMaxBytes) break;
        [out appendBytes:buf length:(NSUInteger)n];
    }
    [stream close];
    return out.length ? out : nil;
}

static inline BOOL TEIsInterceptedRequest(NSURLRequest *request);

@implementation TETweetProtocol {
    NSURLSessionDataTask *_task;
    NSDictionary *_context;
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    if (!gTEActive) return NO;
    if ([request valueForHTTPHeaderField:kTEInternalHeader] != nil) return NO;
    if ([request valueForHTTPHeaderField:kTEBodyHeader] != nil) return YES;
    if (gTEIsV6 && TEIsTwitterHost(request.URL.host)) {
        TE_DBG(@"v6 NSURLProtocol saw %@ %@", request.HTTPMethod ?: @"GET", request.URL.path ?: @"/");
        return TEIsInterceptedRequest(request);
    }
    return NO;
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)te_deliverJSON:(id)obj status:(NSInteger)status {
    NSData *body = obj ? [NSJSONSerialization dataWithJSONObject:obj options:0 error:NULL] : [NSData data];
    if (!body) body = [NSData data];
    NSHTTPURLResponse *synth = [[NSHTTPURLResponse alloc]
        initWithURL:self.request.URL
         statusCode:status
        HTTPVersion:@"HTTP/1.1"
       headerFields:@{ @"Content-Type": @"application/json;charset=utf-8",
                       @"Content-Length": [@(body.length) stringValue] }];
    id<NSURLProtocolClient> client = self.client;
    [client URLProtocol:self didReceiveResponse:synth
        cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [client URLProtocol:self didLoadData:body];
    [client URLProtocolDidFinishLoading:self];
}

- (void)startLoading {
    _context = TETakeContext(self.request);
    if (!_context && gTEIsV6) {
        NSData *body = TEReadRequestBody(self.request);
        NSMutableURLRequest *rw = TEBuildRewrite(self.request, body);
        if (rw) {
            _context = TETakeContext(rw);
            [self te_startRequest:rw];
            return;
        }
        // Forward untouched so non-rewritten requests never fail or loop.
        NSMutableURLRequest *pass = [self.request mutableCopy];
        [pass setValue:@"1" forHTTPHeaderField:kTEInternalHeader];
        if (body.length) pass.HTTPBody = body;
        __weak __typeof(self) weakSelf = self;
        _task = [TEInternalSession() dataTaskWithRequest:pass
            completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
                TETweetProtocol *strongSelf = weakSelf;
                if (!strongSelf) return;
                id<NSURLProtocolClient> client = strongSelf.client;
                if (err) {
                    [client URLProtocol:strongSelf didFailWithError:err];
                    return;
                }
                if (resp) {
                    [client URLProtocol:strongSelf didReceiveResponse:resp
                        cacheStoragePolicy:NSURLCacheStorageNotAllowed];
                }
                if (data.length) [client URLProtocol:strongSelf didLoadData:data];
                [client URLProtocolDidFinishLoading:strongSelf];
            }];
        [_task resume];
        return;
    }
    [self te_startRequest:self.request];
}

- (void)te_startRequest:(NSURLRequest *)request {
    NSString *op = _context[@"op"] ?: @"";
    if ([op isEqualToString:@"ResolveScreenName"]) {
        [self te_resolveScreenName];
        return;
    }

    // Handle /auth/1/xauth_password.json Web-session login emulation.
    if ([op isEqualToString:@"XAuthWebLogin"]) {
        NSString *authToken = _context[@"auth_token"];
        NSString *ct0 = _context[@"ct0"];
        NSString *viewerQid = _context[@"viewer_qid"];
        __weak __typeof(self) weakSelf = self;
        TEPerformWebSessionLogin(TEInternalSession(), authToken, ct0, viewerQid, kTEInternalHeader,
            ^(NSDictionary *xauthPayload, NSInteger httpStatus, NSString *errMsg) {
                TETweetProtocol *strongSelf = weakSelf;
                if (!strongSelf) return;
                if (xauthPayload && httpStatus == 200) {
                    gTEHasWebSession = YES;
                    [strongSelf te_deliverJSON:xauthPayload status:200];
                } else {
                    [strongSelf te_deliverJSON:@{
                        @"errors": @[@{ @"code": @(89), @"message": errMsg ?: @"Login failed" }]
                    } status:(httpStatus >= 400 ? httpStatus : 401)];
                }
            });
        return;
    }

    if ([op isEqualToString:@"StaticJSON"]) {
        id payload = _context[@"staticJSON"];
        NSInteger st = [_context[@"staticStatus"] integerValue];
        [self te_deliverJSON:payload status:(st > 0 ? st : 200)];
        return;
    }

    if ([op isEqualToString:@"XAuthGuideError"]) {
        NSString *msg = _context[@"message"] ?: @"Legacy password login was retired by X. Paste your x.com auth_token cookie in the password field.";
        [self te_deliverJSON:@{ @"errors": @[@{ @"code": @(32), @"message": msg }] } status:401];
        return;
    }

    NSData *body = _context[@"body"];
    NSMutableURLRequest *req = [request mutableCopy];
    [req setValue:nil forHTTPHeaderField:kTEBodyHeader];
    [req setValue:@"1" forHTTPHeaderField:kTEInternalHeader];
    if (body) req.HTTPBody = body;

    BOOL isReply = [_context[@"isReply"] boolValue];
    __weak __typeof(self) weakSelf = self;
    if ([req valueForHTTPHeaderField:kTERelayRequest]) {
        [req setValue:nil forHTTPHeaderField:kTERelayRequest];
        NSString *relayKey = _context[@"relayKey"];
        if (!relayKey.length || !body.length) {
            [self te_finishRelay:nil response:nil error:nil];
            return;
        }
        [req setValue:[@"Bearer " stringByAppendingString:relayKey] forHTTPHeaderField:@"Authorization"];
        _task = [TERelaySession() dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            [weakSelf te_finishRelay:data response:resp error:err];
        }];
        [_task resume];
        return;
    }

    // Transparent Web-session passthrough for non-translated endpoints.
    // Build a clean NSHTTPURLResponse without Content-Encoding (NSURLSession already
    // decompressed the body) and with accurate Content-Length + original request URL.
    if ([op isEqualToString:@"WebPassthrough"]) {
        NSDictionary *ws = _context[@"webSession"];
        NSString *acctId = _context[@"accountId"];
        NSURL *origURL = _context[@"origURL"] ?: self.request.URL;
        _task = [TEInternalSession() dataTaskWithRequest:req
            completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
                TETweetProtocol *strongSelf = weakSelf;
                if (!strongSelf) return;
                if (err) {
                    [strongSelf.client URLProtocol:strongSelf didFailWithError:err];
                    return;
                }
                NSString *newCt0 = TEExtractCt0FromResponse(resp);
                TERefreshWebSession(acctId, ws[@"auth_token"], newCt0);
                NSInteger status = [resp isKindOfClass:[NSHTTPURLResponse class]]
                    ? [(NSHTTPURLResponse *)resp statusCode] : 200;
                NSMutableDictionary *cleanHeaders = [NSMutableDictionary dictionary];
                if ([resp isKindOfClass:[NSHTTPURLResponse class]]) {
                    NSDictionary *orig = [(NSHTTPURLResponse *)resp allHeaderFields];
                    for (NSString *hk in orig) {
                        NSString *lk = hk.lowercaseString;
                        if ([lk isEqualToString:@"content-encoding"] ||
                            [lk isEqualToString:@"content-length"] ||
                            [lk isEqualToString:@"transfer-encoding"] ||
                            [lk isEqualToString:@"set-cookie"]) continue;
                        cleanHeaders[hk] = orig[hk];
                    }
                }
                cleanHeaders[@"Content-Length"] = [@(data.length) stringValue];
                if (!cleanHeaders[@"Content-Type"] && !cleanHeaders[@"content-type"]) {
                    cleanHeaders[@"Content-Type"] = @"application/json;charset=utf-8";
                }
                NSHTTPURLResponse *outResp = [[NSHTTPURLResponse alloc]
                    initWithURL:origURL
                     statusCode:status
                    HTTPVersion:@"HTTP/1.1"
                   headerFields:cleanHeaders];
                if ([origURL.path rangeOfString:@"notifications"].location != NSNotFound ||
                    [origURL.path rangeOfString:@"activity"].location != NSNotFound ||
                    [origURL.path rangeOfString:@"media/upload"].location != NSNotFound) {
                    TE_LOG(@"web passthrough %@ (%@) -> HTTP %ld (%lu bytes)",
                        origURL.path, origURL.query ?: @"-", (long)status, (unsigned long)data.length);
                }
                if (gTEIsV6 && [origURL.path hasSuffix:kActivityUnreadPath] && status == 200 && data.length == 0) {
                    data = [@"{\"cursor\":\"0\"}" dataUsingEncoding:NSUTF8StringEncoding];
                    cleanHeaders[@"Content-Length"] = [@(data.length) stringValue];
                    cleanHeaders[@"Content-Type"] = @"application/json;charset=utf-8";
                }
                id<NSURLProtocolClient> client = strongSelf.client;
                [client URLProtocol:strongSelf didReceiveResponse:outResp
                    cacheStoragePolicy:NSURLCacheStorageNotAllowed];
                if (data.length) [client URLProtocol:strongSelf didLoadData:data];
                [client URLProtocolDidFinishLoading:strongSelf];
            }];
        [_task resume];
        return;
    }

    _task = [TEInternalSession() dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            TETweetProtocol *strongSelf = weakSelf;
            if (strongSelf) {
                NSDictionary *ws = strongSelf->_context[@"webSession"];
                NSString *newCt0 = TEExtractCt0FromResponse(resp);
                TERefreshWebSession(strongSelf->_context[@"accountId"], ws[@"auth_token"], newCt0);
            }
            if (isReply && strongSelf) TELogReplyResult(data, resp, err);
            [strongSelf te_finishWithData:data response:resp error:err];
        }];
    [_task resume];
}

- (void)te_finishRelay:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error {
    NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
        ? [(NSHTTPURLResponse *)response statusCode] : 0;
    id result = !error && data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    NSDictionary *json = [result isKindOfClass:[NSDictionary class]] ? result : nil;
    id profile = json[@"user"];
    NSString *postID = json[@"id"];
    NSString *accountID = _context[@"relayAccount"];
    NSDictionary *out;
    if (status >= 200 && status < 300 && TEIsDecimalID(postID) &&
        [profile isKindOfClass:[NSDictionary class]] && [profile[@"id"] isEqual:accountID]) {
        NSString *parentID = _context[@"relayParent"];
        NSString *text = _context[@"relayText"];
        NSDateFormatter *formatter = [NSDateFormatter new];
        formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        formatter.dateFormat = @"EEE MMM dd HH:mm:ss Z yyyy";
        out = @{@"id": @([postID longLongValue]), @"id_str": postID, @"text": text, @"full_text": text,
                @"created_at": [formatter stringFromDate:[NSDate date]],
                @"in_reply_to_status_id": @([parentID longLongValue]), @"in_reply_to_status_id_str": parentID,
                @"entities": @{@"urls": @[], @"hashtags": @[], @"user_mentions": @[]},
                @"user": @{@"id": @([accountID longLongValue]), @"id_str": accountID,
                           @"name": profile[@"name"] ?: profile[@"username"],
                           @"screen_name": profile[@"username"],
                           @"profile_image_url_https": profile[@"profile_image_url"] ?: @""}};
        status = 200;
    } else {
        NSString *kind = json[@"error"];
        NSString *message = @"Reply delivery could not be confirmed. Check the thread before retrying.";
        if ([kind isEqual:@"pairing_required"] || ![_context[@"relayKey"] length])
            message = @"Set up the TweetEnabler reply relay in Twitter's share menu.";
        else if ([kind isEqual:@"account_mismatch"])
            message = @"The relay is connected to a different X account.";
        else if ([kind isEqual:@"x_rejected_reply"])
            message = @"X rejected the reply. Pay-per-use replies require a mention or quote from the original author.";
        else if ([kind isEqual:@"authorization_unavailable"])
            message = @"The reply relay could not refresh its authorization. Reconnect if the error persists.";
        else if ([kind isEqual:@"invalid_reply"])
            message = @"The reply relay requires a text reply with a valid reply target.";
        if (status < 400 || status > 599) status = 502;
        out = @{@"errors": @[@{@"code": @131, @"message": message}]};
    }
    TE_LOG(@"reply relay result HTTP=%ld", (long)status);
    [self te_deliverJSON:out status:status];
}

- (void)te_finishWithData:(NSData *)data
                 response:(NSURLResponse *)response
                    error:(NSError *)error {
    id<NSURLProtocolClient> client = self.client;
    NSString *op = _context[@"op"] ?: @"(unknown)";
    if (error) {
        TE_LOG(@"%@ transport error: %@", op, error.localizedDescription);
        [client URLProtocol:self didFailWithError:error];
        return;
    }

    NSDictionary *json = data.length
        ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
        : nil;
    NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
        ? ((NSHTTPURLResponse *)response).statusCode : 0;

    // Fallback: if Web SearchTimeline is 404-gated by X's anti-bot check,
    // query /1.1/search/typeahead.json so user search still returns clickable profiles.
    if ([op isEqualToString:@"SearchTimeline"] && status == 404 && data.length == 0 &&
        _context[@"webSession"] && ![_context[@"fallbackTried"] boolValue]) {
        NSString *q = _context[@"id"] ?: @"";
        if (q.length && [self te_fallbackSearchTypeahead:q]) return;
    }

    // Handle ActivityAboutMe (/2/notifications/all.json -> /1.1/activity/about_me.json array).
    if ([op isEqualToString:@"ActivityAboutMe"]) {
        if (status >= 200 && status < 300 && [json isKindOfClass:[NSDictionary class]]) {
            NSString *bottomCursor = nil;
            NSString *acctId = _context[@"accountId"] ?: @"";
            NSArray *activities = TEV11ActivitiesFromNotifications(json, TEV6GetViewer(acctId), &bottomCursor);
            if (bottomCursor.length && activities.count) {
                NSMutableArray *posIds = [NSMutableArray arrayWithCapacity:activities.count];
                for (NSDictionary *act in activities) {
                    NSString *mp = TEStr(act[@"min_position"]);
                    if (mp.length) [posIds addObject:mp];
                }
                TEV6SaveCursorForItems(_context[@"cursorScope"], bottomCursor, posIds);
            }
            TE_LOG(@"ActivityAboutMe ok -> translated %lu activities (cursor=%d)",
                (unsigned long)activities.count, bottomCursor.length > 0);
            [self te_deliverJSON:activities status:200];
            return;
        }
        TE_LOG(@"ActivityAboutMe failed HTTP=%ld bytes=%lu", (long)status, (unsigned long)data.length);
        [self te_deliverJSON:@[] status:(status >= 400 ? status : 200)];
        return;
    }

    // Handle SearchTypeaheadFallback response directly.
    if ([op isEqualToString:@"SearchTypeaheadFallback"]) {
        id translated = (status >= 200 && status < 300 && [json isKindOfClass:[NSDictionary class]])
            ? TEV11SearchFallbackFromTypeaheadEx(json, _context[@"id"],
                [_context[@"v11Search"] boolValue], [_context[@"universalSearch"] boolValue])
            : nil;
        if (translated) {
            TE_LOG(@"SearchTimeline 404 -> typeahead user fallback ok (q=%@)", _context[@"id"] ?: @"");
            [self te_deliverJSON:translated status:200];
            return;
        }
    }

    NSData *out = nil;
    if ([json isKindOfClass:[NSDictionary class]]) {
        NSData *serverError = TEV11ErrorFromGraphQL(json);
        BOOL mutation = (_context[@"body"] != nil) &&
                        ![op isEqualToString:@"HomeTimeline"] &&
                        ![op isEqualToString:@"HomeLatestTimeline"];
        BOOL success = status >= 200 && status < 300;
        BOOL needsPrefs = [op isEqualToString:@"UserTweets"] ||
                          [op isEqualToString:@"UserTweetsAndReplies"] ||
                          [op isEqualToString:@"UserRepliesTimeline"];
        id translated = success && !(mutation && serverError)
            ? TETranslateResponse(json, _context, needsPrefs ? TELoadPrefs(NULL) : nil) : nil;
        NSDictionary *tweet = [translated isKindOfClass:[NSDictionary class]]
            ? translated : nil;

        // Second leg for engagement mutations that only return "Done" or an ID.
        if (tweet && !tweet[@"user"] &&
            ([op isEqualToString:@"CreateRetweet"] || [op isEqualToString:@"DeleteRetweet"] ||
             [op isEqualToString:@"FavoriteTweet"] || [op isEqualToString:@"UnfavoriteTweet"])) {
            NSString *fetchId = nil;
            NSDictionary *force = nil;
            if ([op isEqualToString:@"CreateRetweet"]) {
                fetchId = json[@"data"][@"create_retweet"]
                    [@"retweet_results"][@"result"][@"rest_id"] ?: _context[@"id"];
                force = @{ @"retweeted": @YES };
            } else if ([op isEqualToString:@"DeleteRetweet"]) {
                fetchId = _context[@"id"];
                force = @{ @"retweeted": @NO };
            } else if ([op isEqualToString:@"FavoriteTweet"]
                    || [op isEqualToString:@"UnfavoriteTweet"]) {
                fetchId = _context[@"id"];
                force = @{ @"favorited": @([op isEqualToString:@"FavoriteTweet"]) };
            }
            if (fetchId.length && [self te_fetchTweet:fetchId force:force]) return;
        }
        if (translated) {
            if ([op isEqualToString:@"Viewer"] && tweet) {
                TEV6SaveViewer(_context[@"accountId"] ?: TEStr(tweet[@"id_str"]), tweet);
            }
            if ([op isEqualToString:@"CreateRetweet"] && tweet && TEStr(_context[@"id"]).length) {
                TEV6NoteRetweet(TEStr(tweet[@"id_str"]), TEStr(_context[@"id"]));
            }
            if (gTEIsV6) {
                TEV6NoteRetweetsInTweets(translated, _context[@"accountId"]);
                NSString *cScope = _context[@"cursorScope"];
                if (cScope.length) {
                    NSArray *inst = nil;
                    if ([op isEqualToString:@"HomeTimeline"] || [op isEqualToString:@"HomeLatestTimeline"]) {
                        inst = TEArr(TEDict(TEDict(json[@"data"][@"home"])[@"home_timeline_urt"])[@"instructions"]);
                    } else if ([op isEqualToString:@"UserTweets"] || [op isEqualToString:@"UserTweetsAndReplies"] ||
                               [op isEqualToString:@"UserRepliesTimeline"] || [op isEqualToString:@"UserMedia"] ||
                               [op isEqualToString:@"Likes"]) {
                        NSDictionary *ur = TEDict(TEDict(json[@"data"][@"user"])[@"result"]);
                        NSDictionary *tl = TEDict(ur[@"timeline_v2"]) ?: TEDict(ur[@"timeline"]);
                        inst = TEArr(TEDict(tl[@"timeline"])[@"instructions"]);
                    }
                    NSString *bc = TEExtractBottomCursorFromInstructions(inst);
                    if (bc.length) TEV6SaveCursorForItems(cScope, bc, TEV6ExtractTweetIDs(translated));
                }
            }
            out = [NSJSONSerialization dataWithJSONObject:translated options:0 error:NULL];
            status = 200;
            TE_LOG(@"%@ ok -> translated to v1.1 (id=%@)", op,
                tweet[@"id_str"] ?: @"(collection)");
            if (gTEDebug && [op isEqualToString:@"UserTweets"]) {
                [out writeToFile:@"/var/mobile/te_last_timeline.json" atomically:YES];
            }
        } else if ((out = serverError)) {
            if (success) status = 403;
            // Give an actionable hint when X blocks direct replies with code 226 or 37.
            if ([_context[@"isReply"] boolValue] && [json[@"errors"] isKindOfClass:[NSArray class]]) {
                for (id e in json[@"errors"]) {
                    NSInteger code = [e isKindOfClass:[NSDictionary class]] ? [e[@"code"] integerValue] : 0;
                    if (code == 226 || code == 37 || code == 344) {
                        BOOL ja = [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"];
                        NSString *hint = ja
                            ? @"Xが直接リプライを制限しています(code %ld)。共有メニューからReplyRelayを設定するとリプライ送信できます。"
                            : @"X blocked direct replies (code %ld). Configure TweetEnabler ReplyRelay from Twitter's share menu to send replies.";
                        NSDictionary *wrapped = @{
                            @"errors": @[@{ @"code": @(code),
                                            @"message": [NSString stringWithFormat:hint, (long)code] }]
                        };
                        NSData *wData = [NSJSONSerialization dataWithJSONObject:wrapped options:0 error:NULL];
                        if (wData) out = wData;
                        break;
                    }
                }
            }
            TE_LOG(@"%@ refused: %@", op,
                [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding]);
        }
    }
    if (!out) {
        TE_LOG(@"%@ response not translatable (status=%ld, %lu bytes): %@", op,
            (long)status, (unsigned long)data.length,
            [[NSString alloc] initWithData:data ?: [NSData data]
                                  encoding:NSUTF8StringEncoding] ?: @"(binary)");
        out = data ?: [NSData data];
    }

    NSHTTPURLResponse *synth = [[NSHTTPURLResponse alloc]
        initWithURL:self.request.URL
         statusCode:status
        HTTPVersion:@"HTTP/1.1"
       headerFields:@{ @"Content-Type": @"application/json;charset=utf-8",
                       @"Content-Length": [@(out.length) stringValue] }];
    [client URLProtocol:self didReceiveResponse:synth
        cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [client URLProtocol:self didLoadData:out];
    [client URLProtocolDidFinishLoading:self];
}

- (BOOL)te_fallbackSearchTypeahead:(NSString *)query {
    NSDictionary *ws = _context[@"webSession"];
    if (!ws || !query.length) return NO;
    NSString *urlStr = [NSString stringWithFormat:
        @"https://x.com/i/api/1.1/search/typeahead.json?q=%@&src=search_box&result_type=users,topics",
        TEPctEncode(query)];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
    req.HTTPMethod = @"GET";
    [req setValue:@"1" forHTTPHeaderField:kTEInternalHeader];
    [req setValue:@"application/json" forHTTPHeaderField:@"accept"];
    TEApplyWebSessionToRequest(req, ws[@"auth_token"], ws[@"ct0"]);

    NSMutableDictionary *next = [_context mutableCopy];
    next[@"op"] = @"SearchTypeaheadFallback";
    next[@"fallbackTried"] = @YES;
    _context = next;

    __weak __typeof(self) weakSelf = self;
    _task = [TEInternalSession() dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            [weakSelf te_finishWithData:data response:resp error:err];
        }];
    [_task resume];
    return YES;
}

- (BOOL)te_fetchTweet:(NSString *)tweetId force:(NSDictionary *)force {
    NSMutableURLRequest *req = TEBuildShowRequest(tweetId, _context[@"token"],
        _context[@"secret"], _context[@"webSession"], TELoadPrefs(NULL));
    if (!req) return NO;

    TE_DBG(@"%@ -> fetching full tweet %@", _context[@"op"], tweetId);
    NSMutableDictionary *next = [@{ @"op": @"TweetResultByRestId",
                                    @"id": tweetId ?: @"" } mutableCopy];
    if (force) next[@"force"] = force;
    if (_context[@"webSession"]) next[@"webSession"] = _context[@"webSession"];
    if (_context[@"accountId"]) next[@"accountId"] = _context[@"accountId"];
    _context = next;

    __weak __typeof(self) weakSelf = self;
    _task = [TEInternalSession() dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            [weakSelf te_finishWithData:data response:resp error:err];
        }];
    [_task resume];
    return YES;
}

// UserTweets and Likes take a numeric ID. When the app only gave a screen name,
// look the ID up first and then rewrite the original request with it.
- (void)te_resolveScreenName {
    NSURLRequest *original = _context[@"original"];
    NSMutableURLRequest *lookup = [_context[@"lookup"] mutableCopy];
    [lookup setValue:@"1" forHTTPHeaderField:kTEInternalHeader];
    __weak __typeof(self) weakSelf = self;
    _task = [TEInternalSession() dataTaskWithRequest:lookup
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            TETweetProtocol *strongSelf = weakSelf;
            if (!strongSelf) return;
            if (err) {
                [strongSelf.client URLProtocol:strongSelf didFailWithError:err];
                return;
            }
            id json = data.length
                ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
            NSDictionary *user = TEDict(TEDict(TEDict(json)[@"data"])[@"user"]);
            NSString *userId = TEStr(TEDict(user[@"result"])[@"rest_id"]);
            NSURLComponents *url = [NSURLComponents componentsWithURL:original.URL
                                              resolvingAgainstBaseURL:NO];
            NSMutableURLRequest *next = nil;
            if (TEIsDecimalID(userId)) {
                NSString *query = url.percentEncodedQuery;
                url.percentEncodedQuery = [(query.length ? [query stringByAppendingString:@"&"] : @"")
                    stringByAppendingFormat:@"user_id=%@", userId];
                NSMutableURLRequest *named = [original mutableCopy];
                named.URL = url.URL;
                next = TEBuildRewrite(named, nil);
            }
            if (!next) {
                NSInteger status = [resp isKindOfClass:[NSHTTPURLResponse class]]
                    ? [(NSHTTPURLResponse *)resp statusCode] : 0;
                [strongSelf te_deliverJSON:@{
                    @"errors": @[@{ @"code": @34, @"message": @"User not found." }]
                } status:(status >= 400 ? status : 404)];
                return;
            }
            strongSelf->_context = TETakeContext(next);
            [strongSelf te_startRequest:next];
        }];
    [_task resume];
}

- (void)stopLoading {
    [_task cancel];
    _task = nil;
}

@end

static void TEInstallProtocol(NSURLSessionConfiguration *cfg) {
    if (!cfg || cfg.HTTPAdditionalHeaders[kTEInternalHeader]) return;
    NSArray *classes = cfg.protocolClasses ?: @[];
    if ([classes containsObject:[TETweetProtocol class]]) return;
    cfg.protocolClasses = [@[ [TETweetProtocol class] ]
        arrayByAddingObjectsFromArray:classes];
}

static NSString *TEPathLastId(NSString *path) {
    NSString *last = [path.lastPathComponent stringByDeletingPathExtension];
    return last.length ? last : nil;
}

static TEOperation TEClassify(NSURLRequest *request, NSString **subjectId) {
    NSString *path = request.URL.path;
    if (!path.length) return TEOperationNone;

    if ([path hasSuffix:kXAuthLoginPath]) return TEOperationXAuthLogin;
    if ([path hasSuffix:kTweetPath])      return TEOperationTweet;
    if ([path hasSuffix:kFavoritePath])   return TEOperationFavorite;
    if ([path hasSuffix:kUnfavoritePath]) return TEOperationUnfavorite;
    if ([path hasSuffix:kBookmarkAddPath]) return TEOperationBookmarkAdd;
    if ([path hasSuffix:kBookmarkRemovePath] || [path hasSuffix:kBookmarkDestroyPath])
        return TEOperationBookmarkRemove;
    if ([path hasSuffix:kPinTweetPath])   return TEOperationPinTweet;
    if ([path hasSuffix:kUnpinTweetPath]) return TEOperationUnpinTweet;
    if ([path hasSuffix:kVerifyCredentialsPath]) return TEOperationVerifyCredentials;
    if ([path hasSuffix:kAccountSettingsPath])   return TEOperationAccountSettings;
    if ([path hasSuffix:kUsersLookupPath]) return TEOperationUsersLookup;
    if ([path hasSuffix:kBookmarkTimelinePath]) return TEOperationBookmarks;
    if ([path hasSuffix:kStatusesHomeTlPath] || [path hasSuffix:kHomeTimelinePath] ||
        [path hasSuffix:kHomeLatestTimelinePath])
        return TEOperationHomeTimeline;
    if ([path hasSuffix:kStatusesMentionsTlPath])
        return TEOperationNotifications;
    if (gTEIsV6 && [path hasSuffix:kActivityAboutMePath])
        return TEOperationActivityAboutMe;
    if (gTEIsV6 && [path hasSuffix:kHelpConfigPath])
        return TEOperationHelpConfig;
    if ([path hasSuffix:kStatusesMediaTlPath]) {
        NSDictionary *q = TEParseQuery(request.URL);
        if (subjectId) *subjectId = q[@"user_id"] ?: q[@"id"] ?: q[@"screen_name"];
        return TEOperationUserMedia;
    }
    if ([path hasSuffix:kSearchAdaptivePath] || [path hasSuffix:kSearchTweetsPath] ||
        [path hasSuffix:kSearchUniversalPath])
        return TEOperationSearch;

    // /1.1/statuses/destroy/<id>.json or /1.1/statuses/destroy.json
    if ([path rangeOfString:kDestroyMarker].location != NSNotFound) {
        NSString *last = TEPathLastId(path);
        if (subjectId && last.length && ![last isEqualToString:@"destroy"]) *subjectId = last;
        return TEOperationDeleteTweet;
    }

    // /1.1/statuses/[un]retweet/<id>.json (check unretweet first!)
    BOOL unretweet = [path rangeOfString:kUnretweetMarker].location != NSNotFound;
    if (unretweet || [path rangeOfString:kRetweetMarker].location != NSNotFound) {
        if (subjectId) *subjectId = TEPathLastId(path);
        return unretweet ? TEOperationUnretweet : TEOperationRetweet;
    }

    // /2/timeline/conversation/<id>.json or /1.1/conversation/show.json
    if ([path rangeOfString:kConversationMarker].location != NSNotFound) {
        if (subjectId) *subjectId = TEPathLastId(path);
        return TEOperationConversation;
    }
    if ([path hasSuffix:kConversationShowPath]) {
        NSDictionary *q = TEParseQuery(request.URL);
        if (subjectId) *subjectId = q[@"id"];
        return TEOperationConversation;
    }

    // /2/timeline/profile/<id>.json
    if ([path rangeOfString:kProfileTimelineMarker].location != NSNotFound) {
        if (subjectId) *subjectId = TEPathLastId(path);
        return TEOperationUserTimeline;
    }
    // /2/timeline/media/<id>.json
    if ([path rangeOfString:kMediaTimelineMarker].location != NSNotFound) {
        if (subjectId) *subjectId = TEPathLastId(path);
        return TEOperationUserMedia;
    }
    // /2/timeline/favorites/<id>.json or /1.1/favorites/list.json
    if ([path rangeOfString:kFavTimelineMarker].location != NSNotFound) {
        if (subjectId) *subjectId = TEPathLastId(path);
        return TEOperationUserLikes;
    }
    if ([path hasSuffix:kFavoritesListPath]) {
        NSDictionary *q = TEParseQuery(request.URL);
        if (subjectId) *subjectId = q[@"user_id"] ?: q[@"screen_name"];
        return TEOperationUserLikes;
    }

    // /1.1/users/show.json, /1.1/timeline/user.json, /1.1/statuses/user_timeline.json
    if ([path hasSuffix:kUserShowPath] || [path hasSuffix:kUserTimelinePath] ||
        [path hasSuffix:kStatusesUserTlPath]) {
        BOOL isTimeline = [path hasSuffix:kUserTimelinePath] || [path hasSuffix:kStatusesUserTlPath];
        NSDictionary *q = TEParseQuery(request.URL);
        if (subjectId) *subjectId = q[@"user_id"] ?: q[@"id"] ?: q[@"screen_name"];
        return isTimeline ? TEOperationUserTimeline : TEOperationUserShow;
    }

    // /1.1/statuses/show/<id>.json or /1.1/statuses/show.json?id=<id>
    if ([path rangeOfString:kShowMarker].location != NSNotFound) {
        NSString *last = TEPathLastId(path);
        if ([last isEqualToString:@"show"]) {
            NSDictionary *q = TEParseQuery(request.URL);
            last = q[@"id"];
        }
        if (subjectId) *subjectId = last;
        return TEOperationShow;
    }

    // Fast exit for normal OAuth 1.0a users: zero extra header/host scanning on hot path.
    if (!gTEHasWebSession) return TEOperationNone;

    if (TEIsTwitterHost(request.URL.host)) {
        NSString *authHeader = [request valueForHTTPHeaderField:@"authorization"];
        NSString *tok = TEOAuthParam(authHeader, @"oauth_token");
        if (TEIsWebSessionToken(tok)) {
            return TEOperationWebPassthrough;
        }
    }
    return TEOperationNone;
}

static inline BOOL TEIsInterceptedRequest(NSURLRequest *request) {
    return TEClassify(request, NULL) != TEOperationNone;
}

static NSDictionary *TECreateTweetVariables(NSDictionary *form) {
    NSString *status = form[@"status"] ?: @"";
    NSMutableArray *mediaEntities = [NSMutableArray array];
    NSString *mediaIds = form[@"media_ids"];
    if (mediaIds.length) {
        NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
        for (NSString *mid in [mediaIds componentsSeparatedByString:@","]) {
            NSString *t = [mid stringByTrimmingCharactersInSet:ws];
            if (t.length) [mediaEntities addObject:@{@"media_id": t,
                                                    @"tagged_users": @[]}];
        }
    }
    NSString *sensitive = form[@"possibly_sensitive"];
    BOOL possiblySensitive = [sensitive isEqualToString:@"true"]
                          || [sensitive isEqualToString:@"1"];

    NSMutableDictionary *variables = [NSMutableDictionary dictionary];
    variables[@"tweet_text"] = status;
    variables[@"dark_request"] = @NO;
    variables[@"semantic_annotation_ids"] = @[];
    variables[@"media"] = @{ @"media_entities": mediaEntities,
                             @"possibly_sensitive": @(possiblySensitive) };

    NSString *replyTo = form[@"in_reply_to_status_id"];
    if (replyTo.length) {
        NSMutableArray *excludedUsers = [NSMutableArray array];
        for (NSString *part in [form[@"exclude_reply_user_ids"] componentsSeparatedByString:@","]) {
            NSString *userID = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (userID.length) [excludedUsers addObject:userID];
        }
        variables[@"reply"] = @{ @"in_reply_to_tweet_id": replyTo,
                                 @"exclude_reply_user_ids": excludedUsers };
    }
    NSString *attachmentURL = form[@"attachment_url"];
    if (attachmentURL.length) {
        variables[@"attachment_url"] = attachmentURL;
    }
    // A poll is created as a card first; the post only refers to it.
    NSString *cardURI = form[@"card_uri"];
    if ([cardURI hasPrefix:@"card://"] && TEIsDecimalID([cardURI substringFromIndex:7])) {
        variables[@"card_uri"] = cardURI;
    }
    return variables;
}

static NSMutableURLRequest *TEBuildRelayReply(NSString *origin, NSString *token, NSDictionary *variables) {
    NSString *parentID = variables[@"reply"][@"in_reply_to_tweet_id"];
    NSString *accountID = [[token componentsSeparatedByString:@"-"] firstObject];
    NSString *text = variables[@"tweet_text"];
    if (!TEIsDecimalID(parentID) || !TEIsDecimalID(accountID) || !text.length ||
        variables[@"attachment_url"] || variables[@"card_uri"] || [variables[@"media"][@"media_entities"] count]) return nil;

    NSString *relayKey = TEReadRelayKey(origin);
    NSData *body = [NSJSONSerialization dataWithJSONObject:@{@"parent_id": parentID,
        @"account_id": accountID, @"text": text,
        @"exclude_reply_user_ids": variables[@"reply"][@"exclude_reply_user_ids"]}
        options:0 error:NULL];
    if (!body) return nil;
    NSString *bodyKey = TEStashContext(@{@"relayKey": relayKey ?: @"", @"body": body,
        @"relayAccount": accountID, @"relayParent": parentID, @"relayText": text});
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:[origin stringByAppendingString:@"/reply"]]];
    request.HTTPMethod = @"POST";
    if (relayKey.length) request.HTTPBody = body;
    request.HTTPShouldHandleCookies = NO;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:bodyKey forHTTPHeaderField:kTEBodyHeader];
    [request setValue:@"1" forHTTPHeaderField:kTERelayRequest];
    return request;
}

static NSMutableURLRequest *TEBuildRewrite(NSURLRequest *request, NSData *formBody) {
    NSString *subjectId = nil;
    TEOperation op = TEClassify(request, &subjectId);
    if (op == TEOperationNone) return nil;

    NSString *prefsError = nil;
    NSDictionary *prefs = TELoadPrefs(&prefsError);

    id enabled = prefs[@"enabled"];
    if ([enabled respondsToSelector:@selector(boolValue)] && ![enabled boolValue]) {
        TE_LOG(@"disabled in settings; leaving request untouched");
        return nil;
    }

    // Fast path for Web-session passthrough BEFORE parsing binary/multipart bodies (e.g. media uploads).
    if (op == TEOperationWebPassthrough) {
        NSString *authHeader = [request valueForHTTPHeaderField:@"authorization"];
        NSString *token = TEOAuthParam(authHeader, @"oauth_token");
        NSString *accountId = TEAccountIDFromToken(token);
        NSDictionary *webSession = TEIsWebSessionToken(token) ? TEReadWebSession(accountId) : nil;
        if (!webSession) {
            TE_LOG(@"ERROR: web-session token missing in keychain for %@", accountId ?: @"(unknown)");
            return nil;
        }
        NSMutableURLRequest *req = [request mutableCopy];
        TEApplyWebSessionToRequest(req, webSession[@"auth_token"], webSession[@"ct0"]);
        NSMutableDictionary *ctx = [@{
            @"op": @"WebPassthrough",
            @"webSession": webSession,
            @"accountId": accountId ?: @"default",
            @"origURL": request.URL,
        } mutableCopy];
        if (formBody.length) {
            ctx[@"body"] = formBody;
            [req setValue:[NSString stringWithFormat:@"%lu", (unsigned long)formBody.length]
                forHTTPHeaderField:@"Content-Length"];
        }
        [req setValue:TEStashContext(ctx) forHTTPHeaderField:kTEBodyHeader];
        TE_DBG(@"web passthrough -> %@", req.URL.path);
        return req;
    }

    NSMutableDictionary *form = [TEParseQuery(request.URL) mutableCopy];
    [form addEntriesFromDictionary:TEParseForm(formBody)];

    // Static /1.1/help/configuration.json (retired HTTP 410 on X) for v6.
    if (op == TEOperationHelpConfig) {
        NSDictionary *cfg = @{
            @"short_url_length": @23,
            @"short_url_length_https": @23,
            @"photo_size_limit": @5242880,
            @"max_media_per_upload": @4,
            @"characters_reserved_per_media": @24,
            @"dm_text_character_limit": @10000,
            @"non_username_paths": @[],
            @"photo_sizes": @{
                @"thumb":  @{ @"w": @150,  @"h": @150,  @"resize": @"crop" },
                @"small":  @{ @"w": @340,  @"h": @480,  @"resize": @"fit" },
                @"medium": @{ @"w": @600,  @"h": @1200, @"resize": @"fit" },
                @"large":  @{ @"w": @1024, @"h": @2048, @"resize": @"fit" },
            },
        };
        NSMutableURLRequest *req = [request mutableCopy];
        [req setValue:TEStashContext(@{ @"op": @"StaticJSON", @"staticJSON": cfg, @"staticStatus": @200 })
            forHTTPHeaderField:kTEBodyHeader];
        return req;
    }

    // --- 1. Legacy Login (/auth/1/xauth_password.json) -> Web-Session Login Emulation ---
    if (op == TEOperationXAuthLogin) {
        TE_LOG(@"intercepted legacy login /auth/1/xauth_password.json");
        NSString *uInput = form[@"x_auth_username"] ?: form[@"x_auth_identifier"] ?: @"";
        NSString *pInput = form[@"x_auth_password"] ?: @"";
        NSString *authToken = nil, *ct0 = nil;
        if (!TEParseAuthTokenInput(pInput, &authToken, &ct0) &&
            !TEParseAuthTokenInput(uInput, &authToken, &ct0)) {
            // Also check if user typed "cookie"/"web" or pre-configured a default web session
            NSString *lowerU = uInput.lowercaseString;
            if ([lowerU isEqualToString:@"cookie"] || [lowerU isEqualToString:@"web"] ||
                [lowerU isEqualToString:@"auth_token"]) {
                NSDictionary *saved = TEReadWebSession(@"default");
                authToken = saved[@"auth_token"];
                ct0 = saved[@"ct0"];
            }
        }
        NSMutableURLRequest *req = [request mutableCopy];
        if (authToken.length) {
            NSString *viewerQid = TEQueryIdForKey(prefs, @"viewer_query_id", kQueryIdViewer);
            NSMutableDictionary *ctx = [@{
                @"op": @"XAuthWebLogin",
                @"auth_token": authToken,
                @"viewer_qid": viewerQid,
            } mutableCopy];
            if (ct0.length) ctx[@"ct0"] = ct0;
            [req setValue:TEStashContext(ctx) forHTTPHeaderField:kTEBodyHeader];
            return req;
        }
        // Give a clear, actionable message instead of Twitter's retired HTTP 404 "notfound".
        BOOL ja = [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"];
        NSString *guide = ja
            ? @"Xの旧パスワードログインは廃止されました。PC等でx.comにログインし、Cookieの「auth_token」をパスワード欄に貼り付けてログインしてください。"
            : @"X retired legacy password login. Sign in to x.com in a browser, copy your 'auth_token' cookie, and paste it into the password field to log in.";
        [req setValue:TEStashContext(@{ @"op": @"XAuthGuideError", @"message": guide })
            forHTTPHeaderField:kTEBodyHeader];
        return req;
    }

    NSString *authHeader = [request valueForHTTPHeaderField:@"authorization"];
    NSString *token = TEOAuthParam(authHeader, @"oauth_token");
    if (token.length == 0) {
        TE_LOG(@"ERROR: could not read oauth_token from %@; skipping", request.URL.path);
        return nil;
    }
    NSString *accountId = TEAccountIDFromToken(token);
    BOOL isWebAccount = TEIsWebSessionToken(token);
    NSDictionary *webSession = isWebAccount ? TEReadWebSession(accountId) : nil;

    TE_LOG(@"intercepted %@ (bodyLen=%lu, auth=%@)", request.URL.path,
        (unsigned long)formBody.length, isWebAccount ? @"web" : @"oauth1");

    // Account settings: live on x.com/i/api/1.1/account/settings.json for Web-session accounts!
    if (op == TEOperationAccountSettings && isWebAccount && webSession) {
        NSMutableURLRequest *req = [request mutableCopy];
        TEApplyWebSessionToRequest(req, webSession[@"auth_token"], webSession[@"ct0"]);
        [req setValue:TEStashContext(@{
            @"op": @"WebPassthrough",
            @"webSession": webSession,
            @"accountId": accountId ?: @"default",
            @"origURL": request.URL,
        }) forHTTPHeaderField:kTEBodyHeader];
        return req;
    }

    // Check reply relay first for replies (preserves existing Cloudflare Worker support).
    NSDictionary *tweetVariables = (op == TEOperationTweet) ? TECreateTweetVariables(form) : nil;
    if (tweetVariables[@"reply"] && TEIsTwitterHost(request.URL.host)) {
        NSString *origin = TERelayOrigin(prefs);
        if (origin) {
            NSMutableURLRequest *relay = TEBuildRelayReply(origin, token, tweetVariables);
            if (relay) return relay;
        }
        // If no relay is configured, try using a saved Web session for direct reply delivery!
        if (!webSession) {
            NSDictionary *altWeb = TEReadWebSession(accountId);
            if (altWeb) {
                TE_LOG(@"reply: switching to saved web session for direct CreateTweet");
                webSession = altWeb;
            }
        }
    }

    NSString *tokenSecret = nil;
    if (!webSession) {
        tokenSecret = TESecretFromKeychain(token);
        if (tokenSecret.length == 0) {
            id override = prefs[@"token_secret"];
            if ([override isKindOfClass:[NSString class]]) tokenSecret = override;
        }
        if (tokenSecret.length == 0) {
            TE_LOG(@"ERROR: no token_secret (keychain lookup failed, no override);"
                    " leaving request untouched. prefs=%@ path=%@ detail=%@",
                prefs ? @"loaded" : @"UNREADABLE", TE_PREFS_PATH,
                prefsError ?: @"key absent or empty");
            return nil;
        }
    }

    // /1.1/activity/about_me.json -> /2/notifications/all.json (translated to v1.1 activity array).
    if (op == TEOperationActivityAboutMe && webSession) {
        NSString *scope = [NSString stringWithFormat:@"%@|activity", accountId ?: @"default"];
        NSMutableString *urlStr = [NSMutableString stringWithString:
            @"https://x.com/i/api/2/notifications/all.json?include_entities=true&include_user_entities=true"
            @"&tweet_mode=extended&include_ext_alt_text=true&count=40&cards_platform=Web-12"
            @"&include_cards=1&skip_status=1&include_quote_count=true&include_reply_count=1"];
        NSString *maxId = form[@"max_id"];
        if (TEIsDecimalID(maxId)) {
            NSString *mapped = TEV6LookupCursor(scope, maxId);
            if (!mapped.length) {
                NSMutableURLRequest *emptyReq = [request mutableCopy];
                [emptyReq setValue:TEStashContext(@{ @"op": @"StaticJSON", @"staticJSON": @[], @"staticStatus": @200 })
                    forHTTPHeaderField:kTEBodyHeader];
                return emptyReq;
            }
            [urlStr appendFormat:@"&cursor=%@", TEPctEncode(mapped)];
        }
        NSMutableURLRequest *req = [request mutableCopy];
        req.URL = [NSURL URLWithString:urlStr];
        req.HTTPMethod = @"GET";
        req.HTTPBody = nil;
        [req setValue:@"application/json" forHTTPHeaderField:@"accept"];
        TEApplyWebSessionToRequest(req, webSession[@"auth_token"], webSession[@"ct0"]);
        [req setValue:TEStashContext(@{
            @"op": @"ActivityAboutMe",
            @"accountId": accountId ?: @"default",
            @"webSession": webSession,
            @"cursorScope": scope,
        }) forHTTPHeaderField:kTEBodyHeader];
        TE_LOG(@"rewrote -> ActivityAboutMe (/2/notifications/all.json)");
        return req;
    }

    NSString *screenName = form[@"screen_name"];
    if ((op == TEOperationUserTimeline || op == TEOperationUserMedia || op == TEOperationUserLikes) &&
        !TEIsDecimalID(subjectId) && screenName.length) {
        NSString *name = [screenName hasPrefix:@"@"] ? [screenName substringFromIndex:1] : screenName;
        NSMutableURLRequest *lookup = TEBuildGraphQLGet(@"UserByScreenName",
            TEQueryIdForKey(prefs, @"user_screen_query_id", kQueryIdUserByScreen),
            TEJSONString(@{ @"screen_name": name, @"withGrokTranslatedBio": @YES }),
            TEFeaturesJSONString(prefs, nil), kTEFullFieldTogglesJSON,
            token, tokenSecret, webSession);
        if (!lookup) return nil;
        NSMutableURLRequest *req = [request mutableCopy];
        [req setValue:TEStashContext(@{ @"op": @"ResolveScreenName",
                                        @"lookup": lookup,
                                        @"original": [request copy] })
            forHTTPHeaderField:kTEBodyHeader];
        return req;
    }

    // --- 3. GraphQL GET Operations (reads, timelines, search, conversations, profiles) ---
    BOOL isHomePost = (op == TEOperationHomeTimeline &&
                       [request.HTTPMethod.uppercaseString isEqualToString:@"POST"]);
    BOOL isGetOp = (op == TEOperationShow || op == TEOperationConversation ||
                    op == TEOperationUserShow || op == TEOperationUsersLookup ||
                    op == TEOperationVerifyCredentials || op == TEOperationAccountSettings ||
                    op == TEOperationUserTimeline || op == TEOperationUserMedia ||
                    op == TEOperationUserLikes || op == TEOperationSearch ||
                    op == TEOperationBookmarks || (op == TEOperationHomeTimeline && !isHomePost) ||
                    op == TEOperationNotifications);

    if (isGetOp) {
        NSString *operation = nil;
        NSString *contextOp = nil;
        NSString *contextId = subjectId ?: @"";
        BOOL asArray = NO;
        BOOL v11Search = NO;
        BOOL universalSearch = NO;
        BOOL v11Timeline = NO;
        NSMutableURLRequest *built = nil;
        NSString *cursor = form[@"cursor"];
        NSString *cursorScope = nil;
        NSString *maxIdParam = form[@"max_id"];
        if (gTEIsV6 && !cursor.length && TEIsDecimalID(maxIdParam)) {
            NSString *tmpScope = nil;
            if (op == TEOperationHomeTimeline) {
                tmpScope = [NSString stringWithFormat:@"%@|home", accountId ?: @"default"];
            } else if (op == TEOperationUserTimeline) {
                tmpScope = [NSString stringWithFormat:@"%@|user|%@", accountId ?: @"default", TEIsDecimalID(subjectId) ? subjectId : (accountId ?: @"")];
            } else if (op == TEOperationUserMedia) {
                tmpScope = [NSString stringWithFormat:@"%@|media|%@", accountId ?: @"default", TEIsDecimalID(subjectId) ? subjectId : (accountId ?: @"")];
            } else if (op == TEOperationUserLikes) {
                tmpScope = [NSString stringWithFormat:@"%@|likes|%@", accountId ?: @"default", TEIsDecimalID(subjectId) ? subjectId : (accountId ?: @"")];
            }
            if (tmpScope.length) cursor = TEV6LookupCursor(tmpScope, maxIdParam);
        }
        NSInteger reqCount = [form[@"count"] integerValue];
        if (reqCount <= 0) reqCount = 20;
        if (reqCount > 40) reqCount = 40;
        NSString *featuresStr = TEFeaturesJSONString(prefs, nil);

        if (op == TEOperationShow) {
            if (!subjectId.length) return nil;
            operation = @"TweetResultByRestId";
            built = TEBuildShowRequest(subjectId, token, tokenSecret, webSession, prefs);
        } else if (op == TEOperationConversation) {
            if (!subjectId.length) return nil;
            asArray = [request.URL.path hasSuffix:kConversationShowPath];
            operation = @"TweetDetail";
            NSString *qid = TEQueryIdForKey(prefs, @"tweet_detail_query_id", kQueryIdTweetDetail);
            NSMutableDictionary *vars = [@{
                @"focalTweetId": subjectId,
                @"with_rux_injections": @NO,
                @"rankingMode": @"Relevance",
                @"includePromotedContent": @NO,
                @"withCommunity": @YES,
                @"withQuickPromoteEligibilityTweetFields": @YES,
                @"withBirdwatchNotes": @YES,
                @"withVoice": @YES,
            } mutableCopy];
            if (cursor.length) vars[@"cursor"] = cursor;
            built = TEBuildGraphQLGet(operation, qid, TEJSONString(vars),
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        } else if (op == TEOperationUserShow) {
            if (!subjectId.length) return nil;
            BOOL isNumeric = TEIsDecimalID(subjectId);
            if (!isNumeric) {
                operation = @"UserByScreenName";
                NSString *qid = TEQueryIdForKey(prefs, @"user_screen_query_id", kQueryIdUserByScreen);
                NSString *clean = [subjectId hasPrefix:@"@"] ? [subjectId substringFromIndex:1] : subjectId;
                NSString *vars = TEJSONString(@{ @"screen_name": clean, @"withGrokTranslatedBio": @YES });
                built = TEBuildGraphQLGet(operation, qid, vars,
                    featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
            } else {
                operation = @"UserByRestId";
                NSString *qid = TEQueryIdForKey(prefs, @"user_rest_query_id", kQueryIdUserByRestId);
                NSString *vars = TEJSONString(@{ @"userId": subjectId });
                built = TEBuildGraphQLGet(operation, qid, vars,
                    featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
            }
        } else if (op == TEOperationUsersLookup) {
            NSString *uidList = form[@"user_id"];
            NSString *snList  = form[@"screen_name"];
            if (uidList.length) {
                operation = @"UsersByRestIds";
                NSArray *ids = [uidList componentsSeparatedByString:@","];
                NSString *qid = TEQueryIdForKey(prefs, @"users_rest_query_id", kQueryIdUsersByRestIds);
                built = TEBuildGraphQLGet(operation, qid, TEJSONString(@{ @"userIds": ids }),
                    featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
            } else if (snList.length) {
                operation = @"UsersByScreenNames";
                NSArray *names = [snList componentsSeparatedByString:@","];
                NSString *qid = TEQueryIdForKey(prefs, @"users_screen_query_id", kQueryIdUsersByScreenNames);
                built = TEBuildGraphQLGet(operation, qid, TEJSONString(@{ @"screen_names": names }),
                    featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
            } else {
                return nil;
            }
        } else if (op == TEOperationVerifyCredentials || op == TEOperationAccountSettings) {
            operation = @"Viewer";
            contextOp = (op == TEOperationAccountSettings) ? @"AccountSettingsFromViewer" : @"Viewer";
            NSString *qid = TEQueryIdForKey(prefs, @"viewer_query_id", kQueryIdViewer);
            built = TEBuildGraphQLGet(operation, qid, @"{\"withCommunitiesMemberships\":false}",
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        } else if (op == TEOperationUserTimeline) {
            NSString *uid = TEIsDecimalID(subjectId) ? subjectId : accountId;
            if (!uid.length) return nil;
            contextId = uid;
            asArray = [request.URL.path hasSuffix:kStatusesUserTlPath];
            v11Timeline = [request.URL.path rangeOfString:@"/1.1/timeline/"].location != NSNotFound;
            cursorScope = [NSString stringWithFormat:@"%@|user|%@", accountId ?: @"default", uid];
            BOOL withReplies = [form[@"include_tweet_replies"] isEqualToString:@"1"] ||
                               [form[@"include_tweet_replies"] isEqualToString:@"true"];
            NSString *qid;
            if (withReplies && webSession) {
                operation = @"UserRepliesTimeline";
                qid = TEQueryIdForKey(prefs, @"user_replies_web_query_id", kQueryIdUserRepliesTimeline);
            } else if (withReplies) {
                operation = @"UserTweetsAndReplies";
                qid = TEQueryIdForKey(prefs, @"user_replies_query_id", kQueryIdUserTweetsAndReplies);
            } else {
                operation = @"UserTweets";
                qid = TEQueryIdForKey(prefs, @"user_tweets_query_id", kQueryIdUserTweets);
            }
            NSMutableDictionary *vars = [@{
                @"userId": uid,
                @"count": @(reqCount),
                @"includePromotedContent": @NO,
                @"withCommunity": @YES,
                @"withVoice": @YES,
            } mutableCopy];
            if (!withReplies || !webSession) {
                vars[@"withQuickPromoteEligibilityTweetFields"] = @YES;
            }
            if (cursor.length) vars[@"cursor"] = cursor;
            built = TEBuildGraphQLGet(operation, qid, TEJSONString(vars),
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        } else if (op == TEOperationUserMedia) {
            NSString *uid = TEIsDecimalID(subjectId) ? subjectId : accountId;
            if (!uid.length) return nil;
            contextId = uid;
            asArray = [request.URL.path hasSuffix:kStatusesMediaTlPath];
            cursorScope = [NSString stringWithFormat:@"%@|media|%@", accountId ?: @"default", uid];
            operation = @"UserMedia";
            NSString *qid = TEQueryIdForKey(prefs, @"user_media_query_id", kQueryIdUserMedia);
            NSMutableDictionary *vars = [@{
                @"userId": uid,
                @"count": @(reqCount),
                @"includePromotedContent": @NO,
                @"withClientEventToken": @NO,
                @"withBirdwatchNotes": @NO,
                @"withVoice": @YES,
            } mutableCopy];
            if (cursor.length) vars[@"cursor"] = cursor;
            built = TEBuildGraphQLGet(operation, qid, TEJSONString(vars),
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        } else if (op == TEOperationUserLikes) {
            NSString *uid = TEIsDecimalID(subjectId) ? subjectId : accountId;
            if (!uid.length) return nil;
            contextId = uid;
            asArray = [request.URL.path hasSuffix:kFavoritesListPath];
            cursorScope = [NSString stringWithFormat:@"%@|likes|%@", accountId ?: @"default", uid];
            operation = @"Likes";
            NSString *qid = TEQueryIdForKey(prefs, @"likes_query_id", kQueryIdLikes);
            NSMutableDictionary *vars = [@{
                @"userId": uid,
                @"count": @(reqCount),
                @"includePromotedContent": @NO,
                @"withClientEventToken": @NO,
                @"withBirdwatchNotes": @NO,
                @"withVoice": @YES,
            } mutableCopy];
            if (cursor.length) vars[@"cursor"] = cursor;
            built = TEBuildGraphQLGet(operation, qid, TEJSONString(vars),
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        } else if (op == TEOperationSearch) {
            NSString *rawQ = form[@"q"] ?: @"";
            if (!rawQ.length) return nil;
            contextId = rawQ;
            v11Search = [request.URL.path hasSuffix:kSearchTweetsPath];
            universalSearch = [request.URL.path hasSuffix:kSearchUniversalPath];
            NSString *rawFilter = form[@"tweet_search_mode"] ?: form[@"result_type"] ?: form[@"f"] ?: @"";
            NSString *filter = [rawFilter isKindOfClass:[NSString class]] ? rawFilter.lowercaseString : @"";
            NSString *product = @"Top";
            if ([filter isEqualToString:@"live"] || [filter isEqualToString:@"recent"] || [filter isEqualToString:@"latest"])
                product = @"Latest";
            else if ([filter isEqualToString:@"user"] || [filter isEqualToString:@"users"] || [filter isEqualToString:@"people"])
                product = @"People";
            else if ([filter isEqualToString:@"image"] || [filter isEqualToString:@"images"] || [filter isEqualToString:@"photos"])
                product = @"Photos";
            else if ([filter isEqualToString:@"video"] || [filter isEqualToString:@"videos"])
                product = @"Videos";

            operation = @"SearchTimeline";
            NSString *qid = TEQueryIdForKey(prefs, @"search_query_id", kQueryIdSearchTimeline);
            NSMutableDictionary *vars = [@{
                @"rawQuery": rawQ,
                @"count": @(reqCount),
                @"querySource": form[@"query_source"] ?: @"typed_query",
                @"product": product,
                @"withGrokTranslatedBio": @YES,
                @"withQuickPromoteEligibilityTweetFields": @NO,
            } mutableCopy];
            if (cursor.length) vars[@"cursor"] = cursor;
            built = TEBuildGraphQLGet(operation, qid, TEJSONString(vars),
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        } else if (op == TEOperationBookmarks) {
            operation = @"Bookmarks";
            NSString *qid = TEQueryIdForKey(prefs, @"bookmarks_query_id", kQueryIdBookmarks);
            NSMutableDictionary *vars = [@{
                @"count": @(reqCount),
                @"includePromotedContent": @NO,
            } mutableCopy];
            if (cursor.length) vars[@"cursor"] = cursor;
            built = TEBuildGraphQLGet(operation, qid, TEJSONString(vars),
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        } else if (op == TEOperationHomeTimeline) {
            asArray = [request.URL.path hasSuffix:kStatusesHomeTlPath];
            v11Timeline = [request.URL.path rangeOfString:@"/1.1/timeline/"].location != NSNotFound;
            cursorScope = [NSString stringWithFormat:@"%@|home", accountId ?: @"default"];
            BOOL isLatest = asArray || [request.URL.path hasSuffix:kHomeLatestTimelinePath];
            operation = isLatest ? @"HomeLatestTimeline" : @"HomeTimeline";
            NSString *qid = isLatest
                ? TEQueryIdForKey(prefs, @"home_latest_query_id", kQueryIdHomeLatestTimeline)
                : TEQueryIdForKey(prefs, @"home_query_id", kQueryIdHomeTimeline);
            NSMutableDictionary *vars = [@{
                @"count": @(reqCount),
                @"includePromotedContent": @NO,
                @"latestControlAvailable": @YES,
                @"requestContext": cursor.length ? @"ptr" : @"launch",
            } mutableCopy];
            if (cursor.length) vars[@"cursor"] = cursor;
            built = TEBuildGraphQLGet(operation, qid, TEJSONString(vars),
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        } else if (op == TEOperationNotifications) {
            BOOL mentionsOnly = [request.URL.path hasSuffix:kStatusesMentionsTlPath];
            asArray = mentionsOnly;
            operation = @"NotificationsTimeline";
            NSString *qid = TEQueryIdForKey(prefs, @"notifications_query_id", kQueryIdNotificationsTimeline);
            NSMutableDictionary *vars = [@{
                @"timeline_type": mentionsOnly ? @"Mentions" : @"All",
                @"count": @(reqCount),
            } mutableCopy];
            if (cursor.length) vars[@"cursor"] = cursor;
            built = TEBuildGraphQLGet(operation, qid, TEJSONString(vars),
                featuresStr, kTEFullFieldTogglesJSON, token, tokenSecret, webSession);
        }

        if (!built) {
            TE_LOG(@"ERROR: could not build %@ request; skipping", operation ?: @"(nil)");
            return nil;
        }

        // Preserve the app's original NSURLRequest (headers, timeout, cache policy, TNL metadata).
        NSMutableURLRequest *req = [request mutableCopy];
        req.URL = built.URL;
        req.HTTPMethod = @"GET";
        req.HTTPBody = nil;
        [req setValue:@"application/json" forHTTPHeaderField:@"accept"];
        if (webSession) {
            [req setValue:@"application/json" forHTTPHeaderField:@"content-type"];
            TEApplyWebSessionToRequest(req, webSession[@"auth_token"], webSession[@"ct0"]);
        } else {
            [req setValue:[built valueForHTTPHeaderField:@"authorization"]
                forHTTPHeaderField:@"authorization"];
        }

        NSMutableDictionary *ctx = [@{
            @"op": contextOp ?: operation,
            @"id": contextId ?: @"",
            @"asArray": @(asArray),
            @"v11Search": @(v11Search),
            @"universalSearch": @(universalSearch),
            @"v11Timeline": @(v11Timeline),
        } mutableCopy];
        if (webSession) ctx[@"webSession"] = webSession;
        if (accountId) ctx[@"accountId"] = accountId;
        if (cursorScope.length) ctx[@"cursorScope"] = cursorScope;

        [req setValue:TEStashContext(ctx) forHTTPHeaderField:kTEBodyHeader];
        TE_LOG(@"rewrote -> %@ (id=%@)", ctx[@"op"], contextId);
        return req;
    }

    // --- 4. GraphQL POST Mutations (Tweet, Delete, Like, Retweet, Bookmark, Pin) ---
    NSString *operation = nil;
    NSString *queryId = nil;
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    NSString *status = @"";
    NSString *replyTo = nil;
    NSUInteger mediaCount = 0;
    NSString *contextId = nil;

    if (op == TEOperationHomeTimeline) {
        BOOL isLatest = [request.URL.path hasSuffix:kHomeLatestTimelinePath];
        operation = isLatest ? @"HomeLatestTimeline" : @"HomeTimeline";
        queryId = isLatest
            ? TEQueryIdForKey(prefs, @"home_latest_query_id", kQueryIdHomeLatestTimeline)
            : TEQueryIdForKey(prefs, @"home_query_id", kQueryIdHomeTimeline);
        NSString *cursor = form[@"cursor"];
        NSInteger reqCount = [form[@"count"] integerValue];
        if (reqCount <= 0) reqCount = 20;
        if (reqCount > 40) reqCount = 40;
        NSMutableDictionary *vars = [@{
            @"count": @(reqCount),
            @"includePromotedContent": @NO,
            @"latestControlAvailable": @YES,
            @"requestContext": cursor.length ? @"ptr" : @"launch",
        } mutableCopy];
        if (cursor.length) vars[@"cursor"] = cursor;
        payload[@"variables"] = vars;
        payload[@"features"] = TEFeatures(prefs);
    } else if (op == TEOperationTweet) {
        NSDictionary *variables = tweetVariables;
        status = variables[@"tweet_text"];
        mediaCount = [variables[@"media"][@"media_entities"] count];
        replyTo = variables[@"reply"][@"in_reply_to_tweet_id"];

        BOOL isLongNote = (status.length > 280);
        if (isLongNote) {
            operation = @"CreateNoteTweet";
            queryId = TEQueryIdForKey(prefs, @"note_tweet_query_id", kQueryIdCreateNoteTweet);
        } else {
            operation = @"CreateTweet";
            queryId = TEQueryIdForKey(prefs, @"query_id", kQueryIdCreateTweet);
        }
        payload[@"variables"] = variables;
        payload[@"features"]  = TEFeatures(prefs);
        NSDictionary *ft = [NSJSONSerialization JSONObjectWithData:
            [kTEFullFieldTogglesJSON dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
        if ([ft isKindOfClass:[NSDictionary class]]) payload[@"fieldToggles"] = ft;
    } else if (op == TEOperationDeleteTweet) {
        NSString *targetId = subjectId.length ? subjectId : form[@"id"];
        if (!targetId.length) return nil;
        NSString *rtSource = gTEIsV6 ? TEV6LookupRetweetSource(targetId) : nil;
        if (rtSource.length) {
            operation = @"DeleteRetweet";
            queryId = TEQueryIdForKey(prefs, @"unretweet_query_id", kQueryIdUnretweet);
            payload[@"variables"] = @{ @"source_tweet_id": rtSource, @"dark_request": @NO };
            contextId = rtSource;
        } else {
            operation = @"DeleteTweet";
            queryId = TEQueryIdForKey(prefs, @"delete_query_id", kQueryIdDeleteTweet);
            payload[@"variables"] = @{ @"tweet_id": targetId, @"dark_request": @NO };
            contextId = targetId;
        }
    } else if (op == TEOperationBookmarkAdd || op == TEOperationBookmarkRemove) {
        NSString *targetId = form[@"tweet_id"] ?: form[@"id"] ?: subjectId;
        if (!targetId.length) return nil;
        BOOL isAdd = (op == TEOperationBookmarkAdd);
        operation = isAdd ? @"CreateBookmark" : @"DeleteBookmark";
        queryId = isAdd
            ? TEQueryIdForKey(prefs, @"bookmark_add_query_id", kQueryIdCreateBookmark)
            : TEQueryIdForKey(prefs, @"bookmark_remove_query_id", kQueryIdDeleteBookmark);
        payload[@"variables"] = @{ @"tweet_id": targetId };
        contextId = targetId;
    } else if (op == TEOperationPinTweet || op == TEOperationUnpinTweet) {
        NSString *targetId = form[@"id"] ?: form[@"tweet_id"] ?: subjectId;
        if (!targetId.length) return nil;
        BOOL isPin = (op == TEOperationPinTweet);
        operation = isPin ? @"PinTweet" : @"UnpinTweet";
        queryId = isPin
            ? TEQueryIdForKey(prefs, @"pin_query_id", kQueryIdPinTweet)
            : TEQueryIdForKey(prefs, @"unpin_query_id", kQueryIdUnpinTweet);
        payload[@"variables"] = @{ @"tweet_id": targetId };
        contextId = targetId;
    } else {
        BOOL isFavorite = (op == TEOperationFavorite || op == TEOperationUnfavorite);
        NSString *targetId = isFavorite ? form[@"id"] : subjectId;
        NSString *prefsKey = nil, *builtIn = nil, *variableKey = @"tweet_id";
        switch (op) {
            case TEOperationFavorite:
                operation = @"FavoriteTweet";
                prefsKey = @"favorite_query_id";   builtIn = kQueryIdFavorite;
                break;
            case TEOperationUnfavorite:
                operation = @"UnfavoriteTweet";
                prefsKey = @"unfavorite_query_id"; builtIn = kQueryIdUnfavorite;
                break;
            case TEOperationRetweet:
                operation = @"CreateRetweet";
                prefsKey = @"retweet_query_id";    builtIn = kQueryIdRetweet;
                break;
            default:
                operation = @"DeleteRetweet";
                prefsKey = @"unretweet_query_id";  builtIn = kQueryIdUnretweet;
                variableKey = @"source_tweet_id";
                break;
        }
        if (targetId.length == 0) {
            TE_LOG(@"ERROR: no tweet id for %@; skipping", operation);
            return nil;
        }
        queryId = TEQueryIdForKey(prefs, prefsKey, builtIn);
        if (op == TEOperationRetweet || op == TEOperationUnretweet) {
            payload[@"variables"] = @{ variableKey: targetId, @"dark_request": @NO };
        } else {
            payload[@"variables"] = @{ variableKey: targetId };
        }
        contextId = targetId;
    }
    payload[@"queryId"] = queryId;

    NSData *jsonBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
    if (!jsonBody) {
        TE_LOG(@"ERROR: could not serialize GraphQL payload; skipping");
        return nil;
    }

    NSString *newURLString = [NSString stringWithFormat:
        @"https://api.twitter.com/graphql/%@/%@", queryId, operation];

    NSMutableURLRequest *req = [request mutableCopy];
    req.URL = [NSURL URLWithString:newURLString];
    req.HTTPMethod = @"POST";
    req.HTTPBody = jsonBody;
    [req setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    [req setValue:@"application/json" forHTTPHeaderField:@"accept"];
    [req setValue:[NSString stringWithFormat:@"%lu", (unsigned long)jsonBody.length]
        forHTTPHeaderField:@"content-length"];

    if (webSession) {
        TEApplyWebSessionToRequest(req, webSession[@"auth_token"], webSession[@"ct0"]);
    } else {
        NSString *auth = TEBuildOAuthHeader(@"POST", newURLString, nil,
            kConsumerKey, kConsumerSecret, token, tokenSecret);
        [req setValue:auth forHTTPHeaderField:@"authorization"];
    }

    NSMutableDictionary *context = [@{
        @"op": operation,
        @"body": jsonBody,
        @"token": token ?: @"",
        @"secret": tokenSecret ?: @"",
    } mutableCopy];
    if (contextId.length) context[@"id"] = contextId;
    if (replyTo.length) context[@"isReply"] = @YES;
    if (webSession) context[@"webSession"] = webSession;
    if (accountId) context[@"accountId"] = accountId;

    [req setValue:TEStashContext(context) forHTTPHeaderField:kTEBodyHeader];

    TE_LOG(@"rewrote -> %@ (text=%lu chars, media=%lu[%@], reply=%@, auth=%@)", operation,
        (unsigned long)status.length, (unsigned long)mediaCount,
        form[@"media_ids"] ?: @"-",
        replyTo ?: @"none", webSession ? @"web" : @"oauth1");
    if (gTEDebug) {
        NSString *json = [[NSString alloc] initWithData:jsonBody encoding:NSUTF8StringEncoding];
        if (json.length > 1600) json = [json substringToIndex:1600];
        TE_DBG(@"  formKeys=%@\n  payload=%@",
            [[form allKeys] componentsJoinedByString:@","], json);
    }
    return req;
}

static NSURL *TEWriteTempBody(NSData *body) {
    NSString *name = [NSString stringWithFormat:@"te_%@.json", [[NSUUID UUID] UUIDString]];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    [body writeToFile:path atomically:YES];
    return [NSURL fileURLWithPath:path];
}

typedef void (^TECompletion)(NSData *, NSURLResponse *, NSError *);

static TECompletion TEWrapCompletion(TECompletion ch) {
    if (!ch || !gTEDebug) return ch;
    return ^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]]
            ? ((NSHTTPURLResponse *)resp).statusCode : -1;
        NSString *body = data.length
            ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
            : @"(empty)";
        if (body.length > 2000) body = [body substringToIndex:2000];
        TE_DBG(@"response status=%ld err=%@ body=%@",
            (long)code, err.localizedDescription ?: @"(none)", body);
        ch(data, resp, err);
    };
}

%hook NSURLSession

+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                  delegate:(id)delegate
                             delegateQueue:(NSOperationQueue *)queue {
    if (gTEActive) TEInstallProtocol(configuration);
    NSURLSession *session = %orig;
#if TE_DIAG
    TE_DBG(@"session create: id=%@ class=%@",
        configuration.identifier ?: @"(default)", NSStringFromClass([session class]));
#endif
    return session;
}

+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration {
    if (gTEActive) TEInstallProtocol(configuration);
    NSURLSession *session = %orig;
#if TE_DIAG
    TE_DBG(@"session create(cfg): id=%@ class=%@",
        configuration.identifier ?: @"(default)", NSStringFromClass([session class]));
#endif
    return session;
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(TECompletion)ch {
    if (!gTEActive || [request valueForHTTPHeaderField:kTEInternalHeader] != nil) return %orig;
    if (gTEIsV6 && TEIsTwitterHost(request.URL.host))
        TE_DBG(@"v6 dataTask+ch %@ %@", request.HTTPMethod ?: @"GET", request.URL.path ?: @"/");
    TETraceRequest(@"dataTask+ch", request);
    NSMutableURLRequest *rw = TEBuildRewrite(request, request.HTTPBody);
    if (rw) return %orig(rw, TEWrapCompletion(ch));
    return %orig;
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request {
    if (!gTEActive || [request valueForHTTPHeaderField:kTEInternalHeader] != nil) return %orig;
    if (gTEIsV6 && TEIsTwitterHost(request.URL.host))
        TE_DBG(@"v6 dataTask %@ %@", request.HTTPMethod ?: @"GET", request.URL.path ?: @"/");
    TETraceRequest(@"dataTask", request);
    NSMutableURLRequest *rw = TEBuildRewrite(request, request.HTTPBody);
    if (rw) return %orig(rw);
    return %orig;
}

- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromData:(NSData *)bodyData {
    if (!gTEActive || [request valueForHTTPHeaderField:kTEInternalHeader] != nil) return %orig;
    if (gTEIsV6 && TEIsTwitterHost(request.URL.host))
        TE_DBG(@"v6 uploadTask+data %@ %@", request.HTTPMethod ?: @"POST", request.URL.path ?: @"/");
    TETraceRequest(@"uploadTask+data", request);
    NSMutableURLRequest *rw = TEBuildRewrite(request, bodyData);
    if (rw) {
        TE_DBG(@"upload(data) rewritten; %lu bytes", (unsigned long)rw.HTTPBody.length);
        return %orig(rw, rw.HTTPBody ?: [NSData data]);
    }
    return %orig;
}

- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromData:(NSData *)bodyData
                                completionHandler:(TECompletion)ch {
    if (!gTEActive || [request valueForHTTPHeaderField:kTEInternalHeader] != nil) return %orig;
    if (gTEIsV6 && TEIsTwitterHost(request.URL.host))
        TE_DBG(@"v6 uploadTask+data+ch %@ %@", request.HTTPMethod ?: @"POST", request.URL.path ?: @"/");
    TETraceRequest(@"uploadTask+data+ch", request);
    NSMutableURLRequest *rw = TEBuildRewrite(request, bodyData);
    if (rw) return %orig(rw, rw.HTTPBody ?: [NSData data], TEWrapCompletion(ch));
    return %orig;
}

- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromFile:(NSURL *)fileURL {
    if (!gTEActive || [request valueForHTTPHeaderField:kTEInternalHeader] != nil) return %orig;
    TETraceRequest(@"uploadTask+file", request);
    if (!TEIsInterceptedRequest(request)) return %orig;
    NSMutableURLRequest *rw = TEBuildRewrite(request,
        [NSData dataWithContentsOfURL:fileURL]);
    if (rw) {
        NSURL *tmp = TEWriteTempBody(rw.HTTPBody ?: [NSData data]);
        TE_DBG(@"upload(file) rewritten; %lu bytes -> %@",
            (unsigned long)rw.HTTPBody.length, tmp.path);
        return %orig(rw, tmp);
    }
    return %orig;
}

- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromFile:(NSURL *)fileURL
                                completionHandler:(TECompletion)ch {
    if (!gTEActive || [request valueForHTTPHeaderField:kTEInternalHeader] != nil) return %orig;
    TETraceRequest(@"uploadTask+file+ch", request);
    if (!TEIsInterceptedRequest(request)) return %orig;
    NSMutableURLRequest *rw = TEBuildRewrite(request,
        [NSData dataWithContentsOfURL:fileURL]);
    if (rw) {
        NSURL *tmp = TEWriteTempBody(rw.HTTPBody ?: [NSData data]);
        TE_DBG(@"upload(file+ch) rewritten; %lu bytes -> %@",
            (unsigned long)rw.HTTPBody.length, tmp.path);
        return %orig(rw, tmp, TEWrapCompletion(ch));
    }
    return %orig;
}

%end

// Observe HTTP errors on login routes and (when debug=1) any failing Twitter API path.
%hook NSHTTPURLResponse

- (NSInteger)statusCode {
    NSInteger status = %orig;
    if (!gTEActive) return status;
#if TE_LOGIN_DIAG
    static char traced;
    if (!objc_getAssociatedObject(self, &traced)) {
        NSString *label = TELoginTraceRoute(self.URL);
        if (label) {
            objc_setAssociatedObject(self, &traced, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            TE_LOG(@"login trace HTTP %ld %@", (long)status, label);
        }
    }
#endif
    if (status < 400 || status > 599) return status;
    static char logged;
    if (objc_getAssociatedObject(self, &logged)) return status;
    NSURL *url = self.URL;
    if (!TEIsTwitterHost(url.host)) return status;

    NSString *route = TEKnownLoginRoute(url.path);
    if (route) {
        objc_setAssociatedObject(self, &logged, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        id enabled = TELoadPrefs(NULL)[@"enabled"];
        if (![enabled respondsToSelector:@selector(boolValue)] || [enabled boolValue]) {
            TE_LOG(@"login HTTP %ld %@", (long)status, route);
        }
    } else if (gTEDebug) {
        objc_setAssociatedObject(self, &logged, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        TE_DBG(@"HTTP %ld %@", (long)status, url.path);
    }
    return status;
}

%end

// Bypass Twitter 7.29.1's expired app-specific TLS certificate pin check while
// keeping iOS system certificate verification intact.
%hook TNUTLSTrustEvaluator

- (BOOL)_isPinnedCertificateChain:(SecTrustRef)trust {
    NSDictionary *prefs = TELoadPrefs(NULL);
    id enabled = prefs[@"enabled"];
    if ([enabled respondsToSelector:@selector(boolValue)] && ![enabled boolValue]) {
        return %orig(trust);
    }
    return YES;
}

%end

// Keep the profile tweets timeline in the URT bucket so 7.29.1 requests
// /2/timeline/profile/<id>.json, which we answer via UserTweets / UserTweetsAndReplies.
static NSString *TEUrtProfileKey(void) {
    static NSString *key;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *symbol = dlsym(RTLD_DEFAULT,
            "T1FeatureSwitchUrtProfileTweetsTimeline7086Key");
        if (symbol) key = (__bridge NSString *)(*(CFStringRef *)symbol);
        TE_LOG(@"URT profile switch key = %@", key ?: @"(symbol not found)");
    });
    return key;
}

static BOOL TEIsUrtProfileKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]]) return NO;
    NSString *known = TEUrtProfileKey();
    return (known.length && [key isEqualToString:known])
        || [key rangeOfString:@"urt_profile_tweets_timeline"].location != NSNotFound;
}

static BOOL TEIsUrtNtabKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]]) return NO;
    return [key isEqualToString:@"ios_ntab_urt_6720"] ||
           [key isEqualToString:@"ntab_urt"];
}

static BOOL TEApplyUrtOverride(NSString *key, BOOL value) {
    if (TEIsUrtNtabKey(key)) {
        return YES;
    }
    if (!TEIsUrtProfileKey(key)) return value;
    id override = TELoadPrefs(NULL)[@"urt_profile"];
    if ([override respondsToSelector:@selector(boolValue)]) {
        TE_LOG(@"URT profile switch %@: app says %d, forcing %d", key,
            (int)value, (int)[override boolValue]);
        return [override boolValue];
    }
    return value;
}

static NSString *TEUrtBucketOverride(NSString *key, NSString *value) {
    if (TEIsUrtNtabKey(key)) {
        if (![value isEqualToString:@"ntab_urt"])
            TE_LOG(@"URT ntab bucket %@: app has '%@', using 'ntab_urt'", key, value);
        return @"ntab_urt";
    }
    if (!TEIsUrtProfileKey(key)) return value;
    id override = TELoadPrefs(NULL)[@"urt_profile"];
    NSString *bucket = ([override isKindOfClass:[NSString class]]
        && [override length]) ? override : @"enabled";
    if (![bucket isEqualToString:value])
        TE_LOG(@"URT profile bucket %@: app has '%@', using '%@'",
            key, value, bucket);
    return bucket;
}

static BOOL (*TEOrigPinnedChainV6Cls)(id, SEL, SecTrustRef);
static BOOL TEPinnedChainV6Cls(id self, SEL _cmd, SecTrustRef trust) {
    id enabled = TELoadPrefs(NULL)[@"enabled"];
    if ([enabled respondsToSelector:@selector(boolValue)] && ![enabled boolValue]) {
        return TEOrigPinnedChainV6Cls ? TEOrigPinnedChainV6Cls(self, _cmd, trust) : YES;
    }
    return YES;
}
static BOOL (*TEOrigPinnedChainV6Inst)(id, SEL, SecTrustRef);
static BOOL TEPinnedChainV6Inst(id self, SEL _cmd, SecTrustRef trust) {
    id enabled = TELoadPrefs(NULL)[@"enabled"];
    if ([enabled respondsToSelector:@selector(boolValue)] && ![enabled boolValue]) {
        return TEOrigPinnedChainV6Inst ? TEOrigPinnedChainV6Inst(self, _cmd, trust) : YES;
    }
    return YES;
}
static BOOL TEDisableSPDYBool(id self, SEL _cmd) { return NO; }
static void TEDisableSPDYVoid(id self, SEL _cmd) {}
static void TEDisableSPDYVoidArg(id self, SEL _cmd, id arg) {}

static void TEInstallV6Hooks(void) {
    // TLS pinning bypass for v6 (class method on 6.13.6, handle instance too for safety).
    SEL pinSel = sel_registerName("_isPinnedCertificateChain:");
    for (NSString *clsName in @[ @"TFNTwitterTLSTrustEvaluator", @"TNLTLSTrustEvaluator" ]) {
        Class cls = objc_lookUpClass(clsName.UTF8String);
        if (!cls) continue;
        Class meta = object_getClass(cls);
        if (meta && class_getInstanceMethod(meta, pinSel)) {
            MSHookMessageEx(meta, pinSel, (IMP)TEPinnedChainV6Cls, (IMP *)&TEOrigPinnedChainV6Cls);
            TE_LOG(@"v6 hooked +[%@ _isPinnedCertificateChain:]", clsName);
        }
        if (class_getInstanceMethod(cls, pinSel)) {
            MSHookMessageEx(cls, pinSel, (IMP)TEPinnedChainV6Inst, (IMP *)&TEOrigPinnedChainV6Inst);
            TE_LOG(@"v6 hooked -[%@ _isPinnedCertificateChain:]", clsName);
        }
    }
    if (!gTEIsV6) return;
    // Disable CocoaSPDY on v6 so requests flow through NSURLConnection / NSURLProtocol.
    Class spdy = objc_lookUpClass("T1SPDYConfigurationChangeListener");
    if (spdy) {
        SEL sShould = sel_registerName("_shouldEnableSPDY");
        if (class_getInstanceMethod(spdy, sShould)) {
            MSHookMessageEx(spdy, sShould, (IMP)TEDisableSPDYBool, NULL);
        }
        SEL sEnabled = sel_registerName("spdyEnabled");
        if (class_getInstanceMethod(spdy, sEnabled)) {
            MSHookMessageEx(spdy, sEnabled, (IMP)TEDisableSPDYBool, NULL);
        }
        SEL sEnable = sel_registerName("_enableSPDY");
        if (class_getInstanceMethod(spdy, sEnable)) {
            MSHookMessageEx(spdy, sEnable, (IMP)TEDisableSPDYVoid, NULL);
        }
        SEL sEnableAcct = sel_registerName("_enableSPDYWithAccount:");
        if (class_getInstanceMethod(spdy, sEnableAcct)) {
            MSHookMessageEx(spdy, sEnableAcct, (IMP)TEDisableSPDYVoidArg, NULL);
        }
        TE_LOG(@"v6 disabled CocoaSPDY on T1SPDYConfigurationChangeListener");
    }
    [NSURLProtocol registerClass:[TETweetProtocol class]];
    TE_LOG(@"v6 registered TETweetProtocol globally for NSURLConnection");
}

%hook TFSFeatureSwitches

- (BOOL)boolForKey:(NSString *)key {
    BOOL value = %orig;
    return gTEActive ? TEApplyUrtOverride(key, value) : value;
}

- (BOOL)boolForName:(NSString *)name {
    BOOL value = %orig;
    return gTEActive ? TEApplyUrtOverride(name, value) : value;
}

- (NSString *)stringForKey:(NSString *)key {
    NSString *value = %orig;
    return gTEActive ? TEUrtBucketOverride(key, value) : value;
}

- (NSString *)stringForName:(NSString *)name {
    NSString *value = %orig;
    return gTEActive ? TEUrtBucketOverride(name, value) : value;
}

%end

%ctor {
    NSInteger major = TEAppMajorVersion();
    gTEActive = (major >= 6);
    gTEIsV6 = (major == 6);
    if (!gTEActive) {
        return;
    }
    NSString *prefsError = nil;
    NSDictionary *prefs = TELoadPrefs(&prefsError);
#if TE_LOGIN_DIAG
    if (!prefs[@"enabled"] || [prefs[@"enabled"] boolValue]) {
        gTELoginTraceUntil = [NSProcessInfo processInfo].systemUptime + 600;
        TE_LOG(@"login trace ready for 10 minutes");
    }
#endif
#if TE_DIAG
    TE_LOG(@"DIAGNOSTIC build: request tracing + backtraces enabled");
    TE_LOG(@"shared session concrete class = %@",
        NSStringFromClass([[NSURLSession sharedSession] class]));
#endif
    if ([prefs[@"dump_keychain"] boolValue]) TEDumpKeychain();

    int token;
    notify_register_dispatch("com.himais0giiiin.twenabler/quit", &token,
        dispatch_get_main_queue(), ^(int t) {
            TE_LOG(@"quit requested from settings");
            exit(0);
        });

    TEInstallV6Hooks();

    id override = prefs[@"token_secret"];
    BOOL hasOverride = [override isKindOfClass:[NSString class]]
        && [override length] > 0;
    gTEHasWebSession = (TEReadWebSession(@"default") != nil);
    TE_LOG(@"loaded v1.1.0; rewrite active (app=%ld, v6=%d, debug=%d, secret=%@, webSession=%d)",
        (long)major, (int)gTEIsV6, (int)gTEDebug,
        hasOverride ? @"prefs override" : @"keychain",
        (int)gTEHasWebSession);
    TE_DBG(@"container = %@", NSHomeDirectory());
}

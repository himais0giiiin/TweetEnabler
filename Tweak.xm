// TweetEnabler - Twitter for iPhone 7.29.1 talks to the v1.1 REST API, which
// is retired. Catch those requests, re-issue them against GraphQL signed with
// the old Twitter-for-iPhone consumer key (still accepted for OAuth 1.0a), and
// translate the answer back into the v1.1 shape the app parses.
//
// The composer posts through -[NSURLSession uploadTaskWithRequest:fromData:],
// delegate-based, on the default foreground session. The other task creators
// are hooked too so the media variants can't slip past.

#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonHMAC.h>
#import <Security/Security.h>
#import <sys/stat.h>
#import <errno.h>
#import <notify.h>
#import <dlfcn.h>
#import "TELog.h"

BOOL gTEDebug = TE_DEBUG_FORCED;

// The "Twitter for iPhone" pair, public for years. The key also arrives on the
// request we're rewriting; only the secret has to live here.
static NSString *const kConsumerKey    = @"IQKbtAYlXLripLGPWd0HUA";
static NSString *const kConsumerSecret = @"GgDYlkSvaPxGxC4X8liwpUoqKwwr3lCADbz8A7ADU";

// Captured from a working x.com CreateTweet request.
static NSString *const kQueryId = @"hIL9XdleMYEtVXOZVbr8Bg";
static NSString *const kFeaturesJSON = @"{\"premium_content_api_read_enabled\":false,\"communities_web_enable_tweet_community_results_fetch\":true,\"c9s_tweet_anatomy_moderator_badge_enabled\":true,\"responsive_web_grok_analyze_button_fetch_trends_enabled\":false,\"responsive_web_grok_analyze_post_followups_enabled\":true,\"rweb_cashtags_composer_attachment_enabled\":true,\"responsive_web_jetfuel_frame\":true,\"responsive_web_grok_share_attachment_enabled\":true,\"responsive_web_grok_annotations_enabled\":true,\"responsive_web_edit_tweet_api_enabled\":true,\"rweb_conversational_replies_downvote_enabled\":false,\"graphql_is_translatable_rweb_tweet_is_translatable_enabled\":true,\"view_counts_everywhere_api_enabled\":true,\"longform_notetweets_consumption_enabled\":true,\"responsive_web_twitter_article_tweet_consumption_enabled\":true,\"content_disclosure_indicator_enabled\":true,\"content_disclosure_ai_generated_indicator_enabled\":true,\"responsive_web_grok_show_grok_translated_post\":true,\"responsive_web_grok_analysis_button_from_backend\":true,\"post_ctas_fetch_enabled\":false,\"longform_notetweets_rich_text_read_enabled\":true,\"longform_notetweets_inline_media_enabled\":false,\"profile_label_improvements_pcf_label_in_post_enabled\":true,\"responsive_web_profile_redirect_enabled\":true,\"rweb_tipjar_consumption_enabled\":false,\"verified_phone_label_enabled\":false,\"articles_preview_enabled\":true,\"rweb_cashtags_enabled\":true,\"responsive_web_grok_community_note_auto_translation_is_enabled\":true,\"responsive_web_graphql_skip_user_profile_image_extensions_enabled\":false,\"freedom_of_speech_not_reach_fetch_enabled\":true,\"standardized_nudges_misinfo\":true,\"tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled\":true,\"responsive_web_grok_image_annotation_enabled\":true,\"responsive_web_grok_imagine_annotation_enabled\":true,\"responsive_web_graphql_timeline_navigation_enabled\":true}";

static NSString *const kTweetPath = @"/statuses/update.json";

// Like and retweet are their own mutations, and unlike CreateTweet they take no
// features, just {"tweet_id": "..."}, so a queryId is all they need.
static NSString *const kFavoritePath    = @"/favorites/create.json";
static NSString *const kUnfavoritePath  = @"/favorites/destroy.json";
static NSString *const kRetweetMarker   = @"/statuses/retweet/";
static NSString *const kUnretweetMarker = @"/statuses/unretweet/";
static NSString *const kQueryIdFavorite   = @"lI07N6Otwv1PhnEgXILM7A";
static NSString *const kQueryIdUnfavorite = @"ZYKSe-w7KEslx3JhSIk5LA";
static NSString *const kQueryIdRetweet    = @"mbRO74GrOvSfRcJnlMapnQ";
static NSString *const kQueryIdUnretweet  = @"ZyZigVsNiFO6v1dEks1eWg";

// The app fetches the tweet before it will let you retweet it, so while this
// 404s the retweet button fails with "tweet not found" without ever sending a
// request. A GET, so the parameters go in the query string, and it wants its
// own feature set.
static NSString *const kShowMarker = @"/statuses/show";
static NSString *const kQueryIdShow = @"zAz9764BcLZOJ0JU2wrd1A";
static NSString *const kShowFeaturesJSON = @"{\"creator_subscriptions_tweet_preview_api_enabled\":true,\"premium_content_api_read_enabled\":false,\"communities_web_enable_tweet_community_results_fetch\":true,\"c9s_tweet_anatomy_moderator_badge_enabled\":true,\"responsive_web_grok_analyze_button_fetch_trends_enabled\":false,\"responsive_web_grok_analyze_post_followups_enabled\":false,\"responsive_web_jetfuel_frame\":false,\"responsive_web_grok_share_attachment_enabled\":true,\"articles_preview_enabled\":true,\"responsive_web_edit_tweet_api_enabled\":true,\"graphql_is_translatable_rweb_tweet_is_translatable_enabled\":true,\"view_counts_everywhere_api_enabled\":true,\"longform_notetweets_consumption_enabled\":true,\"responsive_web_twitter_article_tweet_consumption_enabled\":true,\"tweet_awards_web_tipping_enabled\":false,\"responsive_web_grok_show_grok_translated_post\":false,\"responsive_web_grok_analysis_button_from_backend\":false,\"creator_subscriptions_quote_tweet_preview_enabled\":false,\"freedom_of_speech_not_reach_fetch_enabled\":true,\"standardized_nudges_misinfo\":true,\"tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled\":true,\"longform_notetweets_rich_text_read_enabled\":true,\"longform_notetweets_inline_media_enabled\":true,\"profile_label_improvements_pcf_label_in_post_enabled\":true,\"rweb_tipjar_consumption_enabled\":true,\"verified_phone_label_enabled\":false,\"responsive_web_grok_image_annotation_enabled\":true,\"responsive_web_graphql_skip_user_profile_image_extensions_enabled\":false,\"responsive_web_graphql_timeline_navigation_enabled\":true,\"responsive_web_enhance_cards_enabled\":false}";
static NSString *const kShowFieldTogglesJSON = @"{\"withArticleRichContentState\":true,\"withArticlePlainText\":false,\"withGrokAnalyze\":false,\"withDisallowedReplyControls\":false}";

// Profile header and tweet list. users/show 404s ("@x doesn't exist") and
// timeline/user answers 200 with an empty body, so both need replacing. The app
// asks users/show by user_id and there is no capturable UserByRestId query, but
// UserTweets embeds the whole author object, so the profile is read out of the
// timeline response instead.
static NSString *const kUserShowPath     = @"/users/show.json";
static NSString *const kUserTimelinePath = @"/timeline/user.json";
// With the URT bucket forced on the profile screen asks for this instead. Same
// dead stub, but it wants the URT envelope back.
static NSString *const kProfileTimelineMarker = @"/timeline/profile/";
static NSString *const kQueryIdUserTweets    = @"eoJ5zbv51Z_KVl81v9PmLQ";
static NSString *const kQueryIdUserByScreen  = @"Gb-d6r0vxPOADdG62OEBpQ";
static NSString *const kUserTweetsFeaturesJSON = @"{\"rweb_video_screen_enabled\":false,\"rweb_cashtags_enabled\":true,\"profile_label_improvements_pcf_label_in_post_enabled\":true,\"responsive_web_profile_redirect_enabled\":true,\"rweb_tipjar_consumption_enabled\":false,\"verified_phone_label_enabled\":false,\"creator_subscriptions_tweet_preview_api_enabled\":true,\"responsive_web_graphql_timeline_navigation_enabled\":true,\"premium_content_api_read_enabled\":false,\"communities_web_enable_tweet_community_results_fetch\":true,\"c9s_tweet_anatomy_moderator_badge_enabled\":true,\"responsive_web_grok_analyze_button_fetch_trends_enabled\":false,\"responsive_web_grok_analyze_post_followups_enabled\":true,\"rweb_cashtags_composer_attachment_enabled\":true,\"responsive_web_jetfuel_frame\":true,\"responsive_web_grok_share_attachment_enabled\":true,\"responsive_web_grok_annotations_enabled\":true,\"articles_preview_enabled\":true,\"responsive_web_edit_tweet_api_enabled\":true,\"rweb_conversational_replies_downvote_enabled\":false,\"graphql_is_translatable_rweb_tweet_is_translatable_enabled\":true,\"view_counts_everywhere_api_enabled\":true,\"longform_notetweets_consumption_enabled\":true,\"responsive_web_twitter_article_tweet_consumption_enabled\":true,\"content_disclosure_indicator_enabled\":true,\"content_disclosure_ai_generated_indicator_enabled\":true,\"responsive_web_grok_show_grok_translated_post\":true,\"responsive_web_grok_analysis_button_from_backend\":true,\"post_ctas_fetch_enabled\":false,\"freedom_of_speech_not_reach_fetch_enabled\":true,\"standardized_nudges_misinfo\":true,\"tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled\":true,\"longform_notetweets_rich_text_read_enabled\":true,\"longform_notetweets_inline_media_enabled\":false,\"responsive_web_grok_image_annotation_enabled\":true,\"responsive_web_grok_imagine_annotation_enabled\":true,\"responsive_web_grok_community_note_auto_translation_is_enabled\":true,\"responsive_web_enhance_cards_enabled\":false}";
static NSString *const kUserByScreenFeaturesJSON = @"{\"hidden_profile_subscriptions_enabled\":true,\"profile_label_improvements_pcf_label_in_post_enabled\":true,\"responsive_web_profile_redirect_enabled\":true,\"rweb_tipjar_consumption_enabled\":false,\"verified_phone_label_enabled\":false,\"subscriptions_verification_info_is_identity_verified_enabled\":true,\"subscriptions_verification_info_verified_since_enabled\":true,\"highlights_tweets_tab_ui_enabled\":true,\"responsive_web_twitter_article_notes_tab_enabled\":true,\"subscriptions_feature_can_gift_premium\":true,\"creator_subscriptions_tweet_preview_api_enabled\":true,\"responsive_web_graphql_timeline_navigation_enabled\":true}";

typedef NS_ENUM(NSInteger, TEOperation) {
    TEOperationNone = 0,
    TEOperationTweet,
    TEOperationFavorite,
    TEOperationUnfavorite,
    TEOperationRetweet,
    TEOperationUnretweet,
    TEOperationShow,
    TEOperationUserShow,
    TEOperationUserTimeline,
};

// Marks a request we rewrote so the protocol below claims it, and carries the
// key to its stashed body. Stripped before the request goes out.
static NSString *const kTEBodyHeader = @"X-TweetEnabler-Body";
// Marks the protocol's own request so it doesn't re-enter.
static NSString *const kTEInternalHeader = @"X-TweetEnabler-Internal";

// Re-read per intercepted request, so flipping a setting applies to the next
// one. Loads the bytes by hand instead of +dictionaryWithContentsOfFile: to be
// able to report why it failed: the plist is often written from the host over
// AFC, which is where the owner/permission problems come from.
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

// RFC 3986 unreserved set. Cached; percent-encoding runs ~14x per signature.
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
    return [s stringByAddingPercentEncodingWithAllowedCharacters:TEUnreservedSet()];
}

static NSString *TEHmacSha1Base64(NSString *data, NSString *key) {
    NSData *k = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSData *d = [data dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char buf[CC_SHA1_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA1, k.bytes, k.length, d.bytes, d.length, buf);
    return [[NSData dataWithBytes:buf length:sizeof(buf)]
        base64EncodedStringWithOptions:0];
}

// Pulls oauth_token="XYZ" and friends out of the app's Authorization header.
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

// A JSON POST body stays out of the signature base string (the content type is
// not form-encoded), so those pass queryParams = nil and the six oauth_* keys,
// written here already sorted, are the entire base. GET parameters do count,
// and get merged and sorted properly below.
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
        // Sorted by encoded key, as the spec wants. The header still advertises
        // only the oauth_* ones.
        NSMutableArray *pairs = [NSMutableArray arrayWithCapacity:
            queryParams.count + count];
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

// Twitter changes the feature flags without notice, so a `features` string in
// the prefs takes a fresh capture. The built-in set is parsed once.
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
            [kFeaturesJSON dataUsingEncoding:NSUTF8StringEncoding]
            options:0 error:NULL];
    });
    return features;
}

// Same for the queryId, which is versioned alongside them.
static NSString *TEQueryId(NSDictionary *prefs) {
    id override = prefs[@"query_id"];
    if ([override isKindOfClass:[NSString class]] && [override length])
        return override;
    return kQueryId;
}

// How the token secret was found in the first place: we run inside Twitter and
// share its keychain access groups. Writes plaintext secrets to /var/mobile, so
// it only runs when `dump_keychain` asks for it.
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
            NSData *data = it[(__bridge id)kSecValueData];
            NSString *asStr = data ? [[NSString alloc] initWithData:data
                                encoding:NSUTF8StringEncoding] : nil;
            [out appendFormat:@"svc=%@\n  acct=%@\n  grp=%@\n",
                it[(__bridge id)kSecAttrService],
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

// The secret is already on the device: a generic-password item whose account is
// the oauth_token and whose data is the secret. Asking for it per request means
// no setup and multi-account for free, since the token comes off the request
// being signed. `token_secret` in the prefs survives as a manual override.
static NSString *TESecretFromKeychain(NSString *oauthToken) {
    if (oauthToken.length == 0) return nil;

    // It only changes when the account is re-authenticated.
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSString *hit = cache[oauthToken];
        if (hit) return hit;
    }

    // Account-only is the fallback in case another app version files it under a
    // different service name.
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

// The read operations put everything in the query string, and for a GET those
// parameters count towards the signature.
static NSMutableURLRequest *TEBuildGraphQLGet(NSString *operation,
                                              NSString *queryId,
                                              NSString *variablesJSON,
                                              NSString *featuresJSON,
                                              NSString *fieldTogglesJSON,
                                              NSString *token,
                                              NSString *tokenSecret) {
    if (queryId.length == 0 || variablesJSON.length == 0
        || token.length == 0 || tokenSecret.length == 0) return nil;

    NSMutableDictionary *query = [@{ @"variables": variablesJSON } mutableCopy];
    if (featuresJSON.length)     query[@"features"] = featuresJSON;
    if (fieldTogglesJSON.length) query[@"fieldToggles"] = fieldTogglesJSON;

    NSString *baseURL = [NSString stringWithFormat:
        @"https://api.twitter.com/graphql/%@/%@", queryId, operation];
    NSString *auth = TEBuildOAuthHeader(@"GET", baseURL, query,
        kConsumerKey, kConsumerSecret, token, tokenSecret);

    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *k in query) {
        [parts addObject:[NSString stringWithFormat:@"%@=%@",
            TEPctEncode(k), TEPctEncode(query[k])]];
    }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:
        [NSURL URLWithString:[baseURL stringByAppendingFormat:@"?%@",
            [parts componentsJoinedByString:@"&"]]]];
    req.HTTPMethod = @"GET";
    [req setValue:auth forHTTPHeaderField:@"authorization"];
    [req setValue:@"application/json" forHTTPHeaderField:@"accept"];
    return req;
}

// Stands in for statuses/show, and runs again after a retweet: CreateRetweet
// answers with the new id alone, where v1.1 promised the whole tweet.
static NSMutableURLRequest *TEBuildShowRequest(NSString *tweetId,
                                               NSString *token,
                                               NSString *tokenSecret,
                                               NSDictionary *prefs) {
    if (tweetId.length == 0) return nil;
    id queryOverride = prefs[@"show_query_id"];
    NSString *queryId = ([queryOverride isKindOfClass:[NSString class]]
        && [queryOverride length]) ? queryOverride : kQueryIdShow;
    id featuresOverride = prefs[@"show_features"];
    NSString *features = ([featuresOverride isKindOfClass:[NSString class]]
        && [featuresOverride length]) ? featuresOverride : kShowFeaturesJSON;

    return TEBuildGraphQLGet(@"TweetResultByRestId", queryId,
        [NSString stringWithFormat:@"{\"tweetId\":\"%@\",\"withCommunity\":false,"
            @"\"includePromotedContent\":false,\"withVoice\":false}", tweetId],
        features, kShowFieldTogglesJSON, token, tokenSecret);
}

// Serves both timeline/user and users/show by user_id; the response embeds the
// author, so one query covers both.
static NSMutableURLRequest *TEBuildUserTweetsRequest(NSString *userId,
                                                     NSString *token,
                                                     NSString *tokenSecret,
                                                     NSDictionary *prefs) {
    if (userId.length == 0) return nil;
    id queryOverride = prefs[@"user_tweets_query_id"];
    NSString *queryId = ([queryOverride isKindOfClass:[NSString class]]
        && [queryOverride length]) ? queryOverride : kQueryIdUserTweets;

    return TEBuildGraphQLGet(@"UserTweets", queryId,
        [NSString stringWithFormat:@"{\"userId\":\"%@\",\"count\":40,"
            @"\"includePromotedContent\":false,"
            @"\"withQuickPromoteEligibilityTweetFields\":true,"
            @"\"withVoice\":true}", userId],
        kUserTweetsFeaturesJSON, @"{\"withArticlePlainText\":false}",
        token, tokenSecret);
}

// Everything below turns a GraphQL envelope back into the v1.1 object 7.29.1
// expects. Without it the tweet posts but the composer says "failed to send"
// and keeps the draft.
//
// `legacy` is already v1.1-shaped; identity and avatar moved out to the wrapper
// in newer responses.
static NSDictionary *TEV11UserFromGraphQL(NSDictionary *userResult) {
    if (![userResult isKindOfClass:[NSDictionary class]]) return nil;
    if ([userResult[@"user"] isKindOfClass:[NSDictionary class]])
        userResult = userResult[@"user"];

    NSMutableDictionary *user = [userResult[@"legacy"] mutableCopy]
        ?: [NSMutableDictionary dictionary];
    NSString *userId = userResult[@"rest_id"];
    if (userId.length) {
        user[@"id_str"] = userId;
        user[@"id"] = @([userId longLongValue]);
    }
    NSDictionary *core = userResult[@"core"];
    for (NSString *k in @[@"name", @"screen_name", @"created_at"]) {
        if (core[k]) user[k] = core[k];
    }
    NSString *avatar = userResult[@"avatar"][@"image_url"];
    if (avatar) {
        user[@"profile_image_url_https"] = avatar;
        user[@"profile_image_url"] = avatar;
    }
    // Newer responses hoist most of the profile out of `legacy` into typed
    // sub-objects. Without this mapping the header renders blank.
    NSDictionary *counts = userResult[@"relationship_counts"];
    if (counts[@"followers"]) user[@"followers_count"] = counts[@"followers"];
    if (counts[@"following"]) user[@"friends_count"]   = counts[@"following"];

    NSDictionary *tweetCounts = userResult[@"tweet_counts"];
    if (tweetCounts[@"tweets"])       user[@"statuses_count"] = tweetCounts[@"tweets"];
    if (tweetCounts[@"media_tweets"]) user[@"media_count"] = tweetCounts[@"media_tweets"];

    if (userResult[@"action_counts"][@"favorites_count"])
        user[@"favourites_count"] = userResult[@"action_counts"][@"favorites_count"];
    if (userResult[@"banner"][@"image_url"])
        user[@"profile_banner_url"] = userResult[@"banner"][@"image_url"];
    if (userResult[@"location"][@"location"])
        user[@"location"] = userResult[@"location"][@"location"];
    if (userResult[@"profile_bio"][@"description"])
        user[@"description"] = userResult[@"profile_bio"][@"description"];
    if (userResult[@"profile_bio"][@"entities"])
        user[@"entities"] = userResult[@"profile_bio"][@"entities"];
    if (userResult[@"website"][@"url"])
        user[@"url"] = userResult[@"website"][@"url"];
    if (userResult[@"privacy"][@"protected"])
        user[@"protected"] = userResult[@"privacy"][@"protected"];
    if (userResult[@"verification"][@"verified"])
        user[@"verified"] = userResult[@"verification"][@"verified"];

    // Drives the Follow/Following button.
    NSDictionary *perspectives = userResult[@"relationship_perspectives"];
    for (NSString *k in @[@"following", @"followed_by", @"blocking",
                          @"blocked_by", @"muting"]) {
        if (perspectives[k]) user[k] = perspectives[k];
    }
    // Timeline users go through a stricter parser than the profile header, and
    // a user that fails to parse takes every tweet referencing it off screen.
    // GraphQL dropped these long ago; values below are what a live
    // /2/timeline/home.json still carries.
    NSDictionary *defaults = @{
        @"advertiser_account_service_levels": @[],
        @"advertiser_account_type":  @"none",
        @"analytics_type":           @"disabled",
        @"business_profile_state":   @"none",
        @"can_media_tag":            @NO,
        @"contributors_enabled":     @NO,
        @"default_profile":          @NO,
        @"default_profile_image":    @NO,
        @"fast_followers_count":     @0,
        @"follow_request_sent":      @NO,
        @"geo_enabled":              @NO,
        @"has_custom_timelines":     @NO,
        @"has_extended_profile":     @NO,
        @"has_no_screen_name":       @NO,
        @"is_translation_enabled":   @NO,
        @"is_translator":            @NO,
        @"lang":                     [NSNull null],
        @"listed_count":             @0,
        @"notifications":            @NO,
        @"pinned_tweet_ids":         @[],
        @"pinned_tweet_ids_str":     @[],
        @"profile_background_color": @"F5F8FA",
        @"profile_background_image_url":
            @"http://abs.twimg.com/images/themes/theme1/bg.png",
        @"profile_background_image_url_https":
            @"https://abs.twimg.com/images/themes/theme1/bg.png",
        @"profile_background_tile":  @NO,
        @"profile_interstitial_type": @"",
        @"profile_link_color":       @"1DA1F2",
        @"profile_location":         [NSNull null],
        @"profile_sidebar_border_color": @"C0DEED",
        @"profile_sidebar_fill_color":   @"DDEEF6",
        @"profile_text_color":       @"333333",
        @"profile_use_background_image": @YES,
        @"require_some_consent":     @NO,
        @"time_zone":                [NSNull null],
        @"translator_type":          @"none",
        @"utc_offset":               [NSNull null],
        @"withheld_in_countries":    @[],
    };
    for (NSString *k in defaults) {
        if (!user[k]) user[k] = defaults[k];
    }
    if (!user[@"normal_followers_count"] && user[@"followers_count"])
        user[@"normal_followers_count"] = user[@"followers_count"];
    if (!user[@"description"])  user[@"description"]  = @"";
    if (!user[@"location"])     user[@"location"]     = @"";
    if (!user[@"entities"])     user[@"entities"] = @{ @"description": @{@"urls": @[]} };

    if (user[@"id_str"] == nil) return nil;
    return user;
}

// `context` carries what the rewrite knew and the response doesn't repeat: the
// operation and the tweet it acted on.
static NSDictionary *TEV11TweetFromGraphQL(NSDictionary *json,
                                           NSDictionary *context) {
    NSDictionary *data = json[@"data"];
    NSString *targetId = context[@"id"];

    // [Un]FavoriteTweet answers {"data":{"favorite_tweet":"Done"}}: nothing to
    // translate, but v1.1 favorites/* returned a tweet and the app wants
    // something parseable, so acknowledge the state change itself.
    for (NSString *key in @[@"favorite_tweet", @"unfavorite_tweet"]) {
        id done = data[key];
        if (![done isKindOfClass:[NSString class]]) continue;
        if ([done caseInsensitiveCompare:@"Done"] != NSOrderedSame) return nil;
        NSMutableDictionary *ack = [@{
            @"favorited": @([key isEqualToString:@"favorite_tweet"]),
        } mutableCopy];
        if (targetId.length) {
            ack[@"id_str"] = targetId;
            ack[@"id"] = @([targetId longLongValue]);
        }
        return ack;
    }

    // Every mutation nests the tweet under its own key.
    NSDictionary *result = data[@"create_tweet"][@"tweet_results"][@"result"];
    if (![result isKindOfClass:[NSDictionary class]]) {
        result = data[@"create_retweet"][@"retweet_results"][@"result"];
    }
    if (![result isKindOfClass:[NSDictionary class]]) {
        result = data[@"delete_retweet"][@"source_tweet_results"][@"result"];
    }
    if (![result isKindOfClass:[NSDictionary class]]) {
        result = data[@"tweetResult"][@"result"];   // TweetResultByRestId
        // Limited-visibility tweets sit one level deeper.
        if ([result[@"tweet"] isKindOfClass:[NSDictionary class]]) {
            result = result[@"tweet"];
        }
    }
    NSDictionary *legacy = result[@"legacy"];
    if (![legacy isKindOfClass:[NSDictionary class]]) {
        // CreateRetweet gives back only the new retweet's rest_id. Enough to
        // stop the error and flip the button.
        NSString *newId = result[@"rest_id"];
        if (newId.length == 0 && targetId.length == 0) return nil;
        NSMutableDictionary *ack = [NSMutableDictionary dictionary];
        NSString *idStr = newId.length ? newId : targetId;
        ack[@"id_str"] = idStr;
        ack[@"id"] = @([idStr longLongValue]);
        ack[@"retweeted"] = @([context[@"op"] isEqualToString:@"CreateRetweet"]);
        return ack;
    }

    // full_text, entities, counts and reply ids are all in `legacy` already;
    // fold the identity fields back in from the wrapper.
    NSMutableDictionary *tweet = [legacy mutableCopy];
    NSString *restId = result[@"rest_id"];
    if (restId.length) {
        tweet[@"id_str"] = restId;
        tweet[@"id"] = @([restId longLongValue]);
    }
    if (legacy[@"full_text"]) tweet[@"text"] = legacy[@"full_text"];
    if (result[@"source"]) tweet[@"source"] = result[@"source"];

    NSDictionary *user = TEV11UserFromGraphQL(
        result[@"core"][@"user_results"][@"result"]);
    if (user) tweet[@"user"] = user;

    // A read right after the write can still report the old state, so the action
    // that was just performed wins.
    NSDictionary *force = context[@"force"];
    for (NSString *k in force) tweet[k] = force[k];
    return tweet;
}

// The unified timeline envelope: every tweet and user hoisted into
// globalObjects, with the entry list referring to them by id. Shape confirmed
// against a live /2/timeline/home.json.
static id TEV11TimelineFromGraphQL(NSDictionary *json, NSString *userId,
                                   BOOL asArray) {
    NSDictionary *userResult = json[@"data"][@"user"][@"result"];
    NSDictionary *timeline = userResult[@"timeline_v2"] ?: userResult[@"timeline"];
    NSArray *instructions = timeline[@"timeline"][@"instructions"];
    if (![instructions isKindOfClass:[NSArray class]]) return nil;

    NSMutableDictionary *tweets = [NSMutableDictionary dictionary];
    NSMutableDictionary *users  = [NSMutableDictionary dictionary];
    NSMutableArray *outEntries  = [NSMutableArray array];
    NSMutableArray *ordered     = [NSMutableArray array];  // plain array form
    NSMutableArray *cursors     = [NSMutableArray array];  // appended last

    NSMutableArray *(^addTweet)(NSDictionary *, NSString *) =
        ^NSMutableArray *(NSDictionary *itemContent, NSString *sortIndex) {
        NSDictionary *result = itemContent[@"tweet_results"][@"result"];
        if ([result[@"tweet"] isKindOfClass:[NSDictionary class]])
            result = result[@"tweet"];
        NSDictionary *tweet = TEV11TweetFromGraphQL(
            @{ @"data": @{ @"tweetResult": @{ @"result": result ?: @{} } } }, @{});
        NSString *tweetId = tweet[@"id_str"];
        if (tweetId.length == 0) return nil;

        // globalObjects keeps users separate and the tweet only references one.
        // The plain array form nests the user, the way v1.1 REST did.
        NSMutableDictionary *flat = [tweet mutableCopy];
        NSDictionary *user = flat[@"user"];
        if (user[@"id_str"]) {
            users[user[@"id_str"]] = user;
            flat[@"user_id"] = user[@"id"];
            flat[@"user_id_str"] = user[@"id_str"];
        }
        if (!asArray) [flat removeObjectForKey:@"user"];

        // GraphQL omits keys it has nothing to say about; the v1.1 parser wants
        // them there as null/false and drops the tweet otherwise. Values taken
        // from a live /2/timeline/home.json tweet.
        for (NSString *k in @[@"contributors", @"coordinates", @"geo", @"place",
                              @"supplemental_language", @"in_reply_to_screen_name",
                              @"in_reply_to_status_id", @"in_reply_to_status_id_str",
                              @"in_reply_to_user_id", @"in_reply_to_user_id_str"]) {
            if (!flat[k]) flat[k] = [NSNull null];
        }
        if (!flat[@"truncated"]) flat[@"truncated"] = @NO;
        if (!flat[@"possibly_sensitive"]) flat[@"possibly_sensitive"] = @NO;
        if (!flat[@"possibly_sensitive_editable"])
            flat[@"possibly_sensitive_editable"] = @YES;
        NSString *conversationId = flat[@"conversation_id_str"];
        if (conversationId.length && !flat[@"conversation_id"])
            flat[@"conversation_id"] = @([conversationId longLongValue]);
        // Replies carry the string form only, but the numeric twin is expected.
        for (NSString *k in @[@"in_reply_to_status_id", @"in_reply_to_user_id"]) {
            NSString *str = flat[[k stringByAppendingString:@"_str"]];
            if ([str isKindOfClass:[NSString class]] && str.length)
                flat[k] = @([str longLongValue]);
        }

        tweets[tweetId] = flat;
        [ordered addObject:flat];

        // A live /2/timeline/home.json sorts by tweet id. GraphQL's own
        // sortIndex is an unrelated sequence, and the app throws away entries it
        // can't place against the cursors.
        [outEntries addObject:@{
            @"entryId":   [@"tweet-" stringByAppendingString:tweetId],
            @"sortIndex": tweetId,
            @"content": @{ @"item": @{ @"content": @{
                @"tweet": @{ @"id": tweetId, @"displayType": @"Tweet" } } } },
        }];
        return outEntries;
    };

    for (NSDictionary *instruction in instructions) {
        NSArray *entries = instruction[@"entries"];
        if (![entries isKindOfClass:[NSArray class]]) continue;

        for (NSDictionary *entry in entries) {
            NSDictionary *content = entry[@"content"];
            NSString *sortIndex = entry[@"sortIndex"];
            NSString *entryType = content[@"entryType"];

            if ([entryType isEqualToString:@"TimelineTimelineCursor"]) {
                BOOL top = [content[@"cursorType"] isEqualToString:@"Top"];
                NSMutableDictionary *cursor = [@{
                    @"value": content[@"value"] ?: @"",
                    @"cursorType": content[@"cursorType"] ?: @"Bottom",
                } mutableCopy];
                if (!top) cursor[@"stopOnEmptyResponse"] = @YES;
                [cursors addObject:@{
                    @"top": @(top),
                    @"entryId": entry[@"entryId"] ?: @"",
                    @"cursor": cursor,
                }];
            } else if ([entryType isEqualToString:@"TimelineTimelineModule"]) {
                // Self-threads arrive as a module of items.
                for (NSDictionary *item in content[@"items"]) {
                    addTweet(item[@"item"][@"itemContent"], sortIndex);
                }
            } else {
                addTweet(content[@"itemContent"], sortIndex);
            }
        }
    }

    // Cursors have to bracket the tweet ids now that those are the sort index,
    // or every entry lands outside the window: newest+1 above, oldest-1 below.
    if (outEntries.count) {
        long long newest = [outEntries.firstObject[@"sortIndex"] longLongValue];
        long long oldest = [outEntries.lastObject[@"sortIndex"] longLongValue];
        for (NSDictionary *c in cursors) {
            BOOL top = [c[@"top"] boolValue];
            [outEntries addObject:@{
                @"entryId":   c[@"entryId"],
                @"sortIndex": [@(top ? newest + 1 : oldest - 1) stringValue],
                @"content": @{ @"operation": @{ @"cursor": c[@"cursor"] } },
            }];
        }
    }

    TE_LOG(@"timeline: %lu tweets, %lu users, %lu entries (%@)",
        (unsigned long)tweets.count, (unsigned long)users.count,
        (unsigned long)outEntries.count, asArray ? @"array" : @"urt");
    if (tweets.count == 0 && outEntries.count == 0) return nil;
    if (asArray) return ordered;
    // The timeline id groups entries client-side. "Profile-<user id>" is a
    // guess at what a real response uses, hence the override.
    id prefixOverride = TELoadPrefs(NULL)[@"timeline_id_prefix"];
    NSString *prefix = [prefixOverride isKindOfClass:[NSString class]]
        ? prefixOverride : @"Profile-";

    return @{
        @"globalObjects": @{
            @"tweets": tweets, @"users": users, @"moments": @{}, @"cards": @{},
            @"places": @{}, @"media": @{}, @"broadcasts": @{}, @"topics": @{},
            @"lists": @{},
        },
        @"timeline": @{
            @"id": [prefix stringByAppendingString:userId ?: @""],
            @"instructions": @[ @{ @"addEntries": @{ @"entries": outEntries } } ],
            @"responseObjects": @{ @"feedbackActions": @{},
                                   @"immediateReactions": @{} },
        },
    };
}

// users/show by user_id has no query of its own, so dig the author out of the
// timeline response instead.
static NSDictionary *TEV11UserFromTimeline(NSDictionary *json, NSString *userId) {
    NSDictionary *userResult = json[@"data"][@"user"][@"result"];
    NSDictionary *timeline = userResult[@"timeline_v2"] ?: userResult[@"timeline"];
    for (NSDictionary *instruction in timeline[@"timeline"][@"instructions"]) {
        for (NSDictionary *entry in instruction[@"entries"]) {
            NSDictionary *content = entry[@"content"];
            NSArray *candidates = content[@"items"] ?: @[ @{ @"item": content } ];
            for (NSDictionary *item in candidates) {
                NSDictionary *itemContent = item[@"item"][@"itemContent"]
                                         ?: content[@"itemContent"];
                NSDictionary *result = itemContent[@"tweet_results"][@"result"];
                if ([result[@"tweet"] isKindOfClass:[NSDictionary class]])
                    result = result[@"tweet"];
                NSDictionary *user = TEV11UserFromGraphQL(
                    result[@"core"][@"user_results"][@"result"]);
                // Retweets in the timeline belong to someone else.
                if (user && (userId.length == 0
                          || [user[@"id_str"] isEqualToString:userId])) return user;
            }
        }
    }
    return nil;
}

static id TETranslateResponse(NSDictionary *json, NSDictionary *context) {
    NSString *op = context[@"op"];
    if ([op isEqualToString:@"UserTweets"]) {
        // With the bucket forced on (see TEUrtBucketOverride) the app expects
        // URT. The plain array form needs `timeline_format` set to "array".
        id format = TELoadPrefs(NULL)[@"timeline_format"];
        BOOL asArray = [format isKindOfClass:[NSString class]]
                    && [format isEqualToString:@"array"];
        return TEV11TimelineFromGraphQL(json, context[@"id"], asArray);
    }
    if ([op isEqualToString:@"UserShowViaTweets"])
        return TEV11UserFromTimeline(json, context[@"id"]);
    if ([op isEqualToString:@"UserByScreenName"])
        return TEV11UserFromGraphQL(json[@"data"][@"user"][@"result"]);
    return TEV11TweetFromGraphQL(json, context);
}

// GraphQL reports failures as 200 plus an `errors` array. Back into the v1.1
// envelope, so the app shows a real error instead of a parse failure.
static NSData *TEV11ErrorFromGraphQL(NSDictionary *json) {
    NSArray *errors = json[@"errors"];
    if (![errors isKindOfClass:[NSArray class]] || errors.count == 0) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in errors) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        [out addObject:@{ @"code":    e[@"code"] ?: @(131),
                          @"message": e[@"message"] ?: @"Unknown error" }];
    }
    if (out.count == 0) return nil;
    return [NSJSONSerialization dataWithJSONObject:@{@"errors": out}
                                           options:0 error:NULL];
}

// The protocol goes into every session the app creates. It claims only the
// requests we rewrote (the ones carrying kTEBodyHeader), re-issues them on its
// own session and hands back the translated response.
//
// Rewritten bodies, keyed by the token in that header. Upload tasks turn
// HTTPBody into a stream before the protocol ever sees the request, so the body
// travels out of band instead.
static NSMutableDictionary *TEBodyStash(void) {
    static NSMutableDictionary *stash;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ stash = [NSMutableDictionary dictionary]; });
    return stash;
}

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

@interface TETweetProtocol : NSURLProtocol
@end

@implementation TETweetProtocol {
    NSURLSessionDataTask *_task;
    NSDictionary *_context;
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    return [request valueForHTTPHeaderField:kTEBodyHeader] != nil
        && [request valueForHTTPHeaderField:kTEInternalHeader] == nil;
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)startLoading {
    NSString *key = [self.request valueForHTTPHeaderField:kTEBodyHeader];
    NSMutableDictionary *stash = TEBodyStash();
    @synchronized (stash) {
        _context = stash[key];
        if (key) [stash removeObjectForKey:key];
    }
    NSData *body = _context[@"body"];

    NSMutableURLRequest *req = [self.request mutableCopy];
    [req setValue:nil forHTTPHeaderField:kTEBodyHeader];
    [req setValue:@"1" forHTTPHeaderField:kTEInternalHeader];
    if (body) req.HTTPBody = body;

    __weak __typeof(self) weakSelf = self;
    _task = [TEInternalSession() dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            [weakSelf te_finishWithData:data response:resp error:err];
        }];
    [_task resume];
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

    NSData *out = nil;
    if ([json isKindOfClass:[NSDictionary class]]) {
        id translated = TETranslateResponse(json, _context);
        NSDictionary *tweet = [translated isKindOfClass:[NSDictionary class]]
            ? translated : nil;   // a timeline comes back as a list

        // The engagement mutations answer with an id, or just "Done", where
        // v1.1 returned the whole tweet. Without it the app reverts the button,
        // so go and fetch the real object before replying.
        if (tweet && !tweet[@"user"]) {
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
            out = [NSJSONSerialization dataWithJSONObject:translated
                                                  options:0 error:NULL];
            status = 200;
            TE_LOG(@"%@ ok -> translated to v1.1 (id=%@)", op,
                tweet[@"id_str"] ?: @"(list)");
            // Kept around to diff against a captured live response.
            if (gTEDebug && [op isEqualToString:@"UserTweets"]) {
                [out writeToFile:@"/var/mobile/te_last_timeline.json" atomically:YES];
            }
        } else if ((out = TEV11ErrorFromGraphQL(json))) {
            // 200 with errors means understood and refused.
            if (status == 200) status = 403;
            TE_LOG(@"%@ refused: %@", op,
                [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding]);
        }
    }
    if (!out) {
        // Unrecognised shape. Hand over what the server said and let the app
        // make of it what it can.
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

// Second leg of an engagement action: resolve the id into the object v1.1 would
// have returned, with `force` pinning the fields the action just changed. NO
// means it couldn't run and the caller should reply directly.
- (BOOL)te_fetchTweet:(NSString *)tweetId force:(NSDictionary *)force {
    NSMutableURLRequest *req = TEBuildShowRequest(tweetId, _context[@"token"],
        _context[@"secret"], TELoadPrefs(NULL));
    if (!req) return NO;

    TE_DBG(@"%@ -> fetching full tweet %@", _context[@"op"], tweetId);
    // Retagged as the show operation so the reply is translated as a tweet.
    NSMutableDictionary *next = [@{ @"op": @"TweetResultByRestId",
                                    @"id": tweetId ?: @"" } mutableCopy];
    if (force) next[@"force"] = force;
    _context = next;

    __weak __typeof(self) weakSelf = self;
    _task = [TEInternalSession() dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            [weakSelf te_finishWithData:data response:resp error:err];
        }];
    [_task resume];
    return YES;
}

- (void)stopLoading {
    [_task cancel];
    _task = nil;
}

@end

// protocolClasses is read once, when the session is built, which is why the
// class methods are hooked further down.
static void TEInstallProtocol(NSURLSessionConfiguration *cfg) {
    if (!cfg || cfg.HTTPAdditionalHeaders[kTEInternalHeader]) return;
    NSArray *classes = cfg.protocolClasses ?: @[];
    if ([classes containsObject:[TETweetProtocol class]]) return;
    cfg.protocolClasses = [@[ [TETweetProtocol class] ]
        arrayByAddingObjectsFromArray:classes];
}

// Runs on every task the app creates, so the common case (not ours) has to fall
// out after one suffix comparison. No -absoluteString, no substring scan.
static TEOperation TEClassify(NSURLRequest *request, NSString **tweetId) {
    NSString *path = request.URL.path;
    if ([path hasSuffix:kTweetPath])      return TEOperationTweet;
    if ([path hasSuffix:kFavoritePath])   return TEOperationFavorite;
    if ([path hasSuffix:kUnfavoritePath]) return TEOperationUnfavorite;
    // /1.1/statuses/[un]retweet/<tweet id>.json, id in the path. Unretweet has
    // to be checked first, since its path also ends in "retweet/<id>.json".
    BOOL unretweet = [path rangeOfString:kUnretweetMarker].location != NSNotFound;
    if (unretweet || [path rangeOfString:kRetweetMarker].location != NSNotFound) {
        if (tweetId) *tweetId = [path.lastPathComponent stringByDeletingPathExtension];
        return unretweet ? TEOperationUnretweet : TEOperationRetweet;
    }
    // /2/timeline/profile/<user id>.json, the URT form, id in the path.
    if ([path rangeOfString:kProfileTimelineMarker].location != NSNotFound) {
        if (tweetId) *tweetId = [path.lastPathComponent stringByDeletingPathExtension];
        return TEOperationUserTimeline;
    }
    // Profile endpoints carry their subject in the query string.
    if ([path hasSuffix:kUserShowPath] || [path hasSuffix:kUserTimelinePath]) {
        BOOL isTimeline = [path hasSuffix:kUserTimelinePath];
        // users/show uses user_id (or screen_name); timeline/user uses id.
        NSArray *wanted = isTimeline ? @[@"id="] : @[@"user_id=", @"screen_name="];
        for (NSString *pair in [request.URL.query componentsSeparatedByString:@"&"]) {
            for (NSString *prefix in wanted) {
                if (![pair hasPrefix:prefix]) continue;
                if (tweetId) *tweetId = [pair substringFromIndex:prefix.length];
                break;
            }
            if (tweetId && *tweetId) break;
        }
        return isTimeline ? TEOperationUserTimeline : TEOperationUserShow;
    }
    // /1.1/statuses/show/<id>.json, or /1.1/statuses/show.json?id=<id>
    if ([path rangeOfString:kShowMarker].location != NSNotFound) {
        NSString *last = [path.lastPathComponent stringByDeletingPathExtension];
        if ([last isEqualToString:@"show"]) {
            for (NSString *pair in [request.URL.query componentsSeparatedByString:@"&"]) {
                if (![pair hasPrefix:@"id="]) continue;
                last = [pair substringFromIndex:3];
                break;
            }
        }
        if (tweetId) *tweetId = last;
        return TEOperationShow;
    }
    return TEOperationNone;
}

static inline BOOL TEIsTweetPost(NSURLRequest *request) {
    return TEClassify(request, NULL) != TEOperationNone;
}

// Returns the rewritten request, or nil to leave the original alone. formBody
// is the app's form body, from request.HTTPBody or an upload task's data/file.
// Where getting hold of it is expensive (reading an upload file off disk),
// callers check TEIsTweetPost() first.
static NSMutableURLRequest *TEBuildRewrite(NSURLRequest *request, NSData *formBody) {
    NSString *tweetId = nil;
    TEOperation op = TEClassify(request, &tweetId);
    if (op == TEOperationNone) return nil;

    NSString *prefsError = nil;
    NSDictionary *prefs = TELoadPrefs(&prefsError);

    // Absent means on, so a fresh install works with no prefs at all.
    id enabled = prefs[@"enabled"];
    if ([enabled respondsToSelector:@selector(boolValue)] && ![enabled boolValue]) {
        TE_LOG(@"disabled in settings; leaving request untouched");
        return nil;
    }
    TE_LOG(@"intercepted %@ (bodyLen=%lu)", request.URL.path,
        (unsigned long)formBody.length);

    NSString *authHeader = [request valueForHTTPHeaderField:@"authorization"];
    NSString *token = TEOAuthParam(authHeader, @"oauth_token");
    if (token.length == 0) {
        TE_LOG(@"ERROR: could not read oauth_token from request; skipping");
        return nil;
    }

    // The prefs key is only for when the keychain item can't be found.
    NSString *tokenSecret = TESecretFromKeychain(token);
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
    // The only consumer secret we hold is the one for kConsumerKey.
    NSString *consumerKey = TEOAuthParam(authHeader, @"oauth_consumer_key");
    if (consumerKey.length && ![consumerKey isEqualToString:kConsumerKey]) {
        TE_LOG(@"WARN: unexpected consumer key %@; using known secret anyway",
            consumerKey);
    }

    NSDictionary *form = TEParseForm(formBody);
    NSString *operation = nil;
    NSString *queryId = nil;
    NSMutableDictionary *payload = [NSMutableDictionary dictionary];
    NSString *status = @"";
    NSString *replyTo = nil;
    NSUInteger mediaCount = 0;
    NSString *contextId = nil;   // the tweet acted on, for the translator

    if (op == TEOperationTweet) {
        status = form[@"status"] ?: @"";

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
        mediaCount = mediaEntities.count;
        NSString *sensitive = form[@"possibly_sensitive"];
        BOOL possiblySensitive = [sensitive isEqualToString:@"true"]
                              || [sensitive isEqualToString:@"1"];

        NSMutableDictionary *variables = [NSMutableDictionary dictionary];
        variables[@"tweet_text"] = status;
        variables[@"dark_request"] = @NO;
        variables[@"semantic_annotation_ids"] = @[];
        variables[@"media"] = @{ @"media_entities": mediaEntities,
                                 @"possibly_sensitive": @(possiblySensitive) };

        replyTo = form[@"in_reply_to_status_id"];
        if (replyTo.length) {
            variables[@"reply"] = @{ @"in_reply_to_tweet_id": replyTo,
                                     @"exclude_reply_user_ids": @[] };
        }

        operation = @"CreateTweet";
        queryId = TEQueryId(prefs);
        payload[@"variables"] = variables;
        payload[@"features"]  = TEFeatures(prefs);   // CreateTweet only
    } else if (op == TEOperationShow || op == TEOperationUserShow
            || op == TEOperationUserTimeline) {
        // The reads are GETs with everything in the query string, different
        // enough from the mutations to build and return right here.
        if (tweetId.length == 0) {
            TE_LOG(@"ERROR: no id in %@; skipping", request.URL.absoluteString);
            return nil;
        }
        NSMutableURLRequest *built = nil;
        if (op == TEOperationShow) {
            operation = @"TweetResultByRestId";
            built = TEBuildShowRequest(tweetId, token, tokenSecret, prefs);
        } else if (op == TEOperationUserTimeline) {
            operation = @"UserTweets";
            built = TEBuildUserTweetsRequest(tweetId, token, tokenSecret, prefs);
        } else if ([tweetId rangeOfString:@"@"].location != NSNotFound
                || ![[NSCharacterSet decimalDigitCharacterSet] characterIsMember:
                      [tweetId characterAtIndex:0]]) {
            // By screen_name, the one profile query we can ask for directly.
            operation = @"UserByScreenName";
            id queryOverride = prefs[@"user_screen_query_id"];
            built = TEBuildGraphQLGet(@"UserByScreenName",
                ([queryOverride isKindOfClass:[NSString class]]
                    && [queryOverride length]) ? queryOverride : kQueryIdUserByScreen,
                [NSString stringWithFormat:@"{\"screen_name\":\"%@\","
                    @"\"withGrokTranslatedBio\":true}", tweetId],
                kUserByScreenFeaturesJSON,
                @"{\"withPayments\":false,\"withAuxiliaryUserLabels\":true}",
                token, tokenSecret);
        } else {
            // By user_id, where UserByRestId isn't obtainable and the author
            // has to come out of the timeline instead.
            operation = @"UserShowViaTweets";
            built = TEBuildUserTweetsRequest(tweetId, token, tokenSecret, prefs);
        }
        if (!built) {
            TE_LOG(@"ERROR: could not build %@ request; skipping", operation);
            return nil;
        }

        // Keep the app's own headers, take the URL and signature from ours.
        NSMutableURLRequest *req = [request mutableCopy];
        req.URL = built.URL;
        req.HTTPMethod = @"GET";
        req.HTTPBody = nil;
        [req setValue:[built valueForHTTPHeaderField:@"authorization"]
            forHTTPHeaderField:@"authorization"];
        [req setValue:@"application/json" forHTTPHeaderField:@"accept"];
        // No body to stash, but the protocol still needs the context.
        NSString *getKey = [[NSUUID UUID] UUIDString];
        NSMutableDictionary *getStash = TEBodyStash();
        @synchronized (getStash) {
            if (getStash.count > 8) [getStash removeAllObjects];
            getStash[getKey] = @{ @"op": operation, @"id": tweetId };
        }
        [req setValue:getKey forHTTPHeaderField:kTEBodyHeader];

        TE_LOG(@"rewrote -> %@ (id=%@)", operation, tweetId);
        return req;
    } else {
        // Like, retweet and their undos. The favorite endpoints put the id in
        // the form, the retweet ones in the path.
        BOOL isFavorite = (op == TEOperationFavorite || op == TEOperationUnfavorite);
        NSString *targetId = isFavorite ? form[@"id"] : tweetId;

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
                // The odd one out: it names the original tweet, not the retweet.
                variableKey = @"source_tweet_id";
                break;
        }
        if (targetId.length == 0) {
            TE_LOG(@"ERROR: no tweet id for %@; skipping", operation);
            return nil;
        }
        id override = prefs[prefsKey];
        queryId = ([override isKindOfClass:[NSString class]] && [override length])
            ? override : builtIn;
        payload[@"variables"] = @{ variableKey: targetId };
        contextId = targetId;
    }
    payload[@"queryId"] = queryId;

    NSData *jsonBody = [NSJSONSerialization dataWithJSONObject:payload
                                                       options:0 error:NULL];
    if (!jsonBody) {
        TE_LOG(@"ERROR: could not serialize GraphQL payload; skipping");
        return nil;
    }

    // Signature base URL is scheme+host+path, no query.
    NSString *newURLString = [NSString stringWithFormat:
        @"https://api.twitter.com/graphql/%@/%@", queryId, operation];
    NSString *auth = TEBuildOAuthHeader(@"POST", newURLString, nil,
        kConsumerKey, kConsumerSecret, token, tokenSecret);

    NSMutableURLRequest *req = [request mutableCopy];
    req.URL = [NSURL URLWithString:newURLString];
    req.HTTPMethod = @"POST";
    req.HTTPBody = jsonBody;
    [req setValue:auth forHTTPHeaderField:@"authorization"];
    [req setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    [req setValue:@"application/json" forHTTPHeaderField:@"accept"];
    [req setValue:[NSString stringWithFormat:@"%lu", (unsigned long)jsonBody.length]
        forHTTPHeaderField:@"content-length"];

    // The body goes to the protocol out of band, tagged by this header. If the
    // protocol never runs (not installed on that session) the request still
    // carries the body and posts fine; only the translation is lost.
    NSString *bodyKey = [[NSUUID UUID] UUIDString];
    NSMutableDictionary *context = [@{ @"op": operation, @"body": jsonBody,
                                       @"token": token, @"secret": tokenSecret,
                                     } mutableCopy];
    if (contextId.length) context[@"id"] = contextId;
    NSMutableDictionary *stash = TEBodyStash();
    @synchronized (stash) {
        // Anything still in here went out without the protocol claiming it.
        if (stash.count > 8) [stash removeAllObjects];
        stash[bodyKey] = context;
    }
    [req setValue:bodyKey forHTTPHeaderField:kTEBodyHeader];

    TE_LOG(@"rewrote -> %@ (text=%lu chars, media=%lu, reply=%@)", operation,
        (unsigned long)status.length, (unsigned long)mediaCount,
        replyTo ?: @"none");
    if (gTEDebug) {
        NSString *json = [[NSString alloc] initWithData:jsonBody
                                              encoding:NSUTF8StringEncoding];
        if (json.length > 1600) json = [json substringToIndex:1600];
        TE_DBG(@"  formKeys=%@\n  payload=%@",
            [[form allKeys] componentsJoinedByString:@","], json);
    }
    return req;
}

// For the fromFile: upload tasks. Left for the system to reap with the rest of
// the app's tmp dir.
static NSURL *TEWriteTempBody(NSData *body) {
    NSString *name = [NSString stringWithFormat:@"te_%@.json", [[NSUUID UUID] UUIDString]];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    [body writeToFile:path atomically:YES];
    return [NSURL fileURLWithPath:path];
}

typedef void (^TECompletion)(NSData *, NSURLResponse *, NSError *);

// Logs the reply where a task carries a completion handler. The composer path
// is delegate-based, so for tweets this never fires; the protocol above is what
// sees those responses.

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

// +registerClass: only covers NSURLConnection and the shared session, and the
// tweet goes out on a session the app made itself, so the protocol has to be
// installed as each one is built.
+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                  delegate:(id)delegate
                             delegateQueue:(NSOperationQueue *)queue {
    TEInstallProtocol(configuration);
    NSURLSession *session = %orig;
#if TE_DIAG
    TE_DBG(@"session create: id=%@ class=%@",
        configuration.identifier ?: @"(default)", NSStringFromClass([session class]));
#endif
    return session;
}

+ (NSURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration {
    TEInstallProtocol(configuration);
    NSURLSession *session = %orig;
#if TE_DIAG
    TE_DBG(@"session create(cfg): id=%@ class=%@",
        configuration.identifier ?: @"(default)", NSStringFromClass([session class]));
#endif
    return session;
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(TECompletion)ch {
    TETraceRequest(@"dataTask+ch", request);
    NSMutableURLRequest *rw = TEBuildRewrite(request, request.HTTPBody);
    if (rw) return %orig(rw, TEWrapCompletion(ch));
    return %orig;
}

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request {
    TETraceRequest(@"dataTask", request);
    NSMutableURLRequest *rw = TEBuildRewrite(request, request.HTTPBody);
    if (rw) return %orig(rw);
    return %orig;
}

// This one is the composer: delegate-based upload, no completion handler.
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromData:(NSData *)bodyData {
    TETraceRequest(@"uploadTask+data", request);
    NSMutableURLRequest *rw = TEBuildRewrite(request, bodyData);
    if (rw) {
        TE_DBG(@"upload(data) rewritten; %lu bytes", (unsigned long)rw.HTTPBody.length);
        return %orig(rw, rw.HTTPBody);
    }
    return %orig;
}

- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromData:(NSData *)bodyData
                                completionHandler:(TECompletion)ch {
    TETraceRequest(@"uploadTask+data+ch", request);
    NSMutableURLRequest *rw = TEBuildRewrite(request, bodyData);
    if (rw) return %orig(rw, rw.HTTPBody, TEWrapCompletion(ch));
    return %orig;
}

// Background sessions can only upload from a file. Check the URL before
// touching it, since media uploads come through here with multi-MB bodies.
- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromFile:(NSURL *)fileURL {
    TETraceRequest(@"uploadTask+file", request);
    if (!TEIsTweetPost(request)) return %orig;
    NSMutableURLRequest *rw = TEBuildRewrite(request,
        [NSData dataWithContentsOfURL:fileURL]);
    if (rw) {
        NSURL *tmp = TEWriteTempBody(rw.HTTPBody);
        TE_DBG(@"upload(file) rewritten; %lu bytes -> %@",
            (unsigned long)rw.HTTPBody.length, tmp.path);
        return %orig(rw, tmp);
    }
    return %orig;
}

- (NSURLSessionUploadTask *)uploadTaskWithRequest:(NSURLRequest *)request
                                         fromFile:(NSURL *)fileURL
                                completionHandler:(TECompletion)ch {
    TETraceRequest(@"uploadTask+file+ch", request);
    if (!TEIsTweetPost(request)) return %orig;
    NSMutableURLRequest *rw = TEBuildRewrite(request,
        [NSData dataWithContentsOfURL:fileURL]);
    if (rw) {
        NSURL *tmp = TEWriteTempBody(rw.HTTPBody);
        TE_DBG(@"upload(file+ch) rewritten; %lu bytes -> %@",
            (unsigned long)rw.HTTPBody.length, tmp.path);
        return %orig(rw, tmp, TEWrapCompletion(ch));
    }
    return %orig;
}

%end

// Whether the profile tweet list is read as URT or by the older parser is
// decided by a server-delivered feature switch, so what we synthesise has to
// match whichever one the app currently believes in.
//
// The key string is an exported symbol. The binary's cstrings are FairPlay
// encrypted, so read it at runtime instead of hardcoding a guess.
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

// By name, not pointer identity: the value is read through more than one
// accessor and the constant is only one of the spellings.
static BOOL TEIsUrtProfileKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]]) return NO;
    NSString *known = TEUrtProfileKey();
    return (known.length && [key isEqualToString:known])
        || [key rangeOfString:@"urt_profile_tweets_timeline"].location != NSNotFound;
}

static BOOL TEApplyUrtOverride(NSString *key, BOOL value) {
    if (!TEIsUrtProfileKey(key)) return value;

    id override = TELoadPrefs(NULL)[@"urt_profile"];
    if ([override respondsToSelector:@selector(boolValue)]) {
        TE_LOG(@"URT profile switch %@: app says %d, forcing %d", key,
            (int)value, (int)[override boolValue]);
        return [override boolValue];
    }
    TE_LOG(@"URT profile switch %@: app says %d (not forced)", key, (int)value);
    return value;
}

// It is an experiment bucket, not a flag: the cached config holds the string
// "control", out of control/treatment/enabled. This is where hours went.
//
// Forced on by default, because the account's real bucket is "control", which
// puts the app on the pre-URT reader, and that path has nothing left to talk to
// (its /1.1/timeline/user.json is a dead stub, and it rejects a URT envelope).
// In the URT bucket it asks for /2/timeline/profile/<id>.json, which we answer.
// Set `urt_profile` to "control" to opt back out.
static NSString *TEUrtBucketOverride(NSString *key, NSString *value) {
    if (!TEIsUrtProfileKey(key)) return value;
    id override = TELoadPrefs(NULL)[@"urt_profile"];
    NSString *bucket = ([override isKindOfClass:[NSString class]]
        && [override length]) ? override : @"enabled";
    if (![bucket isEqualToString:value])
        TE_LOG(@"URT profile bucket %@: app has '%@', using '%@'",
            key, value, bucket);
    return bucket;
}

// boolFor* never fires for this switch; it is read as a string. Hooked anyway
// in case another build asks the other way.
%hook TFSFeatureSwitches

- (BOOL)boolForKey:(NSString *)key {
    BOOL value = %orig;
    return TEApplyUrtOverride(key, value);
}

- (BOOL)boolForName:(NSString *)name {
    BOOL value = %orig;
    return TEApplyUrtOverride(name, value);
}

- (NSString *)stringForKey:(NSString *)key {
    NSString *value = %orig;
    return TEUrtBucketOverride(key, value);
}

- (NSString *)stringForName:(NSString *)name {
    NSString *value = %orig;
    return TEUrtBucketOverride(name, value);
}

%end

%ctor {
    NSString *prefsError = nil;
    NSDictionary *prefs = TELoadPrefs(&prefsError);
#if TE_DIAG
    TE_LOG(@"DIAGNOSTIC build: request tracing + backtraces enabled");
    TE_LOG(@"shared session concrete class = %@",
        NSStringFromClass([[NSURLSession sharedSession] class]));
#endif
    if ([prefs[@"dump_keychain"] boolValue]) TEDumpKeychain();

    // Settings can't kill another process from its sandbox, so it asks.
    int token;
    notify_register_dispatch("com.himais0giiiin.twenabler/quit", &token,
        dispatch_get_main_queue(), ^(int t) {
            TE_LOG(@"quit requested from settings");
            exit(0);
        });

    // Nothing to verify at load time, since the secret is looked up per request
    // from the keychain. Just report whether an override is in play.
    id override = prefs[@"token_secret"];
    BOOL hasOverride = [override isKindOfClass:[NSString class]]
        && [override length] > 0;
    TE_LOG(@"loaded; rewrite active (debug=%d, secret=%@)", (int)gTEDebug,
        hasOverride ? @"prefs override" : @"keychain");
    TE_DBG(@"container = %@", NSHomeDirectory());
}

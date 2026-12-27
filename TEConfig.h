// TEConfig.h - Latest GraphQL operation IDs, feature flags, and Web session storage.

#import <Foundation/Foundation.h>
#import <Security/Security.h>

// Legacy "Twitter for iPhone" OAuth 1.0a consumer pair.
static NSString *const kConsumerKey    = @"IQKbtAYlXLripLGPWd0HUA";
static NSString *const kConsumerSecret = @"GgDYlkSvaPxGxC4X8liwpUoqKwwr3lCADbz8A7ADU";

// Public X Web Client Bearer token (used with auth_token + ct0 Web sessions).
static NSString *const kTEWebBearerToken =
    @"AAAAAAAAAAAAAAAAAAAAANRILgAAAAAAnNwIzUejRCOuH5E6I8xnZz4puTs%3D1Zv7ttfk8LF81IUq16cHjhLTvJu4FA33AGWWjCpTnA";

// Marker suffix placed on synthetic oauth_token returned for Web-session logins.
static NSString *const kTEWebSessionTokenSuffix = @"-TEWEBSESSION";
static NSString *const kTEWebSessionDummySecret = @"TEWEBSESSIONSECRET";
static NSString *const kTEWebSessionService     = @"com.himais0giiiin.twenabler.web-session";

// Latest GraphQL queryIds extracted from x.com web client bundles (2026-11).
static NSString *const kQueryIdCreateTweet          = @"l4hk8uVGvR-a8kzQ4nOhPA";
static NSString *const kQueryIdCreateNoteTweet      = @"seOZkIS8AysCGfPo6yYPVA";
static NSString *const kQueryIdDeleteTweet          = @"nxpZCY2K-I6QoFHAHeojFQ";
static NSString *const kQueryIdFavorite             = @"lI07N6Otwv1PhnEgXILM7A";
static NSString *const kQueryIdUnfavorite           = @"ZYKSe-w7KEslx3JhSIk5LA";
static NSString *const kQueryIdRetweet              = @"mbRO74GrOvSfRcJnlMapnQ";
static NSString *const kQueryIdUnretweet            = @"ZyZigVsNiFO6v1dEks1eWg";
static NSString *const kQueryIdCreateBookmark       = @"aoDbu3RHznuiSkQ9aNM67Q";
static NSString *const kQueryIdDeleteBookmark       = @"Wlmlj2-xzyS1GN3a6cj-mQ";
static NSString *const kQueryIdPinTweet             = @"VIHsNu89pK-kW35JpHq7Xw";
static NSString *const kQueryIdUnpinTweet           = @"BhKei844ypCyLYCg0nwigw";

static NSString *const kQueryIdShow                 = @"U8lc5aomF5krJzZ9vJ9wxg"; // TweetResultByRestId
static NSString *const kQueryIdTweetDetail          = @"dQDdKtt882nl-Km98FJGSQ"; // TweetDetail
static NSString *const kQueryIdUserByScreen         = @"AMIBMjtxEEATh4z8V9GtRg"; // UserByScreenName
static NSString *const kQueryIdUserByRestId         = @"mxaYWwt52eAb6OAzYHMVzg"; // UserByRestId
static NSString *const kQueryIdUsersByRestIds       = @"ubfbnAM4qTlMTOYleYhXSg"; // UsersByRestIds
static NSString *const kQueryIdUsersByScreenNames   = @"cACg_kWQkzNQ74lcK5rksQ"; // UsersByScreenNames
static NSString *const kQueryIdViewer               = @"TpQxQtWMTMnIAMPlMGMqNw"; // Viewer

static NSString *const kQueryIdUserTweets           = @"D6z-FJI2pKuwEeYYxVIGbg"; // UserTweets
static NSString *const kQueryIdUserTweetsAndReplies = @"FmuxExUC21Xn_C2NwtX5sQ"; // UserTweetsAndReplies (OAuth1)
static NSString *const kQueryIdUserRepliesTimeline  = @"fpl-c0_APDI3nZ1CeeBMbg"; // UserRepliesTimeline (Web)
static NSString *const kQueryIdUserMedia            = @"iTSlWbsmD00dAE7Sk9xvIw"; // UserMedia
static NSString *const kQueryIdLikes                = @"ZjyvI1V9gajq5eclHCObzA"; // Likes
static NSString *const kQueryIdBookmarks            = @"fjf5b5Lu82lYMSBRhppK2g"; // Bookmarks
static NSString *const kQueryIdSearchTimeline       = @"vLHjqbDv7TPFMBkIIO1nOA"; // SearchTimeline
static NSString *const kQueryIdHomeTimeline         = @"KmJCeZ__ef1fNos7tKN_fg"; // HomeTimeline
static NSString *const kQueryIdHomeLatestTimeline   = @"IVA5BUbeYPTrpYekQH7jiA"; // HomeLatestTimeline
static NSString *const kQueryIdNotificationsTimeline = @"XANkUc-HLIcCl8q85rGC2A"; // NotificationsTimeline
static NSString *const kQueryIdFavoriters           = @"diuvnEjS_ktAbqk2OK9HtA"; // Favoriters
static NSString *const kQueryIdRetweeters           = @"7jk5HUlv3Xm8zqRCWo8S_Q"; // Retweeters
static NSString *const kQueryIdConnectTabTimeline = @"6dgsepFxJpz1kU0fNKWeXg"; // ConnectTabTimeline

// Superset of all required GraphQL feature switches verified HTTP 200 across all 19 operations.
static NSString *const kTEFullFeaturesJSON =
    @"{\"rweb_video_screen_enabled\":false,"
    @"\"rweb_cashtags_enabled\":true,"
    @"\"profile_label_improvements_pcf_label_in_post_enabled\":true,"
    @"\"responsive_web_profile_redirect_enabled\":true,"
    @"\"rweb_tipjar_consumption_enabled\":false,"
    @"\"verified_phone_label_enabled\":false,"
    @"\"creator_subscriptions_tweet_preview_api_enabled\":true,"
    @"\"responsive_web_graphql_timeline_navigation_enabled\":true,"
    @"\"premium_content_api_read_enabled\":false,"
    @"\"communities_web_enable_tweet_community_results_fetch\":true,"
    @"\"c9s_tweet_anatomy_moderator_badge_enabled\":true,"
    @"\"responsive_web_grok_analyze_button_fetch_trends_enabled\":false,"
    @"\"responsive_web_grok_analyze_post_followups_enabled\":true,"
    @"\"rweb_cashtags_composer_attachment_enabled\":true,"
    @"\"responsive_web_jetfuel_frame\":true,"
    @"\"rweb_sports_post_context_enabled\":true,"
    @"\"x_elections_post_context_enabled\":true,"
    @"\"responsive_web_grok_share_attachment_enabled\":true,"
    @"\"responsive_web_grok_annotations_enabled\":true,"
    @"\"articles_preview_enabled\":true,"
    @"\"responsive_web_edit_tweet_api_enabled\":true,"
    @"\"rweb_conversational_replies_downvote_enabled\":false,"
    @"\"graphql_is_translatable_rweb_tweet_is_translatable_enabled\":true,"
    @"\"view_counts_everywhere_api_enabled\":true,"
    @"\"longform_notetweets_consumption_enabled\":true,"
    @"\"responsive_web_twitter_article_tweet_consumption_enabled\":true,"
    @"\"content_disclosure_indicator_enabled\":true,"
    @"\"content_disclosure_ai_generated_indicator_enabled\":true,"
    @"\"responsive_web_grok_show_grok_translated_post\":true,"
    @"\"responsive_web_grok_analysis_button_from_backend\":true,"
    @"\"post_ctas_fetch_enabled\":false,"
    @"\"freedom_of_speech_not_reach_fetch_enabled\":true,"
    @"\"standardized_nudges_misinfo\":true,"
    @"\"tweet_with_visibility_results_prefer_gql_limited_actions_policy_enabled\":true,"
    @"\"longform_notetweets_rich_text_read_enabled\":true,"
    @"\"longform_notetweets_inline_media_enabled\":false,"
    @"\"responsive_web_grok_image_annotation_enabled\":true,"
    @"\"responsive_web_grok_imagine_annotation_enabled\":true,"
    @"\"responsive_web_grok_community_note_auto_translation_is_enabled\":true,"
    @"\"responsive_web_enhance_cards_enabled\":false,"
    @"\"responsive_web_nested_quote_preview_enabled\":true,"
    @"\"responsive_web_made_on_x_label_enabled\":true,"
    @"\"responsive_web_graphql_skip_user_profile_image_extensions_enabled\":false,"
    @"\"hidden_profile_subscriptions_enabled\":true,"
    @"\"subscriptions_verification_info_is_identity_verified_enabled\":true,"
    @"\"subscriptions_verification_info_verified_since_enabled\":true,"
    @"\"highlights_tweets_tab_ui_enabled\":true,"
    @"\"responsive_web_twitter_article_notes_tab_enabled\":true,"
    @"\"subscriptions_feature_can_gift_premium\":false,"
    @"\"subscriptions_upsells_api_enabled\":false}";

static NSString *const kTEFullFieldTogglesJSON =
    @"{\"withArticleRichContentState\":true,"
    @"\"withArticlePlainText\":false,"
    @"\"withArticleSummaryText\":false,"
    @"\"withArticleVoiceOver\":false,"
    @"\"withGrokAnalyze\":false,"
    @"\"withDisallowedReplyControls\":false,"
    @"\"withPayments\":false,"
    @"\"withDmBlocks\":false,"
    @"\"withAuxiliaryUserLabels\":true}";

static inline NSString *TEQueryIdForKey(NSDictionary *prefs, NSString *prefsKey, NSString *fallback) {
    if (prefsKey.length) {
        id override = prefs[prefsKey];
        if ([override isKindOfClass:[NSString class]] && [override length]) {
            return override;
        }
    }
    return fallback;
}

static inline BOOL TEIsWebSessionToken(NSString *oauthToken) {
    return [oauthToken isKindOfClass:[NSString class]]
        && [oauthToken hasSuffix:kTEWebSessionTokenSuffix];
}

static inline NSString *TEAccountIDFromToken(NSString *oauthToken) {
    if (![oauthToken isKindOfClass:[NSString class]] || !oauthToken.length) return nil;
    NSRange dash = [oauthToken rangeOfString:@"-"];
    if (dash.location == NSNotFound || dash.location == 0) return nil;
    return [oauthToken substringToIndex:dash.location];
}

// Checks whether a string looks like an X `auth_token` cookie (typically 40 hex chars).
static inline BOOL TELooksLikeAuthToken(NSString *value) {
    if (![value isKindOfClass:[NSString class]]) return NO;
    NSString *trimmed = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length < 32 || trimmed.length > 64) return NO;
    NSCharacterSet *hex = [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
    return [trimmed rangeOfCharacterFromSet:hex.invertedSet].location == NSNotFound;
}

static inline NSDictionary *TEWebSessionKeychainQuery(NSString *accountID) {
    return @{
        (__bridge id)kSecClass:       (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kTEWebSessionService,
        (__bridge id)kSecAttrAccount: accountID.length ? accountID : @"default",
    };
}

// Only the named account's session is returned. Falling back to "default" here
// would send one account's requests with another account's cookies.
static inline NSDictionary *TEReadWebSession(NSString *accountID) {
    if (!accountID.length) return nil;
    NSMutableDictionary *q = [TEWebSessionKeychainQuery(accountID) mutableCopy];
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef res = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)q, &res) != errSecSuccess || !res) return nil;
    NSData *data = (__bridge_transfer NSData *)res;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if ([obj isKindOfClass:[NSDictionary class]] &&
        [obj[@"auth_token"] isKindOfClass:[NSString class]] &&
        [obj[@"auth_token"] length] > 0) {
        return obj;
    }
    return nil;
}

static inline BOOL TESaveWebSession(NSString *accountID, NSString *authToken, NSString *ct0) {
    NSDictionary *q = TEWebSessionKeychainQuery(accountID);
    if (!authToken.length) {
        OSStatus st = SecItemDelete((__bridge CFDictionaryRef)q);
        return st == errSecSuccess || st == errSecItemNotFound;
    }
    NSMutableDictionary *payload = [@{ @"auth_token": authToken } mutableCopy];
    if (ct0.length) payload[@"ct0"] = ct0;
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
    if (!data) return NO;
    NSDictionary *upd = @{ (__bridge id)kSecValueData: data };
    OSStatus st = SecItemUpdate((__bridge CFDictionaryRef)q, (__bridge CFDictionaryRef)upd);
    if (st != errSecItemNotFound) return st == errSecSuccess;
    NSMutableDictionary *item = [q mutableCopy];
    [item addEntriesFromDictionary:upd];
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    return SecItemAdd((__bridge CFDictionaryRef)item, NULL) == errSecSuccess;
}

// Stores a ct0 returned by X, unless the account was logged in again meanwhile.
static inline void TERefreshWebSession(NSString *accountID, NSString *authToken, NSString *ct0) {
    if (!accountID.length || !authToken.length || !ct0.length) return;
    NSDictionary *saved = TEReadWebSession(accountID);
    if ([saved[@"auth_token"] isEqual:authToken] && ![saved[@"ct0"] isEqual:ct0])
        TESaveWebSession(accountID, authToken, ct0);
}

static inline NSString *TENormalizeClientLanguage(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]]) return nil;
    NSString *s = [[raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
    if (!s.length) return nil;
    NSString *lower = s.lowercaseString;
    NSRange comma = [lower rangeOfString:@","];
    if (comma.location != NSNotFound) lower = [lower substringToIndex:comma.location];
    NSRange semi = [lower rangeOfString:@";"];
    if (semi.location != NSNotFound) lower = [lower substringToIndex:semi.location];
    lower = [lower stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!lower.length) return nil;

    if ([lower hasPrefix:@"zh-hans"] || [lower isEqualToString:@"zh-cn"] || [lower isEqualToString:@"zh-sg"])
        return @"zh-cn";
    if ([lower hasPrefix:@"zh-hant"] || [lower isEqualToString:@"zh-tw"] || [lower isEqualToString:@"zh-hk"] || [lower isEqualToString:@"zh-mo"])
        return @"zh-tw";
    if ([lower isEqualToString:@"pt-br"] || [lower isEqualToString:@"en-gb"])
        return lower;

    NSArray *parts = [lower componentsSeparatedByString:@"-"];
    NSString *primary = parts.count ? [parts objectAtIndex:0] : nil;
    if (primary.length >= 2 && primary.length <= 3) {
        NSCharacterSet *letters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz"];
        if ([primary rangeOfCharacterFromSet:letters.invertedSet].location == NSNotFound)
            return primary;
    }
    return nil;
}

static inline NSString *TEPreferredClientLanguage(NSURLRequest *req) {
    if (req) {
        NSString *existing = TENormalizeClientLanguage([req valueForHTTPHeaderField:@"x-twitter-client-language"]);
        if (existing.length) return existing;
        NSString *acceptLang = TENormalizeClientLanguage([req valueForHTTPHeaderField:@"Accept-Language"]);
        if (acceptLang.length) return acceptLang;
    }
    NSArray *langs = [NSLocale preferredLanguages];
    NSString *preferred = TENormalizeClientLanguage(langs.count ? [langs objectAtIndex:0] : nil);
    return preferred.length ? preferred : @"en";
}

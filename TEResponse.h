#import <Foundation/Foundation.h>

static inline NSDictionary *TEDict(id x) {
    return [x isKindOfClass:[NSDictionary class]] ? (NSDictionary *)x : nil;
}
static inline NSArray *TEArr(id x) {
    return [x isKindOfClass:[NSArray class]] ? (NSArray *)x : nil;
}
static inline NSString *TEStr(id x) {
    return [x isKindOfClass:[NSString class]] ? (NSString *)x : nil;
}

// Rewrites modern pic.x.com URLs back to pic.twitter.com so Twitter 7.29.1's
// native media/entity parser recognizes and renders inline media thumbnails.
static id TEFixPicXLinks(id obj) {
    if ([obj isKindOfClass:[NSString class]]) {
        NSString *s = (NSString *)obj;
        if ([s containsString:@"pic.x.com"]) {
            return [s stringByReplacingOccurrencesOfString:@"pic.x.com" withString:@"pic.twitter.com"];
        }
        return s;
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:[(NSArray *)obj count]];
        for (id it in (NSArray *)obj) [out addObject:TEFixPicXLinks(it)];
        return out;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:[(NSDictionary *)obj count]];
        for (id k in (NSDictionary *)obj) out[k] = TEFixPicXLinks(((NSDictionary *)obj)[k]);
        return out;
    }
    return obj;
}

// `legacy` is already v1.1-shaped; identity, counts, bio, and avatar moved out
// to typed sub-objects in newer GraphQL responses.
static NSDictionary *TEV11UserFromGraphQL(NSDictionary *userResult) {
    if (![userResult isKindOfClass:[NSDictionary class]]) return nil;
    if ([userResult[@"user"] isKindOfClass:[NSDictionary class]])
        userResult = userResult[@"user"];
    if ([userResult[@"result"] isKindOfClass:[NSDictionary class]])
        userResult = userResult[@"result"];

    NSMutableDictionary *user = [userResult[@"legacy"] isKindOfClass:[NSDictionary class]]
        ? [userResult[@"legacy"] mutableCopy]
        : [NSMutableDictionary dictionary];
    NSString *userId = userResult[@"rest_id"];
    if ([userId isKindOfClass:[NSString class]] && userId.length) {
        user[@"id_str"] = userId;
        user[@"id"] = @([userId longLongValue]);
    }
    NSDictionary *core = [userResult[@"core"] isKindOfClass:[NSDictionary class]] ? userResult[@"core"] : nil;
    for (NSString *k in @[@"name", @"screen_name", @"created_at"]) {
        if (core[k]) user[k] = core[k];
    }
    NSDictionary *avatarObj = [userResult[@"avatar"] isKindOfClass:[NSDictionary class]] ? userResult[@"avatar"] : nil;
    NSString *avatar = avatarObj[@"image_url"];
    if ([avatar isKindOfClass:[NSString class]] && avatar.length) {
        user[@"profile_image_url_https"] = avatar;
        user[@"profile_image_url"] = avatar;
    }

    NSDictionary *counts = [userResult[@"relationship_counts"] isKindOfClass:[NSDictionary class]]
        ? userResult[@"relationship_counts"] : nil;
    if (counts[@"followers"]) user[@"followers_count"] = counts[@"followers"];
    if (counts[@"following"]) user[@"friends_count"]   = counts[@"following"];

    NSDictionary *tweetCounts = [userResult[@"tweet_counts"] isKindOfClass:[NSDictionary class]]
        ? userResult[@"tweet_counts"] : nil;
    if (tweetCounts[@"tweets"])       user[@"statuses_count"] = tweetCounts[@"tweets"];
    if (tweetCounts[@"media_tweets"]) user[@"media_count"]    = tweetCounts[@"media_tweets"];

    if ([userResult[@"action_counts"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"action_counts"][@"favorites_count"])
        user[@"favourites_count"] = userResult[@"action_counts"][@"favorites_count"];
    if ([userResult[@"banner"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"banner"][@"image_url"])
        user[@"profile_banner_url"] = userResult[@"banner"][@"image_url"];
    if ([userResult[@"location"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"location"][@"location"])
        user[@"location"] = userResult[@"location"][@"location"];
    if ([userResult[@"profile_bio"] isKindOfClass:[NSDictionary class]]) {
        if (userResult[@"profile_bio"][@"description"])
            user[@"description"] = userResult[@"profile_bio"][@"description"];
        if (userResult[@"profile_bio"][@"entities"])
            user[@"entities"] = userResult[@"profile_bio"][@"entities"];
    }
    if ([userResult[@"website"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"website"][@"url"]) {
        NSString *webUrl = userResult[@"website"][@"url"];
        if ([webUrl isKindOfClass:[NSString class]] && webUrl.length)
            user[@"url"] = webUrl;
    }
    if ([userResult[@"privacy"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"privacy"][@"protected"])
        user[@"protected"] = userResult[@"privacy"][@"protected"];
    if ([userResult[@"verification"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"verification"][@"verified"])
        user[@"verified"] = userResult[@"verification"][@"verified"];
    if (userResult[@"follow_request_sent"])
        user[@"follow_request_sent"] = userResult[@"follow_request_sent"];
    if ([userResult[@"notifications_settings"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"notifications_settings"][@"notifications_enabled"])
        user[@"notifications"] = userResult[@"notifications_settings"][@"notifications_enabled"];
    if ([userResult[@"media_permissions"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"media_permissions"][@"can_media_tag"])
        user[@"can_media_tag"] = userResult[@"media_permissions"][@"can_media_tag"];
    if ([userResult[@"profile_translation"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"profile_translation"][@"translator_type"])
        user[@"translator_type"] = userResult[@"profile_translation"][@"translator_type"];
    if ([userResult[@"profile_metadata"] isKindOfClass:[NSDictionary class]] &&
        userResult[@"profile_metadata"][@"profile_interstitial_type"])
        user[@"profile_interstitial_type"] = userResult[@"profile_metadata"][@"profile_interstitial_type"];
    if ([userResult[@"pinned_items"] isKindOfClass:[NSDictionary class]] &&
        [userResult[@"pinned_items"][@"tweet_ids_str"] isKindOfClass:[NSArray class]]) {
        NSArray *pStrs = userResult[@"pinned_items"][@"tweet_ids_str"];
        NSMutableArray *pNums = [NSMutableArray arrayWithCapacity:pStrs.count];
        for (id pid in pStrs) {
            if ([pid isKindOfClass:[NSString class]] && [(NSString *)pid length])
                [pNums addObject:@([(NSString *)pid longLongValue])];
        }
        user[@"pinned_tweet_ids_str"] = pStrs;
        user[@"pinned_tweet_ids"] = pNums;
    }

    // Drives the Follow/Following button and block/mute states.
    NSDictionary *perspectives = [userResult[@"relationship_perspectives"] isKindOfClass:[NSDictionary class]]
        ? userResult[@"relationship_perspectives"] : nil;
    for (NSString *k in @[@"following", @"followed_by", @"blocking",
                          @"blocked_by", @"muting"]) {
        if (perspectives[k]) user[k] = perspectives[k];
    }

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
        @"favourites_count":         @0,
        @"followers_count":          @0,
        @"follow_request_sent":      @NO,
        @"friends_count":            @0,
        @"geo_enabled":              @NO,
        @"has_custom_timelines":     @NO,
        @"has_extended_profile":     @NO,
        @"has_no_screen_name":       @NO,
        @"is_translation_enabled":   @NO,
        @"is_translator":            @NO,
        @"lang":                     [NSNull null],
        @"listed_count":             @0,
        @"media_count":              @0,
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
        @"protected":                @NO,
        @"require_some_consent":     @NO,
        @"statuses_count":           @0,
        @"time_zone":                [NSNull null],
        @"translator_type":          @"none",
        @"utc_offset":               [NSNull null],
        @"verified":                 @NO,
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

static NSArray *TEV11UsersArrayFromGraphQL(NSDictionary *json) {
    NSArray *rawUsers = json[@"data"][@"users"];
    if (![rawUsers isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:rawUsers.count];
    for (id entry in rawUsers) {
        if (![entry isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *u = TEV11UserFromGraphQL(entry[@"result"] ?: entry);
        if (u) [out addObject:u];
    }
    return out;
}

static NSDictionary *TEV11TweetFromResult(id result, BOOL includeQuote) {
    if (![result isKindOfClass:[NSDictionary class]]) return nil;
    if ([result[@"tweet"] isKindOfClass:[NSDictionary class]]) result = result[@"tweet"];
    NSDictionary *legacy = result[@"legacy"];
    if (![legacy isKindOfClass:[NSDictionary class]]) return nil;

    NSMutableDictionary *tweet = [legacy mutableCopy];
    NSString *restId = result[@"rest_id"];
    if ([restId isKindOfClass:[NSString class]] && restId.length) {
        tweet[@"id_str"] = restId;
        tweet[@"id"] = @([restId longLongValue]);
    }

    // Expand NoteTweet (>280 char long-form post) so old Twitter renders the full text.
    NSDictionary *noteObj = TEDict(result[@"note_tweet"]);
    NSDictionary *noteResults = TEDict(noteObj[@"note_tweet_results"]);
    NSDictionary *noteResult = TEDict(noteResults[@"result"]);
    NSString *longText = TEStr(noteResult[@"text"]);
    if (longText.length) {
        tweet[@"full_text"] = longText;
        tweet[@"text"] = longText;
        tweet[@"display_text_range"] = @[@0, @(longText.length)];
        NSDictionary *es = TEDict(noteResult[@"entity_set"]);
        if (es) {
            NSMutableDictionary *merged = TEDict(tweet[@"entities"])
                ? [tweet[@"entities"] mutableCopy] : [NSMutableDictionary dictionary];
            for (NSString *ek in @[@"urls", @"hashtags", @"user_mentions", @"symbols"]) {
                NSArray *arr = TEArr(es[ek]);
                if (arr.count) merged[ek] = arr;
            }
            tweet[@"entities"] = merged;
        }
    } else if (TEStr(legacy[@"full_text"])) {
        tweet[@"text"] = legacy[@"full_text"];
    }

    if (TEStr(result[@"source"])) tweet[@"source"] = result[@"source"];
    if (tweet[@"entities"]) tweet[@"entities"] = TEFixPicXLinks(tweet[@"entities"]);
    if (tweet[@"extended_entities"]) tweet[@"extended_entities"] = TEFixPicXLinks(tweet[@"extended_entities"]);

    NSDictionary *coreObj = TEDict(result[@"core"]);
    NSDictionary *uResObj = TEDict(coreObj[@"user_results"]);
    NSDictionary *user = TEV11UserFromGraphQL(TEDict(uResObj[@"result"]));
    if (user) {
        tweet[@"user"] = user;
        tweet[@"user_id"] = user[@"id"];
        tweet[@"user_id_str"] = user[@"id_str"];
    }

    // The old client reads both numeric and string forms of reply IDs.
    for (NSString *key in @[@"in_reply_to_status_id", @"in_reply_to_user_id"]) {
        NSString *identifier = tweet[[key stringByAppendingString:@"_str"]];
        if ([identifier isKindOfClass:[NSString class]] && identifier.length)
            tweet[key] = @([identifier longLongValue]);
    }

    // Unwrap retweeted_status_result -> v1.1 retweeted_status + retweeted_status_id_str.
    id rtResultObj = legacy[@"retweeted_status_result"];
    if ([rtResultObj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *rtTweet = TEV11TweetFromResult(rtResultObj[@"result"], includeQuote);
        if (rtTweet[@"id_str"]) {
            tweet[@"retweeted_status"] = rtTweet;
            tweet[@"retweeted_status_id_str"] = rtTweet[@"id_str"];
            tweet[@"retweeted_status_id"] = @([rtTweet[@"id_str"] longLongValue]);
        }
        [tweet removeObjectForKey:@"retweeted_status_result"];
    }

    // Unwrap quoted_status_result -> v1.1 quoted_status + quoted_status_id_str.
    if (includeQuote) {
        id quoted = result[@"quoted_status_result"];
        NSDictionary *embedded = [quoted isKindOfClass:[NSDictionary class]]
            ? TEV11TweetFromResult(quoted[@"result"], NO) : nil;
        if (embedded[@"id_str"]) tweet[@"quoted_status"] = embedded;
        NSString *quoteId = embedded[@"id_str"] ?: tweet[@"quoted_status_id_str"];
        if ([quoteId isKindOfClass:[NSString class]] && quoteId.length) {
            tweet[@"quoted_status_id_str"] = quoteId;
            tweet[@"quoted_status_id"] = @([quoteId longLongValue]);
            tweet[@"is_quote_status"] = @YES;
        }
    }
    return tweet;
}

// `context` carries what the rewrite knew and the response doesn't repeat: the
// operation and the tweet it acted on.
static NSDictionary *TEV11TweetFromGraphQL(NSDictionary *json,
                                           NSDictionary *context) {
    NSDictionary *data = json[@"data"];
    NSString *targetId = context[@"id"];
    NSString *op = context[@"op"] ?: @"";

    // [Un]FavoriteTweet answers {"data":{"favorite_tweet":"Done"}}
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

    // DeleteTweet answers {"data":{"delete_tweet":{"tweet_results":{}}}}
    if ([op isEqualToString:@"DeleteTweet"] && data[@"delete_tweet"]) {
        NSString *idStr = targetId.length ? targetId : @"0";
        return @{ @"id_str": idStr, @"id": @([idStr longLongValue]), @"text": @"" };
    }

    // CreateBookmark / DeleteBookmark answers {"data":{"tweet_bookmark_put":"Done"}} / delete
    if ([op isEqualToString:@"CreateBookmark"] || [op isEqualToString:@"DeleteBookmark"]) {
        id done = data[@"tweet_bookmark_put"] ?: data[@"tweet_bookmark_delete"];
        if ([done isKindOfClass:[NSString class]] && [done caseInsensitiveCompare:@"Done"] == NSOrderedSame) {
            return @{ @"response": @"ok" };
        }
        if (data.count > 0 && !json[@"errors"]) {
            return @{ @"response": @"ok" };
        }
        return nil;
    }

    // PinTweet / UnpinTweet
    if ([op isEqualToString:@"PinTweet"] || [op isEqualToString:@"UnpinTweet"]) {
        if (data[@"pin_tweet"] || data[@"unpin_tweet"] || (data.count > 0 && !json[@"errors"])) {
            NSArray *pinned = ([op isEqualToString:@"PinTweet"] && targetId.length) ? @[targetId] : @[];
            return @{ @"pinned_tweets": pinned };
        }
        return nil;
    }

    // Every tweet-returning mutation / read nests the tweet under its own key.
    NSDictionary *result = TEDict(TEDict(TEDict(data[@"create_tweet"])[@"tweet_results"])[@"result"]);
    if (!result) result = TEDict(TEDict(TEDict(data[@"notetweet_create"])[@"tweet_results"])[@"result"]);
    if (!result) result = TEDict(TEDict(TEDict(data[@"create_retweet"])[@"retweet_results"])[@"result"]);
    if (!result) result = TEDict(TEDict(TEDict(data[@"unretweet"])[@"source_tweet_results"])[@"result"]);
    if (!result) result = TEDict(TEDict(TEDict(data[@"delete_retweet"])[@"source_tweet_results"])[@"result"]);
    if (!result) result = TEDict(TEDict(data[@"tweetResult"])[@"result"]);
    if (!result) return nil;
    if ([result[@"tweet"] isKindOfClass:[NSDictionary class]]) result = result[@"tweet"];
    NSDictionary *tweet = TEV11TweetFromResult(result, YES);
    if (!tweet) {
        // Only repost mutations can succeed with just a result ID.
        BOOL created = [op isEqualToString:@"CreateRetweet"];
        if (!created && ![op isEqualToString:@"DeleteRetweet"]) return nil;
        NSString *newId = result[@"rest_id"];
        if (![newId isKindOfClass:[NSString class]] || newId.length == 0) return nil;
        return @{ @"id_str": newId, @"id": @([newId longLongValue]), @"retweeted": @(created) };
    }

    // A read right after the write can still report the old state, so the action
    // that was just performed wins.
    NSDictionary *force = context[@"force"];
    if (!force.count) return tweet;
    NSMutableDictionary *updated = [tweet mutableCopy];
    [updated addEntriesFromDictionary:force];
    return updated;
}

static NSMutableDictionary *TENormalizeTimelineTweet(NSDictionary *tweet,
                                                     NSMutableDictionary *globalTweets,
                                                     NSMutableDictionary *globalUsers,
                                                     BOOL asArray) {
    if (![tweet isKindOfClass:[NSDictionary class]]) return nil;
    NSString *tweetId = tweet[@"id_str"];
    if (![tweetId isKindOfClass:[NSString class]] || !tweetId.length) return nil;

    NSMutableDictionary *flat = [tweet mutableCopy];
    NSDictionary *user = flat[@"user"];
    if ([user isKindOfClass:[NSDictionary class]] && user[@"id_str"]) {
        globalUsers[user[@"id_str"]] = user;
        flat[@"user_id"] = user[@"id"];
        flat[@"user_id_str"] = user[@"id_str"];
    }

    // Recursively hoist retweeted_status and quoted_status into globalObjects for URT.
    if ([flat[@"retweeted_status"] isKindOfClass:[NSDictionary class]]) {
        NSDictionary *rt = flat[@"retweeted_status"];
        NSMutableDictionary *rtFlat = TENormalizeTimelineTweet(rt, globalTweets, globalUsers, asArray);
        if (rtFlat[@"id_str"]) {
            flat[@"retweeted_status_id_str"] = rtFlat[@"id_str"];
            flat[@"retweeted_status_id"] = @([rtFlat[@"id_str"] longLongValue]);
            if (asArray) flat[@"retweeted_status"] = rtFlat;
        }
        if (!asArray) [flat removeObjectForKey:@"retweeted_status"];
    }
    if ([flat[@"quoted_status"] isKindOfClass:[NSDictionary class]]) {
        NSDictionary *qt = flat[@"quoted_status"];
        NSMutableDictionary *qtFlat = TENormalizeTimelineTweet(qt, globalTweets, globalUsers, asArray);
        if (qtFlat[@"id_str"]) {
            flat[@"quoted_status_id_str"] = qtFlat[@"id_str"];
            flat[@"quoted_status_id"] = @([qtFlat[@"id_str"] longLongValue]);
            flat[@"is_quote_status"] = @YES;
            if (asArray) flat[@"quoted_status"] = qtFlat;
        }
        if (!asArray) [flat removeObjectForKey:@"quoted_status"];
    }
    if (!asArray) [flat removeObjectForKey:@"user"];

    // Fill v1.1 required nulls/booleans expected by 7.29.1's strict URT parser.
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
    if ([conversationId isKindOfClass:[NSString class]] && conversationId.length && !flat[@"conversation_id"])
        flat[@"conversation_id"] = @([conversationId longLongValue]);

    globalTweets[tweetId] = flat;
    return flat;
}

// Universal GraphQL URT instructions -> Twitter 7.29.1 v2 URT (or v1.1 array) translator.
static id TEV11TimelineFromInstructions(NSArray *instructions,
                                        NSString *timelineId,
                                        BOOL asArray,
                                        BOOL preserveOrder,
                                        NSString *focalTweetId) {
    if (![instructions isKindOfClass:[NSArray class]]) return nil;

    NSMutableDictionary *tweets = [NSMutableDictionary dictionary];
    NSMutableDictionary *users  = [NSMutableDictionary dictionary];
    NSMutableArray *outEntries  = [NSMutableArray array];
    NSMutableArray *ordered     = [NSMutableArray array];
    NSMutableArray *cursors     = [NSMutableArray array];
    NSMutableSet *seenEntries   = [NSMutableSet set];

    __block long long nextOrderSort = 9000000000000000000LL;

    void (^addItemContent)(NSDictionary *, NSString *, BOOL) =
        ^(NSDictionary *itemContent, NSString *fallbackEntryId, BOOL isPinned) {
        if (![itemContent isKindOfClass:[NSDictionary class]]) return;
        NSString *itemType = itemContent[@"itemType"] ?: itemContent[@"__typename"] ?: @"";

        // Cursor embedded inside a conversation module (e.g. "Show more replies")
        if ([itemType isEqualToString:@"TimelineTimelineCursor"]) {
            NSString *cVal = itemContent[@"value"];
            if ([cVal isKindOfClass:[NSString class]] && cVal.length) {
                NSString *cType = itemContent[@"cursorType"] ?: @"ShowMore";
                NSMutableDictionary *cursor = [@{ @"value": cVal, @"cursorType": cType } mutableCopy];
                if (itemContent[@"displayTreatment"]) cursor[@"displayTreatment"] = itemContent[@"displayTreatment"];
                NSString *eid = fallbackEntryId.length
                    ? fallbackEntryId
                    : [NSString stringWithFormat:@"cursor-%@-%lu", cType.lowercaseString, (unsigned long)outEntries.count];
                if (![seenEntries containsObject:eid]) {
                    [seenEntries addObject:eid];
                    if (preserveOrder) {
                        nextOrderSort -= 1000;
                        [outEntries addObject:@{
                            @"entryId": eid,
                            @"sortIndex": [@(nextOrderSort) stringValue],
                            @"content": @{ @"operation": @{ @"cursor": cursor } },
                        }];
                    }
                }
            }
            return;
        }

        // User item (used in Search "People" tab, Followers/Following, etc.)
        if ([itemType isEqualToString:@"TimelineUser"] || itemContent[@"user_results"]) {
            NSDictionary *u = TEV11UserFromGraphQL(itemContent[@"user_results"][@"result"]);
            NSString *uid = u[@"id_str"];
            if (!uid.length) return;
            users[uid] = u;
            NSString *eid = [@"user-" stringByAppendingString:uid];
            if ([seenEntries containsObject:eid]) return;
            [seenEntries addObject:eid];
            nextOrderSort -= 1000;
            [outEntries addObject:@{
                @"entryId": eid,
                @"sortIndex": [@(nextOrderSort) stringValue],
                @"content": @{ @"item": @{ @"content": @{
                    @"user": @{ @"id": uid, @"displayType": @"User" } } } },
            }];
            return;
        }

        // Tweet item
        NSDictionary *result = itemContent[@"tweet_results"][@"result"];
        if (![result isKindOfClass:[NSDictionary class]]) return;
        NSDictionary *tweet = TEV11TweetFromResult(result, YES);
        NSMutableDictionary *flat = TENormalizeTimelineTweet(tweet, tweets, users, asArray);
        NSString *tweetId = flat[@"id_str"];
        if (!tweetId.length) return;

        NSString *eid = isPinned
            ? [@"pinned-tweet-" stringByAppendingString:tweetId]
            : [@"tweet-" stringByAppendingString:tweetId];
        if ([seenEntries containsObject:eid]) return;
        [seenEntries addObject:eid];

        [ordered addObject:flat];

        NSString *sortStr;
        if (preserveOrder || isPinned) {
            nextOrderSort -= 1000;
            sortStr = [@(nextOrderSort) stringValue];
        } else {
            sortStr = tweetId;
        }

        NSString *displayType = @"Tweet";
        if (focalTweetId.length && [tweetId isEqualToString:focalTweetId]) {
            displayType = @"Tweet";
        }
        NSMutableDictionary *tweetContent = [@{ @"id": tweetId, @"displayType": displayType } mutableCopy];
        if (isPinned) {
            tweetContent[@"socialContext"] = @{
                @"generalContext": @{ @"contextType": @"Pin", @"text": @"Pinned Tweet" }
            };
        }
        [outEntries addObject:@{
            @"entryId":   eid,
            @"sortIndex": sortStr,
            @"content": @{ @"item": @{ @"content": @{ @"tweet": tweetContent } } },
        }];
    };

    void (^processEntry)(NSDictionary *, BOOL) = ^(NSDictionary *entry, BOOL isPinned) {
        if (![entry isKindOfClass:[NSDictionary class]]) return;
        NSDictionary *content = TEDict(entry[@"content"]);
        if (!content) return;
        NSString *entryType = TEStr(content[@"entryType"]) ?: TEStr(content[@"__typename"]) ?: @"";
        NSString *entryId = TEStr(entry[@"entryId"]) ?: @"";
        if ([entryId hasPrefix:@"who-to-follow"] || [entryId hasPrefix:@"promoted-"] ||
            [entryId rangeOfString:@"promoted-tweet"].location != NSNotFound) {
            return;
        }

        if ([entryType isEqualToString:@"TimelineTimelineCursor"]) {
            NSString *cursorType = TEStr(content[@"cursorType"]) ?: @"Bottom";
            BOOL top = [cursorType isEqualToString:@"Top"];
            NSMutableDictionary *cursor = [@{
                @"value": TEStr(content[@"value"]) ?: @"",
                @"cursorType": cursorType,
            } mutableCopy];
            if ([cursorType isEqualToString:@"Bottom"]) cursor[@"stopOnEmptyResponse"] = @NO;
            [cursors addObject:@{
                @"top": @(top),
                @"entryId": entryId,
                @"cursor": cursor,
            }];
        } else if ([entryType isEqualToString:@"TimelineTimelineModule"]) {
            NSArray *items = TEArr(content[@"items"]);
            if (items) {
                for (NSDictionary *item in items) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    NSString *subId = TEStr(item[@"entryId"]) ?: @"";
                    if ([subId rangeOfString:@"promoted-tweet"].location != NSNotFound) continue;
                    NSDictionary *inner = TEDict(item[@"item"]);
                    NSDictionary *ic = TEDict(inner[@"itemContent"]);
                    if (!ic || ic[@"promotedMetadata"]) continue;
                    addItemContent(ic, subId, NO);
                }
            }
        } else {
            NSDictionary *ic = TEDict(content[@"itemContent"]);
            if (ic && !ic[@"promotedMetadata"]) {
                addItemContent(ic, entryId, isPinned);
            }
        }
    };

    for (NSDictionary *instruction in instructions) {
        if (![instruction isKindOfClass:[NSDictionary class]]) continue;
        NSString *instType = instruction[@"type"] ?: @"";

        if ([instType isEqualToString:@"TimelinePinEntry"] &&
            [instruction[@"entry"] isKindOfClass:[NSDictionary class]]) {
            processEntry(instruction[@"entry"], YES);
            continue;
        }
        if ([instType isEqualToString:@"TimelineAddToModule"] &&
            [instruction[@"moduleItems"] isKindOfClass:[NSArray class]]) {
            for (NSDictionary *item in instruction[@"moduleItems"]) {
                if ([item isKindOfClass:[NSDictionary class]] &&
                    [item[@"item"] isKindOfClass:[NSDictionary class]]) {
                    addItemContent(item[@"item"][@"itemContent"], item[@"entryId"], NO);
                }
            }
            continue;
        }
        NSArray *entries = instruction[@"entries"];
        if (![entries isKindOfClass:[NSArray class]]) continue;
        for (NSDictionary *entry in entries) {
            processEntry(entry, NO);
        }
    }

    // Bracket cursors outside the sortIndex window so 7.29.1 places every entry cleanly.
    if (outEntries.count) {
        long long newest = [outEntries.firstObject[@"sortIndex"] longLongValue];
        long long oldest = [outEntries.lastObject[@"sortIndex"] longLongValue];
        for (NSDictionary *e in outEntries) {
            long long s = [e[@"sortIndex"] longLongValue];
            if (s > newest) newest = s;
            if (s < oldest) oldest = s;
        }
        for (NSDictionary *c in cursors) {
            BOOL top = [c[@"top"] boolValue];
            NSString *ceid = c[@"entryId"];
            if (!ceid.length) ceid = top ? @"cursor-top-0" : @"cursor-bottom-0";
            if ([seenEntries containsObject:ceid]) continue;
            [seenEntries addObject:ceid];
            [outEntries addObject:@{
                @"entryId":   ceid,
                @"sortIndex": [@(top ? newest + 1000 : oldest - 1000) stringValue],
                @"content": @{ @"operation": @{ @"cursor": c[@"cursor"] } },
            }];
        }
    }

    if (asArray) return ordered;

    return @{
        @"globalObjects": @{
            @"tweets": tweets, @"users": users, @"moments": @{}, @"cards": @{},
            @"places": @{}, @"media": @{}, @"broadcasts": @{}, @"topics": @{},
            @"lists": @{},
        },
        @"timeline": @{
            @"id": timelineId.length ? timelineId : @"Timeline-0",
            @"instructions": @[ @{ @"addEntries": @{ @"entries": outEntries } } ],
            @"responseObjects": @{ @"feedbackActions": @{},
                                   @"immediateReactions": @{} },
        },
    };
}

// "Discover more" posts X appends below the replies; they are not part of the thread.
static BOOL TEIsRelatedTweetEntry(NSString *entryId) {
    return [entryId hasPrefix:@"tweetdetailrelatedtweets-"] ||
           [entryId hasPrefix:@"tweetdetail-related-tweets-"] ||
           [entryId hasPrefix:@"relatedtweets-"];
}

// Dedicated TweetDetail -> Twitter 7.29.1 /2/timeline/conversation/<id>.json translator.
// Emits ancestors + focal tweet as top-level `tweet` entries and each reply thread
// (`TimelineTimelineModule`) as 7.29.1's native `conversationThread` item so replies
// render cleanly as separate threads instead of a single broken vertical tree.
static id TEV11ConversationFromInstructions(NSArray *instructions,
                                            NSString *focalTweetId,
                                            BOOL asArray) {
    if (![instructions isKindOfClass:[NSArray class]]) return nil;
    if (asArray) {
        return TEV11TimelineFromInstructions(instructions,
            [@"Conversation-" stringByAppendingString:focalTweetId ?: @""], YES, YES, focalTweetId);
    }

    NSMutableDictionary *tweets = [NSMutableDictionary dictionary];
    NSMutableDictionary *users  = [NSMutableDictionary dictionary];
    NSMutableArray *outEntries  = [NSMutableArray array];
    NSMutableArray *cursors     = [NSMutableArray array];
    NSMutableSet *seenEntries   = [NSMutableSet set];
    __block long long nextSort  = 9000000000000000000LL;

    NSString *(^ingestTweet)(NSDictionary *) = ^NSString *(NSDictionary *itemContent) {
        if (!itemContent || itemContent[@"promotedMetadata"]) return nil;
        NSDictionary *tr = TEDict(itemContent[@"tweet_results"]);
        NSDictionary *res = TEDict(tr[@"result"]);
        if (!res) return nil;
        NSDictionary *tw = TEV11TweetFromResult(res, YES);
        NSMutableDictionary *flat = TENormalizeTimelineTweet(tw, tweets, users, NO);
        return TEStr(flat[@"id_str"]);
    };

    void (^emitThreadItems)(NSArray *, NSString *) = ^(NSArray *items, NSString *moduleEntryId) {
        NSMutableArray *components = [NSMutableArray array];
        NSDictionary *showMore = nil;
        NSString *firstTweetId = nil;
        for (NSDictionary *item in items) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSString *subId = TEStr(item[@"entryId"]) ?: @"";
            if ([subId rangeOfString:@"promoted-tweet"].location != NSNotFound) continue;
            NSDictionary *inner = TEDict(item[@"item"]);
            NSDictionary *ic = TEDict(inner[@"itemContent"]);
            if (!ic || ic[@"promotedMetadata"]) continue;
            NSString *itemType = TEStr(ic[@"itemType"]) ?: TEStr(ic[@"__typename"]) ?: @"";
            if ([itemType isEqualToString:@"TimelineTimelineCursor"]) {
                NSString *cVal = TEStr(ic[@"value"]);
                if (cVal.length) {
                    NSString *cType = TEStr(ic[@"cursorType"]) ?: @"ShowMore";
                    if (![cType isEqualToString:@"ShowMore"] &&
                        ![cType isEqualToString:@"Subbranch"] &&
                        ![cType isEqualToString:@"ShowMoreThreads"]) {
                        cType = @"ShowMore";
                    }
                    showMore = @{ @"value": cVal, @"cursorType": cType };
                }
                continue;
            }
            NSString *tid = ingestTweet(ic);
            if (!tid.length) continue;
            if (!firstTweetId) firstTweetId = tid;
            [components addObject:@{
                @"conversationTweetComponent": @{
                    @"tweet": @{ @"id": tid, @"displayType": @"Tweet" }
                }
            }];
        }
        if (!components.count) return;

        NSString *eid = moduleEntryId.length
            ? moduleEntryId
            : [@"conversationThread-" stringByAppendingString:firstTweetId ?: @"0"];
        if ([seenEntries containsObject:eid]) {
            // TimelineAddToModule continues a thread that is already in the list.
            for (NSUInteger i = 0; i < outEntries.count; i++) {
                NSDictionary *entry = outEntries[i];
                if (![entry[@"entryId"] isEqual:eid]) continue;
                NSDictionary *old = entry[@"content"][@"item"][@"content"][@"conversationThread"];
                if (!old) return;
                NSMutableArray *all = [old[@"conversationComponents"] mutableCopy];
                for (NSDictionary *component in components)
                    if (![all containsObject:component]) [all addObject:component];
                NSMutableDictionary *thread = [@{ @"conversationComponents": all } mutableCopy];
                if (showMore) thread[@"showMoreCursor"] = showMore;
                outEntries[i] = @{
                    @"entryId": eid,
                    @"sortIndex": entry[@"sortIndex"],
                    @"content": @{ @"item": @{ @"content": @{ @"conversationThread": thread } } },
                };
                return;
            }
            return;
        }
        [seenEntries addObject:eid];

        NSMutableDictionary *convThread = [@{ @"conversationComponents": components } mutableCopy];
        if (showMore) convThread[@"showMoreCursor"] = showMore;
        nextSort -= 1000;
        [outEntries addObject:@{
            @"entryId": eid,
            @"sortIndex": [@(nextSort) stringValue],
            @"content": @{ @"item": @{ @"content": @{ @"conversationThread": convThread } } },
        }];
    };

    for (NSDictionary *instruction in instructions) {
        if (![instruction isKindOfClass:[NSDictionary class]]) continue;
        NSString *instType = TEStr(instruction[@"type"]) ?: @"";

        if ([instType isEqualToString:@"TimelineAddToModule"]) {
            NSArray *mItems = TEArr(instruction[@"moduleItems"]);
            if (mItems.count) {
                emitThreadItems(mItems, TEStr(instruction[@"moduleEntryId"]));
            }
            continue;
        }
        NSArray *entries = TEArr(instruction[@"entries"]);
        if (!entries) continue;

        for (NSDictionary *entry in entries) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *content = TEDict(entry[@"content"]);
            if (!content) continue;
            NSString *entryType = TEStr(content[@"entryType"]) ?: TEStr(content[@"__typename"]) ?: @"";
            NSString *entryId = TEStr(entry[@"entryId"]) ?: @"";
            if ([entryId rangeOfString:@"promoted-tweet"].location != NSNotFound) continue;
            if (TEIsRelatedTweetEntry(entryId)) continue;

            if ([entryType isEqualToString:@"TimelineTimelineCursor"]) {
                NSString *cVal = TEStr(content[@"value"]);
                if (!cVal.length) continue;
                NSString *cType = TEStr(content[@"cursorType"]) ?: @"Bottom";
                BOOL top = [cType isEqualToString:@"Top"];
                NSMutableDictionary *cursor = [@{ @"value": cVal, @"cursorType": cType } mutableCopy];
                if ([cType isEqualToString:@"Bottom"]) cursor[@"stopOnEmptyResponse"] = @NO;
                [cursors addObject:@{ @"top": @(top), @"entryId": entryId, @"cursor": cursor }];
            } else if ([entryType isEqualToString:@"TimelineTimelineModule"]) {
                NSArray *items = TEArr(content[@"items"]);
                if (items.count) emitThreadItems(items, entryId);
            } else {
                NSDictionary *ic = TEDict(content[@"itemContent"]);
                if (!ic) continue;
                NSString *itemType = TEStr(ic[@"itemType"]) ?: TEStr(ic[@"__typename"]) ?: @"";
                if ([itemType isEqualToString:@"TimelineTimelineCursor"]) {
                    NSString *cVal = TEStr(ic[@"value"]);
                    if (cVal.length) {
                        NSString *cType = TEStr(ic[@"cursorType"]) ?: @"ShowMoreThreads";
                        BOOL top = [cType isEqualToString:@"Top"];
                        NSMutableDictionary *cursor = [@{ @"value": cVal, @"cursorType": cType } mutableCopy];
                        if ([cType isEqualToString:@"Bottom"]) cursor[@"stopOnEmptyResponse"] = @NO;
                        [cursors addObject:@{ @"top": @(top), @"entryId": entryId, @"cursor": cursor }];
                    }
                    continue;
                }
                NSString *tid = ingestTweet(ic);
                if (!tid.length) continue;
                NSString *eid = [@"tweet-" stringByAppendingString:tid];
                if ([seenEntries containsObject:eid]) continue;
                [seenEntries addObject:eid];
                nextSort -= 1000;
                [outEntries addObject:@{
                    @"entryId": eid,
                    @"sortIndex": [@(nextSort) stringValue],
                    @"content": @{ @"item": @{ @"content": @{
                        @"tweet": @{ @"id": tid, @"displayType": @"Tweet" } } } },
                }];
            }
        }
    }

    if (outEntries.count) {
        long long newest = [outEntries.firstObject[@"sortIndex"] longLongValue];
        long long oldest = [outEntries.lastObject[@"sortIndex"] longLongValue];
        for (NSDictionary *e in outEntries) {
            long long s = [e[@"sortIndex"] longLongValue];
            if (s > newest) newest = s;
            if (s < oldest) oldest = s;
        }
        for (NSDictionary *c in cursors) {
            BOOL top = [c[@"top"] boolValue];
            NSString *ceid = TEStr(c[@"entryId"]);
            if (!ceid.length) ceid = top ? @"cursor-top-0" : @"cursor-bottom-0";
            if ([seenEntries containsObject:ceid]) continue;
            [seenEntries addObject:ceid];
            [outEntries addObject:@{
                @"entryId": ceid,
                @"sortIndex": [@(top ? newest + 1000 : oldest - 1000) stringValue],
                @"content": @{ @"operation": @{ @"cursor": c[@"cursor"] } },
            }];
        }
    }

    return @{
        @"globalObjects": @{
            @"tweets": tweets, @"users": users, @"moments": @{}, @"cards": @{},
            @"places": @{}, @"media": @{}, @"broadcasts": @{}, @"topics": @{},
            @"lists": @{},
        },
        @"timeline": @{
            @"id": [@"Conversation-" stringByAppendingString:focalTweetId ?: @"0"],
            @"instructions": @[ @{ @"addEntries": @{ @"entries": outEntries } } ],
            @"responseObjects": @{ @"feedbackActions": @{},
                                   @"immediateReactions": @{} },
        },
    };
}

// Converts /1.1/search/typeahead.json users into a valid URT search timeline so
// user search still returns clickable profiles when Web SearchTimeline is 404-gated.
static id TEV11SearchFallbackFromTypeaheadEx(NSDictionary *json, NSString *query, BOOL v11Search, BOOL universalSearch) {
    NSArray *rawUsers = TEArr(json[@"users"]);
    if (universalSearch) {
        NSMutableArray *userItems = [NSMutableArray array];
        for (NSDictionary *raw in rawUsers) {
            if (![raw isKindOfClass:[NSDictionary class]]) continue;
            NSString *uid = TEStr(raw[@"id_str"]);
            if (!uid.length && [raw[@"id"] respondsToSelector:@selector(longLongValue)]) {
                uid = [NSString stringWithFormat:@"%lld", [raw[@"id"] longLongValue]];
            }
            if (!uid.length) continue;
            NSMutableDictionary *u = [raw mutableCopy];
            u[@"id_str"] = uid;
            u[@"id"] = @([uid longLongValue]);
            [userItems addObject:@{ @"data": u }];
        }
        NSArray *modules = userItems.count ? @[ @{ @"user_gallery": @{ @"data": userItems } } ] : @[];
        return @{ @"modules": modules, @"metadata": @{ @"query": query ?: @"" } };
    }
    if (v11Search) {
        return @{ @"statuses": @[], @"search_metadata": @{ @"count": @0 } };
    }
    NSMutableDictionary *users = [NSMutableDictionary dictionary];
    NSMutableArray *entries = [NSMutableArray array];
    long long sortIdx = 9000000000000000000LL;
    for (NSDictionary *raw in rawUsers) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSString *uid = TEStr(raw[@"id_str"]);
        if (!uid.length && [raw[@"id"] respondsToSelector:@selector(longLongValue)]) {
            uid = [NSString stringWithFormat:@"%lld", [raw[@"id"] longLongValue]];
        }
        if (!uid.length) continue;
        NSMutableDictionary *u = [raw mutableCopy];
        u[@"id_str"] = uid;
        u[@"id"] = @([uid longLongValue]);
        if (!u[@"description"]) u[@"description"] = @"";
        if (!u[@"location"]) u[@"location"] = @"";
        if (!u[@"followers_count"]) u[@"followers_count"] = @0;
        if (!u[@"friends_count"]) u[@"friends_count"] = @0;
        if (!u[@"statuses_count"]) u[@"statuses_count"] = @0;
        if (!u[@"favourites_count"]) u[@"favourites_count"] = @0;
        if (!u[@"verified"]) u[@"verified"] = @NO;
        if (!u[@"protected"]) u[@"protected"] = @NO;
        if (!u[@"entities"]) u[@"entities"] = @{ @"description": @{ @"urls": @[] } };
        if (TEStr(u[@"profile_image_url_https"]) && !u[@"profile_image_url"]) {
            u[@"profile_image_url"] = u[@"profile_image_url_https"];
        }
        users[uid] = u;
        sortIdx -= 1000;
        [entries addObject:@{
            @"entryId": [@"user-" stringByAppendingString:uid],
            @"sortIndex": [@(sortIdx) stringValue],
            @"content": @{ @"item": @{ @"content": @{
                @"user": @{ @"id": uid, @"displayType": @"User" } } } },
        }];
    }
    return @{
        @"globalObjects": @{
            @"tweets": @{}, @"users": users, @"moments": @{}, @"cards": @{},
            @"places": @{}, @"media": @{}, @"broadcasts": @{}, @"topics": @{},
            @"lists": @{},
        },
        @"timeline": @{
            @"id": [@"Search-" stringByAppendingString:query ?: @"q"],
            @"instructions": @[ @{ @"addEntries": @{ @"entries": entries } } ],
            @"responseObjects": @{ @"feedbackActions": @{}, @"immediateReactions": @{} },
        },
    };
}

static inline id TEV11SearchFallbackFromTypeahead(NSDictionary *json, NSString *query, BOOL v11Search) {
    return TEV11SearchFallbackFromTypeaheadEx(json, query, v11Search, NO);
}

// Converts GraphQL URT instructions -> Twitter 6.x /1.1/timeline/*.json format:
// { "response": { "timeline": [ { "tweet": { "id": "..." } } ], "cursor": { "top": "...", "bottom": "..." } },
//   "twitter_objects": { "tweets": {...}, "users": {...}, "event_summaries": {}, "custom_timelines": {} } }
static NSDictionary *TEV11TimelineResponseFromInstructions(NSArray *instructions, NSString *timelineId) {
    if (![instructions isKindOfClass:[NSArray class]]) return nil;
    id arr = TEV11TimelineFromInstructions(instructions, timelineId, YES, YES, nil);
    if (![arr isKindOfClass:[NSArray class]]) return nil;

    NSMutableDictionary *tweets = [NSMutableDictionary dictionary];
    NSMutableDictionary *users  = [NSMutableDictionary dictionary];
    NSMutableArray *timelineEntries = [NSMutableArray array];
    NSString *topCursor = nil, *bottomCursor = nil;

    for (NSDictionary *instruction in instructions) {
        if (![instruction isKindOfClass:[NSDictionary class]]) continue;
        for (NSDictionary *entry in TEArr(instruction[@"entries"]) ?: @[]) {
            NSDictionary *content = TEDict(entry[@"content"]);
            NSString *entryType = TEStr(content[@"entryType"]) ?: TEStr(content[@"__typename"]) ?: @"";
            if ([entryType isEqualToString:@"TimelineTimelineCursor"]) {
                NSString *ct = TEStr(content[@"cursorType"]) ?: @"";
                NSString *cv = TEStr(content[@"value"]);
                if (cv.length) {
                    if ([ct isEqualToString:@"Top"] && !topCursor) topCursor = cv;
                    if ([ct isEqualToString:@"Bottom"] && !bottomCursor) bottomCursor = cv;
                }
            }
        }
    }

    void (^registerTweet)(NSDictionary *) = ^(NSDictionary *src) {
        if (![src isKindOfClass:[NSDictionary class]]) return;
        NSString *tid = TEStr(src[@"id_str"]);
        if (!tid.length) return;
        NSMutableDictionary *flat = [src mutableCopy];
        if (!flat[@"text"] && TEStr(flat[@"full_text"])) flat[@"text"] = flat[@"full_text"];
        NSDictionary *u = TEDict(flat[@"user"]);
        NSString *uid = TEStr(u[@"id_str"]);
        if (uid.length && u) {
            users[uid] = u;
            flat[@"user_id"] = @([uid longLongValue]);
            flat[@"user_id_str"] = uid;
        }
        NSDictionary *rt = TEDict(flat[@"retweeted_status"]);
        if (rt && TEStr(rt[@"id_str"]).length) {
            NSString *rtid = TEStr(rt[@"id_str"]);
            flat[@"retweeted_status_id"] = @([rtid longLongValue]);
            flat[@"retweeted_status_id_str"] = rtid;
            NSMutableDictionary *rtFlat = [rt mutableCopy];
            if (!rtFlat[@"text"] && TEStr(rtFlat[@"full_text"])) rtFlat[@"text"] = rtFlat[@"full_text"];
            NSDictionary *ru = TEDict(rtFlat[@"user"]);
            NSString *ruid = TEStr(ru[@"id_str"]);
            if (ruid.length && ru) {
                users[ruid] = ru;
                rtFlat[@"user_id"] = @([ruid longLongValue]);
                rtFlat[@"user_id_str"] = ruid;
            }
            tweets[rtid] = rtFlat;
        }
        NSDictionary *qt = TEDict(flat[@"quoted_status"]);
        if (qt && TEStr(qt[@"id_str"]).length) {
            NSString *qtid = TEStr(qt[@"id_str"]);
            flat[@"quoted_status_id"] = @([qtid longLongValue]);
            flat[@"quoted_status_id_str"] = qtid;
            NSMutableDictionary *qtFlat = [qt mutableCopy];
            if (!qtFlat[@"text"] && TEStr(qtFlat[@"full_text"])) qtFlat[@"text"] = qtFlat[@"full_text"];
            NSDictionary *qu = TEDict(qtFlat[@"user"]);
            NSString *quid = TEStr(qu[@"id_str"]);
            if (quid.length && qu) {
                users[quid] = qu;
                qtFlat[@"user_id"] = @([quid longLongValue]);
                qtFlat[@"user_id_str"] = quid;
            }
            tweets[qtid] = qtFlat;
        }
        tweets[tid] = flat;
    };

    for (NSDictionary *tw in (NSArray *)arr) {
        if (![tw isKindOfClass:[NSDictionary class]]) continue;
        NSString *tid = TEStr(tw[@"id_str"]);
        if (!tid.length) continue;
        registerTweet(tw);
        [timelineEntries addObject:@{ @"tweet": @{ @"id": tid } }];
    }

    NSMutableDictionary *responseObj = [@{ @"timeline": timelineEntries } mutableCopy];
    NSMutableDictionary *cursorObj = [NSMutableDictionary dictionary];
    if (topCursor.length) cursorObj[@"top"] = topCursor;
    if (bottomCursor.length) cursorObj[@"bottom"] = bottomCursor;
    if (cursorObj.count) responseObj[@"cursor"] = cursorObj;

    return @{
        @"response": responseObj,
        @"twitter_objects": @{
            @"tweets": tweets,
            @"users": users,
            @"event_summaries": @{},
            @"custom_timelines": @{},
        },
    };
}

// Converts GraphQL URT instructions -> Twitter 6.x /1.1/search/universal.json format:
// { "modules": [ { "status": { "data": <v1.1 tweet> } } | { "user_gallery": { "data": [ { "data": <v1.1 user> } ] } } ], "metadata": {...} }
static NSDictionary *TEV11UniversalSearchFromInstructions(NSArray *instructions, NSString *query) {
    if (![instructions isKindOfClass:[NSArray class]]) return nil;
    NSMutableArray *modules = [NSMutableArray array];
    NSMutableArray *userItems = [NSMutableArray array];
    NSString *bottomCursor = nil;
    NSString *topCursor = nil;

    for (NSDictionary *instruction in instructions) {
        if (![instruction isKindOfClass:[NSDictionary class]]) continue;
        for (NSDictionary *entry in TEArr(instruction[@"entries"]) ?: @[]) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSString *entryId = TEStr(entry[@"entryId"]) ?: @"";
            if ([entryId hasPrefix:@"promoted-"] || [entryId rangeOfString:@"promoted-tweet"].location != NSNotFound) continue;
            NSDictionary *content = TEDict(entry[@"content"]);
            if (!content) continue;
            NSString *entryType = TEStr(content[@"entryType"]) ?: TEStr(content[@"__typename"]) ?: @"";
            if ([entryType isEqualToString:@"TimelineTimelineCursor"]) {
                NSString *ct = TEStr(content[@"cursorType"]) ?: @"";
                NSString *cv = TEStr(content[@"value"]);
                if (cv.length) {
                    if ([ct isEqualToString:@"Top"] && !topCursor) topCursor = cv;
                    if ([ct isEqualToString:@"Bottom"] && !bottomCursor) bottomCursor = cv;
                }
                continue;
            }
            NSArray *items = ([entryType isEqualToString:@"TimelineTimelineModule"])
                ? TEArr(content[@"items"]) : @[ @{ @"item": content } ];
            for (NSDictionary *it in items ?: @[]) {
                NSDictionary *ic = TEDict(TEDict(it[@"item"])[@"itemContent"]) ?: TEDict(content[@"itemContent"]);
                if (!ic || ic[@"promotedMetadata"]) continue;
                NSString *itemType = TEStr(ic[@"itemType"]) ?: TEStr(ic[@"__typename"]) ?: @"";
                if ([itemType isEqualToString:@"TimelineUser"] || ic[@"user_results"]) {
                    NSDictionary *u = TEV11UserFromGraphQL(TEDict(ic[@"user_results"])[@"result"]);
                    if (u && TEStr(u[@"id_str"]).length) {
                        [userItems addObject:@{ @"data": u }];
                    }
                    continue;
                }
                NSDictionary *tr = TEDict(ic[@"tweet_results"]);
                NSDictionary *res = TEDict(tr[@"result"]);
                if (!res) continue;
                NSDictionary *tw = TEV11TweetFromResult(res, YES);
                if (tw && TEStr(tw[@"id_str"]).length) {
                    NSMutableDictionary *mut = [tw mutableCopy];
                    if (!mut[@"entities"]) mut[@"entities"] = @{ @"urls": @[], @"hashtags": @[], @"user_mentions": @[] };
                    if (!mut[@"text"] && TEStr(mut[@"full_text"])) mut[@"text"] = mut[@"full_text"];
                    [modules addObject:@{ @"status": @{ @"data": mut } }];
                }
            }
        }
    }
    if (userItems.count) {
        [modules insertObject:@{ @"user_gallery": @{ @"data": userItems } } atIndex:0];
    }
    NSMutableDictionary *meta = [NSMutableDictionary dictionary];
    meta[@"query"] = query ?: @"";
    if (topCursor.length) meta[@"refresh_cursor"] = topCursor;
    if (bottomCursor.length) meta[@"cursor"] = bottomCursor;
    return @{ @"modules": modules, @"metadata": meta };
}

// Extracts the Bottom cursor value from GraphQL URT instructions.
static NSString *TEExtractBottomCursorFromInstructions(NSArray *instructions) {
    if (![instructions isKindOfClass:[NSArray class]]) return nil;
    for (NSDictionary *instruction in instructions) {
        if (![instruction isKindOfClass:[NSDictionary class]]) continue;
        for (NSDictionary *entry in TEArr(instruction[@"entries"]) ?: @[]) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *content = TEDict(entry[@"content"]);
            NSString *entryType = TEStr(content[@"entryType"]) ?: TEStr(content[@"__typename"]) ?: @"";
            if ([entryType isEqualToString:@"TimelineTimelineCursor"]) {
                NSString *ct = TEStr(content[@"cursorType"]) ?: @"";
                NSString *cv = TEStr(content[@"value"]);
                if ([ct isEqualToString:@"Bottom"] && cv.length) return cv;
            }
        }
    }
    return nil;
}

static long long TESnowflakeMillis(NSString *idStr) {
    if (![idStr isKindOfClass:[NSString class]] || !idStr.length) return 0;
    unsigned long long sid = strtoull(idStr.UTF8String, NULL, 10);
    if (!sid) return 0;
    return (long long)((sid >> 22) + 1288834974657ULL);
}

static NSString *TEFormatTwitterDateMillis(long long millis) {
    if (millis <= 0) return @"Thu Jan 01 00:00:00 +0000 1970";
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [NSDateFormatter new];
        fmt.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        fmt.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
        fmt.dateFormat = @"EEE MMM dd HH:mm:ss '+0000' yyyy";
    });
    @synchronized (fmt) {
        return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)millis / 1000.0]];
    }
}

static NSDictionary *TERESTHydrateTweet(NSDictionary *tweets, NSDictionary *users, NSString *tweetId, NSUInteger depth) {
    if (depth > 2 || !tweetId.length) return nil;
    NSDictionary *raw = TEDict(tweets[tweetId]);
    if (!raw) return nil;
    NSMutableDictionary *t = [raw mutableCopy];
    NSString *uid = TEStr(raw[@"user_id_str"]) ?: [raw[@"user_id"] description];
    NSDictionary *u = uid.length ? TEDict(users[uid]) : nil;
    if (u) t[@"user"] = u;
    if (!t[@"id_str"]) t[@"id_str"] = tweetId;
    if (!t[@"id"]) t[@"id"] = @([tweetId longLongValue]);
    if (!t[@"text"] && TEStr(t[@"full_text"])) t[@"text"] = t[@"full_text"];
    if (!t[@"entities"]) t[@"entities"] = @{ @"urls": @[], @"hashtags": @[], @"user_mentions": @[] };
    NSString *rtId = TEStr(raw[@"retweeted_status_id_str"]);
    if (rtId.length) {
        NSDictionary *inner = TERESTHydrateTweet(tweets, users, rtId, depth + 1);
        if (inner) t[@"retweeted_status"] = inner;
    }
    return TEDict(t[@"user"]) ? t : nil;
}

// Translates X's /2/notifications/all.json URT payload into Twitter 6.x
// /1.1/activity/about_me.json array matching TFNTwitterActivityItem.
static NSArray *TEV11ActivitiesFromNotifications(NSDictionary *json, NSDictionary *meUser, NSString **outBottomCursor) {
    NSDictionary *objects = TEDict(json[@"globalObjects"]) ?: @{};
    NSDictionary *tweets = TEDict(objects[@"tweets"]) ?: @{};
    NSDictionary *users = TEDict(objects[@"users"]) ?: @{};
    NSDictionary *notifications = TEDict(objects[@"notifications"]) ?: @{};
    NSArray *instructions = TEArr(TEDict(json[@"timeline"])[@"instructions"]) ?: @[];

    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *instruction in instructions) {
        if (![instruction isKindOfClass:[NSDictionary class]]) continue;
        NSArray *entries = TEArr(TEDict(instruction[@"addEntries"])[@"entries"]);
        for (NSDictionary *entry in entries ?: @[]) {
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            NSDictionary *cursor = TEDict(TEDict(TEDict(entry[@"content"])[@"operation"])[@"cursor"]);
            if (cursor) {
                if ([TEStr(cursor[@"cursorType"]) isEqualToString:@"Bottom"] &&
                    TEStr(cursor[@"value"]).length && outBottomCursor) {
                    *outBottomCursor = TEStr(cursor[@"value"]);
                }
                continue;
            }
            NSDictionary *content = TEDict(TEDict(TEDict(entry[@"content"])[@"item"])[@"content"]);
            long long sortMs = [[entry[@"sortIndex"] description] longLongValue];
            NSString *tweetId = TEStr(TEDict(content[@"tweet"])[@"id"]);
            if (tweetId.length) {
                NSDictionary *tw = TERESTHydrateTweet(tweets, users, tweetId, 0);
                if (!tw) continue;
                NSDictionary *author = TEDict(tw[@"user"]);
                NSString *action = TEStr(tw[@"in_reply_to_status_id_str"]).length ? @"reply" : @"mention";
                long long ms = TESnowflakeMillis(tweetId);
                if (ms <= 0) ms = sortMs;
                NSString *pos = [NSString stringWithFormat:@"%lld", ms > 0 ? ms : 1LL];
                [out addObject:@{
                    @"action": action,
                    @"created_at": TEStr(tw[@"created_at"]) ?: TEFormatTwitterDateMillis(ms),
                    @"max_position": pos,
                    @"min_position": pos,
                    @"sources": author ? @[ author ] : @[],
                    @"targets": @[ tw ],
                    @"target_objects": @[ tw ],
                }];
                continue;
            }
            NSString *noteId = TEStr(TEDict(content[@"notification"])[@"id"]);
            NSDictionary *note = noteId.length ? TEDict(notifications[noteId]) : nil;
            if (!note) continue;
            NSString *icon = TEStr(TEDict(note[@"icon"])[@"id"]) ?: @"";
            NSString *action = [icon isEqualToString:@"heart_icon"]   ? @"favorite"
                             : [icon isEqualToString:@"retweet_icon"] ? @"retweet"
                             : [icon isEqualToString:@"person_icon"]  ? @"follow"
                                                                      : nil;
            if (!action) continue;
            NSDictionary *agg = TEDict(TEDict(note[@"template"])[@"aggregateUserActionsV1"]);
            NSMutableArray *sources = [NSMutableArray array];
            for (NSDictionary *ref in TEArr(agg[@"fromUsers"]) ?: @[]) {
                NSString *fuid = [TEDict(ref[@"user"])[@"id"] description];
                NSDictionary *fu = fuid.length ? TEDict(users[fuid]) : nil;
                if (fu) [sources addObject:fu];
            }
            NSMutableArray *targetTweets = [NSMutableArray array];
            for (NSDictionary *ref in TEArr(agg[@"targetObjects"]) ?: @[]) {
                NSString *tid = TEStr(TEDict(ref[@"tweet"])[@"id"]);
                NSDictionary *tw = TERESTHydrateTweet(tweets, users, tid, 0);
                if (tw) {
                    if (TEDict(tw[@"retweeted_status"])) tw = TEDict(tw[@"retweeted_status"]);
                    [targetTweets addObject:tw];
                }
            }
            if (!sources.count) continue;
            if (![action isEqualToString:@"follow"] && !targetTweets.count) continue;
            long long ms = sortMs;
            if (ms <= 0) ms = [[note[@"timestampMs"] description] longLongValue];
            if (ms <= 0) continue;
            NSString *pos = [NSString stringWithFormat:@"%lld", ms];
            if ([action isEqualToString:@"follow"]) {
                if (!meUser) continue;
                [out addObject:@{
                    @"action": action,
                    @"created_at": TEFormatTwitterDateMillis(ms),
                    @"max_position": pos,
                    @"min_position": pos,
                    @"sources": sources,
                    @"targets": @[ meUser ],
                    @"target_objects": @[],
                }];
            } else {
                BOOL isFav = [action isEqualToString:@"favorite"];
                [out addObject:@{
                    @"action": action,
                    @"created_at": TEFormatTwitterDateMillis(ms),
                    @"max_position": pos,
                    @"min_position": pos,
                    @"sources": sources,
                    @"targets": isFav ? targetTweets : @[],
                    @"target_objects": isFav ? @[] : targetTweets,
                }];
            }
        }
    }
    return out;
}

// Backward-compatible wrapper kept for ResponseFix.x and existing UserTweets callers.
static inline id TEV11TimelineFromGraphQL(NSDictionary *json, NSString *userId,
                                          BOOL asArray, id prefixOverride) {
    NSDictionary *userResult = json[@"data"][@"user"][@"result"];
    NSDictionary *timeline = userResult[@"timeline_v2"] ?: userResult[@"timeline"];
    NSArray *instructions = timeline[@"timeline"][@"instructions"];
    NSString *prefix = [prefixOverride isKindOfClass:[NSString class]] ? prefixOverride : @"Profile-";
    return TEV11TimelineFromInstructions(instructions,
        [prefix stringByAppendingString:userId ?: @""], asArray, NO, nil);
}

// Some timelines include the owner's profile even when they contain no posts.
static NSDictionary *TEV11UserFromTimeline(NSDictionary *json, NSString *userId) {
    NSDictionary *userResult = json[@"data"][@"user"][@"result"];
    NSDictionary *owner = TEV11UserFromGraphQL(userResult);
    NSString *screenName = owner[@"screen_name"];
    if ([owner[@"id_str"] isEqualToString:userId] &&
        [screenName isKindOfClass:[NSString class]] && screenName.length)
        return owner;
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
                if (user && (userId.length == 0
                          || [user[@"id_str"] isEqualToString:userId])) return user;
            }
        }
    }
    return nil;
}

// Synthesizes a valid /1.1/account/settings.json response from GraphQL Viewer
// when OAuth 1.0a gets HTTP 404 from /1.1/account/settings.json.
static NSDictionary *TEV11AccountSettingsFromViewer(NSDictionary *json) {
    NSDictionary *viewer = json[@"data"][@"viewer"];
    NSDictionary *user = TEV11UserFromGraphQL(viewer[@"user_results"][@"result"]);
    if (!user) return nil;
    NSTimeZone *tz = [NSTimeZone localTimeZone];
    NSString *tzName = tz.name ?: @"UTC";
    return @{
        @"always_use_https": @YES,
        @"discoverable_by_email": @NO,
        @"discoverable_by_mobile_phone": @NO,
        @"display_sensitive_media": @YES,
        @"geo_enabled": @NO,
        @"language": TEPreferredClientLanguage(nil),
        @"protected": user[@"protected"] ?: @NO,
        @"screen_name": user[@"screen_name"] ?: @"",
        @"sleep_time": @{ @"enabled": @NO, @"end_time": [NSNull null], @"start_time": [NSNull null] },
        @"time_zone": @{ @"name": tzName, @"tzinfo_name": tzName, @"utc_offset": @((NSInteger)tz.secondsFromGMT) },
        @"use_cookie_personalization": @YES,
        @"allow_contributor_request": @"all",
        @"allow_dms_from": @"following",
        @"allow_dm_groups_from": @"following",
    };
}

static id TETranslateResponse(NSDictionary *json, NSDictionary *context, NSDictionary *prefs) {
    if (![json[@"data"] isKindOfClass:[NSDictionary class]]) return nil;
    NSString *op = context[@"op"] ?: @"";
    BOOL asArray = [context[@"asArray"] boolValue];

    // User profile lookups
    if ([op isEqualToString:@"UserByScreenName"] || [op isEqualToString:@"UserByRestId"]) {
        NSDictionary *container = TEDict(json[@"data"][@"user"]);
        NSDictionary *res = TEDict(container[@"result"]);
        if (!res) return nil;
        return TEV11UserFromGraphQL(res);
    }
    if ([op isEqualToString:@"UsersByRestIds"] || [op isEqualToString:@"UsersByScreenNames"]) {
        return TEV11UsersArrayFromGraphQL(json);
    }
    if ([op isEqualToString:@"Viewer"]) {
        NSDictionary *viewer = TEDict(json[@"data"][@"viewer"]);
        NSDictionary *uRes = TEDict(viewer[@"user_results"]);
        return TEV11UserFromGraphQL(TEDict(uRes[@"result"]));
    }
    if ([op isEqualToString:@"AccountSettingsFromViewer"]) {
        return TEV11AccountSettingsFromViewer(json);
    }
    if ([op isEqualToString:@"UserShowViaTweets"]) {
        NSDictionary *container = TEDict(json[@"data"][@"user"]);
        if (!TEDict(container[@"result"])) return nil;
        return TEV11UserFromTimeline(json, context[@"id"]);
    }

    // Profile timelines (UserTweets, UserTweetsAndReplies, UserRepliesTimeline, UserMedia, Likes)
    if ([op isEqualToString:@"UserTweets"] || [op isEqualToString:@"UserTweetsAndReplies"] ||
        [op isEqualToString:@"UserRepliesTimeline"] || [op isEqualToString:@"UserMedia"] ||
        [op isEqualToString:@"Likes"]) {
        NSDictionary *userResult = TEDict(TEDict(json[@"data"][@"user"])[@"result"]);
        if (!userResult) return nil;
        if ([op isEqualToString:@"UserTweets"]) {
            id format = prefs[@"timeline_format"];
            if ([format isKindOfClass:[NSString class]] && [format isEqualToString:@"array"])
                asArray = YES;
        }
        NSDictionary *timeline = TEDict(userResult[@"timeline_v2"]) ?: TEDict(userResult[@"timeline"]);
        NSArray *instructions = TEArr(TEDict(timeline[@"timeline"])[@"instructions"]);
        NSString *prefix = TEStr(prefs[@"timeline_id_prefix"]) ?: [op stringByAppendingString:@"-"];
        if ([op isEqualToString:@"UserTweets"] && !TEStr(prefs[@"timeline_id_prefix"]))
            prefix = @"Profile-";
        if ([context[@"v11Timeline"] boolValue]) {
            return TEV11TimelineResponseFromInstructions(instructions,
                [prefix stringByAppendingString:context[@"id"] ?: @""]);
        }
        BOOL preserve = ![op isEqualToString:@"UserTweets"];
        return TEV11TimelineFromInstructions(instructions,
            [prefix stringByAppendingString:context[@"id"] ?: @""], asArray, preserve, nil);
    }

    // TweetDetail (conversation & replies)
    if ([op isEqualToString:@"TweetDetail"]) {
        NSDictionary *conv = TEDict(json[@"data"][@"threaded_conversation_with_injections_v2"]);
        NSArray *instructions = TEArr(conv[@"instructions"]);
        NSString *focalId = context[@"id"] ?: @"";
        return TEV11ConversationFromInstructions(instructions, focalId, asArray);
    }

    // SearchTimeline (/2/search/adaptive.json, /1.1/search/tweets.json, /1.1/search/universal.json)
    if ([op isEqualToString:@"SearchTimeline"]) {
        NSDictionary *sr = TEDict(json[@"data"][@"search_by_raw_query"]);
        NSArray *instructions = TEArr(TEDict(TEDict(sr[@"search_timeline"])[@"timeline"])[@"instructions"]);
        if ([context[@"universalSearch"] boolValue]) {
            return TEV11UniversalSearchFromInstructions(instructions, context[@"id"]);
        }
        if ([context[@"v11Search"] boolValue]) {
            id arr = TEV11TimelineFromInstructions(instructions, @"Search", YES, YES, nil);
            if (![arr isKindOfClass:[NSArray class]]) return nil;
            return @{ @"statuses": arr, @"search_metadata": @{ @"count": @([(NSArray *)arr count]) } };
        }
        return TEV11TimelineFromInstructions(instructions,
            [@"Search-" stringByAppendingString:context[@"id"] ?: @"q"], asArray, YES, nil);
    }

    // Bookmarks (/2/timeline/bookmark.json)
    if ([op isEqualToString:@"Bookmarks"]) {
        NSArray *instructions = TEArr(TEDict(TEDict(json[@"data"][@"bookmark_timeline_v2"])[@"timeline"])[@"instructions"]);
        return TEV11TimelineFromInstructions(instructions, @"Bookmarks", asArray, YES, nil);
    }

    // HomeTimeline / HomeLatestTimeline fallback
    if ([op isEqualToString:@"HomeTimeline"] || [op isEqualToString:@"HomeLatestTimeline"]) {
        NSArray *instructions = TEArr(TEDict(TEDict(json[@"data"][@"home"])[@"home_timeline_urt"])[@"instructions"]);
        if ([context[@"v11Timeline"] boolValue]) {
            return TEV11TimelineResponseFromInstructions(instructions, @"Home");
        }
        return TEV11TimelineFromInstructions(instructions, @"Home", asArray, YES, nil);
    }

    // NotificationsTimeline fallback
    if ([op isEqualToString:@"NotificationsTimeline"]) {
        NSDictionary *vr = TEDict(TEDict(TEDict(json[@"data"][@"viewer_v2"])[@"user_results"])[@"result"]);
        NSArray *instructions = TEArr(TEDict(TEDict(vr[@"notification_timeline"])[@"timeline"])[@"instructions"]);
        return TEV11TimelineFromInstructions(instructions, @"Notifications", asArray, YES, nil);
    }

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

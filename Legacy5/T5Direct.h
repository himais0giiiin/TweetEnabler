#pragma once
// GraphQL timelines straight to 5.0.x v1 tweets.
//
// The general path builds a complete 1.1 object for every tweet (all of
// "legacy", extended_entities, quoted tweets, a flattened copy for the URT
// layout) and T5Tweet then copies it again. 5.0.x reads a small part of
// that. This path walks the timeline once and copies only what 5.0.x reads,
// using the same rules: note tweets (TEListApplyNote),
// pic.x.com display URLs (TEListLegacyMediaURL), user fields
// (TEListLegacyUser), promoted and who-to-follow entries skipped, cards kept.
// T5Tweet still does the 5.0.x layout (entity offsets, escaping, quote
// links, cards), so both paths share it.
#import "T5Legacy.h"
#import "T5Stream.h"

// Fields 5.0.x reads (parseStatusJSON:, parseUserJSON:, TwitterEntity*
// parseEntityJSON:) plus what this module reads back (replies, retweets).
static NSSet *T5DirectTweetKeys(void) {
    static NSSet *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = [NSSet setWithArray:@[
            @"id",
            @"id_str",
            @"text",
            @"created_at",
            @"source",
            @"user",
            @"entities",
            @"cards",
            @"retweeted_status",
            @"retweet_count",
            @"favorite_count",
            @"reply_count",
            @"favorited",
            @"retweeted",
            @"truncated",
            @"possibly_sensitive",
            @"lang",
            @"in_reply_to_status_id",
            @"in_reply_to_status_id_str",
            @"in_reply_to_user_id",
            @"in_reply_to_user_id_str",
            @"in_reply_to_screen_name",
            @"coordinates",
            @"geo",
            @"place",
            @"contributors",
            @"current_user_retweet",
            @"metadata"
        ]];
    });
    return keys;
}
static NSDictionary *T5DirectEntityKeys(void) {
    static NSDictionary *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @{
            @"media" : [NSSet setWithArray:@[
                @"id", @"id_str", @"indices", @"media_url", @"media_url_https", @"url",
                @"display_url", @"expanded_url", @"type", @"sizes"
            ]],
            @"urls" : [NSSet setWithArray:@[ @"url", @"display_url", @"expanded_url", @"indices" ]],
            @"user_mentions" :
                [NSSet setWithArray:@[ @"id", @"id_str", @"name", @"screen_name", @"indices" ]],
            @"hashtags" : [NSSet setWithArray:@[ @"text", @"indices" ]],
            @"symbols" : [NSSet setWithArray:@[ @"text", @"indices" ]]
        };
    });
    return keys;
}
// Drops what 5.0.x never reads from a converted tweet (media entities carry
// a full GraphQL user, features, original_info and more).
static NSDictionary *T5Slim(NSDictionary *tweet) {
    if (!T5IsDict(tweet)) return tweet;
    NSSet *keep = T5DirectTweetKeys();
    NSDictionary *entityKeys = T5DirectEntityKeys();
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:keep.count];
    for (NSString *key in tweet)
        if ([keep containsObject:key]) out[key] = tweet[key];
    // ConversationRole and similar module fields live under annotations.
    if (tweet[@"annotations"]) out[@"annotations"] = tweet[@"annotations"];
    NSDictionary *entities = T5IsDict(tweet[@"entities"]) ? tweet[@"entities"] : nil;
    if (entities) {
        NSMutableDictionary *slim = [NSMutableDictionary dictionaryWithCapacity:entities.count];
        for (NSString *kind in entities) {
            NSSet *fields = entityKeys[kind];
            id rows = entities[kind];
            if (!fields || !T5IsArray(rows)) continue;
            NSMutableArray *list = [NSMutableArray arrayWithCapacity:[rows count]];
            for (NSDictionary *row in rows) {
                if (!T5IsDict(row)) continue;
                NSMutableDictionary *entity =
                    [NSMutableDictionary dictionaryWithCapacity:fields.count];
                for (NSString *field in row)
                    if ([fields containsObject:field]) entity[field] = row[field];
                [list addObject:entity];
            }
            slim[kind] = list;
        }
        out[@"entities"] = slim;
    }
    if (T5IsDict(tweet[@"retweeted_status"]))
        out[@"retweeted_status"] = T5Slim(tweet[@"retweeted_status"]);
    return out;
}

// One GraphQL tweet result to the 1.1 fields T5Tweet needs.
static NSDictionary *T5DirectLegacyTweet(id result, NSUInteger depth) {
    if (!T5IsDict(result) || depth > 3) return nil;
    if (T5IsDict(result[@"tweet"])) result = result[@"tweet"];
    NSDictionary *legacy = T5IsDict(result[@"legacy"]) ? result[@"legacy"] : @{};
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:28];
    static NSArray *fields;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fields = @[
            @"id_str",
            @"full_text",
            @"created_at",
            @"lang",
            @"entities",
            @"favorite_count",
            @"retweet_count",
            @"reply_count",
            @"favorited",
            @"retweeted",
            @"in_reply_to_status_id_str",
            @"in_reply_to_user_id_str",
            @"in_reply_to_screen_name",
            @"source",
            @"possibly_sensitive",
            @"truncated",
            @"quoted_status_permalink",
            @"coordinates",
            @"geo",
            @"place",
            @"contributors"
        ];
    });
    // TEListLegacyTweet copies legacy first, then lets the result level win.
    for (NSString *key in fields) {
        id value = legacy[key];
        if (value && value != NSNull.null) out[key] = value;
    }
    for (NSString *key in fields) {
        if ([key isEqual:@"quoted_status_permalink"]) continue;
        id value = result[key];
        if (value && value != NSNull.null) out[key] = value;
    }
    if (T5IsDict(result[@"quoted_status_permalink"]) && !out[@"quoted_status_permalink"])
        out[@"quoted_status_permalink"] = result[@"quoted_status_permalink"];
    TEListApplyNote(result, out);
    // entities only (5.0.x has one media entity and no extended_entities).
    // Cut each entity to the fields 5.0.x reads before the URL pass walks it
    // (a media entity carries a whole GraphQL user).
    if (T5IsDict(out[@"entities"])) {
        NSDictionary *source = out[@"entities"], *entityKeys = T5DirectEntityKeys();
        NSMutableDictionary *entities = [NSMutableDictionary dictionaryWithCapacity:source.count];
        for (NSString *kind in source) {
            NSSet *keep = entityKeys[kind];
            id rows = source[kind];
            if (!keep || !T5IsArray(rows)) continue;
            NSMutableArray *list = [NSMutableArray arrayWithCapacity:[rows count]];
            for (NSDictionary *row in rows) {
                if (!T5IsDict(row)) continue;
                NSMutableDictionary *entity =
                    [NSMutableDictionary dictionaryWithCapacity:keep.count];
                for (NSString *field in row)
                    if ([keep containsObject:field]) entity[field] = row[field];
                [list addObject:entity];
                if ([kind isEqual:@"media"]) break;
            }
            entities[kind] = list;
        }
        out[@"entities"] = TEListLegacyMediaEntities(entities, 0);
    }
    NSString *tid = result[@"rest_id"] ?: out[@"id_str"];
    if (!TEListNumeric(tid) || !T5IsString(out[@"full_text"])) return nil;
    out[@"id_str"] = tid;
    out[@"id"] = @([tid longLongValue]);
    NSDictionary *core = T5IsDict(result[@"core"]) ? result[@"core"] : nil,
                 *userResults = T5IsDict(core[@"user_results"]) ? core[@"user_results"] : nil;
    // One author, one conversion per timeline: X sends the same user object
    // with every tweet of that author.
    NSMutableDictionary *users = NSThread.currentThread.threadDictionary[@"T5DirectUsers"];
    id userResult = userResults[@"result"];
    NSString *userKey = T5IsDict(userResult) && TEListNumeric(userResult[@"rest_id"])
                            ? userResult[@"rest_id"]
                            : nil;
    NSDictionary *user = userKey ? users[userKey] : nil;
    if (!user) {
        user = TEListLegacyUser(userResult);
        if (user && userKey) users[userKey] = user;
    }
    if (!user) return nil;
    out[@"user"] = user;
    NSDictionary *retweetResult =
        T5IsDict(legacy[@"retweeted_status_result"])   ? legacy[@"retweeted_status_result"]
        : T5IsDict(result[@"retweeted_status_result"]) ? result[@"retweeted_status_result"]
                                                       : nil;
    NSDictionary *retweet =
        depth == 0 ? T5DirectLegacyTweet(retweetResult[@"result"], depth + 1) : nil;
    if (retweet && ![retweet[@"id_str"] isEqual:out[@"id_str"]]) out[@"retweeted_status"] = retweet;
    if (T5IsDict(result[@"card"])) out[@"card"] = result[@"card"];
    out[@"text"] = out[@"full_text"];
    return out;
}
static NSDictionary *T5DirectTweet(id result) {
    NSDictionary *legacy = T5DirectLegacyTweet(result, 0);
    return legacy ? T5Slim(T5Tweet(legacy, 0)) : nil;
}

static NSArray *T5DirectInstructions(id json, NSString *op) {
    NSDictionary *data = T5IsDict(json) ? json[@"data"] : nil;
    if (!T5IsDict(data)) return nil;
    NSArray *paths = nil;
    if ([op isEqual:@"HomeTimeline"] || [op isEqual:@"HomeLatestTimeline"])
        paths = @[ @"home.home_timeline_urt.instructions" ];
    else if ([op isEqual:@"SearchTimeline"])
        paths = @[ @"search_by_raw_query.search_timeline.timeline.instructions" ];
    else if ([op isEqual:@"TweetDetail"])
        paths = @[ @"threaded_conversation_with_injections_v2.instructions" ];
    else if ([op isEqual:@"NotificationsTimeline"])
        paths = @[ @"viewer_v2.user_results.result.notification_timeline.timeline.instructions" ];
    else if ([@[
                 @"UserTweets", @"UserTweetsAndReplies", @"UserRepliesTimeline", @"UserMedia",
                 @"Likes"
             ] containsObject:op])
        paths = @[
            @"user.result.timeline_v2.timeline.instructions",
            @"user.result.timeline.timeline.instructions", @"user.result.timeline_v2.instructions",
            @"user.result.timeline.instructions"
        ];
    else if ([op isEqual:@"ListLatestTweetsTimeline"])
        paths = @[ @"list.tweets_timeline.timeline.instructions" ];
    for (NSString *path in paths) {
        id value = TECoreAt(data, path);
        if (T5IsArray(value)) return value;
    }
    return nil;
}
static void T5DirectItem(NSDictionary *content, NSMutableArray *out, NSMutableSet *seen) {
    if (!T5IsDict(content) || content[@"promotedMetadata"]) return;
    NSDictionary *results = T5IsDict(content[@"tweet_results"]) ? content[@"tweet_results"] : nil;
    if (!results) return;
    id result = results[@"result"];
    NSString *ident = T5IsDict(result) ? (T5IsDict(result[@"tweet"]) ? result[@"tweet"][@"rest_id"]
                                                                     : result[@"rest_id"])
                                       : nil;
    if (T5IsString(ident) && [seen containsObject:ident]) return;
    NSDictionary *tweet = T5DirectTweet(result);
    if (!tweet) return;
    [seen addObject:tweet[@"id_str"]];
    [out addObject:tweet];
}
static void T5DirectEntry(NSDictionary *entry, BOOL conversation, NSMutableArray *out,
                          NSMutableSet *seen, NSMutableSet *entries) {
    if (!T5IsDict(entry)) return;
    if (entry[T5SliceKey]) {
        @autoreleasepool {
            NSString *known = T5SliceKnown(entry[T5SliceKey]);
            if (known) {
                [out addObject:@{@"id_str" : known}];
                return;
            }
            T5DirectEntry(T5SliceEntry(entry[T5SliceKey]), conversation, out, seen, entries);
        }
        return;
    }
    NSString *ident = entry[@"entryId"];
    if (!T5IsString(ident) || [ident hasPrefix:@"promoted-"] ||
        [ident hasPrefix:@"who-to-follow"] || [entries containsObject:ident])
        return;
    if (conversation && TECoreRelatedEntryID(ident)) return;
    [entries addObject:ident];
    NSDictionary *content = T5IsDict(entry[@"content"]) ? entry[@"content"] : nil;
    if (!content) return;
    if (T5IsArray(content[@"items"])) {
        if (TECoreRelatedEntryID(ident)) return;
        for (NSDictionary *child in content[@"items"])
            if (T5IsDict(child) && T5IsDict(child[@"item"]))
                T5DirectItem(child[@"item"][@"itemContent"], out, seen);
        return;
    }
    T5DirectItem(T5IsDict(content[@"itemContent"]) ? content[@"itemContent"] : content, out, seen);
}
// nil when the response is not a timeline this path knows.
static NSArray *T5DirectTimeline(id json, NSString *op) {
    NSArray *instructions = T5DirectInstructions(json, op);
    if (!instructions) return nil;
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    thread[@"T5DirectUsers"] = [NSMutableDictionary dictionary];
    thread[T5UserCacheKey] = [NSMutableDictionary dictionary];
    BOOL conversation = [op isEqual:@"TweetDetail"];
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set], *entries = [NSMutableSet set];
    for (NSDictionary *instruction in instructions) {
        if (!T5IsDict(instruction)) continue;
        if ([instruction[@"type"] isEqual:@"TimelineAddToModule"] &&
            T5IsArray(instruction[@"moduleItems"])) {
            NSString *module =
                T5IsString(instruction[@"moduleEntryId"]) ? instruction[@"moduleEntryId"] : @"";
            if (conversation && TECoreRelatedEntryID(module)) continue;
            for (NSDictionary *child in instruction[@"moduleItems"])
                if (T5IsDict(child) && T5IsDict(child[@"item"]))
                    T5DirectItem(child[@"item"][@"itemContent"], out, seen);
            continue;
        }
        NSArray *rows = T5IsArray(instruction[@"entries"]) ? instruction[@"entries"]
                        : T5IsDict(instruction[@"entry"])  ? @[ instruction[@"entry"] ]
                                                           : nil;
        for (NSDictionary *entry in rows)
            T5DirectEntry(entry, conversation, out, seen, entries);
    }
    [thread removeObjectForKey:@"T5DirectUsers"];
    [thread removeObjectForKey:T5UserCacheKey];
    return out;
}
// Same result from the raw bytes, without expanding the whole response.
// *json is the response without its tweets (cursors stay). nil: take the
// general path. With `since`, tweets up to that id come back as {"id_str"}
// only: the caller still needs their ids for paging, then drops them.
static NSArray *T5DirectTimelineData(NSData *data, NSString *op, NSString *since, NSString *account,
                                     id *json) {
    id skeleton = T5Skeleton(data);
    if (!T5DirectInstructions(skeleton, op)) return nil;
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    thread[T5SliceDataKey] = data;
    if (since) thread[T5SliceSinceKey] = @[ since, account ?: @"" ];
    // Observed(): TweetDetail can be flat, fill it first.
    if ([op isEqual:@"TweetDetail"]) thread[T5SliceFlatKey] = @YES;
    NSArray *out = T5DirectTimeline(skeleton, op);
    [thread removeObjectForKey:T5SliceDataKey];
    [thread removeObjectForKey:T5SliceFlatKey];
    [thread removeObjectForKey:T5SliceSinceKey];
    if (json) *json = skeleton;
    return out;
}

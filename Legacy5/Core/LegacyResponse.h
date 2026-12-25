#pragma once
// Turns a GraphQL response back into v1.1 JSON, like TETranslateResponse in TEResponse.h.
#import "LegacyPlan.h"
#import "TimelineResponse.h"
static id TECoreAt(id object, NSString *path) {
    for (NSString *key in [path componentsSeparatedByString:@"."]) {
        if (!TECoreDictionary(object)) return nil;
        object = object[key];
        if (object == NSNull.null) return nil;
    }
    return object;
}
static id TECoreFirst(id object, NSArray *paths) {
    for (NSString *path in paths) {
        id value = TECoreAt(object, path);
        if (value) return value;
    }
    return nil;
}
static id TECoreLegacyResponse(id response, TECorePlan *plan,
                                     TECoreNormalizer userNormalizer,
                                     TECoreNormalizer tweetNormalizer) {
    if (!TECoreDictionary(response)) return nil;
    id errors = response[@"errors"];
    if ([errors isKindOfClass:NSArray.class] && [errors count]) return response;
    NSDictionary *data = TECoreDictionary(response[@"data"]);
    if (!data) return nil;
    NSString *op = plan.operation;
    if ([@[ @"UserByRestId", @"UserByScreenName" ] containsObject:op])
        return userNormalizer(TECoreFirst(data, @[ @"user.result", @"user_results.result" ]));
    if ([op isEqual:@"Viewer"])
        return userNormalizer(TECoreAt(data, @"viewer.user_results.result"));
    if ([@[ @"UsersByRestIds", @"UsersByScreenNames" ] containsObject:op]) {
        NSArray *source = [data[@"users"] isKindOfClass:NSArray.class] ? data[@"users"] : nil;
        if (!source) return nil;
        NSMutableArray *users = [NSMutableArray new];
        for (id row in source) {
            NSDictionary *wrapper = TECoreDictionary(row),
                         *user = userNormalizer(wrapper[@"result"] ?: wrapper);
            if (user) [users addObject:user];
        }
        return users;
    }
    if ([@[
            @"TweetResultByRestId", @"CreateTweet", @"CreateNoteTweet", @"CreateRetweet",
            @"DeleteRetweet"
        ] containsObject:op]) {
        id result = TECoreFirst(data, @[
            @"create_tweet.tweet_results.result", @"notetweet_create.tweet_results.result",
            @"create_retweet.retweet_results.result", @"unretweet.source_tweet_results.result",
            @"tweetResult.result", @"tweet_result.result"
        ]);
        if (!result) return nil;
        return tweetNormalizer(result);
    }
    if ([@[ @"FavoriteTweet", @"UnfavoriteTweet" ] containsObject:op]) {
        BOOL favorite = [op isEqual:@"FavoriteTweet"];
        id acknowledgement = data[favorite ? @"favorite_tweet" : @"unfavorite_tweet"];
        if (!acknowledgement || acknowledgement == NSNull.null ||
            !TECoreIdentifier(plan.identifier))
            return nil;
        if (![acknowledgement isKindOfClass:NSString.class] ||
            [acknowledgement caseInsensitiveCompare:@"Done"] != NSOrderedSame)
            return nil;
        return @{
            @"id_str" : plan.identifier,
            @"id" : @([plan.identifier longLongValue]),
            @"favorited" : @(favorite)
        };
    }
    if ([op isEqual:@"DeleteTweet"]) {
        if (!data[@"delete_tweet"] || data[@"delete_tweet"] == NSNull.null ||
            !TECoreIdentifier(plan.identifier))
            return nil;
        return @{
            @"id_str" : plan.identifier,
            @"id" : @([plan.identifier longLongValue]),
            @"text" : @""
        };
    }
    if ([@[ @"CreateBookmark", @"DeleteBookmark" ] containsObject:op]) {
        id acknowledgement =
            data[[op isEqual:@"CreateBookmark"] ? @"tweet_bookmark_put" : @"tweet_bookmark_delete"];
        return [acknowledgement isKindOfClass:NSString.class] &&
                       [acknowledgement caseInsensitiveCompare:@"Done"] == NSOrderedSame
                   ? @{@"response" : @"ok"}
                   : nil;
    }
    if ([@[ @"PinTweet", @"UnpinTweet" ] containsObject:op]) {
        NSString *field = [op isEqual:@"PinTweet"] ? @"pin_tweet" : @"unpin_tweet";
        if (!data[field] || data[field] == NSNull.null) return nil;
        return @{
            @"pinned_tweets" : [op isEqual:@"PinTweet"] && plan.identifier ? @[ plan.identifier ]
                                                                           : @[]
        };
    }
    NSArray *instructions = nil;
    BOOL conversation = [op isEqual:@"TweetDetail"];
    if ([@[ @"HomeTimeline", @"HomeLatestTimeline" ] containsObject:op])
        instructions = TECoreAt(data, @"home.home_timeline_urt.instructions");
    else if ([op isEqual:@"SearchTimeline"])
        instructions =
            TECoreAt(data, @"search_by_raw_query.search_timeline.timeline.instructions");
    else if ([op isEqual:@"Bookmarks"])
        instructions = TECoreAt(data, @"bookmark_timeline_v2.timeline.instructions");
    else if (conversation)
        instructions =
            TECoreAt(data, @"threaded_conversation_with_injections_v2.instructions");
    else if ([op isEqual:@"NotificationsTimeline"])
        instructions = TECoreAt(
            data, @"viewer_v2.user_results.result.notification_timeline.timeline.instructions");
    else if ([@[
                 @"UserTweets", @"UserTweetsAndReplies", @"UserRepliesTimeline", @"UserMedia",
                 @"Likes"
             ] containsObject:op])
        instructions = TECoreFirst(data, @[
            @"user.result.timeline_v2.timeline.instructions",
            @"user.result.timeline.timeline.instructions", @"user.result.timeline_v2.instructions",
            @"user.result.timeline.instructions"
        ]);
    if (![instructions isKindOfClass:NSArray.class]) return nil;
    TECoreTimeline *timeline = [TECoreTimeline new];
    timeline.userNormalizer = userNormalizer;
    timeline.tweetNormalizer = tweetNormalizer;
    id result = [timeline convert:instructions
                         timeline:plan.timeline
                          asArray:plan.asArray
                     conversation:conversation];
    if (conversation)
        Log([NSString
            stringWithFormat:
                @"detail-layout modules=%lu dropped_related=%lu independent=%lu entries=%lu",
                (unsigned long)timeline.modules, (unsigned long)timeline.relatedModules,
                (unsigned long)timeline.independentRows, (unsigned long)timeline.entries.count]);
    if ([op isEqual:@"SearchTimeline"] && plan.asArray)
        return @{@"statuses" : result ?: @[], @"search_metadata" : @{@"count" : @([result count])}};
    return result;
}

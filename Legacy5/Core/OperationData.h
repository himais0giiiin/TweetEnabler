#pragma once
// Operation name -> prefs override key and the default queryId from TEConfig.h.
#import <Foundation/Foundation.h>
#import "../../TEConfig.h"
static NSDictionary *TECoreOperations(void) {
    return @{
        @"Viewer" : @[ @"viewer_query_id", kQueryIdViewer ],
        @"HomeTimeline" : @[ @"home_query_id", kQueryIdHomeTimeline ],
        @"HomeLatestTimeline" : @[ @"home_latest_query_id", kQueryIdHomeLatestTimeline ],
        @"TweetResultByRestId" : @[ @"show_query_id", kQueryIdShow ],
        @"TweetDetail" : @[ @"tweet_detail_query_id", kQueryIdTweetDetail ],
        @"UserByRestId" : @[ @"user_rest_query_id", kQueryIdUserByRestId ],
        @"UserByScreenName" : @[ @"user_screen_query_id", kQueryIdUserByScreen ],
        @"UsersByRestIds" : @[ @"users_rest_query_id", kQueryIdUsersByRestIds ],
        @"UsersByScreenNames" : @[ @"users_screen_query_id", kQueryIdUsersByScreenNames ],
        @"UserTweets" : @[ @"user_tweets_query_id", kQueryIdUserTweets ],
        @"UserTweetsAndReplies" : @[ @"user_replies_query_id", kQueryIdUserTweetsAndReplies ],
        @"UserRepliesTimeline" : @[ @"user_replies_web_query_id", kQueryIdUserRepliesTimeline ],
        @"UserMedia" : @[ @"user_media_query_id", kQueryIdUserMedia ],
        @"Likes" : @[ @"likes_query_id", kQueryIdLikes ],
        @"SearchTimeline" : @[ @"search_query_id", kQueryIdSearchTimeline ],
        @"Bookmarks" : @[ @"bookmarks_query_id", kQueryIdBookmarks ],
        @"NotificationsTimeline" : @[ @"notifications_query_id", kQueryIdNotificationsTimeline ],
        @"CreateTweet" : @[ @"query_id", kQueryIdCreateTweet ],
        @"CreateNoteTweet" : @[ @"note_tweet_query_id", kQueryIdCreateNoteTweet ],
        @"DeleteTweet" : @[ @"delete_query_id", kQueryIdDeleteTweet ],
        @"FavoriteTweet" : @[ @"favorite_query_id", kQueryIdFavorite ],
        @"UnfavoriteTweet" : @[ @"unfavorite_query_id", kQueryIdUnfavorite ],
        @"CreateRetweet" : @[ @"retweet_query_id", kQueryIdRetweet ],
        @"DeleteRetweet" : @[ @"unretweet_query_id", kQueryIdUnretweet ],
        @"CreateBookmark" : @[ @"bookmark_add_query_id", kQueryIdCreateBookmark ],
        @"DeleteBookmark" : @[ @"bookmark_remove_query_id", kQueryIdDeleteBookmark ],
        @"PinTweet" : @[ @"pin_query_id", kQueryIdPinTweet ],
        @"UnpinTweet" : @[ @"unpin_query_id", kQueryIdUnpinTweet ],
        @"Favoriters" : @[ @"favoriters_query_id", kQueryIdFavoriters ],
        @"Retweeters" : @[ @"retweeters_query_id", kQueryIdRetweeters ],
        @"ConnectTabTimeline" : @[ @"connect_query_id", kQueryIdConnectTabTimeline ],
    };
}
static NSDictionary *TECoreFeatures(NSDictionary *preferences) {
    id override = preferences[@"features"];
    if ([override isKindOfClass:NSString.class]) {
        id value = [NSJSONSerialization
            JSONObjectWithData:[override dataUsingEncoding:NSUTF8StringEncoding]
                       options:0
                         error:NULL];
        if ([value isKindOfClass:NSDictionary.class]) return value;
    }
    static NSDictionary *features;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        features = [NSJSONSerialization
            JSONObjectWithData:[kTEFullFeaturesJSON dataUsingEncoding:NSUTF8StringEncoding]
                       options:0
                         error:NULL];
    });
    return features;
}
static NSDictionary *TECoreFieldToggles(void) {
    return [NSJSONSerialization
        JSONObjectWithData:[kTEFullFieldTogglesJSON dataUsingEncoding:NSUTF8StringEncoding]
                   options:0
                     error:NULL];
}

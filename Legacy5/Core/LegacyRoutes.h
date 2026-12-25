#pragma once
// Recognizes the retired REST routes, like TEClassify in Tweak.xm.
#import <Foundation/Foundation.h>
typedef NS_ENUM(NSUInteger, TELegacyOperation) {
    TELegacyNone = 0,
    TELegacyLogin = 1,
    TELegacyPost = 2,
    TELegacyDelete = 3,
    TELegacyFavorite = 4,
    TELegacyUnfavorite = 5,
    TELegacyRetweet = 6,
    TELegacyUnretweet = 7,
    TELegacyShow = 8,
    TELegacyConversation = 9,
    TELegacyUser = 10,
    TELegacyUsers = 11,
    TELegacyViewer = 12,
    TELegacyUserTimeline = 14,
    TELegacyMedia = 15,
    TELegacyLikes = 16,
    TELegacySearch = 17,
    TELegacyBookmarks = 18,
    TELegacyBookmarkAdd = 19,
    TELegacyBookmarkRemove = 20,
    TELegacyPin = 21,
    TELegacyUnpin = 22,
    TELegacyHome = 23,
    TELegacyMentions = 24,
    TELegacyWebPassthrough = 25
};
static NSDictionary *TELegacyURLParameters(NSURL *url) {
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO]
             .queryItems)
        if (item.value) values[item.name] = item.value;
    return values;
}
static NSString *TELegacyPathIdentifier(NSString *path) {
    NSString *value = path.lastPathComponent;
    return [value hasSuffix:@".json"] ? [value substringToIndex:value.length - 5] : value;
}
static TELegacyOperation TELegacyClassify(NSURLRequest *request, NSString **identifier) {
    if (identifier) *identifier = nil;
    if (![request.URL.scheme.lowercaseString isEqual:@"https"]) return TELegacyNone;
    NSString *host = request.URL.host.lowercaseString;
    if (![@[ @"api.twitter.com", @"api.x.com", @"twitter.com", @"x.com", @"mobile.twitter.com" ]
            containsObject:host])
        return TELegacyNone;
    NSString *path = request.URL.path;
    if (!path.length) return TELegacyNone;
    NSDictionary *query = TELegacyURLParameters(request.URL);
    NSDictionary *exact = @{
        @"/auth/1/xauth_password.json" : @(TELegacyLogin),
        @"/statuses/update.json" : @(TELegacyPost),
        @"/favorites/create.json" : @(TELegacyFavorite),
        @"/favorites/destroy.json" : @(TELegacyUnfavorite),
        @"/bookmark/entries/add.json" : @(TELegacyBookmarkAdd),
        @"/bookmark/entries/remove.json" : @(TELegacyBookmarkRemove),
        @"/bookmark/destroy.json" : @(TELegacyBookmarkRemove),
        @"/account/pin_tweet.json" : @(TELegacyPin),
        @"/account/unpin_tweet.json" : @(TELegacyUnpin),
        @"/account/verify_credentials.json" : @(TELegacyViewer),
        @"/users/lookup.json" : @(TELegacyUsers),
        @"/timeline/bookmark.json" : @(TELegacyBookmarks),
        @"/statuses/home_timeline.json" : @(TELegacyHome),
        @"/timeline/home.json" : @(TELegacyHome),
        @"/timeline/home_latest.json" : @(TELegacyHome),
        @"/statuses/mentions_timeline.json" : @(TELegacyMentions),
        @"/search/adaptive.json" : @(TELegacySearch),
        @"/search/tweets.json" : @(TELegacySearch),
        @"/search/universal.json" : @(TELegacySearch)
    };
    for (NSString *suffix in exact)
        if ([path hasSuffix:suffix]) return [exact[suffix] unsignedIntegerValue];
    NSString *last = TELegacyPathIdentifier(path);
    if ([path containsString:@"/statuses/destroy"]) {
        if (identifier && ![last isEqual:@"destroy"]) *identifier = last;
        return TELegacyDelete;
    }
    NSArray *dynamic = @[
        @[ @"/statuses/unretweet/", @(TELegacyUnretweet) ],
        @[ @"/statuses/retweet/", @(TELegacyRetweet) ],
        @[ @"/timeline/conversation/", @(TELegacyConversation) ],
        @[ @"/timeline/profile/", @(TELegacyUserTimeline) ],
        @[ @"/timeline/media/", @(TELegacyMedia) ], @[ @"/timeline/favorites/", @(TELegacyLikes) ]
    ];
    for (NSArray *row in dynamic)
        if ([path containsString:row[0]]) {
            if (identifier) *identifier = last;
            return [row[1] unsignedIntegerValue];
        }
    if ([path hasSuffix:@"/conversation/show.json"]) {
        if (identifier) *identifier = query[@"id"];
        return TELegacyConversation;
    }
    if ([path hasSuffix:@"/favorites/list.json"]) {
        if (identifier) *identifier = query[@"user_id"] ?: query[@"screen_name"];
        return TELegacyLikes;
    }
    BOOL timeline =
        [path hasSuffix:@"/timeline/user.json"] || [path hasSuffix:@"/statuses/user_timeline.json"];
    if (timeline || [path hasSuffix:@"/users/show.json"]) {
        if (identifier) *identifier = query[@"user_id"] ?: query[@"id"] ?: query[@"screen_name"];
        return timeline ? TELegacyUserTimeline : TELegacyUser;
    }
    if ([path containsString:@"/statuses/show"]) {
        if (identifier) *identifier = [last isEqual:@"show"] ? query[@"id"] : last;
        return TELegacyShow;
    }
    return TELegacyNone;
}

#pragma once
// Maps a retired REST request onto a GraphQL operation, like TEBuildRewrite in Tweak.xm.
#import "LegacyRoutes.h"
#import "ValueChecks.h"
#import "GraphQLRequest.h"
static NSString *TECoreOAuthToken(NSString *authorization) {
    if (![authorization hasPrefix:@"OAuth "] || authorization.length > 16384) return nil;
    for (NSString *piece in
         [[authorization substringFromIndex:6] componentsSeparatedByString:@","]) {
        NSString *part =
            [piece stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([part hasPrefix:@"oauth_token=\""] && [part hasSuffix:@"\""] && part.length > 14)
            return [part substringWithRange:NSMakeRange(13, part.length - 14)]
                .stringByRemovingPercentEncoding;
    }
    return nil;
}
static NSString *TECoreAccount(NSURLRequest *request) {
    NSString *token = TECoreOAuthToken([request valueForHTTPHeaderField:@"Authorization"]),
             *suffix = @"-TEWEBSESSION";
    if (![token hasSuffix:suffix]) return nil;
    NSString *account = [token substringToIndex:token.length - suffix.length];
    return TECoreIdentifier(account) ? account : nil;
}
static BOOL TECoreTarget(NSURLRequest *request) {
    return [request.URL.scheme.lowercaseString isEqual:@"https"] && [@[
               @"twitter.com", @"api.twitter.com", @"x.com", @"api.x.com", @"caps.twitter.com",
               @"caps.x.com", @"upload.twitter.com", @"upload.x.com"
           ] containsObject:request.URL.host.lowercaseString];
}
static NSDictionary *TECoreParameters(NSURLRequest *request) {
    NSMutableDictionary *values = [TELegacyURLParameters(request.URL) mutableCopy];
    NSString *type = [request valueForHTTPHeaderField:@"Content-Type"];
    NSData *body = [NSURLProtocol propertyForKey:TECoreOriginalBodyKey inRequest:request]
                       ?: request.HTTPBody;
    NSURL *file = [NSURLProtocol propertyForKey:TECoreOriginalFileKey inRequest:request];
    if (!body && [file isKindOfClass:NSURL.class] && file.isFileURL &&
        (!type || [type hasPrefix:@"application/x-www-form-urlencoded"])) {
        NSNumber *size = nil;
        if ([file getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] &&
            size.unsignedLongLongValue <= 2097152)
            body = [NSData dataWithContentsOfURL:file];
    }
    if ([body isKindOfClass:NSData.class] && body.length && body.length <= 2097152 &&
        (!type || [type hasPrefix:@"application/x-www-form-urlencoded"])) {
        NSString *form = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
        for (NSString *piece in [form componentsSeparatedByString:@"&"]) {
            NSRange split = [piece rangeOfString:@"="];
            if (split.location == NSNotFound) continue;
            NSString *key = [[[piece substringToIndex:split.location]
                         stringByReplacingOccurrencesOfString:@"+"
                                                   withString:@" "]
                         stringByRemovingPercentEncoding],
                     *value = [[[piece substringFromIndex:split.location + 1]
                         stringByReplacingOccurrencesOfString:@"+"
                                                   withString:@" "]
                         stringByRemovingPercentEncoding];
            if (key && value) values[key] = value;
        }
    }
    return values;
}
static NSString *TECoreTimelineScreenName(NSURLRequest *source) {
    NSString *ident = nil;
    TELegacyOperation kind = TELegacyClassify(source, &ident);
    if (kind != TELegacyUserTimeline && kind != TELegacyMedia && kind != TELegacyLikes) return nil;
    NSDictionary *params = TECoreParameters(source);
    if (TECoreIdentifier(params[@"user_id"]) || TECoreIdentifier(params[@"id"]))
        return nil;
    NSString *name = params[@"screen_name"];
    if (![name isKindOfClass:NSString.class] || !name.length || name.length > 50 ||
        [name rangeOfCharacterFromSet:
                  [NSCharacterSet
                      characterSetWithCharactersInString:
                          @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"]
                      .invertedSet]
                .location != NSNotFound)
        return nil;
    return !ident || [ident isEqual:name] ? name : nil;
}
static BOOL TECoreCardURI(id value) {
    return [value isKindOfClass:NSString.class] && [value hasPrefix:@"card://"] &&
           TECoreIdentifier([value substringFromIndex:7]);
}
static BOOL TECoreTrue(id value) {
    return [value isKindOfClass:NSString.class]
               ? [@[ @"1", @"true" ] containsObject:[value lowercaseString]]
               : [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}
@interface TECorePlan : NSObject
@property (nonatomic, copy) NSString *operation, *identifier, *timeline;
@property (nonatomic, strong) NSURLRequest *source, *request;
@property (nonatomic, strong) NSDictionary *parameters;
@property (nonatomic, assign) TELegacyOperation kind;
@property (nonatomic, assign) BOOL asArray, mutation;
@end
@implementation TECorePlan
@end
static TECorePlan *TECoreBuildPlan(NSURLRequest *source, NSDictionary *preferences,
                                               NSDictionary *session) {
    if (!TECoreTarget(source)) return nil;
    NSString *ident = nil;
    TELegacyOperation kind = TELegacyClassify(source, &ident);
    if (kind == TELegacyLogin) return nil;
    NSDictionary *params = TECoreParameters(source);
    NSString *account = TECoreAccount(source);
    if (!session) return nil;
    TECorePlan *plan = [TECorePlan new];
    plan.source = source;
    plan.kind = kind;
    plan.identifier = ident ?: params[@"id"] ?: params[@"tweet_id"];
    plan.parameters = params;
    NSInteger requested = [params[@"count"] integerValue];
    NSInteger count = requested > 0 ? MIN(requested, 200) : 20;
    NSMutableDictionary *variables = [NSMutableDictionary new];
    NSString *operation = nil, *timeline = nil;
    BOOL write = NO;
    switch (kind) {
    case TELegacyPost: {
        operation = @"CreateTweet";
        write = YES;
        NSString *text = [params[@"status"] isKindOfClass:NSString.class] ? params[@"status"] : @"";
        if (text.length > 280) operation = @"CreateNoteTweet";
        variables[@"tweet_text"] = text;
        variables[@"dark_request"] = @NO;
        variables[@"semantic_annotation_ids"] = @[];
        NSMutableArray *media = [NSMutableArray new];
        for (NSString *mediaID in [params[@"media_ids"] componentsSeparatedByString:@","])
            if (TECoreIdentifier(mediaID))
                [media addObject:@{@"media_id" : mediaID, @"tagged_users" : @[]}];
        if (!text.length && !media.count && ![params[@"attachment_url"] length] &&
            !TECoreCardURI(params[@"card_uri"]))
            return nil;
        variables[@"media"] = @{
            @"media_entities" : media,
            @"possibly_sensitive" : @(TECoreTrue(params[@"possibly_sensitive"]))
        };
        NSString *parent = params[@"in_reply_to_status_id"];
        if (TECoreIdentifier(parent)) {
            NSArray *excluded =
                [params[@"exclude_reply_user_ids"] componentsSeparatedByString:@","] ?: @[];
            variables[@"reply"] =
                @{@"in_reply_to_tweet_id" : parent, @"exclude_reply_user_ids" : excluded};
        }
        NSString *card = params[@"card_uri"];
        if (TECoreCardURI(card)) variables[@"card_uri"] = card;
        NSString *attachment = params[@"attachment_url"];
        if ([attachment isKindOfClass:NSString.class] && attachment.length)
            variables[@"attachment_url"] = attachment;
        break;
    }
    case TELegacyDelete:
        operation = @"DeleteTweet";
        write = YES;
        variables[@"dark_request"] = @NO;
        break;
    case TELegacyFavorite:
        operation = @"FavoriteTweet";
        write = YES;
        break;
    case TELegacyUnfavorite:
        operation = @"UnfavoriteTweet";
        write = YES;
        break;
    case TELegacyRetweet:
        operation = @"CreateRetweet";
        write = YES;
        variables[@"dark_request"] = @NO;
        break;
    case TELegacyUnretweet:
        operation = @"DeleteRetweet";
        write = YES;
        variables[@"dark_request"] = @NO;
        break;
    case TELegacyBookmarkAdd:
        operation = @"CreateBookmark";
        write = YES;
        break;
    case TELegacyBookmarkRemove:
        operation = @"DeleteBookmark";
        write = YES;
        break;
    case TELegacyPin:
        operation = @"PinTweet";
        write = YES;
        break;
    case TELegacyUnpin:
        operation = @"UnpinTweet";
        write = YES;
        break;
    case TELegacyShow:
        operation = @"TweetResultByRestId";
        if (!TECoreIdentifier(plan.identifier)) return nil;
        variables[@"tweetId"] = plan.identifier;
        variables[@"withCommunity"] = @YES;
        variables[@"includePromotedContent"] = @NO;
        variables[@"withVoice"] = @YES;
        break;
    case TELegacyConversation:
        operation = @"TweetDetail";
        timeline = [@"Conversation-" stringByAppendingString:plan.identifier ?: @""];
        if (!TECoreIdentifier(plan.identifier)) return nil;
        variables[@"focalTweetId"] = plan.identifier;
        variables[@"rankingMode"] = @"Relevance";
        variables[@"with_rux_injections"] = @NO;
        variables[@"includePromotedContent"] = @NO;
        variables[@"withCommunity"] = @YES;
        variables[@"withQuickPromoteEligibilityTweetFields"] = @YES;
        variables[@"withBirdwatchNotes"] = @YES;
        variables[@"withVoice"] = @YES;
        break;
    case TELegacyUser: {
        NSString *uid = params[@"user_id"] ?: params[@"id"];
        if (TECoreIdentifier(uid)) {
            operation = @"UserByRestId";
            variables[@"userId"] = uid;
        } else {
            NSString *name = params[@"screen_name"];
            if (![name isKindOfClass:NSString.class] || !name.length) return nil;
            operation = @"UserByScreenName";
            variables[@"screen_name"] = name;
        }
        variables[@"withGrokTranslatedBio"] = @NO;
        break;
    }
    case TELegacyUsers: {
        NSString *ids = params[@"user_id"], *names = params[@"screen_name"];
        if (ids.length) {
            operation = @"UsersByRestIds";
            variables[@"userIds"] = [ids componentsSeparatedByString:@","];
        } else if (names.length) {
            operation = @"UsersByScreenNames";
            variables[@"screen_names"] = [names componentsSeparatedByString:@","];
        } else
            return nil;
        plan.asArray = YES;
        break;
    }
    case TELegacyViewer:
        operation = @"Viewer";
        variables[@"withCommunitiesMemberships"] = @NO;
        break;
    case TELegacyUserTimeline:
    case TELegacyMedia:
    case TELegacyLikes: {
        NSString *uid=params[@"user_id"]?:params[@"id"]?:((ident&&![ident isEqual:params[@"screen_name"]])?ident:nil)?:(!params[@"screen_name"]?account:nil);
        if (!TECoreIdentifier(uid)) return nil;
        plan.identifier = uid;
        operation = kind == TELegacyMedia                                ? @"UserMedia"
                    : kind == TELegacyLikes                              ? @"Likes"
                    : TECoreTrue(params[@"include_tweet_replies"]) ? @"UserRepliesTimeline"
                                                                         : @"UserTweets";
        variables[@"userId"] = uid;
        variables[@"count"] = @(count);
        variables[@"includePromotedContent"] = @NO;
        variables[@"withVoice"] = @YES;
        if (kind == TELegacyUserTimeline) {
            variables[@"withCommunity"] = @YES;
            if ([operation isEqual:@"UserTweets"])
                variables[@"withQuickPromoteEligibilityTweetFields"] = @YES;
        } else {
            variables[@"withClientEventToken"] = @NO;
            variables[@"withBirdwatchNotes"] = @NO;
        }
        timeline =
            [(kind == TELegacyUserTimeline ? @"Profile-" : [operation stringByAppendingString:@"-"])
                stringByAppendingString:uid];
        plan.asArray = [source.URL.path hasSuffix:@"/statuses/user_timeline.json"] ||
                       [source.URL.path hasSuffix:@"/favorites/list.json"] ||
                       [preferences[@"timeline_format"] isEqual:@"array"];
        break;
    }
    case TELegacySearch: {
        operation = @"SearchTimeline";
        NSString *query=params[@"q"]?:@"",*mode=[params[@"tweet_search_mode"]lowercaseString]?:[params[@"f"]lowercaseString]?:[params[@"result_type"]lowercaseString]?:@"top";
        NSString *product = @{
            @"live" : @"Latest",
            @"recent" : @"Latest",
            @"latest" : @"Latest",
            @"user" : @"People",
            @"users" : @"People",
            @"people" : @"People",
            @"image" : @"Photos",
            @"images" : @"Photos",
            @"photos" : @"Photos",
            @"video" : @"Videos",
            @"videos" : @"Videos"
        }[mode]
                                ?: @"Top";
        variables[@"rawQuery"] = query;
        variables[@"count"] = @(count);
        variables[@"querySource"] = params[@"query_source"] ?: @"typed_query";
        variables[@"product"] = product;
        variables[@"withGrokTranslatedBio"] = @YES;
        variables[@"withQuickPromoteEligibilityTweetFields"] = @NO;
        timeline = [@"Search-" stringByAppendingString:query];
        plan.asArray = [source.URL.path hasSuffix:@"/search/tweets.json"];
        break;
    }
    case TELegacyBookmarks:
        operation = @"Bookmarks";
        timeline = @"Bookmarks";
        variables[@"count"] = @(count);
        variables[@"includePromotedContent"] = @NO;
        break;
    case TELegacyHome:
        operation = [source.URL.path hasSuffix:@"/timeline/home.json"] ? @"HomeTimeline"
                                                                       : @"HomeLatestTimeline";
        timeline = @"Home";
        variables[@"count"] = @(count);
        variables[@"includePromotedContent"] = @NO;
        variables[@"latestControlAvailable"] = @YES;
        variables[@"requestContext"] = [params[@"cursor"] length] ? @"ptr" : @"launch";
        break;
    case TELegacyMentions:
        operation = @"NotificationsTimeline";
        timeline = @"Notifications";
        variables[@"count"] = @(count);
        variables[@"timeline_type"] = @"Mentions";
        break;
    default: {
        if (!account) return nil;
        NSMutableURLRequest *request = [source mutableCopy];
        NSURLComponents *url = [NSURLComponents componentsWithURL:source.URL
                                          resolvingAgainstBaseURL:NO];
        if ([@[ @"api.twitter.com", @"api.x.com" ] containsObject:url.host]) {
            url.host = @"x.com";
            if ([url.path hasPrefix:@"/1.1/"] || [url.path hasPrefix:@"/2/"] ||
                [url.path hasPrefix:@"/graphql/"])
                url.path = [@"/i/api" stringByAppendingString:url.path];
        } else if ([url.host isEqual:@"upload.twitter.com"])
            url.host = @"upload.x.com";
        else if ([url.host isEqual:@"caps.twitter.com"])
            url.host = @"caps.x.com";
        request.URL = url.URL;
        NSData *body = [NSURLProtocol propertyForKey:TECoreOriginalBodyKey inRequest:source];
        if ([body isKindOfClass:NSData.class]) {
            request.HTTPBodyStream = nil;
            request.HTTPBody = body;
        }
        if (!request.URL || !TECoreApplyWebSession(request, session)) return nil;
        plan.operation = @"WebPassthrough";
        plan.request = request;
        return plan;
    }
    }
    if (write && ![@[ @"POST", @"DELETE" ] containsObject:source.HTTPMethod]) return nil;
    if (write && kind != TELegacyPost) {
        if (!TECoreIdentifier(plan.identifier)) return nil;
        NSString *field = kind == TELegacyUnretweet ? @"source_tweet_id" : @"tweet_id";
        variables[field] = plan.identifier;
    }
    NSString *cursor = params[@"cursor"];
    if ([cursor isKindOfClass:NSString.class] && cursor.length) variables[@"cursor"] = cursor;
    plan.operation = operation;
    plan.timeline = timeline;
    plan.mutation = write;
    plan.request =
        TECoreGraphQLRequest(source, operation, variables, preferences, session, write);
    return plan.request ? plan : nil;
}

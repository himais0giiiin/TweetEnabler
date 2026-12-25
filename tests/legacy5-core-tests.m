#import <Foundation/Foundation.h>
static void Log(NSString *message) {
}
#import "OperationContracts.h"
#import "../Legacy5/Core/WebSessionInput.h"
#import "../Legacy5/Core/LegacyRoutes.h"
#import "../Legacy5/Core/WebSessionStore.h"
#import "../Legacy5/Core/GraphQLRequest.h"
#import "../Legacy5/Core/TimelineResponse.h"
#import "../Legacy5/Core/LegacyPlan.h"
#import "../Legacy5/Core/LegacyResponse.h"
#import <objc/message.h>
#include <stdio.h>
#include <stdlib.h>
void TE5InstallFoundationShims(void);
void TE5InstallSubscripting(SEL arrayGet, SEL arraySet, SEL dictionaryGet, SEL dictionarySet);
static unsigned checks, failures;
static void checkLine(BOOL condition, int line) {
    checks++;
    if (!condition) {
        failures++;
        fprintf(stderr, "FAIL line %d\n", line);
    }
}
#define check(...) checkLine((__VA_ARGS__), __LINE__)
static NSDictionary *normalizeFixture(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
int main() {
    @autoreleasepool {
        TE5InstallFoundationShims();
        NSString *valid = @"0123456789abcdef0123456789abcdef";
        check(TEWebSessionInput(nil) == nil);
        check(TEWebSessionInput(@42) == nil);
        check(TEWebSessionInput(@"") == nil);
        for (NSUInteger n = 0; n <= 65; n++) {
            NSString *s = [@"" stringByPaddingToLength:n withString:@"a" startingAtIndex:0];
            check(TEWebAuthTokenShape(s) == (n >= 32 && n <= 64));
        }
        check([TEWebSessionInput(valid)[@"auth_token"] isEqual:valid]);
        check([TEWebSessionInput([NSString stringWithFormat:@"  %@\n", valid])[@"auth_token"]
            isEqual:valid]);
        check([TEWebSessionInput(
            [NSString stringWithFormat:@"auth_token=%@; ct0=csrf-fixture", valid])[@"ct0"]
            isEqual:@"csrf-fixture"]);
        check([TEWebSessionInput([NSString stringWithFormat:@"auth_token=\"%@\",ct0='csrf-fixture'",
                                                            valid])[@"auth_token"] isEqual:valid]);
        check(!TEWebSessionInput(@"auth_token=wrong; ct0=fixture"));
        check(!TEWebAuthTokenShape([valid stringByAppendingString:@"g"]));
        check(TEWebSessionInput(valid)[@"ct0"] == nil);
        check(!TEWebCookieInputValue([@"not_auth_token=" stringByAppendingString:valid],
                                     @"auth_token"));
        check([TEWebCookieInputValue(@"ct0=; ct0=second", @"ct0") isEqual:@"second"]);

        NSArray *routes = @[
            @[ @"/auth/1/xauth_password.json", @(TELegacyLogin) ],
            @[ @"/1.1/statuses/update.json", @(TELegacyPost) ],
            @[ @"/1.1/favorites/create.json", @(TELegacyFavorite) ],
            @[ @"/1.1/favorites/destroy.json", @(TELegacyUnfavorite) ],
            @[ @"/1.1/bookmark/entries/add.json", @(TELegacyBookmarkAdd) ],
            @[ @"/1.1/bookmark/entries/remove.json", @(TELegacyBookmarkRemove) ],
            @[ @"/1.1/bookmark/destroy.json", @(TELegacyBookmarkRemove) ],
            @[ @"/1.1/account/pin_tweet.json", @(TELegacyPin) ],
            @[ @"/1.1/account/unpin_tweet.json", @(TELegacyUnpin) ],
            @[ @"/1.1/account/verify_credentials.json", @(TELegacyViewer) ],
            @[ @"/1.1/users/lookup.json", @(TELegacyUsers) ],
            @[ @"/1.1/timeline/bookmark.json", @(TELegacyBookmarks) ],
            @[ @"/1.1/statuses/home_timeline.json", @(TELegacyHome) ],
            @[ @"/1.1/timeline/home_latest.json", @(TELegacyHome) ],
            @[ @"/1.1/timeline/home.json", @(TELegacyHome) ],
            @[ @"/1.1/statuses/mentions_timeline.json", @(TELegacyMentions) ],
            @[ @"/1.1/search/adaptive.json", @(TELegacySearch) ],
            @[ @"/1.1/search/tweets.json", @(TELegacySearch) ],
            @[ @"/1.1/search/universal.json", @(TELegacySearch) ],
            @[ @"/1.1/statuses/destroy/123.json", @(TELegacyDelete) ],
            @[ @"/1.1/statuses/unretweet/123.json", @(TELegacyUnretweet) ],
            @[ @"/1.1/statuses/retweet/123.json", @(TELegacyRetweet) ],
            @[ @"/1.1/timeline/conversation/123.json", @(TELegacyConversation) ],
            @[ @"/1.1/conversation/show.json?id=123", @(TELegacyConversation) ],
            @[ @"/1.1/timeline/profile/123.json", @(TELegacyUserTimeline) ],
            @[ @"/1.1/timeline/media/123.json", @(TELegacyMedia) ],
            @[ @"/1.1/timeline/favorites/123.json", @(TELegacyLikes) ],
            @[ @"/1.1/favorites/list.json?user_id=123", @(TELegacyLikes) ],
            @[ @"/1.1/users/show.json?user_id=123", @(TELegacyUser) ],
            @[ @"/1.1/timeline/user.json?user_id=123", @(TELegacyUserTimeline) ],
            @[ @"/1.1/statuses/user_timeline.json?user_id=123", @(TELegacyUserTimeline) ],
            @[ @"/1.1/statuses/show/123.json", @(TELegacyShow) ],
            @[ @"/1.1/statuses/show.json?id=123", @(TELegacyShow) ]
        ];
        for (NSArray *row in routes) {
            NSString *ident = nil;
            NSURLRequest *request = [NSURLRequest
                requestWithURL:[NSURL URLWithString:[@"https://api.twitter.com"
                                                        stringByAppendingString:row[0]]]];
            check(TELegacyClassify(request, &ident) == [row[1] unsignedIntegerValue]);
            if ([row[0] containsString:@"123"]) check([ident isEqual:@"123"]);
        }
        for (NSString *url in @[
                 @"https://unrelated.example/1.1/statuses/update.json",
                 @"https://api.twitter.com.evil.example/1.1/statuses/update.json",
                 @"http://api.twitter.com/1.1/statuses/update.json",
                 @"https://api.twitter.com/1.1/unknown.json"
             ]) {
            NSString *ident = @"old";
            check(TELegacyClassify([NSURLRequest requestWithURL:[NSURL URLWithString:url]],
                                   &ident) == TELegacyNone);
            check(!ident);
        }

        NSDictionary *session = @{@"auth_token" : valid, @"ct0" : @"csrf-fixture-value"};
        NSData *sessionData = [NSJSONSerialization dataWithJSONObject:session options:0 error:NULL];
        check([TEWebSessionKeychainQuery(@"account-fixture")[(__bridge id)kSecAttrAccount]
            isEqual:@"account-fixture"]);
        check([TEWebSessionKeychainQuery(nil)[(__bridge id)kSecAttrAccount] isEqual:@"default"]);
        check(TECoreOperations().count == 31);
        check(TECoreFeatures(@{}).count == 50);
        check([TECoreFeatures(@{@"features" : @"{\"fixture\":true}"})[@"fixture"] boolValue]);
        check(TECoreFeatures(@{@"features" : @"broken"}).count == 50);
        NSMutableURLRequest *original = [NSMutableURLRequest
             requestWithURL:[NSURL
                                URLWithString:@"https://api.twitter.com/1.1/statuses/update.json"]
                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
            timeoutInterval:17];
        original.HTTPMethod = @"POST";
        original.HTTPBody = [@"status=original" dataUsingEncoding:NSUTF8StringEncoding];
        for (NSString *operation in TECoreOperations()) {
            NSDictionary *variables = @{@"rawQuery" : @"C++ & 日本語", @"count" : @20};
            NSMutableURLRequest *read =
                TECoreGraphQLRequest(original, operation, variables, @{}, session, NO);
            check(read && [read.HTTPMethod isEqual:@"GET"] && read.HTTPBody == nil);
            check(read.timeoutInterval == 17 && read.cachePolicy == original.cachePolicy);
            check([read.URL.host isEqual:@"x.com"] &&
                  [read.URL.path.lastPathComponent isEqual:operation]);
            check([read.URL.absoluteString containsString:@"%2B%2B"]);
            check([[read valueForHTTPHeaderField:@"x-csrf-token"] isEqual:session[@"ct0"]]);
            NSDictionary *decoded = TELegacyURLParameters(read.URL);
            check([[NSJSONSerialization
                JSONObjectWithData:[decoded[@"variables"] dataUsingEncoding:NSUTF8StringEncoding]
                           options:0
                             error:NULL] isEqual:variables]);
            NSMutableURLRequest *write =
                TECoreGraphQLRequest(original, operation, variables, @{}, session, YES);
            NSDictionary *body = [NSJSONSerialization JSONObjectWithData:write.HTTPBody
                                                                 options:0
                                                                   error:NULL];
            check([write.HTTPMethod isEqual:@"POST"] && [body[@"variables"] isEqual:variables]);
            check([body[@"queryId"] isEqual:TECoreOperations()[operation][1]]);
        }
        check([original.HTTPBody
            isEqual:[@"status=original" dataUsingEncoding:NSUTF8StringEncoding]]);
        check(!TECoreGraphQLRequest(original, @"Unknown", @{}, @{}, session, NO));
        check(!TECoreGraphQLRequest(original, @"Viewer", @{}, @{@"viewer_query_id" : @"../../bad"},
                                    session, NO));
        check(!TECoreGraphQLRequest(original, @"Viewer", @{}, @{},
                                    @{@"auth_token" : valid, @"ct0" : @"bad;header"}, NO));
        check(TECoreGraphQLRequest(original, @"Viewer", @{}, @{}, @{@"auth_token" : valid}, NO) !=
              nil);

        NSDictionary *author = @{@"id_str" : @"22", @"id" : @22, @"screen_name" : @"fixture"};
        NSDictionary *child = @{@"id_str" : @"33", @"full_text" : @"quote", @"user" : author};
        NSDictionary *tweet = @{
            @"id_str" : @"44",
            @"full_text" : @"root",
            @"user" : author,
            @"quoted_status" : child
        };
        NSDictionary *entry = @{
            @"entryId" : @"tweet-44",
            @"sortIndex" : @"9223372036854775800",
            @"content" : @{@"itemContent" : @{@"tweet_results" : @{@"result" : tweet}}}
        };
        NSDictionary *bottom = @{
            @"entryId" : @"cursor-bottom-fixture",
            @"sortIndex" : @"9223372036854775700",
            @"content" : @{
                @"entryType" : @"TimelineTimelineCursor",
                @"cursorType" : @"Bottom",
                @"value" : @"fixture-next-cursor"
            }
        };
        TECoreTimeline *timeline = [TECoreTimeline new];
        timeline.tweetNormalizer = normalizeFixture;
        timeline.userNormalizer = normalizeFixture;
        NSDictionary *converted = [timeline convert:@[
            @{@"entries" : @[ entry, entry, bottom ]}
        ]
                                           timeline:@"Bookmarks"
                                            asArray:NO
                                       conversation:NO];
        check([converted[@"timeline"][@"id"] isEqual:@"Bookmarks"]);
        check(timeline.entries.count == 2 && timeline.tweets.count == 2 &&
              timeline.users.count == 1);
        check([timeline.entries[0][@"sortIndex"] isEqual:entry[@"sortIndex"]]);
        check([timeline.entries[1][@"content"][@"operation"][@"cursor"][@"value"]
            isEqual:@"fixture-next-cursor"]);
        check(![timeline.entries[1][@"content"][@"operation"][@"cursor"][@"stopOnEmptyResponse"]
            boolValue]);
        check(timeline.tweets[@"44"][@"user"] == nil &&
              [timeline.tweets[@"44"][@"user_id_str"] isEqual:@"22"]);
        check([timeline.tweets[@"44"][@"quoted_status_id_str"] isEqual:@"33"] &&
              timeline.tweets[@"44"][@"quoted_status"] == nil);
        check([NSJSONSerialization isValidJSONObject:converted]);
        check([tweet[@"user"] isEqual:author] && tweet[@"quoted_status"] == child);
        TECoreTimeline *list = [TECoreTimeline new];
        list.tweetNormalizer = normalizeFixture;
        list.userNormalizer = normalizeFixture;
        check([[list convert:@[
                  @{@"entries" : @[ entry, entry ]}
              ]
                      timeline:@"fixture"
                       asArray:YES
                  conversation:NO] count] == 1);
        TECoreTimeline *thread = [TECoreTimeline new];
        thread.tweetNormalizer = normalizeFixture;
        thread.userNormalizer = normalizeFixture;
        NSDictionary *module = @{
            @"entryId" : @"conversationthread-fixture",
            @"sortIndex" : @"999",
            @"content" : @{
                @"items" : @[ @{
                    @"entryId" : @"child-44",
                    @"item" : @{@"itemContent" : entry[@"content"][@"itemContent"]}
                } ]
            }
        };
        [thread convert:@[
            @{@"entries" : @[ module ]}
        ]
                timeline:@"Conversation-44"
                 asArray:NO
            conversation:YES];
        check(thread.entries.count == 1);
        check([thread.entries[0][@"content"][@"item"][@"content"][@"conversationThread"]
                             [@"conversationComponents"] count] == 1);
        TECoreTimeline *invalid = [TECoreTimeline new];
        invalid.tweetNormalizer = normalizeFixture;
        check([invalid convert:(id)NSNull.null timeline:nil asArray:NO conversation:NO] == nil);
        [invalid convert:@[
            @{@"entries" : @[ NSNull.null, @{},
                              @{@"entryId" : @"tombstone",
                                @"content" : @{}} ]}
        ]
                timeline:nil
                 asArray:NO
            conversation:NO];
        check(invalid.entries.count == 0);

        NSMutableURLRequest *legacy = [NSMutableURLRequest
            requestWithURL:[NSURL
                               URLWithString:@"https://api.twitter.com/1.1/statuses/update.json"]];
        legacy.HTTPMethod = @"POST";
        legacy.HTTPBody = [@"status=C%2B%2B+%26+test&media_ids=33,34&in_reply_to_status_id=55"
            dataUsingEncoding:NSUTF8StringEncoding];
        [legacy setValue:@"OAuth oauth_token=\"22-TEWEBSESSION\""
            forHTTPHeaderField:@"Authorization"];
        check([TECoreAccount(legacy) isEqual:@"22"]);
        TECorePlan *post = TECoreBuildPlan(legacy, @{}, session);
        check([post.operation isEqual:@"CreateTweet"] && post.mutation);
        NSDictionary *postJSON = [NSJSONSerialization JSONObjectWithData:post.request.HTTPBody
                                                                 options:0
                                                                   error:NULL];
        check([postJSON[@"variables"][@"tweet_text"] isEqual:@"C++ & test"]);
        check([postJSON[@"variables"][@"media"][@"media_entities"] count] == 2);
        check([postJSON[@"variables"][@"reply"][@"in_reply_to_tweet_id"] isEqual:@"55"]);
        for (NSArray *row in routes) {
            if ([row[1] unsignedIntegerValue] == TELegacyLogin) continue;
            NSMutableURLRequest *r = [legacy mutableCopy];
            r.URL =
                [NSURL URLWithString:[@"https://api.twitter.com" stringByAppendingString:row[0]]];
            r.HTTPBody = nil;
            TELegacyOperation op = [row[1] unsignedIntegerValue];
            BOOL mutation = op == TELegacyPost || op == TELegacyDelete || op == TELegacyFavorite ||
                            op == TELegacyUnfavorite || op == TELegacyRetweet ||
                            op == TELegacyUnretweet || op == TELegacyBookmarkAdd ||
                            op == TELegacyBookmarkRemove || op == TELegacyPin ||
                            op == TELegacyUnpin;
            r.HTTPMethod = mutation ? @"POST" : @"GET";
            if (mutation)
                r.HTTPBody = [@"status=fixture&id=123" dataUsingEncoding:NSUTF8StringEncoding];
            if (op == TELegacyUsers)
                r.URL = [NSURL
                    URLWithString:@"https://api.twitter.com/1.1/users/lookup.json?user_id=123"];
            TECorePlan *plan = TECoreBuildPlan(r, @{}, session);
            check(plan && plan.mutation == mutation && [plan.request.URL.host isEqual:@"x.com"]);
        }
        NSMutableURLRequest *badMethod = [legacy mutableCopy];
        badMethod.HTTPMethod = @"GET";
        check(!TECoreBuildPlan(badMethod, @{}, session));
        NSMutableURLRequest *other = [legacy mutableCopy];
        other.URL = [NSURL URLWithString:@"https://unrelated.example/1.1/statuses/update.json"];
        check(!TECoreBuildPlan(other, @{}, session));
        NSMutableURLRequest *rest = [legacy mutableCopy];
        rest.URL = [NSURL URLWithString:@"https://api.twitter.com/1.1/account/settings.json"];
        rest.HTTPMethod = @"GET";
        rest.HTTPBody = nil;
        TECorePlan *pass = TECoreBuildPlan(rest, @{}, session);
        check([pass.operation isEqual:@"WebPassthrough"] &&
              [pass.request.URL.path isEqual:@"/i/api/1.1/account/settings.json"]);
        check(pass.request.HTTPBody == nil);

        // NSURLSession may expose a body stream to NSURLProtocol: retain the factory body per request.
        NSMutableURLRequest *streamed = [legacy mutableCopy];
        NSData *savedBody = streamed.HTTPBody;
        streamed.HTTPBody = nil;
        streamed.HTTPBodyStream = [NSInputStream inputStreamWithData:savedBody];
        [NSURLProtocol setProperty:savedBody forKey:TECoreOriginalBodyKey inRequest:streamed];
        [NSURLProtocol setProperty:[NSURL fileURLWithPath:@"/tmp/unused-form-fixture"]
                            forKey:TECoreOriginalFileKey
                         inRequest:streamed];
        TECorePlan *streamPlan = TECoreBuildPlan(streamed, @{}, session);
        check(streamPlan != nil);
        NSDictionary *streamJSON =
            [NSJSONSerialization JSONObjectWithData:streamPlan.request.HTTPBody
                                            options:0
                                              error:NULL];
        check([streamJSON[@"variables"] isEqual:postJSON[@"variables"]]);
        check([NSURLProtocol propertyForKey:TECoreOriginalBodyKey
                                  inRequest:streamPlan.request] == nil);
        check([NSURLProtocol propertyForKey:TECoreOriginalFileKey
                                  inRequest:streamPlan.request] == nil);
        NSMutableURLRequest *emptyPost = [legacy mutableCopy];
        emptyPost.HTTPBody = nil;
        check(TECoreBuildPlan(emptyPost, @{}, session) == nil);
        NSMutableURLRequest *fileUpload = [rest mutableCopy];
        fileUpload.URL = [NSURL URLWithString:@"https://upload.twitter.com/1.1/media/upload.json"];
        fileUpload.HTTPMethod = @"POST";
        [fileUpload setValue:@"multipart/form-data; boundary=fixture"
            forHTTPHeaderField:@"Content-Type"];
        NSURL *fixtureFile = [NSURL fileURLWithPath:@"/tmp/unused-upload-fixture"];
        fileUpload = (id)TECoreMarkFile(fileUpload, fixtureFile);
        TECorePlan *uploadPlan = TECoreBuildPlan(fileUpload, @{}, session);
        check([uploadPlan.operation isEqual:@"WebPassthrough"]);
        check([[NSURLProtocol propertyForKey:TECoreOriginalFileKey
                                   inRequest:uploadPlan.request] isEqual:fixtureFile]);
        check([uploadPlan.request.URL.host isEqual:@"upload.x.com"]);
        NSMutableURLRequest *bodyPass = [rest mutableCopy];
        bodyPass.HTTPMethod = @"POST";
        [NSURLProtocol setProperty:savedBody forKey:TECoreOriginalBodyKey inRequest:bodyPass];
        TECorePlan *bodyPassPlan = TECoreBuildPlan(bodyPass, @{}, session);
        check([bodyPassPlan.request.HTTPBody isEqual:savedBody]);
        NSArray *timelineShapes = @[
            @[ @"HomeTimeline", @"home.home_timeline_urt.instructions" ],
            @[ @"HomeLatestTimeline", @"home.home_timeline_urt.instructions" ],
            @[ @"Bookmarks", @"bookmark_timeline_v2.timeline.instructions" ],
            @[ @"SearchTimeline", @"search_by_raw_query.search_timeline.timeline.instructions" ],
            @[ @"TweetDetail", @"threaded_conversation_with_injections_v2.instructions" ],
            @[ @"UserTweets", @"user.result.timeline_v2.timeline.instructions" ],
            @[ @"UserMedia", @"user.result.timeline_v2.timeline.instructions" ],
            @[ @"Likes", @"user.result.timeline_v2.timeline.instructions" ],
            @[
                @"NotificationsTimeline",
                @"viewer_v2.user_results.result.notification_timeline.timeline.instructions"
            ]
        ];
        for (NSArray *row in timelineShapes) {
            id value = @[ @{@"entries" : @[ entry, bottom ]} ];
            for (NSString *key in
                 [[row[1] componentsSeparatedByString:@"."] reverseObjectEnumerator])
                value = @{key : value};
            TECorePlan *plan = [TECorePlan new];
            plan.operation = row[0];
            plan.timeline = @"Fixture";
            id result =
                TECoreLegacyResponse(@{@"data" : value}, plan, normalizeFixture, normalizeFixture);
            check([result[@"timeline"][@"instructions"][0][@"addEntries"][@"entries"] count] == 2);
        }
        TECorePlan *mutation = [TECorePlan new];
        mutation.operation = @"FavoriteTweet";
        mutation.identifier = @"44";
        check([TECoreLegacyResponse(
            @{@"data" : @{@"favorite_tweet" : @"Done"}}, mutation, normalizeFixture,
            normalizeFixture)[@"favorited"] boolValue]);
        check(!TECoreLegacyResponse(
            @{@"data" : @{@"favorite_tweet" : @"Failed"}}, mutation, normalizeFixture,
            normalizeFixture));
        check(!TECoreLegacyResponse(
            @{@"data" : @{@"favorite_tweet" : NSNull.null}}, mutation, normalizeFixture,
            normalizeFixture));
        NSDictionary *apiError = @{@"errors" : @[ @{@"code" : @32, @"message" : @"fixture"} ]};
        check(TECoreLegacyResponse(apiError, mutation, normalizeFixture, normalizeFixture) ==
              apiError);
        mutation.operation = @"CreateBookmark";
        check([TECoreLegacyResponse(
            @{@"data" : @{@"tweet_bookmark_put" : @"Done"}}, mutation, normalizeFixture,
            normalizeFixture)[@"response"] isEqual:@"ok"]);
        check(!TECoreLegacyResponse(
            @{@"data" : @{}}, mutation, normalizeFixture, normalizeFixture));
        mutation.operation = @"Viewer";
        check([TECoreLegacyResponse(
            @{@"data" : @{@"viewer" : @{@"user_results" : @{@"result" : author}}}}, mutation,
            normalizeFixture, normalizeFixture) isEqual:author]);
        mutation.operation = @"TweetResultByRestId";
        check([TECoreLegacyResponse(
            @{@"data" : @{@"tweetResult" : @{@"result" : tweet}}}, mutation, normalizeFixture,
            normalizeFixture) isEqual:tweet]);

        TECoreTimeline *related = [TECoreTimeline new];
        related.tweetNormalizer = normalizeFixture;
        related.userNormalizer = normalizeFixture;
        NSDictionary *second =
            @{@"id_str" : @"77", @"full_text" : @"independent", @"user" : author};
        NSDictionary *recommendations = @{
            @"entryId" : @"tweetdetailrelatedtweets-fixture",
            @"sortIndex" : @"999",
            @"content" : @{
                @"displayType" : @"Vertical",
                @"items" : @[
                    @{
                        @"entryId" : @"related-44",
                        @"item" : @{@"itemContent" : entry[@"content"][@"itemContent"]}
                    },
                    @{
                        @"entryId" : @"related-77",
                        @"item" : @{@"itemContent" : @{@"tweet_results" : @{@"result" : second}}}
                    }
                ]
            }
        };
        [related convert:@[
            @{@"entries" : @[ recommendations ]}
        ]
                timeline:@"Conversation-44"
                 asArray:NO
            conversation:YES];
        check(related.entries.count == 0 && related.tweets.count == 0 && related.users.count == 0);
        check(related.relatedModules == 1 && related.independentRows == 0);

        TECoreTimeline *relatedConversation = [TECoreTimeline new];
        relatedConversation.tweetNormalizer = normalizeFixture;
        relatedConversation.userNormalizer = normalizeFixture;
        NSMutableDictionary *relatedContainer = [recommendations[@"content"] mutableCopy];
        relatedContainer[@"displayType"] = @"VerticalConversation";
        NSMutableDictionary *relatedEntry = [recommendations mutableCopy];
        relatedEntry[@"content"] = relatedContainer;
        [relatedConversation convert:@[
            @{@"entries" : @[ relatedEntry ]}
        ]
                            timeline:@"Conversation-44"
                             asArray:NO
                        conversation:YES];
        check(relatedConversation.entries.count == 0);
        TECoreTimeline *continuation = [TECoreTimeline new];
        continuation.tweetNormalizer = normalizeFixture;
        continuation.userNormalizer = normalizeFixture;
        NSDictionary *more = @{
            @"type" : @"TimelineAddToModule",
            @"moduleEntryId" : @"conversationthread-next",
            @"moduleItems" : module[@"content"][@"items"]
        };
        [continuation convert:@[ more ] timeline:@"Conversation-44" asArray:NO conversation:YES];
        check(continuation.entries.count == 1);
        check([continuation.entries[0][@"content"][@"item"][@"content"][@"conversationThread"]
                                   [@"conversationComponents"] count] == 1);
        check(continuation.tweets.count == 2);
        TECoreTimeline *relatedMore = [TECoreTimeline new];
        relatedMore.tweetNormalizer = normalizeFixture;
        relatedMore.userNormalizer = normalizeFixture;
        NSMutableDictionary *moreRelated = [more mutableCopy];
        moreRelated[@"moduleEntryId"] = @"tweetdetailrelatedtweets-next";
        moreRelated[@"moduleItems"] = recommendations[@"content"][@"items"];
        [relatedMore convert:@[ moreRelated ]
                    timeline:@"Conversation-44"
                     asArray:NO
                conversation:YES];
        check(relatedMore.entries.count == 0 && relatedMore.tweets.count == 0);
        TECoreTimeline *mergedThread = [TECoreTimeline new];
        mergedThread.tweetNormalizer = normalizeFixture;
        mergedThread.userNormalizer = normalizeFixture;
        NSDictionary *nextItem = @{
            @"entryId" : @"next-77",
            @"item" : @{@"itemContent" : @{@"tweet_results" : @{@"result" : second}}}
        };
        NSDictionary *nextInstruction = @{
            @"type" : @"TimelineAddToModule",
            @"moduleEntryId" : module[@"entryId"],
            @"moduleItems" : @[ nextItem, nextItem ]
        };
        [mergedThread convert:@[ @{@"entries" : @[ module ]}, nextInstruction ]
                     timeline:@"Conversation-44"
                      asArray:NO
                 conversation:YES];
        check(mergedThread.entries.count == 1);
        check([mergedThread.entries[0][@"content"][@"item"][@"content"][@"conversationThread"]
                                   [@"conversationComponents"] count] == 2);
        check([mergedThread.entries[0][@"sortIndex"] isEqual:@"999"]);
        NSMutableURLRequest *named = [rest mutableCopy];
        named.URL = [NSURL
            URLWithString:
                @"https://api.twitter.com/1.1/statuses/user_timeline.json?screen_name=fixture"];
        check([TECoreTimelineScreenName(named) isEqual:@"fixture"]);
        check(TECoreBuildPlan(named, @{}, session) == nil);
        named.URL =
            [NSURL URLWithString:
                       @"https://api.twitter.com/1.1/statuses/user_timeline.json?screen_name=123"];
        check([TECoreTimelineScreenName(named) isEqual:@"123"]);
        check(TECoreBuildPlan(named, @{}, session) == nil);
        named.URL = [NSURL
            URLWithString:
                @"https://api.twitter.com/1.1/statuses/user_timeline.json?user_id=33&screen_name=fixture"];
        check(TECoreTimelineScreenName(named) == nil);
        check([TECoreBuildPlan(named, @{}, session).identifier isEqual:@"33"]);
        NSMutableURLRequest *pollPost = [legacy mutableCopy];
        pollPost.HTTPBody =
            [@"status=&card_uri=card%3A%2F%2F333" dataUsingEncoding:NSUTF8StringEncoding];
        TECorePlan *pollPlan = TECoreBuildPlan(pollPost, @{}, session);
        NSDictionary *pollBody = [NSJSONSerialization JSONObjectWithData:pollPlan.request.HTTPBody
                                                                 options:0
                                                                   error:NULL];
        check([pollBody[@"variables"][@"card_uri"] isEqual:@"card://333"]);
        pollPost.HTTPBody = [@"status=&card_uri=invalid" dataUsingEncoding:NSUTF8StringEncoding];
        check(!TECoreBuildPlan(pollPost, @{}, session));
        check([NSURLProtocol propertyForKey:TECoreOriginalBodyKey inRequest:post.request] == nil);
        check([NSURLProtocol propertyForKey:TECoreOriginalFileKey inRequest:post.request] == nil);
        // Verified against upstream 0x21968 cases 0xe, 0xf and 0x10.
        check([TECoreOperations()[@"UserTweets"][1] isEqual:@"D6z-FJI2pKuwEeYYxVIGbg"]);
        check([TECoreOperations()[@"UserTweetsAndReplies"][1] isEqual:@"FmuxExUC21Xn_C2NwtX5sQ"]);
        check([TECoreOperations()[@"UserRepliesTimeline"][1] isEqual:@"fpl-c0_APDI3nZ1CeeBMbg"]);
        for (NSNumber *replies in @[ @NO, @YES ]) {
            NSMutableURLRequest *profile = [rest mutableCopy];
            profile.URL = [NSURL
                URLWithString:
                    [@"https://api.twitter.com/2/timeline/profile/33.json?include_tweet_replies="
                        stringByAppendingString:replies.boolValue ? @"true" : @"false"]];
            TECorePlan *profilePlan = TECoreBuildPlan(profile, @{}, session);
            NSDictionary *vars = TELegacyURLParameters(profilePlan.request.URL);
            NSDictionary *decoded = [NSJSONSerialization
                JSONObjectWithData:[vars[@"variables"] dataUsingEncoding:NSUTF8StringEncoding]
                           options:0
                             error:NULL];
            check([decoded[@"withCommunity"] boolValue]);
            check([profilePlan.request.URL.path
                containsString:replies.boolValue ? @"fpl-c0_APDI3nZ1CeeBMbg/UserRepliesTimeline"
                                                 : @"D6z-FJI2pKuwEeYYxVIGbg/UserTweets"]);
            if (!replies.boolValue)
                check([decoded[@"withQuickPromoteEligibilityTweetFields"] boolValue]);
        }

        mutation.operation = @"FavoriteTweet";
        for (id invalidAck in @[ @NO, @1, @{}, @[], @"Failed", NSNull.null ])
            check(!TECoreLegacyResponse(
                @{@"data" : @{@"favorite_tweet" : invalidAck}}, mutation, normalizeFixture,
                normalizeFixture));
        for (NSString *cursor in @[ @"", @"fixture-next" ]) {
            NSMutableURLRequest *home = [legacy mutableCopy];
            home.HTTPMethod = @"GET";
            home.HTTPBody = nil;
            home.URL = [NSURL
                URLWithString:[@"https://api.twitter.com/1.1/timeline/home_latest.json?cursor="
                                  stringByAppendingString:cursor]];
            TECorePlan *plan = TECoreBuildPlan(home, @{}, session);
            NSDictionary *query = TELegacyURLParameters(plan.request.URL);
            NSDictionary *vars = [NSJSONSerialization
                JSONObjectWithData:[query[@"variables"] dataUsingEncoding:NSUTF8StringEncoding]
                           options:0
                             error:NULL];
            check([vars[@"requestContext"] isEqual:cursor.length ? @"ptr" : @"launch"]);
        }
        NSMutableURLRequest *unretweet = [legacy mutableCopy];
        unretweet.URL =
            [NSURL URLWithString:@"https://api.twitter.com/1.1/statuses/unretweet/44.json"];
        TECorePlan *undoPlan = TECoreBuildPlan(unretweet, @{}, session);
        NSDictionary *undoBody = [NSJSONSerialization JSONObjectWithData:undoPlan.request.HTTPBody
                                                                 options:0
                                                                   error:NULL];
        check([undoBody[@"variables"][@"dark_request"] isEqual:@NO]);
        check([undoBody[@"variables"][@"source_tweet_id"] isEqual:@"44"]);
        NSDictionary *showOptions = @{
            @"show_features" : @"{\"fixture_show_feature\":true}",
            @"features" : @"{\"fixture_common_feature\":true}"
        };
        NSURLRequest *showRequest = TECoreGraphQLRequest(
            legacy, @"TweetResultByRestId", @{@"tweetId" : @"44"}, showOptions, session, NO);
        NSDictionary *showQuery = TELegacyURLParameters(showRequest.URL);
        NSDictionary *showFeatures = [NSJSONSerialization
            JSONObjectWithData:[showQuery[@"features"] dataUsingEncoding:NSUTF8StringEncoding]
                       options:0
                         error:NULL];
        check([showFeatures[@"fixture_show_feature"] boolValue]);
        check(!showFeatures[@"fixture_common_feature"]);

        TECoreTimeline *emptyRelated = [TECoreTimeline new];
        emptyRelated.tweetNormalizer = normalizeFixture;
        [emptyRelated convert:@[ @{
                          @"entries" : @[ @{
                              @"entryId" : @"tweetdetailrelatedtweets-empty",
                              @"content" : @{@"items" : @[]}
                          } ]
                      } ]
                     timeline:@"Conversation-44"
                      asArray:NO
                 conversation:YES];
        check(emptyRelated.entries.count == 0);
        check([NSJSONSerialization isValidJSONObject:related.entries]);

        mutation.operation = @"UsersByRestIds";
        NSArray *lookup = TECoreLegacyResponse(
            @{@"data" : @{@"users" : @[ @{@"result" : author}, author, NSNull.null ]}}, mutation,
            normalizeFixture, normalizeFixture);
        check(lookup.count == 2);
        check([lookup[0][@"id_str"] isEqual:@"22"]);
        check(!TECoreLegacyResponse(
            @{@"data" : @{@"users" : @{}}}, mutation, normalizeFixture, normalizeFixture));
        TECoreTimeline *mixed = [TECoreTimeline new];
        mixed.tweetNormalizer = normalizeFixture;
        mixed.userNormalizer = normalizeFixture;
        NSDictionary *threadCursor = @{
            @"entryId" : @"thread-more",
            @"item" : @{
                @"itemContent" : @{
                    @"itemType" : @"TimelineTimelineCursor",
                    @"cursorType" : @"ShowMore",
                    @"value" : @"fixture-thread-cursor"
                }
            }
        };
        NSDictionary *replyModule = @{
            @"entryId" : @"conversationthread-real",
            @"sortIndex" : @"998",
            @"content" : @{@"items" : @[ nextItem, threadCursor ]}
        };
        [mixed convert:@[
            @{@"entries" : @[ recommendations, entry, replyModule, bottom ]}
        ]
                timeline:@"Conversation-44"
                 asArray:NO
            conversation:YES];
        check(mixed.entries.count == 3 && mixed.relatedModules == 1);
        check([mixed.entries[1][@"content"][@"item"][@"content"][@"conversationThread"]
                            [@"conversationComponents"] count] == 1);
        check([mixed.entries[1][@"content"][@"item"][@"content"][@"conversationThread"]
                            [@"showMoreCursor"][@"value"] isEqual:@"fixture-thread-cursor"]);
        for (NSString *prefix in
             @[ @"tweetdetailrelatedtweets-", @"tweetdetail-related-tweets-", @"relatedtweets-" ]) {
            TECoreTimeline *hidden = [TECoreTimeline new];
            hidden.tweetNormalizer = normalizeFixture;
            NSMutableDictionary *filtered = [entry mutableCopy];
            filtered[@"entryId"] = [prefix stringByAppendingString:@"fixture"];
            [hidden convert:@[
                @{@"entries" : @[ filtered ]}
            ]
                    timeline:@"Conversation-44"
                     asArray:NO
                conversation:YES];
            check(hidden.entries.count == 0 && hidden.tweets.count == 0);
        }

        check(TECoreContractFixtures().count == TECoreOperations().count);
        for (NSArray *contract in TECoreContractFixtures()) {
            check([TECoreOperations()[contract[0]][0] isEqual:contract[1]]);
            check([TECoreOperations()[contract[0]][1] isEqual:contract[2]]);
            NSURLRequest *request = TECoreGraphQLRequest(nil, contract[0], @{}, @{}, session, NO);
            check([request.URL.path isEqual:[NSString stringWithFormat:@"/i/api/graphql/%@/%@",
                                                                       contract[2], contract[0]]]);
        }

        check(!TEWebAuthTokenShape([@" " stringByAppendingString:valid]));
        check([TEWebSessionInput([NSString stringWithFormat:@"auth_token=\" %@ \"; ct0=fixture",
                                                            valid])[@"auth_token"] isEqual:valid]);
        check(!TECoreSafeHeaderValue(@"bad header"));
        check(!TECoreSafeHeaderValue(@"bad\theader"));
        check(!TECoreSafeHeaderValue(@"bad,header"));
        check(!TECoreSafeHeaderValue(@"bad\"header"));
        check(TECoreSafeHeaderValue(@"fixture-ASCII_csrf123"));

        for (id oldCSRF in @[ NSNull.null, @"" ]) {
            NSDictionary *oldSession = oldCSRF == NSNull.null
                                           ? @{@"auth_token" : valid}
                                           : @{@"auth_token" : valid, @"ct0" : oldCSRF};
            NSMutableURLRequest *restored =
                TECoreGraphQLRequest(nil, @"Viewer", @{}, @{}, oldSession, NO);
            check(restored != nil);
            NSString *nonce = [restored valueForHTTPHeaderField:@"x-csrf-token"];
            check(nonce.length == 32 && TEWebAuthTokenShape(nonce));
            check([TEWebCookieInputValue([restored valueForHTTPHeaderField:@"Cookie"], @"ct0")
                isEqual:nonce]);
            check(oldSession[@"ct0"] == oldCSRF || (oldCSRF == NSNull.null && !oldSession[@"ct0"]));
        }
        check(!TECoreGraphQLRequest(
            nil, @"Viewer", @{}, @{},
            @{@"auth_token" : valid,
              @"ct0" : @1},
            NO));
        // iOS 5 has no subscripting methods. Install the replacements under other
        // names and call them on the concrete Foundation classes.
        SEL arrayGet = NSSelectorFromString(@"te5TestArrayGet:"),
            arraySet = NSSelectorFromString(@"te5TestArraySet:index:"),
            dictionaryGet = NSSelectorFromString(@"te5TestDictionaryGet:"),
            dictionarySet = NSSelectorFromString(@"te5TestDictionarySet:key:");
        TE5InstallSubscripting(arrayGet, arraySet, dictionaryGet, dictionarySet);
        id (*getAt)(id, SEL, NSUInteger) = (void *)objc_msgSend;
        void (*setAt)(id, SEL, id, NSUInteger) = (void *)objc_msgSend;
        id (*getKey)(id, SEL, id) = (void *)objc_msgSend;
        void (*setKey)(id, SEL, id, id) = (void *)objc_msgSend;
        NSMutableArray *array = [NSMutableArray arrayWithObjects:@"a", @"b", nil];
        check([getAt([NSArray arrayWithObjects:@"x", @"y", nil], arrayGet, 1) isEqual:@"y"]);
        check([getAt(array, arrayGet, 0) isEqual:@"a"]);
        setAt(array, arraySet, @"c", 1);
        setAt(array, arraySet, @"d", 2);
        check([[array componentsJoinedByString:@""] isEqual:@"acd"]);
        BOOL threw = NO;
        @try {
            getAt(array, arrayGet, 3);
        } @catch (NSException *exception) {
            threw = [exception.name isEqual:NSRangeException];
        }
        check(threw);
        NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
        setKey(dictionary, dictionarySet, @"v", @"k");
        check([getKey(dictionary, dictionaryGet, @"k") isEqual:@"v"]);
        check(!getKey(dictionary, dictionaryGet, @"missing"));
        check([getKey([NSDictionary dictionaryWithObject:@1 forKey:@"n"], dictionaryGet, @"n")
            isEqual:@1]);
        id json = [NSJSONSerialization JSONObjectWithData:[@"{\"a\":[1,2]}" dataUsingEncoding:4]
                                                  options:0
                                                    error:NULL];
        check([getAt(getKey(json, dictionaryGet, @"a"), arrayGet, 1) isEqual:@2]);
        printf("%u checks, %u failed\n", checks, failures);
        return failures ? 1 : 0;
    }
}

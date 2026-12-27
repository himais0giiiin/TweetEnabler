// Second stage for Twitter 7.29.1. Tweak.xm turns the retired REST calls into
// GraphQL; this file hooks the same NSURLSession methods one level further out
// and corrects those internal requests (signed client header, headers per route,
// lists, polls, cards, translation, live updates) and a few native views.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <substrate.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <pthread.h>
#include <stdlib.h>
static NSString *const NativeBearer =
    @"Bearer AAAAAAAAAAAAAAAAAAAAAAj4AQAAAAAAPraK64zCZ9CSzdLesbE7LB%2Bw4uE%3DVJQREvQNCZJNiz3rHO7lOXlkVOQkzzdsgu6wWgcazdMUaGoUGm";
static NSString *const AppliedKey = @"TweetEnablerCompatApplied";
// Set only when `debug` is on in the prefs (see TELog.h); Log() is silent without it.
extern BOOL gTEDebug;
static NSString *LogPath;
static pthread_mutex_t LogLock = PTHREAD_MUTEX_INITIALIZER;
typedef void (^TECompletion)(NSData *, NSURLResponse *, NSError *);
static NSURLSessionDataTask *(*OrigDataCompletion)(NSURLSession *, SEL, NSURLRequest *,
                                                   TECompletion);
static NSURLSessionDataTask *(*OrigData)(NSURLSession *, SEL, NSURLRequest *);
static NSURLSessionUploadTask *(*OrigUploadDataCompletion)(NSURLSession *, SEL, NSURLRequest *,
                                                           NSData *, TECompletion);
static NSURLSessionUploadTask *(*OrigUploadFileCompletion)(NSURLSession *, SEL, NSURLRequest *,
                                                           NSURL *, TECompletion);
static NSURLSessionUploadTask *(*OrigUploadData)(NSURLSession *, SEL, NSURLRequest *, NSData *);
static NSURLSessionUploadTask *(*OrigUploadFile)(NSURLSession *, SEL, NSURLRequest *, NSURL *);

#import "AsyncLog.h"
#import "RESTContracts.h"
#import "SearchCompat.h"
#import "NativeHeaderCore.h"
#import "HeaderBootstrapParser.h"
#import "ListCompat.h"
#import "FlatResultsCompat.h"
#import "NativeHeaderBootstrap.h"
static BOOL SessionCookie(NSURLRequest *r) {
    for (NSString *piece in
         [[r valueForHTTPHeaderField:@"Cookie"] componentsSeparatedByString:@";"]) {
        NSString *part =
            [piece stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([part hasPrefix:@"auth_token="] && part.length > 11) return YES;
    }
    return NO;
}
#import "CardsCompat.h"
#import "BookmarkCursors.h"
#import "TranslationCompat.h"
#import "LivePipeline.h"
#import "PollCards.h"
// Explicit API boundaries. Only allowlisted card requests can bridge OAuth to
// an exact matching in-process session. Login and arbitrary hosts are untouched.
static NSString *RouteKind(NSURLRequest *r) {
    if ([NSURLProtocol propertyForKey:AppliedKey inRequest:r]) return nil;
    if (![r.URL.scheme.lowercaseString isEqualToString:@"https"]) return nil;
    if (![[r valueForHTTPHeaderField:@"X-TweetEnabler-Internal"] isEqualToString:@"1"] ||
        !SessionCookie(r))
        return nil;
    NSString *host = r.URL.host.lowercaseString, *path = r.URL.path;
    if ([@[ @"x.com", @"api.x.com", @"api.twitter.com" ] containsObject:host]) {
        if ([path hasPrefix:@"/i/api/graphql/"] || [path hasPrefix:@"/graphql/"]) {
            // Keep the proven login-bootstrap response contract until tested separately.
            if ([path hasSuffix:@"/Viewer"]) return nil;
            return @"graphql";
        }
        if ([path hasPrefix:@"/i/api/1.1/"] || [path hasPrefix:@"/1.1/"]) {
            if ([path containsString:@"/onboarding/"] || [path containsString:@"/oauth/"])
                return nil;
            return @"rest1";
        }
        if ([path hasPrefix:@"/i/api/2/"] || [path hasPrefix:@"/2/"]) return @"rest2";
    }
    if ([@[ @"upload.twitter.com", @"upload.x.com" ] containsObject:host] &&
        ([path hasPrefix:@"/i/media/"] || [path hasPrefix:@"/1.1/media/"]))
        return @"media";
    return nil;
}
static NSString *Operation(NSURLRequest *r, NSString *kind) {
    if ([kind isEqualToString:@"graphql"]) {
        NSString *name = r.URL.path.lastPathComponent;
        NSCharacterSet *bad = [[NSCharacterSet
            characterSetWithCharactersInString:
                @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"] invertedSet];
        if (name.length < 80 && [name rangeOfCharacterFromSet:bad].location == NSNotFound)
            return name;
        return @"GraphQL";
    }
    NSString *path = r.URL.path;
    if ([kind isEqualToString:@"media"]) return @"MediaUpload";
    if ([path containsString:@"/dm/"]) return @"DirectMessage";
    if ([path containsString:@"/notifications/"]) return @"NotificationsREST";
    if ([path containsString:@"/friendships/"]) return @"FriendshipREST";
    if ([path containsString:@"/account/"]) return @"AccountREST";
    if ([path containsString:@"/users/"]) return @"UsersREST";
    return [kind isEqualToString:@"rest2"] ? @"REST2" : @"REST1";
}
static NSURLRequest *NativeRequest(NSURLRequest *source, NSString **operation) {
    if (operation) *operation = nil;
    if (![NSURLProtocol propertyForKey:AppliedKey inRequest:source]) {
        NSURLRequest *translation = TETranslationRequest(source, operation);
        if (translation) return translation;
    }
    if (![NSURLProtocol propertyForKey:AppliedKey inRequest:source]) {
        NSURLRequest *card = TECardRequest(source, operation);
        if (card) return card;
        NSURLRequest *stream = TEPipelineRequest(source, operation);
        if (stream) return stream;
    }
    NSString *kind = RouteKind(source);
    if (!kind) return source;
    if ([kind isEqual:@"graphql"] && [source.HTTPMethod isEqual:@"GET"] &&
        [source.URL.host isEqual:@"x.com"] && [source.URL.path hasPrefix:@"/i/api/graphql/"] &&
        [@[ @"HomeTimeline", @"HomeLatestTimeline" ]
            containsObject:source.URL.path.lastPathComponent]) {
        NSMutableURLRequest *web = [source mutableCopy];
        [web setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
        [NSURLProtocol setProperty:@YES forKey:AppliedKey inRequest:web];
        if (operation)
            *operation = [source.URL.path.lastPathComponent stringByAppendingString:@"Web"];
        return web;
    }
    NSURLRequest *listRequest = TEListRequest(source, operation);
    if (listRequest) return listRequest;
    BOOL profileWeb =
        [kind isEqual:@"rest1"] &&
        [@[ @"/i/api/1.1/account/update_profile.json", @"/1.1/account/update_profile.json" ]
            containsObject:source.URL.path];
    BOOL settingsWeb =
        [kind isEqual:@"rest1"] && [source.URL.path isEqual:@"/i/api/1.1/account/settings.json"];
    BOOL savedWeb = [kind isEqual:@"rest1"] && [source.HTTPMethod isEqual:@"GET"] &&
                    [@[ @"/i/api/1.1/saved_searches/list.json", @"/1.1/saved_searches/list.json" ]
                        containsObject:source.URL.path];
    BOOL contractWeb = [kind isEqual:@"rest1"] && TEClientHeaderReady() &&
                       TEUseWebRESTContract(source.URL.path, source.HTTPMethod);
    BOOL guideWeb = [kind isEqual:@"rest2"] && [source.URL.path isEqual:@"/i/api/2/guide.json"];
    if ((profileWeb || settingsWeb || savedWeb || guideWeb || contractWeb) &&
        [source.URL.host isEqual:@"x.com"]) {
        NSMutableURLRequest *prepared = (profileWeb || settingsWeb || savedWeb || contractWeb)
                                            ? TESignedAccountAPIRequest(source)
                                            : nil;
        if (operation) {
            if (guideWeb)
                *operation = @"GuideWeb";
            else if (savedWeb)
                *operation = prepared ? @"SavedSearchesClientWeb" : @"SavedSearchesWeb";
            else if (settingsWeb)
                *operation = prepared ? @"AccountSettingsClientWeb" : @"AccountSettingsWeb";
            else if (contractWeb && !profileWeb)
                *operation = prepared ? @"RESTContractClientWeb" : @"RESTContractWeb";
            else
                *operation = prepared ? @"ProfileUpdateClientWeb" : @"ProfileUpdateWeb";
        }
        NSMutableURLRequest *web = prepared ?: [source mutableCopy];
        [web setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
        [NSURLProtocol setProperty:@YES forKey:AppliedKey inRequest:web];
        return web;
    }
    NSURLComponents *u = [NSURLComponents componentsWithURL:source.URL resolvingAgainstBaseURL:NO];
    if (!u) return source;
    if ([kind isEqualToString:@"media"]) {
        u.host = @"upload.x.com";
        if ([u.path hasPrefix:@"/i/media/"])
            u.path = [@"/1.1/media/" stringByAppendingString:[u.path substringFromIndex:9]];
    } else {
        u.host = @"api.x.com";
        if ([u.path hasPrefix:@"/i/api/"]) u.path = [u.path substringFromIndex:6];
    }
    if (!u.URL) return source;
    if (operation) *operation = Operation(source, kind);
    NSMutableURLRequest *r = [source mutableCopy];
    r.URL = u.URL;
    [r setValue:NativeBearer forHTTPHeaderField:@"Authorization"];
    // iOS 9/10 NSURLSession cannot decode Brotli/Zstandard. Advertising those
    // encodings produces HTTP 200 bodies that neither the adapter nor UI can read.
    [r setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    for (NSString *name in @[
             @"Host", @"Origin", @"Referer", @"sec-fetch-site", @"sec-fetch-mode", @"sec-fetch-dest"
         ])
        [r setValue:nil forHTTPHeaderField:name];
    [NSURLProtocol setProperty:@YES forKey:AppliedKey inRequest:r];
    // Preserve method, body/stream, multipart Content-Type, query, Cookie/CSRF,
    // timeout and cache policy. Return the original task; no retry or proxy task.
    return r;
}
static NSDictionary *TEParsedResponseSummary(NSData *data, NSURLResponse *response, NSError *error,
                                             id *parsed) {
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class]
                           ? [(NSHTTPURLResponse *)response statusCode]
                           : 0;
    id obj = (data.length && data.length <= 4 * 1024 * 1024)
                 ? [NSJSONSerialization JSONObjectWithData:data
                                                   options:NSJSONReadingAllowFragments
                                                     error:NULL]
                 : nil;
    if (parsed) *parsed = obj;
    id errors = [obj isKindOfClass:NSDictionary.class] ? obj[@"errors"] : nil;
    NSUInteger count = [errors isKindOfClass:NSArray.class] ? [errors count] : 0;
    NSMutableArray *codes = [NSMutableArray array];
    if (count)
        for (id e in errors) {
            id code = [e isKindOfClass:NSDictionary.class] ? e[@"code"] : nil;
            if ([code isKindOfClass:NSNumber.class]) [codes addObject:code];
        }
    NSString *outcome = error                             ? @"transport-error"
                        : (status < 200 || status >= 300) ? @"http-error"
                        : count                           ? @"api-errors"
                        : !data.length                    ? @"empty-body"
                        : !obj                            ? @"unparsed"
                                                          : @"json";
    if (!error && status == 200 && !count && [obj isKindOfClass:NSDictionary.class] &&
        obj[@"data"] == NSNull.null)
        outcome = @"null-data";
    return @{
        @"status" : @(status),
        @"bytes" : @(data.length),
        @"errors" : @(count),
        @"codes" : codes.count ? [codes componentsJoinedByString:@","] : @"none",
        @"transport" : @(error.code),
        @"outcome" : outcome
    };
}
#import "NativeUIFix.h"
#import "PollRegistryCompat.h"
#import "HeaderWaitCompat.h"
#import "StreamingRelay.h"
static TECompletion Observed(NSString *op, NSURLRequest *request, NSURLRequest *original,
                             TECompletion completion) {
    NSTimeInterval created = NSProcessInfo.processInfo.systemUptime;
    return ^(NSData *data, NSURLResponse *response, NSError *error) {
        NSTimeInterval arrived = NSProcessInfo.processInfo.systemUptime;
        NSDictionary *bookmarkOrder = nil;
        NSTimeInterval adapted = 0;
        // The expanded response is freed here, before the app expands its own copy.
        @autoreleasepool {
            id parsed = nil;
            NSDictionary *s = TEParsedResponseSummary(data, response, error, &parsed);
            if ([RouteKind(original) isEqual:@"graphql"] && ![op hasPrefix:@"LegacyList"] &&
                [s[@"status"] integerValue] == 200 && parsed) {
                NSUInteger flatUsers = 0, flatTweets = 0;
                id normalized = TEFlatDetailResults(parsed, 0, &flatUsers, &flatTweets);
                if (normalized != parsed) {
                    NSData *encoded = [NSJSONSerialization dataWithJSONObject:normalized
                                                                      options:0
                                                                        error:NULL];
                    if (encoded) {
                        parsed = normalized;
                        data = encoded;
                    }
                }
            }
            if ([s[@"status"] integerValue] == 200 && parsed) {
                NSUInteger found = 0, patched = 0;
                id adapted = TEInjectPollCards(parsed, 0, &found, &patched);
                if (adapted != parsed) {
                    NSData *encoded = [NSJSONSerialization dataWithJSONObject:adapted
                                                                      options:0
                                                                        error:NULL];
                    if (encoded) {
                        parsed = adapted;
                        data = encoded;
                    }
                }
            }
            if (TETranslationTimelineOperation(op) && [s[@"status"] integerValue] == 200 &&
                ![s[@"errors"] integerValue] && !error) {
                NSUInteger budget = 4096;
                TECacheTranslationTimeline(parsed, request, 0, &budget);
                if ([op isEqual:@"TweetDetail"]) TECacheTranslationTweet(parsed, request);
            }
            Log([NSString
                stringWithFormat:
                    @"result op=%@ status=%@ bytes=%@ errors=%@ codes=%@ transport=%@ outcome=%@ endpoint=%@",
                    op, s[@"status"], s[@"bytes"], s[@"errors"], s[@"codes"], s[@"transport"],
                    s[@"outcome"], SafeEndpoint(request)]);
            if ([op hasPrefix:@"LivePipeline"])
                Log([NSString
                    stringWithFormat:@"pipeline session_header=%d reason=%@",
                                     [request valueForHTTPHeaderField:@"LivePipeline-Session"]
                                             .length > 0,
                                     TEPipelineErrorLabels(parsed)]);
            if ([op hasPrefix:@"LegacyList"] && !error &&
                [(NSHTTPURLResponse *)response statusCode] == 200 && data.length) {
                id converted = TEListResponse(parsed, original);
                if (converted) {
                    NSData *encoded = [NSJSONSerialization dataWithJSONObject:converted
                                                                      options:0
                                                                        error:NULL];
                    if (encoded) data = encoded;
                    Log([NSString
                        stringWithFormat:@"list-compat kind=%@ entries=%lu", op,
                                         (unsigned long)([converted isKindOfClass:NSArray.class]
                                                             ? [converted count]
                                                             : [converted[@"users"] count])]);
                } else
                    error = [NSError errorWithDomain:@"TEListCompatibility"
                                                code:1
                                            userInfo:@{
                                                NSLocalizedDescriptionKey :
                                                    @"The list response could not be converted."
                                            }];
            }
            if ([op isEqual:@"TranslationStratoWeb"] && [s[@"status"] integerValue] == 200 &&
                !error) {
                NSDictionary *legacy = TELegacyTranslation(parsed, request, original);
                if (legacy) {
                    data = [NSJSONSerialization dataWithJSONObject:legacy options:0 error:NULL];
                    Log(@"translation response_text=1 legacy_model=1");
                } else {
                    Log(@"translation legacy_model=0");
                    BOOL ja = [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"];
                    error = [NSError
                        errorWithDomain:@"TETranslationCompatibility"
                                   code:1
                               userInfo:@{
                                   NSLocalizedDescriptionKey :
                                       ja ? @"翻訳結果を表示できません。投稿を開き直してからもう一度お試しください。"
                                          : @"Could not display the translation. Reopen the post and try again."
                               }];
                }
            }
            adapted = NSProcessInfo.processInfo.systemUptime;
            bookmarkOrder = ([op isEqual:@"Bookmarks"] && [s[@"status"] integerValue] == 200 &&
                             ![s[@"errors"] integerValue] && !error)
                                ? TEBookmarkOrderContext(parsed)
                                : nil;
            if (bookmarkOrder) {
                NSMutableDictionary *context = [bookmarkOrder mutableCopy];
                id cursor = RequestVariables(request)[@"cursor"];
                context[@"fresh"] = @(![cursor isKindOfClass:NSString.class] || ![cursor length]);
                bookmarkOrder = context;
            }
            if ([op isEqual:@"Bookmarks"])
                Log([NSString
                    stringWithFormat:@"bookmark-order context_ready=%d", bookmarkOrder != nil]);
        }
        TEBookmarkWithOrderContext(bookmarkOrder, ^{
            if (completion) completion(data, response, error);
        });
        Log([NSString stringWithFormat:@"timing op=%@ wait_ms=%.0f adapter_ms=%.0f caller_ms=%.0f",
                                       op, (arrived - created) * 1000, (adapted - arrived) * 1000,
                                       (NSProcessInfo.processInfo.systemUptime - adapted) * 1000]);
    };
}
static NSURLRequest *Prepare(NSURLRequest *r, NSString **op, NSString *api) {
    r = NormalizeLegacyGuide(NormalizeLegacySearch(r));
    TECaptureCardSession(r);
    if ([api isEqual:@"data-completion"] && TEListKind(r)) {
        NSMutableURLRequest *marked = [r mutableCopy];
        [NSURLProtocol setProperty:@YES forKey:TEListAdapterKey inRequest:marked];
        r = marked;
    }
    NSURLRequest *out = NativeRequest(r, op);
    if (*op)
        Log([NSString stringWithFormat:@"attempt op=%@ route=%@ method=%@ task=%@ endpoint=%@", *op,
                                       [*op hasSuffix:@"ClientWeb"] ? @"web-api"
                                       : [*op hasSuffix:@"Web"]     ? @"original"
                                                                    : @"native",
                                       out.HTTPMethod ?: @"GET", api, SafeEndpoint(out)]);
    return out;
}
static NSURLSessionDataTask *DataCompletion(NSURLSession *s, SEL sel, NSURLRequest *r,
                                            TECompletion done) {
    NSString *op = nil;
    NSURLRequest *out = Prepare(r, &op, @"data-completion");
    NSURLSessionDataTask *stream = TEPipelineRelayTask(s, out);
    if (stream) return stream;
    return OrigDataCompletion(s, sel, out, op ? Observed(op, out, r, done) : done);
}
static NSURLSessionDataTask *Data(NSURLSession *s, SEL sel, NSURLRequest *r) {
    NSString *op = nil;
    return OrigData(s, sel, Prepare(r, &op, @"data-delegate"));
}
static NSURLSessionUploadTask *UploadDataCompletion(NSURLSession *s, SEL sel, NSURLRequest *r,
                                                    NSData *body, TECompletion done) {
    NSString *op = nil;
    NSURLRequest *out = Prepare(r, &op, @"upload-data-completion");
    return OrigUploadDataCompletion(s, sel, out, body, op ? Observed(op, out, r, done) : done);
}
static NSURLSessionUploadTask *UploadFileCompletion(NSURLSession *s, SEL sel, NSURLRequest *r,
                                                    NSURL *file, TECompletion done) {
    NSString *op = nil;
    NSURLRequest *out = Prepare(r, &op, @"upload-file-completion");
    return OrigUploadFileCompletion(s, sel, out, file, op ? Observed(op, out, r, done) : done);
}
static NSURLSessionUploadTask *UploadData(NSURLSession *s, SEL sel, NSURLRequest *r, NSData *body) {
    NSString *op = nil;
    return OrigUploadData(s, sel, Prepare(r, &op, @"upload-data-delegate"), body);
}
static NSURLSessionUploadTask *UploadFile(NSURLSession *s, SEL sel, NSURLRequest *r, NSURL *file) {
    NSString *op = nil;
    return OrigUploadFile(s, sel, Prepare(r, &op, @"upload-file-delegate"), file);
}
#import "AutoplayCompat.h"
#import "TextMeasureCompat.h"
__attribute__((constructor)) static void Install(void) {
    @autoreleasepool {
        // Twitter 5.x is handled by TweetEnablerLegacy.dylib (same bundle ID).
        NSString *appVersion =
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        NSInteger major = [appVersion isKindOfClass:NSString.class] ? [appVersion integerValue] : 0;
        if (major < 6) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gTEDebug)
                LogPath = [NSHomeDirectory()
                    stringByAppendingPathComponent:@"Documents/TweetEnablerCompat.log"];
            if (major >= 7) {
                InstallNativeUIFixes();
                TEInstallAutoplayCompat();
                TEInstallTextMeasureCompat();
                TEInstallBookmarkOrderHook();
                TEInstallPollRegistryCompat();
                TEInstallStreamingRelay();
            }
            MSHookMessageEx(NSURLSession.class, @selector(dataTaskWithRequest:completionHandler:),
                            (IMP)DataCompletion, (IMP *)&OrigDataCompletion);
            MSHookMessageEx(NSURLSession.class, @selector(dataTaskWithRequest:), (IMP)Data,
                            (IMP *)&OrigData);
            MSHookMessageEx(NSURLSession.class,
                            @selector(uploadTaskWithRequest:fromData:completionHandler:),
                            (IMP)UploadDataCompletion, (IMP *)&OrigUploadDataCompletion);
            MSHookMessageEx(NSURLSession.class,
                            @selector(uploadTaskWithRequest:fromFile:completionHandler:),
                            (IMP)UploadFileCompletion, (IMP *)&OrigUploadFileCompletion);
            MSHookMessageEx(NSURLSession.class, @selector(uploadTaskWithRequest:fromData:),
                            (IMP)UploadData, (IMP *)&OrigUploadData);
            MSHookMessageEx(NSURLSession.class, @selector(uploadTaskWithRequest:fromFile:),
                            (IMP)UploadFile, (IMP *)&OrigUploadFile);
            TEEnsureHeaderBootstrap();
            Log(@"compat layer loaded");
        });
    }
}

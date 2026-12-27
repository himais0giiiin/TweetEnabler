// for Twitter for iOS 5.0.x (com.atebits.Tweetie2, iOS 5-7).
// Twitter 5.0.3 speaks Twitter API v1 (api.twitter.com/1, /i, oauth xAuth)
// through ABHTTPRequest -> NSURLConnection. This module answers those
// requests on the device: v1 paths are mapped onto the shared TweetEnabler
// planner (GraphQL with the browser web session), and the converted
// objects are reshaped into v1 JSON. Endpoint coverage and v1 shapes follow
// Preloading/TwitterAPIBridge (GPL-3.0). No server is involved.
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CoreText/CoreText.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/stat.h>
#include <pthread.h>
#include <stdlib.h>

static NSString *const NativeBearer =
    @"Bearer AAAAAAAAAAAAAAAAAAAAAAj4AQAAAAAAPraK64zCZ9CSzdLesbE7LB%2Bw4uE%3DVJQREvQNCZJNiz3rHO7lOXlkVOQkzzdsgu6wWgcazdMUaGoUGm";
static NSString *const AppliedKey = @"TweetEnablerCompatApplied";
static NSString *LogPath;
static pthread_mutex_t LogLock = PTHREAD_MUTEX_INITIALIZER;
#import "../Compat/AsyncLog.h"
#import "Core/LoginResponse.h"
#import "Core/WebSessionStore.h"
#import "../Compat/ListCompat.h"
#import "../Compat/RESTContracts.h"
#import "../Compat/FlatResultsCompat.h"
#import "T5Legacy.h"
#import "T5ClientHeader.h"
#import "T5Memory.h"

void TE5InstallFoundationShims(void);

#pragma mark - preferences and session

static NSDictionary *TE5Preferences(void) {
    static NSDictionary *preferences;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        preferences =
            [[NSDictionary dictionaryWithContentsOfFile:
                               @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.plist"]
                copy]
                ?: @{};
    });
    return preferences;
}
// BlueTweety's in-app helper rewrites every Twitter API host (keeping the
// path) to its own endpoint, for every account. X accounts signed in through
// this module still carry "<id>-TEWEBSESSION", so requests to that endpoint
// are answered here only when they carry that token, or when a login sends an
// x.com auth_token. Everything else keeps going to the Bluesky bridge.
static NSString *TE5BridgeHost(void) {
    static NSString *host;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *prefs = [NSDictionary
            dictionaryWithContentsOfFile:
                @"/var/mobile/Library/Preferences/bag.skyglow.bluetweetypreferences.plist"];
        NSString *value =
            [prefs[@"URLEndpoint"] isKindOfClass:NSString.class] ? prefs[@"URLEndpoint"] : nil;
        if (value.length) {
            NSURL *url = [NSURL URLWithString:[value rangeOfString:@"://"].location == NSNotFound
                                                  ? [@"https://" stringByAppendingString:value]
                                                  : value];
            host = [url.host.lowercaseString copy];
        }
    });
    return host;
}
static BOOL TE5IsBridgeHost(NSString *host) {
    NSString *bridge = TE5BridgeHost();
    return bridge.length && [host.lowercaseString isEqual:bridge];
}
static NSString *TE5FormValue(NSData *body, NSString *name) {
    NSString *form = body.length && body.length < 65536
                         ? [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding]
                         : nil;
    for (NSString *piece in [form componentsSeparatedByString:@"&"]) {
        NSRange split = [piece rangeOfString:@"="];
        if (split.location == NSNotFound) continue;
        if (![[piece substringToIndex:split.location] isEqual:name]) continue;
        return [[[piece substringFromIndex:split.location + 1]
            stringByReplacingOccurrencesOfString:@"+"
                                      withString:@" "] stringByRemovingPercentEncoding];
    }
    return nil;
}

static NSString *const TE5DefaultAccountKey = @"TweetEnablerLegacyAccount";
static NSString *TE5AccountForRequest(NSURLRequest *request) {
    NSString *account = TECoreAccount(request);
    if (account) return account;
    // Some 5.0.x builds omit oauth_token on a few calls; fall back to the last login.
    NSString *stored = [NSUserDefaults.standardUserDefaults stringForKey:TE5DefaultAccountKey];
    return TECoreIdentifier(stored) ? stored : nil;
}
static NSString *TE5Authorization(NSString *account) {
    return [NSString stringWithFormat:@"OAuth oauth_token=\"%@-TEWEBSESSION\"", account];
}

#pragma mark - pagination (v1 max_id -> GraphQL cursor)

static NSMutableDictionary *TE5Cursors;
static pthread_mutex_t TE5CursorLock = PTHREAD_MUTEX_INITIALIZER;
static NSString *TE5BottomCursor(id value, NSUInteger depth) {
    if (depth > 14) return nil;
    if ([value isKindOfClass:NSDictionary.class]) {
        if ([value[@"cursorType"] isEqual:@"Bottom"] &&
            [value[@"value"] isKindOfClass:NSString.class])
            return value[@"value"];
        for (id key in value) {
            NSString *found = TE5BottomCursor(value[key], depth + 1);
            if (found) return found;
        }
    } else if ([value isKindOfClass:NSArray.class])
        for (id item in value) {
            NSString *found = TE5BottomCursor(item, depth + 1);
            if (found) return found;
        }
    return nil;
}
static void TE5SaveCursor(NSString *scope, NSString *cursor, NSArray *tweets) {
    if (!scope || ![cursor isKindOfClass:NSString.class] || !cursor.length || cursor.length > 4096)
        return;
    pthread_mutex_lock(&TE5CursorLock);
    if (!TE5Cursors) TE5Cursors = [NSMutableDictionary dictionary];
    if (TE5Cursors.count > 2048) [TE5Cursors removeAllObjects];
    for (NSDictionary *tweet in tweets) {
        NSString *ident = tweet[@"id_str"];
        if (!TECoreIdentifier(ident)) continue;
        TE5Cursors[[scope stringByAppendingFormat:@"|%@", ident]] = cursor;
        unsigned long long number = strtoull(ident.UTF8String, NULL, 10);
        if (number) TE5Cursors[[scope stringByAppendingFormat:@"|%llu", number - 1]] = cursor;
    }
    pthread_mutex_unlock(&TE5CursorLock);
}
static NSString *TE5LookupCursor(NSString *scope, NSString *maxID) {
    if (!scope || !TECoreIdentifier(maxID)) return nil;
    pthread_mutex_lock(&TE5CursorLock);
    NSString *cursor = TE5Cursors[[scope stringByAppendingFormat:@"|%@", maxID]];
    pthread_mutex_unlock(&TE5CursorLock);
    return cursor;
}

// v1 undoes a retweet with statuses/destroy/<retweet id>; X wants the
// source tweet id. Remember pairs seen in responses.
static NSMutableDictionary *TE5RetweetSources;
static void TE5NoteRetweet(NSString *retweetID, NSString *sourceID) {
    if (!TECoreIdentifier(retweetID) || !TECoreIdentifier(sourceID)) return;
    pthread_mutex_lock(&TE5CursorLock);
    if (!TE5RetweetSources) TE5RetweetSources = [NSMutableDictionary dictionary];
    if (TE5RetweetSources.count > 4096) [TE5RetweetSources removeAllObjects];
    TE5RetweetSources[retweetID] = sourceID;
    pthread_mutex_unlock(&TE5CursorLock);
}
static void TE5NoteOwnRetweets(NSArray *tweets, NSString *account) {
    for (NSDictionary *tweet in tweets) {
        NSDictionary *source = tweet[@"retweeted_status"];
        if ([source isKindOfClass:NSDictionary.class] &&
            [tweet[@"user"][@"id_str"] isEqual:account])
            TE5NoteRetweet(tweet[@"id_str"], source[@"id_str"]);
    }
}
static NSString *TE5RetweetSource(NSString *retweetID) {
    pthread_mutex_lock(&TE5CursorLock);
    NSString *source = TE5RetweetSources[retweetID];
    pthread_mutex_unlock(&TE5CursorLock);
    return source;
}

#pragma mark - routing

typedef NS_ENUM(NSUInteger, TE5Kind) { TE5KindPass = 0, TE5KindLogin, TE5KindPlan, TE5KindStatic, TE5KindRaw };
// TweetbotEnabler fork: Tweetbot 2.7.2 (com.tapbots.Tweetbot) support.
static BOOL TE5IsTweetbot(void) {
    static BOOL value;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        value = [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.tapbots.Tweetbot"];
    });
    return value;
}

// Tweetbot 2.7.2 never reads id_str; it parses the numeric id as a double,
// so 64-bit snowflake ids come back rounded to a multiple of 256 and X
// answers 144 "No status found with that ID" for favorite/retweet/reply.
// Remember rounded -> real for every id we serve and translate requests.
static NSMutableDictionary *TE5IDMap(void) {
    static NSMutableDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSHomeDirectory()
            stringByAppendingPathComponent:@"Documents/TweetbotEnabler-idmap.plist"];
        map = [NSMutableDictionary dictionaryWithContentsOfFile:path]
                  ?: [NSMutableDictionary dictionary];
    });
    return map;
}
static NSMutableArray *TE5TweetCache(void) {
    static NSMutableArray *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableArray array]; });
    return cache;
}
static void TE5NoteIDs(id object, NSUInteger depth, BOOL *changed) {
    if (depth > 24) return;
    if ([object isKindOfClass:NSDictionary.class]) {
        NSString *idStr = object[@"id_str"];
        // Remember served tweets so a standard-format quote can be turned
        // back into the tweet it quotes at post time.
        NSString *text = object[@"full_text"] ?: object[@"text"];
        NSDictionary *user = [object[@"user"] isKindOfClass:NSDictionary.class]
                                 ? object[@"user"]
                                 : nil;
        NSString *screenName = user[@"screen_name"];
        if ([idStr isKindOfClass:NSString.class] &&
            [text isKindOfClass:NSString.class] && text.length &&
            [screenName isKindOfClass:NSString.class] && screenName.length) {
            NSMutableArray *cache = TE5TweetCache();
            BOOL known = NO;
            for (NSDictionary *entry in cache)
                if ([entry[@"id"] isEqual:idStr]) { known = YES; break; }
            if (!known) {
                [cache insertObject:@{@"id" : idStr, @"user" : screenName, @"text" : text}
                            atIndex:0];
                while (cache.count > 3000) [cache removeLastObject];
            }
        }
        // Tweetbot walks a conversation by statuses/show on the numeric
        // in_reply_to_status_id, which is double-rounded like id. Record the
        // parent/quoted IDs too, or ancestors stop at the first unrecorded
        // parent and the show request 502s on the rounded ID.
        for (NSString *key in @[ @"id_str", @"in_reply_to_status_id_str",
                                 @"quoted_status_id_str" ]) {
            NSString *value = object[key];
            if (![value isKindOfClass:NSString.class] || value.length <= 15) continue;
            NSString *rounded = [NSString
                stringWithFormat:@"%lld", (long long)(double)[value longLongValue]];
            if (![rounded isEqual:value] && ![TE5IDMap()[rounded] isEqual:value]) {
                if (TE5IDMap().count > 20000) [TE5IDMap() removeAllObjects];
                TE5IDMap()[rounded] = value;
                *changed = YES;
            }
        }
        for (id value in [object allValues]) TE5NoteIDs(value, depth + 1, changed);
    } else if ([object isKindOfClass:NSArray.class]) {
        for (id value in object) TE5NoteIDs(value, depth + 1, changed);
    }
}
static void TE5SaveIDMap(BOOL changed) {
    if (!changed) return;
    NSString *path = [NSHomeDirectory()
        stringByAppendingPathComponent:@"Documents/TweetbotEnabler-idmap.plist"];
    [TE5IDMap() writeToFile:path atomically:YES];
}
// Record IDs (and quote-cache entries) for a served object. Deliveries that
// bypass te5_deliverJSON (ordered-JSON related results, discovery stories,
// activity) must call this too, or tweets first seen there keep their
// double-rounded ID and conversation/like requests miss the real tweet.
static void TE5NoteServed(id object) {
    if (!TE5IsTweetbot() || !object) return;
    BOOL changed = NO;
    TE5NoteIDs(object, 0, &changed);
    TE5SaveIDMap(changed);
}
// Scan a raw GraphQL response for tweet IDs (rest_id / id_str) and remember
// their rounded forms. Conversion strips quoted/parent tweets before the
// served JSON is noted, so Tweetbot later asks statuses/show for a rounded
// ID that was never recorded and retries the 502 forever.
static void TE5NoteRawIDs(id object, NSUInteger depth, NSUInteger *budget, BOOL *changed) {
    if (depth > 24 || *budget == 0) return;
    (*budget)--;
    if ([object isKindOfClass:NSDictionary.class]) {
        for (NSString *key in @[ @"rest_id", @"id_str" ]) {
            NSString *idStr = object[key];
            if (![idStr isKindOfClass:NSString.class] || idStr.length <= 15) continue;
            if ([idStr rangeOfCharacterFromSet:
                         NSCharacterSet.decimalDigitCharacterSet.invertedSet]
                    .location != NSNotFound)
                continue;
            NSString *rounded = [NSString
                stringWithFormat:@"%lld", (long long)(double)[idStr longLongValue]];
            if (![rounded isEqual:idStr] && ![TE5IDMap()[rounded] isEqual:idStr]) {
                if (TE5IDMap().count > 20000) [TE5IDMap() removeAllObjects];
                TE5IDMap()[rounded] = idStr;
                *changed = YES;
            }
        }
        for (id value in [object allValues]) TE5NoteRawIDs(value, depth + 1, budget, changed);
    } else if ([object isKindOfClass:NSArray.class]) {
        for (id value in object) TE5NoteRawIDs(value, depth + 1, budget, changed);
    }
}
static void TE5NoteRawResponse(id json) {
    if (!TE5IsTweetbot() || !json) return;
    NSUInteger budget = 30000;
    BOOL changed = NO;
    TE5NoteRawIDs(json, 0, &budget, &changed);
    TE5SaveIDMap(changed);
}
// statuses/show for an ID X does not know (a rounded ID with no map entry)
// answers 502 and Tweetbot retries every few seconds indefinitely. Remember
// recent failures and answer immediately instead of hitting the network.
static NSMutableDictionary *TE5FailedShows(void) {
    static NSMutableDictionary *failed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ failed = [NSMutableDictionary dictionary]; });
    return failed;
}
static NSString *TE5RealID(NSString *identifier) {
    if (![identifier isKindOfClass:NSString.class]) return identifier;
    return TE5IDMap()[identifier] ?: identifier;
}

// "Standard Quote" in Tweetbot's quote format settings is repurposed as a
// modern quote: the compose screen still shows "@user: text" comment, but
// at post time the quoted tweet is identified from the served-tweet cache
// and sent as a native quote (attachment_url). Unidentified quotes post
// in the classic format unchanged.
static void TE5ModernQuote(NSMutableDictionary *params) {
    NSString *status = params[@"status"];
    if (![status isKindOfClass:NSString.class] || status.length < 4) return;
    NSString *open = [status substringToIndex:1];
    if (![open isEqual:@"\""] && ![open isEqual:@"\u201c"]) return;
    if (![[status substringWithRange:NSMakeRange(1, 1)] isEqual:@"@"]) return;
    NSRange colon = [status rangeOfString:@": "];
    if (colon.location == NSNotFound || colon.location > 20) return;
    NSString *author = [status substringWithRange:NSMakeRange(2, colon.location - 2)];
    if (!author.length) return;
    NSRange close = [status rangeOfString:@"\"" options:NSBackwardsSearch];
    NSRange closeSmart = [status rangeOfString:@"\u201d" options:NSBackwardsSearch];
    if (closeSmart.location != NSNotFound &&
        (close.location == NSNotFound || closeSmart.location > close.location))
        close = closeSmart;
    if (close.location == NSNotFound || close.location <= NSMaxRange(colon)) return;
    NSString *quoted = [status substringWithRange:
        NSMakeRange(NSMaxRange(colon), close.location - NSMaxRange(colon))];
    NSString *comment = [[status substringFromIndex:NSMaxRange(close)]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSDictionary *best = nil;
    NSUInteger bestScore = 0;
    for (NSDictionary *entry in TE5TweetCache()) {
        if ([entry[@"user"] caseInsensitiveCompare:author] != NSOrderedSame) continue;
        NSString *text = entry[@"text"];
        NSUInteger score = 0;
        if ([text isEqual:quoted]) score = quoted.length + 1000;
        else if ([text hasPrefix:quoted] && quoted.length >= 8) score = quoted.length;
        else if ([quoted hasPrefix:text] && text.length >= 8) score = text.length;
        if (score > bestScore) { bestScore = score; best = entry; }
    }
    if (!best) {
        Log([NSString stringWithFormat:@"tweetbot quote not identified author=%@", author]);
        return;
    }
    params[@"status"] = comment;
    params[@"attachment_url"] = [NSString
        stringWithFormat:@"https://x.com/%@/status/%@", best[@"user"], best[@"id"]];
    Log([NSString stringWithFormat:@"tweetbot quote modernized id=%@", best[@"id"]]);
}

static IMP TE5OrigNameForQuoteFormat;
static id TE5NameForQuoteFormat(id self, SEL _cmd, int type) {
    id name = ((id (*)(id, SEL, int))TE5OrigNameForQuoteFormat)(self, _cmd, type);
    if ([name isEqual:@"標準の引用"] || [name isEqual:@"Standard Quote"])
        return @"現代の引用";
    return name;
}
static void TE5InstallQuoteLabel(void) {
    Class cls = NSClassFromString(@"PTHTweetbotSettingsController");
    Method method = cls ? class_getClassMethod(cls, @selector(nameForQuoteFormatType:)) : NULL;
    if (method)
        TE5OrigNameForQuoteFormat =
            method_setImplementation(method, (IMP)TE5NameForQuoteFormat);
}
static NSString *const TE5FakeRequestToken = @"TEFAKEREQUESTTOKEN";
typedef NS_ENUM(NSUInteger, TE5Shape) {
    TE5ShapeRaw = 0,
    TE5ShapeTweets,
    TE5ShapeTweet,
    TE5ShapeUser,
    TE5ShapeUsers,
    TE5ShapeUserSearch,
    TE5ShapeInternalSearch,
    TE5ShapeActivity,
    TE5ShapeRelated,
    TE5ShapeSummary,
    TE5ShapeFavorite,
    TE5ShapeUnfavorite,
    TE5ShapeRetweet,
    TE5ShapeDelete,
    TE5ShapeList,
    TE5ShapeTrends,
    TE5ShapeDMList,
    TE5ShapeDMSend,
    TE5ShapeDMDestroy,
    TE5ShapeMediaPost,
    TE5ShapeSuggestion,
    TE5ShapeConnect,
    TE5ShapePush
};
@interface TE5Route : NSObject
@property (nonatomic, assign) TE5Kind kind;
@property (nonatomic, assign) TE5Shape shape;
@property (nonatomic, copy) NSString *path, *identifier, *pageKey, *screenName, *operationName;
@property (nonatomic, strong) NSMutableDictionary *query;
@property (nonatomic, strong) id body;
@property (nonatomic, copy) NSString *contentType;
@property (nonatomic, assign) NSInteger status;
@property (nonatomic, assign) BOOL forceArray, needsUserID;
@end
@implementation TE5Route
@end

static NSString *TE5StripJSON(NSString *value) {
    for (NSString *suffix in @[ @".json", @".xml" ])
        if ([value hasSuffix:suffix]) return [value substringToIndex:value.length - suffix.length];
    return value;
}
static TE5Route *TE5Static(id body, NSInteger status) {
    TE5Route *route = [TE5Route new];
    route.kind = TE5KindStatic;
    route.body = body;
    route.status = status;
    return route;
}
static TE5Route *TE5Plan(NSString *path, TE5Shape shape, NSDictionary *params) {
    TE5Route *route = [TE5Route new];
    route.kind = TE5KindPlan;
    route.path = path;
    route.shape = shape;
    route.query = [params mutableCopy] ?: [NSMutableDictionary dictionary];
    return route;
}
// The signed-in user as last shaped, for follow activities' targets (a
// partial user there overwrites the app's copy of the account).
static NSMutableDictionary *TE5Viewers;
static void TE5RememberViewer(NSString *account, NSDictionary *user) {
    @synchronized(NSProcessInfo.class) {
        if (!TE5Viewers) TE5Viewers = [NSMutableDictionary dictionary];
        if (account && user) TE5Viewers[account] = user;
    }
}
static NSDictionary *TE5Viewer(NSString *account) {
    @synchronized(NSProcessInfo.class) {
        return account ? TE5Viewers[account] : nil;
    }
}

// 5.0.x parses some responses as a stream, so a key's meaning can depend on
// keys before it ("annotations" before "value" in related results, "type"
// before "data" in stories). Writes dictionaries with those keys first.
static void TE5AppendOrdered(NSMutableData *out, id value) {
    static NSArray *first;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        first = @[
            @"type", @"action", @"kind", @"resultType", @"groupName", @"score", @"annotations",
            @"created_at", @"max_position", @"min_position", @"sources", @"targets"
        ];
    });
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableArray *keys = [NSMutableArray array];
        for (NSString *key in first)
            if (value[key]) [keys addObject:key];
        for (NSString *key in [[value allKeys] sortedArrayUsingSelector:@selector(compare:)])
            if (![keys containsObject:key]) [keys addObject:key];
        [out appendBytes:"{" length:1];
        for (NSUInteger i = 0; i < keys.count; i++) {
            if (i) [out appendBytes:"," length:1];
            NSData *name = [NSJSONSerialization dataWithJSONObject:@[ keys[i] ]
                                                           options:0
                                                             error:NULL];
            [out appendData:[name subdataWithRange:NSMakeRange(1, name.length - 2)]];
            [out appendBytes:":" length:1];
            TE5AppendOrdered(out, value[keys[i]]);
        }
        [out appendBytes:"}" length:1];
    } else if ([value isKindOfClass:NSArray.class]) {
        [out appendBytes:"[" length:1];
        NSUInteger i = 0;
        for (id item in value) {
            if (i++) [out appendBytes:"," length:1];
            TE5AppendOrdered(out, item);
        }
        [out appendBytes:"]" length:1];
    } else {
        NSData *encoded = [NSJSONSerialization dataWithJSONObject:@[ value ?: NSNull.null ]
                                                          options:0
                                                            error:NULL];
        if (encoded.length >= 2)
            [out appendData:[encoded subdataWithRange:NSMakeRange(1, encoded.length - 2)]];
        else
            [out appendBytes:"null" length:4];
    }
}
static NSData *TE5OrderedJSON(id value) {
    NSMutableData *out = [NSMutableData data];
    TE5AppendOrdered(out, value);
    return out;
}

// NativeRequest (Compat/TECompat.m): web-session requests go
// to the native API host with the iPhone client bearer, except the few
// endpoints verified to need the web host. On the web host CreateTweet
// replies were refused with 226 ("looks automated"); the native host fixed it,
// and search there needs no x-client-transaction-id.
static NSString *const TE5NativeBearer =
    @"Bearer AAAAAAAAAAAAAAAAAAAAAAj4AQAAAAAAPraK64zCZ9CSzdLesbE7LB%2Bw4uE%3DVJQREvQNCZJNiz3rHO7lOXlkVOQkzzdsgu6wWgcazdMUaGoUGm";
static NSURLRequest *TE5NativeRoute(NSURLRequest *source) {
    NSString *host = source.URL.host.lowercaseString, *path = source.URL.path ?: @"";
    BOOL media = [host isEqual:@"upload.x.com"] && [path hasPrefix:@"/i/media/"];
    if (!media && !([host isEqual:@"x.com"] && [path hasPrefix:@"/i/api/"])) return source;
    if (![[source valueForHTTPHeaderField:@"Cookie"] length]) return source;
    NSString *method = source.HTTPMethod ?: @"GET";
    if ([method isEqual:@"GET"] && [path hasPrefix:@"/i/api/graphql/"] &&
        [@[ @"HomeTimeline", @"HomeLatestTimeline" ] containsObject:path.lastPathComponent])
        return source;
    // Endpoints verified to need the web contract (TESignedAccountAPIRequest,
    // TEUseWebRESTContract): api.x.com with the web bearer and a transaction id
    // when one can be made, otherwise the original web request.
    NSString *rest = [path hasPrefix:@"/i/api/1.1/"] ? [path substringFromIndex:6] : nil;
    BOOL fixedWeb = [@{
        @"/1.1/account/settings.json" : @"GET",
        @"/1.1/account/update_profile.json" : @"POST",
        @"/1.1/saved_searches/list.json" : @"GET"
    }[rest] isEqual:method];
    BOOL contractWeb = rest && TEUseWebRESTContract(rest, method);
    if (fixedWeb || contractWeb) {
        NSDictionary *material = T5HeaderCurrent(0);
        NSString *header = material ? T5ClientHeader(material, method, rest) : nil;
        if (header) {
            NSURLComponents *signedURL = [NSURLComponents componentsWithURL:source.URL
                                                    resolvingAgainstBaseURL:NO];
            signedURL.host = @"api.x.com";
            signedURL.path = rest;
            if (signedURL.URL) {
                NSMutableURLRequest *out = [source mutableCopy];
                out.URL = signedURL.URL;
                [out setValue:nil forHTTPHeaderField:@"Host"];
                [out setValue:header forHTTPHeaderField:@"x-client-transaction-id"];
                [out setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
                return out;
            }
        }
        if (fixedWeb) return source;
    }
    if ([path isEqual:@"/i/api/2/guide.json"]) return source;
    NSURLComponents *url = [NSURLComponents componentsWithURL:source.URL
                                      resolvingAgainstBaseURL:NO];
    if (media) {
        url.path = [@"/1.1/media/" stringByAppendingString:[path substringFromIndex:9]];
    } else {
        url.host = @"api.x.com";
        url.path = [path substringFromIndex:6];
    }
    if (!url.URL) return source;
    NSMutableURLRequest *out = [source mutableCopy];
    out.URL = url.URL;
    [out setValue:TE5NativeBearer forHTTPHeaderField:@"Authorization"];
    [out setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    for (NSString *name in @[
             @"Host", @"Origin", @"Referer", @"sec-fetch-site", @"sec-fetch-mode",
             @"sec-fetch-dest", @"x-client-transaction-id"
         ])
        [out setValue:nil forHTTPHeaderField:name];
    return out;
}

#include <mach/mach.h>
static double TE5ResidentMB(void) {
    struct task_basic_info info;
    mach_msg_type_number_t count = TASK_BASIC_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_BASIC_INFO, (task_info_t)&info, &count) != KERN_SUCCESS)
        return 0;
    return info.resident_size / 1048576.0;
}

// TEListLegacyTweet keeps only legacy fields; GraphQL keeps the card beside
// legacy (moves it back in TEInjectPollCards).
static NSDictionary *TE5WithCard(NSDictionary *out, id result) {
    if ([result isKindOfClass:NSDictionary.class] &&
        [result[@"tweet"] isKindOfClass:NSDictionary.class])
        result = result[@"tweet"];
    NSDictionary *card = [result isKindOfClass:NSDictionary.class] ? result[@"card"] : nil;
    if (![card isKindOfClass:NSDictionary.class] || out[@"card"]) return out;
    NSMutableDictionary *copy = [out mutableCopy];
    copy[@"card"] = card;
    return copy;
}
static NSDictionary *TE5LegacyTweet(id result) {
    NSDictionary *out = TEListLegacyTweet(result);
    if (!out) return nil;
    out = TE5WithCard(out, result);
    if ([result isKindOfClass:NSDictionary.class] &&
        [result[@"tweet"] isKindOfClass:NSDictionary.class])
        result = result[@"tweet"];
    NSDictionary *retweetResult = [result isKindOfClass:NSDictionary.class]
                                      ? result[@"legacy"][@"retweeted_status_result"][@"result"]
                                      : nil;
    if ([out[@"retweeted_status"] isKindOfClass:NSDictionary.class] &&
        [retweetResult isKindOfClass:NSDictionary.class]) {
        NSDictionary *retweet = TE5WithCard(out[@"retweeted_status"], retweetResult);
        if (retweet != out[@"retweeted_status"]) {
            NSMutableDictionary *copy = [out mutableCopy];
            copy[@"retweeted_status"] = retweet;
            out = copy;
        }
    }
    return out;
}

#import "T5Direct.h"

static NSArray *TE5SuggestionTable(void) {
    return @[
        @{@"slug" : @"news", @"name" : @"ニュース", @"query" : @"ニュース"},
        @{@"slug" : @"sports", @"name" : @"スポーツ", @"query" : @"スポーツ"},
        @{@"slug" : @"entertainment", @"name" : @"エンターテインメント", @"query" : @"芸能"},
        @{@"slug" : @"music", @"name" : @"音楽", @"query" : @"音楽"},
        @{@"slug" : @"technology", @"name" : @"テクノロジー", @"query" : @"テクノロジー"},
        @{@"slug" : @"games", @"name" : @"ゲーム", @"query" : @"ゲーム"},
        @{@"slug" : @"anime", @"name" : @"アニメ・マンガ", @"query" : @"アニメ"},
        @{@"slug" : @"apple", @"name" : @"Apple", @"query" : @"Apple"},
    ];
}
static NSDictionary *TE5SuggestionCategory(NSString *slug) {
    for (NSDictionary *category in TE5SuggestionTable())
        if ([category[@"slug"] isEqual:slug]) return category;
    return nil;
}
static NSArray *TE5SuggestionCategories(void) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *category in TE5SuggestionTable())
        [out addObject:@{@"name" : category[@"name"], @"slug" : category[@"slug"], @"size" : @20}];
    return out;
}
static NSDictionary *TE5EmptyDiscovery(void) {
    return @{
        @"statuses" : @[],
        @"stories" : @[],
        @"related_queries" : @[],
        @"spelling_corrections" : @[]
    };
}

static TE5Route *TE5RouteFor(NSURLRequest *request, NSDictionary *params) {
    NSString *host = request.URL.host.lowercaseString, *path = request.URL.path ?: @"",
             *method = request.HTTPMethod.uppercaseString ?: @"GET";
    if (TE5IsBridgeHost(host)) host = @"api.twitter.com";
    if ([host isEqual:@"mobile.twitter.com"]) return TE5Static(@{}, 200);
    if ([host isEqual:@"userstream.twitter.com"])
        return TE5Static(T5Error(34, @"Sorry, that page does not exist"), 404);
    if ([path isEqual:@"/oauth/access_token"]) {
        TE5Route *route = [TE5Route new];
        route.kind = TE5KindLogin;
        return route;
    }
    if (TE5IsTweetbot() && [host isEqual:@"push.tapbots.com"] &&
        [path hasSuffix:@"/oauth/request_token"]) {
        // Tweetbot asks Tapbots' (now dead) server for a request token and
        // expects JSON. The token is never validated: the authorize page
        // below is ours too.
        return TE5Static(@{
            @"oauth_token" : TE5FakeRequestToken,
            @"oauth_token_secret" : @"TEFAKESECRET",
            @"oauth_callback_confirmed" : @"true"
        }, 200);
    }
    if (TE5IsTweetbot() && [path isEqual:@"/oauth/authorize"]) {
        // Tweetbot shows this in a web view and intercepts any tweetbot://
        // URL, passing its query dictionary to the access_token exchange.
        // So the "authorize page" is an auth_token paste form that redirects
        // to tweetbot:// with the token as oauth_verifier.
        TE5Route *route = [TE5Route new];
        route.kind = TE5KindRaw;
        route.status = 200;
        route.contentType = @"text/html; charset=utf-8";
        route.body = [NSString stringWithFormat:
            @"<html><head><meta name=viewport content='width=device-width,initial-scale=1'>"
            @"<style>body{font-family:sans-serif;padding:16px}input{width:100%%;font-size:16px}"
            @"button{width:100%%;font-size:18px;padding:10px;margin-top:12px}</style></head><body>"
            @"<h3>TweetbotEnabler</h3>"
            @"<p>x.com の Cookie <b>auth_token</b> を貼り付けてください。</p>"
            @"<input id=t type=text autocapitalize=off autocorrect=off placeholder=auth_token>"
            @"<button onclick=go()>ログイン</button>"
            @"<script>function go(){var v=document.getElementById('t').value.replace(/\\s+/g,'');"
            @"location.href='tweetbot://oauth?oauth_token=%@&oauth_verifier='+encodeURIComponent(v);}"
            @"</script></body></html>", TE5FakeRequestToken];
        return route;
    }
    if (TE5IsTweetbot() && [host isEqual:@"tapbots.net"]) {
        // Dead configuration endpoint: answer an empty plist so Tweetbot
        // keeps its built-in defaults instead of retrying.
        TE5Route *route = [TE5Route new];
        route.kind = TE5KindRaw;
        route.status = 200;
        route.contentType = @"text/xml; charset=utf-8";
        route.body = @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
                     @"<plist version=\"1.0\"><dict/></plist>";
        return route;
    }
    if ([path isEqual:@"/scribe"] || [path hasPrefix:@"/scribe/"]) return TE5Static(@{}, 200);
    NSString *rel = nil;
    if ([path hasPrefix:@"/1/"])
        rel = [path substringFromIndex:3];
    else if ([path hasPrefix:@"/i/"])
        rel = [path substringFromIndex:1];
    else if ([path hasPrefix:@"/1.1/"])
        rel = [path substringFromIndex:5];
    else
        return TE5Static(T5Error(34, @"Sorry, that page does not exist"), 404);
    NSString *name = TE5StripJSON(rel);
    NSArray *parts = [name componentsSeparatedByString:@"/"];
    NSString *last = parts.lastObject;
    NSMutableDictionary *p = [params mutableCopy];
    if ([name isEqual:@"statuses/update_with_media"])
        return TE5Plan(@"/1.1/statuses/update.json", TE5ShapeMediaPost, p);

    // Timelines
    if ([name isEqual:@"statuses/home_timeline"] || [name isEqual:@"statuses/friends_timeline"] ||
        [name isEqual:@"statuses/following_timeline"]) {
        TE5Route *r = TE5Plan(@"/1.1/statuses/home_timeline.json", TE5ShapeTweets, p);
        r.pageKey = @"home";
        r.forceArray = YES;
        return r;
    }
    if ([name isEqual:@"statuses/mentions"] || [name isEqual:@"statuses/mentions_timeline"]) {
        TE5Route *r = TE5Plan(@"/1.1/statuses/mentions_timeline.json", TE5ShapeTweets, p);
        r.pageKey = @"mentions";
        r.forceArray = YES;
        return r;
    }
    if ([name isEqual:@"statuses/user_timeline"] || [name hasPrefix:@"statuses/user_timeline/"]) {
        if (parts.count == 3) {
            if (TECoreIdentifier(last))
                p[@"user_id"] = last;
            else
                p[@"screen_name"] = last;
        }
        TE5Route *r = TE5Plan(@"/1.1/statuses/user_timeline.json", TE5ShapeTweets, p);
        r.pageKey = @"user";
        r.forceArray = YES;
        r.needsUserID = YES;
        return r;
    }
    if ([name isEqual:@"statuses/media_timeline"]) {
        TE5Route *r = TE5Plan(@"/1.1/timeline/media/%@.json", TE5ShapeTweets, p);
        r.pageKey = @"media";
        r.forceArray = YES;
        r.needsUserID = YES;
        return r;
    }
    if ([method isEqual:@"GET"] &&
        ([name isEqual:@"favorites"] ||
         ([name hasPrefix:@"favorites/"] && parts.count == 2 && ![last isEqual:@"toptweets"]))) {
        if (parts.count == 2 && ![last isEqual:@"list"]) {
            if (TECoreIdentifier(last))
                p[@"user_id"] = last;
            else
                p[@"screen_name"] = last;
        }
        if (!p[@"user_id"] && p[@"id"]) {
            if (TECoreIdentifier(p[@"id"]))
                p[@"user_id"] = p[@"id"];
            else
                p[@"screen_name"] = p[@"id"];
            [p removeObjectForKey:@"id"];
        }
        TE5Route *r = TE5Plan(@"/1.1/favorites/list.json", TE5ShapeTweets, p);
        r.pageKey = @"likes";
        r.forceArray = YES;
        r.needsUserID = YES;
        return r;
    }
    if ([name isEqual:@"favorites/toptweets"]) return TE5Static(@[], 200);

    // Tweet actions
    if ([name isEqual:@"statuses/update"])
        return TE5Plan(@"/1.1/statuses/update.json", TE5ShapeTweet, p);
    if ([name hasPrefix:@"favorites/create/"] || [name isEqual:@"favorites/create"]) {
        NSString *ident = parts.count == 3 ? last : p[@"id"];
        p[@"id"] = ident ?: @"";
        TE5Route *r = TE5Plan(@"/1.1/favorites/create.json", TE5ShapeFavorite, p);
        r.identifier = ident;
        return r;
    }
    if ([name hasPrefix:@"favorites/destroy/"] || [name isEqual:@"favorites/destroy"]) {
        NSString *ident = parts.count == 3 ? last : p[@"id"];
        p[@"id"] = ident ?: @"";
        TE5Route *r = TE5Plan(@"/1.1/favorites/destroy.json", TE5ShapeUnfavorite, p);
        r.identifier = ident;
        return r;
    }
    if ([name hasPrefix:@"statuses/retweet/"]) {
        TE5Route *r = TE5Plan([NSString stringWithFormat:@"/1.1/statuses/retweet/%@.json", last],
                              TE5ShapeRetweet, p);
        r.identifier = last;
        return r;
    }
    if ([name hasPrefix:@"statuses/destroy/"]) {
        TE5Route *r = TE5Plan([NSString stringWithFormat:@"/1.1/statuses/destroy/%@.json", last],
                              TE5ShapeDelete, p);
        r.identifier = last;
        return r;
    }
    if ([name hasPrefix:@"statuses/show/"] || [name isEqual:@"statuses/show"]) {
        NSString *ident = parts.count == 3 ? last : p[@"id"];
        TE5Route *r =
            TE5Plan([NSString stringWithFormat:@"/1.1/statuses/show/%@.json", ident ?: @""],
                    TE5ShapeTweet, p);
        r.identifier = ident;
        return r;
    }
    if ([name hasPrefix:@"related_results/show/"]) {
        p[@"id"] = last;
        TE5Route *r = TE5Plan(@"/1.1/conversation/show.json", TE5ShapeRelated, p);
        r.identifier = last;
        r.forceArray = YES;
        return r;
    }
    if ([name hasPrefix:@"i/statuses/"] && [name hasSuffix:@"/activity/summary"] &&
        parts.count == 5) {
        TE5Route *r = TE5Plan([NSString stringWithFormat:@"/1.1/statuses/show/%@.json", parts[2]],
                              TE5ShapeSummary, p);
        r.identifier = parts[2];
        return r;
    }
    if ([name hasPrefix:@"statuses/"] && [name hasSuffix:@"/activity"] && parts.count == 3)
        return TE5Static(
            @{
                @"favoriters" : @[],
                @"favoriters_count" : @"0",
                @"repliers" : @[],
                @"repliers_count" : @"0",
                @"retweeters" : @[],
                @"retweeters_count" : @"0"
            },
            200);

    // Users
    if ([name isEqual:@"account/verify_credentials"])
        return TE5Plan(@"/1.1/account/verify_credentials.json", TE5ShapeUser, p);
    if ([name isEqual:@"users/show"] || [name hasPrefix:@"users/show/"]) {
        if (parts.count == 3) {
            if (TECoreIdentifier(last))
                p[@"user_id"] = last;
            else
                p[@"screen_name"] = last;
        }
        if (!p[@"user_id"] && !p[@"screen_name"] && p[@"id"]) {
            if (TECoreIdentifier(p[@"id"]))
                p[@"user_id"] = p[@"id"];
            else
                p[@"screen_name"] = p[@"id"];
        }
        return TE5Plan(@"/1.1/users/show.json", TE5ShapeUser, p);
    }
    if ([name isEqual:@"users/lookup"]) return TE5Plan(@"/1.1/users/lookup.json", TE5ShapeUsers, p);
    // Suggested-user categories: 7.29.1 still reads /1.1/users/suggestions
    // (REST contracts), so ask X first; a people search per
    // fixed category is only the fallback.
    if ([name isEqual:@"users/recommendations"]) {
        // Passed through, X answers 500 about half the time; the Connect tab is steady.
        TE5Route *route = TE5Plan(@"/1.1/users/recommendations.json", TE5ShapeConnect, p);
        route.pageKey = @"recommendations";
        return route;
    }
    if (([name isEqual:@"users/suggestions"] || [name hasPrefix:@"users/suggestions/"]) &&
        !p[@"te5_fallback"]) {
        // /1.1/users/suggestions answers 404 now. X's Connect tab (Who to follow)
        // gives "For you" and "Similar to <followed account>" modules instead.
        TE5Route *route = TE5Plan(@"/1.1/users/suggestions.json", TE5ShapeConnect, p);
        route.identifier = parts.count >= 3 ? parts[2] : nil;
        route.screenName = parts.count > 3 ? @"members" : @"";
        return route;
    }
    [p removeObjectForKey:@"te5_fallback"];
    if ([name isEqual:@"users/suggestions"]) return TE5Static(TE5SuggestionCategories(), 200);
    if ([name hasPrefix:@"users/suggestions/"] && parts.count >= 3) {
        NSDictionary *category = TE5SuggestionCategory(parts[2]);
        if (!category) return TE5Static(T5Error(34, @"Sorry, that page does not exist"), 404);
        NSMutableDictionary *q = [p mutableCopy];
        q[@"q"] = category[@"query"];
        q[@"tweet_search_mode"] = @"users";
        q[@"count"] = @"20";
        TE5Route *r = TE5Plan(@"/1.1/search/universal.json", TE5ShapeSuggestion, q);
        r.forceArray = YES;
        r.identifier = parts[2];
        r.screenName = parts.count > 3 ? @"members" : @"";
        return r;
    }
    if ([name isEqual:@"users/search"]) {
        p[@"tweet_search_mode"] = @"users";
        TE5Route *r = TE5Plan(@"/1.1/search/universal.json", TE5ShapeUserSearch, p);
        r.forceArray = YES;
        return r;
    }

    // Search, discover, activity
    if ([name isEqual:@"i/search"] || [name isEqual:@"search"]) {
        if (p[@"rpp"] && !p[@"count"]) p[@"count"] = p[@"rpp"];
        if ([p[@"result_type"] isEqual:@"recent"] || [p[@"f"] isEqual:@"realtime"] ||
            [p[@"filter"] isEqual:@"realtime"])
            p[@"tweet_search_mode"] = @"live";
        TE5Route *r = TE5Plan(@"/1.1/search/universal.json", TE5ShapeInternalSearch, p);
        r.forceArray = YES;
        r.pageKey = [@"search-" stringByAppendingString:p[@"q"] ?: @""];
        return r;
    }
    if ([name isEqual:@"i/discovery"]) {
        TE5Route *r = TE5Plan(@"/2/guide.json", TE5ShapeTrends, @{});
        r.pageKey = @"stories";
        return r;
    }
    if ([name isEqual:@"i/activity/about_me"] || [name isEqual:@"activity/about_me"]) {
        TE5Route *r = TE5Plan(@"/1.1/statuses/mentions_timeline.json", TE5ShapeActivity, p);
        r.forceArray = YES;
        return r;
    }
    if ([name hasPrefix:@"i/activity/"] || [name hasPrefix:@"activity/"])
        return TE5Static(@[], 200);
    if ([name hasPrefix:@"trends/"] && ![name isEqual:@"trends/available"]) {
        TE5Route *r = TE5Plan(@"/2/guide.json", TE5ShapeTrends, @{});
        return r;
    }
    if ([name hasPrefix:@"trends/"]) {
        if ([name isEqual:@"trends/available"])
            return TE5Static(@[ @{
                                 @"name" : @"Worldwide",
                                 @"woeid" : @1,
                                 @"placeType" : @{@"name" : @"Supername", @"code" : @19},
                                 @"country" : @"",
                                 @"url" : @"http://where.yahooapis.com/v1/place/1"
                             } ],
                             200);
        return TE5Static(T5EmptyTrends(), 200);
    }

    // Account, client configuration
    if ([name isEqual:@"account/settings"]) return TE5Static(@"settings", 200);
    if ([name isEqual:@"help/configuration"]) return TE5Static(T5Configuration(), 200);
    if ([name hasPrefix:@"account/push_destinations"] ||
        [name hasPrefix:@"account/apple_push_destinations"]) {
        // 5.0.x registers its APNs token here; X now takes it the way 7.29.1
        // sends it (notifications/settings/login.json).
        if ([method isEqual:@"POST"] && [p[@"token"] isKindOfClass:NSString.class] &&
            [p[@"token"] length])
            return TE5Plan(@"/1.1/notifications/settings/login.json", TE5ShapePush, p);
        NSDictionary *saved =
            [NSUserDefaults.standardUserDefaults dictionaryForKey:@"TweetEnablerLegacyPush"];
        return TE5Static(saved[@"destination"] ?: @{}, 200);
    }
    if ([name isEqual:@"account/rate_limit_status"])
        return TE5Static(
            @{
                @"remaining_hits" : @350,
                @"hourly_limit" : @350,
                @"reset_time_in_seconds" : @((long long)NSDate.date.timeIntervalSince1970 + 3600)
            },
            200);
    if ([name hasPrefix:@"promoted_content/"]) return TE5Static(@{}, 200);
    if ([name hasPrefix:@"promoted_tweets/"]) return TE5Static(@[], 200);
    if ([name isEqual:@"direct_messages"] || [name isEqual:@"direct_messages/sent"]) {
        TE5Route *r = TE5Plan(@"/1.1/dm/inbox_initial_state.json", TE5ShapeDMList, p);
        r.pageKey = [name isEqual:@"direct_messages"] ? @"dm-received" : @"dm-sent";
        return r;
    }
    if ([name isEqual:@"direct_messages/new"]) {
        TE5Route *r = TE5Plan(@"/1.1/dm/new2.json", TE5ShapeDMSend, p);
        return r;
    }
    if ([name hasPrefix:@"direct_messages/destroy/"]) {
        p[@"dm_id"] = last;
        TE5Route *r = TE5Plan(@"/1.1/dm/destroy.json", TE5ShapeDMDestroy, p);
        r.identifier = last;
        return r;
    }
    if ([name hasPrefix:@"direct_messages"]) return TE5Static(@[], 200);

    // List timelines and members: GraphQL through the shared ListCompat adapter.
    if ([method isEqual:@"GET"] &&
        ([name isEqual:@"lists/statuses"] || [name isEqual:@"lists/members"])) {
        TE5Route *r = TE5Plan([NSString stringWithFormat:@"/1.1/%@.json", name], TE5ShapeList, p);
        return r;
    }

    // Same-named v1.1 REST endpoints (friendships, blocks, lists, saved searches...)
    NSString *mapped = name;
    if ([name isEqual:@"statuses/followers"] || [name isEqual:@"followers"])
        mapped = @"followers/list";
    else if ([name isEqual:@"statuses/friends"] || [name isEqual:@"friends"])
        mapped = @"friends/list";
    else if ([name isEqual:@"i/device_following/ids"])
        mapped = @"friends/ids";
    else if ([name isEqual:@"i/search/typeahead"])
        mapped = @"search/typeahead";
    else if ([name isEqual:@"lists"])
        mapped = @"lists/list";
    else if ([name isEqual:@"saved_searches"])
        mapped = @"saved_searches/list";
    else if ([name isEqual:@"blocks/blocking/ids"])
        mapped = @"blocks/ids";
    else if ([name isEqual:@"report_spam"])
        mapped = @"users/report_spam";
    TE5Route *route = [TE5Route new];
    route.kind = TE5KindPass;
    route.path = [NSString stringWithFormat:@"/1.1/%@.json", mapped];
    route.query = p;
    route.shape = TE5ShapeRaw;
    return route;
}

static NSString *TE5Encode(NSString *value) {
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet alphanumericCharacterSet];
    [allowed addCharactersInString:@"-._~"];
    // alphanumericCharacterSet includes non-ASCII letters; percent-encode those via UTF-8.
    const char *bytes = value.UTF8String ?: "";
    NSMutableString *out = [NSMutableString string];
    for (const unsigned char *c = (const unsigned char *)bytes; *c; c++) {
        if (*c < 0x80 && [allowed characterIsMember:*c])
            [out appendFormat:@"%c", *c];
        else
            [out appendFormat:@"%%%02X", *c];
    }
    return out;
}
static NSMutableURLRequest *TE5Rewrite(NSURLRequest *source, TE5Route *route, NSString *account,
                                       NSData *body) {
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSString *key in [route.query.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        id value = route.query[key];
        if (![value isKindOfClass:NSString.class]) value = [value description];
        if ([key hasPrefix:@"oauth_"]) continue;
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", TE5Encode(key), TE5Encode(value)]];
    }
    NSString *url = [@"https://api.twitter.com" stringByAppendingString:route.path];
    if (pairs.count)
        url = [url stringByAppendingFormat:@"?%@", [pairs componentsJoinedByString:@"&"]];
    NSMutableURLRequest *request = [source mutableCopy];
    request.URL = [NSURL URLWithString:url];
    if (!request.URL) return nil;
    [request setValue:TE5Authorization(account) forHTTPHeaderField:@"Authorization"];
    request.HTTPBodyStream = nil;
    if (body.length) {
        request.HTTPBody = body;
        [NSURLProtocol setProperty:body forKey:TECoreOriginalBodyKey inRequest:request];
    }
    return request;
}

#pragma mark - protocol

@interface TE5Protocol : NSURLProtocol
@property (nonatomic, strong) NSThread *clientThread;
@property (nonatomic, copy) NSArray *clientModes;
@property (nonatomic, strong) NSOperationQueue *queue;
@property (nonatomic, strong) TE5Route *route;
@property (nonatomic, strong) TECorePlan *plan;
@property (nonatomic, strong) NSDictionary *session;
@property (nonatomic, strong) NSData *body;
@property (nonatomic, copy) NSString *account, *scope;
@property (atomic, assign) BOOL stopped, finished;
@property (atomic, assign) CFAbsoluteTime startedAt, networkTime;
@property (atomic, assign) NSUInteger rawBytes, requestCount;
@end

@implementation TE5Protocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    if ([[request valueForHTTPHeaderField:@"X-TweetEnabler-Internal"] isEqual:@"1"]) return NO;
    id enabled = TE5Preferences()[@"enabled"];
    if ([enabled respondsToSelector:@selector(boolValue)] && ![enabled boolValue]) return NO;
    NSString *host = request.URL.host.lowercaseString, *path = request.URL.path ?: @"";
    if (getenv("TE5_TRACE") ||
        [NSFileManager.defaultManager
            fileExistsAtPath:@"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.trace"])
        Log([NSString stringWithFormat:@"legacy5 trace %@ %@://%@%@", request.HTTPMethod,
                                       request.URL.scheme, host, path]);
    if ([host isEqual:@"mobile.twitter.com"])
        return [path hasPrefix:@"/ios/decider"] || [path hasPrefix:@"/mobile_client_api"];
    if (TE5IsBridgeHost(host)) {
        if ([path isEqual:@"/oauth/access_token"])
            return TEWebSessionInput(TE5FormValue(request.HTTPBody, @"x_auth_password")) != nil;
        return TECoreAccount(request) != nil;
    }
    if (TE5IsTweetbot() &&
        (([host isEqual:@"push.tapbots.com"] && [path hasSuffix:@"/oauth/request_token"]) ||
         [host isEqual:@"tapbots.net"]))
        return YES;
    if (![@[ @"api.twitter.com", @"upload.twitter.com", @"userstream.twitter.com" ]
            containsObject:host])
        return NO;
    if ([path isEqual:@"/oauth/access_token"]) return YES;
    if (TE5IsTweetbot() && [path isEqual:@"/oauth/authorize"]) return YES;
    BOOL accepted = TE5AccountForRequest(request) != nil;
    if (!accepted) Log([NSString stringWithFormat:@"legacy5 skip (no login) %@", path]);
    return accepted;
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)te5_run:(dispatch_block_t)block {
    block();
}
- (void)te5_onClient:(dispatch_block_t)block {
    NSThread *thread = self.clientThread;
    if (!thread) {
        block();
        return;
    }
    [self performSelector:@selector(te5_run:)
                 onThread:thread
               withObject:[block copy]
            waitUntilDone:NO
                    modes:self.clientModes];
}
- (void)te5_deliverData:(NSData *)data status:(NSInteger)status contentType:(NSString *)type {
    if (self.finished) return;
    self.finished = YES;
    CFAbsoluteTime total = self.startedAt ? CFAbsoluteTimeGetCurrent() - self.startedAt : 0;
    Log([NSString
        stringWithFormat:
            @"legacy5 result path=%@ shape=%lu status=%ld bytes=%lu raw=%lu requests=%lu total_ms=%.0f net_ms=%.0f work_ms=%.0f rss_mb=%.1f",
            self.request.URL.path, (unsigned long)self.route.shape, (long)status,
            (unsigned long)data.length, (unsigned long)self.rawBytes,
            (unsigned long)self.requestCount, total * 1000, self.networkTime * 1000,
            MAX(0, total - self.networkTime) * 1000, TE5ResidentMB()]);
    NSDictionary *headers = @{
        @"Content-Type" : type ?: @"application/json;charset=utf-8",
        @"Content-Length" : [NSString stringWithFormat:@"%lu", (unsigned long)data.length],
        @"X-Rate-Limit-Limit" : @"180",
        @"X-Rate-Limit-Remaining" : @"179",
        @"X-Rate-Limit-Reset" :
            [NSString stringWithFormat:@"%lld",
                      (long long)NSDate.date.timeIntervalSince1970 + 900]
    };
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL
                                                              statusCode:status
                                                             HTTPVersion:@"HTTP/1.1"
                                                            headerFields:headers];
    [self te5_onClient:^{
        if (self.stopped) return;
        [self.client URLProtocol:self
              didReceiveResponse:response
              cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        if (data.length) [self.client URLProtocol:self didLoadData:data];
        [self.client URLProtocolDidFinishLoading:self];
    }];
}
- (void)te5_deliverJSON:(id)object status:(NSInteger)status {
    if (TE5IsTweetbot() && object) {
        BOOL changed = NO;
        TE5NoteIDs(object, 0, &changed);
        TE5SaveIDMap(changed);
    }
    NSData *encoded = object && [NSJSONSerialization isValidJSONObject:object]
                          ? [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL]
                          : nil;
    if (encoded) {
        [self te5_deliverData:encoded status:status contentType:nil];
        return;
    }
    NSData *data = object && [NSJSONSerialization isValidJSONObject:object]
                       ? [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL]
                       : nil;
    if (!data) {
        NSString *what = [[object description] stringByReplacingOccurrencesOfString:@"\n"
                                                                         withString:@" "];
        Log([NSString stringWithFormat:@"legacy5 invalid JSON object class=%@ %@",
                                       NSStringFromClass([object class]),
                                       what.length > 300 ? [what substringToIndex:300] : what]);
        data = [NSJSONSerialization dataWithJSONObject:T5Error(131, @"Internal error")
                                               options:0
                                                 error:NULL],
        status = 500;
    }
    [self te5_deliverData:data status:status contentType:nil];
}
- (void)te5_fail:(NSInteger)status code:(NSInteger)code message:(NSString *)message {
    if (status == 502 && TE5IsTweetbot() && self.route.identifier &&
        [self.request.URL.path containsString:@"/statuses/show/"])
        TE5FailedShows()[self.route.identifier] = NSDate.date;
    [self te5_deliverJSON:T5Error(code, message) status:status];
}
- (void)te5_failError:(NSError *)error {
    if (self.finished) return;
    self.finished = YES;
    Log([NSString stringWithFormat:@"legacy5 transport path=%@ error=%ld", self.request.URL.path,
                                   (long)error.code]);
    [self te5_onClient:^{
        if (!self.stopped) [self.client URLProtocol:self didFailWithError:error];
    }];
}

- (void)te5_send:(NSURLRequest *)request
      completion:(void (^)(NSData *, NSHTTPURLResponse *, NSError *))completion {
    if (self.stopped) return;
    request = TE5NativeRoute(request);
    // X web endpoints want x-client-transaction-id (SearchTimeline answers 404 without it).
    NSString *host = request.URL.host.lowercaseString;
    if ([host isEqual:@"x.com"] && ![request valueForHTTPHeaderField:@"x-client-transaction-id"]) {
        NSString *path = [NSURLComponents componentsWithURL:request.URL resolvingAgainstBaseURL:NO]
                             .percentEncodedPath;
        // Search and GraphQL writes need it (7.29.1 sends it on both); with it,
        // notifications/all.json answers no entries, so nothing else gets it.
        BOOL write = [request.HTTPMethod isEqual:@"POST"] &&
                     [path rangeOfString:@"/graphql/"].location != NSNotFound;
        if ([path rangeOfString:@"/SearchTimeline"].location == NSNotFound && !write) goto plain;
        NSDictionary *material = T5HeaderCurrent(0);
        NSMutableURLRequest *signed_ = [request mutableCopy];
        if (material) {
            NSString *header = T5ClientHeader(material, request.HTTPMethod ?: @"GET", path);
            if (header) [signed_ setValue:header forHTTPHeaderField:@"x-client-transaction-id"];
            [self te5_send:signed_ completion:completion];
            return;
        }
        if ([path rangeOfString:@"/SearchTimeline"].location != NSNotFound || write) {
            __weak TE5Protocol *weakSelf = self;
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                NSDictionary *waited = T5HeaderCurrent(25);
                TE5Protocol *owner = weakSelf;
                if (!owner || owner.stopped) return;
                NSString *header =
                    waited ? T5ClientHeader(waited, request.HTTPMethod ?: @"GET", path) : nil;
                Log([NSString stringWithFormat:@"legacy5 header for search=%d", header != nil]);
                if (header)
                    [signed_ setValue:header forHTTPHeaderField:@"x-client-transaction-id"];
                else
                    [signed_ setValue:@"" forHTTPHeaderField:@"x-client-transaction-id"];
                [owner te5_send:signed_ completion:completion];
            });
            return;
        }
    }
plain:;
    NSMutableURLRequest *outgoing = [request mutableCopy];
    [outgoing setValue:@"1" forHTTPHeaderField:@"X-TweetEnabler-Internal"];
    outgoing.HTTPShouldHandleCookies = NO;
    if (outgoing.timeoutInterval < 30) outgoing.timeoutInterval = 30;
    __weak TE5Protocol *weakSelf = self;
    CFAbsoluteTime sentAt = CFAbsoluteTimeGetCurrent();
    [NSURLConnection
        sendAsynchronousRequest:outgoing
                          queue:self.queue
              completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
                  TE5Protocol *owner = weakSelf;
                  if (!owner || owner.stopped || owner.finished) return;
                  @synchronized(owner) {
                      owner.networkTime += CFAbsoluteTimeGetCurrent() - sentAt;
                      owner.rawBytes += data.length;
                      owner.requestCount++;
                  }
                  NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class]
                                                ? (NSHTTPURLResponse *)response
                                                : nil;
                  if (http && !error) [owner te5_refreshCSRF:http];
                  if (error) {
                      NSError *under = error.userInfo[NSUnderlyingErrorKey];
                      Log([NSString
                          stringWithFormat:
                              @"legacy5 send error host=%@ path=%@ code=%ld under=%@/%ld stream=%@",
                              outgoing.URL.host, outgoing.URL.path, (long)error.code, under.domain,
                              (long)under.code, error.userInfo[@"_kCFStreamErrorCodeKey"]]);
                  }
                  completion(data, http, error);
              }];
}
- (void)te5_refreshCSRF:(NSHTTPURLResponse *)response {
    NSString *csrf = TECoreResponseCSRF(response);
    if (!csrf || !self.account || !self.session || [self.session[@"ct0"] isEqual:csrf]) return;
    NSMutableDictionary *updated = [self.session mutableCopy];
    updated[@"ct0"] = csrf;
    if (TEWebSessionSave(self.account, updated)) self.session = updated;
}

- (NSData *)te5_readBody {
    if (self.request.HTTPBody) return self.request.HTTPBody;
    NSInputStream *stream = self.request.HTTPBodyStream;
    if (!stream) return nil;
    NSMutableData *data = [NSMutableData data];
    uint8_t buffer[16384];
    [stream open];
    while (data.length <= 8 * 1024 * 1024) {
        NSInteger read = [stream read:buffer maxLength:sizeof(buffer)];
        if (read <= 0) break;
        [data appendBytes:buffer length:(NSUInteger)read];
    }
    [stream close];
    return data;
}
static void TE5ParseForm(NSString *form, NSMutableDictionary *values) {
    // '+' means space only before percent-decoding, so %2B survives as '+'.
    for (NSString *piece in [form componentsSeparatedByString:@"&"]) {
        NSRange split = [piece rangeOfString:@"="];
        if (!piece.length || split.location == NSNotFound) continue;
        NSString *key = [[[piece substringToIndex:split.location]
            stringByReplacingOccurrencesOfString:@"+"
                                      withString:@" "] stringByRemovingPercentEncoding];
        NSString *value = [[[piece substringFromIndex:split.location + 1]
            stringByReplacingOccurrencesOfString:@"+"
                                      withString:@" "] stringByRemovingPercentEncoding];
        if (key && value) values[key] = value;
    }
}
- (NSDictionary *)te5_parameters {
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    NSString *query = [NSURLComponents componentsWithURL:self.request.URL
                                 resolvingAgainstBaseURL:NO]
                          .percentEncodedQuery;
    if (query.length) TE5ParseForm(query, values);
    NSString *type = [self.request valueForHTTPHeaderField:@"Content-Type"];
    if (self.body.length && self.body.length <= 2 * 1024 * 1024 &&
        (!type || [type hasPrefix:@"application/x-www-form-urlencoded"])) {
        NSString *form = [[NSString alloc] initWithData:self.body encoding:NSUTF8StringEncoding];
        if (form) TE5ParseForm(form, values);
    }
    if (TE5IsTweetbot() && self.body.length && self.body.length <= 2 * 1024 * 1024 &&
        [type hasPrefix:@"multipart/form-data"]) {
        // Tweetbot's PTHURLRequest sends postDictionary as multipart; the
        // official app never does, so Legacy5 only parsed form bodies and
        // favorites/create lost its id. Text fields only, no file parts.
        NSRange marker = [type rangeOfString:@"boundary="];
        NSString *boundary = marker.location == NSNotFound
                                 ? nil
                                 : [[type substringFromIndex:NSMaxRange(marker)]
                                       componentsSeparatedByString:@";"]
                                       .firstObject;
        NSString *form = boundary.length
                             ? [[NSString alloc] initWithData:self.body
                                                     encoding:NSUTF8StringEncoding]
                             : nil;
        for (NSString *part in [form componentsSeparatedByString:
                                     [@"--" stringByAppendingString:boundary ?: @""]]) {
            if ([part rangeOfString:@"filename="].location != NSNotFound) continue;
            NSRange nameMark = [part rangeOfString:@"name=\""];
            NSRange split = [part rangeOfString:@"\r\n\r\n"];
            if (nameMark.location == NSNotFound || split.location == NSNotFound) continue;
            NSString *rest = [part substringFromIndex:NSMaxRange(nameMark)];
            NSRange quote = [rest rangeOfString:@"\""];
            if (quote.location == NSNotFound) continue;
            NSString *key = [rest substringToIndex:quote.location];
            NSString *value = [[part substringFromIndex:NSMaxRange(split)]
                stringByTrimmingCharactersInSet:
                    [NSCharacterSet characterSetWithCharactersInString:@"\r\n"]];
            if (key.length && value.length <= 65536) values[key] = value;
        }
    }
    if (TE5IsTweetbot() && [self.request.HTTPMethod isEqual:@"POST"])
        Log([NSString stringWithFormat:@"tweetbot post %@ type=%@ keys=%@",
                                       self.request.URL.path, type ?: @"-",
                                       [values.allKeys sortedArrayUsingSelector:@selector(compare:)]]);
    return values;
}

- (void)startLoading {
    self.startedAt = CFAbsoluteTimeGetCurrent();
    self.clientThread = NSThread.currentThread;
    NSMutableArray *modes = [NSMutableArray arrayWithObject:NSDefaultRunLoopMode];
    NSString *mode = NSRunLoop.currentRunLoop.currentMode;
    if (mode && ![mode isEqual:NSDefaultRunLoopMode]) [modes addObject:mode];
    self.clientModes = modes;
    self.queue = [NSOperationQueue new];
    self.queue.maxConcurrentOperationCount = 1;
    self.body = [self te5_readBody];
    NSDictionary *params = [self te5_parameters];
    if (TE5IsTweetbot()) {
        NSMutableDictionary *fixed = [params mutableCopy];
        for (NSString *key in @[
                 @"id", @"in_reply_to_status_id", @"in_reply_to_user_id", @"user_id",
                 @"since_id", @"max_id"
             ])
            if (fixed[key]) fixed[key] = TE5RealID(fixed[key]);
        if ([self.request.URL.path hasSuffix:@"/statuses/update.json"])
            TE5ModernQuote(fixed);
        params = fixed;
    }
    self.route = TE5RouteFor(self.request, params);
    if (TE5IsTweetbot() && self.route.identifier) {
        NSString *real = TE5RealID(self.route.identifier);
        if (![real isEqual:self.route.identifier]) {
            self.route.path = [self.route.path
                stringByReplacingOccurrencesOfString:self.route.identifier
                                          withString:real];
            self.route.identifier = real;
        }
    }
    Log([NSString stringWithFormat:@"legacy5 request %@ %@%@ kind=%lu", self.request.HTTPMethod,
                                   self.request.URL.host, self.request.URL.path,
                                   (unsigned long)self.route.kind]);
    if (TE5IsTweetbot() && self.route.identifier &&
        [self.request.URL.path containsString:@"/statuses/show/"]) {
        NSDate *failedAt = TE5FailedShows()[self.route.identifier];
        if (failedAt && -failedAt.timeIntervalSinceNow < 120) {
            Log(@"legacy5 show cached-failure, answering 404 without network");
            [self te5_fail:404 code:34 message:@"Sorry, that page does not exist"];
            return;
        }
    }
    switch (self.route.kind) {
    case TE5KindLogin:
        [self te5_login:params];
        return;
    case TE5KindRaw: {
        NSData *data = [self.route.body isKindOfClass:NSString.class]
                           ? [self.route.body dataUsingEncoding:NSUTF8StringEncoding]
                           : self.route.body;
        [self te5_deliverData:data status:self.route.status contentType:self.route.contentType];
        return;
    }
    case TE5KindStatic: {
        id body = self.route.body;
        if ([body isEqual:@"settings"])
            body = T5Settings([NSUserDefaults.standardUserDefaults
                stringForKey:@"TweetEnablerLegacyScreenName"]);
        [self te5_deliverJSON:body status:self.route.status];
        return;
    }
    default:
        break;
    }
    self.account = TE5AccountForRequest(self.request);
    self.session = self.account ? TEWebSessionLoad(self.account) : nil;
    if (!self.session) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    // Profile timelines are keyed by numeric user id.
    NSString *screenName = self.route.query[@"screen_name"];
    if (self.route.needsUserID && !TECoreIdentifier(self.route.query[@"user_id"])) {
        if ([screenName isKindOfClass:NSString.class] && screenName.length) {
            [self te5_resolveScreenName:screenName];
            return;
        }
        self.route.query[@"user_id"] = self.account;
    }
    [self te5_startRoute];
}

#pragma mark suggested users (Connect tab)

static void TE5ConnectUsers(id node, NSString *modulePrefix, BOOL inModule, NSMutableArray *users,
                            NSMutableSet *seen, NSUInteger depth) {
    if (depth > 30) return;
    if ([node isKindOfClass:NSDictionary.class]) {
        NSString *entryId = node[@"entryId"];
        if ([entryId isKindOfClass:NSString.class])
            inModule = !modulePrefix || [entryId hasPrefix:modulePrefix];
        NSDictionary *result = node[@"user_results"][@"result"];
        if (inModule && [result isKindOfClass:NSDictionary.class]) {
            NSDictionary *user = T5User(TEListLegacyUser(result));
            if (TECoreIdentifier(user[@"id_str"]) && ![seen containsObject:user[@"id_str"]]) {
                [seen addObject:user[@"id_str"]];
                [users addObject:user];
            }
            return;
        }
        for (id child in [node allValues])
            TE5ConnectUsers(child, modulePrefix, inModule, users, seen, depth + 1);
    } else if ([node isKindOfClass:NSArray.class])
        for (id child in node)
            TE5ConnectUsers(child, modulePrefix, inModule, users, seen, depth + 1);
}
static NSString *const TE5ConnectNamesKey = @"TweetEnablerLegacyConnectCategories";

- (void)te5_connectFetch:(NSString *)context
                  module:(NSString *)module
              completion:(void (^)(NSArray *users))completion {
    NSMutableURLRequest *request = TECoreGraphQLRequest(
        nil, @"ConnectTabTimeline", @{@"count" : @40, @"context" : context}, TE5Preferences(),
        self.session, NO);
    if (!request) {
        completion(nil);
        return;
    }
    [self te5_send:request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            id json = !error && data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSMutableArray *users = [NSMutableArray array];
            if (response.statusCode == 200)
                TE5ConnectUsers(json, module, module == nil, users, [NSMutableSet set], 0);
            Log([NSString stringWithFormat:@"legacy5 connect module=%@ status=%ld users=%lu",
                                           module ?: @"all", (long)response.statusCode,
                                           (unsigned long)users.count]);
            completion(error ? nil : users);
        }];
}
// Body of 7.29.1's TFSTwitterAPIMobileSettingsCheckinRequest: app id 129032
// (T1ProductionClientIdentificationProvider, iPhone), env 3
// (TWPushEnvironment), protocol 30. No checksum yet, so login.json.
- (void)te5_push {
    NSDictionary *q = self.route.query;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *saved =
        [[defaults dictionaryForKey:@"TweetEnablerLegacyPush"] mutableCopy]
            ?: [NSMutableDictionary dictionary];
    // A stable random id rather than the hardware UDID 5.0.x sends.
    NSString *udid = saved[@"udid"];
    if (![udid isKindOfClass:NSString.class] || !udid.length) {
        CFUUIDRef uuid = CFUUIDCreate(NULL);
        udid = (__bridge_transfer NSString *)CFUUIDCreateString(NULL, uuid);
        CFRelease(uuid);
        saved[@"udid"] = udid;
    }
    id device = ((id(*)(id, SEL))objc_msgSend)(NSClassFromString(@"UIDevice"),
                                               NSSelectorFromString(@"currentDevice"));
    NSString *system =
        device ? ((id(*)(id, SEL))objc_msgSend)(device, NSSelectorFromString(@"systemVersion"))
               : @"6.1";
    NSDictionary *info = @{
        @"token" : q[@"token"],
        @"udid" : udid,
        @"env" : @3,
        @"os_version" : system ?: @"6.1",
        @"protocol_version" : @30,
        @"settings" : @{}
    };
    NSDictionary *body = @{
        @"client_application_id" : @129032,
        @"user_id" : @([self.account longLongValue]),
        @"push_device_info" : info
    };
    NSMutableURLRequest *request = [NSMutableURLRequest
        requestWithURL:
            [NSURL URLWithString:@"https://x.com/i/api/1.1/notifications/settings/login.json"]];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    if (!TECoreApplyWebSession(request, self.session)) {
        [self te5_fail:401 code:89 message:@"No session"];
        return;
    }
    NSInteger enabled = [q[@"enabled_for"] integerValue];
    [self te5_send:request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            id json = !error && data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSArray *keys = [json isKindOfClass:NSDictionary.class]
                                ? [[json allKeys] sortedArrayUsingSelector:@selector(compare:)]
                                : @[];
            NSString *preview = [[NSString alloc]
                initWithData:[data
                                 subdataWithRange:NSMakeRange(0, MIN(data.length, (NSUInteger)240))]
                    encoding:NSUTF8StringEncoding];
            Log([NSString stringWithFormat:
                              @"legacy5 push login status=%ld bytes=%lu keys=%@ error=%@ head=%@",
                              (long)response.statusCode, (unsigned long)data.length,
                              [keys componentsJoinedByString:@","],
                              error.localizedDescription ?: @"",
                              response.statusCode == 200 ? @"" : preview]);
            if (response.statusCode != 200) {
                [self te5_fail:response.statusCode >= 400
                                   ? (response.statusCode == 401 ? 400 : response.statusCode)
                                   : 502
                          code:131
                       message:@"Push registration failed"];
                return;
            }
            NSDictionary *destination =
                @{@"enabled_for" : @(enabled),
                  @"available_levels" : @(0xffff)};
            saved[@"destination"] = destination;
            saved[@"registered"] = NSDate.date;
            [defaults setObject:saved forKey:@"TweetEnablerLegacyPush"];
            [self te5_deliverJSON:destination status:200];
        }];
}
- (void)te5_connect {
    NSString *slug = self.route.identifier;
    if ([self.route.pageKey isEqual:@"recommendations"]) {
        // [{"user":{...},"token":"","connections":[]}]; on a profile, accounts similar to it.
        NSString *target = self.route.query[@"user_id"];
        BOOL similar = TECoreIdentifier(target) && ![target isEqual:self.account];
        NSString *context =
            similar ? [NSString stringWithFormat:@"{\"contextualUserId\":\"%@\"}", target] : @"{}";
        NSInteger limit=[self.route.query[@"limit"]integerValue]?:[self.route.query[@"count"]integerValue]?:20;
        [self te5_connectFetch:context
                        module:similar ? @"similarto" : @"mergeallcandidates"
                    completion:^(NSArray *users) {
                        if (!users) {
                            [self te5_fail:502 code:131 message:@"Could not load recommendations"];
                            return;
                        }
                        NSMutableArray *out = [NSMutableArray array];
                        for (NSDictionary *user in users) {
                            if ((NSInteger)out.count >= limit) break;
                            [out addObject:@{@"user" : user, @"token" : @"", @"connections" : @[]}];
                        }
                        [self te5_deliverJSON:out status:200];
                    }];
        return;
    }
    if (!slug) {
        // Category list: "For you" plus "Similar to" a few followed accounts.
        NSMutableURLRequest *friends = [NSMutableURLRequest
            requestWithURL:
                [NSURL
                    URLWithString:
                        [NSString
                            stringWithFormat:
                                @"https://x.com/i/api/1.1/friends/list.json?user_id=%@&count=8&skip_status=1&include_user_entities=false",
                                self.account]]];
        if (!TECoreApplyWebSession(friends, self.session)) {
            [self te5_suggestionFallback];
            return;
        }
        [self te5_send:friends
            completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
                id json = !error && data.length
                              ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                              : nil;
                NSArray *followed = [json isKindOfClass:NSDictionary.class] &&
                                            [json[@"users"] isKindOfClass:NSArray.class]
                                        ? json[@"users"]
                                        : @[];
                NSMutableArray *categories = [NSMutableArray arrayWithObject:@{
                    @"name" : @"あなたへのおすすめ",
                    @"slug" : @"for-you",
                    @"size" : @40
                }];
                NSMutableDictionary *names =
                    [NSMutableDictionary dictionaryWithObject:@"あなたへのおすすめ"
                                                       forKey:@"for-you"];
                for (NSDictionary *user in followed) {
                    if (![user isKindOfClass:NSDictionary.class] ||
                        !TECoreIdentifier(user[@"id_str"]))
                        continue;
                    NSString *who =
                        [user[@"name"] isKindOfClass:NSString.class] && [user[@"name"] length]
                            ? user[@"name"]
                            : user[@"screen_name"];
                    NSString *name = [NSString
                                 stringWithFormat:@"%@さんに似ているユーザー", who ?: @""],
                             *key = [@"similar-" stringByAppendingString:user[@"id_str"]];
                    [categories addObject:@{@"name" : name, @"slug" : key, @"size" : @15}];
                    names[key] = name;
                }
                Log([NSString
                    stringWithFormat:@"legacy5 connect categories status=%ld followed=%lu",
                                     (long)response.statusCode, (unsigned long)followed.count]);
                [NSUserDefaults.standardUserDefaults setObject:names forKey:TE5ConnectNamesKey];
                [self te5_deliverJSON:categories status:200];
            }];
        return;
    }
    NSString *context = @"{}", *module = @"mergeallcandidates";
    if ([slug hasPrefix:@"similar-"]) {
        NSString *ident = [slug substringFromIndex:8];
        if (!TECoreIdentifier(ident)) {
            [self te5_fail:404 code:34 message:@"Sorry, that page does not exist"];
            return;
        }
        context = [NSString stringWithFormat:@"{\"contextualUserId\":\"%@\"}", ident];
        module = @"similarto";
    } else if (![slug isEqual:@"for-you"]) {
        [self te5_suggestionFallback];
        return;
    }
    NSString *name = [NSUserDefaults.standardUserDefaults dictionaryForKey:TE5ConnectNamesKey][slug]
                         ?: ([slug isEqual:@"for-you"] ? @"あなたへのおすすめ" : @"");
    BOOL members = [self.route.screenName isEqual:@"members"];
    [self te5_connectFetch:context
                    module:module
                completion:^(NSArray *users) {
                    if (!users) {
                        [self te5_fail:502 code:131 message:@"Could not load suggestions"];
                        return;
                    }
                    if (members)
                        [self te5_deliverJSON:users status:200];
                    else
                        [self te5_deliverJSON:@{
                            @"name" : name,
                            @"slug" : slug,
                            @"size" : @(users.count),
                            @"users" : users
                        }
                                       status:200];
                }];
}

- (void)te5_suggestionFallback {
    NSMutableDictionary *params = [[self te5_parameters] mutableCopy];
    params[@"te5_fallback"] = @"1";
    TE5Route *route = TE5RouteFor(self.request, params);
    if (route.kind == TE5KindStatic) {
        [self te5_deliverJSON:route.body status:route.status];
        return;
    }
    self.route = route;
    self.plan = nil;
    [self te5_startRoute];
}
- (void)te5_resolveScreenName:(NSString *)screenName {
    NSMutableURLRequest *lookup = TECoreGraphQLRequest(
        nil, @"UserByScreenName", @{@"screen_name" : screenName, @"withGrokTranslatedBio" : @NO},
        TE5Preferences(), self.session, NO);
    if (!lookup) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [self te5_send:lookup
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            id json = data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSDictionary *user = TEListLegacyUser(TECoreFirst(
                TECoreAt(json, @"data"), @[ @"user.result", @"user_results.result" ]));
            if (!TECoreIdentifier(user[@"id_str"])) {
                [self te5_fail:404 code:34 message:@"Sorry, that page does not exist"];
                return;
            }
            self.route.query[@"user_id"] = user[@"id_str"];
            [self.route.query removeObjectForKey:@"screen_name"];
            [self te5_startRoute];
        }];
}

- (void)te5_startRoute {
    TE5Route *route = self.route;
    if ([route.path containsString:@"%@"])
        route.path =
            [route.path stringByReplacingOccurrencesOfString:@"%@"
                                                  withString:route.query[@"user_id"] ?: @""];
    // Undoing a retweet: v1 sends the retweet's id, X wants the source id.
    NSString *source = route.shape == TE5ShapeDelete ? TE5RetweetSource(route.identifier) : nil;
    if (source) route.path = [NSString stringWithFormat:@"/1.1/statuses/unretweet/%@.json", source];
    // v1 pages with max_id/since_id; GraphQL pages with cursors.
    if (route.pageKey) {
        NSString *owner = route.query[@"user_id"] ?: @"";
        self.scope = [NSString stringWithFormat:@"%@|%@|%@", self.account, route.pageKey, owner];
        NSString *maxID = route.query[@"max_id"];
        if (TECoreIdentifier(maxID)) {
            NSString *cursor = TE5LookupCursor(self.scope, maxID);
            if (!cursor) {
                [self te5_deliverEmptyPage];
                return;
            }
            route.query[@"cursor"] = cursor;
        }
    }
    if (route.shape == TE5ShapeActivity) {
        [self te5_activity];
        return;
    }
    if (route.shape == TE5ShapeList) {
        [self te5_list];
        return;
    }
    if (route.shape == TE5ShapeTrends) {
        [self te5_trends];
        return;
    }
    if (route.shape == TE5ShapeDMList) {
        [self te5_dmList];
        return;
    }
    if (route.shape == TE5ShapeDMSend) {
        [self te5_dmSend];
        return;
    }
    if (route.shape == TE5ShapeDMDestroy) {
        [self te5_dmDestroy];
        return;
    }
    if (route.shape == TE5ShapeMediaPost) {
        [self te5_mediaPost];
        return;
    }
    if (route.shape == TE5ShapeConnect) {
        [self te5_connect];
        return;
    }
    if (route.shape == TE5ShapePush) {
        [self te5_push];
        return;
    }
    [route.query removeObjectForKey:@"max_id"];
    NSMutableURLRequest *rewritten = TE5Rewrite(self.request, route, self.account, self.body);
    TECorePlan *plan =
        rewritten ? TECoreBuildPlan(rewritten, TE5Preferences(), self.session) : nil;
    if (!plan) {
        [self te5_fail:400 code:44 message:@"Invalid request parameters"];
        return;
    }
    if (route.forceArray) plan.asArray = YES;
    self.plan = plan;
    Log([NSString
        stringWithFormat:@"legacy5 plan path=%@ op=%@", self.request.URL.path, plan.operation]);
    [self te5_send:plan.request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            [self te5_handle:data response:response];
        }];
}

- (void)te5_deliverEmptyPage {
    switch (self.route.shape) {
    case TE5ShapeInternalSearch:
        [self te5_deliverJSON:TE5EmptyDiscovery() status:200];
        break;
    default:
        [self te5_deliverJSON:@[] status:200];
        break;
    }
}

- (NSArray *)te5_filterSince:(NSArray *)tweets {
    NSString *since = self.route.query[@"since_id"];
    if (!TECoreIdentifier(since)) return tweets;
    unsigned long long floor = strtoull(since.UTF8String, NULL, 10);
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *tweet in tweets)
        if (strtoull([tweet[@"id_str"] UTF8String] ?: "0", NULL, 10) > floor) [out addObject:tweet];
    return out;
}

- (void)te5_handle:(NSData *)data response:(NSHTTPURLResponse *)response {
    if (data.length &&
        [NSFileManager.defaultManager
            fileExistsAtPath:
                @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.trace"]) {
        NSString *name = [[self.request.URL.path stringByReplacingOccurrencesOfString:@"/"
                                                                           withString:@"_"]
            stringByAppendingString:@".raw.json"];
        [data writeToFile:[[NSHomeDirectory() stringByAppendingPathComponent:@"Documents"]
                              stringByAppendingPathComponent:[@"te5" stringByAppendingString:name]]
               atomically:YES];
    }
    NSInteger status = response.statusCode ?: 502;
    TE5Shape shape = self.route.shape;
    BOOL timeline = shape == TE5ShapeTweets || shape == TE5ShapeInternalSearch ||
                    shape == TE5ShapeActivity || shape == TE5ShapeRelated;
    if (timeline && status >= 200 && status < 300 &&
        ![NSFileManager.defaultManager
            fileExistsAtPath:
                @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.compare"]) {
        id skeleton = nil;
        NSUInteger droppedBefore = T5DroppedEntities;
        // 5.0.x polls the home timeline with since_id every few seconds, and X
        // answers about 100 tweets (1.1 MB) whatever count says. Tweets up to
        // since_id would be converted only to be dropped by te5_filterSince:.
        NSString *since = shape == TE5ShapeTweets ? self.route.query[@"since_id"] : nil;
        NSArray *direct = T5DirectTimelineData(data, self.plan.operation,
                                               TECoreIdentifier(since) ? since : nil,
                                               self.account, &skeleton);
        if (direct) {
            TE5NoteRawResponse(skeleton);
            [self te5_shapeTweets:direct json:skeleton];
            if (T5DroppedEntities != droppedBefore)
                Log([NSString stringWithFormat:@"legacy5 dropped %lu out-of-range entities path=%@",
                                               (unsigned long)(T5DroppedEntities - droppedBefore),
                                               self.request.URL.path]);
            return;
        }
    }
    id json =
        data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    TE5NoteRawResponse(json);
    if ([self.plan.operation isEqual:@"WebPassthrough"]) {
        // Passthrough 401/403 usually means the endpoint wants web-only headers,
        // not an expired login; a real 401 would sign the 5.0.x client out.
        if (status == 401 || status == 403) status = 400;
        if (json)
            [self te5_deliverJSON:T5Fixup(json, 0) status:status];
        else
            [self te5_deliverData:data ?: NSData.data
                           status:status
                      contentType:[response.allHeaderFields objectForKey:@"Content-Type"]];
        return;
    }
    if (status < 200 || status >= 300) {
        NSArray *errors = [json isKindOfClass:NSDictionary.class] ? json[@"errors"] : nil;
        [self te5_deliverJSON:[errors isKindOfClass:NSArray.class] && errors.count
                                  ? @{@"errors" : errors}
                                  : T5Error(131, @"Internal error")
                       status:status == 401 ? 401 : (status >= 400 ? status : 502)];
        return;
    }
    if ([self.plan.operation isEqual:@"TweetDetail"] && json) {
        // Observed(): fill flat TweetDetail results first.
        NSUInteger flatUsers = 0, flatTweets = 0;
        json = TEFlatDetailResults(json, 0, &flatUsers, &flatTweets);
    }
    if (timeline) {
        NSArray *direct = T5DirectTimeline(json, self.plan.operation);
        if (direct) {
            if ([NSFileManager.defaultManager
                    fileExistsAtPath:
                        @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.compare"])
                [self te5_compareDirect:direct json:json];
            NSUInteger droppedBefore = T5DroppedEntities;
            [self te5_shapeTweets:direct json:json];
            if (T5DroppedEntities != droppedBefore)
                Log([NSString stringWithFormat:@"legacy5 dropped %lu out-of-range entities path=%@",
                                               (unsigned long)(T5DroppedEntities - droppedBefore),
                                               self.request.URL.path]);
            return;
        }
    }
    if (TE5IsTweetbot() && self.plan.mutation) {
        NSArray *errors = [json isKindOfClass:NSDictionary.class] ? json[@"errors"] : nil;
        NSDictionary *data = [json isKindOfClass:NSDictionary.class] ? json[@"data"] : nil;
        Log([NSString stringWithFormat:@"tweetbot write %@ status=%ld dataKeys=%@ errors=%@",
                                       self.plan.operation, (long)status,
                                       [data isKindOfClass:NSDictionary.class]
                                           ? [data.allKeys sortedArrayUsingSelector:@selector(compare:)]
                                           : @[],
                                       [errors isKindOfClass:NSArray.class] ? errors : @[]]);
    }
    id legacy = TECoreLegacyResponse(json, self.plan, TEListLegacyUser, TE5LegacyTweet);
    if ([legacy isKindOfClass:NSDictionary.class] &&
        [legacy[@"errors"] isKindOfClass:NSArray.class] && [legacy[@"errors"] count] &&
        !legacy[@"data"]) {
        [self te5_deliverJSON:@{@"errors" : legacy[@"errors"]} status:400];
        return;
    }
    if (!legacy) {
        // CreateTweet can answer 200 with only "errors" (e.g. 226, 187): pass them on.
        NSArray *errors = [json isKindOfClass:NSDictionary.class] ? json[@"errors"] : nil;
        if ([errors isKindOfClass:NSArray.class] && errors.count) {
            NSDictionary *first =
                [errors.firstObject isKindOfClass:NSDictionary.class] ? errors.firstObject : @{};
            Log([NSString stringWithFormat:@"legacy5 %@ error code=%@ message=%@",
                                           self.plan.operation, first[@"code"], first[@"message"]]);
            NSMutableArray *v1 = [NSMutableArray array];
            for (NSDictionary *e in errors)
                if ([e isKindOfClass:NSDictionary.class])
                    [v1 addObject:@{
                        @"code" : e[@"code"] ?: @131,
                        @"message" : e[@"message"] ?: @""
                    }];
            [self te5_deliverJSON:@{@"errors" : v1} status:403];
            return;
        }
        [self te5_fail:502 code:131 message:@"Could not convert the response"];
        return;
    }
    NSUInteger droppedBefore = T5DroppedEntities;
    [self te5_shape:legacy json:json];
    if (T5DroppedEntities != droppedBefore)
        Log([NSString stringWithFormat:@"legacy5 dropped %lu out-of-range entities path=%@",
                                       (unsigned long)(T5DroppedEntities - droppedBefore),
                                       self.request.URL.path]);
}
// Checks the direct path against the general one on the same response.
- (void)te5_compareDirect:(NSArray *)direct json:(id)json {
    id legacy = TECoreLegacyResponse(json, self.plan, TEListLegacyUser, TE5LegacyTweet);
    NSArray *general =
        T5TweetArray([legacy isKindOfClass:NSDictionary.class] ? legacy[@"statuses"] : legacy);
    NSUInteger same = 0, differ = 0;
    NSString *first = nil;
    NSString * (^encode)(id) = ^NSString *(id value) {
        if (![NSJSONSerialization isValidJSONObject:@[ value ]]) return [value description];
        NSData *data = [NSJSONSerialization dataWithJSONObject:@[ value ] options:0 error:NULL];
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    };
    for (NSUInteger i = 0; i < MAX(direct.count, general.count); i++) {
        NSDictionary *a = i < direct.count ? direct[i] : nil,
                     *b = i < general.count ? T5Slim(general[i]) : nil;
        if ([a isEqual:b]) {
            same++;
            continue;
        }
        differ++;
        if (!first) {
            if (!a || !b || ![a[@"id_str"] isEqual:b[@"id_str"]])
                first = [NSString stringWithFormat:@"index=%lu direct=%@ general=%@",
                                                   (unsigned long)i, a[@"id_str"], b[@"id_str"]];
            else
                for (NSString *key in
                     [[NSSet setWithArray:[a.allKeys arrayByAddingObjectsFromArray:b.allKeys]]
                         allObjects])
                    if (![a[key] isEqual:b[key]]) {
                        NSString *x = encode(a[key] ?: NSNull.null),
                                 *y = encode(b[key] ?: NSNull.null);
                        first = [NSString
                            stringWithFormat:@"id=%@ key=%@ direct=%@ general=%@", a[@"id_str"],
                                             key, x.length > 300 ? [x substringToIndex:300] : x,
                                             y.length > 300 ? [y substringToIndex:300] : y];
                        break;
                    }
        }
    }
    Log([NSString
        stringWithFormat:@"legacy5 compare path=%@ direct=%lu general=%lu same=%lu differ=%lu %@",
                         self.request.URL.path, (unsigned long)direct.count,
                         (unsigned long)general.count, (unsigned long)same, (unsigned long)differ,
                         first ?: @""]);
}
- (void)te5_shapeTweets:(NSArray *)tweets json:(id)json {
    switch (self.route.shape) {
    case TE5ShapeTweets:
        TE5SaveCursor(self.scope, TE5BottomCursor(json, 0), tweets);
        TE5NoteOwnRetweets(tweets, self.account);
        [self te5_deliverJSON:[self te5_filterSince:tweets] status:200];
        break;
    case TE5ShapeInternalSearch: {
        TE5SaveCursor(self.scope, TE5BottomCursor(json, 0), tweets);
        NSMutableDictionary *result = [TE5EmptyDiscovery() mutableCopy];
        result[@"statuses"] = [self te5_filterSince:tweets];
        [self te5_deliverJSON:result status:200];
        break;
    }
    case TE5ShapeActivity:
        [self te5_deliverJSON:T5MentionActivity(tweets) status:200];
        break;
    case TE5ShapeRelated: {
        NSArray *related = T5RelatedResults(tweets, self.route.identifier);
        TE5NoteServed(related);
        [self te5_deliverData:TE5OrderedJSON(related) status:200 contentType:nil];
        break;
    }
    default:
        break;
    }
}
- (void)te5_shape:(id)legacy json:(id)json {
    switch (self.route.shape) {
    case TE5ShapeTweets: {
        NSArray *tweets = T5TweetArray(legacy);
        TE5SaveCursor(self.scope, TE5BottomCursor(json, 0), tweets);
        TE5NoteOwnRetweets(tweets, self.account);
        [self te5_deliverJSON:[self te5_filterSince:tweets] status:200];
        break;
    }
    case TE5ShapeInternalSearch: {
        id items = [legacy isKindOfClass:NSDictionary.class] ? legacy[@"statuses"] : legacy;
        NSArray *tweets = T5TweetArray(items);
        TE5SaveCursor(self.scope, TE5BottomCursor(json, 0), tweets);
        NSMutableDictionary *result = [TE5EmptyDiscovery() mutableCopy];
        result[@"statuses"] = [self te5_filterSince:tweets];
        [self te5_deliverJSON:result status:200];
        break;
    }
    case TE5ShapeActivity:
        [self te5_deliverJSON:T5MentionActivity(T5TweetArray(legacy)) status:200];
        break;
    case TE5ShapeRelated: {
        NSArray *related = T5RelatedResults(T5TweetArray(legacy), self.route.identifier);
        TE5NoteServed(related);
        [self te5_deliverData:TE5OrderedJSON(related) status:200 contentType:nil];
        break;
    }
    case TE5ShapeUserSearch:
        [self te5_deliverJSON:T5UserArray([legacy isKindOfClass:NSDictionary.class]
                                              ? legacy[@"statuses"]
                                              : legacy)
                       status:200];
        break;
    case TE5ShapeUsers:
        [self te5_deliverJSON:T5UserArray(legacy) status:200];
        break;
    case TE5ShapeSuggestion: {
        NSArray *users =
            T5UserArray([legacy isKindOfClass:NSDictionary.class] ? legacy[@"statuses"] : legacy);
        NSDictionary *category = TE5SuggestionCategory(self.route.identifier);
        if ([self.route.screenName isEqual:@"members"])
            [self te5_deliverJSON:users status:200];
        else
            [self te5_deliverJSON:@{
                @"name" : category[@"name"] ?: @"",
                @"slug" : category[@"slug"] ?: @"",
                @"size" : @(users.count),
                @"users" : users
            }
                           status:200];
        break;
    }
    case TE5ShapeUser: {
        NSDictionary *user = T5User(legacy);
        if (user && [user[@"id_str"] isEqual:self.account]) TE5RememberViewer(self.account, user);
        if (user)
            [self te5_deliverJSON:user status:200];
        else
            [self te5_fail:404 code:50 message:@"User not found."];
        break;
    }
    case TE5ShapeTweet: {
        NSDictionary *tweet = T5Tweet(legacy, 0);
        if (tweet)
            [self te5_deliverJSON:tweet status:200];
        else
            [self te5_fail:404 code:144 message:@"No status found with that ID."];
        break;
    }
    case TE5ShapeSummary: {
        NSDictionary *tweet = T5Tweet(legacy, 0);
        NSString * (^count)(NSString *) = ^NSString *(NSString *key) {
            return [NSString stringWithFormat:@"%@", tweet[key] ?: @0];
        };
        NSDictionary *summary = @{
            @"favoriters_count" : count(@"favorite_count"),
            @"repliers" : @[],
            @"repliers_count" : count(@"reply_count"),
            @"retweeters_count" : count(@"retweet_count")
        };
        [self te5_summaryUsers:summary];
        break;
    }
    case TE5ShapeDelete:
        [self te5_deliverJSON:@{
            @"id" : @([self.route.identifier longLongValue]),
            @"id_str" : self.route.identifier ?: @"",
            @"text" : @""
        }
                       status:200];
        break;
    case TE5ShapeRetweet: {
        id created = TECoreAt(json, @"data.create_retweet.retweet_results.result");
        NSString *retweetID =
            [created isKindOfClass:NSDictionary.class] ? created[@"rest_id"] : nil;
        if (TECoreIdentifier(retweetID)) TE5NoteRetweet(retweetID, self.route.identifier);
        [self te5_followUpShow:retweetID];
        break;
    }
    case TE5ShapeFavorite:
    case TE5ShapeUnfavorite:
        [self te5_followUpShow:nil];
        break;
    default:
        [self te5_deliverJSON:T5Fixup(legacy, 0) status:200];
        break;
    }
}

// activity/summary: the app shows favoriters/retweeters by looking up these ids.
static void TE5CollectUserIDs(id value, NSMutableArray *out, NSUInteger depth) {
    if (depth > 24 || out.count >= 100) return;
    if ([value isKindOfClass:NSDictionary.class]) {
        NSDictionary *result = [value[@"user_results"] isKindOfClass:NSDictionary.class]
                                   ? value[@"user_results"][@"result"]
                                   : nil;
        NSString *ident = [result isKindOfClass:NSDictionary.class] ? result[@"rest_id"] : nil;
        if (TECoreIdentifier(ident) && ![out containsObject:ident]) {
            [out addObject:ident];
            return;
        }
        for (id key in value)
            TE5CollectUserIDs(value[key], out, depth + 1);
    } else if ([value isKindOfClass:NSArray.class])
        for (id item in value)
            TE5CollectUserIDs(item, out, depth + 1);
}
- (void)te5_summaryUsers:(NSDictionary *)summary {
    NSMutableDictionary *result = [summary mutableCopy];
    NSArray *operations = @[ @"Favoriters", @"Retweeters" ],
            *keys = @[ @"favoriters", @"retweeters" ];
    __block NSUInteger index = 0;
    __block void (^next)(void);
    __weak TE5Protocol *weakSelf = self;
    next = ^{
        TE5Protocol *owner = weakSelf;
        if (!owner) return;
        if (index >= operations.count) {
            NSDictionary *done = [result copy];
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                next = nil;
            });
            [owner te5_deliverJSON:done status:200];
            return;
        }
        NSString *operation = operations[index], *key = keys[index];
        index++;
        NSMutableURLRequest *request =
            TECoreGraphQLRequest(nil, operation, @{
                @"tweetId" : owner.route.identifier ?: @"",
                @"count" : @40,
                @"includePromotedContent" : @NO
            },
                                       TE5Preferences(), owner.session, NO);
        if (!request) {
            result[key] = @[];
            next();
            return;
        }
        [owner te5_send:request
             completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
                 id json = data.length && !error
                               ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                               : nil;
                 NSMutableArray *ids = [NSMutableArray array];
                 if (response.statusCode == 200)
                     TE5CollectUserIDs(
                         [json isKindOfClass:NSDictionary.class] ? json[@"data"] : nil, ids, 0);
                 Log([NSString stringWithFormat:@"legacy5 summary %@ status=%ld users=%lu",
                                                operation, (long)response.statusCode,
                                                (unsigned long)ids.count]);
                 result[key] = ids;
                 if (next) next();
             }];
    };
    next();
}

// v1 favorite endpoints answer with the tweet itself; statuses/retweet
// answers with the new retweet wrapping the source tweet.
- (void)te5_followUpShow:(NSString *)retweetID {
    TE5Shape shape = self.route.shape;
    NSString *ident = self.route.identifier;
    TE5Route *show =
        TE5Plan([NSString stringWithFormat:@"/1.1/statuses/show/%@.json", ident ?: @""],
                TE5ShapeTweet, @{});
    NSMutableURLRequest *rewritten =
        TECoreIdentifier(ident) ? TE5Rewrite(self.request, show, self.account, nil) : nil;
    if (rewritten) rewritten.HTTPMethod = @"GET";
    TECorePlan *plan =
        rewritten ? TECoreBuildPlan(rewritten, TE5Preferences(), self.session) : nil;
    NSString *answerID = TECoreIdentifier(retweetID) ? retweetID : ident;
    NSDictionary *fallback = @{
        @"id" : @([answerID longLongValue]),
        @"id_str" : answerID ?: @"",
        @"favorited" : @(shape == TE5ShapeFavorite),
        @"retweeted" : @(shape == TE5ShapeRetweet),
        @"text" : @""
    };
    if (!plan) {
        [self te5_deliverJSON:fallback status:200];
        return;
    }
    [self te5_send:plan.request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            id json = !error && data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSMutableDictionary *tweet =
                [T5Tweet(TECoreLegacyResponse(json, plan, TEListLegacyUser, TE5LegacyTweet),
                         0) mutableCopy];
            if (!tweet) {
                [self te5_deliverJSON:fallback status:200];
                return;
            }
            if (shape == TE5ShapeFavorite) tweet[@"favorited"] = @YES;
            if (shape == TE5ShapeUnfavorite) tweet[@"favorited"] = @NO;
            if (shape == TE5ShapeRetweet) {
                tweet[@"retweeted"] = @YES;
                if (TECoreIdentifier(retweetID)) {
                    NSString *name = [NSUserDefaults.standardUserDefaults
                                         stringForKey:@"TweetEnablerLegacyScreenName"]
                                         ?: @"";
                    // Retweeting a retweet retweets the original on X: point at it directly.
                    if (T5IsDict(tweet[@"retweeted_status"])) {
                        tweet = [tweet[@"retweeted_status"] mutableCopy];
                        tweet[@"retweeted"] = @YES;
                    }
                    NSMutableDictionary *wrapper = [tweet mutableCopy];
                    wrapper[@"id_str"] = retweetID;
                    wrapper[@"id"] = @([retweetID longLongValue]);
                    wrapper[@"text"] = [NSString
                        stringWithFormat:@"RT @%@: %@", tweet[@"user"][@"screen_name"] ?: @"",
                                         tweet[@"text"] ?: @""];
                    wrapper[@"entities"] = @{
                        @"hashtags" : @[],
                        @"urls" : @[],
                        @"user_mentions" : @[],
                        @"symbols" : @[]
                    };
                    wrapper[@"user"] = T5User(@{
                        @"id_str" : self.account ?: @"",
                        @"id" : @([self.account longLongValue]),
                        @"screen_name" : name,
                        @"name" : name
                    });
                    wrapper[@"retweeted_status"] = tweet;
                    wrapper[@"created_at"] = tweet[@"created_at"] ?: @"";
                    for (NSString *key in @[
                             @"in_reply_to_status_id", @"in_reply_to_status_id_str",
                             @"in_reply_to_user_id", @"in_reply_to_user_id_str",
                             @"in_reply_to_screen_name"
                         ])
                        wrapper[key] = NSNull.null;
                    tweet = wrapper;
                }
            }
            [self te5_deliverJSON:tweet status:200];
        }];
}

#pragma mark update_with_media (multipart -> upload.x.com chunked upload -> CreateTweet)

static NSDictionary *TE5Multipart(NSData *body, NSString *contentType) {
    NSRange marker = [contentType rangeOfString:@"boundary="];
    if (!body.length || marker.location == NSNotFound) return nil;
    NSString *boundary = [[contentType substringFromIndex:NSMaxRange(marker)]
        stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\" "]];
    NSRange semicolon = [boundary rangeOfString:@";"];
    if (semicolon.location != NSNotFound) boundary = [boundary substringToIndex:semicolon.location];
    NSData *delimiter =
        [[@"--" stringByAppendingString:boundary] dataUsingEncoding:NSUTF8StringEncoding];
    NSData *headerEnd = [@"\r\n\r\n" dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableDictionary *parts = [NSMutableDictionary dictionary];
    NSRange found = [body rangeOfData:delimiter options:0 range:NSMakeRange(0, body.length)];
    while (found.location != NSNotFound) {
        NSUInteger start = NSMaxRange(found);
        NSRange next = [body rangeOfData:delimiter
                                 options:0
                                   range:NSMakeRange(start, body.length - start)];
        if (next.location == NSNotFound) break;
        NSRange split = [body rangeOfData:headerEnd
                                  options:0
                                    range:NSMakeRange(start, next.location - start)];
        if (split.location != NSNotFound) {
            NSString *headers = [[NSString alloc]
                initWithData:[body subdataWithRange:NSMakeRange(start, split.location - start)]
                    encoding:NSUTF8StringEncoding];
            NSUInteger from = NSMaxRange(split), to = next.location;
            if (to >= from + 2) to -= 2; // the CRLF before the next delimiter
            NSRange nameStart = [headers rangeOfString:@"name=\""];
            if (nameStart.location != NSNotFound) {
                NSUInteger at = NSMaxRange(nameStart);
                NSRange quote = [headers rangeOfString:@"\""
                                               options:0
                                                 range:NSMakeRange(at, headers.length - at)];
                if (quote.location != NSNotFound) {
                    NSString *name =
                        [headers substringWithRange:NSMakeRange(at, quote.location - at)];
                    NSData *value =
                        [body subdataWithRange:NSMakeRange(from, to > from ? to - from : 0)];
                    NSRange typeAt = [headers rangeOfString:@"Content-Type:"
                                                    options:NSCaseInsensitiveSearch];
                    NSString *type = nil;
                    if (typeAt.location != NSNotFound) {
                        type = [[headers substringFromIndex:NSMaxRange(typeAt)]
                            stringByTrimmingCharactersInSet:NSCharacterSet
                                                                .whitespaceAndNewlineCharacterSet];
                        NSRange line = [type rangeOfString:@"\r"];
                        if (line.location != NSNotFound)
                            type = [type substringToIndex:line.location];
                    }
                    parts[name] = type ? @{@"data" : value, @"type" : type} : @{@"data" : value};
                }
            }
        }
        found = next;
    }
    return parts;
}
static NSString *TE5ImageType(NSData *data, NSString *declared) {
    const unsigned char *b = data.bytes;
    if (data.length > 3 && b[0] == 0x89 && b[1] == 'P') return @"image/png";
    if (data.length > 3 && b[0] == 'G' && b[1] == 'I') return @"image/gif";
    if (data.length > 2 && b[0] == 0xFF && b[1] == 0xD8) return @"image/jpeg";
    return [declared hasPrefix:@"image/"] ? declared : @"image/jpeg";
}
- (NSMutableURLRequest *)te5_uploadRequest:(NSString *)query
                                      body:(NSData *)body
                                      type:(NSString *)type {
    NSMutableURLRequest *request = [NSMutableURLRequest
         requestWithURL:[NSURL URLWithString:[@"https://upload.x.com/i/media/upload.json?"
                                                 stringByAppendingString:query]]
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
        timeoutInterval:60];
    request.HTTPMethod = @"POST";
    if (!TECoreApplyWebSession(request, self.session)) return nil;
    if (body) {
        request.HTTPBody = body;
        [request setValue:type forHTTPHeaderField:@"Content-Type"];
    } else {
        // An empty-body POST fails the TLS bridge on iOS 6 (-1200); INIT and
        // FINALIZE take the same parameters as a form body.
        request.URL = [NSURL URLWithString:@"https://upload.x.com/i/media/upload.json"];
        request.HTTPBody = [query dataUsingEncoding:NSUTF8StringEncoding];
        [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    }
    return request;
}
- (void)te5_mediaPost {
    NSDictionary *parts =
        TE5Multipart(self.body, [self.request valueForHTTPHeaderField:@"Content-Type"]);
    NSDictionary *media = parts[@"media[]"] ?: parts[@"media"];
    NSData *image = media[@"data"];
    if (!image.length) {
        [self te5_fail:400 code:44 message:@"media parameter is missing"];
        return;
    }
    for (NSString *key in @[
             @"status", @"in_reply_to_status_id", @"lat", @"long", @"place_id",
             @"display_coordinates", @"possibly_sensitive"
         ]) {
        NSData *value = parts[key][@"data"];
        NSString *text =
            value ? [[NSString alloc] initWithData:value encoding:NSUTF8StringEncoding] : nil;
        if (text.length) self.route.query[key] = text;
    }
    NSString *type = TE5ImageType(image, media[@"type"]);
    Log([NSString stringWithFormat:@"legacy5 media upload bytes=%lu type=%@",
                                   (unsigned long)image.length, type]);
    NSMutableURLRequest *init =
        [self te5_uploadRequest:TE5Query(@{
                  @"command" : @"INIT",
                  @"total_bytes" : @(image.length),
                  @"media_type" : type,
                  @"media_category" : [type isEqual:@"image/gif"] ? @"tweet_gif" : @"tweet_image"
              })
                           body:nil
                           type:nil];
    if (!init) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [self te5_send:init
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            id json = data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSString *mediaID = T5IsDict(json) ? json[@"media_id_string"] : nil;
            if (response.statusCode < 200 || response.statusCode >= 300 ||
                !TECoreIdentifier(mediaID)) {
                Log([NSString
                    stringWithFormat:@"legacy5 media INIT status=%ld", (long)response.statusCode]);
                [self te5_fail:response.statusCode >= 400 ? response.statusCode : 502
                          code:324
                       message:@"Could not upload the image"];
                return;
            }
            [self te5_appendImage:image mediaID:mediaID segment:0];
        }];
}
// Large request bodies fail the iOS 6 TLS bridge (-1200; 180 KB failed while
// small posts pass), so the image goes up in small APPEND segments.
- (void)te5_appendImage:(NSData *)image mediaID:(NSString *)mediaID segment:(NSUInteger)segment {
    const NSUInteger chunk = 16 * 1024;
    NSUInteger offset = segment * chunk;
    if (offset >= image.length) {
        [self te5_finalizeMedia:mediaID];
        return;
    }
    NSData *piece = [image subdataWithRange:NSMakeRange(offset, MIN(chunk, image.length - offset))];
    NSString *boundary = [NSString stringWithFormat:@"TE5%08x%08x", arc4random(), arc4random()];
    NSMutableData *body = [NSMutableData data];
    [body
        appendData:
            [[NSString
                stringWithFormat:
                    @"--%@\r\nContent-Disposition: form-data; name=\"media\"; filename=\"blob\"\r\nContent-Type: application/octet-stream\r\n\r\n",
                    boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    [body appendData:piece];
    [body appendData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary]
                         dataUsingEncoding:NSUTF8StringEncoding]];
    NSMutableURLRequest *append = [self
        te5_uploadRequest:TE5Query(@{
            @"command" : @"APPEND",
            @"media_id" : mediaID,
            @"segment_index" : @(segment)
        })
                     body:body
                     type:[@"multipart/form-data; boundary=" stringByAppendingString:boundary]];
    [self te5_send:append
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                Log([NSString stringWithFormat:@"legacy5 media APPEND segment=%lu error=%ld",
                                               (unsigned long)segment, (long)error.code]);
                [self te5_failError:error];
                return;
            }
            if (response.statusCode < 200 || response.statusCode >= 300) {
                Log([NSString stringWithFormat:@"legacy5 media APPEND segment=%lu status=%ld",
                                               (unsigned long)segment, (long)response.statusCode]);
                [self te5_fail:response.statusCode >= 400 ? response.statusCode : 502
                          code:324
                       message:@"Could not upload the image"];
                return;
            }
            [self te5_appendImage:image mediaID:mediaID segment:segment + 1];
        }];
}
- (void)te5_finalizeMedia:(NSString *)mediaID {
    NSMutableURLRequest *finalize =
        [self te5_uploadRequest:TE5Query(@{@"command" : @"FINALIZE", @"media_id" : mediaID})
                           body:nil
                           type:nil];
    [self te5_send:finalize
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            Log([NSString
                stringWithFormat:@"legacy5 media FINALIZE status=%ld", (long)response.statusCode]);
            if (response.statusCode < 200 || response.statusCode >= 300) {
                [self te5_fail:response.statusCode >= 400 ? response.statusCode : 502
                          code:324
                       message:@"Could not upload the image"];
                return;
            }
            self.route.query[@"media_ids"] = mediaID;
            self.route.shape = TE5ShapeTweet;
            self.body = nil;
            [self te5_startRoute];
        }];
}

#pragma mark direct messages (one-to-one only; v1 has no group DMs)

static NSString *TE5Query(NSDictionary *values) {
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSString *key in [values.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", TE5Encode(key),
                                                    TE5Encode([values[key] description])]];
    return [pairs componentsJoinedByString:@"&"];
}
static NSDictionary *TE5DMParameters(void) {
    return @{
        @"nsfw_filtering_enabled" : @"false",
        @"filter_low_quality" : @"false",
        @"include_quality" : @"all",
        @"dm_users" : @"true",
        @"include_groups" : @"true",
        @"include_conversation_info" : @"true",
        @"supports_reactions" : @"true",
        @"supports_edit" : @"true",
        @"include_ext_media_color" : @"true",
        @"ext" : @"mediaColor,altText,mediaStats",
        @"tweet_mode" : @"extended",
        @"include_entities" : @"true",
        @"dm_secret_conversations_enabled" : @"false",
        @"krs_registration_enabled" : @"false",
        @"cards_platform" : @"Web-12",
        @"include_cards" : @"1",
        @"include_ext_alt_text" : @"true"
    };
}
- (void)te5_dmList {
    BOOL sent = [self.route.pageKey isEqual:@"dm-sent"];
    NSString *maxID = self.route.query[@"max_id"], *since = self.route.query[@"since_id"];
    NSMutableDictionary *params = [TE5DMParameters() mutableCopy];
    NSString *path = @"https://x.com/i/api/1.1/dm/inbox_initial_state.json";
    if (TECoreIdentifier(maxID)) {
        path = @"https://x.com/i/api/1.1/dm/inbox_timeline/trusted.json";
        params[@"max_id"] = maxID;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest
         requestWithURL:[NSURL URLWithString:[NSString
                                                 stringWithFormat:@"%@?%@", path, TE5Query(params)]]
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
        timeoutInterval:30];
    if (!TECoreApplyWebSession(request, self.session)) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [self te5_send:request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            if (data.length &&
                [NSFileManager.defaultManager
                    fileExistsAtPath:
                        @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.trace"])
                [data writeToFile:[NSHomeDirectory()
                                      stringByAppendingPathComponent:@"Documents/te5_dm.raw.json"]
                       atomically:YES];
            id json = data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSDictionary *box =
                T5IsDict(json) ? (json[@"inbox_initial_state"] ?: json[@"inbox_timeline"]) : nil;
            if (response.statusCode != 200 || !T5IsDict(box)) {
                [self te5_fail:response.statusCode >= 400 ? response.statusCode : 502
                          code:131
                       message:@"Could not load direct messages"];
                return;
            }
            NSArray *messages = T5DirectMessages(box, self.account, sent ? 1 : 0);
            NSMutableArray *out = [NSMutableArray array];
            for (NSDictionary *message in messages) {
                if (TECoreIdentifier(since) &&
                    strtoull([message[@"id_str"] UTF8String], NULL, 10) <=
                        strtoull(since.UTF8String, NULL, 10))
                    continue;
                if (TECoreIdentifier(maxID) &&
                    strtoull([message[@"id_str"] UTF8String], NULL, 10) >
                        strtoull(maxID.UTF8String, NULL, 10))
                    continue;
                [out addObject:message];
            }
            Log([NSString stringWithFormat:@"legacy5 dm %@ count=%lu", sent ? @"sent" : @"received",
                                           (unsigned long)out.count]);
            [self te5_deliverJSON:out status:200];
        }];
}
- (void)te5_dmSend {
    NSString *text = self.route.query[@"text"], *recipient = self.route.query[@"user_id"],
             *name = self.route.query[@"screen_name"] ?: self.route.query[@"user"];
    if (![text isKindOfClass:NSString.class] || !text.length) {
        [self te5_fail:400 code:38 message:@"text parameter is missing"];
        return;
    }
    if (!TECoreIdentifier(recipient) && TECoreIdentifier(name)) recipient = name;
    if (!TECoreIdentifier(recipient)) {
        if (![name isKindOfClass:NSString.class] || !name.length) {
            [self te5_fail:400 code:38 message:@"recipient parameter is missing"];
            return;
        }
        NSMutableURLRequest *lookup = TECoreGraphQLRequest(
            nil, @"UserByScreenName", @{@"screen_name" : name, @"withGrokTranslatedBio" : @NO},
            TE5Preferences(), self.session, NO);
        if (!lookup) {
            [self te5_fail:400 code:215 message:@"Bad Authentication data"];
            return;
        }
        [self te5_send:lookup
            completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
                if (error) {
                    [self te5_failError:error];
                    return;
                }
                id json = data.length
                              ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                              : nil;
                NSDictionary *user = TEListLegacyUser(TECoreFirst(
                    TECoreAt(json, @"data"), @[ @"user.result", @"user_results.result" ]));
                if (!TECoreIdentifier(user[@"id_str"])) {
                    [self te5_fail:404 code:34 message:@"Sorry, that page does not exist"];
                    return;
                }
                self.route.query[@"user_id"] = user[@"id_str"];
                [self te5_dmSend];
            }];
        return;
    }
    unsigned long long a = strtoull(self.account.UTF8String, NULL, 10),
                       b = strtoull(recipient.UTF8String, NULL, 10);
    NSString *conversation = [NSString stringWithFormat:@"%llu-%llu", MIN(a, b), MAX(a, b)];
    CFUUIDRef uuid = CFUUIDCreate(NULL);
    NSString *requestID = CFBridgingRelease(CFUUIDCreateString(NULL, uuid));
    CFRelease(uuid);
    NSDictionary *payload = @{
        @"conversation_id" : conversation,
        @"recipient_ids" : @NO,
        @"request_id" : requestID,
        @"text" : text,
        @"cards_platform" : @"Web-12",
        @"include_cards" : @1,
        @"include_quote_count" : @YES,
        @"dm_users" : @NO
    };
    NSMutableURLRequest *request = [NSMutableURLRequest
         requestWithURL:[NSURL URLWithString:[@"https://x.com/i/api/1.1/dm/new2.json?"
                                                 stringByAppendingString:TE5Query(@{
                                                     @"ext" : @"mediaColor,altText,mediaStats",
                                                     @"include_ext_alt_text" : @"true",
                                                     @"include_reply_count" : @"1",
                                                     @"tweet_mode" : @"extended",
                                                     @"include_ext_media_color" : @"true",
                                                     @"supports_reactions" : @"true",
                                                     @"supports_edit" : @"true"
                                                 })]]
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
        timeoutInterval:30];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:payload options:0 error:NULL];
    if (!TECoreApplyWebSession(request, self.session)) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [self te5_send:request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            id json = data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSArray *messages = response.statusCode == 200 && T5IsDict(json)
                                    ? T5DirectMessages(json, self.account, -1)
                                    : nil;
            Log([NSString
                stringWithFormat:@"legacy5 dm send status=%ld", (long)response.statusCode]);
            if (!messages.count) {
                NSArray *errors = T5IsDict(json) ? json[@"errors"] : nil;
                [self
                    te5_deliverJSON:T5IsArray(errors) && [errors count]
                                        ? @{@"errors" : errors}
                                        : T5Error(151, @"There was an error sending your message.")
                             status:response.statusCode >= 400 ? response.statusCode : 403];
                return;
            }
            [self te5_deliverJSON:messages[0] status:200];
        }];
}
- (void)te5_dmDestroy {
    NSString *ident = self.route.identifier;
    if (!TECoreIdentifier(ident)) {
        [self te5_fail:404 code:34 message:@"Sorry, that page does not exist"];
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest
         requestWithURL:[NSURL URLWithString:@"https://x.com/i/api/1.1/dm/destroy.json"]
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
        timeoutInterval:30];
    request.HTTPMethod = @"POST";
    request.HTTPBody = [TE5Query(@{@"dm_id" : ident}) dataUsingEncoding:NSUTF8StringEncoding];
    if (!TECoreApplyWebSession(request, self.session)) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [request setValue:@"application/x-www-form-urlencoded" forHTTPHeaderField:@"Content-Type"];
    [self te5_send:request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            Log([NSString
                stringWithFormat:@"legacy5 dm destroy status=%ld", (long)response.statusCode]);
            if (response.statusCode < 200 || response.statusCode >= 300) {
                [self te5_fail:response.statusCode >= 400 ? response.statusCode : 502
                          code:34
                       message:@"Could not delete the message"];
                return;
            }
            [self te5_deliverJSON:@{
                @"id" : @([ident longLongValue]),
                @"id_str" : ident,
                @"text" : @""
            }
                           status:200];
        }];
}

#pragma mark trends

- (void)te5_trends {
    NSURL *url = [NSURL
        URLWithString:
            @"https://x.com/i/api/2/guide.json?include_page_configuration=true&initial_tab_id=trending&candidate_source=trends&count=20&include_entities=true&tweet_mode=extended"];
    NSMutableURLRequest *request =
        [NSMutableURLRequest requestWithURL:url
                                cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                            timeoutInterval:30];
    if (!TECoreApplyWebSession(request, self.session)) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [self te5_send:request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            if (data.length &&
                [NSFileManager.defaultManager
                    fileExistsAtPath:
                        @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.trace"])
                [data
                    writeToFile:[NSHomeDirectory()
                                    stringByAppendingPathComponent:@"Documents/te5_guide.raw.json"]
                     atomically:YES];
            id json = data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSArray *names = response.statusCode == 200 ? T5TrendNames(json) : nil;
            Log([NSString stringWithFormat:@"legacy5 trends status=%ld count=%lu",
                                           (long)response.statusCode, (unsigned long)names.count]);
            if ([self.route.pageKey isEqual:@"stories"]) {
                // Discover "stories": 5.0.3 shows a topic story only when it has a
                // large image (+[T1StorySection addToSections:...]), so each trend gets
                // the top image tweet from a search for it.
                NSArray *trends = [T5Trends(names ?: @[]).firstObject[@"trends"] copy] ?: @[];
                if (trends.count > 10) trends = [trends subarrayWithRange:NSMakeRange(0, 10)];
                NSMutableArray *slots = [NSMutableArray array];
                for (NSUInteger i = 0; i < trends.count; i++)
                    [slots addObject:NSNull.null];
                dispatch_group_t group = dispatch_group_create();
                for (NSUInteger i = 0; i < trends.count; i++) {
                    NSString *query = trends[i][@"name"];
                    if (![query isKindOfClass:NSString.class]) continue;
                    TE5Route *search = TE5Plan(@"/1.1/search/tweets.json", TE5ShapeTweets, @{
                        @"q" : [query stringByAppendingString:@" filter:images"],
                        @"result_type" : @"top",
                        @"count" : @"20"
                    });
                    NSMutableURLRequest *rewritten =
                        TE5Rewrite(self.request, search, self.account, nil);
                    if (rewritten) rewritten.HTTPMethod = @"GET";
                    TECorePlan *plan =
                        rewritten ? TECoreBuildPlan(rewritten, TE5Preferences(), self.session)
                                  : nil;
                    if (!plan) continue;
                    dispatch_group_enter(group);
                    [self te5_send:plan.request
                        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
                            NSArray *tweets =
                                !error && response.statusCode == 200
                                    ? T5DirectTimelineData(data, plan.operation, nil, nil, NULL)
                                    : nil;
                            if (!tweets) {
                                id json = !error && data.length
                                              ? [NSJSONSerialization JSONObjectWithData:data
                                                                                options:0
                                                                                  error:NULL]
                                              : nil;
                                id legacy = response.statusCode == 200
                                                ? TECoreLegacyResponse(
                                                      json, plan, TEListLegacyUser, TE5LegacyTweet)
                                                : nil;
                                tweets = T5TweetArray([legacy isKindOfClass:NSDictionary.class]
                                                          ? legacy[@"statuses"]
                                                          : legacy);
                            }
                            Log([NSString
                                stringWithFormat:
                                    @"legacy5 story search status=%ld bytes=%lu tweets=%lu host=%@",
                                    (long)response.statusCode, (unsigned long)data.length,
                                    (unsigned long)tweets.count, plan.request.URL.host]);
                            if (i == 0 && data.length &&
                                [NSFileManager.defaultManager
                                    fileExistsAtPath:
                                        @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.trace"])
                                [data writeToFile:[NSHomeDirectory()
                                                      stringByAppendingPathComponent:
                                                          @"Documents/te5_story_search.raw.json"]
                                       atomically:YES];
                            for (NSDictionary *tweet in tweets) {
                                NSDictionary *source =
                                    [tweet[@"retweeted_status"] isKindOfClass:NSDictionary.class]
                                        ? tweet[@"retweeted_status"]
                                        : tweet;
                                NSArray *media = source[@"entities"][@"media"];
                                NSDictionary *first =
                                    [media isKindOfClass:NSArray.class] && media.count
                                        ? media.firstObject
                                        : nil;
                                NSString *image = first[@"media_url_https"] ?: first[@"media_url"];
                                if (![image isKindOfClass:NSString.class]) continue;
                                NSString *link =
                                    [first[@"expanded_url"] isKindOfClass:NSString.class]
                                        ? first[@"expanded_url"]
                                        : image;
                                NSDictionary *story = @{
                                    @"type" : @"topic",
                                    @"score" : @(1000 - i),
                                    @"data" : @{
                                        @"query" : query,
                                        @"name" : query,
                                        @"tweet_count" : @(tweets.count),
                                        @"media" : @{
                                            @"type" : @"photo",
                                            @"large" : @{
                                                @"url" : [image stringByAppendingString:@":small"]
                                            },
                                            @"original" : @{@"url" : link}
                                        },
                                        @"tweet" : source
                                    }
                                };
                                @synchronized(slots) {
                                    slots[i] = story;
                                }
                                break;
                            }
                            dispatch_group_leave(group);
                        }];
                }
                __weak TE5Protocol *weakSelf = self;
                dispatch_group_notify(
                    group, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                        TE5Protocol *owner = weakSelf;
                        if (!owner) return;
                        NSMutableArray *stories = [NSMutableArray array];
                        @synchronized(slots) {
                            for (id story in slots)
                                if (story != NSNull.null) [stories addObject:story];
                        }
                        Log([NSString stringWithFormat:@"legacy5 stories trends=%lu stories=%lu",
                                                       (unsigned long)trends.count,
                                                       (unsigned long)stories.count]);
                        NSMutableDictionary *discovery = [TE5EmptyDiscovery() mutableCopy];
                        discovery[@"stories"] = stories;
                        TE5NoteServed(discovery);
                        [owner te5_deliverData:TE5OrderedJSON(discovery)
                                        status:200
                                   contentType:nil];
                    });
                return;
            }
            [self te5_deliverJSON:T5Trends(names ?: @[]) status:200];
        }];
}

#pragma mark lists

- (void)te5_list {
    NSMutableURLRequest *original = TE5Rewrite(self.request, self.route, self.account, nil);
    original.HTTPMethod = @"GET";
    if (!original || !TECoreApplyWebSession(original, self.session)) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [NSURLProtocol setProperty:@YES forKey:TEListAdapterKey inRequest:original];
    NSMutableURLRequest *graphql = [TEListRequest(original, NULL) mutableCopy];
    BOOL members = [self.route.path hasSuffix:@"/lists/members.json"];
    if (!graphql) {
        // No list_id, or an older page whose cursor is unknown: an empty page.
        [self te5_deliverJSON:members ? @{
            @"users" : @[],
            @"next_cursor" : @0,
            @"next_cursor_str" : @"0",
            @"previous_cursor" : @0,
            @"previous_cursor_str" : @"0"
        }
                                      : @[]
                       status:200];
        return;
    }
    if (!TECoreApplyWebSession(graphql, self.session)) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [self te5_send:graphql
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            id json = data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            id converted = response.statusCode == 200 ? TEListResponse(json, original) : nil;
            if (!converted) {
                [self te5_fail:response.statusCode >= 400 ? response.statusCode : 502
                          code:131
                       message:@"Could not load the list"];
                return;
            }
            if (members) {
                NSMutableDictionary *page = [converted mutableCopy];
                page[@"users"] = T5UserArray(converted[@"users"]);
                [self te5_deliverJSON:page status:200];
            } else
                [self te5_deliverJSON:T5TweetArray(converted) status:200];
        }];
}

#pragma mark activity (Connect tab)

// /i/activity/about_me.json from the "All" notifications timeline.
// Positions are milliseconds; max_id/since_id carry positions back.
- (void)te5_activity {
    // REST v2 notifications/all.json (what 7.29.1 uses). The GraphQL
    // NotificationsTimeline answers later requests with no entries.
    NSString *scope = [NSString stringWithFormat:@"%@|activity", self.account];
    NSMutableDictionary *params = [@{
        @"include_entities" : @"true",
        @"include_user_entities" : @"true",
        @"tweet_mode" : @"extended",
        @"include_ext_alt_text" : @"true",
        @"count" : @"40",
        @"cards_platform" : @"Web-12",
        @"include_cards" : @"1",
        @"skip_status" : @"1",
        @"include_quote_count" : @"true",
        @"include_reply_count" : @"1"
    } mutableCopy];
    NSString *maxID = self.route.query[@"max_id"];
    if (TECoreIdentifier(maxID)) {
        NSString *cursor = TE5LookupCursor(scope, maxID);
        if (!cursor) {
            [self te5_deliverJSON:@[] status:200];
            return;
        }
        params[@"cursor"] = cursor;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest
         requestWithURL:[NSURL URLWithString:[@"https://x.com/i/api/2/notifications/all.json?"
                                                 stringByAppendingString:TE5Query(params)]]
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
        timeoutInterval:30];
    if (!TECoreApplyWebSession(request, self.session)) {
        [self te5_fail:400 code:215 message:@"Bad Authentication data"];
        return;
    }
    [self te5_send:request
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            if (data.length &&
                [NSFileManager.defaultManager
                    fileExistsAtPath:
                        @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.trace"])
                [data writeToFile:[NSHomeDirectory() stringByAppendingPathComponent:
                                                         @"Documents/te5_activity_all.raw.json"]
                       atomically:YES];
            id json = data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            Log([NSString stringWithFormat:@"legacy5 activity status=%ld bytes=%lu",
                                           (long)response.statusCode, (unsigned long)data.length]);
            if (response.statusCode < 200 || response.statusCode >= 300 || !T5IsDict(json)) {
                [self te5_fail:response.statusCode >= 400 ? response.statusCode : 502
                          code:131
                       message:@"Could not load notifications"];
                return;
            }
            NSString *bottom = nil;
            NSArray *items = T5ActivitiesFromREST(json, &bottom);
            NSString *since = self.route.query[@"since_id"];
            NSMutableArray *out = [NSMutableArray array];
            NSMutableArray *keys = [NSMutableArray array];
            for (NSDictionary *activity in items) {
                (void)since;
                [out addObject:activity];
                [keys addObject:@{@"id_str" : activity[@"min_position"]}];
            }
            TE5SaveCursor(scope, bottom, keys);
            Log([NSString
                stringWithFormat:@"legacy5 activity entries=%lu", (unsigned long)out.count]);
            // 5.0.x reads activities with a streaming parser: "targets" is typed by the
            // "action" already read, so the keys must be written in this order.
            NSMutableData *body = [NSMutableData dataWithBytes:"[" length:1];
            NSDictionary *me = TE5Viewer(self.account);
            NSUInteger written = 0;
            for (NSUInteger n = 0; n < out.count; n++) {
                NSMutableDictionary *activity = [out[n] mutableCopy];
                if ([activity[@"action"] isEqual:@"follow"]) {
                    if (!me) continue;
                    activity[@"targets"] = @[ me ];
                } else
                    for (NSString *key in @[ @"targets", @"target_objects" ]) {
                        // "liked/retweeted your retweet": show the original tweet, not a retweet.
                        NSMutableArray *list = [NSMutableArray array];
                        for (NSDictionary *tweet in T5IsArray(activity[key]) ? activity[key] : @[])
                            [list addObject:T5IsDict(tweet[@"retweeted_status"])
                                                ? tweet[@"retweeted_status"]
                                                : tweet];
                        activity[key] = list;
                    }
                if (written++) [body appendBytes:"," length:1];
                [body appendBytes:"{" length:1];
                NSArray *order = @[
                    @"action", @"created_at", @"max_position", @"min_position", @"sources",
                    @"targets", @"target_objects"
                ];
                for (NSUInteger i = 0; i < order.count; i++) {
                    id value = activity[order[i]] ?: @[];
                    NSData *encoded = [NSJSONSerialization dataWithJSONObject:@[ value ]
                                                                      options:0
                                                                        error:NULL];
                    if (encoded.length < 2) continue;
                    if (i) [body appendBytes:"," length:1];
                    [body appendData:[[NSString stringWithFormat:@"\"%@\":", order[i]]
                                         dataUsingEncoding:NSUTF8StringEncoding]];
                    [body appendData:[encoded subdataWithRange:NSMakeRange(1, encoded.length - 2)]];
                }
                [body appendBytes:"}" length:1];
            }
            [body appendBytes:"]" length:1];
            TE5NoteServed(out);
            [self te5_deliverData:body status:200 contentType:nil];
        }];
}

#pragma mark login (xAuth: password field carries the x.com auth_token)

- (void)te5_login:(NSDictionary *)params {
    NSDictionary *input = TEWebSessionInput(params[@"x_auth_password"] ?: params[@"oauth_verifier"]);
    if (!input) {
        [self te5_deliverData:[@"Paste the auth_token cookie from x.com into the password field."
                                  dataUsingEncoding:NSUTF8StringEncoding]
                       status:401
                  contentType:@"text/plain"];
        return;
    }
    self.session = input;
    if ([input[@"ct0"] length] >= 16) {
        [self te5_verifyLogin];
        return;
    }
    NSMutableURLRequest *bootstrap = [NSMutableURLRequest
         requestWithURL:[NSURL URLWithString:@"https://x.com/i/api/1.1/account/settings.json"]
            cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
        timeoutInterval:30];
    [bootstrap setValue:TECoreWebBearer forHTTPHeaderField:@"Authorization"];
    [bootstrap setValue:[@"auth_token=" stringByAppendingString:input[@"auth_token"]]
        forHTTPHeaderField:@"Cookie"];
    [bootstrap setValue:@"https://x.com" forHTTPHeaderField:@"Origin"];
    [bootstrap setValue:@"https://x.com/" forHTTPHeaderField:@"Referer"];
    [bootstrap setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [self te5_send:bootstrap
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            NSString *csrf = TECoreResponseCSRF(response);
            if (!csrf) {
                unsigned char bytes[16];
                if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != 0) {
                    [self te5_fail:500 code:131 message:@"Internal error"];
                    return;
                }
                NSMutableString *random = [NSMutableString string];
                for (NSUInteger i = 0; i < sizeof(bytes); i++)
                    [random appendFormat:@"%02x", bytes[i]];
                csrf = random;
            }
            NSMutableDictionary *prepared = [self.session mutableCopy];
            prepared[@"ct0"] = csrf;
            self.session = prepared;
            [self te5_verifyLogin];
        }];
}
- (void)te5_verifyLogin {
    NSMutableURLRequest *viewer = TECoreGraphQLRequest(
        nil, @"Viewer", @{@"withCommunitiesMemberships" : @NO}, TE5Preferences(), self.session, NO);
    if (!viewer) {
        [self te5_deliverData:[@"Invalid auth_token." dataUsingEncoding:NSUTF8StringEncoding]
                       status:401
                  contentType:@"text/plain"];
        return;
    }
    [self te5_send:viewer
        completion:^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
            if (error) {
                [self te5_failError:error];
                return;
            }
            id json = data.length
                          ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]
                          : nil;
            NSDictionary *identity =
                response.statusCode == 200 ? TECoreLoginIdentity(json) : nil;
            if (!identity) {
                [self te5_deliverData:[@"x.com rejected the auth_token."
                                          dataUsingEncoding:NSUTF8StringEncoding]
                               status:401
                          contentType:@"text/plain"];
                return;
            }
            NSMutableDictionary *session = [self.session mutableCopy];
            NSString *csrf = TECoreResponseCSRF(response);
            if (csrf) session[@"ct0"] = csrf;
            if (!TEWebSessionSave(identity[@"user_id"], session)) {
                [self te5_deliverData:[@"Could not save the login on this device."
                                          dataUsingEncoding:NSUTF8StringEncoding]
                               status:500
                          contentType:@"text/plain"];
                return;
            }
            TEWebSessionSave(@"default", session);
            [NSUserDefaults.standardUserDefaults setObject:identity[@"user_id"]
                                                    forKey:TE5DefaultAccountKey];
            [NSUserDefaults.standardUserDefaults setObject:identity[@"screen_name"]
                                                    forKey:@"TweetEnablerLegacyScreenName"];
            NSString *token = identity[@"oauth_token"];
            NSString *body = [NSString
                stringWithFormat:
                    @"oauth_token=%@&oauth_token_secret=%@&user_id=%@&screen_name=%@&x_auth_expires=0",
                    token, token, identity[@"user_id"], TE5Encode(identity[@"screen_name"])];
            Log(@"legacy5 login ok");
            [self te5_deliverData:[body dataUsingEncoding:NSUTF8StringEncoding]
                           status:200
                      contentType:@"text/plain; charset=utf-8"];
        }];
}

- (void)stopLoading {
    self.stopped = YES;
    [self.queue cancelAllOperations];
}
@end

#pragma mark - ABHTTPRequest transport

// ABHTTPRequest has two transports. CF_startRequest drives CFHTTPStream
// directly, which NSURLProtocol never sees; NS_startRequest uses
// NSURLConnection. Requests for the Twitter API hosts are moved to the
// NSURLConnection path so TE5Protocol can answer them.
static IMP TE5OrigCFStart;
static BOOL TE5IsTwitterAPIHost(NSString *host) {
    host = host.lowercaseString;
    return [@[
        @"api.twitter.com", @"upload.twitter.com", @"userstream.twitter.com", @"mobile.twitter.com"
    ] containsObject:host];
}
static void TE5CFStart(id self, SEL _cmd) {
    id url = [self respondsToSelector:@selector(url)] ? [self performSelector:@selector(url)] : nil;
    NSURL *value = [url isKindOfClass:NSURL.class]
                       ? url
                       : ([url isKindOfClass:NSString.class] ? [NSURL URLWithString:url] : nil);
    if ([NSFileManager.defaultManager
            fileExistsAtPath:@"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.trace"])
        Log([NSString stringWithFormat:@"legacy5 trace CF %@", value.absoluteString]);
    if (TE5IsTwitterAPIHost(value.host) &&
        [self respondsToSelector:NSSelectorFromString(@"NS_startRequest")]) {
        Log([NSString stringWithFormat:@"legacy5 transport NS path=%@", value.path]);
        ((void (*)(id, SEL))objc_msgSend)(self, NSSelectorFromString(@"NS_startRequest"));
        return;
    }
    ((void (*)(id, SEL))TE5OrigCFStart)(self, _cmd);
}
static void TE5InstallTransportSwitch(void) {
    Class cls = NSClassFromString(@"ABHTTPRequest");
    Method method =
        cls ? class_getInstanceMethod(cls, NSSelectorFromString(@"CF_startRequest")) : NULL;
    if (!method || !class_getInstanceMethod(cls, NSSelectorFromString(@"NS_startRequest"))) {
        Log(@"legacy5 ABHTTPRequest transport not found");
        return;
    }
    TE5OrigCFStart = method_setImplementation(method, (IMP)TE5CFStart);
}

// Diagnostic only: name the tweet whose display ranges overrun its text in
// the detail view, then let the exception continue as before.
static IMP TE5OrigDetailText;
static id TE5DetailText(id self, SEL _cmd, id font, id color, NSRange selected) {
    @try {
        return ((id(*)(id, SEL, id, id, NSRange))TE5OrigDetailText)(self, _cmd, font, color,
                                                                    selected);
    } @catch (NSException *exception) {
        id ident = [self respondsToSelector:NSSelectorFromString(@"statusID")]
                       ? [self valueForKey:@"statusID"]
                       : nil;
        NSString *original = [self respondsToSelector:NSSelectorFromString(@"originalText")]
                                 ? [self valueForKey:@"originalText"]
                                 : nil;
        NSString *display = [self respondsToSelector:NSSelectorFromString(@"displayText")]
                                ? [self valueForKey:@"displayText"]
                                : nil;
        NSArray *ranges = [self respondsToSelector:NSSelectorFromString(@"displayTextRanges")]
                              ? [self valueForKey:@"displayTextRanges"]
                              : nil;
        NSMutableArray *list = [NSMutableArray array];
        for (id r in ranges)
            if ([r respondsToSelector:@selector(rangeValue)])
                [list addObject:NSStringFromRange([r rangeValue])];
        id entities = [self respondsToSelector:NSSelectorFromString(@"entities")]
                          ? [self valueForKey:@"entities"]
                          : nil;
        NSString *detail = [[entities description] stringByReplacingOccurrencesOfString:@"\n"
                                                                             withString:@" "];
        if (detail.length > 600) detail = [detail substringToIndex:600];
        Log([NSString
            stringWithFormat:
                @"legacy5 detail-text overrun id=%@ original=%lu display=%lu ranges=%@ reason=%@ entities=%@",
                ident, (unsigned long)original.length, (unsigned long)display.length,
                [list componentsJoinedByString:@" "], exception.reason, detail]);
        TEFlushLogs();
        // Show the text without link colours instead of taking the app down.
        if (!display) @throw;
        NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
        if ([font respondsToSelector:@selector(fontName)] &&
            [font respondsToSelector:@selector(pointSize)]) {
            CTFontRef ct = CTFontCreateWithName(
                (__bridge CFStringRef)[font fontName],
                ((CGFloat(*)(id, SEL))objc_msgSend)(font, @selector(pointSize)), NULL);
            if (ct) {
                attributes[(__bridge NSString *)kCTFontAttributeName] = (__bridge id)ct;
                CFRelease(ct);
            }
        }
        if ([color respondsToSelector:@selector(CGColor)])
            attributes[(__bridge NSString *)kCTForegroundColorAttributeName] =
                (__bridge id)((CGColorRef(*)(id, SEL))objc_msgSend)(color, @selector(CGColor));
        return [[NSMutableAttributedString alloc] initWithString:display attributes:attributes];
    }
}
// X sends 7.29.1 push payloads; 5.0.x routes taps by "A" (D, M, T, O, F,
// R) and aps.alert.loc-args = [from, account, text, status id].
static IMP TE5OrigRoutePush;
static NSString *TE5PushMatch(NSString *text, NSString *pattern) {
    if (![text isKindOfClass:NSString.class]) return nil;
    NSRegularExpression *re =
        [NSRegularExpression regularExpressionWithPattern:pattern
                                                  options:NSRegularExpressionCaseInsensitive
                                                    error:NULL];
    NSTextCheckingResult *m = [re firstMatchInString:text
                                             options:0
                                               range:NSMakeRange(0, text.length)];
    return m && m.numberOfRanges > 1 && [m rangeAtIndex:1].location != NSNotFound
               ? [text substringWithRange:[m rangeAtIndex:1]]
               : nil;
}
static NSString *TE5PushString(id value) {
    return [value isKindOfClass:NSString.class]                ? value
           : [value respondsToSelector:@selector(stringValue)] ? [value stringValue]
                                                               : nil;
}
static NSDictionary *TE5LegacyPushPayload(NSDictionary *payload) {
    if (![payload isKindOfClass:NSDictionary.class] || payload[@"A"]) return payload;
    NSDictionary *aps = [payload[@"aps"] isKindOfClass:NSDictionary.class] ? payload[@"aps"] : @{};
    id alert = aps[@"alert"];
    NSString *body = [alert isKindOfClass:NSString.class]       ? alert
                     : [alert isKindOfClass:NSDictionary.class] ? TE5PushString(alert[@"body"])
                                                                : nil;
    // Collect every string in the payload once to find the link and kind.
    NSMutableString *all = [NSMutableString string];
    NSMutableArray *stack = [NSMutableArray arrayWithObject:payload];
    while (stack.count) {
        id v = stack.lastObject;
        [stack removeLastObject];
        if ([v isKindOfClass:NSDictionary.class]) {
            for (id k in v) {
                [all appendFormat:@" %@=", k];
                [stack addObject:v[k]];
            }
        } else if ([v isKindOfClass:NSArray.class])
            [stack addObjectsFromArray:v];
        else if ([v isKindOfClass:NSString.class] || [v isKindOfClass:NSNumber.class])
            [all appendFormat:@"%@", v];
    }
    // X's payload: S = kind ("tweet", ...), D = sender, R = recipient,
    // tid = tweet id (the numeric ids are floats and lose digits), U = path.
    NSString *uri=TE5PushString(payload[@"U"])?:TE5PushString(payload[@"uri"])?:TE5PushString(payload[@"url"]);
    NSString *xkind = [TE5PushString(payload[@"S"]) lowercaseString];
    NSString *xstatus = TECoreIdentifier(payload[@"tid"]) && ![payload[@"tid"] isEqual:@"0"]
                            ? payload[@"tid"]
                            : TE5PushMatch(uri, @"(?:tweet|status)\\?id=([0-9]{5,})");
    NSString *xfrom = [payload[@"D"] isKindOfClass:NSString.class] ? payload[@"D"] : nil;
    NSString *status=TE5PushMatch(uri,@"status(?:es)?[/?](?:id=)?([0-9]{5,})")?:TE5PushMatch(all,@"(?:tweet_id|status_id)=([0-9]{5,})")?:TE5PushMatch(all,@"status(?:es)?[/?](?:id=)?([0-9]{5,})");
    NSString *from=TE5PushMatch(uri,@"^(?:twitter://|https?://(?:mobile\\.)?(?:twitter|x)\\.com)?/([A-Za-z0-9_]{1,15})/status")?:TE5PushMatch(all,@"screen_name=([A-Za-z0-9_]{1,15})")?:TE5PushMatch(body,@"@([A-Za-z0-9_]{1,15})");
    NSString *lower = all.lowercaseString ?: @"", *kind = @"T";
    if ([lower rangeOfString:@"direct_message"].location != NSNotFound ||
        [lower rangeOfString:@"/messages"].location != NSNotFound ||
        [lower rangeOfString:@"dm_"].location != NSNotFound)
        kind = @"D";
    else if ([lower rangeOfString:@"mention"].location != NSNotFound ||
             [lower rangeOfString:@"reply"].location != NSNotFound)
        kind = @"M";
    else if ([lower rangeOfString:@"retweet"].location != NSNotFound)
        kind = @"R";
    else if ([lower rangeOfString:@"favorite"].location != NSNotFound ||
             [lower rangeOfString:@"like"].location != NSNotFound)
        kind = @"F";
    else if ([lower rangeOfString:@"follow"].location != NSNotFound && !status)
        kind = @"O";
    if (xkind.length) {
        if ([xkind rangeOfString:@"direct"].location != NSNotFound || [xkind hasPrefix:@"dm"] ||
            [xkind rangeOfString:@"message"].location != NSNotFound)
            kind = @"D";
        else if ([xkind rangeOfString:@"mention"].location != NSNotFound ||
                 [xkind rangeOfString:@"reply"].location != NSNotFound)
            kind = @"M";
        else if ([xkind rangeOfString:@"retweet"].location != NSNotFound)
            kind = @"R";
        else if ([xkind rangeOfString:@"fav"].location != NSNotFound ||
                 [xkind rangeOfString:@"like"].location != NSNotFound)
            kind = @"F";
        else if ([xkind rangeOfString:@"follow"].location != NSNotFound)
            kind = @"O";
        else
            kind = @"T";
    }
    if (xstatus) status = xstatus;
    if (xfrom.length) from = xfrom;
    if ([kind isEqual:@"O"] && status && !xkind.length) kind = @"T";
    id host = ((id(*)(id, SEL))objc_msgSend)(NSClassFromString(@"T1HostViewController"),
                                             NSSelectorFromString(@"sharedHostViewController"));
    id account = host && [host respondsToSelector:NSSelectorFromString(@"currentAccount")]
                     ? [host valueForKey:@"currentAccount"]
                     : nil;
    NSString *username = account ? [account valueForKey:@"username"] : nil;
    if ([payload[@"R"] isKindOfClass:NSString.class] && [payload[@"R"] length])
        username = payload[@"R"];
    if (!username.length || (!status && ![kind isEqual:@"D"] && ![kind isEqual:@"O"]))
        return payload;
    NSMutableDictionary *out = [payload mutableCopy];
    NSMutableDictionary *newAlert = [NSMutableDictionary dictionaryWithObject:body ?: @""
                                                                       forKey:@"body"];
    newAlert[@"loc-args"] =
        @[ from ?: @"", username, body ?: @"", @(strtoull(status.UTF8String ?: "0", NULL, 10)) ];
    NSMutableDictionary *newAps = [aps mutableCopy];
    newAps[@"alert"] = newAlert;
    out[@"aps"] = newAps;
    out[@"A"] = kind;
    return out;
}
static void TE5RoutePush(id self, SEL _cmd, NSDictionary *payload) {
    NSDictionary *legacy = TE5LegacyPushPayload(payload);
    NSArray *keys = [payload isKindOfClass:NSDictionary.class]
                        ? [payload.allKeys sortedArrayUsingSelector:@selector(compare:)]
                        : @[];
    Log([NSString
        stringWithFormat:@"legacy5 push tap kind=%@ x_kind=%@ setting=%@ keys=%@", legacy[@"A"],
                         [payload isKindOfClass:NSDictionary.class] ? payload[@"S"] : nil,
                         [payload isKindOfClass:NSDictionary.class] ? payload[@"push_setting_id"]
                                                                    : nil,
                         [keys componentsJoinedByString:@","]]);
    TEFlushLogs();
    ((void (*)(id, SEL, id))TE5OrigRoutePush)(self, _cmd, legacy);
}
static void TE5InstallPushRouter(void) {
    Class cls = NSClassFromString(@"T1PushNotificationRouter");
    Method method =
        cls ? class_getInstanceMethod(cls, NSSelectorFromString(@"routePushPayload:")) : NULL;
    if (method) TE5OrigRoutePush = method_setImplementation(method, (IMP)TE5RoutePush);
}
static void TE5InstallDetailText(void) {
    Class cls = NSClassFromString(@"TwitterStatus");
    Method method =
        cls ? class_getInstanceMethod(
                  cls, NSSelectorFromString(@"attributedDisplayTextWithFont:color:selectedRange:"))
            : NULL;
    if (method) TE5OrigDetailText = method_setImplementation(method, (IMP)TE5DetailText);
}

// BlueTweety's twitteruploadhelper points every ABHTTPRequest at the
// Bluesky bridge. For X accounts (the -TEWEBSESSION token, or an
// auth_token-shaped login password) put the original host back, so those
// requests never leave for the bridge. Installed after launch so it wraps
// the helper's hook rather than being wrapped by it.
static IMP TE5OrigURLRequest;
static id TE5URLRequest(id self, SEL _cmd) {
    NSURLRequest *request = ((id(*)(id, SEL))TE5OrigURLRequest)(self, _cmd);
    if (![request isKindOfClass:NSURLRequest.class] || !TE5IsBridgeHost(request.URL.host))
        return request;
    NSString *auth = [request valueForHTTPHeaderField:@"Authorization"];
    // No Authorization header (avatars, banners) is never an X account:
    // [nil rangeOfString:] answers location 0, not NSNotFound.
    BOOL xAccount = auth.length && [auth rangeOfString:@"-TEWEBSESSION"].location != NSNotFound;
    if (!xAccount && [request.URL.path hasSuffix:@"/oauth/access_token"])
        xAccount = TEWebSessionInput(TE5FormValue(request.HTTPBody, @"x_auth_password")) != nil;
    if (!xAccount) return request;
    NSURLComponents *url = [NSURLComponents componentsWithURL:request.URL
                                      resolvingAgainstBaseURL:NO];
    url.host = [request.URL.path hasPrefix:@"/1/statuses/update_with_media"] ? @"upload.twitter.com"
                                                                             : @"api.twitter.com";
    if (!url.URL) return request;
    NSMutableURLRequest *restored = [request mutableCopy];
    restored.URL = url.URL;
    return restored;
}
static void TE5InstallBridgeBypass(void) {
    if (!TE5BridgeHost().length) return;
    Class cls = NSClassFromString(@"ABHTTPRequest");
    Method method = cls ? class_getInstanceMethod(cls, NSSelectorFromString(@"urlRequest")) : NULL;
    if (!method) {
        Log(@"legacy5 ABHTTPRequest urlRequest not found");
        return;
    }
    TE5OrigURLRequest = method_setImplementation(method, (IMP)TE5URLRequest);
    Log(@"legacy5 bridge bypass installed");
}

// On iOS 5+ the app hands username/password to accountsd (iOS Twitter
// account), which signs in against the retired API with Apple's key. Keep
// the in-app xAuth flow so the login reaches TE5Protocol. System account
// integration is left to a separate tweak.
static BOOL TE5NoSystemAccounts(id self, SEL _cmd) {
    return NO;
}
static void TE5DisableSystemAccounts(void) {
    Class meta = object_getClass(NSClassFromString(@"Twitter"));
    Method method =
        meta ? class_getInstanceMethod(meta, NSSelectorFromString(@"supportsSystemAccounts"))
             : NULL;
    if (!method) {
        Log(@"legacy5 supportsSystemAccounts not found");
        return;
    }
    method_setImplementation(method, (IMP)TE5NoSystemAccounts);
}

__attribute__((constructor)) static void TE5Install(void) {
    @autoreleasepool {
        NSString *version =
            [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
        BOOL twitter5 = [version isKindOfClass:NSString.class] && [version integerValue] == 5;
        if (!twitter5 && !TE5IsTweetbot()) return;
        TE5InstallFoundationShims();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                           T5HeaderStart();
                       });
        if (TE5IsTweetbot())
            LogPath = [NSHomeDirectory()
                stringByAppendingPathComponent:@"Documents/TweetbotEnabler.log"];
        else if ([TE5Preferences()[@"debug"] boolValue])
            LogPath = [NSHomeDirectory()
                stringByAppendingPathComponent:@"Documents/TweetEnablerLegacy.log"];
        [NSURLProtocol registerClass:TE5Protocol.class];
        if (TE5IsTweetbot()) TE5InstallQuoteLabel();
        TE5InstallTransportSwitch();
        TE5InstallDetailText();
        TE5InstallPushRouter();
        T5InstallMemory();
        dispatch_async(dispatch_get_main_queue(), ^{
            TE5InstallBridgeBypass();
        });

        TE5DisableSystemAccounts();
        Log(@"legacy5 loaded");
    }
}

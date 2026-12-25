// Legacy list reads use current GraphQL; only completion-handler GETs opt in.
#import "ListCompatSpec.h"
#include <float.h>
static NSString *const TEListAdapterKey = @"TECompatListAdapter";
static NSString *TEListKind(NSURLRequest *r) {
    if (![r.HTTPMethod isEqual:@"GET"]) return nil;
    NSString *p = r.URL.path;
    if ([p isEqual:@"/i/api/1.1/lists/statuses.json"] || [p isEqual:@"/1.1/lists/statuses.json"])
        return @"LegacyListTimeline";
    if ([p isEqual:@"/i/api/1.1/lists/members.json"] || [p isEqual:@"/1.1/lists/members.json"])
        return @"LegacyListMembers";
    return nil;
}
static NSDictionary *TEListParameters(NSURLRequest *r) {
    NSMutableDictionary *p = [NSMutableDictionary dictionary];
    for (NSURLQueryItem *q in [NSURLComponents componentsWithURL:r.URL resolvingAgainstBaseURL:NO]
             .queryItems)
        if (q.value) p[q.name] = q.value;
    return p;
}
static BOOL TEListNumeric(id s) {
    return
        [s isKindOfClass:NSString.class] && [s length] > 0 && [s length] <= 20 &&
        [s rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location ==
            NSNotFound;
}
static pthread_mutex_t TEListLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary *TEListCursors;
static unsigned long long TEListSequence = 4000000000000000000ULL;
static NSString *TEListCachePath(void) {
    return
        [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject
            stringByAppendingPathComponent:@"TEListPagination-v1.plist"];
}
static void TEListLoadCacheLocked(void) {
    if (TEListCursors) return;
    TEListCursors = [NSMutableDictionary dictionary];
    NSString *path = TEListCachePath();
    if (!path) return;
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path
                                                                              error:NULL];
    if ([attributes[NSFileSize] unsignedLongLongValue] > 2 * 1024 * 1024) return;
    NSDictionary *stored = [NSDictionary dictionaryWithContentsOfFile:path];
    id entries = stored[@"entries"];
    if (![entries isKindOfClass:NSDictionary.class] || [entries count] > 256) return;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    for (id key in entries) {
        id value = entries[key];
        if (![key isKindOfClass:NSString.class] || [key length] > 256 ||
            ![value isKindOfClass:NSDictionary.class])
            continue;
        id cursor = value[@"cursor"], expiry = value[@"expires"];
        if ([cursor isKindOfClass:NSString.class] && [cursor length] <= 4096 &&
            [expiry isKindOfClass:NSNumber.class] && [expiry doubleValue] > now &&
            [expiry doubleValue] <= now + 3600)
            TEListCursors[key] = value;
    }
    id sequence = stored[@"sequence"];
    if ([sequence isKindOfClass:NSNumber.class] &&
        [sequence unsignedLongLongValue] >= TEListSequence &&
        [sequence unsignedLongLongValue] < 8000000000000000000ULL)
        TEListSequence = [sequence unsignedLongLongValue];
}
static void TEListPersistCacheLocked(void) {
    NSString *path = TEListCachePath();
    if (!path) return;
    NSDictionary *record = @{@"entries" : TEListCursors ?: @{}, @"sequence" : @(TEListSequence)};
    if ([record writeToFile:path atomically:YES]) chmod(path.fileSystemRepresentation, 0600);
}
// Session/list scope remains in process memory, never included in diagnostics.
static NSString *TEListScope(NSURLRequest *r) {
    NSDictionary *p = TEListParameters(r);
    NSString *token = @"";
    for (NSString *piece in
         [[r valueForHTTPHeaderField:@"Cookie"] componentsSeparatedByString:@";"]) {
        NSString *part =
            [piece stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([part hasPrefix:@"auth_token="]) token = [part substringFromIndex:11];
    }
    NSData *bytes = [token dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
    NSMutableString *hash = [NSMutableString string];
    for (NSUInteger i = 0; i < sizeof(digest); i++)
        [hash appendFormat:@"%02x", digest[i]];
    return [NSString stringWithFormat:@"%@|%@|%@", hash, p[@"list_id"], TEListKind(r)];
}
static NSString *TEListCursor(NSURLRequest *r, NSString *token) {
    pthread_mutex_lock(&TEListLock);
    TEListLoadCacheLocked();
    NSDictionary *entry = TEListCursors[[TEListScope(r) stringByAppendingFormat:@"|%@", token]];
    NSString *value = [entry[@"expires"] doubleValue] > NSDate.date.timeIntervalSince1970
                          ? entry[@"cursor"]
                          : nil;
    pthread_mutex_unlock(&TEListLock);
    return value;
}
static NSString *TEListSaveCursorLocked(NSString *scope, NSString *cursor, NSString *token) {
    if (!token) token = [NSString stringWithFormat:@"%llu", ++TEListSequence];
    NSString *key = [scope stringByAppendingFormat:@"|%@", token];
    if (TEListCursors.count >= 256 && !TEListCursors[key]) {
        NSString *oldest = nil;
        double expiry = DBL_MAX;
        for (NSString *candidate in TEListCursors) {
            double stamp = [TEListCursors[candidate][@"expires"] doubleValue];
            if (stamp < expiry) {
                oldest = candidate;
                expiry = stamp;
            }
        }
        if (oldest) [TEListCursors removeObjectForKey:oldest];
    }
    TEListCursors[key] =
        @{@"cursor" : cursor,
          @"expires" : @(NSDate.date.timeIntervalSince1970 + 3600)};
    return token;
}
static NSString *TEListSaveCursor(NSURLRequest *r, NSString *cursor, NSString *token) {
    if (![cursor isKindOfClass:NSString.class] || !cursor.length || cursor.length > 4096)
        return @"0";
    NSString *scope = TEListScope(r);
    pthread_mutex_lock(&TEListLock);
    TEListLoadCacheLocked();
    NSString *saved = TEListSaveCursorLocked(scope, cursor, token);
    TEListPersistCacheLocked();
    pthread_mutex_unlock(&TEListLock);
    return saved;
}
static void TEListSavePageCursors(NSURLRequest *r, NSString *cursor, NSSet *boundaries) {
    if (![cursor isKindOfClass:NSString.class] || !cursor.length || cursor.length > 4096) return;
    NSString *scope = TEListScope(r);
    pthread_mutex_lock(&TEListLock);
    TEListLoadCacheLocked();
    for (NSString *last in boundaries) {
        TEListSaveCursorLocked(scope, cursor, last);
        unsigned long long number = [last longLongValue];
        if (number)
            TEListSaveCursorLocked(scope, cursor, [NSString stringWithFormat:@"%llu", number - 1]);
    }
    TEListPersistCacheLocked();
    pthread_mutex_unlock(&TEListLock);
}
static NSURLRequest *TEListRequest(NSURLRequest *r, NSString **op) {
    NSString *kind = TEListKind(r);
    if (!kind || ![NSURLProtocol propertyForKey:TEListAdapterKey inRequest:r]) return nil;
    NSDictionary *p = TEListParameters(r);
    if (!TEListNumeric(p[@"list_id"])) return nil;
    NSMutableDictionary *vars = [@{
        @"listId" : p[@"list_id"],
        @"count" : @(MAX(1, MIN(100, p[@"count"] ? [p[@"count"] integerValue] : 20)))
    } mutableCopy];
    NSString *token = [kind isEqual:@"LegacyListMembers"] ? p[@"cursor"] : p[@"max_id"];
    if (token.length && ![token isEqual:@"-1"] && ![token isEqual:@"0"]) {
        NSString *cursor = TEListCursor(r, token);
        Log([NSString
            stringWithFormat:@"list-compat page_request=1 cursor_match=%d", cursor != nil]);
        if (!cursor) return nil;
        vars[@"cursor"] = cursor;
    }
    NSString *query =
        [kind isEqual:@"LegacyListMembers"] ? TEListMembersOperation : TEListTimelineOperation;
    NSURLComponents *u = [NSURLComponents
        componentsWithString:[@"https://api.x.com/graphql/" stringByAppendingString:query]];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *key in @[ @"variables", @"features", @"fieldToggles" ]) {
        id obj = [key isEqual:@"variables"]  ? vars
                 : [key isEqual:@"features"] ? TEListDefaultFeatures()
                                             : @{@"withArticleRichContentState" : @NO};
        NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:0 error:NULL];
        [items addObject:[NSURLQueryItem queryItemWithName:key
                                                     value:[[NSString alloc]
                                                               initWithData:data
                                                                   encoding:NSUTF8StringEncoding]]];
    }
    u.queryItems = items;
    NSMutableURLRequest *out = [r mutableCopy];
    out.URL = u.URL;
    [out setValue:NativeBearer forHTTPHeaderField:@"Authorization"];
    [out setValue:@"gzip, deflate" forHTTPHeaderField:@"Accept-Encoding"];
    [NSURLProtocol setProperty:@YES forKey:AppliedKey inRequest:out];
    if (op) *op = kind;
    return out;
}
static NSDictionary *TEListLegacyUser(id result) {
    if (![result isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *legacy = result[@"legacy"];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if ([legacy isKindOfClass:NSDictionary.class]) [out addEntriesFromDictionary:legacy];
    for (NSString *key in @[
             @"screen_name",
             @"name",
             @"created_at",
             @"url",
             @"description",
             @"entities",
             @"profile_image_url_https",
             @"profile_banner_url",
             @"protected",
             @"verified",
             @"verified_type",
             @"is_blue_verified",
             @"followers_count",
             @"friends_count",
             @"favourites_count",
             @"statuses_count",
             @"listed_count",
             @"media_count",
             @"following",
             @"followed_by",
             @"blocking",
             @"blocked_by",
             @"muting",
             @"notifications",
             @"want_retweets",
             @"follow_request_sent",
             @"can_dm",
             @"can_media_tag",
             @"default_profile",
             @"default_profile_image",
             @"pinned_tweet_ids_str"
         ])
        if (result[key] && result[key] != NSNull.null) out[key] = result[key];
    NSDictionary *core = [result[@"core"] isKindOfClass:NSDictionary.class] ? result[@"core"] : nil;
    for (NSString *key in @[ @"screen_name", @"name", @"created_at" ])
        if ([core[key] isKindOfClass:NSString.class]) out[key] = core[key];
    if ([result[@"location"] isKindOfClass:NSString.class]) out[@"location"] = result[@"location"];
    NSDictionary *mapping = @{
        @"avatar" : @{@"image_url" : @"profile_image_url_https"},
        @"banner" : @{@"image_url" : @"profile_banner_url"},
        @"location" : @{@"location" : @"location"},
        @"privacy" : @{@"protected" : @"protected"},
        @"verification" : @{@"verified" : @"verified"},
        @"profile_bio" : @{@"description" : @"description", @"entities" : @"entities"},
        @"relationship_counts" :
            @{@"followers" : @"followers_count", @"following" : @"friends_count"},
        @"tweet_counts" : @{@"tweets" : @"statuses_count", @"media_tweets" : @"media_count"},
        @"action_counts" : @{@"favorites_count" : @"favourites_count"}
    };
    for (NSString *group in mapping)
        if ([result[group] isKindOfClass:NSDictionary.class])
            for (NSString *key in mapping[group]) {
                id value = result[group][key];
                if (value && value != NSNull.null) out[mapping[group][key]] = value;
            }
    NSDictionary *perspectives =
        [result[@"relationship_perspectives"] isKindOfClass:NSDictionary.class]
            ? result[@"relationship_perspectives"]
            : nil;
    for (NSString *key in @[
             @"following", @"followed_by", @"blocking", @"blocked_by", @"muting", @"notifications",
             @"want_retweets", @"follow_request_sent", @"can_dm", @"can_media_tag"
         ])
        if (perspectives[key] && perspectives[key] != NSNull.null) out[key] = perspectives[key];
    NSString *uid = result[@"rest_id"] ?: out[@"id_str"];
    if (!TEListNumeric(uid) || ![out[@"screen_name"] isKindOfClass:NSString.class] ||
        ![out[@"screen_name"] length] || ![out[@"name"] isKindOfClass:NSString.class])
        return nil;
    out[@"id_str"] = uid;
    out[@"id"] = @([uid longLongValue]);
    return out;
}
static NSString *TEListLegacyMediaURL(NSString *value) {
    if (![value isKindOfClass:NSString.class]) return value;
    NSString *lower = value.lowercaseString;
    if ([lower isEqual:@"pic.x.com"] || [lower hasPrefix:@"pic.x.com/"])
        return [@"pic.twitter.com"
            stringByAppendingString:[value substringFromIndex:@"pic.x.com".length]];
    if (![lower hasPrefix:@"https://pic.x.com/"] && ![lower hasPrefix:@"http://pic.x.com/"])
        return value;
    NSURLComponents *url = [NSURLComponents componentsWithString:value];
    if (![url.host.lowercaseString isEqual:@"pic.x.com"]) return value;
    url.host = @"pic.twitter.com";
    return url.string ?: value;
}
static id TEListLegacyMediaEntities(id value, NSUInteger depth) {
    if (depth > 16) return value;
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *copy = nil;
        for (id key in value) {
            id item = value[key];
            id next = ([@[ @"display_url", @"expanded_url", @"url" ] containsObject:key] &&
                       [item isKindOfClass:NSString.class])
                          ? TEListLegacyMediaURL(item)
                          : TEListLegacyMediaEntities(item, depth + 1);
            if (next != item) {
                if (!copy) copy = [value mutableCopy];
                copy[key] = next;
            }
        }
        return copy ?: value;
    }
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableArray *copy = nil;
        NSUInteger index = 0;
        for (id item in value) {
            id next = TEListLegacyMediaEntities(item, depth + 1);
            if (next != item) {
                if (!copy) copy = [value mutableCopy];
                copy[index] = next;
            }
            index++;
        }
        return copy ?: value;
    }
    return value;
}
static void TEListApplyNote(id result, NSMutableDictionary *out) {
    NSDictionary *note = [result[@"note_tweet"] isKindOfClass:NSDictionary.class]
                             ? result[@"note_tweet"]
                             : nil,
                 *results = [note[@"note_tweet_results"] isKindOfClass:NSDictionary.class]
                                ? note[@"note_tweet_results"]
                                : nil,
                 *body = [results[@"result"] isKindOfClass:NSDictionary.class] ? results[@"result"]
                                                                               : nil;
    NSString *text = [body[@"text"] isKindOfClass:NSString.class] ? body[@"text"] : nil;
    if (!text.length) return;
    out[@"full_text"] = text;
    out[@"text"] = text;
    out[@"display_text_range"] = @[ @0, @(text.length) ];
    out[@"truncated"] = @NO;
    NSDictionary *entities =
        [body[@"entity_set"] isKindOfClass:NSDictionary.class] ? body[@"entity_set"] : nil;
    if (entities) {
        NSMutableDictionary *merged = [out[@"entities"] isKindOfClass:NSDictionary.class]
                                          ? [out[@"entities"] mutableCopy]
                                          : [NSMutableDictionary new];
        for (NSString *key in @[ @"urls", @"hashtags", @"symbols", @"user_mentions" ])
            if ([entities[key] isKindOfClass:NSArray.class]) merged[key] = entities[key];
        out[@"entities"] = merged;
    }
    static NSUInteger remaining = 16;
    pthread_mutex_lock(&LogLock);
    BOOL emit = remaining > 0;
    if (emit) remaining--;
    pthread_mutex_unlock(&LogLock);
    if (emit) Log(@"list-compat note full_text=1 entities_preserved=1");
}
static NSDictionary *TEListLegacyTweet(id result) {
    if (![result isKindOfClass:NSDictionary.class]) return nil;
    if ([result[@"tweet"] isKindOfClass:NSDictionary.class]) result = result[@"tweet"];
    NSDictionary *legacy = result[@"legacy"];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if ([legacy isKindOfClass:NSDictionary.class]) [out addEntriesFromDictionary:legacy];
    for (NSString *key in @[
             @"full_text",
             @"created_at",
             @"lang",
             @"entities",
             @"extended_entities",
             @"display_text_range",
             @"favorite_count",
             @"retweet_count",
             @"reply_count",
             @"quote_count",
             @"favorited",
             @"retweeted",
             @"conversation_id_str",
             @"in_reply_to_status_id_str",
             @"in_reply_to_user_id_str",
             @"in_reply_to_screen_name",
             @"is_quote_status",
             @"source",
             @"retweeted_status_result",
             @"quoted_status_id_str"
         ])
        if (result[key] && result[key] != NSNull.null) out[key] = result[key];
    for (NSString *key in @[
             @"possibly_sensitive", @"possibly_sensitive_editable", @"withheld_in_countries",
             @"withheld_scope", @"truncated"
         ])
        if (result[key] && result[key] != NSNull.null) out[key] = result[key];
    TEListApplyNote(result, out);
    for (NSString *key in @[ @"entities", @"extended_entities" ])
        if ([out[key] isKindOfClass:NSDictionary.class])
            out[key] = TEListLegacyMediaEntities(out[key], 0);
    NSString *tid = result[@"rest_id"] ?: out[@"id_str"];
    if (!TEListNumeric(tid) || ![out[@"full_text"] isKindOfClass:NSString.class]) return nil;
    NSDictionary *core = [result[@"core"] isKindOfClass:NSDictionary.class] ? result[@"core"] : nil,
                 *userResults = [core[@"user_results"] isKindOfClass:NSDictionary.class]
                                    ? core[@"user_results"]
                                    : nil;
    out[@"id_str"] = tid;
    out[@"id"] = @([tid longLongValue]);
    NSDictionary *user = TEListLegacyUser(userResults[@"result"]);
    if (!user) return nil;
    out[@"user"] = user;
    NSDictionary *retweetResult = [out[@"retweeted_status_result"] isKindOfClass:NSDictionary.class]
                                      ? out[@"retweeted_status_result"]
                                      : nil,
                 *quoteResult = [result[@"quoted_status_result"] isKindOfClass:NSDictionary.class]
                                    ? result[@"quoted_status_result"]
                                    : nil;
    NSDictionary *retweet = TEListLegacyTweet(retweetResult[@"result"]);
    if (retweet) out[@"retweeted_status"] = retweet;
    NSDictionary *quote = TEListLegacyTweet(quoteResult[@"result"]);
    if (quote) out[@"quoted_status"] = quote;
    if (out[@"full_text"]) out[@"text"] = out[@"full_text"];
    return out;
}
static void TEListFindInstructions(id obj, NSMutableArray *found, NSUInteger depth) {
    if (depth > 12) return;
    if ([obj isKindOfClass:NSDictionary.class]) {
        if ([obj[@"instructions"] isKindOfClass:NSArray.class])
            [found addObjectsFromArray:obj[@"instructions"]];
        else
            for (id key in obj)
                TEListFindInstructions(obj[key], found, depth + 1);
    } else if ([obj isKindOfClass:NSArray.class])
        for (id item in obj)
            TEListFindInstructions(item, found, depth + 1);
}
static void TEListReadItem(id content, BOOL members, NSMutableArray *items, NSMutableSet *seen,
                           NSUInteger depth) {
    if (depth > 5 || ![content isKindOfClass:NSDictionary.class]) return;
    id results = content[members ? @"user_results" : @"tweet_results"];
    id result = [results isKindOfClass:NSDictionary.class] ? results[@"result"] : nil;
    NSDictionary *legacy = members ? TEListLegacyUser(result) : TEListLegacyTweet(result);
    if (legacy && ![seen containsObject:legacy[@"id_str"]]) {
        [seen addObject:legacy[@"id_str"]];
        [items addObject:legacy];
    }
    for (NSString *key in @[ @"itemContent", @"item" ])
        if (content[key]) TEListReadItem(content[key], members, items, seen, depth + 1);
    if ([content[@"items"] isKindOfClass:NSArray.class])
        for (id item in content[@"items"])
            TEListReadItem(item, members, items, seen, depth + 1);
}
static id TEListResponse(id obj, NSURLRequest *original) {
    if (![obj isKindOfClass:NSDictionary.class]) return nil;
    id errors = obj[@"errors"];
    if (([errors isKindOfClass:NSArray.class] || [errors isKindOfClass:NSDictionary.class]) &&
        [errors count])
        return nil;
    id data = obj[@"data"];
    id list = [data isKindOfClass:NSDictionary.class] ? data[@"list"] : nil;
    if (![list isKindOfClass:NSDictionary.class]) return nil;
    NSMutableArray *instructions = [NSMutableArray array];
    TEListFindInstructions(list, instructions, 0);
    if (!instructions.count) return nil;
    BOOL members = [TEListKind(original) isEqual:@"LegacyListMembers"];
    NSMutableArray *items = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSString *bottom = nil;
    for (id instruction in instructions) {
        if (![instruction isKindOfClass:NSDictionary.class]) continue;
        NSMutableArray *entries = [NSMutableArray array];
        if ([instruction[@"entries"] isKindOfClass:NSArray.class])
            [entries addObjectsFromArray:instruction[@"entries"]];
        if ([instruction[@"entry"] isKindOfClass:NSDictionary.class])
            [entries addObject:instruction[@"entry"]];
        for (id entry in entries) {
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *content = entry[@"content"];
            if (![content isKindOfClass:NSDictionary.class]) continue;
            if ([content[@"cursorType"] isEqual:@"Bottom"]) bottom = content[@"value"];
            TEListReadItem(content, members, items, seen, 0);
        }
    }
    if (members) {
        NSString *next = TEListSaveCursor(original, bottom, nil);
        return @{
            @"users" : items,
            @"next_cursor" : @([next longLongValue]),
            @"next_cursor_str" : next,
            @"previous_cursor" : @0,
            @"previous_cursor_str" : @"0"
        };
    }
    NSDictionary *p = TEListParameters(original);
    NSMutableArray *filtered = [NSMutableArray array];
    for (NSDictionary *tweet in items) {
        unsigned long long tid = [tweet[@"id_str"] longLongValue];
        if (p[@"since_id"] && tid <= [p[@"since_id"] longLongValue]) continue;
        if ([p[@"include_rts"] isEqual:@"false"] && tweet[@"retweeted_status"]) continue;
        [filtered addObject:tweet];
    }
    // Native oldestStatus selects by date after its own filtering, not JSON order.
    // Any root post already delivered in this page can identify its Bottom cursor.
    NSMutableSet *boundaries = [NSMutableSet new];
    for (NSArray *page in @[ items, filtered ]) {
        NSString *last = [page lastObject][@"id_str"];
        if (last) [boundaries addObject:last];
    }
    for (NSDictionary *tweet in filtered)
        if (tweet[@"id_str"]) [boundaries addObject:tweet[@"id_str"]];
    Log([NSString stringWithFormat:@"list-compat page_response=1 bottom=%d boundaries=%lu",
                                   [bottom isKindOfClass:NSString.class] && bottom.length > 0,
                                   (unsigned long)boundaries.count]);
    TEListSavePageCursors(original, bottom, boundaries);
    return filtered;
}

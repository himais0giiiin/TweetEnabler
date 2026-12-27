#pragma once
// Twitter API v1 (2012) object shapes for Twitter for iOS 5.0.x.
// Field set and defaults follow Preloading/TwitterAPIBridge (GPL-3.0),
// bridge/bridge.go. Input objects come from the shared TweetEnabler
// GraphQL normalizers (TEListLegacyTweet / TEListLegacyUser).
#import <Foundation/Foundation.h>

static id T5Null(void) {
    return NSNull.null;
}
static BOOL T5IsString(id value) {
    return [value isKindOfClass:NSString.class];
}
static BOOL T5IsDict(id value) {
    return [value isKindOfClass:NSDictionary.class];
}
static BOOL T5IsArray(id value) {
    return [value isKindOfClass:NSArray.class];
}

// Twitter snowflake -> unix milliseconds (activity positions).
static long long T5SnowflakeMillis(NSString *ident) {
    long long value = [ident longLongValue];
    return value > 0 ? (value >> 22) + 1288834974657LL : 0;
}

// The v1 client indexes entities in UTF-16 code units; the GraphQL legacy
// object counts Unicode code points. Map every index through the text.
static NSArray *T5CodePointTable(NSString *text) {
    // Most tweets have no surrogate pairs: then both counts agree, no table.
    NSUInteger length = text.length;
    unichar stack[512];
    unichar *chars = length <= 512 ? stack : malloc(length * sizeof(unichar));
    if (!chars) return nil;
    [text getCharacters:chars range:NSMakeRange(0, length)];
    BOOL pairs = NO;
    for (NSUInteger i = 0; i < length; i++)
        if (CFStringIsSurrogateHighCharacter(chars[i])) {
            pairs = YES;
            break;
        }
    if (chars != stack) free(chars);
    if (!pairs) return nil;
    NSMutableArray *table = [NSMutableArray arrayWithCapacity:text.length + 1];
    NSUInteger unit = 0;
    while (unit < text.length) {
        [table addObject:@(unit)];
        unichar c = [text characterAtIndex:unit];
        unit += (CFStringIsSurrogateHighCharacter(c) && unit + 1 < text.length &&
                 CFStringIsSurrogateLowCharacter([text characterAtIndex:unit + 1]))
                    ? 2
                    : 1;
    }
    [table addObject:@(text.length)];
    return table;
}
static id T5ConvertIndices(id indices, NSArray *table) {
    if (!T5IsArray(indices) || [indices count] != 2) return indices;
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:2];
    for (id value in indices) {
        if (![value respondsToSelector:@selector(integerValue)]) return indices;
        NSInteger point = [value integerValue];
        if (point < 0) point = 0;
        [out
            addObject:point < (NSInteger)table.count ? table[(NSUInteger)point] : table.lastObject];
    }
    return out;
}
// X counts entity offsets on the HTML-unescaped text.
static NSString *T5UnescapeHTML(NSString *text) {
    if (!T5IsString(text) || [text rangeOfString:@"&"].location == NSNotFound) return text;
    NSString *out = text;
    for (NSArray *pair in @[
             @[ @"&lt;", @"<" ], @[ @"&gt;", @">" ], @[ @"&quot;", @"\"" ], @[ @"&#39;", @"'" ],
             @[ @"&amp;", @"&" ]
         ])
        out = [out stringByReplacingOccurrencesOfString:pair[0] withString:pair[1]];
    return out;
}
// Escapes & < > and moves UTF-16 entity offsets past each insertion.
static NSString *T5EscapeHTMLMoving(NSString *plain, NSDictionary **entities) {
    if (!T5IsString(plain) ||
        [plain rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"&<>"]]
                .location == NSNotFound)
        return plain;
    NSMutableString *out = [NSMutableString stringWithCapacity:plain.length + 16];
    NSUInteger *shift = calloc(plain.length + 1, sizeof(NSUInteger));
    if (!shift) return plain;
    NSUInteger added = 0;
    for (NSUInteger i = 0; i < plain.length; i++) {
        shift[i] = added;
        unichar c = [plain characterAtIndex:i];
        NSString *rep = c == '&' ? @"&amp;" : c == '<' ? @"&lt;" : c == '>' ? @"&gt;" : nil;
        if (rep) {
            [out appendString:rep];
            added += rep.length - 1;
        } else
            [out appendFormat:@"%C", c];
    }
    shift[plain.length] = added;
    NSMutableDictionary *moved = [NSMutableDictionary dictionary];
    for (NSString *key in *entities) {
        id rows = (*entities)[key];
        if (!T5IsArray(rows)) {
            moved[key] = rows;
            continue;
        }
        NSMutableArray *list = [NSMutableArray array];
        for (NSDictionary *row in rows) {
            NSArray *indices = T5IsDict(row) ? row[@"indices"] : nil;
            if (!T5IsArray(indices) || indices.count != 2) {
                [list addObject:row];
                continue;
            }
            NSUInteger a = MIN((NSUInteger)[indices[0] integerValue], plain.length),
                       b = MIN((NSUInteger)[indices[1] integerValue], plain.length);
            NSMutableDictionary *copy = [row mutableCopy];
            copy[@"indices"] = @[ @(a + shift[a]), @(b + shift[b]) ];
            [list addObject:copy];
        }
        moved[key] = list;
    }
    free(shift);
    *entities = moved;
    return out;
}
static NSUInteger T5DroppedEntities;
static NSDictionary *T5ConvertEntities(NSDictionary *entities, NSString *text) {
    if (!T5IsDict(entities)) entities = @{};
    text = T5UnescapeHTML(text);
    NSArray *table = T5IsString(text) ? T5CodePointTable(text) : nil;
    BOOL needsMap = table && table.count != text.length + 1;
    NSUInteger limit = T5IsString(text) ? text.length : 0;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *key in @[ @"hashtags", @"urls", @"user_mentions", @"symbols", @"media" ]) {
        id rows = entities[key];
        if (!T5IsArray(rows)) {
            if (![key isEqual:@"media"]) out[key] = @[];
            continue;
        }
        NSMutableArray *converted = [NSMutableArray arrayWithCapacity:[rows count]];
        for (id row in rows) {
            if (!T5IsDict(row)) continue;
            NSMutableDictionary *entity = [row mutableCopy];
            if (needsMap) entity[@"indices"] = T5ConvertIndices(entity[@"indices"], table);
            // An out-of-range entity makes the tweet detail view throw
            // (NSMutableAttributedString setColor:inRange:), so drop it.
            NSArray *indices = entity[@"indices"];
            if (!T5IsArray(indices) || indices.count != 2 ||
                ![indices[0] respondsToSelector:@selector(integerValue)] ||
                ![indices[1] respondsToSelector:@selector(integerValue)]) {
                T5DroppedEntities++;
                continue;
            }
            NSInteger from = [indices[0] integerValue], to = [indices[1] integerValue];
            if (from < 0 || to < from || (NSUInteger)to > limit) {
                T5DroppedEntities++;
                continue;
            }
            for (id field in [entity.allKeys copy])
                if (entity[field] == NSNull.null) [entity removeObjectForKey:field];
            if ([key isEqual:@"media"]) {
                // 5.0.x only renders photos; video entries still have a photo thumbnail.
                entity[@"type"] = @"photo";
                if (T5IsString(entity[@"media_url_https"]) && !T5IsString(entity[@"media_url"]))
                    entity[@"media_url"] = entity[@"media_url_https"];
                [entity removeObjectForKey:@"video_info"];
                [entity removeObjectForKey:@"ext_media_availability"];
            }
            if ([key isEqual:@"user_mentions"] && T5IsString(entity[@"id_str"]) && !entity[@"id"])
                entity[@"id"] = @([entity[@"id_str"] longLongValue]);
            [converted addObject:entity];
        }
        // GraphQL lists every photo of a tweet in entities.media with the same
        // t.co indices; 5.0.x replaces each one and its ranges overrun the text.
        // v1 carried one media entity, so keep the first.
        if ([key isEqual:@"media"] && converted.count > 1)
            [converted removeObjectsInRange:NSMakeRange(1, converted.count - 1)];
        if (converted.count || ![key isEqual:@"media"]) out[key] = converted;
    }
    return out;
}

static NSDictionary *T5UserUncached(NSDictionary *source);
// While a timeline converts, one author's user object is built once.
static NSString *const T5UserCacheKey = @"T5UserCache";
static NSDictionary *T5User(NSDictionary *source) {
    if (!T5IsDict(source)) return nil;
    NSMutableDictionary *cache = NSThread.currentThread.threadDictionary[T5UserCacheKey];
    NSString *ident = cache && T5IsString(source[@"id_str"]) ? source[@"id_str"] : nil;
    NSDictionary *hit = ident ? cache[ident] : nil;
    if (hit && hit[@"source"] == source) return hit[@"user"];
    NSDictionary *user = T5UserUncached(source);
    if (ident && user) cache[ident] = @{@"source" : source, @"user" : user};
    return user;
}
static NSDictionary *T5UserUncached(NSDictionary *source) {
    if (!T5IsDict(source)) return nil;
    NSMutableDictionary *user = [source mutableCopy];
    for (id key in [user.allKeys copy])
        if (user[key] == NSNull.null) [user removeObjectForKey:key];
    [user removeObjectForKey:@"status"];
    [user removeObjectForKey:@"pinned_tweet_ids_str"];
    NSString *avatar =
        T5IsString(user[@"profile_image_url_https"]) ? user[@"profile_image_url_https"] : @"";
    NSDictionary *strings = @{
        @"name" : @"",
        @"screen_name" : @"",
        @"location" : @"",
        @"description" : @"",
        @"url" : @"",
        @"profile_image_url" : avatar,
        @"profile_image_url_https" : avatar,
        @"profile_banner_url" : @"",
        @"profile_banner_url_https" : @"",
        @"profile_background_image_url" : @"",
        @"profile_background_image_url_https" : @"",
        @"profile_background_color" : @"C0DEED",
        @"profile_link_color" : @"0084B4",
        @"profile_text_color" : @"333333",
        @"profile_sidebar_fill_color" : @"DDEEF6",
        @"profile_sidebar_border_color" : @"C0DEED",
        @"lang" : @"en",
        @"created_at" : @"Thu Jan 01 00:00:00 +0000 2009",
        @"time_zone" : @""
    };
    for (NSString *key in strings)
        if (!T5IsString(user[key])) user[key] = strings[key];
    if (!T5IsString(source[@"profile_banner_url_https"]) && T5IsString(user[@"profile_banner_url"]))
        user[@"profile_banner_url_https"] = user[@"profile_banner_url"];
    for (NSString *key in @[
             @"protected", @"verified", @"following", @"follow_request_sent", @"notifications",
             @"geo_enabled", @"contributors_enabled", @"is_translator", @"profile_background_tile",
             @"profile_use_background_image", @"default_profile", @"default_profile_image",
             @"show_all_inline_media"
         ])
        if (![user[key] isKindOfClass:NSNumber.class]) user[key] = @NO;
    for (NSString *key in @[
             @"followers_count", @"friends_count", @"statuses_count", @"favourites_count",
             @"listed_count", @"utc_offset"
         ])
        if (![user[key] isKindOfClass:NSNumber.class]) user[key] = @0;
    if (T5IsString(user[@"description"])) user[@"description"] = user[@"description"];
    // The expanded URL is what 5.0.x shows on profiles; t.co needs a hop.
    NSArray *urls = user[@"entities"][@"url"][@"urls"];
    if (T5IsArray(urls) && [urls count] && T5IsString([urls[0] objectForKey:@"expanded_url"]))
        user[@"url"] = [urls[0] objectForKey:@"expanded_url"];
    [user removeObjectForKey:@"entities"];
    return user;
}

static NSString *const T5DefaultSource = @"<a href=\"https://x.com\" rel=\"nofollow\">Twitter</a>";
// Link cards (see TEInjectPollCards): the current
// card's binding values become a 5.0.x summary card ("cards.summaries").
static NSDictionary *T5CardBindings(NSDictionary *card) {
    NSDictionary *legacy = T5IsDict(card[@"legacy"]) ? card[@"legacy"] : card;
    id values = legacy[@"binding_values"];
    if (T5IsDict(values)) return values;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if (T5IsArray(values))
        for (NSDictionary *pair in values)
            if (T5IsDict(pair) && T5IsString(pair[@"key"]) && T5IsDict(pair[@"value"]))
                out[pair[@"key"]] = pair[@"value"];
    return out;
}
static NSDictionary *T5CardImage(NSDictionary *bindings, NSArray *names) {
    for (NSString *name in names) {
        NSDictionary *image =
            T5IsDict(bindings[name][@"image_value"]) ? bindings[name][@"image_value"] : nil;
        if (T5IsString(image[@"url"])) return image;
    }
    return nil;
}
static NSDictionary *T5Cards(NSDictionary *card, NSDictionary *entities) {
    if (!T5IsDict(card)) return nil;
    NSDictionary *legacy = T5IsDict(card[@"legacy"]) ? card[@"legacy"] : card;
    NSString *name = T5IsString(legacy[@"name"]) ? legacy[@"name"] : @"";
    if (![name hasPrefix:@"summary"]) return nil;
    NSDictionary *bindings = T5CardBindings(card);
    NSString *title =
        T5IsString(bindings[@"title"][@"string_value"]) ? bindings[@"title"][@"string_value"] : nil;
    if (!title.length) return nil;
    NSString *link = T5IsString(legacy[@"url"]) ? legacy[@"url"]
                     : T5IsString(bindings[@"card_url"][@"string_value"])
                         ? bindings[@"card_url"][@"string_value"]
                         : nil;
    for (NSDictionary *url in T5IsArray(entities[@"urls"]) ? entities[@"urls"] : @[])
        if ([url[@"url"] isEqual:link] && T5IsString(url[@"expanded_url"]))
            link = url[@"expanded_url"];
    if (!link.length) return nil;
    NSMutableDictionary *summary = [@{@"url" : link, @"title" : title} mutableCopy];
    NSString *digest = T5IsString(bindings[@"description"][@"string_value"])
                           ? bindings[@"description"][@"string_value"]
                           : nil;
    if (digest.length) summary[@"description"] = digest;
    NSDictionary *small = T5CardImage(
        bindings, @[ @"thumbnail_image", @"summary_photo_image_small", @"thumbnail_image_small" ]);
    NSDictionary *large =
        T5CardImage(bindings,
                    @[
                        @"thumbnail_image_large", @"summary_photo_image",
                        @"thumbnail_image_original", @"summary_photo_image_original"
                    ])
            ?: small;
    if (small || large) {
        NSDictionary *base = small ?: large;
        NSMutableDictionary *image = [@{
            @"image_url" : base[@"url"],
            @"width" : base[@"width"] ?: @0,
            @"height" : base[@"height"] ?: @0
        } mutableCopy];
        if (large[@"url"]) image[@"image_url_2x"] = large[@"url"];
        summary[@"images"] = @[ image ];
    }
    return @{@"summaries" : @[ summary ]};
}

static NSDictionary *T5Tweet(NSDictionary *source, NSUInteger depth) {
    if (!T5IsDict(source) || depth > 4) return nil;
    NSMutableDictionary *tweet = [source mutableCopy];
    NSString *text = T5IsString(source[@"full_text"]) ? source[@"full_text"]
                     : T5IsString(source[@"text"])    ? source[@"text"]
                                                      : @"";
    NSDictionary *entities = T5ConvertEntities(source[@"entities"], text);
    // 5.0.x has no quoted-tweet view: end the text with a link to the quote.
    NSDictionary *permalink =
        T5IsDict(source[@"quoted_status_permalink"]) ? source[@"quoted_status_permalink"] : nil;
    NSString *quoteURL = T5IsString(permalink[@"url"]) ? permalink[@"url"] : nil,
             *quoteExpanded =
                 T5IsString(permalink[@"expanded"]) ? permalink[@"expanded"] : quoteURL;
    if (quoteURL.length && [text rangeOfString:quoteURL].location == NSNotFound &&
        (!quoteExpanded || [text rangeOfString:quoteExpanded].location == NSNotFound)) {
        NSString *base = T5UnescapeHTML(text);
        NSString *separator = base.length ? @" " : @"";
        NSUInteger start = base.length + separator.length;
        text = [NSString stringWithFormat:@"%@%@%@", text, separator, quoteURL];
        NSMutableDictionary *merged = [entities mutableCopy];
        NSMutableArray *urls = [merged[@"urls"] mutableCopy] ?: [NSMutableArray array];
        [urls addObject:@{
            @"url" : quoteURL,
            @"expanded_url" : quoteExpanded ?: quoteURL,
            @"display_url" : T5IsString(permalink[@"display"]) ? permalink[@"display"] : quoteURL,
            @"indices" : @[ @(start), @(start + quoteURL.length) ]
        }];
        merged[@"urls"] = urls;
        entities = merged;
    }
    // 5.0.x lays entities out on the text exactly as sent (indices are used as
    // UTF-16 offsets into it), so send the unescaped text the offsets refer to.
    // v1 sent HTML-escaped text; 5.0.x unescapes it again and shifts entities
    // (unescapeHTMLEntitiesFixingTwitterEntities:). Escape the plain text the
    // same way so literal "&lt;"-like text survives, moving offsets with it.
    NSString *plain = T5UnescapeHTML(text);
    tweet[@"text"] = T5EscapeHTMLMoving(plain, &entities);
    [tweet removeObjectForKey:@"full_text"];
    tweet[@"entities"] = entities;
    [tweet removeObjectForKey:@"quoted_status_permalink"];
    [tweet removeObjectForKey:@"extended_entities"];
    [tweet removeObjectForKey:@"display_text_range"];
    [tweet removeObjectForKey:@"retweeted_status_result"];
    [tweet removeObjectForKey:@"quoted_status"];
    NSDictionary *cards = T5Cards(source[@"card"], entities);
    if (cards) tweet[@"cards"] = cards;
    [tweet removeObjectForKey:@"card"];
    [tweet removeObjectForKey:@"ext"];
    if (T5IsDict(source[@"user"])) tweet[@"user"] = T5User(source[@"user"]);
    // 5.0.x merges statuses by id and follows retweetedStatus recursively
    // (displayText): keep one level only and never point a tweet at itself.
    NSDictionary *retweet = depth == 0 ? T5Tweet(source[@"retweeted_status"], depth + 1) : nil;
    if (retweet && ![retweet[@"id_str"] isEqual:tweet[@"id_str"]])
        tweet[@"retweeted_status"] = retweet;
    else
        [tweet removeObjectForKey:@"retweeted_status"];
    if (!T5IsString(tweet[@"source"])) tweet[@"source"] = T5DefaultSource;
    for (NSString *key in @[ @"favorited", @"retweeted", @"truncated", @"possibly_sensitive" ])
        if (![tweet[key] isKindOfClass:NSNumber.class]) tweet[key] = @NO;
    for (NSString *key in @[ @"retweet_count", @"favorite_count" ])
        if (![tweet[key] isKindOfClass:NSNumber.class]) tweet[key] = @0;
    for (NSString *key in @[
             @"coordinates", @"geo", @"place", @"contributors", @"in_reply_to_status_id",
             @"in_reply_to_status_id_str", @"in_reply_to_user_id", @"in_reply_to_user_id_str",
             @"in_reply_to_screen_name"
         ])
        if (!tweet[key]) tweet[key] = T5Null();
    for (NSString *key in @[ @"in_reply_to_status_id", @"in_reply_to_user_id" ]) {
        NSString *str = tweet[[key stringByAppendingString:@"_str"]];
        if (T5IsString(str) && str.length) tweet[key] = @([str longLongValue]);
    }
    if (T5IsString(tweet[@"id_str"])) tweet[@"id"] = @([tweet[@"id_str"] longLongValue]);
    return tweet;
}

// Rewrites any JSON tree the passthrough REST endpoints return: tweet-like
// dictionaries become v1 tweets, user-like dictionaries become v1 users.
static BOOL T5LooksLikeTweet(NSDictionary *value) {
    return T5IsString(value[@"id_str"]) &&
           (T5IsString(value[@"full_text"]) || T5IsString(value[@"text"])) &&
           T5IsDict(value[@"user"]);
}
static BOOL T5LooksLikeUser(NSDictionary *value) {
    return T5IsString(value[@"id_str"]) && T5IsString(value[@"screen_name"]) &&
           (value[@"followers_count"] || value[@"profile_image_url_https"]);
}
static id T5Fixup(id value, NSUInteger depth) {
    if (depth > 12) return value;
    if (T5IsDict(value)) {
        if (T5LooksLikeTweet(value)) return T5Tweet(value, 0) ?: value;
        if (T5LooksLikeUser(value)) return T5User(value) ?: value;
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:[value count]];
        for (id key in value)
            out[key] = T5Fixup(value[key], depth + 1);
        return out;
    }
    if (T5IsArray(value)) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:[value count]];
        for (id item in value)
            [out addObject:T5Fixup(item, depth + 1)];
        return out;
    }
    return value;
}

static NSArray *T5TweetArray(id converted) {
    NSMutableArray *out = [NSMutableArray array];
    if (!T5IsArray(converted)) return out;
    for (id item in converted) {
        if (T5LooksLikeTweet(item)) {
            NSDictionary *tweet = T5Tweet(item, 0);
            if (tweet) [out addObject:tweet];
        }
    }
    return out;
}
static NSArray *T5UserArray(id converted) {
    NSMutableArray *out = [NSMutableArray array];
    if (!T5IsArray(converted)) return out;
    for (id item in converted) {
        if (T5IsDict(item) && !T5LooksLikeTweet(item) && T5IsString(item[@"screen_name"])) {
            NSDictionary *user = T5User(item);
            if (user) [out addObject:user];
        }
    }
    return out;
}

// /i/activity/about_me.json entries built from mentions (TwitterAPIBridge connect.go).
static NSArray *T5MentionActivity(NSArray *tweets) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *tweet in tweets) {
        NSString *position =
            [NSString stringWithFormat:@"%lld", T5SnowflakeMillis(tweet[@"id_str"])];
        [out addObject:@{
            @"action" : @"mention",
            @"created_at" : tweet[@"created_at"] ?: @"",
            @"max_position" : position,
            @"min_position" : position,
            @"sources" : @[],
            @"targets" : @[],
            @"target_objects" : @[ tweet ]
        }];
    }
    return out;
}
// One X notification-timeline entry -> one v1 activity
// (TwitterAPIBridge connect.go: favorite -> targets, retweet ->
// target_objects, mention/reply -> target_objects with no sources).
static NSString *T5TwitterDate(long long millis) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
    formatter.dateFormat = @"EEE MMM dd HH:mm:ss Z yyyy";
    return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:millis / 1000.0]];
}
static id T5Path(id value, NSArray *keys) {
    for (NSString *key in keys) {
        if (!T5IsDict(value)) return nil;
        value = value[key];
    }
    return value;
}
static NSDictionary *T5ActivityFromEntry(NSDictionary *entry, NSDictionary *(*userNormalizer)(id),
                                         NSDictionary *(*tweetNormalizer)(id)) {
    NSDictionary *content = T5Path(entry, @[ @"content", @"itemContent" ]);
    if (!T5IsDict(content)) return nil;
    NSString *type = content[@"__typename"] ?: content[@"itemType"];
    if ([type isEqual:@"TimelineTweet"]) {
        NSDictionary *tweet =
            T5Tweet(tweetNormalizer(T5Path(content, @[ @"tweet_results", @"result" ])), 0);
        if (!tweet) return nil;
        NSString *position =
            [NSString stringWithFormat:@"%lld", T5SnowflakeMillis(tweet[@"id_str"])];
        NSString *action = T5IsString(tweet[@"in_reply_to_status_id_str"]) ? @"reply" : @"mention";
        return @{
            @"action" : action,
            @"created_at" : tweet[@"created_at"] ?: @"",
            @"max_position" : position,
            @"min_position" : position,
            @"sources" : @[],
            @"targets" : @[],
            @"target_objects" : @[ tweet ]
        };
    }
    if (![type isEqual:@"TimelineNotification"]) return nil;
    NSString *icon = T5Path(content, @[ @"notification_icon" ]);
    NSString *action = [icon isEqual:@"heart_icon"]     ? @"favorite"
                       : [icon isEqual:@"retweet_icon"] ? @"retweet"
                       : [icon isEqual:@"person_icon"]  ? @"follow"
                                                        : nil;
    if (!action) return nil;
    NSDictionary *template = T5Path(content, @[ @"template" ]);
    NSMutableArray *sources = [NSMutableArray array], *tweets = [NSMutableArray array];
    for (NSDictionary *ref in T5IsArray(template[@"from_users"]) ? template[@"from_users"] : @[]) {
        NSDictionary *user = T5User(userNormalizer(T5Path(ref, @[ @"user_results", @"result" ])));
        if (user) [sources addObject:user];
    }
    for (NSDictionary *ref in T5IsArray(template[@"target_objects"]) ? template[@"target_objects"]
                                                                     : @[]) {
        NSDictionary *tweet =
            T5Tweet(tweetNormalizer(T5Path(ref, @[ @"tweet_results", @"result" ])), 0);
        if (tweet) [tweets addObject:tweet];
    }
    if (!sources.count) return nil;
    if (![action isEqual:@"follow"] && !tweets.count) return nil;
    id stamp = T5Path(content, @[ @"timestamp_ms" ]) ?: T5Path(entry, @[ @"sortIndex" ]);
    long long millis =
        [stamp respondsToSelector:@selector(longLongValue)] ? [stamp longLongValue] : 0;
    if (millis <= 0) return nil;
    NSString *position = [NSString stringWithFormat:@"%lld", millis];
    BOOL favorite = [action isEqual:@"favorite"];
    return @{
        @"action" : action,
        @"created_at" : T5TwitterDate(millis),
        @"max_position" : position,
        @"min_position" : position,
        @"sources" : sources,
        @"targets" : favorite ? tweets : @[],
        @"target_objects" : favorite ? @[] : tweets
    };
}

// DM entries from inbox_initial_state / inbox_timeline / dm/new2 ->
// v1 direct message objects. direction: 1 sent by me, 0 received, -1 any.
static NSArray *T5DirectMessages(NSDictionary *box, NSString *me, NSInteger direction) {
    NSDictionary *users = T5IsDict(box[@"users"]) ? box[@"users"] : @{};
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *entry in T5IsArray(box[@"entries"]) ? box[@"entries"] : @[]) {
        NSDictionary *message = T5IsDict(entry) ? entry[@"message"] : nil,
                     *data = T5IsDict(message) ? message[@"message_data"] : nil;
        if (!T5IsDict(data)) continue;
        NSString *sender = [data[@"sender_id"] description],
                 *recipient = [data[@"recipient_id"] description];
        if (!sender.length || !recipient.length) continue;
        BOOL mine = [sender isEqual:me];
        if ((direction == 1 && !mine) || (direction == 0 && mine)) continue;
        NSString *ident = [(message[@"id"] ?: data[@"id"]) description];
        long long millis = [[(data[@"time"] ?: message[@"time"]) description] longLongValue];
        NSString *text = T5IsString(data[@"text"]) ? data[@"text"] : @"";
        NSDictionary *senderUser =
            T5User(users[sender])
                ?: T5User(
                       @{@"id_str" : sender,
                         @"id" : @([sender longLongValue])});
        NSDictionary *recipientUser =
            T5User(users[recipient])
                ?: T5User(
                       @{@"id_str" : recipient,
                         @"id" : @([recipient longLongValue])});
        [out addObject:@{
            @"id" : @([ident longLongValue]),
            @"id_str" : ident,
            @"text" : T5UnescapeHTML(text),
            @"created_at" : millis > 0 ? T5TwitterDate(millis) : @"",
            @"entities" : T5ConvertEntities(data[@"entities"], text),
            @"sender" : senderUser,
            @"recipient" : recipientUser,
            @"sender_id" : @([sender longLongValue]),
            @"sender_id_str" : sender,
            @"sender_screen_name" : senderUser[@"screen_name"] ?: @"",
            @"recipient_id" : @([recipient longLongValue]),
            @"recipient_id_str" : recipient,
            @"recipient_screen_name" : recipientUser[@"screen_name"] ?: @""
        }];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
        unsigned long long a = strtoull([x[@"id_str"] UTF8String], NULL, 10),
                           b = strtoull([y[@"id_str"] UTF8String], NULL, 10);
        return a > b ? NSOrderedAscending : a < b ? NSOrderedDescending : NSOrderedSame;
    }];
    return out;
}

// REST v2 notifications/all.json -> v1 activities.
static NSDictionary *T5RESTTweet(NSDictionary *tweets, NSDictionary *users, NSString *ident,
                                 NSUInteger depth) {
    NSDictionary *raw = T5IsString(ident) ? tweets[ident] : nil;
    if (!T5IsDict(raw) || depth > 2) return nil;
    NSMutableDictionary *tweet = [raw mutableCopy];
    NSString *author = [raw[@"user_id_str"] description];
    if (T5IsDict(users[author])) tweet[@"user"] = users[author];
    NSString *retweeted = raw[@"retweeted_status_id_str"];
    if (T5IsString(retweeted)) {
        NSDictionary *inner = T5RESTTweet(tweets, users, retweeted, depth + 1);
        if (inner) tweet[@"retweeted_status"] = inner;
    }
    [tweet removeObjectForKey:@"retweeted_status_id_str"];
    [tweet removeObjectForKey:@"quoted_status_id_str"];
    return T5IsDict(tweet[@"user"]) ? tweet : nil;
}
static NSArray *T5ActivitiesFromREST(NSDictionary *json, NSString **bottom) {
    NSDictionary *objects = T5IsDict(json[@"globalObjects"]) ? json[@"globalObjects"] : @{};
    NSDictionary *tweets = T5IsDict(objects[@"tweets"]) ? objects[@"tweets"] : @{},
                 *users = T5IsDict(objects[@"users"]) ? objects[@"users"] : @{},
                 *notifications =
                     T5IsDict(objects[@"notifications"]) ? objects[@"notifications"] : @{};
    NSMutableArray *out = [NSMutableArray array];
    NSArray *instructions = T5IsArray(T5Path(json, @[ @"timeline", @"instructions" ]))
                                ? T5Path(json, @[ @"timeline", @"instructions" ])
                                : @[];
    for (NSDictionary *instruction in instructions) {
        if (!T5IsDict(instruction)) continue;
        NSArray *entries = T5Path(instruction, @[ @"addEntries", @"entries" ]);
        for (NSDictionary *entry in T5IsArray(entries) ? entries : @[]) {
            if (!T5IsDict(entry)) continue;
            NSDictionary *cursor = T5Path(entry, @[ @"content", @"operation", @"cursor" ]);
            if (T5IsDict(cursor)) {
                if ([cursor[@"cursorType"] isEqual:@"Bottom"] && T5IsString(cursor[@"value"]) &&
                    bottom)
                    *bottom = cursor[@"value"];
                continue;
            }
            NSDictionary *content = T5Path(entry, @[ @"content", @"item", @"content" ]);
            long long millis = [[entry[@"sortIndex"] description] longLongValue];
            NSString *tweetID = T5Path(content, @[ @"tweet", @"id" ]);
            if (T5IsString(tweetID)) {
                NSDictionary *tweet = T5Tweet(T5RESTTweet(tweets, users, tweetID, 0), 0);
                if (!tweet) continue;
                NSString *position =
                    [NSString stringWithFormat:@"%lld", T5SnowflakeMillis(tweet[@"id_str"])];
                [out addObject:@{
                    @"action" : T5IsString(tweet[@"in_reply_to_status_id_str"]) ? @"reply"
                                                                                : @"mention",
                    @"created_at" : tweet[@"created_at"] ?: @"",
                    @"max_position" : position,
                    @"min_position" : position,
                    @"sources" : @[],
                    @"targets" : @[],
                    @"target_objects" : @[ tweet ]
                }];
                continue;
            }
            NSString *noteID = T5Path(content, @[ @"notification", @"id" ]);
            NSDictionary *note = T5IsString(noteID) ? notifications[noteID] : nil;
            if (!T5IsDict(note)) continue;
            NSString *icon = T5Path(note, @[ @"icon", @"id" ]);
            NSString *action = [icon isEqual:@"heart_icon"]     ? @"favorite"
                               : [icon isEqual:@"retweet_icon"] ? @"retweet"
                               : [icon isEqual:@"person_icon"]  ? @"follow"
                                                                : nil;
            if (!action) continue;
            NSDictionary *aggregate = T5Path(note, @[ @"template", @"aggregateUserActionsV1" ]);
            NSMutableArray *sources = [NSMutableArray array], *targets = [NSMutableArray array];
            for (NSDictionary *ref in T5IsArray(aggregate[@"fromUsers"]) ? aggregate[@"fromUsers"]
                                                                         : @[]) {
                NSDictionary *user = T5User(users[[T5Path(ref, @[ @"user", @"id" ]) description]]);
                if (user) [sources addObject:user];
            }
            for (NSDictionary *ref in T5IsArray(aggregate[@"targetObjects"])
                     ? aggregate[@"targetObjects"]
                     : @[]) {
                NSDictionary *tweet =
                    T5Tweet(T5RESTTweet(tweets, users, T5Path(ref, @[ @"tweet", @"id" ]), 0), 0);
                if (tweet) [targets addObject:tweet];
            }
            if (!sources.count) continue;
            if (![action isEqual:@"follow"] && !targets.count) continue;
            if (millis <= 0) millis = [[note[@"timestampMs"] description] longLongValue];
            if (millis <= 0) continue;
            NSString *position = [NSString stringWithFormat:@"%lld", millis];
            BOOL favorite = [action isEqual:@"favorite"];
            [out addObject:@{
                @"action" : action,
                @"created_at" : T5TwitterDate(millis),
                @"max_position" : position,
                @"min_position" : position,
                @"sources" : sources,
                @"targets" : favorite ? targets : @[],
                @"target_objects" : favorite ? @[] : targets
            }];
        }
    }
    return out;
}

static NSArray *T5RelatedResults(NSArray *tweets, NSString *focal) {
    // TweetDetail lists the thread above the focal tweet first, then replies.
    NSMutableArray *results = [NSMutableArray array];
    BOOL seenFocal = NO;
    for (NSDictionary *tweet in tweets) {
        if ([tweet[@"id_str"] isEqual:focal]) {
            seenFocal = YES;
            continue;
        }
        if (seenFocal && ![tweet[@"in_reply_to_status_id_str"] isKindOfClass:NSString.class])
            continue;
        [results addObject:@{
            @"kind" : @"Tweet",
            @"score" : @1,
            @"value" : tweet,
            @"annotations" : @{@"ConversationRole" : seenFocal ? @"Descendant" : @"Ancestor"}
        }];
    }
    if (!seenFocal) {
        // Focal tweet missing from the page: keep only replies.
        NSMutableArray *replies = [NSMutableArray array];
        for (NSDictionary *item in results)
            if ([item[@"value"][@"in_reply_to_status_id_str"] isKindOfClass:NSString.class])
                [replies addObject:@{
                    @"kind" : @"Tweet",
                    @"score" : @1,
                    @"value" : item[@"value"],
                    @"annotations" : @{@"ConversationRole" : @"Descendant"}
                }];
        results = replies;
    }
    if (!results.count) return @[];
    return @[ @{
        @"annotations" : @[],
        @"resultType" : @"Tweet",
        @"score" : @1,
        @"groupName" : @"TweetsWithConversation",
        @"results" : results
    } ];
}

static NSDictionary *T5Error(NSInteger code, NSString *message) {
    return @{
        @"errors" : @[
            @{@"code" : @(code),
              @"message" : message ?: @""}
        ],
        @"error" : message ?: @""
    };
}

static NSDictionary *T5Settings(NSString *screenName) {
    NSTimeZone *tz = [NSTimeZone localTimeZone];
    NSString *tzName = tz.name ?: @"UTC";
    return @{
        @"sleep_time" : @{@"enabled" : @NO, @"start_time" : T5Null(), @"end_time" : T5Null()},
        @"trend_location" : @[ @{
            @"name" : @"Worldwide",
            @"woeid" : @1,
            @"placeType" : @{@"name" : @"Supername", @"code" : @19},
            @"country" : @"",
            @"url" : @"http://where.yahooapis.com/v1/place/1",
            @"countryCode" : T5Null()
        } ],
        @"language" : TEPreferredClientLanguage(nil),
        @"always_use_https" : @YES,
        @"discoverable_by_email" : @NO,
        @"geo_enabled" : @NO,
        @"protected" : @NO,
        @"screen_name" : screenName ?: @"",
        @"time_zone" : @{@"name" : tzName, @"tzinfo_name" : tzName, @"utc_offset" : @((NSInteger)tz.secondsFromGMT)}
    };
}
static NSDictionary *T5Configuration(void) {
    NSDictionary *size = ^NSDictionary *(NSInteger w, NSInteger h, NSString *resize) {
        return @{@"w" : @(w), @"h" : @(h), @"resize" : resize};
    }
    (150, 150, @"crop");
    return @{
        @"characters_reserved_per_media" : @23,
        @"max_media_per_upload" : @1,
        @"photo_size_limit" : @3145728,
        @"short_url_length" : @23,
        @"short_url_length_https" : @23,
        @"photo_sizes" : @{
            @"thumb" : size,
            @"small" : @{@"w" : @340, @"h" : @480, @"resize" : @"fit"},
            @"medium" : @{@"w" : @600, @"h" : @1200, @"resize" : @"fit"},
            @"large" : @{@"w" : @1024, @"h" : @2048, @"resize" : @"fit"}
        },
        @"non_username_paths" : @[
            @"about", @"account", @"download", @"help", @"i", @"login", @"logout", @"privacy",
            @"search", @"settings", @"signup", @"tos"
        ]
    };
}
// Trend names from a guide.json response: every {"trend":{"name":...}}.
static void T5CollectTrends(id value, NSMutableArray *out, NSMutableSet *seen, NSUInteger depth) {
    if (depth > 20 || out.count >= 30) return;
    if (T5IsDict(value)) {
        NSDictionary *trend = value[@"trend"];
        if (T5IsDict(trend) && T5IsString(trend[@"name"]) && [trend[@"name"] length] &&
            ![seen containsObject:trend[@"name"]]) {
            [seen addObject:trend[@"name"]];
            [out addObject:trend[@"name"]];
        }
        for (id key in value)
            T5CollectTrends(value[key], out, seen, depth + 1);
    } else if (T5IsArray(value))
        for (id item in value)
            T5CollectTrends(item, out, seen, depth + 1);
}
static NSArray *T5TrendNames(id json) {
    NSMutableArray *out = [NSMutableArray array];
    T5CollectTrends(json, out, [NSMutableSet set], 0);
    return out;
}
static NSArray *T5Trends(NSArray *names) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
    formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    NSString *now = [formatter stringFromDate:NSDate.date];
    NSMutableArray *trends = [NSMutableArray array];
    NSMutableCharacterSet *allowed = [NSMutableCharacterSet alphanumericCharacterSet];
    for (NSString *name in names) {
        NSMutableString *query = [NSMutableString string];
        for (const unsigned char *c = (const unsigned char *)name.UTF8String; c && *c; c++) {
            if (*c < 0x80 && [allowed characterIsMember:*c])
                [query appendFormat:@"%c", *c];
            else
                [query appendFormat:@"%%%02X", *c];
        }
        [trends addObject:@{
            @"name" : name,
            @"query" : query,
            @"url" : [@"http://twitter.com/search/?q=" stringByAppendingString:query],
            @"promoted_content" : NSNull.null,
            @"events" : NSNull.null
        }];
    }
    return @[ @{
        @"trends" : trends,
        @"as_of" : now,
        @"created_at" : now,
        @"locations" : @[
            @{@"name" : @"Worldwide",
              @"woeid" : @1}
        ]
    } ];
}
static NSArray *T5EmptyTrends(void) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
    formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    NSString *now = [formatter stringFromDate:NSDate.date];
    return @[ @{
        @"trends" : @[],
        @"as_of" : now,
        @"created_at" : now,
        @"locations" : @[
            @{@"name" : @"Worldwide",
              @"woeid" : @1}
        ]
    } ];
}

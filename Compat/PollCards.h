// The old TFNTwitterCanonicalStatus reads legacy.card; GraphQL stores it beside
// legacy. TFNTwitterCardData expects a binding_values dictionary, not an array.
static NSString *TELegacyTweetLink(NSString *value) {
    if (![value isKindOfClass:NSString.class]) return value;
    if ([value rangeOfString:@"x.com" options:NSCaseInsensitiveSearch].location == NSNotFound &&
        [value rangeOfString:@"%"].location == NSNotFound)
        return value;
    BOOL bare = [value.lowercaseString hasPrefix:@"x.com/"];
    NSURLComponents *url = [NSURLComponents
        componentsWithString:bare ? [@"https://" stringByAppendingString:value] : value];
    if (![@[ @"https", @"http" ] containsObject:url.scheme.lowercaseString] ||
        ![@[ @"x.com", @"www.x.com", @"mobile.x.com" ] containsObject:url.host.lowercaseString] ||
        url.user.length || url.password.length)
        return value;
    NSArray *parts = [url.path componentsSeparatedByString:@"/"];
    NSString *ident = nil;
    if (parts.count >= 4 && [parts[2] isEqual:@"status"])
        ident = parts[3];
    else if (parts.count >= 5 && [parts[1] isEqual:@"i"] && [parts[2] isEqual:@"web"] &&
             [parts[3] isEqual:@"status"])
        ident = parts[4];
    if (!TEListNumeric(ident)) return value;
    url.host = @"twitter.com";
    NSString *out = url.string;
    if (!out) return value;
    return bare ? [out substringFromIndex:@"https://".length] : out;
}
static BOOL TEIsPollCardName(id name) {
    if (![name isKindOfClass:NSString.class]) return NO;
    static NSSet *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = [NSSet setWithArray:@[
            @"poll2choice_text_only", @"poll2choice_image", @"poll2choice_video",
            @"poll3choice_text_only", @"poll3choice_image", @"poll3choice_video",
            @"poll4choice_text_only", @"poll4choice_image", @"poll4choice_video"
        ]];
    });
    return [names containsObject:name];
}
static BOOL TEIsTweetURLField(id key) {
    static NSSet *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = [NSSet
            setWithArray:@[ @"url", @"expanded_url", @"display_url", @"expanded", @"display" ]];
    });
    return [names containsObject:key];
}
static NSDictionary *TELegacySupportedCard(id card) {
    if (![card isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *legacy =
        [card[@"legacy"] isKindOfClass:NSDictionary.class] ? card[@"legacy"] : card;
    if (!TEIsPollCardName(legacy[@"name"]) &&
        ![@[ @"summary", @"summary_large_image" ] containsObject:legacy[@"name"]])
        return nil;
    NSString *url =
        [legacy[@"url"] isKindOfClass:NSString.class] ? legacy[@"url"] : card[@"rest_id"];
    if (![url isKindOfClass:NSString.class] || !url.length) return nil;
    id source = legacy[@"binding_values"];
    NSMutableDictionary *bindings = [NSMutableDictionary dictionary];
    if ([source isKindOfClass:NSDictionary.class])
        [bindings addEntriesFromDictionary:source];
    else if ([source isKindOfClass:NSArray.class])
        for (id item in source) {
            if (![item isKindOfClass:NSDictionary.class] ||
                ![item[@"key"] isKindOfClass:NSString.class] ||
                ![item[@"value"] isKindOfClass:NSDictionary.class] || bindings[item[@"key"]])
                return nil;
            bindings[item[@"key"]] = item[@"value"];
        }
    if (!bindings.count) return nil;
    NSMutableDictionary *out = [legacy mutableCopy];
    out[@"url"] = url;
    out[@"binding_values"] = bindings;
    return out;
}
static id TEInjectPollCards(id value, NSUInteger depth, NSUInteger *found, NSUInteger *patched) {
    if (depth > 35) return value;
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *copy = nil;
        for (id key in value) {
            id child = TEInjectPollCards(value[key], depth + 1, found, patched);
            if ([child isKindOfClass:NSString.class] && TEIsTweetURLField(key))
                child = TELegacyTweetLink(child);
            if (child != value[key]) {
                if (!copy) copy = [value mutableCopy];
                copy[key] = child;
            }
        }
        NSDictionary *current = copy ?: value;
        NSDictionary *card = TELegacySupportedCard(current[@"card"]);
        if (card && [current[@"rest_id"] isKindOfClass:NSString.class]) {
            (*found)++;
            id legacy = current[@"legacy"];
            BOOL hasLegacy = [legacy isKindOfClass:NSDictionary.class];
            if (hasLegacy || [current[@"full_text"] isKindOfClass:NSString.class]) {
                if (!hasLegacy || ![legacy[@"card"] isEqual:card]) {
                    NSMutableDictionary *tweet =
                        hasLegacy ? [legacy mutableCopy] : [NSMutableDictionary dictionary];
                    tweet[@"card"] = card;
                    if (!copy) copy = [value mutableCopy];
                    copy[@"legacy"] = tweet;
                    (*patched)++;
                }
            }
        }
        return copy ?: value;
    }
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableArray *copy = nil;
        NSUInteger index = 0;
        for (id item in value) {
            id child = TEInjectPollCards(item, depth + 1, found, patched);
            if (child != item) {
                if (!copy) copy = [value mutableCopy];
                copy[index] = child;
            }
            index++;
        }
        return copy ?: value;
    }
    return value;
}

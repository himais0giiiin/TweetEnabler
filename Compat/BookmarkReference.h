// Adapted from twscrape API._gql_entries/_get_cursor (MIT).
// Copyright (c) 2023 vladkens. See THIRD_PARTY_NOTICES.md.
// https://github.com/vladkens/twscrape/blob/main/twscrape/api.py
static NSArray *TEBookmarkReferenceRawEntries(id value, NSUInteger depth) {
    if (depth > 35) return nil;
    if ([value isKindOfClass:NSDictionary.class]) {
        if ([value[@"entries"] isKindOfClass:NSArray.class]) return value[@"entries"];
        for (id key in value) {
            NSArray *found = TEBookmarkReferenceRawEntries(value[key], depth + 1);
            if (found) return found;
        }
    } else if ([value isKindOfClass:NSArray.class])
        for (id item in value) {
            NSArray *found = TEBookmarkReferenceRawEntries(item, depth + 1);
            if (found) return found;
        }
    return nil;
}
static NSArray *TEBookmarkReferenceEntries(id response) {
    NSArray *entries = TEBookmarkReferenceRawEntries(response, 0);
    NSMutableArray *items = [NSMutableArray new];
    for (id entry in entries) {
        if (![entry isKindOfClass:NSDictionary.class]) continue;
        id ident = entry[@"entryId"];
        BOOL excluded = NO;
        if ([ident isKindOfClass:NSString.class])
            for (NSString *prefix in
                 @[ @"cursor-", @"messageprompt-", @"module-", @"who-to-follow-" ])
                if ([ident hasPrefix:prefix]) {
                    excluded = YES;
                    break;
                }
        if (!excluded) [items addObject:entry];
    }
    return items;
}
static NSDictionary *TEBookmarkReferenceCursor(id value, NSString *type, NSUInteger depth) {
    if (depth > 35) return nil;
    if ([value isKindOfClass:NSDictionary.class]) {
        if ([value[@"cursorType"] isEqual:type] && [value[@"value"] isKindOfClass:NSString.class])
            return value;
        for (id key in value) {
            id found = TEBookmarkReferenceCursor(value[key], type, depth + 1);
            if (found) return found;
        }
    } else if ([value isKindOfClass:NSArray.class])
        for (id item in value) {
            id found = TEBookmarkReferenceCursor(item, type, depth + 1);
            if (found) return found;
        }
    return nil;
}

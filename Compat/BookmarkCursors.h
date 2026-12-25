// 7.29.1 replaces a cursor only when its entry ID stays the same across pages.
static id TEBookmarkStableCursorIDs(id value) {
    if (![value isKindOfClass:NSDictionary.class] ||
        ![value[@"globalObjects"] isKindOfClass:NSDictionary.class])
        return value;
    id timeline = value[@"timeline"];
    if (![timeline isKindOfClass:NSDictionary.class] || ![timeline[@"id"] isEqual:@"Bookmarks"] ||
        ![timeline[@"instructions"] isKindOfClass:NSArray.class])
        return value;
    NSMutableArray *instructions = nil;
    NSUInteger index = 0;
    for (id instruction in timeline[@"instructions"]) {
        id add = [instruction isKindOfClass:NSDictionary.class] ? instruction[@"addEntries"] : nil;
        id page = [add isKindOfClass:NSDictionary.class] ? add[@"entries"] : nil;
        NSMutableArray *entries = nil;
        NSUInteger row = 0;
        if ([page isKindOfClass:NSArray.class])
            for (id entry in page) {
                id content = [entry isKindOfClass:NSDictionary.class] ? entry[@"content"] : nil;
                id operation =
                    [content isKindOfClass:NSDictionary.class] ? content[@"operation"] : nil;
                id cursor =
                    [operation isKindOfClass:NSDictionary.class] ? operation[@"cursor"] : nil;
                id ident = [entry isKindOfClass:NSDictionary.class] ? entry[@"entryId"] : nil;
                if ([cursor isKindOfClass:NSDictionary.class] &&
                    [cursor[@"cursorType"] isEqual:@"Bottom"] &&
                    [cursor[@"value"] isKindOfClass:NSString.class] && [cursor[@"value"] length] &&
                    [ident isKindOfClass:NSString.class] && [ident hasPrefix:@"cursor-bottom-"] &&
                    ![ident isEqual:@"cursor-bottom-0"]) {
                    if (!entries) entries = [page mutableCopy];
                    NSMutableDictionary *copy = [entry mutableCopy];
                    copy[@"entryId"] = @"cursor-bottom-0";
                    entries[row] = copy;
                }
                row++;
            }
        if (entries) {
            if (!instructions) instructions = [timeline[@"instructions"] mutableCopy];
            NSMutableDictionary *newAdd = [add mutableCopy],
                                *newInstruction = [instruction mutableCopy];
            newAdd[@"entries"] = entries;
            newInstruction[@"addEntries"] = newAdd;
            instructions[index] = newInstruction;
        }
        index++;
    }
    if (!instructions) return value;
    NSMutableDictionary *out = [value mutableCopy], *newTimeline = [timeline mutableCopy];
    newTimeline[@"instructions"] = instructions;
    out[@"timeline"] = newTimeline;
    return out;
}
#import "BookmarkOrderCompat.h"
static id (*TEBookmarkOrigJSON)(id, SEL, NSData *, NSJSONReadingOptions, NSError **);

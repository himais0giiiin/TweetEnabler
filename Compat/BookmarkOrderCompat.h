// Keep bookmark save order from this exact response, not a per-page synthetic rank.
#import "BookmarkReference.h"
#include <limits.h>
static NSString *const TEBookmarkOrderKey = @"TECompatBookmarkOrderContext";
static BOOL TEBookmarkSortIndex(id value) {
    if (![value isKindOfClass:NSString.class] || ![value length] || [value length] > 19 ||
        [value rangeOfCharacterFromSet:[[NSCharacterSet
                                           characterSetWithCharactersInString:@"0123456789"]
                                           invertedSet]]
                .location != NSNotFound)
        return NO;
    return strtoull([value UTF8String], NULL, 10) <= LLONG_MAX;
}
static NSDictionary *TEBookmarkOrderContext(id response) {
    id data = [response isKindOfClass:NSDictionary.class] ? response[@"data"] : nil;
    id bookmarks = [data isKindOfClass:NSDictionary.class] ? data[@"bookmark_timeline_v2"] : nil;
    id timeline = [bookmarks isKindOfClass:NSDictionary.class] ? bookmarks[@"timeline"] : nil;
    id instructions = [timeline isKindOfClass:NSDictionary.class] ? timeline[@"instructions"] : nil;
    if (![instructions isKindOfClass:NSArray.class]) return nil;
    NSMutableDictionary *posts = [NSMutableDictionary new], *cursors = [NSMutableDictionary new];
    NSUInteger seen = 0;
    for (NSArray *page in @[ TEBookmarkReferenceEntries(response) ]) {
        for (id entry in page) {
            if (++seen > 512) return nil;
            if (![entry isKindOfClass:NSDictionary.class]) continue;
            id sort = entry[@"sortIndex"];
            id content = entry[@"content"];
            if (![content isKindOfClass:NSDictionary.class]) continue;
            id type = content[@"cursorType"];
            if ([@[ @"Top", @"Bottom" ] containsObject:type]) {
                if (!TEBookmarkSortIndex(sort) || ![content[@"value"] isKindOfClass:NSString.class])
                    return nil;
                cursors[type] = @{@"sort" : sort, @"value" : content[@"value"]};
                continue;
            }
            id item = content[@"itemContent"];
            id results = [item isKindOfClass:NSDictionary.class] ? item[@"tweet_results"] : nil;
            id tweet = [results isKindOfClass:NSDictionary.class] ? results[@"result"] : nil;
            if ([tweet isKindOfClass:NSDictionary.class] &&
                [tweet[@"tweet"] isKindOfClass:NSDictionary.class])
                tweet = tweet[@"tweet"];
            id ident = [tweet isKindOfClass:NSDictionary.class] ? tweet[@"rest_id"] : nil;
            if (TEListNumeric(ident)) {
                if (!TEBookmarkSortIndex(sort) || posts[ident]) return nil;
                posts[ident] = sort;
            }
        }
    }
    for (NSString *type in @[ @"Top", @"Bottom" ]) {
        NSDictionary *cursor = TEBookmarkReferenceCursor(response, type, 0);
        if (!cursor) continue;
        for (id instruction in instructions) {
            id page =
                [instruction isKindOfClass:NSDictionary.class] ? instruction[@"entries"] : nil;
            if (![page isKindOfClass:NSArray.class]) continue;
            for (id entry in page) {
                id content = [entry isKindOfClass:NSDictionary.class] ? entry[@"content"] : nil;
                if (content == cursor) {
                    id sort = entry[@"sortIndex"];
                    if (!TEBookmarkSortIndex(sort)) return nil;
                    cursors[type] = @{@"sort" : sort, @"value" : cursor[@"value"]};
                }
            }
        }
    }
    return cursors[@"Bottom"] ? @{@"posts" : posts, @"cursors" : cursors} : nil;
}
static id TEBookmarkApplyOrder(id value, NSDictionary *context) {
    if (!context || ![value isKindOfClass:NSDictionary.class] ||
        ![value[@"globalObjects"] isKindOfClass:NSDictionary.class])
        return value;
    id timeline = value[@"timeline"];
    if (![timeline isKindOfClass:NSDictionary.class] || ![timeline[@"id"] isEqual:@"Bookmarks"] ||
        ![timeline[@"instructions"] isKindOfClass:NSArray.class])
        return value;
    NSMutableArray *instructions = [NSMutableArray new];
    NSUInteger matched = 0;
    for (id instruction in timeline[@"instructions"]) {
        id add = [instruction isKindOfClass:NSDictionary.class] ? instruction[@"addEntries"] : nil;
        id page = [add isKindOfClass:NSDictionary.class] ? add[@"entries"] : nil;
        if (![page isKindOfClass:NSArray.class]) {
            [instructions addObject:instruction];
            continue;
        }
        NSMutableArray *entries = [NSMutableArray new];
        for (id entry in page) {
            if (![entry isKindOfClass:NSDictionary.class]) return value;
            id content = entry[@"content"];
            id operation = [content isKindOfClass:NSDictionary.class] ? content[@"operation"] : nil;
            id cursor = [operation isKindOfClass:NSDictionary.class] ? operation[@"cursor"] : nil;
            NSString *sort = nil;
            if ([cursor isKindOfClass:NSDictionary.class]) {
                id type = cursor[@"cursorType"];
                if (![type isKindOfClass:NSString.class]) return value;
                NSDictionary *source = context[@"cursors"][type];
                if (!source || ![source[@"value"] isEqual:cursor[@"value"]]) return value;
                sort = source[@"sort"];
            } else {
                id ident = entry[@"entryId"];
                if (![ident isKindOfClass:NSString.class] || ![ident hasPrefix:@"tweet-"])
                    return value;
                sort = context[@"posts"][[ident substringFromIndex:6]];
                if (!sort) return value;
                matched++;
            }
            NSMutableDictionary *copy = [entry mutableCopy];
            copy[@"sortIndex"] = sort;
            [entries addObject:copy];
        }
        NSMutableDictionary *newAdd = [add mutableCopy],
                            *newInstruction = [instruction mutableCopy];
        newAdd[@"entries"] = entries;
        newInstruction[@"addEntries"] = newAdd;
        [instructions addObject:newInstruction];
    }
    if (matched != [context[@"posts"] count]) return value;
    if ([context[@"fresh"] boolValue]) {
        BOOL hasClear = NO;
        for (id instruction in instructions)
            if ([instruction isKindOfClass:NSDictionary.class] && instruction[@"clearCache"])
                hasClear = YES;
        if (!hasClear) [instructions insertObject:@{@"clearCache" : @{}} atIndex:0];
    }
    NSMutableDictionary *out = [value mutableCopy], *newTimeline = [timeline mutableCopy];
    newTimeline[@"instructions"] = instructions;
    out[@"timeline"] = newTimeline;
    return TEBookmarkStableCursorIDs(out);
}
static void TEBookmarkWithOrderContext(NSDictionary *context, void (^work)(void)) {
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    id previous = thread[TEBookmarkOrderKey];
    if (context)
        thread[TEBookmarkOrderKey] = context;
    else
        [thread removeObjectForKey:TEBookmarkOrderKey];
    if (work) work();
    if (previous)
        thread[TEBookmarkOrderKey] = previous;
    else
        [thread removeObjectForKey:TEBookmarkOrderKey];
}
static NSData *(*TEBookmarkOrigEncode)(id, SEL, id, NSJSONWritingOptions, NSError **);
static NSData *TEBookmarkEncode(id self, SEL cmd, id value, NSJSONWritingOptions options,
                                NSError **error) {
    NSDictionary *context = NSThread.currentThread.threadDictionary[TEBookmarkOrderKey];
    id adapted = TEBookmarkApplyOrder(value, context);
    if (adapted != value) Log(@"bookmark-order encoded=1 source_order=1");
    return TEBookmarkOrigEncode(self, cmd, adapted, options, error);
}
static void TEInstallBookmarkOrderHook(void) {
    Class cls = object_getClass(NSJSONSerialization.class);
    SEL sel = @selector(dataWithJSONObject:options:error:);
    Method method = class_getInstanceMethod(cls, sel);
    char type[8] = {0};
    if (method) method_getReturnType(method, type, sizeof(type));
    if (method && type[0] == '@' && method_getNumberOfArguments(method) == 5)
        MSHookMessageEx(cls, sel, (IMP)TEBookmarkEncode, (IMP *)&TEBookmarkOrigEncode);
}

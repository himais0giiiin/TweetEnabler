#pragma once
// Timelines one entry at a time.
//
// A home timeline is about 1.2 MB of JSON and close to 100,000 objects once
// NSJSONSerialization has expanded it; 5.0.x reads a few percent of that.
// T5Skeleton() finds the "entries" arrays in the raw bytes and replaces every
// entry except cursors with {"te5_slice":[offset,length]}. The remaining JSON
// is small and keeps the order of the instructions. T5DirectEntry then parses
// one slice, converts it and frees it before the next one.
static NSString *const T5SliceKey = @"te5_slice", *const T5SliceDataKey = @"T5SliceData",
                       *const T5SliceFlatKey = @"T5SliceFlat",
                       *const T5SliceSinceKey = @"T5SliceSince";

// Index just past the JSON value that starts at `at`; 0 when malformed.
static NSUInteger T5SkipValue(const uint8_t *b, NSUInteger at, NSUInteger length) {
    NSUInteger depth = 0;
    while (at < length) {
        uint8_t c = b[at];
        if (c == '"') {
            for (at++; at < length && b[at] != '"'; at++)
                if (b[at] == '\\') at++;
            if (at >= length) return 0;
            at++;
            if (!depth) return at;
            continue;
        }
        if (c == '{' || c == '[')
            depth++;
        else if (c == '}' || c == ']') {
            if (!depth) return at;
            depth--;
            at++;
            if (!depth) return at;
            continue;
        } else if (!depth && c == ',')
            return at;
        at++;
    }
    return depth ? 0 : at;
}
static NSUInteger T5SkipSpace(const uint8_t *b, NSUInteger at, NSUInteger length) {
    while (at < length && (b[at] == ' ' || b[at] == '\n' || b[at] == '\r' || b[at] == '\t'))
        at++;
    return at;
}
static BOOL T5SliceIsCursor(const uint8_t *b, NSUInteger length) {
    static const char mark[] = "\"cursorType\"";
    // Cursor entries are a few hundred bytes; a tweet never is.
    return length < 4096 && memmem(b, length, mark, sizeof(mark) - 1) != NULL;
}
// nil when the bytes hold no "entries" array or are not well-formed.
static id T5Skeleton(NSData *data) {
    static const char name[] = "\"entries\"";
    const uint8_t *b = data.bytes;
    NSUInteger length = data.length, at = 0, copied = 0, slices = 0;
    if (!length) return nil;
    NSMutableData *out = [NSMutableData dataWithCapacity:16384];
    while (at < length) {
        if (b[at] != '"') {
            at++;
            continue;
        }
        NSUInteger start = at;
        for (at++; at < length && b[at] != '"'; at++)
            if (b[at] == '\\') at++;
        if (at >= length) return nil;
        at++;
        if (at - start != sizeof(name) - 1 || memcmp(b + start, name, sizeof(name) - 1)) continue;
        NSUInteger open = T5SkipSpace(b, at, length);
        if (open >= length || b[open] != ':') continue;
        open = T5SkipSpace(b, open + 1, length);
        if (open >= length || b[open] != '[') continue;
        at = open + 1;
        while (1) {
            at = T5SkipSpace(b, at, length);
            if (at >= length) return nil;
            if (b[at] == ']') {
                at++;
                break;
            }
            if (b[at] == ',') {
                at++;
                continue;
            }
            NSUInteger end = T5SkipValue(b, at, length);
            if (end <= at) return nil;
            if (b[at] == '{' && !T5SliceIsCursor(b + at, end - at)) {
                char ref[64];
                int n = snprintf(ref, sizeof(ref), "{\"te5_slice\":[%lu,%lu]}", (unsigned long)at,
                                 (unsigned long)(end - at));
                [out appendBytes:b + copied length:at - copied];
                [out appendBytes:ref length:(NSUInteger)n];
                copied = end;
                slices++;
            }
            at = end;
        }
    }
    if (!slices) return nil;
    [out appendBytes:b + copied length:length - copied];
    return [NSJSONSerialization JSONObjectWithData:out options:0 error:NULL];
}
// The entry behind a {"te5_slice":[offset,length]} reference.
static id T5SliceEntry(NSArray *slice) {
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    NSData *data = thread[T5SliceDataKey];
    if (!data || ![slice isKindOfClass:NSArray.class] || slice.count != 2) return nil;
    NSUInteger at = [slice[0] unsignedIntegerValue], length = [slice[1] unsignedIntegerValue];
    if (at > data.length || length > data.length - at) return nil;
    NSData *piece = [[NSData alloc] initWithBytesNoCopy:(void *)((const uint8_t *)data.bytes + at)
                                                 length:length
                                           freeWhenDone:NO];
    id entry = [NSJSONSerialization JSONObjectWithData:piece options:0 error:NULL];
    if ([thread[T5SliceFlatKey] boolValue]) {
        NSUInteger users = 0, tweets = 0;
        entry = TEFlatDetailResults(entry, 0, &users, &tweets);
    }
    return entry;
}
// The tweet id when the slice is a plain tweet the app already has. A tweet
// that mentions the account id anywhere is converted: it may be the user's
// own retweet, whose source id is needed to undo it.
static NSString *T5SliceKnown(NSArray *slice) {
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    NSArray *since = thread[T5SliceSinceKey];
    NSData *data = thread[T5SliceDataKey];
    if (!since || !data) return nil;
    NSUInteger at = [slice[0] unsignedIntegerValue], length = [slice[1] unsignedIntegerValue];
    if (at > data.length || length > data.length - at || length < 96) return nil;
    // X writes "content" first; entryId and sortIndex close the entry.
    static const char head[] = "},\"entryId\":\"tweet-";
    const NSUInteger skip = sizeof(head) - 1;
    const char *b = (const char *)data.bytes + at, *end = b + length,
               *id_ = memmem(end - 96, 96, head, skip);
    if (!id_) return nil;
    id_ += skip;
    char ident[24];
    NSUInteger n = 0;
    while (n < 20 && id_ + n < end && id_[n] >= '0' && id_[n] <= '9') {
        ident[n] = id_[n];
        n++;
    }
    static const char tail[] = "\",\"sortIndex\":\"";
    if (!n || (NSUInteger)(end - id_) < n + sizeof(tail) - 1 ||
        memcmp(id_ + n, tail, sizeof(tail) - 1))
        return nil;
    ident[n] = 0;
    if (strtoull(ident, NULL, 10) > strtoull([since[0] UTF8String], NULL, 10)) return nil;
    const char *account = [since[1] UTF8String];
    if (!account || !*account || memmem(b, length, account, strlen(account))) return nil;
    return @(ident);
}

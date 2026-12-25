static NSArray *TEMatches(NSString *text, NSString *pattern) {
    if (!text.length) return @[];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern
                                                                        options:0
                                                                          error:NULL];
    return [re matchesInString:text options:0 range:NSMakeRange(0, text.length)] ?: @[];
}
static NSString *TECapture(NSString *text, NSString *pattern, NSUInteger group) {
    NSTextCheckingResult *match = TEMatches(text, pattern).firstObject;
    return match && group < match.numberOfRanges
               ? [text substringWithRange:[match rangeAtIndex:group]]
               : nil;
}
static BOOL TESafePublicAssetURL(NSURL *url) {
    return [url.scheme.lowercaseString isEqual:@"https"] &&
           [url.host.lowercaseString isEqual:@"abs.twimg.com"] &&
           [url.path hasPrefix:@"/x-web/x-web/"] && [url.path hasSuffix:@".js"] && !url.user &&
           !url.password && !url.query;
}
static NSString *TEPublicEntry(NSString *html) {
    return TECapture(html,
                     @"https://abs\\.twimg\\.com/x-web/x-web/entry-client-[A-Za-z0-9_-]+\\.js", 0);
}
static NSArray *TEPublicAssetPaths(NSString *entry) {
    NSMutableOrderedSet *paths = [NSMutableOrderedSet orderedSet];
    for (NSString *pattern in @[
             @"from[\"'`]((?:\\./)?assets/[A-Za-z0-9_-]+\\.js)[\"'`]",
             @"((?:\\./)?assets/[A-Za-z0-9_-]+\\.js)"
         ])
        for (NSTextCheckingResult *m in TEMatches(entry, pattern))
            [paths addObject:[entry substringWithRange:[m rangeAtIndex:1]]];
    return paths.array;
}
static NSURL *TEPublicGeneratorURL(NSString *transport, NSURL *base) {
    NSRange header = [transport rangeOfString:@"x-client-transaction-id"];
    if (header.location == NSNotFound) return nil;
    NSURL *best = nil;
    NSUInteger distance = 5000;
    for (NSTextCheckingResult *m in TEMatches(
             transport,
             @"import\\(([\"'`])([^\"'`]+\\.js)\\1\\)\\.then\\(.{0,100}?\\.default\\(\\)\\)")) {
        if (m.range.location >= header.location || header.location - m.range.location >= distance)
            continue;
        NSURL *url = [[NSURL URLWithString:[transport substringWithRange:[m rangeAtIndex:2]]
                             relativeToURL:base] absoluteURL];
        if (TESafePublicAssetURL(url)) {
            best = url;
            distance = header.location - m.range.location;
        }
    }
    return best;
}
static NSString *TEJSONString(NSString *value) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:@[ value ?: @"" ] options:0 error:NULL];
    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    return text.length >= 2 ? [[text substringWithRange:NSMakeRange(1, text.length - 2)]
                                  stringByReplacingOccurrencesOfString:@"<"
                                                            withString:@"\\u003c"]
                            : nil;
}
static NSString *TEPrepareGenerator(NSString *source, NSURL *url) {
    NSString *local = TECapture(
        source,
        @"import\\{[A-Za-z_$][A-Za-z0-9_$]*\\s+as\\s+([A-Za-z_$][A-Za-z0-9_$]*)\\}from[\"'][^\"']+[\"'];?",
        1);
    NSString *exported =
        TECapture(source, @"export\\{([A-Za-z_$][A-Za-z0-9_$]*)\\s+as\\s+default\\};?", 1);
    if (!local || !exported) return nil;
    NSMutableString *code = [[source
        stringByReplacingOccurrencesOfString:@"import.meta.url"
                                  withString:TEJSONString(url.absoluteString)] mutableCopy];
    NSRegularExpression *imports = [NSRegularExpression
        regularExpressionWithPattern:
            @"import\\{[A-Za-z_$][A-Za-z0-9_$]*\\s+as\\s+[A-Za-z_$][A-Za-z0-9_$]*\\}from[\"'][^\"']+[\"'];?"
                             options:0
                               error:NULL];
    [imports replaceMatchesInString:code
                            options:0
                              range:NSMakeRange(0, code.length)
                       withTemplate:@""];
    NSRegularExpression *exports = [NSRegularExpression
        regularExpressionWithPattern:@"export\\{[A-Za-z_$][A-Za-z0-9_$]*\\s+as\\s+default\\};?"
                             options:0
                               error:NULL];
    [exports
        replaceMatchesInString:code
                       options:0
                         range:NSMakeRange(0, code.length)
                  withTemplate:[NSString stringWithFormat:@"window.__teGenerator=%@;", exported]];
    return [NSString
        stringWithFormat:
            @"(function(){var %@=function(init){var done=false;return function(){if(!done){done=true;return init();}};};%@\n})();",
            local, code];
}

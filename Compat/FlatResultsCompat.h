// Supply missing legacy dictionaries for current, flat TweetDetail results.
static id TEFlatDetailResults(id value, NSUInteger depth, NSUInteger *users, NSUInteger *tweets) {
    if (depth > 35) return value;
    if ([value isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *copy = nil;
        for (id key in value) {
            id child = TEFlatDetailResults(value[key], depth + 1, users, tweets);
            if (child != value[key]) {
                if (!copy) copy = [value mutableCopy];
                copy[key] = child;
            }
        }
        NSDictionary *current = copy ?: value;
        id legacy = current[@"legacy"];
        if (!legacy || legacy == NSNull.null) {
            NSDictionary *normalized = nil;
            if ([current[@"__typename"] isEqual:@"User"]) {
                normalized = TEListLegacyUser(current);
                if (normalized) (*users)++;
            } else if ([current[@"__typename"] isEqual:@"Tweet"]) {
                normalized = TEListLegacyTweet(current);
                if (normalized) (*tweets)++;
            }
            if (normalized) {
                if (!copy) copy = [value mutableCopy];
                copy[@"legacy"] = normalized;
            }
        }
        return copy ?: value;
    }
    if ([value isKindOfClass:NSArray.class]) {
        NSMutableArray *copy = nil;
        NSUInteger index = 0;
        for (id item in value) {
            id child = TEFlatDetailResults(item, depth + 1, users, tweets);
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

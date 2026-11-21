#import <Foundation/Foundation.h>
#import <Security/Security.h>

static inline BOOL TEIsDecimalID(NSString *value) {
    return [value isKindOfClass:[NSString class]] && value.length > 0 && value.length <= 20
        && [value rangeOfCharacterFromSet:
            [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location == NSNotFound;
}

static inline NSString *TERelayOrigin(NSDictionary *prefs) {
    id value = prefs[@"reply_relay_origin"];
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSURLComponents *url = [NSURLComponents componentsWithString:value];
    if (![url.scheme.lowercaseString isEqualToString:@"https"] || !url.host.length ||
        url.user || url.password || url.port || url.query || url.fragment ||
        (url.path.length && ![url.path isEqualToString:@"/"])) return nil;
    url.path = @"";
    return url.URL.absoluteString;
}

static inline NSDictionary *TERelayKeyQuery(NSString *origin) {
    return @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
             (__bridge id)kSecAttrService: @"com.himais0giiiin.twenabler.reply-relay",
             (__bridge id)kSecAttrAccount: origin};
}

static inline NSString *TEReadRelayKey(NSString *origin) {
    NSMutableDictionary *query = [TERelayKeyQuery(origin) mutableCopy];
    query[(__bridge id)kSecReturnData] = @YES;
    CFTypeRef result = NULL;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &result) != errSecSuccess) return nil;
    NSData *data = CFBridgingRelease(result);
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static inline BOOL TEStoreRelayKey(NSString *origin, NSString *key) {
    NSDictionary *query = TERelayKeyQuery(origin);
    if (!key.length) {
        OSStatus code = SecItemDelete((__bridge CFDictionaryRef)query);
        return code == errSecSuccess || code == errSecItemNotFound;
    }
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-"] invertedSet];
    if (key.length != 43 || [key rangeOfCharacterFromSet:invalid].location != NSNotFound) return NO;
    NSData *bytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *updates = @{(__bridge id)kSecValueData: bytes};
    OSStatus code = SecItemUpdate((__bridge CFDictionaryRef)query, (__bridge CFDictionaryRef)updates);
    if (code != errSecItemNotFound) return code == errSecSuccess;
    NSMutableDictionary *item = [query mutableCopy];
    [item addEntriesFromDictionary:updates];
    item[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;
    return SecItemAdd((__bridge CFDictionaryRef)item, NULL) == errSecSuccess;
}

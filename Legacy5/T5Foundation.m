// Minimal NSURLComponents / NSURLQueryItem for iOS 5 and 6, plus NSString
// methods the shared core calls that only exist on iOS 7/8. Compiled with
// T5Prefix.h, so the class names below expand to TE5URLComponents and
// TE5URLQueryItem. Only the members used by are implemented.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wunguarded-availability"
#pragma clang diagnostic ignored "-Wpartial-availability"

static NSString *TE5PercentDecode(NSString *value) {
    if (!value) return nil;
    CFStringRef decoded = CFURLCreateStringByReplacingPercentEscapes(
        kCFAllocatorDefault, (__bridge CFStringRef)value, CFSTR(""));
    return CFBridgingRelease(decoded);
}
static NSString *TE5PercentEncode(NSString *value, NSCharacterSet *allowed) {
    if (!value) return nil;
    const char *bytes = value.UTF8String;
    if (!bytes) return nil;
    NSMutableString *out = [NSMutableString stringWithCapacity:strlen(bytes)];
    for (const unsigned char *p = (const unsigned char *)bytes; *p; p++) {
        if (*p < 0x80 && [allowed characterIsMember:*p])
            [out appendFormat:@"%c", *p];
        else
            [out appendFormat:@"%%%02X", *p];
    }
    return out;
}
static NSCharacterSet *TE5QueryValueAllowed(void) {
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSCharacterSet
            characterSetWithCharactersInString:
                @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$'()*,;:@/?"];
    });
    return set;
}
static NSCharacterSet *TE5PathAllowed(void) {
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSCharacterSet
            characterSetWithCharactersInString:
                @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;=:@/"];
    });
    return set;
}

@implementation NSURLQueryItem {
    NSString *_te5Name, *_te5Value;
}
- (instancetype)initWithName:(NSString *)name value:(NSString *)value {
    if ((self = [super init])) {
        _te5Name = [name copy];
        _te5Value = [value copy];
    }
    return self;
}
+ (instancetype)queryItemWithName:(NSString *)name value:(NSString *)value {
    return [[self alloc] initWithName:name value:value];
}
- (NSString *)name {
    return _te5Name;
}
- (NSString *)value {
    return _te5Value;
}
- (id)copyWithZone:(NSZone *)zone {
    return self;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"%@=%@", _te5Name, _te5Value ?: @"(nil)"];
}
@end

@implementation NSURLComponents {
    NSString *_te5Scheme, *_te5Host, *_te5User, *_te5Path, *_te5Query, *_te5Fragment;
    NSNumber *_te5Port;
}
- (instancetype)init {
    return [super init];
}
- (instancetype)initWithString:(NSString *)string {
    if (![string isKindOfClass:NSString.class] || !(self = [super init])) return nil;
    NSString *rest = string;
    NSRange hash = [rest rangeOfString:@"#"];
    if (hash.location != NSNotFound) {
        _te5Fragment = [rest substringFromIndex:hash.location + 1];
        rest = [rest substringToIndex:hash.location];
    }
    NSRange question = [rest rangeOfString:@"?"];
    if (question.location != NSNotFound) {
        _te5Query = [rest substringFromIndex:question.location + 1];
        rest = [rest substringToIndex:question.location];
    }
    NSRange separator = [rest rangeOfString:@"://"];
    if (separator.location != NSNotFound) {
        _te5Scheme = [rest substringToIndex:separator.location];
        rest = [rest substringFromIndex:separator.location + 3];
        NSRange slash = [rest rangeOfString:@"/"];
        NSString *authority =
            slash.location == NSNotFound ? rest : [rest substringToIndex:slash.location];
        rest = slash.location == NSNotFound ? @"" : [rest substringFromIndex:slash.location];
        NSRange at = [authority rangeOfString:@"@" options:NSBackwardsSearch];
        if (at.location != NSNotFound) {
            _te5User = [authority substringToIndex:at.location];
            authority = [authority substringFromIndex:at.location + 1];
        }
        NSRange colon = [authority rangeOfString:@":" options:NSBackwardsSearch];
        if (colon.location != NSNotFound && [authority rangeOfString:@"]"].location == NSNotFound) {
            NSString *port = [authority substringFromIndex:colon.location + 1];
            authority = [authority substringToIndex:colon.location];
            if (port.length) _te5Port = @([port integerValue]);
        }
        _te5Host = authority.lowercaseString;
    }
    _te5Path = rest;
    return self;
}
+ (instancetype)componentsWithString:(NSString *)string {
    return [[self alloc] initWithString:string];
}
- (instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve {
    NSURL *source = resolve ? url.absoluteURL : url;
    return [self initWithString:source.absoluteString];
}
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve {
    return [[self alloc] initWithURL:url resolvingAgainstBaseURL:resolve];
}
- (id)copyWithZone:(NSZone *)zone {
    return [[self.class alloc] initWithString:self.string];
}
- (NSString *)scheme {
    return _te5Scheme;
}
- (void)setScheme:(NSString *)scheme {
    _te5Scheme = [scheme copy];
}
- (NSString *)host {
    return _te5Host;
}
- (void)setHost:(NSString *)host {
    _te5Host = [host copy];
}
- (NSNumber *)port {
    return _te5Port;
}
- (void)setPort:(NSNumber *)port {
    _te5Port = [port copy];
}
- (NSString *)percentEncodedPath {
    return _te5Path;
}
- (void)setPercentEncodedPath:(NSString *)path {
    _te5Path = [path copy];
}
- (NSString *)path {
    return TE5PercentDecode(_te5Path) ?: _te5Path;
}
- (void)setPath:(NSString *)path {
    _te5Path = TE5PercentEncode(path, TE5PathAllowed());
}
- (NSString *)percentEncodedQuery {
    return _te5Query;
}
- (void)setPercentEncodedQuery:(NSString *)query {
    _te5Query = [query copy];
}
- (NSString *)query {
    return TE5PercentDecode(_te5Query);
}
- (void)setQuery:(NSString *)query {
    _te5Query = TE5PercentEncode(query, TE5QueryValueAllowed());
}
- (NSString *)percentEncodedFragment {
    return _te5Fragment;
}
- (void)setPercentEncodedFragment:(NSString *)fragment {
    _te5Fragment = [fragment copy];
}
- (NSString *)fragment {
    return TE5PercentDecode(_te5Fragment);
}
- (void)setFragment:(NSString *)fragment {
    _te5Fragment = TE5PercentEncode(fragment, TE5QueryValueAllowed());
}
- (NSArray *)queryItems {
    if (!_te5Query) return nil;
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *piece in [_te5Query componentsSeparatedByString:@"&"]) {
        if (!piece.length) continue;
        NSRange split = [piece rangeOfString:@"="];
        NSString *name =
            split.location == NSNotFound ? piece : [piece substringToIndex:split.location];
        NSString *value =
            split.location == NSNotFound ? nil : [piece substringFromIndex:split.location + 1];
        [items addObject:[NSURLQueryItem
                             queryItemWithName:TE5PercentDecode(name) ?: name
                                         value:value ? (TE5PercentDecode(value) ?: value) : nil]];
    }
    return items;
}
- (void)setQueryItems:(NSArray *)queryItems {
    if (!queryItems) {
        _te5Query = nil;
        return;
    }
    NSMutableCharacterSet *allowed = [TE5QueryValueAllowed() mutableCopy];
    [allowed removeCharactersInString:@"&=+"];
    NSMutableArray *pieces = [NSMutableArray array];
    for (NSURLQueryItem *item in queryItems) {
        NSString *name = TE5PercentEncode(item.name ?: @"", allowed);
        [pieces addObject:item.value
                              ? [NSString stringWithFormat:@"%@=%@", name,
                                                           TE5PercentEncode(item.value, allowed)]
                              : name];
    }
    _te5Query = [pieces componentsJoinedByString:@"&"];
}
- (NSString *)string {
    NSMutableString *out = [NSMutableString string];
    if (_te5Scheme) [out appendFormat:@"%@:", _te5Scheme];
    if (_te5Host) {
        [out appendString:@"//"];
        if (_te5User.length) [out appendFormat:@"%@@", _te5User];
        [out appendString:_te5Host];
        if (_te5Port) [out appendFormat:@":%@", _te5Port];
    }
    if (_te5Path) [out appendString:_te5Path];
    if (_te5Query) [out appendFormat:@"?%@", _te5Query];
    if (_te5Fragment) [out appendFormat:@"#%@", _te5Fragment];
    return out;
}
- (NSURL *)URL {
    return [NSURL URLWithString:self.string];
}
- (NSURL *)URLRelativeToURL:(NSURL *)baseURL {
    return [NSURL URLWithString:self.string relativeToURL:baseURL];
}
@end

// NSString methods newer than iOS 6. Added only when the running OS lacks them.
static BOOL TE5ContainsString(NSString *self, SEL _cmd, NSString *other) {
    return other && [self rangeOfString:other].location != NSNotFound;
}
static NSString *TE5RemovingPercent(NSString *self, SEL _cmd) {
    return TE5PercentDecode(self);
}
static NSString *TE5AddingPercent(NSString *self, SEL _cmd, NSCharacterSet *allowed) {
    return TE5PercentEncode(self, allowed);
}
// Subscripting (array[0], dictionary[@"key"]) calls these methods, and
// Foundation only has them since iOS 6.
static id TE5ArrayGet(NSArray *self, SEL _cmd, NSUInteger index) {
    return [self objectAtIndex:index];
}
static void TE5ArraySet(NSMutableArray *self, SEL _cmd, id object, NSUInteger index) {
    if (index == self.count)
        [self addObject:object];
    else
        [self replaceObjectAtIndex:index withObject:object];
}
static id TE5DictionaryGet(NSDictionary *self, SEL _cmd, id key) {
    return [self objectForKey:key];
}
static void TE5DictionarySet(NSMutableDictionary *self, SEL _cmd, id object, id key) {
    [self setObject:object forKey:key];
}
static void TE5AddMissingMethod(Class cls, SEL selector, IMP imp, const char *types) {
    if (![cls instancesRespondToSelector:selector]) class_addMethod(cls, selector, imp, types);
}
// The selectors are arguments so that the tests can run this code on iOS 6+.
void TE5InstallSubscripting(SEL arrayGet, SEL arraySet, SEL dictionaryGet, SEL dictionarySet) {
    TE5AddMissingMethod(NSArray.class, arrayGet, (IMP)TE5ArrayGet, "@@:I");
    TE5AddMissingMethod(NSMutableArray.class, arraySet, (IMP)TE5ArraySet, "v@:@I");
    TE5AddMissingMethod(NSDictionary.class, dictionaryGet, (IMP)TE5DictionaryGet, "@@:@");
    TE5AddMissingMethod(NSMutableDictionary.class, dictionarySet, (IMP)TE5DictionarySet, "v@:@@");
}
void TE5InstallFoundationShims(void) {
    TE5InstallSubscripting(
        @selector(objectAtIndexedSubscript:), @selector(setObject:atIndexedSubscript:),
        @selector(objectForKeyedSubscript:), @selector(setObject:forKeyedSubscript:));
    Class cls = NSString.class;
    if (![cls instancesRespondToSelector:@selector(containsString:)])
        class_addMethod(cls, @selector(containsString:), (IMP)TE5ContainsString, "c@:@");
    if (![cls instancesRespondToSelector:@selector(stringByRemovingPercentEncoding)])
        class_addMethod(cls, @selector(stringByRemovingPercentEncoding), (IMP)TE5RemovingPercent,
                        "@@:");
    if (![cls instancesRespondToSelector:@selector
              (stringByAddingPercentEncodingWithAllowedCharacters:)])
        class_addMethod(cls, @selector(stringByAddingPercentEncodingWithAllowedCharacters:),
                        (IMP)TE5AddingPercent, "@@:@");
}
#pragma clang diagnostic pop

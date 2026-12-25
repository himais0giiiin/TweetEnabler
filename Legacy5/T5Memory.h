#pragma once
// Memory the 5.0.x app holds without needing it.
typedef struct {
    CGFloat top, left, bottom, right;
} T5Insets;

// +[UIColor colorWithTiledImage:inBounds:withEdgeInsets:] draws a new
// screen-sized bitmap (2.8 MB on a 4-inch screen) on every call, and
// -[T1UINavigationController backgroundColor] calls it for every tab. The
// callers all pass bg_texture, so equal arguments can share one colour.
static IMP T5OrigTiledColor;
static NSMutableArray *T5TiledColors; // @[image, bounds, insets, colour]
static id T5TiledColor(id self, SEL _cmd, id image, CGRect bounds, T5Insets insets) {
    if (!image || !NSThread.isMainThread)
        return ((id(*)(id, SEL, id, CGRect, T5Insets))T5OrigTiledColor)(self, _cmd, image, bounds,
                                                                        insets);
    NSData *edge = [NSData dataWithBytes:&insets length:sizeof(insets)];
    CGRect want = bounds, have;
    for (NSArray *entry in T5TiledColors) {
        if (entry[0] != image || ![entry[2] isEqual:edge]) continue;
        [entry[1] getBytes:&have length:sizeof(have)];
        if (CGRectEqualToRect(have, want)) return entry[3];
        // Without a bottom inset a taller bitmap covers a shorter view (548 and
        // 568 points differ only by the status bar).
        if (!insets.bottom && CGPointEqualToPoint(have.origin, want.origin) &&
            have.size.width == want.size.width && have.size.height > want.size.height &&
            have.size.height - want.size.height <= 20)
            return entry[3];
    }
    id color =
        ((id(*)(id, SEL, id, CGRect, T5Insets))T5OrigTiledColor)(self, _cmd, image, bounds, insets);
    if (!color) return color;
    if (T5TiledColors.count >= 4) [T5TiledColors removeObjectAtIndex:0];
    [T5TiledColors
        addObject:@[ image, [NSData dataWithBytes:&want length:sizeof(want)], edge, color ]];
    Log([NSString stringWithFormat:@"legacy5 tiled colour %gx%g kept=%lu", want.size.width,
                                   want.size.height, (unsigned long)T5TiledColors.count]);
    return color;
}

// Every tab and every screen below the top one keeps the bitmaps of its
// drawn cells (0.5-1.5 MB each). Once a screen has been out of the window for
// a second, drop them; the views draw themselves again when they come back.
// Only the app's own drawRect: views are touched: image views and UIKit
// classes keep what they show.
static BOOL T5DrawsItself(id view) {
    static NSMutableDictionary *known;
    static const char *app;
    static IMP base;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        known = [NSMutableDictionary dictionary];
        app = class_getImageName(NSClassFromString(@"T1AppDelegate"));
        base = class_getMethodImplementation(NSClassFromString(@"UIView"),
                                             NSSelectorFromString(@"drawRect:"));
    });
    Class cls = object_getClass(view);
    NSString *name = NSStringFromClass(cls);
    NSNumber *answer = known[name];
    if (!answer) {
        const char *image = class_getImageName(cls);
        SEL layer = NSSelectorFromString(@"displayLayer:");
        answer = @(app && image && !strcmp(app, image) &&
                   class_getMethodImplementation(cls, NSSelectorFromString(@"drawRect:")) != base &&
                   !class_getInstanceMethod(cls, layer));
        known[name] = answer;
    }
    return answer.boolValue;
}
static NSUInteger T5DropDrawings(id view, NSUInteger depth) {
    if (depth > 40) return 0;
    NSUInteger bytes = 0;
    id layer = [view valueForKey:@"layer"];
    if (T5DrawsItself(view) && [layer valueForKey:@"contents"] &&
        object_getClass(layer) == NSClassFromString(@"CALayer")) {
        CGRect bounds =
            ((CGRect(*)(id, SEL))objc_msgSend_stret)(layer, NSSelectorFromString(@"bounds"));
        CGFloat scale = [[layer valueForKey:@"contentsScale"] floatValue];
        bytes += (NSUInteger)(bounds.size.width * bounds.size.height * scale * scale * 4);
        [layer setValue:nil forKey:@"contents"];
        ((void (*)(id, SEL))objc_msgSend)(view, NSSelectorFromString(@"setNeedsDisplay"));
    }
    for (id child in [view valueForKey:@"subviews"])
        bytes += T5DropDrawings(child, depth + 1);
    return bytes;
}
static IMP T5OrigDidDisappear;
static void T5DidDisappear(id self, SEL _cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))T5OrigDidDisappear)(self, _cmd, animated);
    __weak id weakSelf = self;
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            id owner = weakSelf;
            if (!owner ||
                !((BOOL(*)(id, SEL))objc_msgSend)(owner, NSSelectorFromString(@"isViewLoaded")))
                return;
            id view = [owner valueForKey:@"view"];
            if (!view || [view valueForKey:@"window"]) return;
            NSUInteger bytes = T5DropDrawings(view, 0);
            if (bytes >= 100 * 1024)
                Log([NSString stringWithFormat:@"legacy5 dropped drawings %@ kb=%lu",
                                               NSStringFromClass(object_getClass(owner)),
                                               (unsigned long)(bytes / 1024)]);
        });
}

// The launch image is shown once, but imageNamed: keeps it decoded.
static IMP T5OrigLaunchImage;
static id T5LaunchImage(id self, SEL _cmd) {
    id screen = [NSClassFromString(@"UIScreen") performSelector:@selector(mainScreen)];
    CGRect bounds =
        screen ? ((CGRect(*)(id, SEL))objc_msgSend_stret)(screen, NSSelectorFromString(@"bounds"))
               : CGRectZero;
    CGFloat scale = [[screen valueForKey:@"scale"] floatValue];
    NSString *name = [NSString
        stringWithFormat:@"%@%@~iphone", bounds.size.height >= 568 ? @"Default-568h" : @"Default",
                         scale > 1 ? @"@2x" : @""];
    NSString *path = [NSBundle.mainBundle pathForResource:name ofType:@"png"];
    id image = path ? ((id(*)(id, SEL, id))objc_msgSend)(
                          NSClassFromString(@"UIImage"),
                          NSSelectorFromString(@"imageWithContentsOfFile:"), path)
                    : nil;
    return image ?: ((id(*)(id, SEL))T5OrigLaunchImage)(self, _cmd);
}
static void T5InstallMemory(void) {
    T5TiledColors = [NSMutableArray array];
    Class color = object_getClass(NSClassFromString(@"UIColor"));
    Method tiled =
        color ? class_getInstanceMethod(
                    color, NSSelectorFromString(@"colorWithTiledImage:inBounds:withEdgeInsets:"))
              : NULL;
    if (tiled) T5OrigTiledColor = method_setImplementation(tiled, (IMP)T5TiledColor);
    Class factory = NSClassFromString(@"TPhoneAppUIFactory");
    Method launch =
        factory ? class_getInstanceMethod(factory, NSSelectorFromString(@"applicationDefaultImage"))
                : NULL;
    if (launch) T5OrigLaunchImage = method_setImplementation(launch, (IMP)T5LaunchImage);
    Method disappear = class_getInstanceMethod(NSClassFromString(@"UIViewController"),
                                               NSSelectorFromString(@"viewDidDisappear:"));
    if (disappear) T5OrigDidDisappear = method_setImplementation(disappear, (IMP)T5DidDisappear);
    Log([NSString stringWithFormat:@"legacy5 memory hooks tiled=%d launch=%d disappear=%d",
                                   tiled != NULL, launch != NULL, disappear != NULL]);
}

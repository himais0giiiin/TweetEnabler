// Restore only the built-in poll renderer when the remote card registry omits it.
static BOOL TEPollRegistryName(id name, NSInteger mode) {
    return (mode == 1 || mode == 2) && [name isKindOfClass:NSString.class] &&
           TEIsPollCardName(name);
}
static NSString *TECardRendererName(id name, NSInteger mode, BOOL layout) {
    if (TEPollRegistryName(name, mode))
        return layout ? @"T1PollingCardViewLayoutDelegate" : @"T1PollingCardView";
    if ((mode == 1 || mode == 2) && [@[ @"summary", @"summary_large_image" ] containsObject:name])
        return layout ? @"T1WebCardViewLayoutDelegate" : @"T1WebCardView";
    return nil;
}
static BOOL (*TEOriginalPollRegistryCheck)(id, SEL, id, NSInteger);
static id (*TEOriginalPollRegistryView)(id, SEL, id, NSInteger);
static id (*TEOriginalPollRegistryLayout)(id, SEL, id, NSInteger);
static BOOL TEPollRendererAvailable(id name, NSInteger mode) {
    NSString *viewName = TECardRendererName(name, mode, NO),
             *layoutName = TECardRendererName(name, mode, YES);
    if (!viewName || !layoutName) return NO;
    Class view = NSClassFromString(viewName), layout = NSClassFromString(layoutName);
    return view && [view isSubclassOfClass:UIView.class] &&
           [layout respondsToSelector:sel_registerName("sharedLayoutDelegate")];
}
static BOOL TEPollRegistryCheck(id self, SEL cmd, id name, NSInteger mode) {
    return TEOriginalPollRegistryCheck(self, cmd, name, mode) ||
           TEPollRendererAvailable(name, mode);
}
static id TEPollRegistryView(id self, SEL cmd, id name, NSInteger mode) {
    id result = TEOriginalPollRegistryView(self, cmd, name, mode);
    if (!result && TEPollRendererAvailable(name, mode)) {
        Class view = NSClassFromString(TECardRendererName(name, mode, NO));
        result = [(UIView *)[view alloc] initWithFrame:CGRectMake(0, 0, 0, 0)];
    }
    return result;
}
static id TEPollRegistryLayout(id self, SEL cmd, id name, NSInteger mode) {
    id result = TEOriginalPollRegistryLayout(self, cmd, name, mode);
    if (!result && TEPollRendererAvailable(name, mode))
        result =
            ((id(*)(id, SEL))objc_msgSend)(NSClassFromString(TECardRendererName(name, mode, YES)),
                                           sel_registerName("sharedLayoutDelegate"));
    return result;
}
static void TEInstallPollRegistryCompat(void) {
    Class cls = objc_lookUpClass("T1CardRegistry");
    if (!cls) return;
    NSArray *names = @[
        @"isCardRegisteredForCardName:displayMode:", @"cardViewForCardName:displayMode:",
        @"layoutDelegateForCardName:displayMode:"
    ];
    for (NSUInteger i = 0; i < names.count; i++) {
        SEL sel = NSSelectorFromString(names[i]);
        Method method = class_getInstanceMethod(cls, sel);
        char type[8] = {0};
        if (method) method_getReturnType(method, type, sizeof(type));
        if (!method || method_getNumberOfArguments(method) != 4 ||
            (i == 0 ? (type[0] != 'B' && type[0] != 'c') : type[0] != '@'))
            continue;
        if (i == 0)
            MSHookMessageEx(cls, sel, (IMP)TEPollRegistryCheck,
                            (IMP *)&TEOriginalPollRegistryCheck);
        else if (i == 1)
            MSHookMessageEx(cls, sel, (IMP)TEPollRegistryView, (IMP *)&TEOriginalPollRegistryView);
        else
            MSHookMessageEx(cls, sel, (IMP)TEPollRegistryLayout,
                            (IMP *)&TEOriginalPollRegistryLayout);
    }
}

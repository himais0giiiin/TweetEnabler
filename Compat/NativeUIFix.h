// Selector verified in the decrypted Twitter 7.29.1 T1Twitter image:
// -[TFNTwitterAccount isGuideTabsEnabled].
// The existing guide container adds its native Trending tab when this is true.
static BOOL NativeGuideTabs(id account, SEL command) {
    return YES;
}
static BOOL (*TEOriginalCardsRegistryEnabled)(id, SEL);
static BOOL NativeCardsRegistryEnabled(id account, SEL command) {
    if (objc_lookUpClass("T1CardRegistry") && objc_lookUpClass("T1PollingCardView")) return YES;
    return TEOriginalCardsRegistryEnabled(account, command);
}
static BOOL (*TEOriginalCardsForwardEnabled)(id, SEL);
static BOOL NativeCardsForwardEnabled(id account, SEL command) {
    if (objc_lookUpClass("T1WebCardView") && objc_lookUpClass("T1CardRegistry")) return YES;
    return TEOriginalCardsForwardEnabled(account, command);
}
static void (*TEOriginalProfileSubmit)(id, SEL);
static void NativeProfileSubmit(id controller, SEL command) {
    if (TEClientHeaderReady()) {
        TEOriginalProfileSubmit(controller, command);
        return;
    }
    TEEnsureHeaderBootstrap();
    Log(@"native-header profile save waits for public initialization; no request sent");
    if ([controller isKindOfClass:UIViewController.class] &&
        ![(UIViewController *)controller presentedViewController]) {
        BOOL ja = [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"];
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:ja ? @"接続準備中" : @"Connecting"
                             message:ja ? @"少し待ってから、もう一度保存してください。入力内容はそのまま残っています。"
                                        : @"Please wait a moment and try saving again. Your changes are still here."
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK"
                                                  style:UIAlertActionStyleDefault
                                                handler:nil]];
        [(UIViewController *)controller presentViewController:alert animated:YES completion:nil];
    }
}
static void InstallNativeUIFixes(void) {
    Class account = objc_lookUpClass("TFNTwitterAccount");
    SEL selector = sel_registerName("isGuideTabsEnabled");
    Method method = account ? class_getInstanceMethod(account, selector) : NULL;
    if (method && method_getNumberOfArguments(method) == 2) {
        char result[8] = {0};
        method_getReturnType(method, result, sizeof(result));
        if (result[0] == 'B' || result[0] == 'c') {
            MSHookMessageEx(account, selector, (IMP)NativeGuideTabs, NULL);
            Log(@"native-ui guide-tabs hook installed");
        }
    }
    SEL cards = sel_registerName("isCardsRegistryEnabled");
    Method cardMethod = account ? class_getInstanceMethod(account, cards) : NULL;
    if (cardMethod && method_getNumberOfArguments(cardMethod) == 2) {
        char result[8] = {0};
        method_getReturnType(cardMethod, result, sizeof(result));
        if (result[0] == 'B' || result[0] == 'c') {
            MSHookMessageEx(account, cards, (IMP)NativeCardsRegistryEnabled,
                            (IMP *)&TEOriginalCardsRegistryEnabled);
            Log(@"native-ui built-in card registry enabled");
        }
    }
    SEL forward = sel_registerName("isCardsForwardEverywhereEnabled");
    Method forwardMethod = account ? class_getInstanceMethod(account, forward) : NULL;
    if (forwardMethod && method_getNumberOfArguments(forwardMethod) == 2) {
        char result[8] = {0};
        method_getReturnType(forwardMethod, result, sizeof(result));
        if (result[0] == 'B' || result[0] == 'c') {
            MSHookMessageEx(account, forward, (IMP)NativeCardsForwardEnabled,
                            (IMP *)&TEOriginalCardsForwardEnabled);
            Log(@"native-ui timeline card option enabled");
        }
    }
    Class profile = objc_lookUpClass("T1EditProfileViewController");
    SEL submit = sel_registerName("submitForm");
    Method save = profile ? class_getInstanceMethod(profile, submit) : NULL;
    if (save && method_getNumberOfArguments(save) == 2) {
        char result[8] = {0};
        method_getReturnType(save, result, sizeof(result));
        if (result[0] == 'v') {
            MSHookMessageEx(profile, submit, (IMP)NativeProfileSubmit,
                            (IMP *)&TEOriginalProfileSubmit);
            Log(@"native-ui profile initialization guard installed");
        }
    }
}

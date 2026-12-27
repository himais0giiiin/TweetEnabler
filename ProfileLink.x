#import <UIKit/UIKit.h>
#import "TELog.h"
#import "TEConfig.h"
#import "TELogin.h"
#import "TEReplyRelay.h"

// A public post permalink carries the author's handle. Routes such as
// /i/web/status/<id> and private or shortened URLs do not identify an author.
static NSURL *TEAuthorURL(NSArray *items) {
    for (id item in items) {
        NSURL *url = nil;
        if ([item isKindOfClass:[NSURL class]]) url = item;
        else if ([item isKindOfClass:[NSString class]]) url = [NSURL URLWithString:item];
        if (!url) continue;
        NSString *scheme = url.scheme.lowercaseString;
        if (!([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"])) continue;
        NSString *host = url.host.lowercaseString;
        if (!([host isEqualToString:@"twitter.com"] || [host isEqualToString:@"x.com"]
           || [host isEqualToString:@"mobile.twitter.com"] || [host isEqualToString:@"www.twitter.com"]
           || [host isEqualToString:@"www.x.com"])) continue;
        if (url.user || url.password || url.port) continue;

        NSArray *path = url.pathComponents;
        if (path.count != 4 || ![path[2] isEqualToString:@"status"]) continue;
        NSString *handle = path[1], *postID = path[3];
        NSCharacterSet *letters = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_"];
        NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
        if (!handle.length || handle.length > 15 || [handle.lowercaseString isEqualToString:@"i"] ||
            !postID.length ||
            [handle rangeOfCharacterFromSet:letters.invertedSet].location != NSNotFound ||
            [postID rangeOfCharacterFromSet:digits.invertedSet].location != NSNotFound) continue;
        return [NSURL URLWithString:[@"https://x.com/" stringByAppendingString:handle]];
    }
    return nil;
}

@interface TECopyAuthorLink : UIActivity
@property (nonatomic, strong) NSURL *authorURL;
@end

@implementation TECopyAuthorLink
+ (UIActivityCategory)activityCategory { return UIActivityCategoryAction; }
- (NSString *)activityType { return @"com.himais0giiiin.twenabler.copy-author-link"; }
- (NSString *)activityTitle {
    return [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"]
        ? @"投稿者のプロフィールURLをコピー" : @"Copy author's profile URL";
}
- (UIImage *)activityImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0);
    [[UIColor blackColor] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(15, 5, 14, 14)] fill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(8, 22, 28, 16) cornerRadius:7] fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}
- (BOOL)canPerformWithActivityItems:(NSArray *)items { return TEAuthorURL(items) != nil; }
- (void)prepareWithActivityItems:(NSArray *)items { self.authorURL = TEAuthorURL(items); }
- (void)performActivity {
    if (self.authorURL) [UIPasteboard generalPasteboard].string = self.authorURL.absoluteString;
    [self activityDidFinish:self.authorURL != nil];
}
@end

@interface TEConfigureReplyRelay : UIActivity
@property (nonatomic, copy) NSString *origin;
@end

@implementation TEConfigureReplyRelay
+ (UIActivityCategory)activityCategory { return UIActivityCategoryAction; }
- (NSString *)activityType { return @"com.himais0giiiin.twenabler.reply-relay"; }
- (NSString *)activityTitle {
    return [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"]
        ? @"返信中継を設定" : @"Configure reply relay";
}
- (UIImage *)activityImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0);
    [[UIColor blackColor] setStroke];
    UIBezierPath *lines = [UIBezierPath bezierPath];
    [lines moveToPoint:CGPointMake(10, 23)]; [lines addLineToPoint:CGPointMake(34, 23)];
    [lines moveToPoint:CGPointMake(21, 12)]; [lines addLineToPoint:CGPointMake(10, 23)];
    [lines addLineToPoint:CGPointMake(21, 34)];
    lines.lineWidth = 3;
    [lines stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}
- (BOOL)canPerformWithActivityItems:(NSArray *)items { return YES; }
- (UIViewController *)activityViewController {
    BOOL ja = [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:self.activityTitle
        message:self.origin preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = ja ? @"連携キー" : @"Pairing key";
        field.secureTextEntry = YES;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:ja ? @"保存" : @"Save" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            NSString *key = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            [self activityDidFinish:key.length && TEStoreRelayKey(self.origin, key)];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:ja ? @"連携キーを削除" : @"Remove key" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) { [self activityDidFinish:TEStoreRelayKey(self.origin, nil)]; }]];
    [alert addAction:[UIAlertAction actionWithTitle:ja ? @"キャンセル" : @"Cancel" style:UIAlertActionStyleCancel
        handler:^(UIAlertAction *action) { [self activityDidFinish:NO]; }]];
    return alert;
}
@end

@interface TEConfigureWebSession : UIActivity
@end

@implementation TEConfigureWebSession
+ (UIActivityCategory)activityCategory { return UIActivityCategoryAction; }
- (NSString *)activityType { return @"com.himais0giiiin.twenabler.web-session"; }
- (NSString *)activityTitle {
    return [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"]
        ? @"Webセッション(auth_token)を設定" : @"Configure Web session (auth_token)";
}
- (UIImage *)activityImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(44, 44), NO, 0);
    [[UIColor blackColor] setStroke];
    UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(8, 12, 16, 16)];
    circle.lineWidth = 3;
    [circle stroke];
    UIBezierPath *stem = [UIBezierPath bezierPath];
    [stem moveToPoint:CGPointMake(24, 20)]; [stem addLineToPoint:CGPointMake(38, 20)];
    [stem moveToPoint:CGPointMake(32, 20)]; [stem addLineToPoint:CGPointMake(32, 27)];
    [stem moveToPoint:CGPointMake(37, 20)]; [stem addLineToPoint:CGPointMake(37, 27)];
    stem.lineWidth = 3;
    [stem stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}
- (BOOL)canPerformWithActivityItems:(NSArray *)items { return YES; }
- (UIViewController *)activityViewController {
    BOOL ja = [[[NSLocale preferredLanguages] firstObject] hasPrefix:@"ja"];
    NSDictionary *cur = TEReadWebSession(@"default");
    NSString *msg = ja
        ? (cur ? @"登録済みです。更新する場合は新しい auth_token を入力してください（ログイン・直接返信に使用）。"
               : @"x.com の Cookie から auth_token を貼り付けると、新規ログインや直接返信に使えます。")
        : (cur ? @"A Web session is saved. Paste a new auth_token to replace it (used for login and direct replies)."
               : @"Paste your x.com auth_token cookie to enable login and direct replies.");
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:self.activityTitle
        message:msg preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"auth_token";
        field.secureTextEntry = YES;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:ja ? @"保存" : @"Save" style:UIAlertActionStyleDefault
        handler:^(UIAlertAction *action) {
            NSString *raw = weakAlert.textFields.firstObject.text ?: @"";
            NSString *authToken = nil, *ct0 = nil;
            BOOL ok = TEParseAuthTokenInput(raw, &authToken, &ct0) &&
                      TESaveWebSession(@"default", authToken, ct0);
            [self activityDidFinish:ok];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:ja ? @"削除" : @"Remove" style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) { [self activityDidFinish:TESaveWebSession(@"default", nil, nil)]; }]];
    [alert addAction:[UIAlertAction actionWithTitle:ja ? @"キャンセル" : @"Cancel" style:UIAlertActionStyleCancel
        handler:^(UIAlertAction *action) { [self activityDidFinish:NO]; }]];
    return alert;
}
@end

%hook UIActivityViewController
- (instancetype)initWithActivityItems:(NSArray *)items applicationActivities:(NSArray *)activities {
    NSString *appVersion = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if ([appVersion isKindOfClass:[NSString class]] && [appVersion integerValue] < 6) return %orig;
    NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:TE_PREFS_PATH];
    id enabled = prefs[@"enabled"];
    if ([enabled respondsToSelector:@selector(boolValue)] && ![enabled boolValue]) return %orig;
    NSMutableArray *actions = activities ? [activities mutableCopy] : [NSMutableArray array];
    [actions addObject:[[TECopyAuthorLink alloc] init]];
    [actions addObject:[TEConfigureWebSession new]];
    NSString *origin = TERelayOrigin(prefs);
    if (origin) {
        TEConfigureReplyRelay *setup = [TEConfigureReplyRelay new];
        setup.origin = origin;
        [actions addObject:setup];
    }
    return %orig(items, actions);
}
%end

#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <notify.h>

// Every specifier writes through its `defaults` key into the same plist the
// tweak reads, so there is nothing to sync by hand, and the tweak re-reads it
// per request, so a change applies to the next tweet without a relaunch.
//
// There is deliberately no field for the token secret; that comes from
// Twitter's keychain at signing time.

@interface TWEPrefsListController : PSListController
@end

@implementation TWEPrefsListController

// The specifiers' own strings table, so the alert follows the device language
// with the rest of the pane.
- (NSString *)localized:(NSString *)key {
    NSBundle *bundle = [NSBundle bundleForClass:[self class]];
    return [bundle localizedStringForKey:key value:key table:@"Root"];
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

// Called by the "Quit Twitter" button. Settings is sandboxed and cannot kill
// another process, so post a darwin notification instead: the tweak listens for
// it inside Twitter and exits itself. Nothing happens if Twitter isn't running,
// which is the desired outcome anyway.
- (void)killTwitter:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[self localized:@"QUIT_TITLE"]
                         message:[self localized:@"QUIT_MESSAGE"]
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:[self localized:@"QUIT_CANCEL"]
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:[self localized:@"QUIT_CONFIRM"]
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        notify_post("com.himais0giiiin.twenabler/quit");
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

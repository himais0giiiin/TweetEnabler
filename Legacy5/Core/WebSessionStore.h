#pragma once
// Both modules keep Web sessions in the same keychain item; see TEConfig.h.
#import <Foundation/Foundation.h>
#import "../../TEConfig.h"
#import "WebSessionInput.h"
static NSDictionary *TEWebSessionLoad(NSString *account) {
    NSDictionary *saved = TEReadWebSession(account);
    if (!TEWebAuthTokenShape(saved[@"auth_token"])) return nil;
    id csrf = saved[@"ct0"];
    if (csrf && ![csrf isKindOfClass:NSString.class]) return nil;
    return saved;
}
static BOOL TEWebSessionSave(NSString *account, NSDictionary *session) {
    return TEWebAuthTokenShape(session[@"auth_token"]) &&
           TESaveWebSession(account, session[@"auth_token"], session[@"ct0"]);
}

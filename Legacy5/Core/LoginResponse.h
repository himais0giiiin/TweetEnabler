#pragma once
// The xAuth answer for a Web-session login; same token format as TELogin.h.
#import "LegacyResponse.h"
static NSDictionary *TECoreLoginIdentity(id response) {
    NSDictionary *user =
        TECoreDictionary(TECoreAt(response, @"data.viewer.user_results.result"));
    NSString *ident = user[@"rest_id"], *name = TECoreAt(user, @"core.screen_name")
                                                    ?: TECoreAt(user, @"legacy.screen_name");
    if (!TECoreIdentifier(ident) || ![name isKindOfClass:NSString.class] || !name.length)
        return nil;
    return @{
        @"user_id" : ident,
        @"screen_name" : name,
        @"oauth_token" : [ident stringByAppendingString:@"-TEWEBSESSION"],
        @"oauth_token_secret" : @"TEWEBSESSIONSECRET"
    };
}
static NSString *TECoreResponseCSRF(NSHTTPURLResponse *response) {
    if (![response isKindOfClass:NSHTTPURLResponse.class]) return nil;
    for (id key in response.allHeaderFields)
        if ([[key description].lowercaseString isEqual:@"set-cookie"]) {
            NSString *value = TEWebCookieInputValue(response.allHeaderFields[key], @"ct0");
            if (value.length >= 16 && TECoreSafeHeaderValue(value)) return value;
        }
    return nil;
}

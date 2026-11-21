#import "../TEResponse.h"
#import <objc/runtime.h>

static void TEFinish(NSURLProtocol *protocol, NSInteger status, NSData *body) {
    NSHTTPURLResponse *reply = [[NSHTTPURLResponse alloc]
        initWithURL:protocol.request.URL statusCode:status HTTPVersion:@"HTTP/1.1"
        headerFields:@{@"Content-Type": @"application/json;charset=utf-8",
                       @"Content-Length": [@(body.length) stringValue]}];
    id<NSURLProtocolClient> client = protocol.client;
    [client URLProtocol:protocol didReceiveResponse:reply cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [client URLProtocol:protocol didLoadData:body];
    [client URLProtocolDidFinishLoading:protocol];
}

%group TEInstalledResponseFix
%hook TETweetProtocol

- (void)te_finishWithData:(NSData *)data response:(NSURLResponse *)response error:(NSError *)error {
    if (error || ![response isKindOfClass:[NSHTTPURLResponse class]]) {
        %orig;
        return;
    }
    NSURLProtocol *protocol = (NSURLProtocol *)self;
    NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
    NSDictionary *json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![json isKindOfClass:[NSDictionary class]]) json = nil;
    NSData *errors = TEV11ErrorFromGraphQL(json);
    if (status < 200 || status >= 300) {
        TEFinish(protocol, status, errors ?: data ?: [NSData data]);
        return;
    }

    // The second leg of a repost uses the same NSURLProtocol as the first.
    // The current operation and subject identify the response on either leg.
    NSString *op = [protocol valueForKeyPath:@"context.op"];
    NSString *subject = [protocol valueForKeyPath:@"context.id"];
    BOOL profile = [op isEqualToString:@"UserTweets"] || [op isEqualToString:@"UserShowViaTweets"];
    BOOL show = [op isEqualToString:@"TweetResultByRestId"];
    BOOL read = profile || show || [op isEqualToString:@"UserByScreenName"];
    if (!read && errors) {
        TEFinish(protocol, 403, errors);
        return;
    }
    NSDictionary *context = @{@"op": op ?: @"", @"id": subject ?: @""};
    NSDictionary *prefs = nil;
    if ([op isEqualToString:@"UserTweets"])
        prefs = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.plist"];
    id translated = TETranslateResponse(json, context, prefs);
    if (!translated) {
        NSData *fallback = [@"{\"errors\":[{\"code\":131,\"message\":\"Unexpected response from X\"}]}"
            dataUsingEncoding:NSUTF8StringEncoding];
        TEFinish(protocol, errors ? 403 : 502, errors ?: fallback);
        return;
    }
    if (profile) {
        NSData *body = [NSJSONSerialization dataWithJSONObject:translated options:0 error:NULL];
        if (body) {
            TEFinish(protocol, 200, body);
            return;
        }
    }
    // The installed handler completes successful writes and applies the
    // engagement state to its subsequent post lookup.
    %orig;
}
%end
%end

static BOOL TEInstallResponseFix(void) {
    Class target = objc_getClass("TETweetProtocol");
    if (target && class_getInstanceVariable(target, "_context") &&
        class_getInstanceMethod(target, @selector(te_finishWithData:response:error:))) {
        %init(TEInstalledResponseFix);
        NSLog(@"[TweetEnablerResponseFix] response handler installed");
        return YES;
    }
    return NO;
}

%ctor {
    // Substrate may load this add-on before the base tweak's classes.
    if (!TEInstallResponseFix()) dispatch_async(dispatch_get_main_queue(), ^{
        TEInstallResponseFix();
    });
}

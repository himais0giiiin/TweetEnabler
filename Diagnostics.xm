// Left out of a normal build (make package TE_DIAG=1 to get it). These hooks
// sit on every NSURLRequest the app creates and one of them dumps a backtrace,
// so they belong in an investigation build only: use it when posting breaks
// again and the question is which code path sends the tweet.

#import <Foundation/Foundation.h>
#import "TELog.h"

// No session hook here. Tweak.xm hooks those class methods already to install
// the protocol, and two %hook blocks on the same method would chain.

static void TEDumpStackForTweet(NSURL *url, NSString *where) {
    if (!gTEDebug) return;
    if (![url.absoluteString containsString:@"statuses/update"]) return;
    TE_DBG(@"BUILD statuses/update via %@\nSTACK:\n%@", where,
        [[NSThread callStackSymbols] componentsJoinedByString:@"\n"]);
}

%hook NSMutableURLRequest
- (void)setURL:(NSURL *)url {
    TEDumpStackForTweet(url, @"NSMutableURLRequest.setURL");
    %orig;
}
%end

%hook NSURLRequest
+ (instancetype)requestWithURL:(NSURL *)url {
    TEDumpStackForTweet(url, @"NSURLRequest.requestWithURL");
    return %orig;
}
+ (instancetype)requestWithURL:(NSURL *)url
                   cachePolicy:(NSURLRequestCachePolicy)policy
               timeoutInterval:(NSTimeInterval)timeout {
    TEDumpStackForTweet(url, @"NSURLRequest.requestWithURL:cachePolicy");
    return %orig;
}
%end

// Is anything falling back to the old NSURLConnection stack?
%hook NSURLConnection

- (instancetype)initWithRequest:(NSURLRequest *)request delegate:(id)delegate {
    TETraceRequest(@"NSURLConnection.init", request);
    return %orig;
}

+ (void)sendAsynchronousRequest:(NSURLRequest *)request
                          queue:(NSOperationQueue *)queue
              completionHandler:(void (^)(NSURLResponse *, NSData *, NSError *))handler {
    TETraceRequest(@"NSURLConnection.async", request);
    %orig;
}

%end

// No %ctor here on purpose: Logos generates one for this file's hooks, and the
// diagnostic banner is logged from Tweak.xm's %ctor under TE_DIAG.

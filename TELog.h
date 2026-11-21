// Logging is off unless the prefs plist carries a `debug` boolean, which turns
// the verbose trace back on in /var/mobile/te_debug.log (U:\var\mobile from the
// host). Errors and the load banner are written either way.

#import <Foundation/Foundation.h>
#import <fcntl.h>
#import <unistd.h>

#define TE_PREFS_PATH @"/var/mobile/Library/Preferences/com.himais0giiiin.twenabler.plist"
#define TE_LOG_PATH   "/var/mobile/te_debug.log"

// make TE_DIAG=1 implies verbose.
#if TE_DIAG
#define TE_DEBUG_FORCED 1
#else
#define TE_DEBUG_FORCED 0
#endif

// Lives in Tweak.xm, refreshed whenever the prefs are read.
extern BOOL gTEDebug;

__attribute__((format(__NSString__, 2, 3)))
static inline void TELog(BOOL important, NSString *fmt, ...) {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);

    if (important) NSLog(@"[TweetEnabler] %@", msg);
    if (!important && !gTEDebug) return;

    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg];
    const char *utf8 = [line UTF8String];
    if (!utf8) return;
    int fd = open(TE_LOG_PATH, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd < 0) return;
    (void)write(fd, utf8, strlen(utf8));
    close(fd);
}

// TE_DBG checks the flag before building the format string, so the hot paths
// cost nothing with logging off.
#define TE_LOG(...) TELog(YES, __VA_ARGS__)
#define TE_DBG(...) do { if (gTEDebug) TELog(NO, __VA_ARGS__); } while (0)

static inline BOOL TEIsTwitterHost(NSString *host) {
    NSString *name = host.lowercaseString;
    return [name isEqualToString:@"twitter.com"] || [name hasSuffix:@".twitter.com"]
        || [name isEqualToString:@"x.com"] || [name hasSuffix:@".x.com"];
}

static inline NSString *TEKnownLoginRoute(NSString *path) {
    static NSSet *known;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        known = [NSSet setWithObjects:@"/oauth/request_token", @"/oauth/access_token",
            @"/oauth/authorize", @"/oauth/authenticate", @"/oauth2/token",
            @"/auth/1/xauth_password.json", @"/1.1/account/verify_credentials.json",
            @"/1.1/onboarding/task.json", @"/1.1/guest/activate.json",
            @"/login", @"/sessions", @"/i/flow/login", nil];
    });
    return [known member:path ?: @""];
}

#if TE_LOGIN_DIAG
// Monotonic deadline, set at launch. Emit only literal labels, including for
// paths that might contain a username or a one-time credential.
extern NSTimeInterval gTELoginTraceUntil;
static inline NSString *TELoginTraceRoute(NSURL *url) {
    if ([NSProcessInfo processInfo].systemUptime >= gTELoginTraceUntil
        || !TEIsTwitterHost(url.host)) return nil;
    NSString *path = url.path;
    NSString *label = TEKnownLoginRoute(path);
    if (label) return label;
    if ([path hasPrefix:@"/auth/"]) return @"other-auth";
    if ([path hasPrefix:@"/oauth/"]) return @"other-oauth";
    if ([path hasPrefix:@"/i/flow/"]) return @"other-flow";
    if ([path hasPrefix:@"/1.1/"]) return @"other-v1.1";
    return @"other";
}
#endif

// Safe to call from the per-request hooks: the whole body is skipped with
// logging off.
static inline void TETraceRequest(NSString *where, NSURLRequest *request) {
#if TE_LOGIN_DIAG
    NSString *route = TELoginTraceRoute(request.URL);
    if (route) {
        NSString *verb = [request.HTTPMethod isEqualToString:@"POST"] ? @"POST"
            : [request.HTTPMethod isEqualToString:@"GET"] ? @"GET" : @"other-method";
        TE_LOG(@"login trace request %@ %@", verb, route);
    }
#endif
    if (!gTEDebug) return;
    NSURL *url = request.URL;
    if (!TEIsTwitterHost(url.host)) return;
    NSString *path = url.path;
    NSString *m = request.HTTPMethod ?: @"GET";
    BOOL interesting = [m isEqualToString:@"POST"] || [m isEqualToString:@"PUT"]
        || [path containsString:@"statuses/update"] || [path containsString:@"graphql"]
        || [path containsString:@"upload"];
    if (!interesting) return;
    TELog(NO, @"[trace] %@ %@ %@", where, m, url.host);
}

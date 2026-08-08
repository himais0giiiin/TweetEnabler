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

// Safe to call from the per-request hooks: the whole body is skipped with
// logging off.
static inline void TETraceRequest(NSString *where, NSURLRequest *request) {
    if (!gTEDebug) return;
    NSString *u = request.URL.absoluteString;
    if (![u containsString:@"twitter.com"]) return;
    NSString *m = request.HTTPMethod ?: @"GET";
    BOOL interesting = [m isEqualToString:@"POST"] || [m isEqualToString:@"PUT"]
        || [u containsString:@"statuses/update"] || [u containsString:@"graphql"]
        || [u containsString:@"upload"];
    if (!interesting) return;
    TELog(NO, @"[trace] %@ %@ %@", where, m, u);
}

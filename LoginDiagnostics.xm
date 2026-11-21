#import "TELog.h"

%hook NSError
- (instancetype)initWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(NSDictionary *)info {
    id result = %orig;
    if ([NSProcessInfo processInfo].systemUptime < gTELoginTraceUntil &&
        ([domain isEqualToString:NSURLErrorDomain] ||
         [domain isEqualToString:@"kCFErrorDomainCFNetwork"] ||
         [domain isEqualToString:@"com.twitter.tfs.authservice"])) {
        TE_LOG(@"login trace error %@ %ld", domain, (long)code);
    }
    return result;
}
%end

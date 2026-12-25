// Force-included into every Twitter 5.0.x translation unit (-include).
// iOS 5/6 have no NSURLComponents or NSURLQueryItem. The shared TweetEnabler
// core uses both, so this build maps those names onto the small classes
// declared here and implemented in T5Foundation.m. The 7.29.1 build is not
// affected.
#ifndef TE5_PREFIX_H
#define TE5_PREFIX_H
#import <Foundation/Foundation.h>

@interface TE5URLQueryItem : NSObject <NSCopying>
- (instancetype)initWithName:(NSString *)name value:(NSString *)value;
+ (instancetype)queryItemWithName:(NSString *)name value:(NSString *)value;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *value;
@end

@interface TE5URLComponents : NSObject <NSCopying>
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
+ (instancetype)componentsWithString:(NSString *)string;
+ (instancetype)componentsWithURL:(NSURL *)url resolvingAgainstBaseURL:(BOOL)resolve;
@property (nonatomic, copy) NSString *scheme, *host, *path, *query, *fragment;
@property (nonatomic, copy) NSString *percentEncodedPath, *percentEncodedQuery,
    *percentEncodedFragment;
@property (nonatomic, copy) NSNumber *port;
@property (nonatomic, copy) NSArray *queryItems;
@property (nonatomic, readonly, copy) NSString *string;
@property (nonatomic, readonly, copy) NSURL *URL;
- (NSURL *)URLRelativeToURL:(NSURL *)baseURL;
@end

#define NSURLComponents TE5URLComponents
#define NSURLQueryItem TE5URLQueryItem
#define TE_LEGACY5_BUILD 1
#endif

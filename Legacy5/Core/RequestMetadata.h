#pragma once
#import <Foundation/Foundation.h>
static NSString *const TECoreOriginalBodyKey = @"TweetEnablerOriginalBody";
static NSString *const TECoreOriginalFileKey = @"TweetEnablerOriginalFile";
static NSURLRequest *TECoreMarkFile(NSURLRequest *source, NSURL *file) {
    if (!file.isFileURL) return source;
    NSMutableURLRequest *copy = [source mutableCopy];
    [NSURLProtocol setProperty:file forKey:TECoreOriginalFileKey inRequest:copy];
    return copy;
}

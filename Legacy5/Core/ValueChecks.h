#pragma once
#import <Foundation/Foundation.h>
static BOOL TECoreIdentifier(id value) {
    return [value isKindOfClass:NSString.class] && [value length] && [value length] <= 20 &&
           [value rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet]
                   .location == NSNotFound;
}

#pragma once
// The part of X's public x-client-transaction-id generator that both modules
// compute natively, following the XClientTransaction algorithm (see
// HeaderRuntime/XClientTransaction-LICENSE.txt).
#import <Foundation/Foundation.h>
#include <math.h>

static NSArray *T5HeaderMatches(NSString *text, NSString *pattern) {
    if (!text.length) return @[];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern
                                                                        options:0
                                                                          error:NULL];
    return [re matchesInString:text options:0 range:NSMakeRange(0, text.length)] ?: @[];
}
#pragma mark animation key

static double T5HeaderCalc(double a, double b, double m) {
    return 3 * a * (1 - m) * (1 - m) * m + 3 * b * (1 - m) * m * m + m * m * m;
}
static double T5HeaderCubic(const double *c, double t) {
    if (t <= 0) {
        double g = 0;
        if (c[0] > 0)
            g = c[1] / c[0];
        else if (c[1] == 0 && c[2] > 0)
            g = c[3] / c[2];
        return g * t;
    }
    if (t >= 1) {
        double g = 0;
        if (c[2] < 1)
            g = (c[3] - 1) / (c[2] - 1);
        else if (c[2] == 1 && c[0] < 1)
            g = (c[1] - 1) / (c[0] - 1);
        return 1 + g * (t - 1);
    }
    double start = 0, end = 1, mid = 0;
    while (start < end) {
        mid = (start + end) / 2;
        double x = T5HeaderCalc(c[0], c[2], mid);
        if (fabs(t - x) < 0.00001) return T5HeaderCalc(c[1], c[3], mid);
        if (x < t)
            start = mid;
        else
            end = mid;
    }
    return T5HeaderCalc(c[1], c[3], mid);
}
static double T5HeaderRound2(double v) {
    return round(v * 100) / 100;
}
// Number.prototype.toString(16) as the generator uses it.
static NSString *T5HeaderFloatHex(double x) {
    NSMutableString *digits = [NSMutableString string];
    long long quotient = (long long)x;
    double fraction = x - (double)quotient;
    while (quotient > 0) {
        long long next = (long long)(x / 16);
        int remainder = (int)(x - (double)next * 16);
        [digits insertString:[NSString stringWithFormat:@"%c", remainder > 9 ? 'A' + remainder - 10
                                                                             : '0' + remainder]
                     atIndex:0];
        x = (double)next;
        quotient = next;
    }
    if (fraction == 0) return digits;
    [digits appendString:@"."];
    int guard = 0;
    while (fraction > 0 && guard++ < 64) {
        fraction *= 16;
        int integer = (int)fraction;
        fraction -= integer;
        [digits appendFormat:@"%c", integer > 9 ? 'A' + integer - 10 : '0' + integer];
    }
    return digits;
}
static NSString *T5AnimationKey(NSData *keyBytes, NSArray *indices, NSString *svg) {
    const uint8_t *k = keyBytes.bytes;
    if (indices.count < 2) return nil;
    for (NSNumber *i in indices)
        if ([i unsignedIntegerValue] >= keyBytes.length) return nil;
    NSArray *paths = T5HeaderMatches(svg, @"<path\\b[^>]*\\bd=\"([^\"]+)\"");
    if (paths.count < 2) return nil;
    NSString *d = [svg substringWithRange:[paths[1] rangeAtIndex:1]];
    if (d.length <= 9) return nil;
    NSArray *segments = [[d substringFromIndex:9] componentsSeparatedByString:@"C"];
    NSUInteger rowIndex = k [[indices [0] unsignedIntegerValue]] % 16;
    if (rowIndex >= segments.count) return nil;
    NSMutableArray *row = [NSMutableArray array];
    NSScanner *scanner = [NSScanner scannerWithString:segments[rowIndex]];
    NSCharacterSet *digits = NSCharacterSet.decimalDigitCharacterSet;
    while (!scanner.isAtEnd) {
        [scanner scanUpToCharactersFromSet:digits intoString:NULL];
        NSInteger value;
        if ([scanner scanInteger:&value]) [row addObject:@(labs((long)value))];
    }
    if (row.count < 11) return nil;
    double frameTime = 1;
    for (NSUInteger i = 1; i < indices.count; i++)
        frameTime *= k [[indices [i] unsignedIntegerValue]] % 16;
    double tenth = frameTime / 10, rounded = floor(tenth);
    if (tenth - rounded >= 0.5) rounded = ceil(tenth);
    double target = rounded * 10 / 4096.0;
    double from[3], to[3];
    for (int i = 0; i < 3; i++) {
        from[i] = [row[i] doubleValue];
        to[i] = [row[i + 3] doubleValue];
    }
    double toRotation = floor([row[6] doubleValue] * (360.0 - 60.0) / 255 + 60.0);
    double curves[4];
    for (int i = 0; i < 4; i++) {
        double v = [row[7 + i] doubleValue], min = (i % 2) ? -1.0 : 0.0;
        curves[i] = T5HeaderRound2(v * (1.0 - min) / 255 + min);
    }
    double value = T5HeaderCubic(curves, target);
    NSMutableString *out = [NSMutableString string];
    for (int i = 0; i < 3; i++) {
        double c = from[i] * (1 - value) + to[i] * value;
        if (c < 0) c = 0;
        [out appendFormat:@"%lx", (long)floor(c + 0.5)];
    }
    double rad = (toRotation * value) * M_PI / 180.0;
    double matrix[4] = {cos(rad), -sin(rad), sin(rad), cos(rad)};
    for (int i = 0; i < 4; i++) {
        double r = fabs(T5HeaderRound2(matrix[i]));
        NSString *hex = T5HeaderFloatHex(r);
        [out appendString:[hex hasPrefix:@"."] ? [@"0" stringByAppendingString:hex].lowercaseString
                          : hex.length         ? hex
                                               : @"0"];
    }
    [out appendString:@"00"];
    return [[out stringByReplacingOccurrencesOfString:@"." withString:@""]
        stringByReplacingOccurrencesOfString:@"-"
                                  withString:@""];
}

// The byte indices written into the public generator script.
static NSArray *T5GeneratorIndices(NSString *script) {
    NSMutableArray *indices = [NSMutableArray array];
    for (NSTextCheckingResult *m in T5HeaderMatches(script,
                                                    @"[A-Za-z_$]{1,2}\\[(\\d{1,2})\\],\\s*16\\)"))
        [indices addObject:@([[script substringWithRange:[m rangeAtIndex:1]] integerValue])];
    return indices.count >= 2 ? indices : nil;
}
// frames: the four loading-x-anim SVGs in page order.
static NSString *T5HeaderSuffix(NSData *key, NSArray *frames, NSArray *indices) {
    if (key.length < 16 || frames.count != 4 || ![indices isKindOfClass:NSArray.class]) return nil;
    NSString *animation = T5AnimationKey(key, indices, frames[((const uint8_t *)key.bytes)[5] % 4]);
    return animation.length ? [@"obfiowerehiring" stringByAppendingString:animation] : nil;
}

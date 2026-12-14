#pragma once
#import "BCTimePreferences.h"

static inline BOOL BCTimeNumber(NSString *text, double *value) {
    if (![text isKindOfClass:NSString.class]) return NO;
    NSScanner *scanner=[NSScanner scannerWithString:[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    double number=0;
    if (![scanner scanDouble:&number] || !scanner.isAtEnd || !isfinite(number)) return NO;
    if (value) *value=number;
    return YES;
}
static inline BOOL BCTimeDecodePair(NSString *text, NSString *separator, CGPoint *point) {
    if (![text isKindOfClass:NSString.class]) return NO;
    NSString *clean=[[text stringByReplacingOccurrencesOfString:@"{" withString:@""] stringByReplacingOccurrencesOfString:@"}" withString:@""];
    NSArray *parts=[clean componentsSeparatedByString:separator];
    double x,y;
    if (parts.count!=2 || !BCTimeNumber(parts[0],&x) || !BCTimeNumber(parts[1],&y)) return NO;
    if (point) *point=CGPointMake(x,y);
    return YES;
}
static inline CGPoint BCTimeReadPoint(NSUserDefaults *defaults, NSString *key, CGPoint fallback) {
    CGPoint point;
    return BCTimeDecodePair([defaults stringForKey:key],@",",&point)?point:fallback;
}
static inline CGRect BCTimeReadIconScale(NSUserDefaults *defaults) {
    NSString *raw=[defaults stringForKey:@"indicatorscale"];
    CGRect result;
    if (!BCTimeDecodeRect(raw,&result) || result.origin.x<=0 || result.origin.y<=0 ||
        result.size.width<0 || result.size.height<0) return CGRectMake(1,1,50,0);
    return result;
}
static inline NSString *BCTimeCompositeDefault(NSString *key) {
    // Values mirror the reference package's specifier defaults, not inferred geometry.
    return @{@"minotaurpoint":@"{40,40}",@"indicatorpoint":@"{70,20}",
        @"indicatoradppos":@"{0,20}",@"indicatorscale":@"{{1.0,1.0},{50,0}}",
        @"tm_activity_point":@"{25,5}",@"tm_activity_size":@"{10,10}"}[key];
}
static inline id BCTimeCompositeValue(NSUserDefaults *defaults, NSString *key, NSString *component) {
    if ([key isEqualToString:@"indicatorscale"]) {
        CGRect f=BCTimeReadIconScale(defaults);
        if ([component isEqualToString:@"scale"]) return @(f.size.width);
        if ([component isEqualToString:@"ratio"]) return [NSString stringWithFormat:@"%.1f:%.1f",f.origin.x,f.origin.y];
        return nil;
    }
    CGPoint fallback=CGPointFromString(BCTimeCompositeDefault(key) ?: @"{0,0}");
    CGPoint p=BCTimeReadPoint(defaults,key,fallback);
    if ([component isEqualToString:@"x"]) return @(p.x);
    if ([component isEqualToString:@"y"]) return @(p.y);
    return nil;
}
static inline BOOL BCTimeWriteComposite(NSUserDefaults *defaults, NSString *key, NSString *component, id value) {
    if ([key isEqualToString:@"indicatorscale"]) {
        CGRect f=BCTimeReadIconScale(defaults);
        if ([component isEqualToString:@"ratio"]) {
            CGPoint p;
            if (!BCTimeDecodePair(value,@":",&p) || p.x<=0 || p.y<=0) return NO;
            f.origin=p;
        } else if ([component isEqualToString:@"scale"]) {
            if (![value respondsToSelector:@selector(doubleValue)] || !isfinite([value doubleValue]) || [value doubleValue]<0) return NO;
            f.size.width=[value doubleValue];
        } else return NO;
        [defaults setObject:NSStringFromCGRect(f) forKey:key];
        return YES;
    }
    if (![value respondsToSelector:@selector(doubleValue)] || !isfinite([value doubleValue])) return NO;
    CGPoint fallback=CGPointFromString(BCTimeCompositeDefault(key) ?: @"{0,0}");
    CGPoint p=BCTimeReadPoint(defaults,key,fallback);
    if ([component isEqualToString:@"x"]) p.x=[value doubleValue];
    else if ([component isEqualToString:@"y"]) p.y=[value doubleValue];
    else return NO;
    [defaults setObject:NSStringFromCGPoint(p) forKey:key];
    return YES;
}
// Stored geometry is user input. Do not rewrite it based on an inferred visibility cause.
// Visibility diagnostics live in the native label hooks; resetting a frame is explicit.

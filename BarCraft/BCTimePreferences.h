#pragma once
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <math.h>

// Shared by the runtime and Preferences. No writes to the reference package's domain.
static inline CGRect BCTimeReadFrame(NSUserDefaults *defaults) {
    id raw = [defaults objectForKey:@"timeframe"];
    CGRect frame = CGRectMake(10, 2, 80, 40);
    if ([raw isKindOfClass:NSString.class]) {
        CGRect candidate = CGRectFromString(raw);
        if (isfinite(candidate.origin.x) && isfinite(candidate.origin.y) &&
            isfinite(candidate.size.width) && isfinite(candidate.size.height) &&
            candidate.size.width >= 0 && candidate.size.height >= 0) frame = candidate;
    }
    return frame;
}
static inline NSDictionary<NSString *, NSString *> *BCTimeLegacyKeys(void) {
    return @{@"Time_Enable": @"timeCustomStyle", @"Time_frashsec": @"timeRefreshEverySecond",
        @"Time_showlocked": @"timeLockScreenShow", @"Time_showwactivity": @"timeActivityView",
        @"adaptiveX": @"timeAutoFit", @"Time_showlcicon": @"timeShowSystemIcons",
        @"tm_mode_mradius": @"timeCornerRadius", @"tm_mode_alpha": @"timeBGAlpha",
        @"timelinespace": @"timeLineSpacing", @"timeAlignment": @"timeTextAlignment",
        @"tm_mode_mclolor": @"timeModuleBGColor", @"timelocaleon": @"timeCustomLocale",
        @"weekdayenable": @"timeCustomWeekday", @"timefontstyle": @"timeFontStyle",
        @"timecode": @"timeCode"};
}
static inline void BCTimeMigratePreferences(NSUserDefaults *defaults) {
    @synchronized (NSUserDefaults.class) {
        if ([defaults integerForKey:@"bc.time.nativeSchema"] >= 1) return;
        NSDictionary *keys = BCTimeLegacyKeys();
        for (NSString *key in keys) {
            id value = [defaults objectForKey:keys[key]];
            if ([defaults objectForKey:key] != nil || value == nil) continue;
            // The old weekday flag appended a second weekday. Do not migrate that behavior.
            if ([key isEqualToString:@"weekdayenable"]) continue;
            if ([key isEqualToString:@"timefontstyle"]) {
                // Old value 1 actually rendered monospaced digits, 2 rendered bold.
                value = @([value integerValue] == 1 ? 1 : 0);
            }
            [defaults setObject:value forKey:key];
        }
        if (![defaults objectForKey:@"timeframe"]) {
            CGRect frame = CGRectMake(10, 2, 80, 40);
            NSArray *names = @[@"timeXOffset", @"timeYOffset", @"timeWidth", @"timeHeight"];
            CGFloat values[] = {frame.origin.x, frame.origin.y, frame.size.width, frame.size.height};
            for (NSUInteger i = 0; i < names.count; i++) {
                id value = [defaults objectForKey:names[i]];
                if ([value respondsToSelector:@selector(doubleValue)] && isfinite([value doubleValue]))
                    values[i] = [value doubleValue];
            }
            frame = CGRectMake(values[0], values[1], MAX(0, values[2]), MAX(0, values[3]));
            [defaults setObject:NSStringFromCGRect(frame) forKey:@"timeframe"];
        }
        [defaults setInteger:1 forKey:@"bc.time.nativeSchema"];
        [defaults synchronize];
    }
}
static inline NSNumber *BCTimeFrameComponent(NSUserDefaults *defaults, NSString *component) {
    CGRect f = BCTimeReadFrame(defaults);
    if ([component isEqualToString:@"x"]) return @(f.origin.x);
    if ([component isEqualToString:@"y"]) return @(f.origin.y);
    if ([component isEqualToString:@"width"]) return @(f.size.width);
    if ([component isEqualToString:@"height"]) return @(f.size.height);
    return nil;
}
static inline BOOL BCTimeWriteFrameComponent(NSUserDefaults *defaults, NSString *component, CGFloat value) {
    if (!isfinite(value)) return NO;
    CGRect f = BCTimeReadFrame(defaults);
    if ([component isEqualToString:@"x"]) f.origin.x = value;
    else if ([component isEqualToString:@"y"]) f.origin.y = value;
    else if ([component isEqualToString:@"width"]) f.size.width = MAX(0, value);
    else if ([component isEqualToString:@"height"]) f.size.height = MAX(0, value);
    else return NO;
    [defaults setObject:NSStringFromCGRect(f) forKey:@"timeframe"];
    return YES;
}

// ============================================================================
// BarCraft - 时间显示真实 Hook
//
// 机制对齐 NiceBarX（BarXSBoard.dylib）：
//   - 注入 SpringBoard，hook _UIStatusBarTimeItem
//   - 只使用系统时间视图；不创建或插入时间/定位副本
//   - NSTimer 对齐原包：开启创建 1s 秒刷，关闭 invalidate + nil
//   - 所有参数从偏好 suite com.research.barcraft.prefs 读取
//
// 全部用 runtime 查类 / 查方法，不依赖任何私有头文件，零第三方依赖。
// ============================================================================

#import <Foundation/Foundation.h>
#import <stdlib.h>
#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <math.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <time.h>
#import <unistd.h>
#import "BCCleaner.h"

#pragma clang diagnostic ignored "-Warc-performSelector-leaks"

static NSString *const BCSuite = @"com.research.barcraft.prefs";

#pragma mark - 日志

static void BCLog(const char *stage) {
    const char *paths[] = {
        "/var/mobile/barcraft_hook.log",
        "/var/tmp/barcraft_hook.log"
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *f = fopen(paths[i], "a");
        if (!f) continue;
        time_t now = time(NULL);
        struct tm *lt = localtime(&now);
        if (lt) fprintf(f, "[%02d:%02d:%02d] pid=%d %s\n",
                        lt->tm_hour, lt->tm_min, lt->tm_sec, getpid(), stage);
        else fprintf(f, "pid=%d %s\n", getpid(), stage);
        fclose(f);
        return;
    }
}

/// 每个 Hook 分支只记录一次可观测证据，避免状态栏刷新把日志刷爆。
static void BCLogOnce(NSString *key, NSString *message) {
    static NSMutableSet *seen = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ seen = [NSMutableSet set]; });
    @synchronized (seen) {
        if ([seen containsObject:key]) return;
        [seen addObject:key];
    }
    BCLog(message.UTF8String);
}

#pragma mark - 偏好读取

static NSUserDefaults *BCDefaults(void) {
    static NSUserDefaults *d = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        d = [[NSUserDefaults alloc] initWithSuiteName:BCSuite];
    });
    return d;
}

static BOOL BCBool(NSString *key, BOOL def) {
    id v = [BCDefaults() objectForKey:key];
    if (![v isKindOfClass:[NSNumber class]]) return def;
    return [(NSNumber *)v boolValue];
}

static double BCDouble(NSString *key, double def) {
    id v = [BCDefaults() objectForKey:key];
    if (![v isKindOfClass:[NSNumber class]]) return def;
    return [(NSNumber *)v doubleValue];
}

static NSInteger BCInt(NSString *key, NSInteger def) {
    id v = [BCDefaults() objectForKey:key];
    if (![v isKindOfClass:[NSNumber class]]) return def;
    return [(NSNumber *)v integerValue];
}

static NSString *BCString(NSString *key, NSString *def) {
    id v = [BCDefaults() objectForKey:key];
    if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    return def;
}

static UIColor *BCColorFromHex(NSString *hex, UIColor *fallback) {
    if (hex.length == 0 || [hex characterAtIndex:0] != '#') return fallback;
    NSString *s = [hex substringFromIndex:1];
    if (s.length != 6 && s.length != 8) return fallback;
    if ([s rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet]].location != NSNotFound) return fallback;
    unsigned int rgb = 0;
    if ([[NSScanner scannerWithString:s] scanHexInt:&rgb] == NO) return fallback;
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:s.length == 8 ? ((rgb >> 24) & 0xFF) / 255.0 : 1.0];
}

// Native-time reconstruction. Evidence: NiceBarX 1.0.1.9-23 arm64
// 0x18ec4 attributedText, 0x194ac color, 0x19ab8 font, 0x19b6c geometry.
// These entry points do not establish full equivalence to NBXAttributedEngine.
#import "BCTimePreferences.h"
#import "BCTimeCompositePreferences.h"

static NSString *const BCTimeDefaultCode = @"(text=HH:mm,size=19,weight=7)";
static char BCTimeStateKey;
static NSHashTable *BCTimeLabels;
static BOOL BCTimeFrameValid(CGRect f) {
    return isfinite(f.origin.x) && isfinite(f.origin.y) && isfinite(f.size.width) &&
        isfinite(f.size.height) && f.size.width >= 0 && f.size.height >= 0;
}
@interface BCTimeNativeState : NSObject
@property(nonatomic) NSInteger role;
@property(nonatomic) NSUInteger writing;
@property(nonatomic) BOOL styled;
@property(nonatomic) BOOL textOnlyOverridden;
@property(nonatomic) BOOL activityGeometryApplied;
@property(nonatomic) BOOL transformApplied;
@property(nonatomic) CGPoint center;
@property(nonatomic) CGRect bounds;
@property(nonatomic,strong) UIFont *font;
@property(nonatomic,copy) NSString *text;
@property(nonatomic,copy) NSAttributedString *attributed;
@property(nonatomic,strong) UIColor *color;
@property(nonatomic,strong) UIColor *background;
@property(nonatomic) NSInteger lines;
@property(nonatomic) NSTextAlignment alignment;
@property(nonatomic) CGFloat radius;
@property(nonatomic) BOOL clips;
@property(nonatomic,copy) NSString *diagnostic;
@property(nonatomic,copy) NSString *drawDiagnostic;
@end
@implementation BCTimeNativeState
@end
static BCTimeNativeState *BCTimeState(UILabel *label) {
    return objc_getAssociatedObject(label, &BCTimeStateKey);
}
static BCTimeNativeState *BCTimeBind(id object, NSInteger role) {
    if (![object isKindOfClass:UILabel.class]) return nil;
    UILabel *label = object;
    BCTimeNativeState *state = BCTimeState(label);
    if (!state) {
        state = [BCTimeNativeState new];
        state.center = label.center; state.bounds = label.bounds;
        state.font = label.font; state.text = label.text; state.attributed = label.attributedText;
        state.color = label.textColor; state.background = label.backgroundColor;
        state.lines = label.numberOfLines; state.alignment = label.textAlignment;
        state.radius = label.layer.cornerRadius; state.clips = label.clipsToBounds;
        objc_setAssociatedObject(label, &BCTimeStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!BCTimeLabels) BCTimeLabels = [NSHashTable weakObjectsHashTable];
        [BCTimeLabels addObject:label];
    }
    state.role = role;
    return state;
}
static BOOL BCTimeInLockScreen(UIView *view) {
    for (UIView *p = view; p; p = p.superview) {
        NSString *name = NSStringFromClass(p.class);
        if ([name containsString:@"LockScreen"] || [name containsString:@"CoverSheet"]) return YES;
    }
    return NO;
}
static BOOL BCTimeIsStyled(UILabel *label) {
    BCTimeNativeState *state = BCTimeState(label);
    BOOL styled = state && state.role == 1 && BCBool(@"Time_Enable", YES) && !BCTimeInLockScreen(label);
    if (styled) BCLogOnce(@"hook7.Time_Enable", @"hook7 Time_Enable: native short time view styled");
    return styled;
}
static UIColor *BCTimeColor(NSString *raw, UIColor *system) {
    if (![raw isKindOfClass:NSString.class] || raw.length == 0) return system;
    // Reference shorthands: w/b = keep system, b/w = inverted, w/h/#0/#1/w/h.
    if ([raw isEqualToString:@"w/b"] || [raw isEqualToString:@"#0"]) return system;
    if ([raw isEqualToString:@"b/w"] || [raw isEqualToString:@"#1"]) {
        CGFloat white = 0, alpha = 1;
        if ([system getWhite:&white alpha:&alpha]) return white > 0.5 ? UIColor.blackColor : UIColor.whiteColor;
        return system;
    }
    if ([raw isEqualToString:@"w"] || [raw isEqualToString:@"h"]) {
        return [raw isEqualToString:@"w"] ? UIColor.whiteColor : UIColor.blackColor;
    }
    // NiceBarX allows a trailing 00-100 alpha suffix, e.g. #FFFFFF50 = 50%.
    NSString *hex = raw;
    CGFloat alpha = 1;
    if ([raw hasPrefix:@"#"] && raw.length > 7) {
        NSString *tail = [raw substringFromIndex:7];
        NSCharacterSet *digits = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
        if (tail.length == [tail lengthOfBytesUsingEncoding:NSUTF8StringEncoding] &&
            [tail rangeOfCharacterFromSet:[digits invertedSet]].location == NSNotFound) {
            NSInteger pct = tail.integerValue;
            if (pct >= 0 && pct <= 100) { hex = [raw substringToIndex:7]; alpha = pct / 100.0; }
        }
    }
    UIColor *color = BCColorFromHex(hex, system);
    if (color && alpha < 1) return [color colorWithAlphaComponent:alpha];
    return color;
}
// Parse 4-value rectangle commands such as bgspace=2/3/4/5, order top/left/bottom/right.
static BOOL BCTimeParseQuad(id raw, CGFloat v[4]) {
    if (![raw isKindOfClass:NSString.class]) return NO;
    NSArray *parts = [raw componentsSeparatedByString:@"/"];
    if (parts.count != 4) return NO;
    for (NSUInteger i = 0; i < 4; i++) {
        double x = [parts[i] doubleValue];
        if (!isfinite(x)) return NO;
        v[i] = (CGFloat)x;
    }
    return YES;
}
// Split only outside quoted/escaped values. Text containing '=' is preserved.
static NSArray<NSString *> *BCTimeSplit(NSString *input, unichar delimiter) {
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger start = 0; unichar quote = 0; BOOL escaped = NO;
    for (NSUInteger i = 0; i < input.length; i++) {
        unichar c = [input characterAtIndex:i];
        if (escaped) { escaped = NO; continue; }
        if (c == '\\') { escaped = YES; continue; }
        if (quote) { if (c == quote) quote = 0; continue; }
        if (c == '\'' || c == '"') { quote = c; continue; }
        if (c == delimiter) { [out addObject:[input substringWithRange:NSMakeRange(start, i-start)]]; start = i+1; }
    }
    [out addObject:[input substringFromIndex:start]];
    return out;
}
static NSArray<NSDictionary *> *BCTimeParse(NSString *code) {
    NSMutableArray *modules = [NSMutableArray array];
    NSUInteger cursor = 0, length = code.length;
    while (cursor < length) {
        NSRange open = [code rangeOfString:@"(" options:0 range:NSMakeRange(cursor, length-cursor)];
        if (open.location == NSNotFound) break;
        NSString *separator = [[code substringWithRange:NSMakeRange(cursor,open.location-cursor)]
            stringByReplacingOccurrencesOfString:@"/n" withString:@"\n"];
        for (NSUInteger j=0; j<separator.length; j++) if ([separator characterAtIndex:j]=='\n') [modules addObject:@{@"newline":@YES}];
        NSUInteger end = open.location+1, depth=1; unichar quote=0; BOOL escaped=NO;
        for (; end<length; end++) {
            unichar c = [code characterAtIndex:end];
            if (escaped) { escaped=NO; continue; }
            if (c=='\\') { escaped=YES; continue; }
            if (quote) { if (c==quote) quote=0; continue; }
            if (c=='\'' || c=='"') { quote=c; continue; }
            if (c=='(') depth++;
            if (c==')' && --depth==0) break;
        }
        if (end==length) break;
        NSString *body=[code substringWithRange:NSMakeRange(open.location+1,end-open.location-1)];
        body=[body stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if ([body hasPrefix:@"{"] && [body hasSuffix:@"}"]) body=[body substringWithRange:NSMakeRange(1,body.length-2)];
        NSMutableDictionary *attributes=[NSMutableDictionary dictionary];
        for (NSString *part in BCTimeSplit(body, ',')) {
            NSRange eq=[part rangeOfString:@"="];
            if (eq.location==NSNotFound) continue;
            NSString *key=[[part substringToIndex:eq.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            NSString *value=[part substringFromIndex:eq.location+1];
            if (![key isEqualToString:@"text"]) value=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (value.length>=2 && (([value hasPrefix:@"\""] && [value hasSuffix:@"\""]) || ([value hasPrefix:@"'"] && [value hasSuffix:@"'"]))) value=[value substringWithRange:NSMakeRange(1,value.length-2)];
            if (key.length) attributes[key]=value;
        }
        if (attributes.count) [modules addObject:attributes];
        cursor=end+1;
    }
    if (!modules.count && code.length) [modules addObject:@{@"text":code}];
    return modules;
}
static NSString *BCTimeLunarToken(NSString *token, NSDate *date) {
    NSCalendar *cal=[[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierChinese];
    NSDateComponents *c=[cal components:(NSCalendarUnitYear|NSCalendarUnitMonth|NSCalendarUnitDay) fromDate:date];
    NSArray *months=@[@"正",@"二",@"三",@"四",@"五",@"六",@"七",@"八",@"九",@"十",@"冬",@"腊"];
    NSArray *digits=@[@"一",@"二",@"三",@"四",@"五",@"六",@"七",@"八",@"九",@"十"];
    NSInteger day=MAX(1,MIN(30,c.day));
    if ([token isEqualToString:@"CCM"]) return [NSString stringWithFormat:@"%@%@月",c.isLeapMonth?@"闰":@"",months[MAX(0,MIN(11,c.month-1))]];
    if ([token isEqualToString:@"CCY"]) {
        NSArray *stems=@[@"甲",@"乙",@"丙",@"丁",@"戊",@"己",@"庚",@"辛",@"壬",@"癸"];
        NSArray *branches=@[@"子",@"丑",@"寅",@"卯",@"辰",@"巳",@"午",@"未",@"申",@"酉",@"戌",@"亥"];
        return [NSString stringWithFormat:@"%@%@年",stems[(c.year-1+60)%10],branches[(c.year-1+60)%12]];
    }
    if (day<=10) return [@"初" stringByAppendingString:digits[day-1]];
    if (day==20) return @"二十";
    if (day==30) return @"三十";
    return [(day<20?@"十":@"廿") stringByAppendingString:digits[day%10-1]];
}
static NSString *BCTimeFormat(NSDictionary *module, NSDate *date) {
    NSString *format=module[@"text"] ?: @"HH:mm";
    if (module[@"format"] && ![module[@"format"] boolValue]) return format;
    NSDateFormatter *formatter=[NSDateFormatter new];
    NSString *locale=module[@"lang"];
    if (!locale.length && BCBool(@"timelocaleon",NO)) locale=BCString(@"timelocaletext",@"zh_CN");
    formatter.locale=locale.length ? [[NSLocale alloc] initWithLocaleIdentifier:locale] : NSLocale.currentLocale;
    if (BCBool(@"weekdayenable",NO)) {
        NSArray *days=[BCString(@"weekdaysymbols",@"Sun,Mon,Tue,Wed,Thu,Fri,Sat") componentsSeparatedByString:@","];
        if (days.count==7) { formatter.weekdaySymbols=days; formatter.shortWeekdaySymbols=days; formatter.veryShortWeekdaySymbols=days; }
    }
    // Protect custom lunar expansions as ICU literals; do not append extra weekdays/lunar text.
    for (NSString *token in @[@"CCY",@"CCM",@"CCD"]) {
        if ([format containsString:token]) format=[format stringByReplacingOccurrencesOfString:token withString:[NSString stringWithFormat:@"'%@'",BCTimeLunarToken(token,date)]];
    }
    formatter.dateFormat=format;
    return [formatter stringFromDate:date] ?: @"";
}
static UIFont *BCTimeFont(NSDictionary *module) {
    CGFloat size=module[@"size"] ? [module[@"size"] doubleValue] : 14;
    if (!isfinite(size) || size<=0 || size>512) size=14;
    NSInteger weight=module[@"weight"] ? [module[@"weight"] integerValue] : 7;
    weight=MAX(0,MIN(8,weight));
    NSString *name=module[@"font"];
    if (name.length) { UIFont *font=[UIFont fontWithName:name size:size]; if (font) return font; }
    if (BCInt(@"timefontstyle",0)==1) {
        // Original selector evidence: fontWithName:size: and HelveticaNeue suffix selection.
        NSString *suffix=weight>3?@"-bold":@"";
        UIFont *font=[UIFont fontWithName:[@"HelveticaNeue" stringByAppendingString:suffix] size:size];
        if (font) return font;
    }
    const CGFloat weights[]={UIFontWeightUltraLight,UIFontWeightThin,UIFontWeightLight,UIFontWeightRegular,
        UIFontWeightMedium,UIFontWeightSemibold,UIFontWeightBold,UIFontWeightHeavy,UIFontWeightBlack};
    return [UIFont systemFontOfSize:size weight:weights[weight]];
}
static NSAttributedString *BCTimeText(UIColor *color) {
    NSString *code=BCString(@"timecode",BCTimeDefaultCode);
    // Formatting is shared by all time views in this process, not re-created for
    // every layout callback. Geometry is intentionally excluded from this cache.
    static NSMutableDictionary *cache;
    static long long cacheSecond=-1;
    long long second=(long long)[NSDate date].timeIntervalSince1970;
    if (!cache || cacheSecond!=second) { cache=[NSMutableDictionary dictionary]; cacheSecond=second; }
    NSArray *cacheKey=@[code,color ?: NSNull.null,@(BCDouble(@"timelinespace",6)),
        @(BCInt(@"timeAlignment",1)),@(BCInt(@"timefontstyle",0)),
        @(BCBool(@"timelocaleon",NO)),BCString(@"timelocaletext",@"zh_CN"),
        @(BCBool(@"weekdayenable",NO)),BCString(@"weekdaysymbols",@"Sun,Mon,Tue,Wed,Thu,Fri,Sat"),
        NSLocale.currentLocale.localeIdentifier,NSTimeZone.localTimeZone.name];
    NSAttributedString *cached=cache[cacheKey];
    if (cached) return cached;
    NSMutableAttributedString *result=[NSMutableAttributedString new];
    NSDate *date=[NSDate date];
    for (NSDictionary *module in BCTimeParse(code)) {
        if ([module[@"newline"] boolValue]) { [result appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]]; continue; }
        static NSMutableSet *reported;
        if (!reported) reported=[NSMutableSet set];
        // NBXAttributedEngine attribute surface verified from the reference bundle's
        // Chinese command reference (MOUDLE_CODE_DETAIL / ATTR_* / CODE_* strings).
        NSSet *supported=[NSSet setWithArray:@[@"text",@"size",@"weight",@"font",@"color",
            @"offset",@"offsetx",@"offsety",@"format",@"lang",@"spacing",@"charspace",
            @"vertical",@"back",@"scale",@"bgcolor",@"bgframe",@"bgspace",@"bgradius",
            @"bgcorners",@"bdcolor",@"bdwidth",@"bdframe",@"bdspace",@"bdradius",@"bdcorners"]];
        for (NSString *key in module) if (![supported containsObject:key] && ![reported containsObject:key]) {
            [reported addObject:key];
            BCLog([[NSString stringWithFormat:@"native time unsupported attribute: %@",key] UTF8String]);
        }
        NSString *text=BCTimeFormat(module,date);
        // vertical=1 renders each Unicode grapheme on its own line, matching the
        // reference ATTR_VERTICAL command without changing the system label class.
        if ([[module[@"vertical"] description] boolValue] && text.length) {
            NSMutableArray *glyphs=[NSMutableArray array];
            [text enumerateSubstringsInRange:NSMakeRange(0,text.length)
                options:NSStringEnumerationByComposedCharacterSequences
                usingBlock:^(NSString *sub,NSRange sr,NSRange er,BOOL *stop){ [glyphs addObject:sub?:@""]; }];
            text=[glyphs componentsJoinedByString:@"\n"];
        }
        NSMutableDictionary *attributes=[@{NSFontAttributeName:BCTimeFont(module)} mutableCopy];
        UIColor *foreground=BCTimeColor(module[@"color"],color);
        if (foreground) attributes[NSForegroundColorAttributeName]=foreground;
        CGFloat vertical=module[@"offsety"]?[module[@"offsety"] doubleValue]:0;
        // offset=-2/4 is horizontal/vertical; offsetx= is the horizontal-only form.
        if (module[@"offset"]) {
            NSArray *parts=[module[@"offset"] componentsSeparatedByString:@"/"];
            if (parts.count==2) {
                CGFloat dx=[parts[0] doubleValue], dy=[parts[1] doubleValue];
                if (isfinite(dx)&&isfinite(dy)) { attributes[@"bc.time.offsetX"]=@(dx); vertical+=dy; }
            }
        }
        if (module[@"offsetx"]) {
            CGFloat dx=[module[@"offsetx"] doubleValue];
            if (isfinite(dx)) {
                CGFloat total=[attributes[@"bc.time.offsetX"] doubleValue]+dx;
                attributes[@"bc.time.offsetX"]=@(total);
            }
        }
        if (isfinite(vertical) && vertical!=0) attributes[NSBaselineOffsetAttributeName]=@(vertical);
        // spacing and charspace are aliases for kern in the reference command set.
        NSString *kernValue=module[@"charspace"] ?: module[@"spacing"];
        if (kernValue) {
            CGFloat kern=[kernValue doubleValue];
            if (isfinite(kern)) attributes[NSKernAttributeName]=@(kern);
        }
        if (module[@"bgcolor"]) {
            UIColor *bg=BCTimeColor(module[@"bgcolor"],UIColor.clearColor);
            if (bg) attributes[NSBackgroundColorAttributeName]=bg;
        }
        // Keep module background/border commands attached for the CoreText drawing pass.
        NSMutableDictionary *decoration=[NSMutableDictionary dictionary];
        for (NSString *key in @[@"bgframe",@"bgspace",@"bgradius",@"bgcorners",@"bdcolor",
                                @"bdwidth",@"bdframe",@"bdspace",@"bdradius",@"bdcorners"]) {
            if (module[key]) decoration[key]=module[key];
        }
        if (decoration.count) attributes[@"bc.time.decoration"]=decoration;
        [result appendAttributedString:[[NSAttributedString alloc] initWithString:text attributes:attributes]];
    }
    NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];
    paragraph.lineSpacing=BCDouble(@"timelinespace",6);
    NSInteger alignment=BCInt(@"timeAlignment",1);
    paragraph.alignment=alignment==0?NSTextAlignmentLeft:alignment==2?NSTextAlignmentRight:NSTextAlignmentCenter;
    if (result.length) [result addAttribute:NSParagraphStyleAttributeName value:paragraph range:NSMakeRange(0,result.length)];
    NSAttributedString *snapshot=[result copy];
    if (cache.count>=64) [cache removeAllObjects];
    cache[cacheKey]=snapshot;
    return snapshot;
}
static void BCTimeLogEffectiveSettings(void) {
    NSMutableDictionary *settings=[NSMutableDictionary dictionary];
    for (NSString *key in @[@"Time_Enable",@"Time_frashsec",@"Time_showlocked",@"Time_showwactivity",
        @"minotaurpointon",@"adaptiveX",@"Time_showlcicon",@"customactivityps",
        @"minotaurpoint",@"indicatorpoint",@"indicatoradppos",@"indicatorscale",
        @"tm_activity_point",@"tm_activity_size",@"timeframe",@"timefontstyle",@"timelinespace",
        @"timeAlignment",@"timecode",@"lunarcdtype",@"timelocaleon",@"timelocaletext",
        @"weekdayenable",@"weekdaysymbols"]) {
        id value=[BCDefaults() objectForKey:key];
        if (value) settings[key]=value;
    }
    settings[@"effectiveTimeframe"]=NSStringFromCGRect(BCTimeReadFrame(BCDefaults()));
    settings[@"effectiveCode"]=BCString(@"timecode",BCTimeDefaultCode);
    settings[@"effectiveFontMode"]=@(BCInt(@"timefontstyle",0));
    settings[@"horizontalPolicy"]=BCBool(@"adaptiveX",NO)?@"UIKit center/width; timeframe y/height":@"manual timeframe";
    static NSDictionary *previous;
    if ([previous isEqualToDictionary:settings]) return;
    previous=[settings copy];
    NSAttributedString *text=BCTimeText(nil);
    NSMutableArray *runs=[NSMutableArray array];
    [text enumerateAttributesInRange:NSMakeRange(0,text.length) options:0 usingBlock:^(NSDictionary *attributes,NSRange range,BOOL *stop) {
        UIFont *font=attributes[NSFontAttributeName];
        if (!font) return;
        NSMutableDictionary *run=[@{@"range":NSStringFromRange(range),
            @"text":[text.string substringWithRange:range],@"font":font.fontName,
            @"family":font.familyName,@"size":@(font.pointSize)} mutableCopy];
        if (attributes[NSBaselineOffsetAttributeName]) run[@"baselineOffset"]=attributes[NSBaselineOffsetAttributeName];
        if (attributes[@"bc.time.offsetX"]) run[@"offsetX"]=attributes[@"bc.time.offsetX"];
        [runs addObject:run];
    }];
    NSDictionary *record=@{@"settings":settings,@"runs":runs};
    NSError *error=nil;
    NSData *json=[NSJSONSerialization dataWithJSONObject:record options:NSJSONWritingSortedKeys error:&error];
    if (json) {
        NSString *line=[@"native time effective settings: " stringByAppendingString:[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]];
        BCLog(line.UTF8String);
    }
}
// Draw an optional background/border decoration for a run, in CoreText's flipped
// coordinate space (caller has already applied translate+scale). Values follow the
// reference MOUDLE_CODE_DETAIL command grammar.
static void BCTimeDrawDecoration(CGContextRef context, NSDictionary *decoration,
                                 CGRect glyphRect) {
    if (!decoration.count || CGRectIsEmpty(glyphRect)) return;
    CGFloat top=0,left=0,bottom=0,right=0;
    CGFloat bgSpace[4]={2,2,2,2}; // top,left,bottom,right default per reference
    if (BCTimeParseQuad(decoration[@"bgspace"],bgSpace)) { top=bgSpace[0]; left=bgSpace[1]; bottom=bgSpace[2]; right=bgSpace[3]; }
    CGRect box=CGRectMake(glyphRect.origin.x-left,glyphRect.origin.y-top,
                          glyphRect.size.width+left+right,glyphRect.size.height+top+bottom);
    // bgframe=dx/dy/w/h overrides the derived box when width/height are positive.
    CGFloat bgFrame[4]={0};
    if (BCTimeParseQuad(decoration[@"bgframe"],bgFrame) && bgFrame[2]>0 && bgFrame[3]>0) {
        box=CGRectMake(glyphRect.origin.x+bgFrame[0],glyphRect.origin.y+bgFrame[1],bgFrame[2],bgFrame[3]);
    }
    UIColor *bg=BCTimeColor(decoration[@"bgcolor"],nil);
    CGFloat radius=[decoration[@"bgradius"] doubleValue];
    if (!isfinite(radius) || radius<0) radius=0;
    if (bg && bg != UIColor.clearColor) {
        CGContextSetFillColorWithColor(context,bg.CGColor);
        UIBezierPath *bgPath=[UIBezierPath bezierPathWithRoundedRect:box cornerRadius:radius];
        CGContextAddPath(context,bgPath.CGPath);
        CGContextFillPath(context);
    }
    UIColor *border=BCTimeColor(decoration[@"bdcolor"],nil);
    CGFloat width=[decoration[@"bdwidth"] doubleValue];
    if (!isfinite(width) || width<=0) width=border?1:0;
    if (border && width>0) {
        CGFloat bdSpace[4]={0};
        CGRect borderBox=box;
        if (BCTimeParseQuad(decoration[@"bdspace"],bdSpace)) {
            borderBox=CGRectMake(box.origin.x-bdSpace[1],box.origin.y-bdSpace[0],
                                 box.size.width+bdSpace[1]+bdSpace[3],box.size.height+bdSpace[0]+bdSpace[2]);
        }
        CGFloat bdFrame[4]={0};
        if (BCTimeParseQuad(decoration[@"bdframe"],bdFrame) && bdFrame[2]>0 && bdFrame[3]>0) {
            borderBox=CGRectMake(glyphRect.origin.x+bdFrame[0],glyphRect.origin.y+bdFrame[1],bdFrame[2],bdFrame[3]);
        }
        CGFloat bdRadius=[decoration[@"bdradius"] doubleValue];
        if (!isfinite(bdRadius) || bdRadius<0) bdRadius=radius;
        CGContextSetStrokeColorWithColor(context,border.CGColor);
        CGContextSetLineWidth(context,width);
        UIBezierPath *borderPath=[UIBezierPath bezierPathWithRoundedRect:borderBox cornerRadius:bdRadius];
        CGContextAddPath(context,borderPath.CGPath);
        CGContextStrokePath(context);
    }
}

static BOOL BCTimeDrawOffsetRuns(UILabel *label, CGRect rect) {
    NSAttributedString *text=label.attributedText;
    if (!text.length || CGRectIsEmpty(rect)) return NO;
    __block BOOL custom=NO;
    [text enumerateAttributesInRange:NSMakeRange(0,text.length) options:0 usingBlock:^(NSDictionary *attrs,NSRange range,BOOL *stop) {
        if ([attrs[@"bc.time.offsetX"] doubleValue]!=0 || attrs[@"bc.time.decoration"]) { custom=YES; *stop=YES; }
    }];
    if (!custom) return NO;
    CGContextRef context=UIGraphicsGetCurrentContext();
    if (!context) return NO;
    CTFramesetterRef setter=CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    CGSize measured=CTFramesetterSuggestFrameSizeWithConstraints(setter,CFRangeMake(0,0),NULL,CGSizeMake(rect.size.width,CGFLOAT_MAX),NULL);
    CGFloat height=MAX(rect.size.height,ceil(measured.height));
    CGPathRef path=CGPathCreateWithRect(CGRectMake(0,0,rect.size.width,height),NULL);
    CTFrameRef frame=CTFramesetterCreateFrame(setter,CFRangeMake(0,0),path,NULL);
    CFArrayRef lines=CTFrameGetLines(frame);
    CFIndex count=CFArrayGetCount(lines);
    CGPoint *origins=count?calloc((size_t)count,sizeof(CGPoint)):NULL;
    if (count && !origins) { CFRelease(frame); CGPathRelease(path); CFRelease(setter); return NO; }
    if (count) CTFrameGetLineOrigins(frame,CFRangeMake(0,0),origins);
    CGContextSaveGState(context);
    CGContextClipToRect(context,rect);
    CGContextTranslateCTM(context,rect.origin.x,rect.origin.y+height+MAX(0,(rect.size.height-ceil(measured.height))*0.5));
    CGContextScaleCTM(context,1,-1);
    CGContextSetTextMatrix(context,CGAffineTransformIdentity);
    if (label.shadowColor) CGContextSetShadowWithColor(context,label.shadowOffset,0,label.shadowColor.CGColor);
    for (CFIndex i=0;i<count;i++) {
        CTLineRef line=(CTLineRef)CFArrayGetValueAtIndex(lines,i);
        CFArrayRef runs=CTLineGetGlyphRuns(line);
        for (CFIndex j=0;j<CFArrayGetCount(runs);j++) {
            CTRunRef run=(CTRunRef)CFArrayGetValueAtIndex(runs,j);
            NSDictionary *attrs=(__bridge NSDictionary *)CTRunGetAttributes(run);
            CGFloat dx=[attrs[@"bc.time.offsetX"] doubleValue];
            // Decoration is drawn in the flipped CoreText space, before glyphs.
            NSDictionary *decoration=attrs[@"bc.time.decoration"];
            if ([decoration isKindOfClass:NSDictionary.class]) {
                CGPoint pen=CGPointMake(origins[i].x+dx,origins[i].y);
                CGRect glyphBounds=CTRunGetImageBounds(run,context,CFRangeMake(0,0));
                CGRect glyphRect=CGRectMake(pen.x+glyphBounds.origin.x,pen.y+glyphBounds.origin.y,
                                            glyphBounds.size.width,glyphBounds.size.height);
                BCTimeDrawDecoration(context,decoration,glyphRect);
            }
            CGContextSetTextPosition(context,origins[i].x+dx,origins[i].y);
            CTRunDraw(run,context,CFRangeMake(0,0));
        }
    }
    CGContextRestoreGState(context);
    free(origins); CFRelease(frame); CGPathRelease(path); CFRelease(setter);
    return YES;
}
static void BCTimeRestore(UILabel *label) {
    BCTimeNativeState *state=BCTimeState(label);
    if (!state || (!state.styled && !state.textOnlyOverridden) || state.writing) return;
    state.writing++;
    @try {
        if (state.styled) {
            label.font=state.font;
            if (state.color) label.textColor=state.color;
            label.numberOfLines=state.lines; label.textAlignment=state.alignment;
            label.backgroundColor=state.background; label.clipsToBounds=state.clips;
            label.layer.cornerRadius=state.radius;
            label.bounds=state.bounds; label.center=state.center;
        }
        if (state.activityGeometryApplied) {
            label.bounds=state.bounds; label.center=state.center;
            state.activityGeometryApplied=NO;
        }
        if (state.transformApplied) {
            label.transform=CGAffineTransformIdentity;
            state.transformApplied=NO;
        }
        if (state.attributed) label.attributedText=state.attributed; else { label.attributedText=nil; label.text=state.text; }
        state.styled=NO; state.textOnlyOverridden=NO;
        state.diagnostic=nil; state.drawDiagnostic=nil;
    } @finally { state.writing--; }
    [label setNeedsDisplay]; [label.superview setNeedsLayout];
}
static void BCTimeApplyGeometry(UILabel *label, CGPoint center) {
    BCTimeNativeState *state=BCTimeState(label);
    if (!state || state.writing || !BCTimeIsStyled(label)) return;
    // hook88 反汇编证据（BarXSBoard.dylib arm64）：原包 setTimeframe: IMP @0x7a6d0
    // 只把 CGRect 写进 self+0x828 ivar 后直接 ret，从不写 label 的 frame/bounds/center。
    // 原包时间位置靠 CoreText 的 offsetx/offsety 绘制偏移（NBXAttributedEngine），
    // label 几何始终由 UIKit 决定。hook83~87 主动写/注入几何均导致系统把 time
    // item 摘进 SBStatusBarReusePoolWindow（no-window 41%~76%），here 全部撤销。
    // 本函数只设置不影响 UIKit 布局事务的样式属性。
    state.writing++;
    @try {
        state.styled=YES;
        if (label.numberOfLines!=0) label.numberOfLines=0;
        CGFloat radius=MAX(0,BCDouble(@"tm_mode_mradius",0));
        if (label.layer.cornerRadius!=radius) label.layer.cornerRadius=radius;
        UIColor *background=[BCTimeColor(BCString(@"tm_mode_mclolor",@"#CDCDCD"),UIColor.clearColor)
            colorWithAlphaComponent:MAX(0,MIN(1,BCDouble(@"tm_mode_alpha",0)))];
        if (![label.backgroundColor isEqual:background]) label.backgroundColor=background;
        // 位置只通过 transform 平移：transform 不改变 bounds/center，UIKit 状态栏
        // 布局仍认为 item 在原生位置，不会把它收进 SBStatusBarReusePoolWindow。
        // 目标原点来自 timeframe；系统原生原点由记录的 bounds/center 推导。
        CGRect tf=BCTimeReadFrame(BCDefaults());
        CGRect native=CGRectMake(center.x-CGRectGetWidth(state.bounds)*0.5,
                                 center.y-CGRectGetHeight(state.bounds)*0.5,
                                 CGRectGetWidth(state.bounds),CGRectGetHeight(state.bounds));
        if (BCTimeFrameValid(native) && BCTimeFrameValid(tf)) {
            CGFloat dx=tf.origin.x-native.origin.x, dy=tf.origin.y-native.origin.y;
            if (isfinite(dx)&&isfinite(dy)&&(fabs(dx)>0.5||fabs(dy)>0.5)) {
                CGAffineTransform wanted=CGAffineTransformMakeTranslation(dx,dy);
                if (!CGAffineTransformEqualToTransform(label.transform,wanted)) label.transform=wanted;
                state.transformApplied=YES;
            }
        }
        BOOL adaptive=BCBool(@"adaptiveX",NO);
        BCLogOnce(adaptive?@"hook7.geometry.transform.adaptive":@"hook7.geometry.transform.manual",
            adaptive?@"hook7: timeframe via transform offset; native bounds/center kept (adaptive)"
                    :@"hook7: timeframe via transform offset; native bounds/center kept (manual)");
    } @finally { state.writing--; }
}
// 原包 0x19B6C 注入语义：不主动发起几何写入，而是在系统对 styled 时间视图调用
// setFrame:/setBounds:/setCenter: 时改写入参再 %orig。系统视角始终是它自己在布局，
// 触发不了摘除/复用池逻辑。这就是原包手动模式常驻而 hook85/86 主动写会消失的机理。
static CGRect BCTimeInjectedFrame(CGRect frame) {
    // hook88：原包 setTimeframe: 只写 ivar，不写几何。此函数保留供回归测试引用，
    // 但三个 setter 不再调用它——label 几何完全交给 UIKit，位置由 CoreText offset 完成。
    return frame;
}
static void BCTimeLogVisibility(UILabel *label, BOOL drawing) {
    BCTimeNativeState *state=BCTimeState(label);
    if (!state || !BCTimeIsStyled(label)) return;
    UIWindow *window=label.window;
    CGRect windowRect=window?[label convertRect:label.bounds toView:window]:CGRectZero;
    CGRect visibleRect=window?CGRectIntersection(windowRect,window.bounds):CGRectNull;
    CGFloat effectiveAlpha=1;
    BOOL hidden=NO;
    NSMutableArray *ancestors=[NSMutableArray array];
    for (UIView *view=label;view;view=view.superview) {
        effectiveAlpha*=view.alpha;
        hidden|=view.hidden;
        CGRect inWindow=window?[view convertRect:view.bounds toView:window]:CGRectZero;
        if (view.clipsToBounds && window) visibleRect=CGRectIntersection(visibleRect,inWindow);
        [ancestors addObject:@{@"class":NSStringFromClass(view.class),
            @"frame":NSStringFromCGRect(view.frame),@"bounds":NSStringFromCGRect(view.bounds),
            @"windowRect":NSStringFromCGRect(inWindow),@"hidden":@(view.hidden),
            @"alpha":@(view.alpha),@"clips":@(view.clipsToBounds)}];
        if (view==window) break;
    }
    NSString *reason=!window?@"no-window":hidden?@"system-hidden":effectiveAlpha<=0.01?@"system-alpha":
        CGRectIsEmpty(label.bounds)?@"empty-bounds":CGRectIsNull(visibleRect)||CGRectIsEmpty(visibleRect)?@"clipped-or-offscreen":@"intersects-window";
    NSDictionary *report=@{@"view":[NSString stringWithFormat:@"%p",label],
        @"phase":drawing?@"draw":@"apply",@"reason":reason,
        @"adaptive":@(BCBool(@"adaptiveX",NO)),
        @"requestedFrame":NSStringFromCGRect(BCTimeReadFrame(BCDefaults())),
        @"nativeCenter":NSStringFromCGPoint(state.center),@"nativeBounds":NSStringFromCGRect(state.bounds),
        @"windowRect":NSStringFromCGRect(windowRect),@"visibleRect":NSStringFromCGRect(visibleRect),
        @"effectiveAlpha":@(effectiveAlpha),@"textLength":@(label.attributedText.length?:label.text.length),
        @"ancestors":ancestors};
    NSData *data=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingSortedKeys error:nil];
    if (!data) return;
    NSString *json=[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *previous=drawing?state.drawDiagnostic:state.diagnostic;
    if ([json isEqualToString:previous]) return;
    if (drawing) state.drawDiagnostic=json; else state.diagnostic=json;
    BCLog([[@"native time visibility: " stringByAppendingString:json] UTF8String]);
}
static void BCTimeApply(UILabel *label) {
    BCTimeNativeState *state=BCTimeState(label);
    if (!state || state.writing) return;
    if (!BCTimeIsStyled(label)) { BCTimeRestore(label); return; }
    // 样式与位置应用（BCTimeApplyGeometry 只走样式+transform，不写原生几何）。
    BCTimeApplyGeometry(label,state.center);
    NSAttributedString *styled=BCTimeText(state.color ?: label.textColor);
    state.writing++;
    @try { if (![label.attributedText isEqualToAttributedString:styled]) label.attributedText=styled; }
    @finally { state.writing--; }
    BCTimeLogVisibility(label,NO);
}

#pragma mark - 系统图标 / 铃铛 / 活动视图支路
// Evidence: reference BarXSBoard.dylib arm64
//   0x164C0 _UIStatusBarImageView.setCenter: (icontype==2, Time_Enable && Time_showlcicon)
//   0x16004 _UIStatusBarImageView.setTransform: (indicatorscale)
//   0xD074  MIItemView.setCenter: (minotaurpointon && Time_Enable && !isUILocked)
//   0x63E54 activity view geometry (customactivityps / tm_activity_point / tm_activity_size)
// Only these concrete views are touched. Battery/WiFi/cellular icons and any
// reparenting/hidden toggling are deliberately excluded.
static char BCIndicatorStateKey;
static char BCMinotaurStateKey;

static NSHashTable *BCIndicatorViews;
static NSHashTable *BCMinotaurViews;
@interface BCAuxState : NSObject
@property(nonatomic) NSUInteger writing;
@property(nonatomic) BOOL applied;
@property(nonatomic) NSInteger kind;
@property(nonatomic) CGPoint systemCenter;
@property(nonatomic) CGRect systemBounds;
@property(nonatomic) CGAffineTransform systemTransform;
@end
@implementation BCAuxState
@end

// icontype is ADDED BY THE REFERENCE TWEAK (0xE8E4/0xE934), not a UIKit API.
// Keep our tag private: do not depend on NiceBarX being installed or register its selectors.
static void BCBindIndicator(id object) {
    Class nativeClass=NSClassFromString(@"_UIStatusBarImageView");
    if (!nativeClass || ![object isKindOfClass:nativeClass]) return;
    UIView *view=object;
    BCAuxState *aux=objc_getAssociatedObject(view,&BCIndicatorStateKey);
    if (!aux) {
        aux=[BCAuxState new]; aux.kind=2;
        aux.systemCenter=view.center; aux.systemBounds=view.bounds;
        aux.systemTransform=view.transform;
        objc_setAssociatedObject(view,&BCIndicatorStateKey,aux,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!BCIndicatorViews) BCIndicatorViews=[NSHashTable weakObjectsHashTable];
        [BCIndicatorViews addObject:view];
        BCLogOnce(@"hook7.Time_showlcicon.bound", @"hook7 Time_showlcicon: native indicator views tagged from status-bar item getters");
        if (BCBool(@"Time_Enable",YES) && BCBool(@"Time_showlcicon",NO)) view.center=aux.systemCenter;
    }
}

static void BCBindStatusBarIndicators(id bar) {
    SEL itemsSel=NSSelectorFromString(@"items");
    if (![bar respondsToSelector:itemsSel]) return;
    id items=[bar performSelector:itemsSel];
    if (![items isKindOfClass:NSDictionary.class]) return;
    for (id item in [items allValues]) {
        // The original enumeration (0x49058..0x49364) tags the indicator image,
        // prominent image and emphasized image with type 2. No radio/battery views.
        if (![NSStringFromClass([item class]) hasPrefix:@"_UIStatusBarIndicator"]) continue;
        for (NSString *name in @[@"imageView",@"prominentImageView",@"emphasizedImageView"]) {
            SEL getter=NSSelectorFromString(name);
            if ([item respondsToSelector:getter]) BCBindIndicator([item performSelector:getter]);
        }
    }
}

static BOOL BCSystemUILocked(void) {
    Class ui = NSClassFromString(@"UIApplication");
    id app = [ui respondsToSelector:@selector(sharedApplication)] ? [ui performSelector:@selector(sharedApplication)] : nil;
    if (!app || ![app respondsToSelector:NSSelectorFromString(@"isUILocked")]) return NO;
    BOOL locked = NO;
    @try { locked = ((BOOL (*)(id, SEL))objc_msgSend)(app,NSSelectorFromString(@"isUILocked")); } @catch (__unused NSException *e) {}
    return locked;
}

static CGPoint BCAuxPoint(NSString *key, CGPoint fallback) {
    return BCTimeReadPoint(BCDefaults(),key,fallback);
}

@interface BCTimeManager : NSObject
@property(nonatomic,strong) NSTimer *timeupdatetimer;
+ (instancetype)shared;
- (void)registerStatusBar:(id)bar;
- (void)sectimeupdate:(BOOL)enabled;
- (void)scheduleRefresh;
- (void)refresh;
- (void)refreshNativeStatusBars;
@end
@implementation BCTimeManager {
    NSHashTable *_bars;
    BOOL _pending;
    BOOL _refreshing;
}
+ (instancetype)shared { static BCTimeManager *instance; static dispatch_once_t once; dispatch_once(&once,^{instance=[self new];}); return instance; }
- (instancetype)init { if ((self=[super init])) { _bars=[NSHashTable weakObjectsHashTable]; BCTimeMigratePreferences(BCDefaults()); } return self; }
// 原包 BarXSBoard.dylib 0x144b24 sectimeupdate: 1:1（trace_seconds_timer.py 用原 ARM64 控制流复现四条路径）：
//   timeupdatetimer → enabled=NO：invalidate + setTimeupdatetimer:nil
//   timeupdatetimer → enabled=YES 且已有 timer：直接返回
//   timeupdatetimer → enabled=YES 且 timer=nil：scheduledTimerWithTimeInterval:1 repeats:YES block: + setTimeupdatetimer:
// block 内调用原包 updatetimebysecond_action:；此处对应我方 -(void)refresh。
- (void)sectimeupdate:(BOOL)enabled {
    NSTimer *timer=self.timeupdatetimer;
    if (!enabled) {
        [timer invalidate];
        self.timeupdatetimer=nil;
    } else if (!timer) {
        __weak typeof(self) weakSelf=self;
        self.timeupdatetimer=[NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer){[weakSelf refresh];}];
    }
}
- (id)timeItem:(id)bar {
    Class cls=NSClassFromString(@"_UIStatusBarTimeItem");
    SEL identifier=NSSelectorFromString(@"identifier"), items=NSSelectorFromString(@"items");
    if (![cls respondsToSelector:identifier] || ![bar respondsToSelector:items]) return nil;
    id key=[cls performSelector:identifier], values=[bar performSelector:items];
    if (!key || ![values respondsToSelector:@selector(objectForKeyedSubscript:)]) return nil;
    return [values objectForKeyedSubscript:key];
}
- (void)registerStatusBar:(id)bar {
    if (bar) [_bars addObject:bar];
    BCBindStatusBarIndicators(bar);
    id item=[self timeItem:bar];
    for (NSString *name in @[@"shortTimeView",@"pillTimeView"]) {
        SEL sel=NSSelectorFromString(name);
        if ([item respondsToSelector:sel]) BCTimeBind([item performSelector:sel],[name isEqualToString:@"shortTimeView"]?1:2);
    }
    [self scheduleRefresh];
}
- (void)scheduleRefresh {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(),^{[self scheduleRefresh];}); return; }
    if (_pending || _refreshing) return;
    _pending=YES;
    dispatch_async(dispatch_get_main_queue(),^{ self->_pending=NO; [self refresh]; });
}
- (void)refresh {
    if (_refreshing) return;
    _refreshing=YES;
    @try {
        // 原包开关链：Time_Enable && Time_frashsec → sectimeupdate:；不再在刷新路径内联自创 timer。
        [self sectimeupdate:BCBool(@"Time_Enable",YES)&&BCBool(@"Time_frashsec",NO)];
        for (UILabel *label in BCTimeLabels.allObjects) {
            if (BCTimeInLockScreen(label)) {
                BCTimeNativeState *lockState=BCTimeState(label);
                if (lockState.role!=3 || !BCBool(@"Time_Enable",YES) || !BCBool(@"Time_showlocked",NO)) BCTimeRestore(label);
                continue;
            }
            BCTimeNativeState *state=BCTimeState(label);
            if (state.role==1) BCTimeApply(label);
            else if (state.textOnlyOverridden && (state.role!=2 || !BCBool(@"Time_Enable",YES) || !BCBool(@"Time_showwactivity",NO))) BCTimeRestore(label);
            if (state.role==2 && BCBool(@"Time_Enable",YES)&&BCBool(@"Time_showwactivity",NO)) {
                BCLogOnce(@"hook7.Time_showwactivity", @"hook7 Time_showwactivity=1: pill time label overridden");
                state.writing++;
                @try {
                    label.text=BCTimeText(state.color).string; state.textOnlyOverridden=YES;
                    // 原包 0x63E54：活动视图时间开启且 customactivityps 时用自定义位置/尺寸。
                    if (BCBool(@"customactivityps",NO)) {
                        BCLogOnce(@"hook7.customactivityps", @"hook7 customactivityps=1: activity pill frame from tm_activity_point/size");
                        CGPoint p=BCAuxPoint(@"tm_activity_point",CGPointMake(25,5));
                        CGPoint s=BCAuxPoint(@"tm_activity_size",CGPointMake(10,10));
                        CGRect f=CGRectMake(p.x,p.y,MAX(0,s.x),MAX(0,s.y));
                        if (BCTimeFrameValid(f)) {
                            if (!state.activityGeometryApplied) {
                                state.bounds=label.bounds; state.center=label.center;
                                state.activityGeometryApplied=YES;
                            }
                            if (!CGRectEqualToRect(label.frame,f)) label.frame=f;
                        }
                    } else if (state.activityGeometryApplied) {
                        label.bounds=state.bounds; label.center=state.center;
                        state.activityGeometryApplied=NO;
                    }
                }
                @finally { state.writing--; }
            }
        }
        if (BCBool(@"Time_Enable",YES)&&BCBool(@"Time_showlocked",NO)) {
            BCLogOnce(@"hook7.Time_showlocked", @"hook7 Time_showlocked=1: lock-screen carrier label branch reached");
            for (UIView *bar in _bars.allObjects) {
                if (!BCTimeInLockScreen(bar)) continue;
                Class cls=NSClassFromString(@"_UIStatusBarCellularCondensedItem");
                SEL itemsSel=NSSelectorFromString(@"items"), idSel=NSSelectorFromString(@"identifier");
                if (![cls respondsToSelector:idSel]||![bar respondsToSelector:itemsSel]) continue;
                id values=[bar performSelector:itemsSel], identifier=[cls performSelector:idSel];
                if (!identifier||![values respondsToSelector:@selector(objectForKeyedSubscript:)]) continue;
                id item=[values objectForKeyedSubscript:identifier]; SEL getter=NSSelectorFromString(@"serviceNameView");
                if (![item respondsToSelector:getter]) continue;
                id label=[item performSelector:getter];
                if ([label isKindOfClass:UILabel.class]) {
                    BCTimeNativeState *state=BCTimeBind(label,3);
                    state.writing++;
                    @try { [label setText:BCTimeText(nil).string]; state.textOnlyOverridden=YES; }
                    @finally { state.writing--; }
                }
            }
        }
    } @finally { _refreshing=NO; }
}
- (void)refreshNativeStatusBars {
    // Replay the last UIKit inputs, not already-adjusted centers: no offset accumulation.
    for (UIView *view in BCIndicatorViews.allObjects) {
        BCAuxState *aux=objc_getAssociatedObject(view,&BCIndicatorStateKey);
        if (aux && !aux.writing) view.center=aux.systemCenter;
    }
    for (UIView *view in BCMinotaurViews.allObjects) {
        BCAuxState *aux=objc_getAssociatedObject(view,&BCMinotaurStateKey);
        if (aux && !aux.writing) view.center=aux.systemCenter;
    }
    for (UILabel *label in BCTimeLabels.allObjects) if (!BCTimeIsStyled(label)) BCTimeRestore(label);
    for (id bar in _bars.allObjects) {
        SEL getter=NSSelectorFromString(@"currentData");
        id data=[bar respondsToSelector:getter]?[bar performSelector:getter]:nil;
        id item=[self timeItem:bar]; SEL update=NSSelectorFromString(@"updatedDisplayItemsWithData:");
        if (data && [item respondsToSelector:update]) [item performSelector:update withObject:data];
    }
    [self scheduleRefresh];
}
@end

static CGPoint BCStatusBarTouchBegin;
%hook _UIStatusBar
- (void)layoutSubviews { %orig; [[BCTimeManager shared] registerStatusBar:self]; }
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    for (UITouch *touch in touches) { BCStatusBarTouchBegin=[touch locationInView:self]; break; }
    %orig;
}
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    %orig;
    for (UITouch *touch in touches) {
        CGPoint end=[touch locationInView:self];
        if (BCStatusBarTouchBegin.y>=0 && end.y-BCStatusBarTouchBegin.y>24) { BCCleanerHandleStatusBarPullDown(); break; }
    }
}
%end
%hook _UIStatusBarTimeItem
- (id)shortTimeView { id view=%orig; BCTimeBind(view,1); return view; }
- (id)pillTimeView { id view=%orig; BCTimeBind(view,2); return view; }
- (id)updatedDisplayItemsWithData:(id)data {
    id result=%orig;
    // 原包 BarXSBoard.dylib 0x1BE70 逐 selector 1:1（lief+capstone 解析实证）：
    //   0x1bf08 [[Prefs shared] Time_Enable]
    //   0x1c084 [self displayItems]
    //   0x1c0c8 [self pillTimeDisplayIdentifier]
    //   0x1c0e0 [displayItems objectForKeyedSubscript:pillIdentifier]
    //   0x1c144 [item isEnabled]
    //   0x1c170 [self shortTimeView]
    //   0x1c190 w2=0 / 0x1c1d4 w2=1 → [shortTimeView setHidden:!enabled]
    //   0x1c2d0 ret
    // 原包在此方法里除了这条 setHidden 链不做任何事：不改几何、不写文本、
    // 不遍历 label、不调度刷新。hook84~88 自创的 hidden=NO 兜底、BCTimeApply
    // 与异步刷新调度全部移除，严格按原包对齐。
    if (BCBool(@"Time_Enable",YES)) {
        id itemSelf=(id)self;  // 前向声明类型不能直接 msgSend，转 id
        SEL sItems=NSSelectorFromString(@"displayItems");
        SEL sPill=NSSelectorFromString(@"pillTimeDisplayIdentifier");
        SEL sEnabled=NSSelectorFromString(@"isEnabled");
        SEL sView=NSSelectorFromString(@"shortTimeView");
        if ([itemSelf respondsToSelector:sItems] && [itemSelf respondsToSelector:sPill]) {
            id items=[itemSelf performSelector:sItems];
            id pill=[itemSelf performSelector:sPill];
            id item=nil;
            if (pill && [items respondsToSelector:@selector(objectForKeyedSubscript:)]) {
                item=[items objectForKeyedSubscript:pill];
            }
            BOOL enabled=[item respondsToSelector:sEnabled] ? (BOOL)[item performSelector:sEnabled] : NO;
            UIView *view=[itemSelf respondsToSelector:sView] ? [itemSelf performSelector:sView] : nil;
            if ([view isKindOfClass:UIView.class]) [view setHidden:!enabled];
        }
    }
    return result;
}
%end
%hook _UIStatusBarStringView
- (void)setText:(NSString *)text {
    BCTimeNativeState *state=BCTimeState((UILabel *)self);
    if (state && !state.writing) state.text=text;
    %orig;
    if (state && !state.writing) [[BCTimeManager shared] scheduleRefresh];
}
- (void)setAttributedText:(NSAttributedString *)text {
    UILabel *label=(UILabel *)self; BCTimeNativeState *state=BCTimeState(label);
    if (!state || state.writing) { %orig; return; }
    state.attributed=text;
    if (BCTimeIsStyled(label)) {
        NSAttributedString *styled=BCTimeText(state.color ?: label.textColor);
        state.writing++;
        @try { %orig(styled); } @finally { state.writing--; }
    } else { %orig; }
}
- (void)setFont:(UIFont *)font {
    BCTimeNativeState *state=BCTimeState((UILabel *)self);
    if (state && !state.writing) state.font=font;
    %orig;
    if (state && !state.writing) [[BCTimeManager shared] scheduleRefresh];
}
- (void)setTextColor:(UIColor *)color {
    BCTimeNativeState *state=BCTimeState((UILabel *)self);
    if (state && !state.writing) state.color=color;
    %orig;
    if (state && !state.writing) [[BCTimeManager shared] scheduleRefresh];
}
- (void)setFrame:(CGRect)frame {
    UILabel *label=(UILabel *)self; BCTimeNativeState *state=BCTimeState(label);
    if (!state || state.writing || !BCTimeFrameValid(frame)) { %orig; return; }
    // 只记录系统原生值；不改写。几何与系统一致，UIKit 就不会把 time item 收进复用池。
    state.bounds=CGRectMake(0,0,frame.size.width,frame.size.height);
    state.center=CGPointMake(frame.origin.x+frame.size.width*0.5,
                             frame.origin.y+frame.size.height*0.5);
    %orig;
}
- (void)setBounds:(CGRect)bounds {
    UILabel *label=(UILabel *)self; BCTimeNativeState *state=BCTimeState(label);
    if (!state || state.writing || !BCTimeFrameValid(bounds)) { %orig; return; }
    state.bounds=bounds;
    %orig;
}
- (void)setCenter:(CGPoint)center {
    UILabel *label=(UILabel *)self; BCTimeNativeState *state=BCTimeState(label);
    if (!state || state.writing || !isfinite(center.x) || !isfinite(center.y)) { %orig; return; }
    state.center=center;
    %orig;
}
- (void)drawTextInRect:(CGRect)rect {
    // Draw on the same native UILabel. Never insert a replacement or sibling view.
    BCTimeLogVisibility((UILabel *)self,YES);
    if (BCTimeIsStyled((UILabel *)self) && BCTimeDrawOffsetRuns((UILabel *)self,rect)) return;
    %orig;
}
- (void)layoutSubviews {
    %orig;
    UILabel *label=(UILabel *)self;
    if (BCTimeIsStyled(label)) {
        BCTimeApplyGeometry(label,BCTimeState(label).center);
        BCTimeLogVisibility(label,NO);
    }
}
- (void)willMoveToWindow:(UIWindow *)newWindow {
    UILabel *label=(UILabel *)self; BCTimeNativeState *state=BCTimeState(label);
    // hook88 证据：CoverSheet 触发 SpringBoard 把 styled 时间视图收进复用池
    // （SBStatusBarReusePoolWindow，no-window 7 次）。原包 0x1BE70 在
    // updatedDisplayItemsWithData: 里重新装回，这里记录摘除并在下一 runloop 恢复。
    if (state && !state.writing && newWindow==nil && label.window!=nil && BCTimeIsStyled(label)) {
        NSArray *frames=[NSThread callStackSymbols];
        NSMutableString *stack=[NSMutableString stringWithCapacity:512];
        NSInteger count=MIN((NSInteger)frames.count,10);
        for (NSInteger i=2;i<count;i++) [stack appendFormat:@"\n%@", frames[i]];
        BCLogOnce(@"hook7.detach.stack", [NSString stringWithFormat:
            @"hook7 detach stack for %p:%@", (void *)label, stack]);
        // 原生几何未被改写时系统本不应摘除；若仍发生，下一 runloop 触发重绘。
        dispatch_async(dispatch_get_main_queue(),^{
            if (label.window==nil && BCTimeIsStyled(label)) {
                [label setNeedsDisplay];
                [[BCTimeManager shared] scheduleRefresh];
            }
        });
    }
    %orig;
}
- (void)didMoveToWindow { %orig; if (BCTimeState((UILabel *)self)) [[BCTimeManager shared] scheduleRefresh]; }
%end

// The reference adds icontype itself; our private tag is bound to native item views.
// No copied images, cross-parent movement or forced visibility.
%hook _UIStatusBarImageView
static NSInteger BCIIconType(id view) {
    BCAuxState *aux=objc_getAssociatedObject(view,&BCIndicatorStateKey);
    return aux ? aux.kind : -1;
}
- (void)setCenter:(CGPoint)center {
    BCAuxState *aux=objc_getAssociatedObject(self,&BCIndicatorStateKey);
    if (!aux || aux.writing) { %orig; return; }
    aux.systemCenter=center;
    UIView *view=(UIView *)self;
    if (BCBool(@"Time_Enable",YES) && BCBool(@"Time_showlcicon",NO) && BCIIconType(self)==2) {
        BOOL adaptive=BCBool(@"adaptiveX",NO);
        CGPoint p=adaptive ? BCAuxPoint(@"indicatoradppos",CGPointMake(0,20))
                           : BCAuxPoint(@"indicatorpoint",CGPointMake(70,20));
        // Original ARM64 trace 0x164C0: adaptive adds X only; Y is absolute.
        CGPoint target=CGPointMake(adaptive ? center.x+p.x : p.x,p.y);
        CGRect scale=BCTimeReadIconScale(BCDefaults());
        CGFloat factor=scale.size.width/100.0;
        CGRect bounds=aux.systemBounds;
        bounds.size.width*=scale.origin.x*factor;
        bounds.size.height*=scale.origin.y*factor;
        aux.writing++;
        @try {
            // 0x16004 enforces identity/aspect-fit; 0x164C0 sizes the native view.
            if (!CGAffineTransformIsIdentity(view.transform)) view.transform=CGAffineTransformIdentity;
            view.contentMode=UIViewContentModeScaleAspectFit;
            if (BCTimeFrameValid(bounds) && !CGRectEqualToRect(view.bounds,bounds)) view.bounds=bounds;
            %orig(target);
        } @finally { aux.writing--; }
        aux.applied=YES;
        BCLogOnce(@"hook7.Time_showlcicon.center", @"hook7 Time_showlcicon=1: icontype=2 setCenter branch reached");
        return;
    }
    if (aux.applied) {
        aux.writing++;
        @try { view.bounds=aux.systemBounds; view.transform=aux.systemTransform; }
        @finally { aux.writing--; }
        aux.applied=NO;
    }
    %orig;
}
- (void)setTransform:(CGAffineTransform)t {
    BCAuxState *aux=objc_getAssociatedObject(self,&BCIndicatorStateKey);
    if (!aux || aux.writing) { %orig; return; }
    aux.systemTransform=t;
    if (BCBool(@"Time_Enable",YES) && BCBool(@"Time_showlcicon",NO) && BCIIconType(self)==2) {
        BCLogOnce(@"hook7.Time_showlcicon.scale", @"hook7 Time_showlcicon=1: native bounds scaling, identity transform");
        %orig(CGAffineTransformIdentity);
        return;
    }
    %orig;
}
%end

// Minotaur is an optional third-party class. Retain system center for live restore.
%hook MIItemView
- (void)setCenter:(CGPoint)center {
    BCAuxState *aux=objc_getAssociatedObject(self,&BCMinotaurStateKey);
    if (aux.writing) { %orig; return; }
    if (!aux) {
        aux=[BCAuxState new];
        objc_setAssociatedObject(self,&BCMinotaurStateKey,aux,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!BCMinotaurViews) BCMinotaurViews=[NSHashTable weakObjectsHashTable];
        [BCMinotaurViews addObject:self];
    }
    aux.systemCenter=center;
    if (BCBool(@"Time_Enable",YES) && BCBool(@"minotaurpointon",NO) && !BCSystemUILocked()) {
        CGPoint target=BCAuxPoint(@"minotaurpoint",CGPointMake(40,40));
        aux.writing++;
        @try { %orig(target); } @finally { aux.writing--; }
        aux.applied=YES;
        BCLogOnce(@"hook7.minotaurpointon", @"hook7 minotaurpointon=1: MIItemView setCenter branch reached");
        return;
    }
    aux.applied=NO;
    %orig;
}
%end

#pragma mark - 应用清单生成（1:1 复刻 NiceBarX SpringBoard 侧 installed.txt）

/// 原包机制：SpringBoard 侧用 SBApplicationController 的
/// allApplicationsForIconModel: 枚举可见 App，逐个经 applicationProxyForIdentifier:
/// 拿 LSApplicationProxy，用 isHidden 过滤掉后台服务，写入 installed.txt；
/// 偏好面板读这份清单。isHidden 在 SpringBoard 进程才准确（偏好进程里恒为 YES，
/// 之前在偏好进程调用导致列表全空），所以清单必须在这里生成、写文件给面板读。
static NSString *const BCAppListPath = @"/var/mobile/Library/Preferences/com.research.barcraft.applist.plist";

static void BCGenerateAppList(void) {
    Class ctrlClass = NSClassFromString(@"SBApplicationController");
    if (ctrlClass == Nil) { BCLog("applist: no SBApplicationController"); return; }
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (![ctrlClass respondsToSelector:sharedSel]) { BCLog("applist: no sharedInstance"); return; }
    id controller = ((id (*)(id, SEL))objc_msgSend)(ctrlClass, sharedSel);

    // 原包用 SBApplicationController 的 allApplications 拿全部应用，
    // 再逐个用 LSApplicationProxy.isHidden 过滤（SpringBoard 进程里这个信号才准）。
    SEL plainSel = NSSelectorFromString(@"allApplications");
    NSArray *apps = nil;
    if ([controller respondsToSelector:plainSel]) {
        @try { apps = ((id (*)(id, SEL))objc_msgSend)(controller, plainSel); }
        @catch (NSException *e) { apps = nil; }
    }
    if (![apps isKindOfClass:NSArray.class]) { BCLog("applist: no allApplications"); return; }

    // applicationProxyForIdentifier: 是 LSApplicationProxy 的类方法，
    // 不是 LSApplicationWorkspace 的实例方法。旧代码的过滤从未执行。
    id workspace = NSClassFromString(@"LSApplicationProxy");
    NSMutableSet *visibleIDs = nil;
    @try {
        Class iconClass = NSClassFromString(@"SBIconController");
        id iconController = nil;
        if ([iconClass respondsToSelector:sharedSel])
            iconController = ((id (*)(id, SEL))objc_msgSend)(iconClass, sharedSel);
        SEL modelSel = NSSelectorFromString(@"model");
        id model = [iconController respondsToSelector:modelSel]
            ? ((id (*)(id, SEL))objc_msgSend)(iconController, modelSel) : nil;
        SEL visibleSel = NSSelectorFromString(@"visibleIconIdentifiers");
        id identifiers = [model respondsToSelector:visibleSel]
            ? ((id (*)(id, SEL))objc_msgSend)(model, visibleSel) : nil;
        if ([identifiers respondsToSelector:@selector(count)] && [identifiers count] > 0) {
            visibleIDs = [NSMutableSet set];
            for (id identifier in identifiers)
                if ([identifier isKindOfClass:NSString.class]) [visibleIDs addObject:identifier];
        }
        BCLog([[NSString stringWithFormat:@"applist: iconModel=%@ visibleIDs=%lu proxyClass=%@",
            model ? NSStringFromClass([model class]) : @"nil",
            (unsigned long)visibleIDs.count, workspace ? NSStringFromClass(workspace) : @"nil"] UTF8String]);
    } @catch (NSException *e) {
        BCLog([[NSString stringWithFormat:@"applist: icon model exception %@", e.reason] UTF8String]);
    }
    SEL proxySel = NSSelectorFromString(@"applicationProxyForIdentifier:");
    SEL hiddenSel = NSSelectorFromString(@"isHidden");
    SEL bundleSel = NSSelectorFromString(@"bundleIdentifier");

    NSMutableArray *bundleIDs = [NSMutableArray arrayWithCapacity:apps.count];
    for (id app in apps) {
        NSString *bundleID = nil;
        @try {
            if ([app respondsToSelector:bundleSel])
                bundleID = ((id (*)(id, SEL))objc_msgSend)(app, bundleSel);
        } @catch (NSException *e) { continue; }
        if (bundleID.length == 0) continue;
        if (visibleIDs != nil && ![visibleIDs containsObject:bundleID]) continue;

        // 原包：经 applicationProxyForIdentifier: 拿 proxy 再判 isHidden
        BOOL hidden = NO;
        if (workspace != nil && [workspace respondsToSelector:proxySel]) {
            @try {
                id proxy = ((id (*)(id, SEL, id))objc_msgSend)(workspace, proxySel, bundleID);
                if (proxy != nil && [proxy respondsToSelector:hiddenSel])
                    hidden = ((BOOL (*)(id, SEL))objc_msgSend)(proxy, hiddenSel);
            } @catch (NSException *e) { hidden = NO; }
        }
        if (hidden) continue;
        [bundleIDs addObject:bundleID];
    }

    // 保护：过滤后列表异常小说明 isHidden 判错了（像偏好进程那样），不写文件，
    // 让偏好面板退回图标过滤，避免整个列表空掉。
    if (bundleIDs.count == 0) {
        BCLog("applist: zero visible apps, preserving previous list");
        return;
    }
    NSArray *sorted = [bundleIDs sortedArrayUsingSelector:@selector(compare:)];
    BOOL ok = [sorted writeToFile:BCAppListPath atomically:YES];
    BCLog([[NSString stringWithFormat:@"applist: write=%d source=%lu visible=%lu iconFilter=%d",
        ok, (unsigned long)apps.count, (unsigned long)sorted.count, visibleIDs != nil] UTF8String]);
}

static void BCGenerateAppListDelayed(void) {
    // SpringBoard 启动后等 2 秒再枚举，避免 early launch 时应用还没加载完
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BCGenerateAppList();
    });
}

#pragma mark - 充电小窗提示（1:1 移植 BarXSBoard.dylib 实测逻辑）

/// 逆向 BarXSBoard.dylib 确认的真实实现（不是等价替代）：
///   hook 注册点 0x589b0: objc_getClass("SBUIController") + ACPowerChanged -> 新 IMP 0x5c410
///   开关 key = "acconnectedtoast"（ivar _acconnectedtoast；POWER_CONNECTED_TOAST 只是本地化 label）
///   判断用 [self isOnAC] + [self batteryCapacityAsPercentage]（self 就是 SBUIController）
///   文案 localizedStringForKey "CHARGING"/"LEFT_CAPACITY" -> stringWithFormat "%d%% %@"
///   弹窗 showLPMviewWithTitle:message:delay:，delay = 2.0
/// 原包弹窗由它自己 bundle 内的混淆类 UCS52UvIiHfgXszSxPubzEFZD 实现（LPMToastContentView），
/// 外部 tweak 无法引用该类方法，故视图用等价自绘；触发/数据源/文案/delay 全部按原包。
@interface BCPowerToastWindow : UIWindow
@end

@implementation BCPowerToastWindow
// Toast 只覆盖一小块区域，其余位置让触摸穿透到下面的界面
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return (hit == self || hit == self.rootViewController.view) ? nil : hit;
}
@end

static BCPowerToastWindow *BCPowerToastSharedWindow = nil;
static NSInteger BCPowerToastHideToken = 0;

static void BCPowerToastHide(void) {
    if (BCPowerToastSharedWindow == nil) return;
    UIView *card = [BCPowerToastSharedWindow viewWithTag:7788];
    NSInteger hideToken = BCPowerToastHideToken;
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        card.center = CGPointMake(card.center.x, -CGRectGetHeight(card.bounds));
    } completion:^(BOOL finished) {
        if (hideToken == BCPowerToastHideToken && [BCPowerToastSharedWindow viewWithTag:7788] == card)
            [BCPowerToastSharedWindow setHidden:YES];
    }];
}

/// 构建并显示 Toast。title/message 与本地化一致：充电中 / "80% 剩余电量"。
static void BCPowerToastShow(NSString *title, NSString *message, NSInteger percentage) {
    if (BCPowerToastSharedWindow == nil) {
        BCPowerToastSharedWindow = [[BCPowerToastWindow alloc]
            initWithFrame:[UIScreen mainScreen].bounds];
        if (@available(iOS 13.0, *)) {
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if ([scene isKindOfClass:UIWindowScene.class] &&
                    scene.activationState == UISceneActivationStateForegroundActive) {
                    BCPowerToastSharedWindow.windowScene = (UIWindowScene *)scene;
                    break;
                }
            }
        }
        BCPowerToastSharedWindow.windowLevel = UIWindowLevelAlert + 100.0;
        BCPowerToastSharedWindow.backgroundColor = UIColor.clearColor;
        UIViewController *root = [[UIViewController alloc] init];
        root.view.backgroundColor = UIColor.clearColor;
        BCPowerToastSharedWindow.rootViewController = root;
    }
    UIView *root = BCPowerToastSharedWindow.rootViewController.view;

    // 清掉旧卡片
    UIView *old = [root viewWithTag:7788];
    if (old != nil) [old removeFromSuperview];

    // 原包 0x25ba50 effectview 用系统 materialView，不写死深色；
    // 这里改用系统动态背景色（浅色白/深色黑），跟随 traitCollection。
    UIView *card = [[UIView alloc] init];
    card.tag = 7788;
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 25.0;
    card.layer.masksToBounds = YES;
    card.alpha = 1.0;
    card.transform = CGAffineTransformIdentity;

    // 原包 headview：当前设备的 batteryWidgetGlyph，而非电池 SF Symbol。
    UIImageView *iconView = [[UIImageView alloc] initWithFrame:CGRectMake(10, 10, 35, 30)];
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    // 原包 0x25b6cc/0x25b6e8：headview tintColor = [UIColor labelColor]
    iconView.tintColor = [UIColor labelColor];
    @try {
        Class deviceClass = NSClassFromString(@"BCBatteryDeviceController");
        SEL shared = NSSelectorFromString(@"_sharedPowerSourceController");
        id deviceController = [deviceClass respondsToSelector:shared]
            ? ((id (*)(id, SEL))objc_msgSend)(deviceClass, shared) : nil;
        SEL devicesSel = NSSelectorFromString(@"connectedDevices");
        id devices = [deviceController respondsToSelector:devicesSel]
            ? ((id (*)(id, SEL))objc_msgSend)(deviceController, devicesSel) : nil;
        id device = [devices respondsToSelector:@selector(count)] && [devices count] > 0
            ? [devices objectAtIndex:0] : nil;
        SEL glyphSel = NSSelectorFromString(@"batteryWidgetGlyph");
        id glyph = [device respondsToSelector:glyphSel]
            ? ((id (*)(id, SEL))objc_msgSend)(device, glyphSel) : nil;
        if ([glyph isKindOfClass:UIImage.class]) iconView.image = glyph;
    } @catch (NSException *e) {
        BCLog([[NSString stringWithFormat:@"power: device glyph exception %@", e.reason] UTF8String]);
    }
    if (iconView.image == nil) iconView.image = [UIImage systemImageNamed:@"iphone"];
    [card addSubview:iconView];

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    // 原包 LPMCenterView 0x259c54：titlelabel 用系统默认动态 labelColor
    titleLabel.textColor = [UIColor labelColor];
    [card addSubview:titleLabel];

    UILabel *msgLabel = [[UILabel alloc] init];
    msgLabel.text = message;
    msgLabel.font = [UIFont systemFontOfSize:12.0];
    // 原包 LPMCenterView 0x259d6c/0x259d88：percentlabel = [UIColor secondaryLabelColor]
    msgLabel.textColor = [UIColor secondaryLabelColor];
    [card addSubview:msgLabel];

    CGSize ts = [titleLabel sizeThatFits:CGSizeMake(260, 20)];
    CGSize ms = [msgLabel sizeThatFits:CGSizeMake(260, 20)];
    CGFloat textW = ceil(MAX(ts.width, ms.width));
    // 原包 0x259678：max(titleWidth,messageWidth) + 101 + 10 + 20。
    CGFloat cardW = MIN(textW + 131.0, root.bounds.size.width - 24.0);
    card.frame = CGRectMake((root.bounds.size.width - cardW) / 2.0, 44.0, cardW, 50.0);
    titleLabel.frame = CGRectMake(45, 10, cardW - 131, 15);
    msgLabel.frame = CGRectMake(45, 25, cardW - 131, 15);

    // 原包 batteryview：_UIBatteryView initWithSizeCategory:1，36x15 pt。
    CGFloat fraction = MAX(0.0, MIN(1.0, percentage / 100.0));
    UIView *batteryView = nil;
    @try {
        Class batteryClass = NSClassFromString(@"_UIBatteryView");
        SEL initSel = NSSelectorFromString(@"initWithSizeCategory:");
        if ([batteryClass instancesRespondToSelector:initSel]) {
            id allocated = [batteryClass alloc];
            batteryView = ((id (*)(id, SEL, NSInteger))objc_msgSend)(allocated, initSel, 1);
        }
        SEL chargeSel = NSSelectorFromString(@"setChargePercent:");
        if (![batteryView respondsToSelector:chargeSel]) batteryView = nil;
        if (batteryView != nil) {
            ((void (*)(id, SEL, double))objc_msgSend)(batteryView, chargeSel, fraction);
            SEL chargingSel = NSSelectorFromString(@"setChargingState:");
            if ([batteryView respondsToSelector:chargingSel])
                ((void (*)(id, SEL, NSInteger))objc_msgSend)(batteryView, chargingSel, 1);
            SEL inlineSel = NSSelectorFromString(@"setShowsInlineChargingIndicator:");
            if ([batteryView respondsToSelector:inlineSel])
                ((void (*)(id, SEL, BOOL))objc_msgSend)(batteryView, inlineSel, NO);
        }
    } @catch (NSException *e) {
        batteryView = nil;
        BCLog([[NSString stringWithFormat:@"power: native battery exception %@", e.reason] UTF8String]);
    }
    if (batteryView == nil) {
        // 仅当系统移除私有类时，按同一比例绘制，不退回固定满格图标。
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(36, 15)];
        UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            [[UIColor colorWithWhite:0.55 alpha:1] setStroke];
            UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.75, 0.75, 32, 13.5) cornerRadius:4];
            outline.lineWidth = 1.5; [outline stroke];
            [[UIColor colorWithRed:0 green:0.8 blue:0.3 alpha:1] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2.5, 2.5, 28.5 * fraction, 10) cornerRadius:2] fill];
            [[UIColor colorWithWhite:0.55 alpha:1] setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(34, 5, 2, 5) cornerRadius:1] fill];
        }];
        batteryView = [[UIImageView alloc] initWithImage:image];
    }
    batteryView.frame = CGRectMake(cardW - 56, 17.5, 36, 15);
    [card addSubview:batteryView];
    BCLog([[NSString stringWithFormat:@"power: visual card=%.1fx50 glyph=%d battery=%@ fraction=%.3f",
        cardW, iconView.image != nil, NSStringFromClass(batteryView.class), fraction] UTF8String]);
    [root addSubview:card];
    long toastStyle = 0;
    if (@available(iOS 13.0, *)) toastStyle = (long)BCPowerToastSharedWindow.traitCollection.userInterfaceStyle;
    BCLog([[NSString stringWithFormat:@"power: toast style=%ld (0=light, 2=dark)", toastStyle] UTF8String]);

    [BCPowerToastSharedWindow setHidden:NO];
    BCLog([[NSString stringWithFormat:@"power: show window hidden=%d bounds=%@ scene=%@ card=%@",
        BCPowerToastSharedWindow.hidden, NSStringFromCGRect(BCPowerToastSharedWindow.bounds),
        BCPowerToastSharedWindow.windowScene, NSStringFromCGRect(card.frame)] UTF8String]);
    // 真机截图校准：目标在导航按钮一行。恢复原先顶部44pt的50pt胶囊，中心69pt。
    // 原包45pt中心基于其宿主坐标；独立全屏window不可直接套用该局部坐标。
    card.center = CGPointMake(CGRectGetMidX(root.bounds), -CGRectGetHeight(card.bounds));
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        card.center = CGPointMake(CGRectGetMidX(root.bounds), 69.0);
    } completion:nil];
    // token 保证只隐藏最新一次弹出的卡片，避免快速插拔时旧定时器误关新窗
    NSInteger token = ++BCPowerToastHideToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (token == BCPowerToastHideToken) BCPowerToastHide();
    });
}

/// 1:1 对齐原包 0x5c410：在 ACPowerChanged 的 self（SBUIController 单例）上
/// 调 isOnAC / batteryCapacityAsPercentage。原包反汇编里 isOnAC 的接收者就是
/// hook 函数的 self（x22 = x0），不是 UIApplication，这是之前不弹的关键原因。
/// 用 runtime 查方法，不依赖私有头文件。
static id BCSBUIController(void) {
    Class cls = NSClassFromString(@"SBUIController");
    if (cls == nil) return nil;
    SEL shared = NSSelectorFromString(@"sharedInstance");
    if (![cls respondsToSelector:shared]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, shared);
}

static BOOL BCPowerToastIsCharging(id controller, NSInteger *pctOut) {
    BOOL on = NO;
    NSInteger pct = -1;

    if (controller != nil) {
        SEL onAC = NSSelectorFromString(@"isOnAC");
        if ([controller respondsToSelector:onAC]) {
            on = ((BOOL (*)(id, SEL))objc_msgSend)(controller, onAC);
        }
        SEL cap = NSSelectorFromString(@"batteryCapacityAsPercentage");
        if ([controller respondsToSelector:cap]) {
            pct = ((NSInteger (*)(id, SEL))objc_msgSend)(controller, cap);
        }
    }

    // 兜底：SBUIController 取不到时退回 UIApplication / UIDevice
    if (pct < 0 || !on) {
        UIApplication *app = UIApplication.sharedApplication;
        SEL onAC = NSSelectorFromString(@"isOnAC");
        if (controller == nil && [app respondsToSelector:onAC]) {
            on = ((BOOL (*)(id, SEL))objc_msgSend)(app, onAC);
        }
        SEL cap = NSSelectorFromString(@"batteryCapacityAsPercentage");
        if (pct < 0 && [app respondsToSelector:cap]) {
            pct = ((NSInteger (*)(id, SEL))objc_msgSend)(app, cap);
        }
    }

    if (pctOut != NULL) *pctOut = pct;
    return on;
}

/// 真正弹窗：1:1 对齐原包——读 acconnectedtoast，本地化 CHARGING/LEFT_CAPACITY，
/// stringWithFormat "%d%% %@"，delay 2.0。
static NSString *BCPowerLocalized(NSString *key) {
    // 先查 NiceBarX 原包 bundle（真机上存在），取原包原文案；没有就用内置中文
    NSBundle *nb = [NSBundle bundleWithPath:@"/Library/PreferenceBundles/NiceBarX.bundle"];
    if (nb != nil) {
        NSString *s = [nb localizedStringForKey:key value:nil table:nil];
        if (s.length > 0 && ![s isEqualToString:key]) return s;
    }
    NSBundle *cb = [NSBundle bundleWithPath:@"/Library/PreferenceBundles/BarCraftPreference.bundle"];
    if (cb != nil) {
        NSString *s = [cb localizedStringForKey:key value:nil table:nil];
        if (s.length > 0 && ![s isEqualToString:key]) return s;
    }
    if ([key isEqualToString:@"CHARGING"]) return @"充电中";
    if ([key isEqualToString:@"LEFT_CAPACITY"]) return @"剩余电量";
    return key;
}

static void BCPowerToastFire(id controller) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ BCPowerToastFire(controller); });
        return;
    }
    BOOL enabled = BCBool(@"acconnectedtoast", NO);
    NSInteger pct = -1;
    BOOL charging = BCPowerToastIsCharging(controller, &pct);
    BCLog([[NSString stringWithFormat:@"power: enabled=%d controller=%@ charging=%d percent=%ld main=%d",
        enabled, controller ? NSStringFromClass([controller class]) : @"nil",
        charging, (long)pct, [NSThread isMainThread]] UTF8String]);
    if (!enabled || !charging) return;
    if (pct < 0) pct = 100;
    NSString *chargingText = BCPowerLocalized(@"CHARGING");
    NSString *leftText = BCPowerLocalized(@"LEFT_CAPACITY");
    NSString *msg = [NSString stringWithFormat:@"%d%% %@", (int)pct, leftText];

    BCPowerToastShow(chargingText, msg, pct);
}

/// 原包触发点：%hook SBUIController - (void)ACPowerChanged。
/// 每次电源变化都会调用，原包在 %orig 之后无条件走 0x5c410 的判断逻辑。
/// 加 1 秒去重，避免 ACPowerChanged 在插电瞬间连续触发弹多个窗。
static NSTimeInterval BCPowerToastLastFireTime = 0;

static void BCPowerToastOnACChanged(id self) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - BCPowerToastLastFireTime < 1.0) return;
        BCPowerToastLastFireTime = now;
        BCLog("power: ACPowerChanged received");
        BCPowerToastFire(self);
    });
}

/// 保留偏好变化补弹：开关打开时若正在充电，立即弹一次（原包重载偏好后首次插电也会弹）。
static void BCPowerToastInit(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:@"com.research.barcraft.prefs.changed"
        object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *n) {
            NSInteger p = -1;
            BOOL charging = BCPowerToastIsCharging(BCSBUIController(), &p);
            if (charging && BCBool(@"acconnectedtoast", NO)) BCPowerToastFire(BCSBUIController());
        }];
}

#pragma mark - 充电小窗触发 hook（1:1 对齐原包 0x589b0 / 0x5c410）

// 原包在这台类的 ACPowerChanged 上 hook，self 就是 SBUIController 单例。
%hook SBUIController
- (void)ACPowerChanged {
    %orig;
    // 原包在 %orig 之后走 0x5c410：读 acconnectedtoast + isOnAC 判断。
    if (!BCBool(@"acconnectedtoast", NO)) return;
    BCPowerToastOnACChanged(self);
}
%end

#pragma mark - 清理后台 URL scheme（原包 system://cleanprocess）

// 原包 0x12b8c4 通过 system://cleanprocess 触发 delaycleanapps:。
// SpringBoard 里 URL 由 UIApplication 的 openURL 分发，这里拦截并消费清理 URL。
%hook UIApplication
- (BOOL)openURL:(NSURL *)url {
    if (BCCleanerHandleURL(url)) return YES;
    return %orig;
}
- (BOOL)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^)(BOOL))completion {
    if (BCCleanerHandleURL(url)) {
        if (completion) completion(YES);
        return YES;
    }
    return %orig;
}
%end

#pragma mark - 偏好变化通知

static void BCPrefsChangedCallback(CFNotificationCenterRef center, void *observer,
                                   CFStringRef name, const void *object,
                                   CFDictionaryRef userInfo) {
    // 多个 Darwin 事件在同一轮只读一次最新配置，保留拖动的最后值。
    static BOOL pending = NO;
    @synchronized (BCDefaults()) {
        if (pending) return;
        pending = YES;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @synchronized (BCDefaults()) { pending = NO; }
        [BCDefaults() synchronize];
        BCTimeLogEffectiveSettings();
        BCLog([[NSString stringWithFormat:@"native time prefs: enabled=%d adaptive=%d timeframe=%@ iconPolicy=UIKit", BCBool(@"Time_Enable",YES), BCBool(@"adaptiveX",NO), NSStringFromCGRect(BCTimeReadFrame(BCDefaults()))] UTF8String]);
        // 拖动只重绘自定义模块，不对每个事件执行全量原生数据刷新。
        [[BCTimeManager shared] refreshNativeStatusBars];
        [[BCTimeManager shared] scheduleRefresh];
    });
}

static void BCRegisterPrefsObserver(void) {
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(center, NULL, BCPrefsChangedCallback,
        CFSTR("com.research.barcraft.prefs.changed"), NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}

%ctor {
    BCLog("hook build: 1.7.13 native manual geometry visibility candidate; no replacement view; iconPolicy=UIKit; dylib loaded");
    BCRegisterPrefsObserver();
    // 启动定时管理器：_UIStatusBar 出现后会注册进来，由定时器统一刷新时间
    (void)[BCTimeManager shared];
    BCLog("BCTimeManager started");
    BCTimeLogEffectiveSettings();
    // Preferences 进程仅运行时间管理；后台清理/应用枚举保持 SpringBoard 专属。
    if (![[NSProcessInfo processInfo].processName isEqualToString:@"SpringBoard"]) return;
    // 充电小窗提示：hook SBUIController ACPowerChanged 触发；这里只注册偏好补弹
    BCPowerToastInit();
    BCLog("power toast observer started");
    // 复刻原包：SpringBoard 侧生成可见应用清单给偏好面板读
    BCGenerateAppListDelayed();
    BCLog("applist generation scheduled");
    // 清理后台应用：按钮 / 下拉 / 屏幕锁定后 触发（按 cleanrecentlyappinway 多选）
    BCCleanerInstall();
    BCLog("cleaner installed");
}

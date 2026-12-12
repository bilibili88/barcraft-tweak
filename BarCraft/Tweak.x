// ============================================================================
// BarCraft - 时间显示真实 Hook
//
// 机制对齐 NiceBarX（BarXSBoard.dylib）：
//   - 注入 SpringBoard，hook _UIStatusBarTimeItem
//   - createView 换成我们自己的 label，updateView: 写格式化时间
//   - NSTimer 对齐原包：开启创建 1s 秒刷，关闭 invalidate + nil
//   - 所有参数从偏好 suite com.research.barcraft.prefs 读取
//
// 全部用 runtime 查类 / 查方法，不依赖任何私有头文件，零第三方依赖。
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <math.h>
#import <objc/runtime.h>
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

#pragma mark - 时间代码解析

/// 把 HH:mm / yyyy / EEEE 这类日期模板转成当前时间字符串。
/// 用 NSDateFormatter 的 setDateFormat: 直接支持 unicode 日期格式，
/// 和 NiceBarX 的 timecode 机制一致。
static NSString *BCFormatTemplate(NSString *tpl) {
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    // 自定语言显示：默认 zh_CN，开启后跟随系统当前语言
    BOOL customLocale = BCBool(@"timeCustomLocale", NO);
    fmt.locale = customLocale ? [NSLocale currentLocale]
                              : [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    NSString *format = tpl ?: @"HH:mm";
    // 原包 CCM / CCD 为自定义农历 token（0x3082d8 / 0x3082f8），不能交给 ICU 解释。
    BOOL hasLunarTokens = [format containsString:@"CCM"] || [format containsString:@"CCD"];
    if (hasLunarTokens) {
        NSCalendar *calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierChinese];
        NSDateComponents *parts = [calendar components:(NSCalendarUnitMonth | NSCalendarUnitDay)
                                              fromDate:[NSDate date]];
        NSArray *monthNames = @[@"正月", @"二月", @"三月", @"四月", @"五月", @"六月",
                                @"七月", @"八月", @"九月", @"十月", @"冬月", @"腊月"];
        NSArray *digits = @[@"一", @"二", @"三", @"四", @"五", @"六", @"七", @"八", @"九", @"十"];
        NSInteger day = MAX(1, MIN(30, parts.day));
        NSString *dayName = day <= 10 ? [@"初" stringByAppendingString:digits[day - 1]]
            : day < 20 ? [@"十" stringByAppendingString:digits[day - 11]]
            : day == 20 ? @"二十"
            : day < 30 ? [@"廿" stringByAppendingString:digits[day - 21]] : @"三十";
        NSString *monthName = monthNames[MAX(0, MIN(11, parts.month - 1))];
        if (parts.isLeapMonth) monthName = [@"闰" stringByAppendingString:monthName];
        format = [format stringByReplacingOccurrencesOfString:@"CCMCCD"
                                                   withString:[NSString stringWithFormat:@"'%@%@'", monthName, dayName]];
        format = [format stringByReplacingOccurrencesOfString:@"CCM"
                                                   withString:[NSString stringWithFormat:@"'%@'", monthName]];
        format = [format stringByReplacingOccurrencesOfString:@"CCD"
                                                   withString:[NSString stringWithFormat:@"'%@'", dayName]];
    }
    [fmt setDateFormat:format];
    NSMutableString *out = [NSMutableString stringWithString:[fmt stringFromDate:[NSDate date]] ?: @""];

    // 显示星期几：在时间后追加 EEEE
    if (BCBool(@"timeCustomWeekday", NO)) {
        NSDateFormatter *wd = [[NSDateFormatter alloc] init];
        wd.locale = fmt.locale;
        [wd setDateFormat:@"EEEE"];
        [out appendFormat:@" %@", [wd stringFromDate:[NSDate date]] ?: @""];
    }

    // 农历显示类型：1=月日 2=天干地支年+月日
    NSInteger lunar = BCInt(@"timeLunarType", 0);
    if (lunar > 0) {
        NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierChinese];
        NSDateComponents *c = [cal components:(NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitYear)
                                     fromDate:[NSDate date]];
        static NSArray *months = nil;
        static NSArray *stems = nil;
        static NSArray *branches = nil;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            months = @[@"正",@"二",@"三",@"四",@"五",@"六",@"七",@"八",@"九",@"十",@"冬",@"腊"];
            stems = @[@"甲",@"乙",@"丙",@"丁",@"戊",@"己",@"庚",@"辛",@"壬",@"癸"];
            branches = @[@"子",@"丑",@"寅",@"卯",@"辰",@"巳",@"午",@"未",@"申",@"酉",@"戌",@"亥"];
        });
        NSInteger mi = MAX(0, c.month - 1);
        if (mi >= 12) mi = 11;
        NSString *md = [NSString stringWithFormat:@"%@月%ld", months[(NSUInteger)mi], (long)c.day];
        if (lunar == 2) {
            NSInteger yi = (c.year - 1) % 10; if (yi < 0) yi += 10;
            NSInteger zi = (c.year - 1) % 12; if (zi < 0) zi += 12;
            [out appendFormat:@" %@%@年%@", stems[(NSUInteger)yi], branches[(NSUInteger)zi], md];
        } else {
            [out appendFormat:@" %@", md];
        }
    }
    return out;
}

/// 解析代码串里的一个模块：(text=HH:mm,size=19,weight=7,color=#FFFFFF)
/// 返回属性字典；text 保留原模板，格式化在绘制时做。
static NSDictionary *BCParseModule(NSString *body) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *part in [body componentsSeparatedByString:@","]) {
        NSArray *kv = [part componentsSeparatedByString:@"="];
        if (kv.count != 2) continue;
        NSString *k = [kv[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        // text= 后的空格属于格式内容，例如 (text=  E,...) 中星期前的间隔。
        NSString *v = [k isEqualToString:@"text"] ? kv[1]
            : [kv[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (k.length && v.length) d[k] = v;
    }
    return d;
}

static NSArray<NSDictionary *> *BCParseCode(NSString *code) {
    NSMutableArray *out = [NSMutableArray array];
    NSInteger i = 0;
    while (i < (NSInteger)code.length) {
        NSRange open = [code rangeOfString:@"(" options:0 range:NSMakeRange(i, code.length - i)];
        if (open.location == NSNotFound) break;
        NSRange close = [code rangeOfString:@")" options:0
                                     range:NSMakeRange(open.location + 1, code.length - open.location - 1)];
        if (close.location == NSNotFound) break;
        // 原包字符串 /n (CFString 0x303ab8) 表示换行，不能只取括号而丢掉它。
        NSString *separator = [code substringWithRange:NSMakeRange(i, open.location - i)];
        separator = [separator stringByReplacingOccurrencesOfString:@"/n" withString:@"\n"];
        for (NSUInteger j = 0; j < separator.length; j++) {
            if ([separator characterAtIndex:j] == '\n') [out addObject:@{@"bcLineBreak": @YES}];
        }
        NSString *body = [code substringWithRange:NSMakeRange(open.location + 1,
                                                              close.location - open.location - 1)];
        [out addObject:BCParseModule(body)];
        i = close.location + 1;
    }
    if (out.count == 0) [out addObject:BCParseModule(code)];
    return out;
}

#pragma mark - 时间代码格式化

/// 按代码模块拼出带样式的文本（全局函数，定时器和 hook 共用）
static NSAttributedString *BCStyledTextFromCode(NSString *code, UIColor *systemTextColor) {
    NSArray *modules = BCParseCode(code);
    CGFloat lineSpacing = BCDouble(@"timeLineSpacing", 6.0);
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
    for (NSDictionary *m in modules) {
        if ([m[@"bcLineBreak"] boolValue]) {
            [result appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n"]];
            continue;
        }
        NSString *tpl = m[@"text"] ?: @"HH:mm";
        NSString *text = BCFormatTemplate(tpl);
        CGFloat size = [m[@"size"] doubleValue];
        // 系统状态栏时间约 14-15pt。默认给 14，避免安装后时间比原生明显变大。
        if (size <= 0.0) size = 14.0;
        NSInteger weight = [m[@"weight"] integerValue];
        if (weight <= 0) weight = 7;
        // 原包 _UIStatusBarStringView.setTextColor: 透传系统颜色（0x194ac -> 0x1962c）。
        // 富文本显式写入当前 view 的 systemTextColor，防止 attributedText 默认绘成黑色。
        UIColor *color = m[@"color"] ? BCColorFromHex(m[@"color"], systemTextColor)
                                     : systemTextColor;
        NSInteger fontStyle = BCInt(@"timeFontStyle", 0);
        UIFont *font = nil;
        if (fontStyle == 1) {
            font = [UIFont monospacedDigitSystemFontOfSize:size
                                                    weight:((CGFloat)weight) / 7.0 * 0.6 + 0.2];
        } else if (fontStyle == 2) {
            font = [UIFont boldSystemFontOfSize:size];
        } else {
            font = [UIFont systemFontOfSize:size
                                     weight:((CGFloat)weight) / 7.0 * 0.6 + 0.2];
        }
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        ps.lineSpacing = lineSpacing;
        NSInteger alignment = BCInt(@"timeTextAlignment", 1);
        ps.alignment = alignment == 0 ? NSTextAlignmentLeft
                     : alignment == 2 ? NSTextAlignmentRight : NSTextAlignmentCenter;
        NSMutableDictionary *attributes = [@{NSFontAttributeName: font,
                                              NSParagraphStyleAttributeName: ps} mutableCopy];
        if (color != nil) attributes[NSForegroundColorAttributeName] = color;
        if (m[@"offsety"] != nil) attributes[NSBaselineOffsetAttributeName] = @([m[@"offsety"] doubleValue]);
        [result appendAttributedString:[[NSAttributedString alloc] initWithString:text
                                                                     attributes:attributes]];
    }
    return result;
}

#pragma mark - 前向声明

static void BCRegisterStatusBar(id sb);
static void BCRegisterPrefsObserver(void);
static void BCObserveTimeView(id view);
static BOOL BCApplyOriginalTimeCenter(UILabel *view, CGPoint *center);
static BOOL BCDrawTimeText(UILabel *view, CGRect rect);
static void BCBindTimeItem(id item, id statusBar);
static NSHashTable *BCLiveTimeViews;
static char BCTimeViewKey;
static char BCTimeOwnerKey;
static char BCTimeAttributedKey;
static __thread BOOL BCTimeWriting;

/// hook 段会用到 BCTimeManager，所以完整的 @interface 必须放在 hook 之前，
/// 否则 clang 报 unknown receiver。实现写在文件后半段。
@interface BCTimeManager : NSObject
@property (nonatomic, strong) NSTimer *timer;
+ (instancetype)shared;
- (void)registerStatusBar:(id)statusBar;
- (void)refreshAll;
- (void)refreshNativeStatusBars;
- (void)startTimer;
- (void)refreshTimeTextBySecond:(NSTimer *)timer;
- (void)refreshBarsTextOnly:(BOOL)textOnly;
- (NSArray *)timeLabelsInStatusBar:(id)statusBar;
- (BOOL)isTimeItem:(id)item;
- (id)existingItemInStatusBar:(id)statusBar className:(NSString *)className;
- (void)applyTextOnlyToBar:(id)statusBar text:(NSAttributedString *)styled;
@end

#pragma mark - Hook: 状态栏

/// 对齐 NiceBarX(BarXSBoard.dylib) 的真实 hook 链：
///   - updatedDisplayItemsWithData:  系统每次刷新状态栏数据的入口
///   - applyUpdate:toDisplayItem:    把更新应用到单个 display item
///   - canEnableDisplayItem:fromData: 控制 item 启用（系统图标开关）
///   - layoutSubviews                视图布局完成后兜底注册
/// 状态栏下拉手势的起点（用于判定向下位移）。
static CGPoint BCStatusBarTouchBegin = {0, 0};

%hook _UIStatusBar

- (void)layoutSubviews {
    %orig;
    BCRegisterStatusBar(self);
    if (!BCBool(@"timeCustomStyle", YES)) return;
    // 布局后立刻刷新一次：系统会在布局时重建时间 label，晚于数据更新回调。
    [[BCTimeManager shared] refreshAll];
}

/// 系统每次推送新的状态栏数据时调用。这里在 %orig 之后覆盖时间 item，
/// 保证我们的文本不会被系统的更新冲掉。
- (void)updatedDisplayItemsWithData:(id)data {
    %orig;
    static NSInteger nativeUpdateLogCount = 0;
    BOOL customEnabled = BCBool(@"timeCustomStyle", YES);
    if (nativeUpdateLogCount < 80) {
        nativeUpdateLogCount++;
        BCLog(customEnabled ? "native display update: custom=1" : "native display update: custom=0");
    }
    if (!customEnabled) return;
    BCRegisterStatusBar(self);
    [[BCTimeManager shared] refreshAll];
}

// 不拦截 applyUpdate:toDisplayItem:。
// 原包时间入口是 _UIStatusBarTimeItem.updatedDisplayItemsWithData:
// (0x1be70)，0x1bebc-0x1bed0 先调用原方法，再判断 Time_Enable。
// 不能在状态栏上跳过系统写入，否则关闭自定义后也可能残留旧文本。

/// 状态栏下拉手势 -> 清理后台应用（原包 1.5.9 起沿用状态栏触摸判定；
/// 1.6.3 起改由 BCCleaner 统一处理触发方式）。
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        BCStatusBarTouchBegin = [t locationInView:self];
        break;
    }
    %orig;
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    %orig;
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        // 起点在状态栏内、向下位移超过 24pt -> 视为下拉
        if (BCStatusBarTouchBegin.y >= 0.0 && (p.y - BCStatusBarTouchBegin.y) > 24.0) {
            BCCleanerHandleStatusBarPullDown();
            break;
        }
    }
}

%end

// 原包注册：0xedf0-0xee90。只保留有二进制依据的几何/绘制入口。
%hook _UIStatusBarStringView
- (void)setCenter:(CGPoint)center {
    if (BCApplyOriginalTimeCenter((UILabel *)self, &center)) return;
    %orig(center);
}
- (void)setAttributedText:(NSAttributedString *)text {
    %orig;
    if ([objc_getAssociatedObject(self, &BCTimeViewKey) integerValue] == 1) {
        objc_setAssociatedObject(self, &BCTimeAttributedKey, text, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [(UIView *)self setNeedsDisplay];
    }
}
- (void)drawTextInRect:(CGRect)rect {
    if (!BCDrawTimeText((UILabel *)self, rect)) %orig;
}
%end

// 原包0x1889c -> 0x47b04：先系统创建，再绑定归属及类型；不Hook视图getter。
%hook _UIStatusBarItem
+ (id)createItemForIdentifier:(id)identifier statusBar:(id)statusBar {
    id item = %orig;
    BCBindTimeItem(item, statusBar);
    return item;
}
%end

#pragma mark - 状态栏管理与定时刷新

static BCTimeManager *BCTimeManagerShared = nil;
static char BCTimeNativeStateKey;

// 移植兼容：撤销本实现对 UILabel 的原位修改，不把它冒称为原包恢复源码。
static void BCSaveNativeTimeState(UILabel *label) {
    if (objc_getAssociatedObject(label, &BCTimeNativeStateKey)) return;
    NSDictionary *state = @{@"bounds": [NSValue valueWithCGRect:label.bounds],
        @"center": [NSValue valueWithCGPoint:label.center],
        @"transform": [NSValue valueWithCGAffineTransform:label.transform],
        @"font": label.font, @"lines": @(label.numberOfLines),
        @"alignment": @(label.textAlignment), @"radius": @(label.layer.cornerRadius),
        @"clip": @(label.clipsToBounds), @"background": label.backgroundColor ?: NSNull.null,
        @"text": label.text ?: @""};
    objc_setAssociatedObject(label, &BCTimeNativeStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static BOOL BCRestoreNativeTimeState(UILabel *label) {
    NSDictionary *state = objc_getAssociatedObject(label, &BCTimeNativeStateKey);
    if (!state) return NO;
    // 先清除富文本，避免系统只更新时间时继续沿用上一版的字体属性。
    label.attributedText = nil;
    label.font = state[@"font"];
    label.text = state[@"text"];
    label.transform = CGAffineTransformIdentity;
    label.bounds = [state[@"bounds"] CGRectValue];
    label.center = [state[@"center"] CGPointValue];
    label.transform = [state[@"transform"] CGAffineTransformValue];
    label.numberOfLines = [state[@"lines"] integerValue];
    label.textAlignment = [state[@"alignment"] integerValue];
    label.layer.cornerRadius = [state[@"radius"] doubleValue];
    label.clipsToBounds = [state[@"clip"] boolValue];
    label.backgroundColor = state[@"background"] == NSNull.null ? nil : state[@"background"];
    objc_setAssociatedObject(label, &BCTimeNativeStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [label invalidateIntrinsicContentSize];
    [label.superview setNeedsLayout];
    return YES;
}

static void BCObserveTimeView(id view) {
    if (BCTimeWriting || ![view isKindOfClass:UILabel.class] || ![NSThread isMainThread]) return;
    UILabel *label = view;
    for (UIView *parent = label.superview; parent; parent = parent.superview) {
        NSString *className = NSStringFromClass(parent.class);
        if ([className containsString:@"LockScreen"] || [className containsString:@"CoverSheet"] || [className containsString:@"Activity"]) return;
    }
    BOOL known = [objc_getAssociatedObject(label, &BCTimeViewKey) boolValue];
    // 仅接受已由TimeItem绑定的短时间视图；不再根据字符串内容猜测身份。
    if (!known) return;
    if (!BCLiveTimeViews) BCLiveTimeViews = [NSHashTable weakObjectsHashTable];
    if ([BCLiveTimeViews containsObject:label]) return;
    BCSaveNativeTimeState(label);
    [BCLiveTimeViews addObject:label];
    BCLog([[NSString stringWithFormat:@"time view registered: process=%@ view=%p window=%p class=%@", NSProcessInfo.processInfo.processName, label, label.window, NSStringFromClass(label.class)] UTF8String]);
    dispatch_async(dispatch_get_main_queue(), ^{ [[BCTimeManager shared] refreshAll]; });
}

@interface BCTimeOwner : NSObject
@property(nonatomic, weak) id bar;
@end
@implementation BCTimeOwner
@end

static void BCBindTimeItem(id item, id statusBar) {
    Class cls = NSClassFromString(@"_UIStatusBarTimeItem");
    if (!cls || ![item isKindOfClass:cls]) return;
    SEL selector = NSSelectorFromString(@"shortTimeView");
    if (![item respondsToSelector:selector]) return;
    id view = [item performSelector:selector];
    if (![view isKindOfClass:UILabel.class]) return;
    BCTimeOwner *owner = objc_getAssociatedObject(view,&BCTimeOwnerKey);
    if (!owner) {
        owner = [BCTimeOwner new];
        BCLog([[NSString stringWithFormat:@"original time bind: process=%@ item=%p view=%p owner=%p",NSProcessInfo.processInfo.processName,item,view,statusBar] UTF8String]);
    }
    owner.bar = statusBar;
    objc_setAssociatedObject(view, &BCTimeOwnerKey, owner, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &BCTimeViewKey, @1, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BCObserveTimeView(view);
}

static BOOL BCApplyOriginalTimeCenter(UILabel *label, CGPoint *center) {
    if (BCTimeWriting || !BCBool(@"timeCustomStyle", YES) ||
        [objc_getAssociatedObject(label, &BCTimeViewKey) integerValue] != 1) return NO;
    BCTimeOwner *owner = objc_getAssociatedObject(label, &BCTimeOwnerKey);
    id bar = owner.bar;
    // 原包固定分支检查currentData.shortTimeEntry.isEnabled；未知/未启用透传系统。
    SEL current = NSSelectorFromString(@"currentData"), entrySel = NSSelectorFromString(@"shortTimeEntry");
    id data = [bar respondsToSelector:current] ? [bar performSelector:current] : nil;
    id entry = [data respondsToSelector:entrySel] ? [data performSelector:entrySel] : nil;
    SEL enabledSel = NSSelectorFromString(@"isEnabled");
    if (entry && [entry respondsToSelector:enabledSel] && !((BOOL (*)(id,SEL))objc_msgSend)(entry,enabledSel)) return NO;
    if (!bar) return NO;
    BCTimeWriting = YES;
    BCSaveNativeTimeState(label);
    CGFloat y = BCDouble(@"timeYOffset",2), h = MAX(0,BCDouble(@"timeHeight",40));
    BOOL adaptive = BCBool(@"timeAutoFit",NO);
    @try {
        label.numberOfLines = 0;
        if (adaptive) {
            label.bounds = CGRectMake(0,0,label.bounds.size.width,h);
            center->y = y + h * 0.5;
        } else {
            label.frame = CGRectMake(BCDouble(@"timeXOffset",10),y,MAX(0,BCDouble(@"timeWidth",80)),h);
        }
    } @finally { BCTimeWriting = NO; }
    return !adaptive;
}

// 原包NBXAttributedEngine以CoreText绘制，不依赖私有StringView的单行绘制缓存。
// 此处移植基本framesetter链；原包阴影/删除线/截断token尚未逐项实现。
static BOOL BCDrawTimeText(UILabel *label, CGRect rect) {
    if (!BCBool(@"timeCustomStyle",YES) || [objc_getAssociatedObject(label,&BCTimeViewKey) integerValue] != 1) return NO;
    NSAttributedString *text = BCStyledTextFromCode(BCString(@"timeCode",@"(text=HH:mm,size=14,weight=7)"),label.textColor);
    if (!text.length) return NO;
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context || label.bounds.size.width <= 0 || label.bounds.size.height <= 0) return NO;
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    CGSize size = CTFramesetterSuggestFrameSizeWithConstraints(setter,CFRangeMake(0,0),NULL,CGSizeMake(label.bounds.size.width,CGFLOAT_MAX),NULL);
    CGFloat height = MAX(label.bounds.size.height,ceil(size.height));
    CGPathRef path = CGPathCreateWithRect(CGRectMake(0,0,label.bounds.size.width,height),NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(setter,CFRangeMake(0,0),path,NULL);
    CGContextSaveGState(context);
    CGContextSetTextMatrix(context,CGAffineTransformIdentity);
    CGFloat top = MAX(0,(label.bounds.size.height-ceil(size.height))*0.5);
    CGContextTranslateCTM(context,0,height+top);
    CGContextScaleCTM(context,1,-1);
    CTFrameDraw(frame,context);
    CGContextRestoreGState(context);
    CFRelease(frame); CGPathRelease(path); CFRelease(setter);
    return YES;
}

static void BCRegisterStatusBar(id sb) {
    [[BCTimeManager shared] registerStatusBar:sb];
}

@implementation BCTimeManager {
    NSHashTable *_bars;
}

+ (instancetype)shared {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        BCTimeManagerShared = [[BCTimeManager alloc] init];
    });
    return BCTimeManagerShared;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _bars = [NSHashTable weakObjectsHashTable];
        [self startTimer];
    }
    return self;
}

// 原包 sectimeupdate: 0x144b24：关闭 invalidate + nil；
// 开启时仅在 timer 为 nil 时创建（0x145194），已有 timer 原样保留。
- (void)startTimer {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self startTimer]; });
        return;
    }
    BOOL enabled = BCBool(@"timeCustomStyle", YES) &&
                   BCBool(@"timeRefreshEverySecond", NO);
    if (!enabled) {
        [_timer invalidate];
        _timer = nil;
        return;
    }
    if (_timer != nil) return;
    // 原包为 scheduledTimerWithTimeInterval:repeats:block:，
    // 不额外注册 NSRunLoopCommonModes，不建立 60 秒替代 timer。
    // block 对应原包 0x145268 -> updatetimebysecond_action:。
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                            repeats:YES
                                              block:^(NSTimer *timer) {
        [self refreshTimeTextBySecond:timer];
    }];
}

- (void)refreshTimeTextBySecond:(NSTimer *)timer {
    // 开关变更先同步生命周期；关闭后的已排队回调不再写时间。
    [self startTimer];
    if (timer != _timer) return;
    [self refreshBarsTextOnly:YES];
}

- (void)registerStatusBar:(id)sb {
    if (sb) [_bars addObject:sb];
    [self refreshAll];
}

/// 判断一个 display item 是不是时间项。对齐 NiceBarX 的
/// shortTimeDisplayIdentifier / _UIStatusBarTimeItem 判定。
- (BOOL)isTimeItem:(id)item {
    if (item == nil) return NO;
    NSString *cls = NSStringFromClass([item class]);
    if ([cls rangeOfString:@"TimeItem" options:NSCaseInsensitiveSearch].location != NSNotFound)
        return YES;
    SEL identSel = NSSelectorFromString(@"displayIdentifier");
    if ([item respondsToSelector:identSel]) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        id ident = [item performSelector:identSel];
        #pragma clang diagnostic pop
        NSString *s = [ident isKindOfClass:[NSString class]] ? (NSString *)ident : @"";
        if ([s rangeOfString:@"Time" options:NSCaseInsensitiveSearch].location != NSNotFound)
            return YES;
        // shortTimeDisplayIdentifier 是 NiceBarX 用的时间项标识
        Class st = NSClassFromString(@"_UIStatusBarTimeItem");
        if (st != nil && [item respondsToSelector:NSSelectorFromString(@"shortTimeDisplayIdentifier")])
            return YES;
    }
    return NO;
}

/// 原包 0x504c8/0x5050c/0x50544：statusBar.items[class.identifier]。
/// 只读取已有 item，不调用会隐式创建 item 的状态栏 getter。
/// ips 15:51:37 的异常栈正是旧 getter -> createItemForIdentifier:。
- (id)existingItemInStatusBar:(id)statusBar className:(NSString *)className {
    SEL itemsSel = NSSelectorFromString(@"items");
    SEL identifierSel = NSSelectorFromString(@"identifier");
    Class itemClass = NSClassFromString(className);
    if (![statusBar respondsToSelector:itemsSel] ||
        ![itemClass respondsToSelector:identifierSel]) return nil;
    id items = [statusBar performSelector:itemsSel];
    id identifier = [itemClass performSelector:identifierSel];
    SEL lookupSel = NSSelectorFromString(@"objectForKeyedSubscript:");
    if (identifier == nil || ![items respondsToSelector:lookupSel]) return nil;
    return [items performSelector:lookupSel withObject:identifier];
}

/// 原包 0x144424/0x14442c：已有时间 item -> shortTimeView。
/// pillTimeView 同为 item 的访问器，不是 dictionary identifier。
- (NSArray *)timeLabelsInStatusBar:(id)statusBar {
    NSMutableArray *found = [NSMutableArray array];
    if (statusBar == NSNull.null) return BCLiveTimeViews.allObjects ?: @[];
    id item = [self existingItemInStatusBar:statusBar className:@"_UIStatusBarTimeItem"];
    BCBindTimeItem(item,statusBar);
    for (NSString *name in @[@"shortTimeView"]) {
        SEL selector = NSSelectorFromString(name);
        if (![item respondsToSelector:selector]) continue;
        id view = [item performSelector:selector];
        if ([view isKindOfClass:[UILabel class]] && ![found containsObject:view])
            [found addObject:view];
    }
    return found;
}

- (void)refreshAll {
    // 原包所有时间更新都在主线程执行（sectimeupdate: / updatetimebysecond_action:
    // 均由主线程 hook 链或主 runloop 的 NSTimer 回调进入）。
    // Darwin notify 回调线程直接刷 UI 会崩安全模式，这里统一跳主队列。
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshAll]; });
        return;
    }
    if (BCTimeWriting) return;
    BCTimeWriting = YES;
    // 首次登记可能晚于布局或发生在自定义关闭时；从本进程现有窗口补登记，绝不创建私有item。
    Class barClass = NSClassFromString(@"_UIStatusBar");
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        [self walkViews:window block:^(UIView *view) {
            if (barClass && [view isKindOfClass:barClass]) [self->_bars addObject:view];
        }];
    }
    // 先同步 timer，即使主开关已关闭也能 invalidate 旧 timer。
    [self startTimer];
    @try {
        [self refreshBarsTextOnly:NO];
    } @finally {
        BCTimeWriting = NO;
    }
}

// 原包 updateAllststusbars 0x145474 的 block 0x1455cc：
// 遍历状态栏并调用 updateWithData:[_UIStatusBarData new]。
// 只从偏好生效入口调用；不放入布局/注册入口，避免同步刷新重入。
- (void)refreshNativeStatusBars {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshNativeStatusBars]; });
        return;
    }
    [self startTimer];
    Class dataClass = NSClassFromString(@"_UIStatusBarData");
    SEL update = NSSelectorFromString(@"updateWithData:");
    if (dataClass == Nil) {
        BCLog("native refresh: _UIStatusBarData unavailable");
        return;
    }
    NSArray *bars = [_bars allObjects];
    static NSInteger nativeRefreshLogCount = 0;
    BOOL logDetails = nativeRefreshLogCount++ < 30;
    if (logDetails) {
        BCLog([[NSString stringWithFormat:@"native refresh: custom=%d seconds=%d bars=%lu",
            BCBool(@"timeCustomStyle", YES), BCBool(@"timeRefreshEverySecond", NO),
            (unsigned long)bars.count] UTF8String]);
    }
    for (id bar in bars) {
        if (!BCBool(@"timeCustomStyle", YES)) {
            BOOL restored = NO;
            for (UILabel *label in [self timeLabelsInStatusBar:bar]) {
                restored = BCRestoreNativeTimeState(label) || restored;
            }
            if (restored) {
                // 空 _UIStatusBarData 不保证产生时间字段变更，hook25 已证实其可保留旧文本。
                // 用该栏 currentData 重进系统时间 item，撤销属性后让系统生成当前时间。
                SEL current = NSSelectorFromString(@"currentData");
                SEL displayUpdate = NSSelectorFromString(@"updatedDisplayItemsWithData:");
                id item = [self existingItemInStatusBar:bar className:@"_UIStatusBarTimeItem"];
                id data = [bar respondsToSelector:current] ? [bar performSelector:current] : nil;
                if (data && [item respondsToSelector:displayUpdate])
                    [item performSelector:displayUpdate withObject:data];
                BCLog("native restore: saved properties restored; currentData time-item refresh requested");
            }
        }
        if (logDetails) {
            BCLog([[NSString stringWithFormat:@"native refresh: bar=%@ updateWithData=%d",
                NSStringFromClass([bar class]), [bar respondsToSelector:update]] UTF8String]);
            for (UILabel *label in [self timeLabelsInStatusBar:bar]) {
                BCLog([[NSString stringWithFormat:@"native before: class=%@ text=%@ font=%@ color=%@ attrs=%@",
                    NSStringFromClass(label.class), label.text, label.font, label.textColor,
                    label.attributedText] UTF8String]);
            }
        }
        if (![bar respondsToSelector:update]) continue;
        id data = [dataClass new];
        [bar performSelector:update withObject:data];
        if (logDetails) {
            BCLog("native refresh: updateWithData invoked");
            for (UILabel *label in [self timeLabelsInStatusBar:bar]) {
                BCLog([[NSString stringWithFormat:@"native after: class=%@ text=%@ font=%@ color=%@ attrs=%@",
                    NSStringFromClass(label.class), label.text, label.font, label.textColor,
                    label.attributedText] UTF8String]);
            }
        }
    }
}

- (void)refreshBarsTextOnly:(BOOL)textOnly {
    if (!BCBool(@"timeCustomStyle", YES)) {
        for (UILabel *label in BCLiveTimeViews.allObjects) BCRestoreNativeTimeState(label);
        return;
    }
    NSString *code = BCString(@"timeCode", @"({text=HH:mm,size=14,weight=7})");
    // 纯文本秒刷/锁屏路径只读取 string；样式路径按目标 view.textColor 单独构造属性。
    NSAttributedString *styled = BCStyledTextFromCode(code, nil);

    BOOL lockShow = BCBool(@"timeLockScreenShow", NO);
    BOOL activityShow = BCBool(@"timeActivityView", NO);

    NSMutableArray *targets = [[_bars allObjects] mutableCopy];
    if (BCLiveTimeViews.count) [targets addObject:NSNull.null];
    for (id bar in targets) {
        // 判断状态栏所在场景：lock / activity / home
        NSString *scene = @"home";
        UIView *barView = [bar isKindOfClass:[UIView class]] ? (UIView *)bar : nil;
        if (barView != nil) {
            UIView *sup = barView.superview;
            while (sup != nil) {
                NSString *cn = NSStringFromClass([sup class]);
                if ([cn rangeOfString:@"LockScreen" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    scene = @"lock"; break;
                }
                if ([cn rangeOfString:@"Activity" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                    [cn rangeOfString:@"CoverSheet" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    scene = @"activity"; break;
                }
                sup = sup.superview;
            }
        }
        // 锁屏 / 活动视图场景：对齐原包机制，只 setText 不写样式。
        // 原包秒刷 block(0x143578) 与锁屏逻辑(0x48530) 对锁屏状态栏 item
        // 只做 setText:（运营商文本替换/时间文本替换），从不写
        // attributedText/bounds/backgroundColor/layer——写这些会命中
        // 毛玻璃效果 label 崩安全模式。
        if ([scene isEqualToString:@"lock"]) {
            if (!lockShow) continue;
            [self applyTextOnlyToBar:bar text:styled];
            continue;
        }
        if ([scene isEqualToString:@"activity"]) {
            if (!activityShow) continue;
            [self applyTextOnlyToBar:bar text:styled];
            continue;
        }

        if (textOnly) {
            // 原包秒刷 0x144424-0x144444：shortTimeView -> setText:。
            // 每秒回调不触发 attributedText / bounds / layer / 铃铛位置更新。
            for (UILabel *label in [self timeLabelsInStatusBar:bar]) {
                BCSaveNativeTimeState(label);
                BOOL wasWriting = BCTimeWriting;
                BCTimeWriting = YES;
                label.attributedText = BCStyledTextFromCode(code, label.textColor);
                BCTimeWriting = wasWriting;
            }
            continue;
        }

        for (UILabel *label in [self timeLabelsInStatusBar:bar]) {
            // 埋点：下次崩溃时日志可直接定位是哪一个写入阶段
            static NSInteger logCount = 0;
            if (logCount < 40) {
                logCount++;
                BCLog("style write: home label");
            }
            BCSaveNativeTimeState(label);
            NSAttributedString *styledForLabel = BCStyledTextFromCode(code, label.textColor);
            label.attributedText = styledForLabel;

            // 原包 setCenter: hook 0x19b6c：固定模式使用完整 timeframe；
            // adaptiveX 保留系统水平中心/宽度，只替换 y 与高度。已用 ARM64 仿真核对。
            // 原包0x49bdc-0x49c24通过setCenter:当前center触发布局Hook。
            BOOL wasWriting = BCTimeWriting;
            BCTimeWriting = NO;
            label.center = label.center;
            BCTimeWriting = wasWriting;
            static NSUInteger geometryLogs = 0;
            if (geometryLogs++ < 200) BCLog([[NSString stringWithFormat:@"live time applied: view=%p frame=%@ text=%@", label, NSStringFromCGRect(label.frame), label.text] UTF8String]);

            CGFloat radius = BCDouble(@"timeCornerRadius", 0.0);
            label.layer.cornerRadius = radius;
            label.layer.masksToBounds = radius > 0.0;

            CGFloat alpha = BCDouble(@"timeBGAlpha", 0.0);
            UIColor *bg = [BCColorFromHex(BCString(@"timeModuleBGColor", @"#CDCDCD"),
                                          [UIColor lightGrayColor]) colorWithAlphaComponent:alpha];
            label.backgroundColor = bg;
            label.numberOfLines = 0;

            NSInteger align = BCInt(@"timeTextAlignment", 1);
            label.textAlignment = (align == 0) ? NSTextAlignmentLeft
                               : (align == 2) ? NSTextAlignmentRight
                                              : NSTextAlignmentCenter;

            // 不使用 sizeThatFits: 撑宽；原包 adaptiveX 的宽度由系统布局控制。
        }

        // 注意：绝不隐藏电池 / Wi-Fi / 蜂窝等核心系统图标。
        // 面板里的 timeShowSystemIcons 语义是「在时间后面显示定位、勿扰等附加图标」，
        // 与核心系统图标无关，之前移植时用它隐藏 Battery/WiFi/Cellular 是错误的，
        // 会导致安装后电池图标消失，这里彻底移除该调用。

        // 铃铛图标位置：把 QuietMode / Bell indicator 按 X 偏移移动
        CGFloat bellX = BCDouble(@"timeBellPositionX", 0.0);
        if (bellX != 0.0) [self moveBellIndicatorByX:bellX inStatusBar:bar];
    }
}

/// 原包 0x1445c0-0x144634：CellularCondensedItem.identifier ->
/// statusBar.items[identifier] -> serviceNameView -> setText:。
/// 时间视图同样只读已有 item；没有递归匹配或创建式兜底。
- (void)applyTextOnlyToBar:(id)statusBar text:(NSAttributedString *)styled {
    NSString *text = styled.string;
    for (UILabel *label in [self timeLabelsInStatusBar:statusBar]) {
        [label setText:text];
    }
    id cellular = [self existingItemInStatusBar:statusBar
                                   className:@"_UIStatusBarCellularCondensedItem"];
    SEL selector = NSSelectorFromString(@"serviceNameView");
    if ([cellular respondsToSelector:selector]) {
        id view = [cellular performSelector:selector];
        if ([view respondsToSelector:@selector(setText:)]) {
            [view performSelector:@selector(setText:) withObject:text];
        }
    }
}

/// 隐藏 / 显示系统状态栏图标（电池、Wi-Fi、蜂窝等）。
/// 用 accessibilityIdentifier / className 匹配，避免硬编码私有 ivar。
- (void)setSystemIconsVisible:(BOOL)visible inStatusBar:(id)statusBar {
    if (![statusBar isKindOfClass:[UIView class]]) return;
    UIView *root = (UIView *)statusBar;
    [self walkViews:root block:^(UIView *v) {
        NSString *ident = v.accessibilityIdentifier ?: @"";
        NSString *cls = NSStringFromClass([v class]);
        BOOL isIcon = ([ident rangeOfString:@"Battery" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                      ([ident rangeOfString:@"Wifi" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                      ([ident rangeOfString:@"Cellular" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                      ([cls rangeOfString:@"Battery" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                      ([cls rangeOfString:@"Signal" options:NSCaseInsensitiveSearch].location != NSNotFound);
        if (isIcon) v.hidden = !visible;
    }];
}

/// 铃铛（静音 / 勿扰）图标位置：找 QuietMode indicator 视图改 transform。
- (void)moveBellIndicatorByX:(CGFloat)dx inStatusBar:(id)statusBar {
    if (![statusBar isKindOfClass:[UIView class]]) return;
    [self walkViews:(UIView *)statusBar block:^(UIView *v) {
        NSString *ident = v.accessibilityIdentifier ?: @"";
        NSString *cls = NSStringFromClass([v class]);
        BOOL isBell = ([ident rangeOfString:@"Quiet" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                      ([ident rangeOfString:@"Bell" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                      ([cls rangeOfString:@"QuietMode" options:NSCaseInsensitiveSearch].location != NSNotFound);
        if (isBell) {
            v.transform = CGAffineTransformMakeTranslation(dx, 0.0);
        }
    }];
}

- (void)walkViews:(UIView *)view block:(void (^)(UIView *))block {
    block(view);
    for (UIView *sub in view.subviews) [self walkViews:sub block:block];
}

@end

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
    BCLog("prefs changed");
    // 原包点生效后的刷新也走主线程（状态栏 hook 链）；Darwin 回调线程只做转发。
    dispatch_async(dispatch_get_main_queue(), ^{
        [BCDefaults() synchronize];
        BCLog([[NSString stringWithFormat:@"live time prefs: custom=%d adaptive=%d frame=(%.1f,%.1f,%.1f,%.1f)", BCBool(@"timeCustomStyle", YES), BCBool(@"timeAutoFit", NO), BCDouble(@"timeXOffset",10), BCDouble(@"timeYOffset",2), BCDouble(@"timeWidth",80), BCDouble(@"timeHeight",40)] UTF8String]);
        // 拖动只重绘自定义模块，不对每个事件执行全量原生数据刷新。
        if (!BCBool(@"timeCustomStyle", YES)) [[BCTimeManager shared] refreshNativeStatusBars];
        [[BCTimeManager shared] refreshAll];
    });
}

static void BCRegisterPrefsObserver(void) {
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(center, NULL, BCPrefsChangedCallback,
        CFSTR("com.research.barcraft.prefs.changed"), NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}

%ctor {
    BCLog("hook build: 1.6.51 item ownership, original center branch and CoreText drawing; dylib loaded");
    BCRegisterPrefsObserver();
    // 启动定时管理器：_UIStatusBar 出现后会注册进来，由定时器统一刷新时间
    (void)[BCTimeManager shared];
    BCLog("BCTimeManager started");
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

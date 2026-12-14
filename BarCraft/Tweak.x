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
#import <objc/message.h>
#import <time.h>
#import <unistd.h>
#import <dlfcn.h>
#import <string.h>
#import <stdlib.h>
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

// v1.6.96: 最近一次滑块写入时刻。绝对坐标语义下滑块大跳是合法操作,
// 跑飞钳制在滑块事件后的短窗口内豁免, 其余时间只拦远超滑块量程的污染跳变。
static CFTimeInterval BCLastPrefsChangeAt = 0;

// v1.6.98: 全局可信原生点。hook68 天气阶段实锤: 桌面 bar 的实例 native={88,25.7}
// center={335} 正常(电池下), 同刻天气 bar 的实例 native={540,25.7} center={787}
// 以及过渡实例 native={2712,0} —— 图标被甩出屏幕, 天气里就"不显示"。
// 原版是常驻自绘层所以跨窗口永远正常; 我们搬移各窗口的系统 view, 必须把
// 污染原生点挡掉: 只有落在状态栏合理带内的原生点才可信并全局共享。
static CGPoint BCGoodNativePoint = {0, 0};
static BOOL BCHasGoodNativePoint = NO;
// v1.6.99: 全局可信原生尺寸。零尺寸僵尸实例(hook69 实测 view=0x99f8580a0
// prominentImageView image=1 蓝色 center 已到位但 size={0,0} visible={{inf,inf},{0,0}})
// 有图无尺寸, 渲染不出来。健康实例的 bounds 在此共享, 僵尸实例补齐后即可显示。
static CGSize BCGoodNativeSize = {0, 0};
static BOOL BCHasGoodNativeSize = NO;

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
    // 本页默认代码使用 ({text=...})，同时接受原版 (text=...) 写法。
    body = [body stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([body hasPrefix:@"{"] && [body hasSuffix:@"}"] && body.length >= 2)
        body = [body substringWithRange:NSMakeRange(1, body.length - 2)];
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
    // 同一秒内多个状态栏/滑块事件复用排版，位置变化不再重建日期格式器。
    static NSMutableDictionary *cache;
    static long long cachedSecond = -1;
    long long second = (long long)[NSDate date].timeIntervalSince1970;
    if (!cache || second != cachedSecond) {
        cache = [NSMutableDictionary dictionary];
        cachedSecond = second;
    }
    NSArray *cacheKey = @[code ?: @"", systemTextColor ?: NSNull.null,
        @(BCDouble(@"timeLineSpacing", 6)), @(BCInt(@"timeTextAlignment", 1)),
        @(BCInt(@"timeFontStyle", 0)), @(BCBool(@"timeCustomLocale", NO)),
        @(BCBool(@"timeCustomWeekday", NO)), @(BCInt(@"timeLunarType", 0))];
    NSAttributedString *cached = cache[cacheKey];
    if (cached) return cached;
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
    NSAttributedString *value = [result copy];
    if (cache.count > 64) [cache removeAllObjects];
    cache[cacheKey] = value;
    return value;
}

#pragma mark - 前向声明

static void BCRegisterStatusBar(id sb);
static void BCRegisterPrefsObserver(void);

/// hook 段会用到 BCTimeManager，所以完整的 @interface 必须放在 hook 之前，
/// 否则 clang 报 unknown receiver。实现写在文件后半段。
@interface BCTimeManager : NSObject
@property (nonatomic, strong) NSTimer *timer;
+ (instancetype)shared;
- (void)registerStatusBar:(id)statusBar;
- (void)refreshAll;
- (void)scheduleRefresh;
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
/// 原包在 0x47b04 给时间视图写入类型标记，setCenter hook 据此判定；
// 当前仅作时间视图标记；未把普通与胶囊布局实现宣称为等价移植。
static char BCTimeViewKey;
static char BCTimeCanvasKey;
static char BCTimeSystemColorKey;
static NSHashTable *BCTimeCanvases;

/// 原包 0x194ac 的 setTextColor: hook 只把系统传入颜色原样交给原实现，
/// 颜色来源完全由 UIKit 状态栏样式决定。独立画布必须在系统写色时同步取色，
/// 不能只在定时刷新时读一次 label.textColor（那会拿到上一主题的颜色）。
static UIColor *BCEffectiveTextColor(UILabel *source) {
    UIColor *stored = objc_getAssociatedObject(source, &BCTimeSystemColorKey);
    UIColor *color = stored ?: source.textColor;
    if (color && color.CGColor) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([color getRed:&r green:&g blue:&b alpha:&a] && a > 0.01) return color;
    }
    // 系统尚未写入颜色时按 trait 兜底，避免富文本落到 UIKit 默认黑。
    if (source.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark)
        return UIColor.whiteColor;
    return UIColor.blackColor;
}

// 绘制与系统占位分离：不把自定义代码回写到系统 StringView。
// 本地兼容承载视图，不是原包 NBXAttributedEngine 的逐指令重建。
@interface BCTimeCanvas : UIView
@property(nonatomic, weak) UILabel *source;
@property(nonatomic, copy) NSString *lastLayoutDiag;
@property(nonatomic, copy) NSAttributedString *styledText;
@property(nonatomic, strong) UIColor *textShadowColor;
@property(nonatomic, assign) CGSize textShadowOffset;
@property(nonatomic, assign) CGFloat textShadowRadius;
@end
// Drawing and collision use exactly the same CoreText line breaks and baseline.
static CTFrameRef BCCreateTimeFrame(NSAttributedString *text, CGSize size, CGFloat *flipY) {
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    CGSize measured = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRangeMake(0, 0), NULL,
        CGSizeMake(size.width, CGFLOAT_MAX), NULL);
    CGFloat height = MAX(size.height, ceil(measured.height));
    *flipY = height + MAX(0, (size.height - ceil(measured.height)) * 0.5);
    CGPathRef path = CGPathCreateWithRect(CGRectMake(0, 0, size.width, height), NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, NULL);
    CGPathRelease(path);
    CFRelease(setter);
    return frame;
}
static CGRect BCTimeAvoidLocation(UILabel *source, NSAttributedString *text, CGRect target, CGFloat *shift);
@implementation BCTimeCanvas
- (void)drawRect:(CGRect)rect {
    NSAttributedString *text = self.styledText;
    if (!text.length || CGRectIsEmpty(self.bounds)) return;
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (!context) return;
    // 系统 _UIStatusBarStringView 在浅/深状态栏下靠 textShadowColor 保对比度；
    // 原包 drawTextInRect: hook 直接复用 UILabel 绘制，因此阴影也在原链里。
    // 独立 CoreText 画布必须显式复制，否则白底白字/黑底黑字都看不清。
    if (self.textShadowColor && self.textShadowColor.CGColor)
        CGContextSetShadowWithColor(context, self.textShadowOffset,
                                    self.textShadowRadius, self.textShadowColor.CGColor);
    CGFloat flipY;
    CTFrameRef frame = BCCreateTimeFrame(text, self.bounds.size, &flipY);
    CGContextSaveGState(context);
    CGContextSetTextMatrix(context, CGAffineTransformIdentity);
    CGContextTranslateCTM(context, 0, flipY);
    CGContextScaleCTM(context, 1, -1);
    CTFrameDraw(frame, context);
    CGContextRestoreGState(context);
    CFRelease(frame);
}
@end

static char BCTimeVisibilityKey;
static char BCTimeVisibilityStampKey;

static BOOL BCRemoveTimeCanvas(UILabel *source) {
    BCTimeCanvas *canvas = objc_getAssociatedObject(source, &BCTimeCanvasKey);
    if (!canvas) return NO;
    [canvas removeFromSuperview];
    objc_setAssociatedObject(source, &BCTimeCanvasKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [source setNeedsDisplay];
    return YES;
}

static UIView *BCOwningBar(UIView *view);
static void BCUpdateTimeCanvas(UILabel *source, NSAttributedString *text) {
    if ([objc_getAssociatedObject(source, &BCTimeViewKey) integerValue] != 1) return;
    if (!BCBool(@"timeCustomStyle", YES) || !source.superview || !source.window) {
        BCRemoveTimeCanvas(source);
        return;
    }
    BCTimeCanvas *canvas = objc_getAssociatedObject(source, &BCTimeCanvasKey);
    BOOL fresh = !canvas;
    if (!canvas) {
        canvas = [[BCTimeCanvas alloc] initWithFrame:CGRectZero];
        canvas.source = source;
        canvas.userInteractionEnabled = NO;
        canvas.opaque = NO;
        canvas.contentMode = UIViewContentModeRedraw;
        if (!BCTimeCanvases) BCTimeCanvases = [NSHashTable weakObjectsHashTable];
        [BCTimeCanvases addObject:canvas];
        objc_setAssociatedObject(source, &BCTimeCanvasKey, canvas, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [UIView performWithoutAnimation:^{
        if (canvas.superview != source.superview) {
            [canvas removeFromSuperview];
            [source.superview insertSubview:canvas aboveSubview:source];
        }
        CGFloat w = MAX(0, BCDouble(@"timeWidth", 80));
        CGFloat h = MAX(0, BCDouble(@"timeHeight", 40));
        CGFloat x = BCDouble(@"timeXOffset", 10);
        if (BCBool(@"timeAutoFit", NO)) {
            // 原包自适应分支调整的是原生时间 view 的 bounds（反汇编/模拟为 62pt），
            // 并非要求自定义 CoreText 画布也缩成原生 HH:mm 的窄宽度。独立画布宽度
            // 仍采用用户设定值与原生可用宽度的较大者，防止双行格式被逐字换行。
            w = MAX(w, CGRectGetWidth(source.bounds));
            x = CGRectGetMidX(source.frame) - w * 0.5;
        }
        CGRect target = CGRectMake(x, BCDouble(@"timeYOffset", 2), w, h);
        BOOL avoid = BCBool(@"timeAutoFit", NO) && BCBool(@"timeShowSystemIcons", NO);
        CGFloat shift = 0;
        if (avoid) target = BCTimeAvoidLocation(source, text, target, &shift);
        if (!CGRectEqualToRect(canvas.frame, target)) canvas.frame = target;
        if (source.window && avoid) {
            NSString *diag = [NSString stringWithFormat:@"time anchor: window=%p source=%p baseX=%.2f shift=%.2f local=%@ nativeWin=%@ canvasWin=%@ bar=%p",
                source.window, source, target.origin.x + shift, shift, NSStringFromCGRect(source.frame),
                NSStringFromCGRect([source convertRect:source.bounds toView:source.window]),
                NSStringFromCGRect([canvas convertRect:canvas.bounds toView:source.window]), BCOwningBar(source)];
            if (![diag isEqual:canvas.lastLayoutDiag]) { canvas.lastLayoutDiag = diag; BCLog(diag.UTF8String); }
        } else canvas.lastLayoutDiag = nil;
        canvas.hidden = source.hidden;
        canvas.alpha = source.alpha;
        // 复制系统状态栏 label 的文字阴影配置：原包 drawTextInRect: 走系统绘制，
        // 阴影随 UIStatusBarStyle 自动切换；我们的画布不走 UILabel 绘制，需手动同步。
        canvas.textShadowColor = source.shadowColor;
        canvas.textShadowOffset = source.shadowOffset;
        canvas.textShadowRadius = source.layer.shadowRadius;
        CGFloat radius = MAX(0, BCDouble(@"timeCornerRadius", 0));
        canvas.layer.cornerRadius = radius;
        canvas.clipsToBounds = YES;
        canvas.backgroundColor = [BCColorFromHex(BCString(@"timeModuleBGColor", @"#CDCDCD"), UIColor.lightGrayColor)
            colorWithAlphaComponent:BCDouble(@"timeBGAlpha", 0)];
        if (![canvas.styledText isEqualToAttributedString:text]) {
            canvas.styledText = text;
            [canvas setNeedsDisplay];
        }
    }];
    if (fresh) {
        [source setNeedsDisplay];
        BCLog([[NSString stringWithFormat:@"time canvas attached: source=%p canvas=%p window=%p frame=%@ native=%@",
            source, canvas, canvas.window, NSStringFromCGRect(canvas.frame), source.text] UTF8String]);
    }
}
#pragma mark - 时间旁系统图标（原包 image view 类型2）
// 原包 0x12430 -> _UIStatusBarImageView.setCenter: (0x164c0)。
// ARM64 模拟：普通 center=(indicatorpoint.x, indicatorpoint.y)；
// adaptiveX 时 center=(system.x+indicatoradppos.x, indicatoradppos.y)。
// 非自定义时间：center.x += lcoffsetx；固定Y开启时 center.y=lcoffsety。
// indicatorscale 是 CGRect 字符串 {{宽比例,高比例},{百分数,0}}，不是 CGSize。
__attribute__((used)) static const char BCIndicatorPortMarker[] =
    "BCIndicator original 0x164c0: indicatorpoint indicatoradppos indicatorscale lcoffsetx enablelcoffsety lcoffsety customtmindicator iconoffsetx iconoffsety iconsize location.fill";
@interface BCIndicatorState : NSObject
@property(nonatomic) CGPoint nativeCenter;
@property(nonatomic) BOOL systemHidden;
@property(nonatomic) BOOL wasPinned;
@property(nonatomic,strong) UIImage *lastSystemImage;
@property(nonatomic) CGFloat savedBorderWidth;
@property(nonatomic,strong) UIColor *savedBorderColor;
@property(nonatomic) BOOL hasBorder;
@property(nonatomic) BOOL geometryActive;
@property(nonatomic,weak) UIView *layoutParent;
@property(nonatomic) CGPoint lastBarOutput;
@property(nonatomic) BOOL hasBarOutput;
@property(nonatomic) CGRect nativeBounds;
@property(nonatomic) CGAffineTransform nativeTransform;
@property(nonatomic) BOOL applying;
@property(nonatomic) BOOL adjusted;
@property(nonatomic) BOOL location;
@property(nonatomic,strong) UIImage *nativeImage;
@property(nonatomic,strong) UIImage *customImageCache;
@property(nonatomic,copy) NSString *customImageCacheKey;
@property(nonatomic,strong) UIImage *debugSymbol;
@property(nonatomic) NSTimeInterval pngCheckedAt;
@property(nonatomic,weak) UIView *ownerBar;
@property(nonatomic,weak) UIView *borrowedFrom;
@property(nonatomic) NSUInteger originalIndex;
@property(nonatomic) BOOL borrowed;
@property(nonatomic) BOOL selected;
@property(nonatomic) CGFloat systemAlpha;
@property(nonatomic) CGPoint lastOutput;
@property(nonatomic) CGSize lastSize;
@property(nonatomic) BOOL hasOutput;
@property(nonatomic) BOOL hasSize;
@property(nonatomic,copy) NSString *lastDiag;
@property(nonatomic) CGPoint nativeAnchor;
@property(nonatomic) BOOL hasNativeAnchor;
@property(nonatomic,copy) NSString *locationRole;
@property(nonatomic) BOOL imageOverridden;
@property(nonatomic,strong) UIColor *savedTint;
@property(nonatomic) BOOL tintChanged;
@property(nonatomic) NSTimeInterval lastGeomWrite;
@property(nonatomic) BOOL lastBaseReplaced;
@end
@implementation BCIndicatorState
@end
static char BCIndicatorStateKey;
static NSHashTable *BCIndicatorViews;

static id BCIGet(id obj, NSString *name) {
    SEL sel = NSSelectorFromString(name);
    return [obj respondsToSelector:sel] ? ((id (*)(id,SEL))objc_msgSend)(obj,sel) : nil;
}
static BCIndicatorState *BCIState(UIView *view) {
    return objc_getAssociatedObject(view, &BCIndicatorStateKey);
}
// One layout record per real bar, not per process/window (transition windows
// can contain multiple bars). Store native coordinates in the bar's space.
@interface BCLocationLayout : NSObject
@property(nonatomic,weak) UIView *primary;
@property(nonatomic,strong) UIView *pin;
@property(nonatomic,strong) UIView *standby;
@property(nonatomic) BOOL missingReported;
@property(nonatomic) CGPoint nativePoint;
@property(nonatomic) CGSize nativeSize;
@property(nonatomic) CGSize barSize;
@property(nonatomic) CGFloat anchor;
@property(nonatomic) CGFloat rowY;
@property(nonatomic) BOOL hasAnchor;
@property(nonatomic) BOOL hasNative;
@property(nonatomic) BOOL reserved;
@property(nonatomic) BOOL estimated;
@property(nonatomic) NSTimeInterval pendingSince;
@property(nonatomic,strong) UIImage *systemImage;
@end
@implementation BCLocationLayout
@end
static char BCLayoutKey;
static BCLocationLayout *BCLayout(UIView *bar) {
    if (!bar) return nil;
    BCLocationLayout *layout = objc_getAssociatedObject(bar, &BCLayoutKey);
    if (!layout) {
        layout = [BCLocationLayout new];
        objc_setAssociatedObject(bar, &BCLayoutKey, layout, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGSizeEqualToSize(layout.barSize, bar.bounds.size)) {
        layout.barSize = bar.bounds.size;
        layout.hasAnchor = layout.hasNative = layout.reserved = layout.estimated = NO;
        layout.pendingSince = 0;
        layout.nativeSize = CGSizeZero;
    }
    return layout;
}
static NSHashTable *BCIndicatorBars; // forward declaration for visible-host selection below
static UIView *BCOwningBar(UIView *view) {
    for (UIView *p = view.superview; p; p = p.superview)
        if ([p isKindOfClass:NSClassFromString(@"_UIStatusBar")]) return p;
    // v1.7.2: native indicator may be reparented above a transparent
    // UIStatusBar_Modern into _UIStatusBarForegroundView. Preserve its owning
    // bar association while it remains in the same window.
    BCIndicatorState *s = BCIState(view);
    UIView *owner = s.ownerBar;
    if (owner && owner.window && owner.window == view.window) return owner;
    return nil;
}
static CGRect BCVisibleRect(UIView *v) {
    UIWindow *w = v.window;
    if (!w || CGRectIsEmpty(v.bounds)) return CGRectNull;
    CGRect r = [v convertRect:v.bounds toView:w];
    for (UIView *p = v; p; p = p.superview) {
        if (p.hidden || p.alpha <= 0.01 || p.layer.hidden || p.layer.opacity <= 0.01) return CGRectNull;
        if (p.clipsToBounds || p == w) r = CGRectIntersection(r, [p convertRect:p.bounds toView:w]);
    }
    return r;
}
// v1.7.2: find a live status bar in a visible window. Never adopt into a
// UIStatusBar_Modern(alpha=0) subtree or SBStatusBarReusePoolWindow(hidden=1).
static UIView *BCVisibleLocationHostBar(UIView *currentBar) {
    UIScreen *screen = currentBar.window.screen;
    for (UIView *candidate in BCIndicatorBars.allObjects) {
        if (![candidate isKindOfClass:UIView.class] || candidate == currentBar) continue;
        UIWindow *w = candidate.window;
        if (!w || w.hidden || w.alpha <= 0.01 || (screen && w.screen != screen)) continue;
        BOOL visibleChain = YES;
        for (UIView *p = candidate; p; p = p.superview) {
            if (p.hidden || p.alpha <= 0.01 || p.layer.hidden || p.layer.opacity <= 0.01) {
                visibleChain = NO;
                break;
            }
            if (p == w) break;
        }
        if (visibleChain && !CGRectIsNull(BCVisibleRect(candidate)) && !CGRectIsEmpty(BCVisibleRect(candidate)))
            return candidate;
    }
    return nil;
}
// Narrow phase: inspect alpha in the overlapping patch only. This bitmap is
// never added to the view tree. Do not count borders, shadows or empty glyphs.
static BOOL BCInkOverlapsIcon(CTFrameRef frame, CGFloat flipY, CGRect target,
                              UIImageView *view, UIView *parent, CGRect patch) {
    UIImage *image = view.image;
    if (!image || CGRectIsEmpty(patch) || image.size.width <= 0 || image.size.height <= 0) return NO;
    CGRect dst = [view convertRect:view.bounds toView:parent];
    if (CGRectIsEmpty(dst)) return NO;
    UIViewContentMode mode = view.contentMode;
    if (mode == UIViewContentModeScaleAspectFit || mode == UIViewContentModeScaleAspectFill || mode == UIViewContentModeCenter) {
        CGFloat sx = dst.size.width / image.size.width, sy = dst.size.height / image.size.height;
        CGFloat k = mode == UIViewContentModeCenter ? 1 : (mode == UIViewContentModeScaleAspectFit ? MIN(sx,sy) : MAX(sx,sy));
        CGSize size = CGSizeMake(image.size.width * k, image.size.height * k);
        dst = CGRectMake(CGRectGetMidX(dst) - size.width/2, CGRectGetMidY(dst) - size.height/2, size.width, size.height);
    }
    patch = CGRectIntersection(patch, dst);
    if (CGRectIsEmpty(patch)) return NO;
    CGFloat scale = MAX(1, MIN(3, parent.window.screen.scale));
    if (!isfinite(patch.size.width) || !isfinite(patch.size.height)) return NO;
    scale = MIN(scale, 512.0 / MAX(patch.size.width, patch.size.height));
    size_t w = (size_t)ceil(patch.size.width * scale), h = (size_t)ceil(patch.size.height * scale);
    if (!w || !h || w > 513 || h > 513) return NO;
    CGColorSpaceRef colors = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w*4, colors, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colors);
    if (!ctx) return NO;
    uint8_t *pixels = CGBitmapContextGetData(ctx);
    uint8_t *alpha = malloc(w*h);
    if (!pixels || !alpha) { free(alpha); CGContextRelease(ctx); return NO; }
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, scale, -scale);
    CGContextTranslateCTM(ctx, -patch.origin.x, -patch.origin.y);
    CGContextSaveGState(ctx);
    CGContextClearRect(ctx, CGRectInset(patch, -1/scale, -1/scale));
    CGContextClipToRect(ctx, patch);
    CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
    CGContextTranslateCTM(ctx, target.origin.x, target.origin.y + flipY);
    CGContextScaleCTM(ctx, 1, -1);
    CTFrameDraw(frame, ctx);
    CGContextRestoreGState(ctx);
    for (size_t i = 0; i < w*h; ++i) alpha[i] = pixels[4*i+3];
    CGContextClearRect(ctx, CGRectInset(patch, -1/scale, -1/scale));
    CGContextClipToRect(ctx, patch);
    UIGraphicsPushContext(ctx);
    [image drawInRect:dst];
    UIGraphicsPopContext();
    BOOL hit = NO;
    for (size_t i = 0; i < w*h; ++i) {
        if (alpha[i] > 8 && pixels[4*i+3] > 8) { hit = YES; break; }
    }
    free(alpha);
    CGContextRelease(ctx);
    return hit;
}
static CGRect BCTimeAvoidLocation(UILabel *source, NSAttributedString *text, CGRect target, CGFloat *shift) {
    UIView *parent = source.superview, *bar = BCOwningBar(source);
    if (!bar || CGRectIsEmpty(target) || !text.length || CGRectIsEmpty(source.bounds)) return target;
    BCLocationLayout *layout = BCLayout(bar);
    CGRect native = [source convertRect:source.bounds toView:bar];
    CGFloat mid = CGRectGetMidX(native), row = CGRectGetMidY(native);
    if (!isfinite(mid) || !isfinite(row) || mid <= 0 || mid >= bar.bounds.size.width || source.hidden || source.alpha <= 0.01) return target;
    BOOL slot = NO;
    NSMutableArray<UIImageView *> *icons = nil;
    for (UIView *v in BCIndicatorViews.allObjects) {
        BCIndicatorState *s = BCIState(v);
        if (!s.location || v.window != source.window || BCOwningBar(v) != bar) continue;
        if (s.nativeImage && !s.systemHidden && s.systemAlpha > 0.01 && !CGRectIsEmpty(s.nativeBounds) &&
            (!s.borrowed || (s.borrowedFrom && [s.borrowedFrom isDescendantOfView:bar]))) slot = YES;
        if (![v isKindOfClass:UIImageView.class]) continue;
        UIImageView *iv = (UIImageView *)v;
        if (!iv.image || iv.image == s.debugSymbol || CGRectIsEmpty(BCVisibleRect(iv))) continue;
        if (!icons) icons = [NSMutableArray array];
        [icons addObject:iv];
    }
    // hook53: 62.83 -> 52.50 while the 9.4pt arrow is 16.33pt BELOW the
    // canvas. Learn the unreserved center before a transition, never from
    // canvas.frame. Discard it for unrelated row/size or large layout changes.
    CGFloat limit = MAX(16, layout.nativeSize.width + 8);
    BOOL valid = layout.hasAnchor && fabs(row - layout.rowY) < 1.0 && fabs(mid - layout.anchor) <= limit;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    CGFloat delta = layout.anchor - mid;
    BOOL pending = valid && !slot && delta > 0.5 && (layout.reserved || delta >= 3);
    if (!pending) layout.pendingSince = 0;
    else if (layout.pendingSince == 0) {
        // Time and icon setters can arrive in either order within a transition.
        layout.pendingSince = now;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [[BCTimeManager shared] scheduleRefresh];
        });
    }
    BOOL hold = pending && now - layout.pendingSince < 0.25;
    if (!valid || delta <= 0.5 || (!slot && !hold)) {
        layout.anchor = mid;
        layout.rowY = row;
        layout.hasAnchor = YES;
        layout.reserved = layout.estimated = NO;
        // A cold bar may not yet have a clean sample. Only estimate when
        // there is an actual native slot, not a detached editor preview.
        if (slot && layout.hasNative && (!valid || fabs(delta) <= 0.5)) {
            CGFloat gap = layout.nativePoint.x - CGRectGetMaxX(native);
            if (gap >= 3 && gap < limit) {
                layout.anchor += gap;
                layout.reserved = layout.estimated = YES;
            }
        }
    } else if (slot) layout.reserved = YES;
    if (layout.estimated && !slot && delta < 3) {
        layout.anchor = mid;
        layout.reserved = layout.estimated = NO;
    }
    CGPoint base = [parent convertPoint:CGPointMake(layout.anchor, row) fromView:bar];
    if (isfinite(base.x)) target.origin.x = base.x - target.size.width * 0.5;
    if (!icons.count) return target;
    CGRect area = [parent convertRect:target toView:source.window];
    BOOL possible = NO;
    for (UIImageView *iv in icons) {
        if (CGRectIntersectsRect(area, BCVisibleRect(iv))) { possible = YES; break; }
    }
    if (!possible) return target;
    CGFloat flipY, left = CGFLOAT_MAX, needed = 0;
    CTFrameRef frame = BCCreateTimeFrame(text, target.size, &flipY);
    CFArrayRef lines = CTFrameGetLines(frame);
    for (CFIndex i = 0; i < CFArrayGetCount(lines); ++i) {
        CGPoint origin;
        CTFrameGetLineOrigins(frame, CFRangeMake(i, 1), &origin);
        CTLineRef line = (CTLineRef)CFArrayGetValueAtIndex(lines, i);
        CGRect ink = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
        if (CGRectIsEmpty(ink)) continue;
        ink.origin.x += target.origin.x + origin.x;
        ink.origin.y = target.origin.y + flipY - origin.y - CGRectGetMaxY(ink);
        ink = CGRectIntersection(target, ink);
        if (CGRectIsEmpty(ink)) continue;
        CGRect win = [parent convertRect:ink toView:source.window];
        left = MIN(left, CGRectGetMinX(ink));
        for (UIImageView *iv in icons) {
            CGRect icon = BCVisibleRect(iv);
            if (!CGRectIntersectsRect(win, icon)) continue;
            CGRect local = [parent convertRect:icon fromView:source.window];
            if (BCInkOverlapsIcon(frame, flipY, target, iv, parent, CGRectIntersection(ink, local)))
                needed = MAX(needed, CGRectGetMaxX(ink) - CGRectGetMinX(local));
        }
    }
    CFRelease(frame);
    // Never trade an overlap for pushing the leading digits off screen.
    CGFloat edge = [parent convertPoint:source.window.bounds.origin fromView:source.window].x;
    *shift = MIN(needed, MAX(0, left - edge));
    target.origin.x -= *shift;
    return target;
}
static NSTimer *BCIDebugPinTimer = nil;
static void BCIDebugPinTimerStart(void);
static void BCIReconcilePins(void);
static void BCIQueuePins(void);
static BOOL BCILocationFeatureActive(void);
static void BCILocationRefresh(UIView *view, BCIndicatorState *s);
static CGSize BCILocationScale(void);
// System layout and preference changes share the same geometry functions.
static CGSize BCILocationSize(CGSize native);
static CGPoint BCILocationCenter(UIView *view, BCIndicatorState *s, CGPoint native);
static CGPoint BCINativePoint(UIView *v, BCIndicatorState *s, CGPoint point);
static void BCIApply(UIView *view) {
    BCIndicatorState *s = BCIState(view);
    if (!s || s.applying) return;
    s.applying = YES;
    @try {
        if (s.location && !s.selected && BCOwningBar(view)) {
            // v1.6.90: 只搬位置。图片样式与显隐完全交还系统 —— 不再因为
            // systemHidden/image 缺失而跳过几何,也不在这里强制显示图标。
            BOOL active = BCILocationFeatureActive();
            CGPoint native = s.nativeCenter;
            if (active) {
                // v1.6.99: 采集健康实例的原生尺寸供零尺寸僵尸实例共享。
                CGSize nb = view.bounds.size;
                if (nb.width > 8 && nb.width < 80 && nb.height > 8 && nb.height < 80) {
                    BCGoodNativeSize = nb;
                    BCHasGoodNativeSize = YES;
                }
                // v1.6.93: 不用 BCINativePoint。天气/定位图标是短命 view, 每帧重建,
                // s.lastOutput 来自上一个实例(不同坐标系), 直接用系统原生点。
                native = BCILocationCenter(view, s, s.nativeCenter);
            }
            CGSize size = s.nativeBounds.size;
            if (active && size.width > 0 && size.height > 0) {
                size = BCILocationSize(size);
            } else if (active && BCHasGoodNativeSize) {
                // v1.6.99: 零尺寸实例补齐可信尺寸 —— 有图无尺寸时系统不会渲染
                // (hook69: center=336 已到位但 size={0,0} 屏幕上什么都看不见)。
                size = BCILocationSize(BCGoodNativeSize);
            }
            if (size.width > 0 && size.height > 0 && isfinite(size.width) && isfinite(size.height)) {
                CGRect b = view.bounds; b.size = size;
                if (!CGRectEqualToRect(view.bounds,b)) view.bounds=b;
            }
            if (isfinite(native.x) && isfinite(native.y) && !CGPointEqualToPoint(view.center,native)) {
                view.center=native;
                // v1.6.95: 记录写入时刻, 供 BCINativePoint 的动画回馈窗判定。
                s.lastGeomWrite = [NSDate date].timeIntervalSince1970;
            }
            s.adjusted = active;
            // v1.7.1: 功能关闭时把搬进 bar 的视图还回系统原位(restore)。
            if (!active && s.borrowed) {
                UIView *ownerBar = BCOwningBar(view) ?: s.ownerBar;
                s.applying = YES;
                @try {
                    if (s.borrowedFrom) {
                        NSUInteger idx = s.originalIndex;
                        if (idx == NSNotFound || idx > s.borrowedFrom.subviews.count) idx = s.borrowedFrom.subviews.count;
                        [s.borrowedFrom insertSubview:view atIndex:idx];
                    } else {
                        [view removeFromSuperview];
                    }
                    view.bounds = s.nativeBounds;
                    view.center = s.nativeCenter;
                } @finally { s.applying = NO; }
                s.borrowed = NO;
                s.borrowedFrom = nil;
                s.ownerBar = ownerBar;
                s.hasOutput = s.hasSize = s.hasBarOutput = NO;
                BCIApply(view);
                return;
            }
            // v1.7.2: hook72 证明 owningBar 自身可能位于 UIStatusBar_Modern
            // alpha=0 下，直接 addSubview 到该 bar 仍然不可见。沿 bar->window
            // 向上找第一个「自身及所有祖先均可见」的宿主，典型是
            // _UIStatusBarForegroundView；只搬运系统原生 view，不创建副本。
            UIView *ownerBar = BCOwningBar(view);
            UIView *host = nil;
            UIWindow *win = view.window;
            if (ownerBar && win && !win.hidden && win.alpha > 0.01) {
                // Find the first visible ancestor within this window. A status
                // bar whose modern subtree is alpha=0 must be lifted above it.
                for (UIView *p = ownerBar; p; p = p.superview) {
                    BOOL chainVisible = YES;
                    for (UIView *q = p; q; q = q.superview) {
                        if (q.hidden || q.alpha <= 0.01 || q.layer.hidden || q.layer.opacity <= 0.01) {
                            chainVisible = NO;
                            break;
                        }
                        if (q == win) break;
                    }
                    if (chainVisible) { host = p; break; }
                    if (p == win) break;
                }
            }
            // Hidden/reuse-pool window: use another live status bar in the same
            // screen. This is still the original system UIImageView, reparented.
            if (!host || host == win) host = BCVisibleLocationHostBar(ownerBar);
            if (active && ownerBar && host && view.superview != host && CGRectIsNull(BCVisibleRect(view))) {
                if (!s.borrowed) {
                    s.borrowedFrom = view.superview;
                    s.originalIndex = view.superview ? [view.superview.subviews indexOfObjectIdenticalTo:view] : NSNotFound;
                }
                s.borrowed = YES;
                UIView *hostBar = [host isKindOfClass:NSClassFromString(@"_UIStatusBar")] ? host : ownerBar;
                s.ownerBar = hostBar;
                s.applying = YES;
                @try { [host addSubview:view]; } @finally { s.applying = NO; }
                BCLog([[NSString stringWithFormat:@"location adopt: view=%p role=%@ from=%p -> host=%@/%p bar=%p window=%p hostVisible=%@",
                    view, s.locationRole ?: @"?", s.borrowedFrom, NSStringFromClass(host.class), host,
                    ownerBar, win, NSStringFromCGRect(BCVisibleRect(view))] UTF8String]);
                BCIApply(view);
                return;
            }
            s.adjusted = active;
            // 常驻诊断: 记录系统是否真的把原生定位视图设为可见, 用于确认
            // "天气app里该显示却没显示" 到底是系统行为还是接管残留。
            if (active && view.window && !view.window.hidden && BCOwningBar(view)) {
                UIImageView *diagIV = [view isKindOfClass:UIImageView.class] ? (UIImageView *)view : nil;
                // v1.7.1: 祖先可见性 —— 叶子全对但子树不渲染时的决定性字段。
                NSString *ancIssue = @"none";
                CGRect vr = BCVisibleRect(view);
                if (CGRectIsNull(vr)) {
                    for (UIView *p = view.superview; p; p = p.superview) {
                        if (p.hidden || p.alpha <= 0.01 || p.layer.opacity <= 0.01) {
                            ancIssue = [NSString stringWithFormat:@"%@ hidden=%d alpha=%.2f", p.class, p.hidden, p.alpha];
                            break;
                        }
                    }
                    if ([ancIssue isEqualToString:@"none"]) ancIssue = @"nullRect";
                } else {
                    ancIssue = NSStringFromCGRect(vr);
                }
                NSString *diag = [NSString stringWithFormat:@"location redirect: view=%p role=%@ native=%@ center=%@ size=%@ image=%d tint=%@ sysHidden=%d sysAlpha=%.2f hidden=%d alpha=%.2f anc=%@ window=%d build=1.7.2",
                    view, s.locationRole ?: @"?",
                    NSStringFromCGPoint([view.superview convertPoint:s.nativeCenter toView:view.window]),
                    NSStringFromCGPoint([view.superview convertPoint:view.center toView:view.window]),
                    NSStringFromCGSize(view.bounds.size), diagIV.image != nil, diagIV.tintColor,
                    s.systemHidden, s.systemAlpha, view.hidden, view.alpha, ancIssue, view.window != nil];
                if (![diag isEqual:s.lastDiag]) { s.lastDiag = diag; BCLog(diag.UTF8String); }
            }
            return;
        }
        BOOL custom = BCBool(@"timeCustomStyle", YES);
        BOOL show = BCBool(@"timeShowSystemIcons", NO);
        if (s.location) {
            BCILocationRefresh(view, s);
            return;
        }
        CGPoint center = s.nativeCenter;
        CGRect bounds = s.nativeBounds;
        BOOL active = custom ? show :
            (BCDouble(@"lcoffsetx",0) != 0 || BCBool(@"enablelcoffsety",NO));
        if (custom && show) {
            BOOL adaptive = BCBool(@"timeAutoFit",NO);
            NSString *key = adaptive ? @"indicatoradppos" : @"indicatorpoint";
            // v1.6.91 原包默认值: indicatoradppos={0,20}(自适应), indicatorpoint={70,20}(绝对)。
            CGPoint point = CGPointFromString(BCString(key, adaptive ? @"{0,20}" : @"{70,20}"));
            if (isfinite(point.x) && isfinite(point.y)) {
                // v1.6.92: adaptive 两轴相对原生; 绝对模式沿用配置坐标。
                center.x = adaptive ? center.x + point.x : point.x;
                center.y = adaptive ? center.y + point.y : point.y;
            }
            CGSize scale = BCILocationScale();
            bounds.size.width *= scale.width;
            bounds.size.height *= scale.height;
        } else if (!custom) {
            center.x += BCDouble(@"lcoffsetx",0);
            if (BCBool(@"enablelcoffsety",NO)) center.y = BCDouble(@"lcoffsety",0);
        }
        if (!isfinite(center.x) || !isfinite(center.y)) center = s.nativeCenter;
        if (active || s.adjusted) {
            CGAffineTransform transform = active && custom ? CGAffineTransformIdentity : s.nativeTransform;
            if (!CGAffineTransformEqualToTransform(view.transform, transform)) view.transform = transform;
            if (!CGRectEqualToRect(view.bounds, bounds)) view.bounds = bounds;
            if (!CGPointEqualToPoint(view.center, center)) view.center = center;
        }
        s.adjusted = active;
    } @finally { s.applying = NO; }
}
static void BCITag(id object, BOOL location) {
    if (![object isKindOfClass:[UIView class]]) return;
    UIView *view = object;
    BCIndicatorState *s = BCIState(view);
    if (!s) {
        s = [BCIndicatorState new];
        s.nativeCenter = view.center; s.nativeBounds = view.bounds;
        s.nativeTransform = view.transform;
        s.systemHidden = view.hidden;
        s.systemAlpha = view.alpha;
        if ([view isKindOfClass:UIImageView.class]) s.nativeImage = ((UIImageView *)view).image;
        s.lastSystemImage = s.nativeImage;
        objc_setAssociatedObject(view,&BCIndicatorStateKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!BCIndicatorViews) BCIndicatorViews = [NSHashTable weakObjectsHashTable];
        [BCIndicatorViews addObject:view];
        BCLog([[NSString stringWithFormat:@"indicator attached: class=%@ location=%d center=%@ bounds=%@",
            NSStringFromClass(view.class), location, NSStringFromCGPoint(s.nativeCenter),
            NSStringFromCGRect(s.nativeBounds)] UTF8String]);
    }
    s.location = location;
    BCIApply(view);
}
static void BCIRegisterItem(id item, id owner) {
    NSString *name = NSStringFromClass([item class]);
    BOOL location = [name isEqualToString:@"_UIStatusBarIndicatorLocationItem"];
    BOOL quiet = [name containsString:@"QuietModeItem"];
    if (!location && !quiet) return;
    // 原包0x49074/0x49298/0x49358，仅标记附加图标，绝不碰电池/Wi-Fi/蜂窝。
    for (NSString *sel in @[@"imageView",@"prominentImageView",@"emphasizedImageView"]) {
        UIView *v = BCIGet(item,sel);
        BCITag(v, location);
        if (location && [v isKindOfClass:UIImageView.class] && [owner isKindOfClass:UIView.class]) {
            UIView *attached = BCOwningBar(v);
            if (attached && attached != owner) continue;
            BCIndicatorState *state = BCIState(v);
            if (state.ownerBar && state.ownerBar != owner && !attached && state.selected) continue;
            state.ownerBar = owner;
            state.locationRole = sel;
            BCLocationLayout *layout = BCLayout(owner);
            if (!layout.primary || [sel isEqualToString:@"imageView"]) layout.primary = v;
            // A reuse-pool bar may lose its item before it becomes visible again.
            if (BCILocationFeatureActive() && BCBool(@"bcIndicatorDebugBorder", NO))
                layout.standby = layout.primary;
        }
    }
}
static NSHashTable *BCIndicatorBars;
static void BCIRegisterBar(id bar) {
    if (!BCIndicatorBars) BCIndicatorBars = [NSHashTable weakObjectsHashTable];
    if (bar) [BCIndicatorBars addObject:bar];
    id items = BCIGet(bar,@"items");
    if ([items isKindOfClass:[NSDictionary class]]) {
        for (id item in [items allValues]) BCIRegisterItem(item, bar);
    }
    if (BCILocationFeatureActive() && BCBool(@"bcIndicatorDebugBorder", NO)) BCIQueuePins();
}
static void BCIRefreshLocationData(void) {
    for (UIView *bar in BCIndicatorBars.allObjects)
        if ([bar isKindOfClass:UIView.class]) [bar setNeedsLayout];
    [[BCTimeManager shared] scheduleRefresh];
}
static void BCIRefresh(void) {
    BOOL leavingDebug = BCIDebugPinTimer && !(BCILocationFeatureActive() && BCBool(@"bcIndicatorDebugBorder", NO));
    BCIDebugPinTimerStart();
    BCIReconcilePins();
    for (UIView *view in BCIndicatorViews.allObjects) {
        BCIndicatorState *state = BCIState(view);
        if (!state.selected) BCIApply(view);
    }
    if (leavingDebug) BCIRefreshLocationData();
}
static NSDictionary *BCILocationItem(void) {
    NSDictionary *config = [BCDefaults() dictionaryForKey:@"customtmindicator"];
    if (![config[@"enable"] boolValue] || ![config[@"items"] isKindOfClass:NSArray.class]) return nil;
    for (id entry in config[@"items"]) {
        if ([entry isKindOfClass:NSDictionary.class] && [entry[@"id"] isEqual:@"location"]) return entry;
    }
    return nil;
}
// Only a single PNG file inside this installation's preference bundle is accepted.
static UIImage *BCILocationPNG(NSString *name) {
    if (![name.pathExtension.lowercaseString isEqual:@"png"] || ![name.lastPathComponent isEqual:name]) return nil;
    Dl_info info = {0};
    if (!dladdr((const void *)&BCIndicatorStateKey, &info) || !info.dli_fname) return nil;
    NSString *root = [NSString stringWithUTF8String:info.dli_fname];
    for (int i=0; i<3; i++) root = root.stringByDeletingLastPathComponent;
    NSString *folder = [root stringByAppendingPathComponent:@"PreferenceBundles/BarCraftPreference.bundle/icons"];
    NSString *path = [folder stringByAppendingPathComponent:name];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![[fm attributesOfItemAtPath:folder error:NULL][NSFileType] isEqual:NSFileTypeDirectory]) return nil;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:NULL];
    if (![attrs[NSFileType] isEqual:NSFileTypeRegular] || [attrs fileSize] > 4194304) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length < 33 || data.length > 4194304) return nil;
    const uint8_t *bytes = data.bytes;
    if (memcmp(bytes, "\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR", 16) != 0) return nil;
    uint32_t w = CFSwapInt32BigToHost(((const uint32_t *)bytes)[4]);
    uint32_t h = CFSwapInt32BigToHost(((const uint32_t *)bytes)[5]);
    if (!w || !h || w > 1024 || h > 1024) return nil;
    return [UIImage imageWithData:data];
}
static UIImage *BCILocationImage(BCIndicatorState *s, BOOL debugPin) {
    UIImage *original = s.nativeImage;
    if (!BCILocationFeatureActive()) {
        s.customImageCacheKey = nil;
        s.customImageCache = nil;
        return original;
    }
    if (!original) {
        original = s.lastSystemImage ?: BCLayout(s.ownerBar).systemImage;
        // v1.6.97 原版 1:1: 天气 app 的 prominentImageView 是短命 view, 销毁后
        // image 为空 —— 原版「显示系统图标」打开时用 SF Symbol location.fill
        // 补上并常驻蓝色。这里只补视图内容, 不新建 view。
        if (!original && BCILocationFeatureActive()) {
            if (!s.debugSymbol) s.debugSymbol = [UIImage systemImageNamed:@"location.fill"];
            original = s.debugSymbol;
        }
    }
    if (!original) return nil;
    NSDictionary *entry = BCILocationItem();
    NSString *name = entry[@"fakeicon"];
    if (![name isKindOfClass:NSString.class] || !name.length || name.length > 256) {
        s.customImageCacheKey = nil;
        s.customImageCache = nil;
        return original;
    }
    BOOL keep = [entry[@"keepcolor"] boolValue];
    NSString *key = [NSString stringWithFormat:@"%d:%@",keep,name];
    BOOL retryPNG = !s.customImageCache && [name containsString:@"png:"] &&
        NSProcessInfo.processInfo.systemUptime - s.pngCheckedAt > 2.0;
    if (retryPNG || ![s.customImageCacheKey isEqual:key]) {
        s.pngCheckedAt = NSProcessInfo.processInfo.systemUptime;
        UIImage *icon = nil;
        for (NSString *part in [name componentsSeparatedByString:@","]) {
            NSString *n = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!n.length) continue;
            icon = [n hasPrefix:@"png:"] ? BCILocationPNG([n substringFromIndex:4]) : [UIImage systemImageNamed:n];
            if (icon) break;
        }
        s.customImageCache = [icon imageWithRenderingMode:keep ? UIImageRenderingModeAlwaysOriginal : UIImageRenderingModeAlwaysTemplate];
        s.customImageCacheKey = key;
    }
    return s.customImageCache ?: original;
}
static BOOL BCILocationFeatureActive(void) {
    // v1.6.96 原包 1:1: 「显示系统图标」(原版 SHOW_NAV_ICON) 是定位等原生图标的
    // 显隐总开关 —— 打开才显示和搬移, 关闭就交还系统。用户实测原版打开
    // 「水平自适应」+「显示系统图标」两个开关即正常显示定位图标。
    return BCBool(@"timeCustomStyle", YES) && BCBool(@"timeShowSystemIcons", NO);
}
static CGSize BCILocationScale(void) {
    CGRect spec = CGRectFromString(BCString(@"indicatorscale", @"{{1,1},{50,0}}"));
    CGFloat percent = spec.size.width, rx = spec.origin.x, ry = spec.origin.y;
    if (!isfinite(percent) || !isfinite(rx) || !isfinite(ry) || percent <= 0 || rx <= 0 || ry <= 0)
        return CGSizeMake(1, 1);
    // Normalize by the smaller component: 20:20 is the same as 1:1, while
    // 2:1 means twice as wide as it is tall. Rejecting rx/ry above 4 made a
    // valid 20:20 input silently fall back to 1x and ignore the percent.
    CGFloat base = MIN(rx, ry);
    rx /= base;
    ry /= base;
    if (!isfinite(rx) || !isfinite(ry) || rx <= 0 || ry <= 0) return CGSizeMake(1, 1);
    if (percent > 400) percent = 400;
    // Keep extreme inputs inside practical device bounds.
    return CGSizeMake(MIN(8, MAX(0.05, rx * percent / 100.0)), MIN(8, MAX(0.05, ry * percent / 100.0)));
}
static CGPoint BCILocationTarget(BCIndicatorState *s, CGPoint native) {
    BOOL adaptive = BCBool(@"timeAutoFit", NO);
    NSString *key = adaptive ? @"indicatoradppos" : @"indicatorpoint";
    // v1.6.91 原包默认值: indicatoradppos={0,20}(自适应), indicatorpoint={70,20}(绝对)。
    CGPoint point = CGPointFromString(BCString(key, adaptive ? @"{0,20}" : @"{70,20}"));
    CGPoint target = native;
    if (adaptive) {
        // v1.6.96 原包公式 1:1: center = (system.x + adppos.x, adppos.y)。
        // 自适应模式 x 在系统原生 x 上叠加偏移, y 是绝对 bar 坐标 —— 原版
        // Y=154.2 能正常显示正是因为 y 不叠加原生位置。v1.6.92 把两轴都改成
        // 相对是我们自己改的, 用户实测与原版行为不符, 现按原包公式还原。
        if (isfinite(point.x)) target.x += point.x;
        if (isfinite(point.y)) target.y = point.y;
    } else {
        // 原包语义：indicatorpoint 绝对状态栏坐标 {70,20}
        if (isfinite(point.x)) target.x = point.x;
        if (isfinite(point.y)) target.y = point.y;
    }
    NSDictionary *item = BCILocationItem();
    if ([item[@"iconoffsetx"] respondsToSelector:@selector(doubleValue)]) target.x += [item[@"iconoffsetx"] doubleValue];
    if ([item[@"iconoffsety"] respondsToSelector:@selector(doubleValue)]) target.y += [item[@"iconoffsety"] doubleValue];
    return target;
}
static CGPoint BCILocationCenter(UIView *view, BCIndicatorState *s, CGPoint native) {
    UIView *parent = view.superview;
    if (!parent || !view.window) return native;
    UIView *bar = BCOwningBar(view);
    // v1.6.99: 零尺寸实例在拿到全局可信尺寸后也走几何 —— 否则补了尺寸而
    // center 还停在 {0,0}, 图标会跑到左上角。
    if (!bar || (!s.selected && CGRectIsEmpty(s.nativeBounds) && !BCHasGoodNativeSize)) return native;
    CGPoint base = [parent convertPoint:native toView:bar];
    // v1.6.98: 原生点污染过滤(先于 anchor 缓存)。系统原生定位点应在状态栏带内
    // (hook68 实测健康值 ~{86-88, 25}); 540/2712 这类值是布局污染, 会把图标
    // 甩到屏幕外。可信点全局共享, 污染实例直接采用, 保证天气等新窗口的
    // 实例与桌面落在同一位置。
    CGPoint rawBase = base;
    if (isfinite(base.x) && isfinite(base.y) && base.x > 5 && base.x < 520 && base.y > -10 && base.y < 120) {
        BCGoodNativePoint = base;
        BCHasGoodNativePoint = YES;
        if (s.lastBaseReplaced) { s.lastBaseReplaced = NO; s.lastDiag = nil; }
    } else if (BCHasGoodNativePoint) {
        base = BCGoodNativePoint;
        // v1.6.99: 替换决策打点(仅决策翻转时记一条, 避免动画刷屏)。天气阶段
        // 的下一轮日志要靠这条确认污染实例确实被纠正到可信点。
        if (!s.lastBaseReplaced) {
            s.lastBaseReplaced = YES;
            s.lastDiag = nil;
            BCLog([[NSString stringWithFormat:@"location basefix: view=%p native=%@ rawBase=%@ -> good={%.2f, %.2f}",
                view, NSStringFromCGPoint(native), NSStringFromCGPoint(rawBase), base.x, base.y] UTF8String]);
        }
    } else {
        return native;
    }
    // v1.6.90: 锚点缓存只看几何有效性, 不看显隐/图片。系统在隐藏阶段给出的
    // 原生坐标同样有效, 缓存下来定位激活时才有正确基准。
    if (BCBool(@"timeAutoFit", NO) && !s.selected) {
        // Cache only a native point in bar space, never window animation coordinates.
        if (base.x > 30 && CGRectContainsPoint(bar.bounds, base)) {
            s.nativeAnchor = base;
            s.hasNativeAnchor = YES;
        } else if (s.hasNativeAnchor && base.x < s.nativeAnchor.x - 30 && CGRectContainsPoint(bar.bounds, s.nativeAnchor)) {
            base = s.nativeAnchor;
        }
    }
    // v1.6.96: 纯原版几何 —— BCILocationTarget 按原包公式出 bar 坐标。
    // 移除 v1.6.94 自创的锁定应用/捕获, 用户要求与原版行为完全一致。
    CGPoint target = BCILocationTarget(s, base);
    // v1.7.0: X 钳制。hook70 实证: 原版 X=-200/Y=154.2/比例18.8% 图标在屏内,
    // 而我们同样输入算出 x=-111 甩出屏幕左缘。原包 getindicatoricon: 路径
    // 反汇编抓到 x0.01 百分比常量, 说明原包点值参与缩放, 不会出屏; 在精确
    // 缩放公式还原前, 先把图标中心钳制在 bar 可见带内 —— 已校准位置
    // (0..428) 完全不受影响, 只有出屏输入被拉回边缘。
    CGFloat barWidth = bar.bounds.size.width;
    if (barWidth > 0 && isfinite(barWidth)) {
        if (target.x < 0) target.x = 0;
        else if (target.x > barWidth) target.x = barWidth;
    }
    CGPoint targetWin = [parent convertPoint:target fromView:bar];
    // v1.6.95 跑飞兜底保留: 滑块事件后 0.6s 内豁免(绝对坐标大跳合法);
    // 其余时间偏离上次输出 >400pt(超出滑块量程的跳变)视为污染, 保持原位。
    if (!s.selected && s.hasOutput) {
        BOOL sliderMoving = [NSDate date].timeIntervalSince1970 - BCLastPrefsChangeAt < 0.6;
        CGFloat ddx = targetWin.x - s.lastOutput.x, ddy = targetWin.y - s.lastOutput.y;
        if (!sliderMoving && ddx * ddx + ddy * ddy > 400.0 * 400.0) {
            targetWin = isfinite(s.lastOutput.x) && isfinite(s.lastOutput.y) ? s.lastOutput : native;
        }
    }
    return isfinite(targetWin.x) && isfinite(targetWin.y) ? targetWin : native;
}
static CGFloat BCILocationSide(BOOL *customSize) {
    NSDictionary *item = BCILocationItem();
    *customSize = [item[@"customsize"] boolValue];
    return [item[@"iconsize"] respondsToSelector:@selector(doubleValue)] ? [item[@"iconsize"] doubleValue] : 0;
}
static void BCILocationDebugBorder(UIView *view) {
    BCIndicatorState *s = BCIState(view);
    BOOL on = s.selected && s.location && BCILocationFeatureActive() && BCBool(@"bcIndicatorDebugBorder", NO);
    if (on == s.hasBorder) return;
    if (on) {
        s.savedBorderWidth = view.layer.borderWidth;
        s.savedBorderColor = view.layer.borderColor ? [UIColor colorWithCGColor:view.layer.borderColor] : nil;
        view.layer.borderWidth = 1;
        view.layer.borderColor = UIColor.redColor.CGColor;
    } else {
        view.layer.borderWidth = s.savedBorderWidth;
        view.layer.borderColor = s.savedBorderColor.CGColor;
    }
    s.hasBorder = on;
}
static void BCIDebugPinTimerStart(void) {
    // Fallback for container-only visibility changes, never unhide whole bars.
    BOOL on = BCBool(@"bcIndicatorDebugBorder", NO) && BCILocationFeatureActive();
    if (on && !BCIDebugPinTimer) {
        BCIDebugPinTimer = [NSTimer timerWithTimeInterval:0.5 repeats:YES
            block:^(__unused NSTimer *timer) { BCIReconcilePins(); }];
        [[NSRunLoop mainRunLoop] addTimer:BCIDebugPinTimer forMode:NSRunLoopCommonModes];
    } else if (!on && BCIDebugPinTimer) {
        [BCIDebugPinTimer invalidate];
        BCIDebugPinTimer = nil;
    }
}
// Only move the existing image view if UIKit detached it or its container
// hides/clips it. Never unhide a reuse window, a whole bar or sibling items.
static void BCIReleasePin(UIView *bar, BCLocationLayout *layout) {
    UIView *v = layout.pin;
    if (!v) return;
    layout.pin = nil;
    BCIndicatorState *s = BCIState(v);
    if (s.ownerBar != bar && BCOwningBar(v) != bar) return;
    s.selected = NO;
    if (s.borrowed && (!v.superview || v.superview == bar)) {
        UIView *parent = s.borrowedFrom;
        s.applying = YES;
        @try {
            [v removeFromSuperview];
            if (parent && ([parent isDescendantOfView:bar] || (!parent.window && !BCOwningBar(parent)))) {
                NSUInteger index = s.originalIndex == NSNotFound ? parent.subviews.count : MIN(s.originalIndex, parent.subviews.count);
                [parent insertSubview:v atIndex:index];
            }
            // Discard preview geometry before restoring the original coordinate space.
            v.bounds = s.nativeBounds;
            v.center = s.nativeCenter;
            s.hasOutput = s.hasSize = s.hasBarOutput = NO;
        } @finally { s.applying = NO; }
    }
    s.borrowed = NO;
    s.borrowedFrom = nil;
    BCIApply(v);
    BCLog([[NSString stringWithFormat:@"location pin: release bar=%p view=%p parent=%p hidden=%d alpha=%.2f",bar,v,v.superview,s.systemHidden,s.systemAlpha] UTF8String]);
}
static void BCIReconcilePins(void) {
    BOOL active = BCILocationFeatureActive();
    BOOL debug = active && BCBool(@"bcIndicatorDebugBorder", NO);
    NSArray *views = BCIndicatorViews.allObjects;
    for (UIView *bar in BCIndicatorBars.allObjects) {
        if (![bar isKindOfClass:UIView.class]) continue;
        BCLocationLayout *layout = BCLayout(bar);
        UIView *best = nil;
        NSInteger score = 0;
        UIView *old = layout.pin;
        if (!debug) {
            layout.standby = nil;
            layout.missingReported = NO;
            if (old) BCIReleasePin(bar, layout);
            continue;
        } else {
            // A transition can temporarily hide the entire bar. Keep its own
            // view alive, without reviving the window or changing its hierarchy.
            if (CGRectIsEmpty(BCVisibleRect(bar))) {
                if (old) layout.standby = old;
                continue;
            }
            for (UIView *v in views) {
                BCIndicatorState *s = BCIState(v);
                if (!s.location || ![v isKindOfClass:UIImageView.class] || s.applying) continue;
                UIView *owner = BCOwningBar(v);
                // A transition can leave the item in this bar with zero-size
                // bounds, or detach it completely. Both still belong to this
                // bar and must remain eligible; otherwise no pin is selected
                // and neither the debug border nor the live icon appears.
                BOOL attachedHere = owner == bar && v.window == bar.window;
                BOOL detachedOwned = !owner && !v.window && s.ownerBar == bar;
                if (!attachedHere && !detachedOwned) continue;
                BOOL live = attachedHere && !s.borrowed && s.nativeImage && !s.systemHidden &&
                    s.systemAlpha > 0.01 && !CGRectIsEmpty(s.nativeBounds);
                NSInteger rank = (live ? 128 : 0) + (!s.borrowed ? 16 : 0) +
                    (s.nativeImage || s.lastSystemImage ? 8 : 0) + (old == v ? 32 : 0) + (layout.primary == v ? 2 : 1);
                if (rank > score) { score = rank; best = v; }
            }
            // Only recover a detached view registered by *this* bar; a view
            // already in a different window must never be taken from UIKit.
            if (score < 128) {
                UIView *fallback[] = { old, layout.standby, layout.primary };
                for (int i = 0; i < 3; ++i) {
                    UIView *v = fallback[i];
                    if (![v isKindOfClass:UIImageView.class] || v.window || BCOwningBar(v)) continue;
                    BCIndicatorState *state = BCIState(v);
                    if (!state.location || state.ownerBar != bar || state.applying) continue;
                    if (v == old || !best) best = v;
                    break;
                }
            }
            if (!best && old && BCIState(old).ownerBar == bar && !BCOwningBar(old)) continue;
            if (!best && !layout.missingReported)
                BCLog([[NSString stringWithFormat:@"location pin: missing bar=%p window=%p",bar,bar.window] UTF8String]);
            layout.missingReported = !best;
            if (best) layout.standby = best;
        }
        if (old != best) BCIReleasePin(bar, layout);
        if (!best) {
            if (old) [[BCTimeManager shared] scheduleRefresh];
            continue;
        }
        BCIndicatorState *s = BCIState(best);
        s.ownerBar = bar;
        layout.pin = best;
        s.selected = debug;
        BCIApply(best);
        BOOL borrow = !best.superview || (best.superview != bar && CGRectIsEmpty(BCVisibleRect(best)));
        if (borrow && (!best.window || BCOwningBar(best) == bar)) {
            // A nil original parent is valid: UIKit may keep the item's image
            // view detached until its container becomes active again.
            if (!s.borrowed) {
                s.borrowedFrom = best.superview;
                s.originalIndex = best.superview ? [best.superview.subviews indexOfObjectIdenticalTo:best] : NSNotFound;
            }
            s.borrowed = YES;
            s.applying = YES;
            @try { [bar addSubview:best]; } @finally { s.applying = NO; }
            BCIApply(best);
        }
        if (old != best || borrow) {
            BCLog([[NSString stringWithFormat:@"location pin: select bar=%p view=%p borrowed=%d from=%p visible=%@",bar,best,s.borrowed,s.borrowedFrom,NSStringFromCGRect(BCVisibleRect(best))] UTF8String]);
            [[BCTimeManager shared] scheduleRefresh];
        }
    }
}
static void BCIQueuePins(void) {
    static BOOL queued;
    if (queued) return;
    queued = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        BCIDebugPinTimerStart();
        BCIReconcilePins();
        queued = NO;
    });
}
// 判定本视图是否走"参数拦截"路径：定位箭头 + 功能开启 + 非我们自己的回调。
static BOOL BCILocationIntercept(BCIndicatorState *s) {
    return s && s.location && !s.applying && BCILocationFeatureActive();
}
// 目标尺寸：编辑器单项 customsize/iconsize 优先，否则 indicatorscale 百分比缩放。
static CGSize BCILocationSize(CGSize native) {
    BOOL customSize = NO;
    CGFloat side = BCILocationSide(&customSize);
    CGSize scale = BCILocationScale();
    if (native.width <= 0 || native.height <= 0) return native;
    if (customSize && side > 0 && isfinite(side))
        return CGSizeMake(side * scale.width, side * scale.height);
    if (native.width > 0 && native.height > 0)
        return CGSizeMake(native.width * scale.width, native.height * scale.height);
    return native;
}
// UIKit may submit a pixel-rounded copy of our previous output in a later
// layout pass. The synchronous applying guard cannot catch that second pass.
static CGFloat BCIInput(CGFloat proposed, CGFloat output, CGFloat native, CGFloat epsilon) {
    return fabs(proposed - output) <= epsilon ? native : proposed;
}
static CGPoint BCINativePoint(UIView *v, BCIndicatorState *s, CGPoint point) {
    if (!BCILocationIntercept(s) || !s.hasOutput) return point;
    // v1.6.95: 动画回馈窗。hook66 实锤: 我们写入 target=native+offset 后, 系统动画/
    // 布局会回吐一串插值 setCenter, 旧 epsilon(0.17pt) 挡不住, 被当成新 native 后
    // 再加 offset 写入, 正反馈把 native 从 86 一路放大到 357/149/-365/532,
    // 图标飞出屏幕 —— 表现为"一拖滑块就不显示"。写入后 0.4s 内、
    // 距上次输出 <100pt 的传入值一律视为回馈, 不更新 native。
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (now - s.lastGeomWrite < 0.4) {
        CGFloat dx = point.x - s.lastOutput.x, dy = point.y - s.lastOutput.y;
        if (dx * dx + dy * dy < 100.0 * 100.0) return s.nativeCenter;
    }
    UIView *parent = v.superview, *bar = BCOwningBar(v);
    CGFloat epsilon = 0.51 / MAX(1, v.window.screen.scale);
    if (s.layoutParent == parent || !parent) {
        point.x = BCIInput(point.x, s.lastOutput.x, s.nativeCenter.x, epsilon);
        point.y = BCIInput(point.y, s.lastOutput.y, s.nativeCenter.y, epsilon);
    } else if (bar && bar == s.ownerBar && s.hasBarOutput && BCLayout(bar).hasNative) {
        CGPoint out = [parent convertPoint:s.lastBarOutput fromView:bar];
        CGPoint native = [parent convertPoint:BCLayout(bar).nativePoint fromView:bar];
        point.x = BCIInput(point.x, out.x, native.x, epsilon);
        point.y = BCIInput(point.y, out.y, native.y, epsilon);
    }
    return point;
}
static CGSize BCINativeSize(UIView *v, BCIndicatorState *s, CGSize size) {
    if (!BCILocationIntercept(s) || !s.hasSize) return size;
    CGFloat epsilon = 0.51 / MAX(1, v.window.screen.scale);
    size.width = BCIInput(size.width, s.lastSize.width, s.nativeBounds.size.width, epsilon);
    size.height = BCIInput(size.height, s.lastSize.height, s.nativeBounds.size.height, epsilon);
    return size;
}
static void BCIRememberOutput(UIView *v, BCIndicatorState *s, BOOL point, BOOL size) {
    if (point) {
        s.layoutParent = v.superview;
        s.lastOutput = v.center;
        s.hasOutput = YES;
        UIView *bar = BCOwningBar(v);
        s.hasBarOutput = bar != nil;
        if (bar) s.lastBarOutput = [v.superview convertPoint:v.center toView:bar];
    }
    if (size) { s.lastSize = v.bounds.size; s.hasSize = YES; }
}
// Use the actual bar's last native geometry when its item disappears. If no
// layout has run yet, place the editor preview beside this bar's time label.
static CGPoint BCILocationBase(UIView *v, BCIndicatorState *s, BOOL pin, CGSize *size) {
    UIView *bar = BCOwningBar(v), *parent = v.superview;
    if (!bar || !parent) return s.nativeCenter;
    // v1.6.90: 显隐交给系统, 位置照搬。系统隐藏时也要把原生几何记下来,
    // 否则定位激活的那一刻没有可用基准, 图标就停在错误位置/不出现。
    BCLocationLayout *layout = BCLayout(bar);
    CGPoint p = [parent convertPoint:s.nativeCenter toView:bar];
    // v1.6.90: 记录原生基准不再要求 image/visible。尺寸有效、点落在栏内即可,
    // 这样冷启动和定位刚激活时也能拿到基准, 显隐仍由系统掌握。
    BOOL valid = !s.borrowed && !CGRectIsEmpty(s.nativeBounds) && p.x > 0 && p.y > 0 &&
        CGRectContainsPoint(bar.bounds, p);
    if (valid) {
        layout.nativePoint = p;
        layout.nativeSize = s.nativeBounds.size;
        layout.hasNative = YES;
        layout.systemImage = s.nativeImage ?: layout.systemImage;
    } else if (pin) {
        if (layout.hasNative) {
            *size = layout.nativeSize;
            p = layout.nativePoint;
        } else {
            if (size->width < 1 || size->height < 1) *size = CGSizeMake(14, 14);
            CGFloat x = layout.hasAnchor ? layout.anchor + 24 : MIN(86, CGRectGetWidth(bar.bounds) * 0.21);
            CGFloat y = layout.hasAnchor ? layout.rowY : CGRectGetMidY(bar.bounds);
            p = CGPointMake(x, y);
        }
        return [parent convertPoint:p fromView:bar];
    }
    return s.nativeCenter;
}
// A settings change may arrive without any UIKit layout callback. Always derive
// from the last system input, never the transformed view's current size/center.
static void BCILocationRefresh(UIView *view, BCIndicatorState *s) {
    BOOL active = BCILocationFeatureActive();
    BOOL debugPref = BCBool(@"bcIndicatorDebugBorder", NO);
    BOOL debugPin = active && debugPref && s.selected;
    BOOL restoring = s.geometryActive || s.wasPinned || s.hasBorder;
    if (!active && !restoring) return;
    if (debugPin && !BCIDebugPinTimer) BCIDebugPinTimerStart();
    UIImageView *iv = [view isKindOfClass:UIImageView.class] ? (UIImageView *)view : nil;
    UIImage *image = BCILocationImage(s, debugPin);
    // v1.6.97: debugSymbol 也是接管内容(原版 location.fill 常驻), 不只调试预览。
    BOOL override = debugPin || (image && (image == s.customImageCache || image == s.debugSymbol));
    if (iv && (override || s.imageOverridden) && iv.image != image) {
        s.applying = YES;
        @try { iv.image = image; } @finally { s.applying = NO; }
    }
    s.imageOverridden = override;
    // v1.6.97 原版 1:1: 接管期间定位图标染系统定位蓝(原版天气 app 打开时
    // 显示的蓝色定位箭头); 「显示系统图标」关闭后恢复系统 tint。
    if (iv && override) {
        if (!s.tintChanged) { s.savedTint = iv.tintColor; s.tintChanged = YES; }
        UIColor *locBlue = [UIColor systemBlueColor];
        if (![iv.tintColor isEqual:locBlue]) {
            s.applying = YES;
            @try { iv.tintColor = locBlue; } @finally { s.applying = NO; }
        }
    } else if (iv && s.tintChanged) {
        s.applying = YES;
        @try { iv.tintColor = s.savedTint; } @finally { s.applying = NO; }
        s.tintChanged = NO;
        s.savedTint = nil;
    }
    if (debugPin || s.wasPinned) {
        // v1.6.97 原版 1:1: 「显示系统图标」打开时定位图标本来就常驻,
        // 恢复值不是系统隐藏值; 只有关闭开关后才交还系统显隐。
        BOOL persist = BCILocationFeatureActive();
        BOOL hidden = (debugPin || persist) ? NO : s.systemHidden;
        if (view.hidden != hidden) view.hidden = hidden;
        CGFloat alpha = (debugPin || persist) ? 1 : s.systemAlpha;
        if (fabs(view.alpha - alpha) > 0.001) view.alpha = alpha;
        CGAffineTransform transform = debugPin ? CGAffineTransformIdentity : s.nativeTransform;
        if (!CGAffineTransformEqualToTransform(view.transform, transform)) view.transform = transform;
    }
    s.wasPinned = debugPin;
    BCILocationDebugBorder(view);
    if ((view.window && BCOwningBar(view)) || !active || s.geometryActive) {
        CGRect bounds = s.nativeBounds;
        CGSize base = bounds.size;
        // v1.6.92: 调试边框只负责画框/强制显隐, 绝不参与坐标。
        // pass pin=NO -> BCILocationBase 永远走原生几何, 不再用 anchor+24 兜底,
        // 否则开着「显示边框」时滑块 X/Y 被兜底坐标覆盖, 图标停在错误位置。
        CGPoint native = active ? BCILocationBase(view, s, NO, &base) : s.nativeCenter;
        CGPoint center = active ? BCILocationCenter(view, s, native) : native;
        if (active && base.width > 0 && base.height > 0) {
            CGSize size = BCILocationSize(base);
            if (isfinite(size.width) && isfinite(size.height) && size.width > 0.5 && size.height > 0.5) bounds.size = size;
        }
        if (!CGRectEqualToRect(view.bounds, bounds)) view.bounds = bounds;
        if (!CGPointEqualToPoint(view.center, center)) {
            view.center = center;
            // v1.6.95: 记录写入时刻, 供 BCINativePoint 的动画回馈窗判定。
            s.lastGeomWrite = [NSDate date].timeIntervalSince1970;
        }
        if (active && view.window && BCOwningBar(view)) BCIRememberOutput(view, s, YES, YES);
        else s.hasOutput = s.hasSize = s.hasBarOutput = NO;
        if (active && view.window && !view.window.hidden) {
            CGSize spec = BCILocationScale();
            NSString *diag = [NSString stringWithFormat:@"location live: window=%p view=%p nativeWin=%@ center=%@ size=%@ scale=%.3f,%.3f anchor={%.2f,%.2f} hasAnchor=%d image=%d override=%d pin=%d hidden=%d preview=%d bar=%p borrowed=%d systemAlpha=%.2f visible=%@ actualHidden=%d actualAlpha=%.2f role=%@ parent=%@ tint=%@ mode=%ld build=1.7.2",
                view.window, view, NSStringFromCGPoint([view.superview convertPoint:native toView:view.window]),
                NSStringFromCGPoint([view.superview convertPoint:view.center toView:view.window]), NSStringFromCGSize(view.bounds.size),
                spec.width, spec.height, s.nativeAnchor.x, s.nativeAnchor.y, s.hasNativeAnchor,
                image != nil, image != nil && image == s.customImageCache, debugPin, s.systemHidden, image != nil && image == s.debugSymbol,
                BCOwningBar(view), s.borrowed, s.systemAlpha, NSStringFromCGRect(BCVisibleRect(view)),
                view.hidden, view.alpha, s.locationRole, NSStringFromClass(view.superview.class), iv.tintColor, (long)iv.image.renderingMode];
            if (![diag isEqual:s.lastDiag]) { s.lastDiag = diag; BCLog(diag.UTF8String); }
        } else s.lastDiag = nil;
    }
    s.geometryActive = active;
}
static void BCILocationMoved(UIView *v) {
    BCIndicatorState *s = BCIState(v);
    if (!s.location || s.applying) return;
    UIView *bar = BCOwningBar(v);
    if (s.borrowed && v.superview && v.superview != s.ownerBar) {
        s.borrowed = NO;
        s.borrowedFrom = nil;
    }
    if (bar && bar != s.ownerBar) {
        BCLocationLayout *old = BCLayout(s.ownerBar);
        if (old.standby == v) old.standby = nil;
        if (old.primary == v) old.primary = nil;
        if (old.pin == v) { old.pin = nil; s.selected = NO; }
        s.ownerBar = bar;
        s.hasBarOutput = s.hasNativeAnchor = NO;
    }
    if (!s.selected && (s.geometryActive || (bar && v.window))) BCIApply(v);
    if (BCBool(@"timeAutoFit", NO)) [[BCTimeManager shared] scheduleRefresh];
    if (!BCILocationFeatureActive() || !BCBool(@"bcIndicatorDebugBorder", NO)) return;
    BCLog([[NSString stringWithFormat:@"location pin: move view=%p bar=%p parent=%p window=%p selected=%d",v,s.ownerBar,v.superview,v.window,s.selected] UTF8String]);
    BCIQueuePins();
}
%hook _UIStatusBarImageView
// Convert the native midpoint through the actual window, including scaled parents.
- (void)setFrame:(CGRect)frame {
    BCIndicatorState *s = BCIState(self);
    if (!s || s.applying) { %orig(frame); return; }
    UIView *v = (UIView *)self;
    if (s.borrowed && s.selected && v.superview == s.ownerBar) { BCIApply(v); return; }
    CGPoint nativeMid = BCINativePoint(v, s, CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame)));
    s.nativeCenter = nativeMid;
    s.nativeBounds = (CGRect){CGPointZero, BCINativeSize(v, s, frame.size)};
    if (!BCILocationIntercept(s)) {
        s.applying = YES;
        @try { %orig(frame); } @finally { s.applying = NO; }
        BCIApply(self);
        return;
    }
    s.geometryActive = YES;
    CGPoint targetMid = BCILocationCenter((UIView *)self, s, nativeMid);
    CGSize size = BCILocationSize(s.nativeBounds.size);
    if (isfinite(size.width) && isfinite(size.height) && size.width > 0.5 && size.height > 0.5) {
        // 尺寸改变后仍以目标中心为准（origin = 中心 - size/2）
        frame.origin.x = targetMid.x - size.width / 2.0;
        frame.origin.y = targetMid.y - size.height / 2.0;
        frame.size = size;
    } else {
        frame.origin.x = targetMid.x - frame.size.width * 0.5;
        frame.origin.y = targetMid.y - frame.size.height * 0.5;
    }
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y)) { %orig(frame); return; }
    BCILocationDebugBorder(self);
    s.applying = YES;
    @try { %orig(frame); } @finally { s.applying = NO; }
    // v1.6.95: 记录写入时刻, 供 BCINativePoint 的动画回馈窗判定。
    s.lastGeomWrite = [NSDate date].timeIntervalSince1970;
    BCIRememberOutput(v, s, YES, YES);
    if (s.selected) BCIQueuePins();
}
- (void)setCenter:(CGPoint)center {
    BCIndicatorState *s = BCIState(self);
    if (!s || s.applying) { %orig(center); return; }
    UIView *v = (UIView *)self;
    if (s.borrowed && s.selected && v.superview == s.ownerBar) { BCIApply(v); return; }
    s.nativeCenter = BCINativePoint(v, s, center);
    if (!BCILocationIntercept(s)) {
        s.applying = YES;
        @try { %orig(center); } @finally { s.applying = NO; }
        BCIApply(self);
        return;
    }
    s.geometryActive = YES;
    CGPoint target = BCILocationCenter(v, s, s.nativeCenter);
    if (!isfinite(target.x) || !isfinite(target.y)) { %orig(center); return; }
    BCILocationDebugBorder(self);
    s.applying = YES;
    @try { %orig(target); } @finally { s.applying = NO; }
    // v1.6.95: 记录写入时刻, 供 BCINativePoint 的动画回馈窗判定。
    s.lastGeomWrite = [NSDate date].timeIntervalSince1970;
    BCIRememberOutput(v, s, YES, NO);
    if (s.selected) BCIQueuePins();
}
- (void)setBounds:(CGRect)bounds {
    BCIndicatorState *s = BCIState(self);
    if (!s || s.applying) { %orig(bounds); return; }
    UIView *v = (UIView *)self;
    if (s.borrowed && s.selected && v.superview == s.ownerBar) { BCIApply(v); return; }
    bounds.size = BCINativeSize(v, s, bounds.size);
    s.nativeBounds = bounds;
    if (!BCILocationIntercept(s)) {
        s.applying = YES;
        @try { %orig(bounds); } @finally { s.applying = NO; }
        BCIApply(self);
        return;
    }
    s.geometryActive = YES;
    CGSize size = BCILocationSize(bounds.size);
    if (isfinite(size.width) && isfinite(size.height) && size.width > 0.5 && size.height > 0.5)
        bounds.size = size;
    BCILocationDebugBorder(self);
    s.applying = YES;
    @try { %orig(bounds); } @finally { s.applying = NO; }
    BCIRememberOutput(v, s, NO, YES);
    if (s.selected) BCIQueuePins();
}
- (void)setImage:(UIImage *)image {
    BCIndicatorState *s = BCIState(self);
    if (!s || s.applying) { %orig(image); return; }
    // Remember nil as well: leaving debug must not revive a stale location image.
    BOOL changed = image != s.nativeImage;
    s.nativeImage = image;
    if (image) s.lastSystemImage = image;
    if (BCILocationIntercept(s)) {
        UIWindow *window = ((UIView *)self).window;
        BOOL debugPin = s.selected && window && !window.hidden && BCBool(@"bcIndicatorDebugBorder", NO);
        image = BCILocationImage(s, debugPin);
        s.imageOverridden = image != s.nativeImage;
        s.geometryActive = YES;
    }
    s.applying = YES;
    @try { %orig(image); } @finally { s.applying = NO; }
    BCILocationDebugBorder(self);
    BCIApply(self);
    if (s.location && changed) {
        if (BCIDebugPinTimer) BCIQueuePins();
        if (BCBool(@"timeAutoFit", NO)) [[BCTimeManager shared] scheduleRefresh];
    }
}
- (void)tintColorDidChange {
    %orig;
    UIView *v = (UIView *)self;
    BCIndicatorState *s = BCIState(v);
    if (s.location && !s.applying && v.window)
        BCLog([[NSString stringWithFormat:@"location tint: view=%p role=%@ tint=%@",v,s.locationRole,v.tintColor] UTF8String]);
}
- (void)setTransform:(CGAffineTransform)transform {
    BCIndicatorState *s = BCIState(self);
    if (s && !s.applying) {
        s.nativeTransform = transform;
        if (s.selected && s.wasPinned) transform = CGAffineTransformIdentity;
    }
    // Keep the latest system transform to restore when the editor closes.
    %orig(transform);
}
- (void)setHidden:(BOOL)hidden {
    BCIndicatorState *s = BCIState(self);
    if (s.location && !s.applying) {
        BOOL before = !s.systemHidden && s.systemAlpha > 0.01;
        s.systemHidden = hidden;
        BOOL after = !hidden && s.systemAlpha > 0.01;
        if (before != after)
            BCLog([[NSString stringWithFormat:@"location system visibility: view=%p visible=%d hidden=%d alpha=%.2f",self,after,hidden,s.systemAlpha] UTF8String]);
        // v1.6.97 原版 1:1: 「显示系统图标」打开时定位图标常驻显示 —— 原版在
        // 天气 app 打开几秒系统隐藏后仍持续显示蓝色定位箭头。
        if (BCILocationFeatureActive()) hidden = NO;
        if (BCIDebugPinTimer) BCIQueuePins();
    }
    %orig(hidden);
}
- (void)setAlpha:(CGFloat)alpha {
    BCIndicatorState *s = BCIState(self);
    if (s.location && !s.applying) {
        BOOL before = !s.systemHidden && s.systemAlpha > 0.01;
        s.systemAlpha = alpha;
        BOOL after = !s.systemHidden && alpha > 0.01;
        if (before != after)
            BCLog([[NSString stringWithFormat:@"location system visibility: view=%p visible=%d hidden=%d alpha=%.2f",self,after,s.systemHidden,alpha] UTF8String]);
        // v1.6.97 原版 1:1: 「显示系统图标」打开时常驻, alpha 保持 1。
        if (BCILocationFeatureActive()) alpha = 1;
        if (BCIDebugPinTimer) BCIQueuePins();
    }
    %orig(alpha);
}
- (void)didMoveToSuperview {
    %orig;
    BCILocationMoved((UIView *)self);
}
- (void)didMoveToWindow {
    %orig;
    BCILocationMoved((UIView *)self);
}
%end
%hook _UIStatusBarItem
+ (id)createItemForIdentifier:(id)identifier statusBar:(id)bar {
    id item = %orig;
    NSString *name = NSStringFromClass([item class]);
    // hook44：确认时间左右漂移是否伴随定位 item 反复创建/销毁。
    if ([name isEqualToString:@"_UIStatusBarIndicatorLocationItem"] || [name containsString:@"QuietModeItem"])
        BCLog([[NSString stringWithFormat:@"indicator item created: class=%@ id=%@", name, identifier ?: @"nil"] UTF8String]);
    BCIRegisterItem(item, bar);
    return item;
}
%end
%hook _UIStatusBarIndicatorLocationItem
- (id)prominentImageView {
    id view = %orig;
    BCITag(view,YES);
    return view;
}
%end

// 状态栏下拉手势的起点（用于判定向下位移）。
static CGPoint BCStatusBarTouchBegin = {0, 0};

%hook _UIStatusBar

- (void)layoutSubviews {
    %orig;
    // 登记会合并刷新，不在系统布局栈中同步改回文字，避免布局反馈循环。
    BCRegisterStatusBar(self);
    BCIRegisterBar(self);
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
    BCIRegisterBar(self);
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

/// 原包 0x1889c 创建 item 后经 0x47b04 绑定视图归属并写入类型标记；
/// 这里在时间 item 访问器返回处标记同一批视图，供 setCenter: hook 判定。
%hook _UIStatusBarTimeItem
// 原包 0x1be70：先系统更新，再处理自定义时间。旧实现误挂在 bar 上。
- (id)updatedDisplayItemsWithData:(id)data {
    id result = %orig;
    [[BCTimeManager shared] scheduleRefresh];
    return result;
}
- (id)shortTimeView {
    id view = %orig;
    if ([view isKindOfClass:[UILabel class]])
        objc_setAssociatedObject(view, &BCTimeViewKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return view;
}
- (id)pillTimeView {
    id view = %orig;
    if ([view isKindOfClass:[UILabel class]])
        objc_setAssociatedObject(view, &BCTimeViewKey, @2, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return view;
}
%end

%hook _UIStatusBarStringView
/// 原包 0x194ac：系统每次写色时先记下入参，再原样调用实现。
/// 这里同样不改系统 label 的颜色，只把这次颜色同步给独立画布。
- (void)setTextColor:(UIColor *)color {
    %orig;
    UILabel *source = (UILabel *)self;
    if ([objc_getAssociatedObject(source, &BCTimeViewKey) integerValue] != 1) return;
    objc_setAssociatedObject(source, &BCTimeSystemColorKey, color,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!BCBool(@"timeCustomStyle", YES)) return;
    BCTimeCanvas *canvas = objc_getAssociatedObject(source, &BCTimeCanvasKey);
    if (!canvas || !canvas.window) return;
    NSString *code = BCString(@"timeCode", @"({text=HH:mm,size=14,weight=7})");
    BCUpdateTimeCanvas(source, BCStyledTextFromCode(code, BCEffectiveTextColor(source)));
}
- (void)drawTextInRect:(CGRect)rect {
    UILabel *source = (UILabel *)self;
    BCTimeCanvas *canvas = objc_getAssociatedObject(source, &BCTimeCanvasKey);
    // 只跳过已经有挂载画布的短时间文本，不改系统占位、颜色和隐藏策略。
    if (BCBool(@"timeCustomStyle", YES) && canvas.superview == source.superview
        && canvas.window && canvas.styledText.length) return;
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    UILabel *source = (UILabel *)self;
    if ([objc_getAssociatedObject(source, &BCTimeViewKey) integerValue] != 1) return;
    if (!source.window) BCRemoveTimeCanvas(source);
    [[BCTimeManager shared] scheduleRefresh];
}
%end

/// hook35/36 只能证明局部几何写入，不能证明窗口可见性或唯一根因。
/// 当前兼容实现不再 hook 字符串视图几何，保留系统布局和相对平移；
/// 它与原包的绝对 timeframe、自绘引擎并不等价。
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
    BOOL removedCanvas = BCRemoveTimeCanvas(label);
    NSDictionary *state = objc_getAssociatedObject(label, &BCTimeNativeStateKey);
    if (!state) return removedCanvas;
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

static void BCRegisterStatusBar(id sb) {
    [[BCTimeManager shared] registerStatusBar:sb];
}

@implementation BCTimeManager {
    NSHashTable *_bars;
    BOOL _refreshScheduled;
    BOOL _refreshing;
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
    [self scheduleRefresh];
}

- (void)scheduleRefresh {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self scheduleRefresh]; });
        return;
    }
    if (_refreshScheduled) return;
    _refreshScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_refreshScheduled = NO;
        [self refreshAll];
    });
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
    id item = [self existingItemInStatusBar:statusBar className:@"_UIStatusBarTimeItem"];
    // 原包 0x489cc 的 pill 路径受 Time_showwactivity 门控且另设 IsPillview。
    // 未开启活动时间时，不把隐藏/零尺寸的 pill 当普通双行时钟写入。
    NSArray *names = BCBool(@"timeActivityView", NO)
        ? @[@"shortTimeView", @"pillTimeView"] : @[@"shortTimeView"];
    for (NSString *name in names) {
        SEL selector = NSSelectorFromString(name);
        if (![item respondsToSelector:selector]) continue;
        id view = [item performSelector:selector];
        if ([view isKindOfClass:[UILabel class]]) {
            // 与原包 0x47b04 的视图绑定等价：getter 访问之外，刷新链找到的
            // label 也补标记，保证桌面 bar 首次刷新前 setCenter 拦截即可命中。
            objc_setAssociatedObject(view, &BCTimeViewKey,
                [name isEqualToString:@"pillTimeView"] ? @2 : @1, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (![found containsObject:view]) [found addObject:view];
        }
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
    if (_refreshing) return;
    _refreshing = YES;
    @try {
        for (BCTimeCanvas *canvas in BCTimeCanvases.allObjects) {
            UILabel *source = canvas.source;
            if (!source || !source.window || !BCBool(@"timeCustomStyle", YES)) {
                if (source) BCRemoveTimeCanvas(source);
                else [canvas removeFromSuperview];
            }
        }
        // 状态栏由布局入口登记；拖动时不递归扫描所有窗口。
        [self startTimer];
        [self refreshBarsTextOnly:NO];
    } @finally {
        _refreshing = NO;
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
    if (!BCBool(@"timeCustomStyle", YES)) return;
    NSString *code = BCString(@"timeCode", @"({text=HH:mm,size=14,weight=7})");
    // 纯文本秒刷/锁屏路径只读取 string；样式路径按目标 view.textColor 单独构造属性。
    NSAttributedString *styled = BCStyledTextFromCode(code, nil);

    BOOL lockShow = BCBool(@"timeLockScreenShow", NO);
    BOOL activityShow = BCBool(@"timeActivityView", NO);

    for (id bar in [_bars allObjects]) {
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
            for (UILabel *label in [self timeLabelsInStatusBar:bar]) {
                if ([objc_getAssociatedObject(label, &BCTimeViewKey) integerValue] == 1)
                    BCUpdateTimeCanvas(label, BCStyledTextFromCode(code, BCEffectiveTextColor(label)));
                else if (activityShow) [label setText:styled.string];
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
            if ([objc_getAssociatedObject(label, &BCTimeViewKey) integerValue] != 1) {
                if (activityShow && ![label.text isEqualToString:styled.string]) [label setText:styled.string];
                continue;
            }
            BCUpdateTimeCanvas(label, BCStyledTextFromCode(code, BCEffectiveTextColor(label)));
            // 记录窗口坐标和祖先状态，不再用父坐标负值直接推断出屏。
            NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            NSTimeInterval stamp = [objc_getAssociatedObject(label, &BCTimeVisibilityStampKey) doubleValue];
            if (now - stamp >= 2.0) {
                objc_setAssociatedObject(label, &BCTimeVisibilityStampKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                NSMutableArray *ancestors = [NSMutableArray array];
                UIView *parent = label.superview;
                for (NSUInteger depth = 0; parent && depth < 8; depth++, parent = parent.superview) {
                    [ancestors addObject:[NSString stringWithFormat:@"%@ hidden=%d alpha=%.2f clip=%d bounds=%@",
                        NSStringFromClass(parent.class), parent.hidden, parent.alpha,
                        parent.clipsToBounds, NSStringFromCGRect(parent.bounds)]];
                }
                CGRect windowRect = label.window ? [label convertRect:label.bounds toView:label.window] : CGRectNull;
                NSString *state = [NSString stringWithFormat:@"window=%p hidden=%d alpha=%.2f bounds=%@ windowRect=%@ color=%@ parents=%@",
                    label.window, label.hidden, label.alpha, NSStringFromCGRect(label.bounds),
                    NSStringFromCGRect(windowRect), label.textColor, ancestors];
                if (![state isEqualToString:objc_getAssociatedObject(label, &BCTimeVisibilityKey)]) {
                    objc_setAssociatedObject(label, &BCTimeVisibilityKey, state, OBJC_ASSOCIATION_COPY_NONATOMIC);
                    BCLog([[NSString stringWithFormat:@"time visibility: process=%@ view=%p %@",
                        NSProcessInfo.processInfo.processName, label, state] UTF8String]);
                }
            }

            // 自定义宽高、背景和段落只用于画布；系统文本/字体/行数保持原生占位。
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
    // 多个 Darwin 事件在同一轮只读一次最新配置，保留拖动的最后值。
    static BOOL pending = NO;
    @synchronized (BCDefaults()) {
        if (pending) return;
        pending = YES;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @synchronized (BCDefaults()) { pending = NO; }
        [BCDefaults() synchronize];
        // v1.6.96: 记录滑块/开关写入时刻, 跑飞钳制在该窗口内豁免。
        BCLastPrefsChangeAt = [NSDate date].timeIntervalSince1970;
        BCLog([[NSString stringWithFormat:@"live time prefs: custom=%d adaptive=%d frame=(%.1f,%.1f,%.1f,%.1f)", BCBool(@"timeCustomStyle", YES), BCBool(@"timeAutoFit", NO), BCDouble(@"timeXOffset",10), BCDouble(@"timeYOffset",2), BCDouble(@"timeWidth",80), BCDouble(@"timeHeight",40)] UTF8String]);
        // 拖动只重绘自定义模块，不对每个事件执行全量原生数据刷新。
        if (!BCBool(@"timeCustomStyle", YES)) [[BCTimeManager shared] refreshNativeStatusBars];
        [[BCTimeManager shared] scheduleRefresh];
        BCIRefresh();
    });
}

static void BCRegisterPrefsObserver(void) {
    CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(center, NULL, BCPrefsChangedCallback,
        CFSTR("com.research.barcraft.prefs.changed"), NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}

%ctor {
    BCLog("hook build: 1.7.2 choose visible status-bar host (avoid alpha-zero Modern and hidden reuse-pool window); dylib loaded");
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

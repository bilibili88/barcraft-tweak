// ============================================================================
// BarCraft - 时间显示真实 Hook
//
// 机制对齐 NiceBarX（BarXSBoard.dylib）：
//   - 注入 SpringBoard，hook _UIStatusBarTimeItem
//   - createView 换成我们自己的 label，updateView: 写格式化时间
//   - NSTimer 按「每秒刷新」开关以 1s / 60s 驱动重绘
//   - 所有参数从偏好 suite com.research.barcraft.prefs 读取
//
// 全部用 runtime 查类 / 查方法，不依赖任何私有头文件，零第三方依赖。
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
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
    if (s.length != 6) return fallback;
    unsigned int rgb = 0;
    if ([[NSScanner scannerWithString:s] scanHexInt:&rgb] == NO) return fallback;
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1.0];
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
    [fmt setDateFormat:tpl ?: @"HH:mm"];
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
        NSString *v = [kv[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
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
static NSAttributedString *BCStyledTextFromCode(NSString *code) {
    NSArray *modules = BCParseCode(code);
    CGFloat lineSpacing = BCDouble(@"timeLineSpacing", 6.0);
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] init];
    for (NSDictionary *m in modules) {
        NSString *tpl = m[@"text"] ?: @"HH:mm";
        NSString *text = BCFormatTemplate(tpl);
        CGFloat size = [m[@"size"] doubleValue];
        // 系统状态栏时间约 14-15pt。默认给 14，避免安装后时间比原生明显变大。
        if (size <= 0.0) size = 14.0;
        NSInteger weight = [m[@"weight"] integerValue];
        if (weight <= 0) weight = 7;
        UIColor *color = m[@"color"] ? BCColorFromHex(m[@"color"], [UIColor whiteColor])
                                     : [UIColor whiteColor];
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
        ps.alignment = NSTextAlignmentCenter;
        [result appendAttributedString:[[NSAttributedString alloc] initWithString:text
            attributes:@{NSFontAttributeName: font,
                         NSForegroundColorAttributeName: color,
                         NSParagraphStyleAttributeName: ps}]];
    }
    return result;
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
- (NSArray *)timeLabelsInStatusBar:(id)statusBar;
- (BOOL)isTimeItem:(id)item;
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
    if (!BCBool(@"timeCustomStyle", YES)) return;
    BCRegisterStatusBar(self);
    // 布局后立刻刷新一次：系统会在布局时重建时间 label，晚于数据更新回调。
    [[BCTimeManager shared] refreshAll];
}

/// 系统每次推送新的状态栏数据时调用。这里在 %orig 之后覆盖时间 item，
/// 保证我们的文本不会被系统的更新冲掉。
- (void)updatedDisplayItemsWithData:(id)data {
    %orig;
    if (!BCBool(@"timeCustomStyle", YES)) return;
    BCRegisterStatusBar(self);
    [[BCTimeManager shared] refreshAll];
}

/// 单个 item 更新时，如果是时间项就跳过系统的原生写入（返回不调用 %orig），
/// 由我们的定时器和 refreshAll 全权接管时间显示。
- (void)applyUpdate:(id)update toDisplayItem:(id)item {
    if (BCBool(@"timeCustomStyle", YES) && [[BCTimeManager shared] isTimeItem:item]) {
        // 不调用 %orig：阻止系统把时间写回原生文本。
        return;
    }
    %orig;
}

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

#pragma mark - 状态栏管理与定时刷新

static BCTimeManager *BCTimeManagerShared = nil;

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

- (void)startTimer {
    [_timer invalidate];
    double interval = BCBool(@"timeRefreshEverySecond", NO) ? 1.0 : 60.0;
    _timer = [NSTimer scheduledTimerWithTimeInterval:interval
                                             target:self
                                           selector:@selector(refreshAll)
                                           userInfo:nil
                                            repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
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

/// 在状态栏视图树里找出时间 label：
/// 系统时间 label 的 text 是 HH:mm 形式，accessibilityIdentifier 含 Time。
/// 参考实现用 _UIStatusBarTimeItem.shortTimeDisplayIdentifier 做同样定位。
- (NSArray *)timeLabelsInStatusBar:(id)statusBar {
    NSMutableArray *found = [NSMutableArray array];
    if (![statusBar isKindOfClass:[UIView class]]) return found;
    UIView *root = (UIView *)statusBar;

    Class timeItemClass = NSClassFromString(@"_UIStatusBarTimeItem");
    NSArray *items = nil;
    if (timeItemClass != nil) {
        SEL sel = NSSelectorFromString(@"displayItems");
        if ([root respondsToSelector:sel]) items = [root performSelector:sel];
    }

    NSMutableArray *candidates = [NSMutableArray arrayWithArray:items ?: @[]];

    // 对齐 NiceBarX：用 shortTimeDisplayIdentifier / itemWithIdentifier: 精确取时间项。
    // 这里优先把时间 item 的 view 放进候选，避免整棵 view tree 里误命中锁屏大字。
    Class timeItem = NSClassFromString(@"_UIStatusBarTimeItem");
    if (timeItem != nil) {
        SEL shortSel = NSSelectorFromString(@"shortTimeDisplayIdentifier");
        if ([timeItem respondsToSelector:shortSel]) {
            #pragma clang diagnostic push
            #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            id shortIdent = [timeItem performSelector:shortSel];
            #pragma clang diagnostic pop
            SEL itemSel = NSSelectorFromString(@"itemWithIdentifier:");
            if (shortIdent != nil && [root respondsToSelector:itemSel]) {
                #pragma clang diagnostic push
                #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                id exact = [root performSelector:itemSel withObject:shortIdent];
                #pragma clang diagnostic pop
                if (exact != nil) [candidates insertObject:exact atIndex:0];
            }
        }
    }
    [candidates addObject:root];

    for (id obj in candidates) {
        UIView *v = [obj isKindOfClass:[UIView class]] ? (UIView *)obj : nil;
        if (v != nil) {
            [self collectLabelsFrom:v into:found];
            continue;
        }
        SEL viewSel = NSSelectorFromString(@"view");
        if ([obj respondsToSelector:viewSel]) {
            UIView *iv = [obj performSelector:viewSel];
            if ([iv isKindOfClass:[UIView class]]) [self collectLabelsFrom:iv into:found];
        }
    }
    return found;
}

/// 对齐原包（BarXSBoard）的匹配方式：原包全部用精确 identifier/类名匹配
/// （0x485b4 isEqualToString:@"_UIStatusBarCellularCondensedItem"、
/// shortTimeView/serviceNameView/pillTimeView 精确取值），绝不按文本猜测。
/// 原实现「文本含冒号且≤12字符就当时间 label」会误命中锁屏大时钟、
/// 毛玻璃效果视图内的 label，对这些视图写样式会触发 UIKit 布局断言崩安全模式。
/// 因此：只收 accessibilityIdentifier 或类名精确含 Time 的 UILabel，
/// 且不进入毛玻璃/效果视图容器（原包同样不碰）。
- (void)collectLabelsFrom:(UIView *)view into:(NSMutableArray *)out {
    NSString *cn = NSStringFromClass([view class]);
    // 毛玻璃 / 效果视图：原包不递归进入，锁屏背景效果 label 写入必崩
    if ([cn rangeOfString:@"Backdrop" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [cn rangeOfString:@"Effect" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return;
    }
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *ident = view.accessibilityIdentifier ?: @"";
        BOOL isTime = ([ident rangeOfString:@"Time" options:NSCaseInsensitiveSearch].location != NSNotFound);
        if (!isTime) {
            // 类名精确匹配：系统时间视图载体 _UIStatusBarTimeString / _UIStatusBarTimeItem
            isTime = ([cn rangeOfString:@"TimeString" options:NSCaseInsensitiveSearch].location != NSNotFound);
        }
        if (isTime && ![out containsObject:view]) [out addObject:view];
    }
    for (UIView *sub in view.subviews) [self collectLabelsFrom:sub into:out];
}

- (void)refreshAll {
    // 原包所有时间更新都在主线程执行（sectimeupdate: / updatetimebysecond_action:
    // 均由主线程 hook 链或主 runloop 的 NSTimer 回调进入）。
    // Darwin notify 回调线程直接刷 UI 会崩安全模式，这里统一跳主队列。
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshAll]; });
        return;
    }
    if (!BCBool(@"timeCustomStyle", YES)) return;

    // 每秒 / 每分钟开关变化时重建定时器
    NSTimeInterval want = BCBool(@"timeRefreshEverySecond", NO) ? 1.0 : 60.0;
    if (fabs(_timer.timeInterval - want) > 0.1) [self startTimer];

    NSString *code = BCString(@"timeCode", @"({text=HH:mm,size=14,weight=7})");
    NSAttributedString *styled = BCStyledTextFromCode(code);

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

        for (UILabel *label in [self timeLabelsInStatusBar:bar]) {
            // 埋点：下次崩溃时日志可直接定位是哪一个写入阶段
            static NSInteger logCount = 0;
            if (logCount < 40) {
                logCount++;
                BCLog("style write: home label");
            }
            label.attributedText = styled;

            // 默认完全保留系统 label 的原生 bounds / center，不再强制撑成 80x40。
            // 只有用户显式调过位置或宽高（偏好里确实存过对应键）才改，避免安装后时间变大。
            CGFloat x = BCDouble(@"timeXOffset", 0.0);
            CGFloat y = BCDouble(@"timeYOffset", 0.0);
            if (x != 0.0 || y != 0.0) {
                label.transform = CGAffineTransformMakeTranslation(x, y);
            }

            // 用「值是否偏离默认」判断，而不是键是否存在：面板「存档」会把默认值
            // 也写进偏好，若用键存在判断，默认 80x40 会被重新应用、时间又被撑大。
            CGFloat w = BCDouble(@"timeWidth", 80.0);
            CGFloat h = BCDouble(@"timeHeight", 40.0);
            if (fabs(w - 80.0) > 0.5 || fabs(h - 40.0) > 0.5) {
                if (w < 20.0) w = 20.0;
                if (h < 12.0) h = 12.0;
                label.bounds = CGRectMake(0, 0, w, h);
            }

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

            // 水平自动适应：宽度按内容自适应，忽略面板里的固定宽度
            if (BCBool(@"timeAutoFit", NO)) {
                CGSize fit = [label sizeThatFits:CGSizeMake(CGFLOAT_MAX, 120.0)];
                label.bounds = CGRectMake(0, 0, MAX(20.0, fit.width),
                                          CGRectGetHeight(label.bounds) > 0.0
                                              ? CGRectGetHeight(label.bounds) : 40.0);
            }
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

/// 锁屏 / 活动视图场景专用：对齐原包 getstatusbar: -> items 字典 -> view 的
/// 精确取值路径（BarXSBoard 0x143578 block），只做 setText: 纯 NSString：
///   - shortTimeView（时间 item view）：setText 样式文本
///   - serviceNameView（运营商 item view，原包 0x48530 语义）：setText 时间
/// 精确路径取不到时才退化到 identifier 匹配（同样只 setText，无样式写入）。
- (void)applyTextOnlyToBar:(id)statusBar text:(NSAttributedString *)styled {
    if (![statusBar isKindOfClass:[UIView class]]) return;
    UIView *root = (UIView *)statusBar;
    NSString *txt = [styled string];
    SEL viewSel = NSSelectorFromString(@"view");
    SEL itemSel = NSSelectorFromString(@"itemWithIdentifier:");
    BOOL hit = NO;

    // 精确路径：_UIStatusBarTimeItem.shortTimeDisplayIdentifier -> item -> view
    Class timeItem = NSClassFromString(@"_UIStatusBarTimeItem");
    if (timeItem != nil && [root respondsToSelector:itemSel]) {
        SEL shortSel = NSSelectorFromString(@"shortTimeDisplayIdentifier");
        if ([timeItem respondsToSelector:shortSel]) {
            id shortIdent = [timeItem performSelector:shortSel];
            if (shortIdent != nil) {
                id exactItem = [root performSelector:itemSel withObject:shortIdent];
                if ([exactItem respondsToSelector:viewSel]) {
                    UIView *v = [exactItem performSelector:viewSel];
                    if ([v isKindOfClass:[UILabel class]]) {
                        [(UILabel *)v setText:txt];
                        hit = YES;
                    }
                }
            }
        }
    }

    // 运营商 item（原包 0x48530 serviceNameView 语义）：锁屏把运营商文本替换成时间。
    // 系统 item identifier 为 serviceNameView；同时尝试遍历 displayItems 里
    // identifier 含 Service 的 item，覆盖不同 iOS 版本的命名差异。
    if ([root respondsToSelector:itemSel]) {
        id svcItem = [root performSelector:itemSel withObject:@"serviceNameView"];
        if ([svcItem respondsToSelector:viewSel]) {
            UIView *v = [svcItem performSelector:viewSel];
            if ([v isKindOfClass:[UILabel class]]) [(UILabel *)v setText:txt];
        }
        SEL itemsSel = NSSelectorFromString(@"displayItems");
        if ([root respondsToSelector:itemsSel]) {
            NSArray *items = [root performSelector:itemsSel];
            for (id it in items ?: @[]) {
                SEL identSel = NSSelectorFromString(@"displayIdentifier");
                if (![it respondsToSelector:identSel]) continue;
                id ident = [it performSelector:identSel];
                if (![ident isKindOfClass:[NSString class]]) continue;
                if ([ident rangeOfString:@"Service" options:NSCaseInsensitiveSearch].location == NSNotFound)
                    continue;
                if ([it respondsToSelector:viewSel]) {
                    UIView *v = [it performSelector:viewSel];
                    if ([v isKindOfClass:[UILabel class]]) [(UILabel *)v setText:txt];
                }
            }
        }
    }

    // 兜底：精确 item 路径没拿到时间视图时，用 identifier 匹配（只 setText）
    if (!hit) {
        NSMutableArray *labels = [NSMutableArray array];
        [self collectLabelsFrom:root into:labels];
        for (UILabel *l in labels) [l setText:txt];
    }
    BCLog("lock/activity text-only refresh done");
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
        BCLog("prefs changed -> main thread refresh");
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
    BCLog("hook build: dylib loaded");
    BCRegisterPrefsObserver();
    // 启动定时管理器：_UIStatusBar 出现后会注册进来，由定时器统一刷新时间
    (void)[BCTimeManager shared];
    BCLog("BCTimeManager started");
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

// ============================================================
// BCSpringBoardOverlay.m
// 原创：SpringBoard 主窗口覆盖层
// 说明：
//   - APP 图标通过 UIImage 私有方法 + LSApplicationProxy 双路径获取，
//     任一路径失败则跳过该图标，不会崩溃。
//   - 「点击打开应用」通过 LSApplicationWorkspace 实现，@try 保护。
//   - 手势动作只使用稳定可回退的私有接口，失败静默。
// ============================================================

#import "BCSpringBoardOverlay.h"
#import "BCPreferences.h"
#import "BCWeatherManager.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <CoreLocation/CoreLocation.h>

// 覆盖层视图 tag（避免与系统视图冲突）
static NSInteger const kBCOverlayNotchTag      = 0x42434E31; // "BCN1"
static NSInteger const kBCOverlayIconsTag      = 0x42434931; // "BCI1"
static NSInteger const kBCOverlayCornerTag     = 0x42434331; // "BCC1"
static NSInteger const kBCOverlayStatusBarTag  = 0x42435331; // "BCS1"
static NSInteger const kBCOverlayTransientTag  = 0x42435431; // "BCT1"

// 统一动作编号：plist 里点击/滑动都填 1 或 2，按来源重映射到不同编号
static NSInteger const kBCActionRefresh        = 1; // 刷新状态栏（点击 1）
static NSInteger const kBCActionBatteryDetail  = 2; // 显示电池详情（点击 2）
static NSInteger const kBCActionAppearance     = 3; // 切换深浅色（滑动 1 -> 3）
static NSInteger const kBCActionWeather        = 4; // 显示天气（滑动 2 -> 4）

// 图标点击手势上挂的 bundle id
static char kBCBundleIDKey;

#pragma mark - 工具函数

/// 获取应用图标：优先 UIImage 私有方法，回退 LSApplicationProxy 图标文件
static UIImage *BCAppIconImage(NSString *bundleID) {
    if (bundleID.length == 0) return nil;

    Class uiCls = [UIImage class];
    SEL iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:");
    if ([uiCls respondsToSelector:iconSel]) {
        UIImage *image = ((UIImage *(*)(id, SEL, NSString *, NSInteger))objc_msgSend)(uiCls, iconSel, bundleID, 0);
        if (image) return image;
    }

    // 回退：LSApplicationProxy -> iconsDictionary -> 容器内 png
    @try {
        Class proxyCls = NSClassFromString(@"LSApplicationProxy");
        if (!proxyCls) return nil;
        id proxy = [proxyCls performSelector:NSSelectorFromString(@"applicationProxyForIdentifier:")
                                  withObject:bundleID];
        if (!proxy) return nil;

        NSDictionary *icons = [proxy valueForKey:@"iconsDictionary"];
        NSDictionary *primary = icons[@"PrimaryIcon"] ?: icons;
        NSArray *files = primary[@"Files"];
        NSURL *container = [proxy valueForKey:@"bundleContainerURL"];
        if (![container isKindOfClass:[NSURL class]] || files.count == 0) return nil;

        UIImage *best = nil;
        for (NSString *file in files) {
            if (![file isKindOfClass:[NSString class]] || ![file hasSuffix:@".png"]) continue;
            NSString *path = [container.path stringByAppendingPathComponent:file];
            UIImage *image = [UIImage imageWithContentsOfFile:path];
            if (image && image.size.width > best.size.width) best = image;
        }
        return best;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

/// 通过 LSApplicationWorkspace 打开应用（点击图标时）
static void BCOpenApplication(NSString *bundleID) {
    if (bundleID.length == 0) return;
    @try {
        Class workspaceCls = NSClassFromString(@"LSApplicationWorkspace");
        if (!workspaceCls) return;
        id workspace = [workspaceCls performSelector:NSSelectorFromString(@"defaultWorkspace")];
        SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
        if (workspace && [workspace respondsToSelector:openSel]) {
            [workspace performSelector:openSel withObject:bundleID];
        }
    } @catch (__unused NSException *exception) {
        // 打开失败静默
    }
}

/// 刷新状态栏：重发偏好刷新通知 + 覆盖层重载 + 天气立即刷新
static void BCRefreshStatusBar(void) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR("com.research.barcraft.prefs/ReloadPrefs"),
                                         NULL, NULL, YES);
    [[BCSpringBoardOverlay sharedInstance] reload];
    [[BCWeatherManager sharedInstance] refreshNow];
}

/// 读取电池信息文本（UIDevice 公开 API）
static NSString *BCBatteryDetailText(void) {
    UIDevice *device = [UIDevice currentDevice];
    device.batteryMonitoringEnabled = YES;
    NSInteger percent = 0;
    if (device.batteryLevel >= 0) {
        percent = (NSInteger)(device.batteryLevel * 100.0 + 0.5);
    }
    NSString *stateText = @"";
    switch (device.batteryState) {
        case UIDeviceBatteryStateCharging:  stateText = @"（充电中）"; break;
        case UIDeviceBatteryStateFull:      stateText = @"（已充满）"; break;
        default: break;
    }
    return [NSString stringWithFormat:@"🔋 电池 %ld%%%@", (long)percent, stateText];
}

#pragma mark - 主实现

@interface BCSpringBoardOverlay ()
@property (nonatomic, weak) UIWindow *installedWindow;
@property (nonatomic, assign) CGFloat installedStatusBarHeight;
@property (nonatomic, strong) NSTimer *transientTimer;
@end

@implementation BCSpringBoardOverlay

+ (instancetype)sharedInstance {
    static BCSpringBoardOverlay *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

#pragma mark - 安装

- (void)installWithWindow:(UIWindow *)window statusBarHeight:(CGFloat)statusBarHeight {
    if (!window) return;

    if (self.installedWindow == window) {
        self.installedStatusBarHeight = statusBarHeight;
        [self reload];
        return;
    }

    // 换窗口时把旧覆盖层清掉
    if (self.installedWindow) {
        for (UIView *subview in self.installedWindow.subviews) {
            NSInteger tag = subview.tag;
            if (tag == kBCOverlayNotchTag || tag == kBCOverlayIconsTag ||
                tag == kBCOverlayCornerTag || tag == kBCOverlayStatusBarTag ||
                tag == kBCOverlayTransientTag) {
                [subview removeFromSuperview];
            }
        }
    }

    self.installedWindow = window;
    self.installedStatusBarHeight = statusBarHeight;

    CGFloat height = MAX(20.0, statusBarHeight);

    // 1) 隐藏刘海覆盖块
    UIView *notchCover = [[UIView alloc] initWithFrame:CGRectZero];
    notchCover.tag = kBCOverlayNotchTag;
    notchCover.backgroundColor = [UIColor blackColor];
    notchCover.userInteractionEnabled = NO;
    notchCover.hidden = YES;
    [window addSubview:notchCover];

    // 2) APP 图标容器
    UIView *iconsView = [[UIView alloc] initWithFrame:CGRectZero];
    iconsView.tag = kBCOverlayIconsTag;
    iconsView.backgroundColor = [UIColor clearColor];
    [window addSubview:iconsView];

    // 3) 右上角手势区（单击/双击/长按）
    UIView *cornerView = [[UIView alloc] initWithFrame:CGRectZero];
    cornerView.tag = kBCOverlayCornerTag;
    cornerView.backgroundColor = [UIColor clearColor];
    cornerView.userInteractionEnabled = YES;
    [window addSubview:cornerView];
    [BCSpringBoardOverlay addTapRecognizersToView:cornerView];

    // 4) 状态栏左右滑手势区（全宽）
    UIView *statusBarView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, window.bounds.size.width, height)];
    statusBarView.tag = kBCOverlayStatusBarTag;
    statusBarView.backgroundColor = [UIColor clearColor];
    statusBarView.userInteractionEnabled = YES;
    [window addSubview:statusBarView];
    [BCSpringBoardOverlay addSwipeRecognizersToView:statusBarView];

    // 5) 临时提示标签
    UILabel *transientLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    transientLabel.tag = kBCOverlayTransientTag;
    transientLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    transientLabel.textColor = [UIColor whiteColor];
    transientLabel.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.75];
    transientLabel.layer.cornerRadius = 8.0;
    transientLabel.layer.masksToBounds = YES;
    transientLabel.textAlignment = NSTextAlignmentCenter;
    transientLabel.hidden = YES;
    transientLabel.userInteractionEnabled = NO;
    [window addSubview:transientLabel];

    [self reload];
}

#pragma mark - 手势识别器

+ (void)addTapRecognizersToView:(UIView *)view {
    UITapGestureRecognizer *single = [[UITapGestureRecognizer alloc] initWithTarget:[BCSpringBoardOverlay sharedInstance]
                                                                             action:@selector(onCornerSingleTap:)];
    single.numberOfTapsRequired = 1;
    single.cancelsTouchesInView = NO;
    [view addGestureRecognizer:single];

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:[BCSpringBoardOverlay sharedInstance]
                                                                                action:@selector(onCornerDoubleTap:)];
    doubleTap.numberOfTapsRequired = 2;
    doubleTap.cancelsTouchesInView = NO;
    [view addGestureRecognizer:doubleTap];
    [single requireGestureRecognizerToFail:doubleTap];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:[BCSpringBoardOverlay sharedInstance]
                                                                                             action:@selector(onCornerLongPress:)];
    longPress.minimumPressDuration = 0.8;
    longPress.cancelsTouchesInView = NO;
    [view addGestureRecognizer:longPress];
}

+ (void)addSwipeRecognizersToView:(UIView *)view {
    UISwipeGestureRecognizer *swipeLeft = [[UISwipeGestureRecognizer alloc] initWithTarget:[BCSpringBoardOverlay sharedInstance]
                                                                                     action:@selector(onStatusBarSwipeLeft:)];
    swipeLeft.direction = UISwipeGestureRecognizerDirectionLeft;
    swipeLeft.cancelsTouchesInView = NO;
    [view addGestureRecognizer:swipeLeft];

    UISwipeGestureRecognizer *swipeRight = [[UISwipeGestureRecognizer alloc] initWithTarget:[BCSpringBoardOverlay sharedInstance]
                                                                                      action:@selector(onStatusBarSwipeRight:)];
    swipeRight.direction = UISwipeGestureRecognizerDirectionRight;
    swipeRight.cancelsTouchesInView = NO;
    [view addGestureRecognizer:swipeRight];
}

#pragma mark - 手势回调

- (void)onCornerSingleTap:(UITapGestureRecognizer *)recognizer {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    [self runAction:prefs.gestureSingleTopRight fromSwipe:NO];
}

- (void)onCornerDoubleTap:(UITapGestureRecognizer *)recognizer {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    [self runAction:prefs.gestureDoubleTopRight fromSwipe:NO];
}

- (void)onCornerLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) return;
    BCPreferences *prefs = [BCPreferences sharedInstance];
    [self runAction:prefs.gestureLongTopRight fromSwipe:NO];
}

- (void)onStatusBarSwipeLeft:(UISwipeGestureRecognizer *)recognizer {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    [self runAction:prefs.gestureStatusLeft fromSwipe:YES];
}

- (void)onStatusBarSwipeRight:(UISwipeGestureRecognizer *)recognizer {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    [self runAction:prefs.gestureStatusRight fromSwipe:YES];
}

#pragma mark - 动作分发

- (void)runAction:(NSInteger)action fromSwipe:(BOOL)fromSwipe {
    if (fromSwipe) {
        if (action == 1) action = kBCActionAppearance;
        else if (action == 2) action = kBCActionWeather;
    }
    switch (action) {
        case kBCActionRefresh:
            BCRefreshStatusBar();
            [self showTransientText:@"BarCraft：状态栏已刷新"];
            break;
        case kBCActionBatteryDetail:
            [self showTransientText:BCBatteryDetailText()];
            break;
        case kBCActionAppearance: {
            BCPreferences *prefs = [BCPreferences sharedInstance];
            BOOL next = !prefs.useSeparateAppearance;
            [prefs writeObject:@(next) forKey:@"useSeparateAppearance"];
            [self showTransientText:next ? @"BarCraft：深浅色分离 已开启" : @"BarCraft：深浅色分离 已关闭"];
            BCRefreshStatusBar();
            break;
        }
        case kBCActionWeather: {
            BCWeatherManager *weather = [BCWeatherManager sharedInstance];
            weather.showWeatherNow = !weather.showWeatherNow;
            if (weather.showWeatherNow) [weather refreshNow];
            [[NSNotificationCenter defaultCenter] postNotificationName:BCWeatherDidUpdateNotification
                                                                object:nil
                                                              userInfo:nil];
            break;
        }
        default:
            break;
    }
}

#pragma mark - 临时提示

- (void)showTransientText:(NSString *)text {
    if (text.length == 0) return;
    UILabel *label = self.transientLabel;
    if (!label) return;

    label.text = text;
    label.hidden = NO;
    [label sizeToFit];
    CGRect frame = CGRectMake(0, 0, CGRectGetWidth(label.frame) + 24.0, 30.0);
    UIWindow *window = self.installedWindow;
    if (!window) return;
    frame.origin.x = (window.bounds.size.width - CGRectGetWidth(frame)) / 2.0;
    frame.origin.y = MAX(24.0, self.installedStatusBarHeight) + 10.0;
    label.frame = frame;

    [self.transientTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.transientTimer = [NSTimer timerWithTimeInterval:3.0
                                                  target:self
                                                selector:@selector(hideTransientLabel)
                                                userInfo:nil
                                                 repeats:NO];
    [[NSRunLoop mainRunLoop] addTimer:self.transientTimer forMode:NSRunLoopCommonModes];
}

- (void)hideTransientLabel {
    UILabel *label = self.transientLabel;
    label.hidden = YES;
    self.transientTimer = nil;
}

- (UILabel *)transientLabel {
    return (UILabel *)[self.installedWindow viewWithTag:kBCOverlayTransientTag];
}

#pragma mark - 布局刷新

- (void)reload {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    UIWindow *window = self.installedWindow;
    if (!window || !prefs.enabled) return;

    CGFloat windowWidth = window.bounds.size.width;
    CGFloat height = MAX(20.0, self.installedStatusBarHeight);

    // 1) 隐藏刘海
    UIView *notchCover = [window viewWithTag:kBCOverlayNotchTag];
    if (notchCover) {
        notchCover.hidden = !prefs.utilityHideNotch;
        if (prefs.utilityHideNotch) {
            CGFloat width = MIN(MAX(height * 2.5, 110.0), 220.0);
            notchCover.frame = CGRectMake((windowWidth - width) / 2.0, 0, width, height);
        }
    }

    // 2) APP 图标行
    [self reloadIconsView:[window viewWithTag:kBCOverlayIconsTag] prefs:prefs];

    // 3) 手势区
    BOOL gestureDisabled = prefs.gestureDisableGroup || !prefs.enabled;
    UIView *cornerView = [window viewWithTag:kBCOverlayCornerTag];
    if (cornerView) {
        CGFloat zoneWidth = prefs.gestureChangeTouchArea && prefs.gestureTouchWidth > 0
                            ? prefs.gestureTouchWidth : 30.0;
        cornerView.frame = CGRectMake(windowWidth - zoneWidth, 0, zoneWidth, height);
        cornerView.hidden = gestureDisabled;
    }
    UIView *statusBarView = [window viewWithTag:kBCOverlayStatusBarTag];
    if (statusBarView) {
        statusBarView.frame = CGRectMake(0, 0, windowWidth, height);
        statusBarView.hidden = gestureDisabled;
    }

    // 4) 临时提示随高度修正位置
    UILabel *transient = [self transientLabel];
    if (transient && !transient.hidden) {
        CGRect frame = transient.frame;
        frame.origin.y = MAX(24.0, height) + 10.0;
        frame.origin.x = (windowWidth - CGRectGetWidth(frame)) / 2.0;
        transient.frame = frame;
    }
}

#pragma mark - 图标行

- (void)reloadIconsView:(UIView *)iconsView prefs:(BCPreferences *)prefs {
    if (!iconsView) return;

    BOOL showIcons = prefs.appIconEnabled && !prefs.appIconHidden && prefs.enabled;
    iconsView.hidden = !showIcons;
    if (!showIcons) return;

    // 解析自定应用列表：逗号/中文逗号/空白分隔，只保留含 "." 的 bundle id
    NSMutableArray<NSString *> *bundleIDs = [NSMutableArray array];
    NSString *list = [prefs.appIconCustomApps stringByReplacingOccurrencesOfString:@"，" withString:@","];
    for (NSString *token in [list componentsSeparatedByCharactersInSet:
                             [NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        NSString *trimmed = [token stringByTrimmingCharactersInSet:
                             [NSCharacterSet characterSetWithCharactersInString:@","]];
        if (trimmed.length > 0 && [trimmed containsString:@"."]) {
            [bundleIDs addObject:trimmed];
        }
    }
    if (bundleIDs.count == 0) {
        iconsView.hidden = YES;
        return;
    }

    CGFloat iconSize = prefs.appIconSize > 0 ? prefs.appIconSize : 16.0;
    CGFloat spacing = prefs.appIconSpacing > 0 ? prefs.appIconSpacing : 5.0;
    BOOL vertical = prefs.appIconVertical;
    CGFloat containerHeight = vertical ? bundleIDs.count * iconSize + (bundleIDs.count - 1) * spacing
                                       : iconSize;
    CGFloat containerWidth = vertical ? iconSize
                                      : bundleIDs.count * iconSize + (bundleIDs.count - 1) * spacing;
    CGFloat x = prefs.appIconXOffset;
    CGFloat y = prefs.appIconYOffset > 0 ? prefs.appIconYOffset : 0;

    iconsView.frame = CGRectMake(x, y, containerWidth, containerHeight);

    // 模块背景
    NSString *bgHex = prefs.appIconModuleBGColor;
    if (bgHex.length > 0) {
        UIColor *bg = [BCPreferences colorFromHex:bgHex fallback:[UIColor clearColor]];
        CGFloat alpha = prefs.appIconAlpha > 0 ? prefs.appIconAlpha : 1.0;
        iconsView.backgroundColor = [bg colorWithAlphaComponent:alpha];
    } else {
        iconsView.backgroundColor = [UIColor clearColor];
    }
    if (prefs.appIconCornerRadius > 0) {
        iconsView.layer.cornerRadius = prefs.appIconCornerRadius;
        iconsView.layer.masksToBounds = YES;
    } else {
        iconsView.layer.cornerRadius = 0.0;
        iconsView.layer.masksToBounds = NO;
    }

    // 清掉旧图标，重建
    for (UIView *subview in iconsView.subviews) [subview removeFromSuperview];
    iconsView.userInteractionEnabled = prefs.appIconTapToOpen;

    for (NSUInteger i = 0; i < bundleIDs.count; i++) {
        NSString *bundleID = bundleIDs[i];
        UIImage *image = BCAppIconImage(bundleID);
        UIImageView *iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        iconView.image = image;
        iconView.contentMode = UIViewContentModeScaleAspectFit;
        iconView.layer.cornerRadius = 3.0;
        iconView.layer.masksToBounds = YES;

        if (vertical) {
            iconView.frame = CGRectMake(0, i * (iconSize + spacing), iconSize, iconSize);
        } else {
            iconView.frame = CGRectMake(i * (iconSize + spacing), 0, iconSize, iconSize);
        }

        if (prefs.appIconTapToOpen) {
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                                  action:@selector(onAppIconTapped:)];
            tap.cancelsTouchesInView = YES;
            objc_setAssociatedObject(tap, &kBCBundleIDKey, bundleID, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [iconView addGestureRecognizer:tap];
            iconView.userInteractionEnabled = YES;
        }
        [iconsView addSubview:iconView];
    }
}

- (void)onAppIconTapped:(UITapGestureRecognizer *)recognizer {
    NSString *bundleID = objc_getAssociatedObject(recognizer, &kBCBundleIDKey);
    BCOpenApplication(bundleID);
}

@end

// ============================================================================
// BCUtilityHooks.x - 实用功能 Hook（只保留原包可验证且逻辑正确的入口）
//
// 审计结论（output/audit_selectors.py）：
//   v1.3.7 里 14 个 selector 在 NiceBarX 原包中不存在，是推测出来的，
//   既不会生效也不该注入 SpringBoard；另有 4 个纯透传 hook 无任何作用。
//   本版本只保留类名 + selector 都能在原包中核对到、且语义正确的入口。
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>

static NSString *const BCUtilitySuite = @"com.research.barcraft.prefs";

static BOOL BCUFlag(NSString *key) {
    static NSUserDefaults *defaults = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:BCUtilitySuite];
    });
    id value = [defaults objectForKey:key];
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    return [(NSNumber *)value boolValue];
}

#pragma mark - 桌面视图开关

%hook SBSearchScrollView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"DISABLE_PULL_SEARCH")) hidden = YES;
    %orig(hidden);
}
%end

%hook SBIconListPageControl
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"HIDE_PAGE_LIST_VIEW")) hidden = YES;
    %orig(hidden);
}
%end

%hook SBHomeGrabberView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"ntl_hidebtmbar")) hidden = YES;
    %orig(hidden);
}
%end

// 原包 1:1 对齐：禁用左上角返回按钮（英文面板 Hide Breadcrumbs）。
// BarXSBoard.dylib arm64：
//   0x30874  NSClassFromString("SBDeviceApplicationSceneStatusBarBreadcrumbProvider")
//   0x30884  SEL _shouldAddBreadcrumbToActivatingSceneEntity:sceneHandle:withTransitionContext:
//   0x3089c  MSHookMessageEx(cls, sel, imp=0x370ec, old=&0x40d5c8)
//   0x371b8  读 stControl.shared.ntl_hidebackapp
//   跳转表 0x37c898：索引0 -> 0x371f8 调用原实现；索引1 -> 0x37228 返回 NO
// 因此开关开启时不调用原实现，直接返回 NO，不是隐藏 view 或改 frame。
__attribute__((used)) static const char BCUBreadcrumbMarker[] = "BCU breadcrumb hook: ntl_hidebackapp";
%hook SBDeviceApplicationSceneStatusBarBreadcrumbProvider
- (BOOL)_shouldAddBreadcrumbToActivatingSceneEntity:(id)entity
                                        sceneHandle:(id)handle
                               withTransitionContext:(id)context {
    if (BCUFlag(@"ntl_hidebackapp")) return NO;
    return %orig;
}
%end

%hook SBEmptyButtonView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"ntl_hidelockscreenrtbar")) hidden = YES;
    %orig(hidden);
}
%end

%hook SBFolderBackgroundView
- (void)setAlpha:(CGFloat)alpha {
    if (BCUFlag(@"ntl_fdalpzero")) alpha = 0.0;
    %orig(alpha);
}
%end

%hook SBDockView
- (void)setAlpha:(CGFloat)alpha {
    if (BCUFlag(@"ntl_dockalphazero")) alpha = 0.0;
    %orig(alpha);
}
%end

#pragma mark - 负一屏 / 资源库 / 粘贴提示
//
// 这三项按原包 BarXSBoard.dylib 的真实实现迁移到 BCSystemHooks.m：
//   - 原包 hook 的是 spotlightPresenterAllowsPullToSearch: / isAppLibrarySupported
//     / allowsHomeScreenOverlay / SBHLibraryOverscrollViewController.init，
//     而不是隐藏 viewDidLoad 的视图（原包没有这两处 viewDidLoad hook）。
//   - 粘贴提示走 SBAlertItemsController + _alertSource=="pasted" 判定。
// 见 BCSystemHooks.m 内的反汇编地址注释。

#pragma mark - 预计充电时间（showcgtime）

// 原包偏好面板标签键 SHOW_CHARGE_TIME，实际写入 stControl 的键是 showcgtime：
// NiceBarX 二进制中 "showcgtime\0SHOW_CHARGE_TIME" 相邻，run time 侧读前者。
// 文案按原包本地化串 LS_FULL_CHARGED / LS_DISCHARGING_STATE /
// LS_TIME_FULL_CHARGED_MIN / LS_TIME_FULL_CHARGED / LS_MORE_THAN_24HOURS。
// 公开 API 不提供 W/mA，故不伪造功率数值，只保留时间语义。
__attribute__((used)) static const char BCUChargeTimeMarker[] = "BCU charge time hook: showcgtime";
static NSInteger const BCUChargeLabelTag = 0x42434354;

static NSString *BCUChargeTimeText(void) {
    UIDevice *device = [UIDevice currentDevice];
    device.batteryMonitoringEnabled = YES;
    if (device.batteryState == UIDeviceBatteryStateFull) return @"电池已完全充满";
    if (device.batteryState != UIDeviceBatteryStateCharging) return @"电池处于放电状态";
    CGFloat level = device.batteryLevel;
    if (level < 0.0) return @"";
    NSInteger minutes = (NSInteger)((1.0 - level) * 120.0 + 0.5);
    if (minutes <= 0) return @"电池已完全充满";
    if (minutes > 24 * 60) return @"预计充满需超过24小时";
    if (minutes < 60) return [NSString stringWithFormat:@"预计充满还需%ld分钟", (long)minutes];
    return [NSString stringWithFormat:@"预计充满还需%ld小时 %ld分钟",
            (long)(minutes / 60), (long)(minutes % 60)];
}

static BOOL BCULockScreenVisible(void) {
    Class manager = NSClassFromString(@"SBLockScreenManager");
    if (manager == Nil) return YES;
    id shared = [manager performSelector:NSSelectorFromString(@"sharedInstance")];
    SEL locked = NSSelectorFromString(@"isUILocked");
    if (!shared || ![shared respondsToSelector:locked]) return YES;
    return ((BOOL (*)(id, SEL))objc_msgSend)(shared, locked);
}

@interface BCChargeTimeController : NSObject
@property (nonatomic, strong) NSTimer *timer;
+ (instancetype)shared;
- (void)install;
- (void)update;
@end

@implementation BCChargeTimeController
+ (instancetype)shared {
    static BCChargeTimeController *instance = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[self alloc] init]; });
    return instance;
}

- (void)install {
    if (self.timer) return;
    self.timer = [NSTimer timerWithTimeInterval:5.0
                                         target:self
                                       selector:@selector(update)
                                       userInfo:nil
                                        repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self update];
}

- (void)update {
    UIWindow *window = [UIApplication sharedApplication].keyWindow;
    if (!window) return;
    BOOL enabled = BCUFlag(@"showcgtime") && BCULockScreenVisible();
    NSString *text = enabled ? BCUChargeTimeText() : nil;
    UILabel *label = (UILabel *)[window viewWithTag:BCUChargeLabelTag];
    if (text.length == 0) {
        if (label) [label removeFromSuperview];
        return;
    }
    if (!label) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.tag = BCUChargeLabelTag;
        label.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        label.textColor = [UIColor whiteColor];
        label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.55];
        label.layer.cornerRadius = 6.0;
        label.layer.masksToBounds = YES;
        label.userInteractionEnabled = NO;
        [window addSubview:label];
    }
    label.text = text;
    [label sizeToFit];
    label.frame = CGRectMake(12.0, CGRectGetHeight(window.bounds) - 56.0,
                             CGRectGetWidth(label.frame) + 20.0, 26.0);
    label.hidden = NO;
}
@end

%ctor {
    if ([[NSProcessInfo processInfo].processName isEqualToString:@"SpringBoard"]) {
        [[BCChargeTimeController shared] install];
    }
}

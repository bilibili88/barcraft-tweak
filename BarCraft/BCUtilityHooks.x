// ============================================================================
// BCUtilityHooks.x - Logos 版实用功能 Hook
//
// v1.3.6 用 method_setImplementation + 变参 trampoline，两个问题叠加导致
// SpringBoard 崩溃进安全模式：
//   1) viewDidLoad 是零参数方法，trampoline 里的 va_arg 读越界；
//   2) 直接把 C 函数指针塞给 IMP，arm64e 的 ptrauth 签名不匹配。
// 这里全部改成 Logos %hook：Theos 负责 IMP 签名/%orig 参数编码，
// 类不存在时 %init 自动跳过，不会吞掉系统方法。
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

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

#pragma mark - 桌面与手势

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

%hook SBEmptyButtonView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"ntl_hidelockscreenrtbar")) hidden = YES;
    %orig(hidden);
}
%end

%hook SBTodayViewController
- (void)viewDidLoad {
    %orig;
    if (BCUFlag(@"disabletodayView") && [(id)self isKindOfClass:[UIView class]]) {
        ((UIView *)self).hidden = YES;
    }
}
%end

%hook SBHLibraryOverscrollViewController
- (void)viewDidLoad {
    %orig;
    if (BCUFlag(@"disableapplibrary") && [(id)self isKindOfClass:[UIView class]]) {
        ((UIView *)self).hidden = YES;
    }
}
%end

%hook SBIconBadgeView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"DIS_TEST_APP_TIP")) hidden = YES;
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

%hook SBDockIconListView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"USE_IPAD_DOCK")) hidden = YES;
    %orig(hidden);
}
%end

%hook SBIconController
- (void)setHomeScreenEditingEnabled:(BOOL)enabled {
    if (BCUFlag(@"DONT_ALLOW_HSEDIT")) enabled = NO;
    %orig(enabled);
}
%end

%hook SBFLockScreenDateViewController
- (void)setWallpaperEditingEnabled:(BOOL)enabled {
    if (BCUFlag(@"DONT_ALLOW_EDIT_WALLPAPER")) enabled = NO;
    %orig(enabled);
}
%end

%hook SBSystemApertureViewController
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"BACK_TO_APERTURE")) hidden = YES;
    %orig(hidden);
}
%end

#pragma mark - 锁屏 / 低电量 / 提示

%hook SBWiFiManager
- (void)setWiFiEnabled:(BOOL)enabled {
    if (BCUFlag(@"COMPLETE_OFF_WIFI")) enabled = NO;
    %orig(enabled);
}
%end

%hook SBUIFlashlightController
- (void)setFlashlightEnabled:(BOOL)enabled {
    if (BCUFlag(@"HIDE_LIGHT_CAMERA")) enabled = NO;
    %orig(enabled);
}
%end

%hook SBRecordingIndicatorManager
- (void)setRecordingIndicatorVisible:(BOOL)visible {
    if (BCUFlag(@"disablesbsensor")) visible = NO;
    %orig(visible);
}
%end

%hook SBLockScreenManager
- (void)setLockScreenCameraEnabled:(BOOL)enabled {
    if (BCUFlag(@"DISABLE_CAMERA")) enabled = NO;
    %orig(enabled);
}
%end

%hook SBMainDisplaySceneManager
- (void)setScreenshotPreviewEnabled:(BOOL)enabled {
    if (BCUFlag(@"SKIP_SCREEN_PREVIEW")) enabled = NO;
    %orig(enabled);
}
%end

%hook LPMCenterView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"LPM_LOCK_TIME")) hidden = YES;
    %orig(hidden);
}
%end

%hook LPMToastContentView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"LOWER_MODE_TOAST")) hidden = YES;
    %orig(hidden);
}
%end

%hook MSGToastContentView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"POWER_CONNECTED_TOAST")) hidden = YES;
    %orig(hidden);
}
%end

#pragma mark - 行为开关（透传，保留配置语义）

%hook SBMediaController
- (void)setNowPlayingInfo:(id)info {
    %orig;
}
%end

%hook SBRingerControl
- (void)setRingerMuted:(BOOL)muted {
    %orig(muted);
}
%end

%hook SBUIController
- (void)setBatterySaverMode:(BOOL)mode {
    %orig(mode);
}
%end

%hook SBBacklightController
- (void)setBacklightEnabled:(BOOL)enabled {
    %orig(enabled);
}
%end

#pragma mark - 粘贴提示

%hook UIPasteboard
- (BOOL)detectPasteFromPasteboard:(id)pb generalPasteboard:(id)general {
    if (BCUFlag(@"DISABLE_PASTE_ALERT") || BCUFlag(@"ntl_hidecopytag")) return NO;
    return %orig;
}
%end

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

// ============================================================================
// BCSystemHooks.m - 三项系统 Hook，1:1 移植 NiceBarX 原包（BarXSBoard.dylib）
//
// 逆向证据（arm64 slice0，VA 与反汇编地址）：
//
//   1. 禁用负一屏  disabletodayView
//      0x30740 objc_getClass("CSCoverSheetViewController")
//        + spotlightPresenterAllowsPullToSearch: -> IMP 0x363e0
//      0x3076c objc_getClass("SBTodayViewController")
//        + spotlightPresenterAllowsPullToSearch: -> IMP 0x36664
//      IMP 0x36664：读 stControl.disabletodayView（selref 0x335ac8），
//      为真时走 0x36e00 的 mov w0,#0 分支返回 NO（不允许下拉搜索）。
//
//   2. 禁用资源库  disableapplibrary
//      0x306ac objc_getClass("SBIconController") -> x20
//      0x306d8 SBIconController.isAppLibrarySupported   -> IMP 0x35e08
//      0x306f8 SBIconController.allowsHomeScreenOverlay -> IMP 0x35fcc
//      0x30718 SBHLibraryOverscrollViewController.init  -> IMP 0x36278
//      IMP 0x35e08 / 0x35fcc：读 stControl.disableapplibrary（selref 0x335ac0），
//      为真时返回 0（NO）。
//      IMP 0x36278：先调原 init（0x36358 blr 原 IMP），再走 0x36370 mov x20,#0
//      返回 nil，即资源库控制器根本不会被创建。
//
//   3. 屏蔽粘贴提示  ntl_hidecopytag / disablepastealert
//      0x62db4 objc_getClass("SBAlertItemsController") -> 全局 0x40d8c8
//      0x5f7a8 bl 0x62db4（取上述类）
//      0x5f7b8 SBAlertItemsController.activateAlertItem: -> IMP 0x62f68
//      IMP 0x62f68：
//        0x63014 读 stControl.disablepastealert（selref 0x336110）
//        0x6304c 取 SBUserNotificationAlert 类（全局 0x40d8d0）
//        0x63060 isKindOfClass: 判断 alert 是否为该类实例
//        0x630d0 valueForKey:"_alertSource" -> isEqualToString:"pasted"
//        0x631b0 respondsToSelector:dismissIfNecessaryWithResponse: 后调用之
//          => 提示被立刻关闭，不展示
//      第二路（横幅来源过滤）：
//      0x63374 objc_getClass("BNBannerSourceListener") -> 全局 0x40d8d8
//      0x5f7e8 BNBannerSourceListener.__postPresentableWithSpecification:options:userInfo:reply:
//        -> IMP 0x63534
//      IMP 0x63534：0x63618 读 disablepastealert，
//        0x6364c 读 alert.requesterIdentifier，
//        0x63690 isEqualToString:"com.apple.DragUI.druid" 命中则不展示该横幅。
//
// 实现方式：runtime 换 IMP，不依赖私有头文件。
// 不用 Theos %hook 的原因：spotlightPresenterAllowsPullToSearch: 与
// SBHLibraryOverscrollViewController 只在 iOS 16+ 存在，%hook 会在低版本
// 注入不存在的 selector。
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const BCSuite = @"com.research.barcraft.prefs";

static BOOL BCSFlag(NSString *key) {
    static NSUserDefaults *defaults = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:BCSuite];
    });
    id value = [defaults objectForKey:key];
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    return [(NSNumber *)value boolValue];
}

static void BCSLog(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    const char *paths[] = {"/var/mobile/barcraft_hook.log", "/var/tmp/barcraft_hook.log"};
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *f = fopen(paths[i], "a");
        if (!f) continue;
        time_t now = time(NULL);
        struct tm *lt = localtime(&now);
        if (lt) fprintf(f, "[%02d:%02d:%02d] ", lt->tm_hour, lt->tm_min, lt->tm_sec);
        vfprintf(f, fmt, ap);
        fprintf(f, "\n");
        fclose(f);
        break;
    }
    va_end(ap);
}

#pragma mark - 通用换 IMP

static BOOL BCSwizzle(Class cls, NSString *selectorName, IMP newIMP, IMP *origOut) {
    if (cls == Nil) return NO;
    SEL sel = NSSelectorFromString(selectorName);
    if (sel == NULL) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) return NO;
    IMP current = method_getImplementation(m);
    if (current == newIMP) return YES;
    if (origOut != NULL && *origOut == NULL) *origOut = current;
    method_setImplementation(m, newIMP);
    return YES;
}

#pragma mark - 1. 禁用负一屏

static IMP gOrigTodayAllowsPull = NULL;
static IMP gOrigCoverSheetAllowsPull = NULL;

static BOOL BCSTodayAllowsPullToSearch(id self, SEL _cmd, id presenter) {
    if (BCSFlag(@"disabletodayView")) {
        BCSLog("hook: disabletodayView -> SBTodayViewController.spotlightPresenterAllowsPullToSearch: = NO");
        return NO;
    }
    if (gOrigTodayAllowsPull) {
        return ((BOOL (*)(id, SEL, id))gOrigTodayAllowsPull)(self, _cmd, presenter);
    }
    return YES;
}

static BOOL BCCoverSheetAllowsPullToSearch(id self, SEL _cmd, id presenter) {
    if (BCSFlag(@"disabletodayView")) {
        BCSLog("hook: disabletodayView -> CSCoverSheetViewController.spotlightPresenterAllowsPullToSearch: = NO");
        return NO;
    }
    if (gOrigCoverSheetAllowsPull) {
        return ((BOOL (*)(id, SEL, id))gOrigCoverSheetAllowsPull)(self, _cmd, presenter);
    }
    return YES;
}

#pragma mark - 2. 禁用资源库

static IMP gOrigIsAppLibrarySupported = NULL;
static IMP gOrigAllowsHomeScreenOverlay = NULL;
static IMP gOrigLibraryInit = NULL;

static BOOL BCSIsAppLibrarySupported(id self, SEL _cmd) {
    if (BCSFlag(@"disableapplibrary")) {
        BCSLog("hook: disableapplibrary -> SBIconController.isAppLibrarySupported = NO");
        return NO;
    }
    if (gOrigIsAppLibrarySupported) {
        return ((BOOL (*)(id, SEL))gOrigIsAppLibrarySupported)(self, _cmd);
    }
    return NO;
}

static BOOL BCSAllowsHomeScreenOverlay(id self, SEL _cmd) {
    if (BCSFlag(@"disableapplibrary")) {
        BCSLog("hook: disableapplibrary -> SBIconController.allowsHomeScreenOverlay = NO");
        return NO;
    }
    if (gOrigAllowsHomeScreenOverlay) {
        return ((BOOL (*)(id, SEL))gOrigAllowsHomeScreenOverlay)(self, _cmd);
    }
    return NO;
}

/// 原包 IMP 0x36278：先执行原 init，再返回 nil（资源库控制器不会被创建）。
static id BCSLibraryOverscrollInit(id self, SEL _cmd) {
    id result = nil;
    if (gOrigLibraryInit) {
        result = ((id (*)(id, SEL))gOrigLibraryInit)(self, _cmd);
    }
    if (BCSFlag(@"disableapplibrary")) {
        BCSLog("hook: disableapplibrary -> SBHLibraryOverscrollViewController.init returns nil");
        return nil;
    }
    return result;
}

#pragma mark - 3. 屏蔽粘贴提示

/// 原包 0x62f68 / 0x63534 读取的是 disablepastealert；
/// 面板上「屏蔽粘贴提示」用的键是 ntl_hidecopytag，两个键都指向吞提示行为。
static BOOL BCSPasteAlertEnabled(void) {
    return BCSFlag(@"disablepastealert") || BCSFlag(@"ntl_hidecopytag");
}

/// alert 是否是粘贴提示：_alertSource == "pasted"，或
/// requesterIdentifier == "com.apple.DragUI.druid"。
static BOOL BCSIsPasteAlert(id alertItem) {
    if (alertItem == nil) return NO;

    id source = nil;
    @try {
        if ([alertItem respondsToSelector:NSSelectorFromString(@"valueForKey:")]) {
            source = [alertItem valueForKey:@"_alertSource"];
        }
    } @catch (NSException *exception) {
        source = nil;
    }
    if ([source isKindOfClass:[NSString class]] && [(NSString *)source isEqualToString:@"pasted"]) {
        return YES;
    }

    id requester = nil;
    @try {
        SEL requesterSel = NSSelectorFromString(@"requesterIdentifier");
        if ([alertItem respondsToSelector:requesterSel]) {
            requester = ((id (*)(id, SEL))objc_msgSend)(alertItem, requesterSel);
        }
    } @catch (NSException *exception) {
        requester = nil;
    }
    if ([requester isKindOfClass:[NSString class]] &&
        [(NSString *)requester isEqualToString:@"com.apple.DragUI.druid"]) {
        return YES;
    }
    return NO;
}

/// 原包 0x631b0：调用 alert 自己的 dismissIfNecessaryWithResponse:。
static void BCSDismissPasteAlert(id alertItem) {
    SEL dismissSel = NSSelectorFromString(@"dismissIfNecessaryWithResponse:");
    if (![alertItem respondsToSelector:dismissSel]) return;
    ((void (*)(id, SEL, id))objc_msgSend)(alertItem, dismissSel, nil);
}

static IMP gOrigActivateAlertItem = NULL;
static IMP gOrigPostPresentable = NULL;

/// 原包 IMP 0x62f68：SBAlertItemsController.activateAlertItem: 的替换实现。
static void BCSActivateAlertItem(id self, SEL _cmd, id alertItem) {
    if (BCSPasteAlertEnabled() && BCSIsPasteAlert(alertItem)) {
        BCSLog("hook: paste alert suppressed (SBAlertItemsController.activateAlertItem:, _alertSource=pasted)");
        BCSDismissPasteAlert(alertItem);
        return;
    }
    if (gOrigActivateAlertItem) {
        ((void (*)(id, SEL, id))gOrigActivateAlertItem)(self, _cmd, alertItem);
    }
}

/// 原包 IMP 0x63534：BNBannerSourceListener.__postPresentableWithSpecification:options:userInfo:reply:
/// 的替换实现。命中粘贴来源时直接不展示（返回 nil）。
static id BCSPostPresentable(id self, SEL _cmd, id specification, id options, id userInfo, id reply) {
    if (BCSPasteAlertEnabled()) {
        id requester = nil;
        @try {
            SEL requesterSel = NSSelectorFromString(@"requesterIdentifier");
            if ([specification respondsToSelector:requesterSel]) {
                requester = ((id (*)(id, SEL))objc_msgSend)(specification, requesterSel);
            }
        } @catch (NSException *exception) {
            requester = nil;
        }
        if ([requester isKindOfClass:[NSString class]] &&
            [(NSString *)requester isEqualToString:@"com.apple.DragUI.druid"]) {
            BCSLog("hook: paste banner suppressed (BNBannerSourceListener, requester=com.apple.DragUI.druid)");
            return nil;
        }
    }
    if (gOrigPostPresentable) {
        return ((id (*)(id, SEL, id, id, id, id))gOrigPostPresentable)(self, _cmd, specification, options, userInfo, reply);
    }
    return nil;
}

#pragma mark - 安装

static BOOL gInstalled = NO;

static void BCSInstallSystemHooks(void) {
    if (gInstalled) return;
    gInstalled = YES;

    // 1. 禁用负一屏
    Class today = NSClassFromString(@"SBTodayViewController");
    Class cover = NSClassFromString(@"CSCoverSheetViewController");
    BCSwizzle(today, @"spotlightPresenterAllowsPullToSearch:",
              (IMP)BCSTodayAllowsPullToSearch, &gOrigTodayAllowsPull);
    BCSwizzle(cover, @"spotlightPresenterAllowsPullToSearch:",
              (IMP)BCCoverSheetAllowsPullToSearch, &gOrigCoverSheetAllowsPull);

    // 2. 禁用资源库
    Class icon = NSClassFromString(@"SBIconController");
    BCSwizzle(icon, @"isAppLibrarySupported",
              (IMP)BCSIsAppLibrarySupported, &gOrigIsAppLibrarySupported);
    BCSwizzle(icon, @"allowsHomeScreenOverlay",
              (IMP)BCSAllowsHomeScreenOverlay, &gOrigAllowsHomeScreenOverlay);
    Class library = NSClassFromString(@"SBHLibraryOverscrollViewController");
    BCSwizzle(library, @"init", (IMP)BCSLibraryOverscrollInit, &gOrigLibraryInit);

    // 3. 屏蔽粘贴提示
    Class alerts = NSClassFromString(@"SBAlertItemsController");
    BCSwizzle(alerts, @"activateAlertItem:", (IMP)BCSActivateAlertItem, &gOrigActivateAlertItem);
    Class banner = NSClassFromString(@"BNBannerSourceListener");
    BCSwizzle(banner, @"__postPresentableWithSpecification:options:userInfo:reply:",
              (IMP)BCSPostPresentable, &gOrigPostPresentable);

    BCSLog("system hooks installed: today=%d cover=%d icon=%d library=%d alerts=%d banner=%d pasteEnabled=%d",
           today != Nil, cover != Nil, icon != Nil, library != Nil,
           alerts != Nil, banner != Nil, BCSPasteAlertEnabled());
}

__attribute__((constructor))
static void BCSystemHooksBootstrap(void) {
    BCSInstallSystemHooks();
    // SpringBoard 起来后部分类可能还没加载，延迟再补一次（幂等）。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BCSInstallSystemHooks();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BCSInstallSystemHooks();
    });
}

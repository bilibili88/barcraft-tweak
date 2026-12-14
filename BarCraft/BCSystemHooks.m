// ============================================================================
// BCSystemHooks.m - 三项系统 Hook，1:1 对齐 NiceBarX 原包（BarXSBoard.dylib）
//
// 逆向证据（BarXSBoard.dylib，arm64 slice0）。原包用 MSHookMessageEx 注册，
// 参数为 x0=类 x1=selector x2=替换IMP x3=&orig。
//
//   1. 禁用负一屏  disabletodayView
//      0x306f8 SBIconController.allowsHomeScreenOverlay -> IMP 0x35fcc
//              （IMP 内 0x36014 读 selref 0x335ac8 disabletodayView）
//      0x307bc SBMainDisplayPolicyAggregator
//              ._allowsCapabilityTodayViewWithExplanation: -> IMP 0x36c90
//      0x30808 SBMainDisplayPolicyAggregator
//              ._allowsCapabilityLockScreenTodayViewWithExplanation: -> IMP 0x36d44
//              （IMP 内 0x36db4 读 disabletodayView；跳转表 0x37c6e8：
//                索引0->0x36df0，索引1->0x36e00，即开关开时 mov w0,#0 返回 NO）
//      注意：原包 SBTodayViewController / CSCoverSheetViewController 的
//            spotlightPresenterAllowsPullToSearch: 走的是 disablepulldown
//            （禁用下拉搜索），与负一屏无关，因此这里不移植该入口。
//
//   2. 禁用资源库  disableapplibrary
//      0x306d8 SBIconController.isAppLibrarySupported -> IMP 0x35e08
//              （IMP 内 0x35ea4 读 selref 0x335ac0 disableapplibrary；
//                跳转表 0x37cff8：索引0->0x382a0，索引1->0x382b4）
//      0x30718 SBHLibraryOverscrollViewController.init -> IMP 0x36278
//              （IMP 内 0x362e4 读 disableapplibrary；跳转表 0x37c248：
//                索引0->0x36328 走原 init，索引1->0x36370 mov x20,#0 返回 nil，
//                即资源库控制器不会被创建）
//
//   3. 屏蔽粘贴提示  disablepastealert（面板键 DISABLE_PASTE_ALERT / ntl_hidecopytag）
//      0x5f7b8 SBAlertItemsController.activateAlertItem: -> IMP 0x62f68
//              （IMP 内 0x63014 读 disablepastealert；
//                0x6304c/0x63060 判断参数是否为 SBUserNotificationAlert 实例；
//                0x630cc valueForKey:"_alertSource" -> isEqualToString:"pasted"；
//                0x631b0 对 alert 调 dismissIfNecessaryWithResponse: 吞掉提示）
//      0x5f7e8 BNBannerSourceListener
//              .__postPresentableWithSpecification:options:userInfo:reply: -> IMP 0x63534
//              （IMP 内 0x63618 读 disablepastealert；
//                0x6364c 读 requesterIdentifier，0x63690 比对
//                "com.apple.DragUI.druid"（CFString 0x304318），命中则不展示）
//
// 关键实现约束（v1.5.6 安全模式的根因）：
//   SBHLibraryOverscrollViewController 自身没有实现 init，
//   若直接 method_setImplementation 换的是父类 UIViewController 的 init，
//   全进程每个控制器初始化都返回 nil，SpringBoard 立即崩溃进安全模式。
//   这里按 Substrate 的做法：方法若由父类实现，就用 class_addMethod
//   在本类新增覆盖，父类 IMP 原样保留，绝不污染父类。
//
// 粘贴提示的替换函数返回类型用 void *：
//   原方法返回 void 时调用方忽略 x0，返回对象时按原样透传，
//   避免 ARC 对未知返回类型做 retain/release。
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

#pragma mark - 安全换 IMP

/// 按 Substrate 的语义安装替换函数：
///   - 类自身实现了该方法  -> method_setImplementation
///   - 方法继承自父类      -> class_addMethod 在本类加覆盖，父类 IMP 不动
/// 返回可用于调用原实现的 IMP；失败返回 NULL。
static IMP BCSHook(Class cls, NSString *selectorName, IMP newIMP) {
    if (cls == Nil) return NULL;
    SEL sel = NSSelectorFromString(selectorName);
    if (sel == NULL) return NULL;
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) return NULL;

    IMP orig = method_getImplementation(m);
    const char *types = method_getTypeEncoding(m);

    BOOL ownImplementation = NO;
    unsigned int count = 0;
    Method *list = class_copyMethodList(cls, &count);
    if (list != NULL) {
        for (unsigned int i = 0; i < count; i++) {
            if (method_getName(list[i]) == sel) { ownImplementation = YES; break; }
        }
        free(list);
    }

    if (ownImplementation) {
        method_setImplementation(m, newIMP);
    } else {
        // 继承来的方法：在本类新增覆盖，父类实现保持不变。
        if (!class_addMethod(cls, sel, newIMP, types)) return NULL;
    }
    return orig;
}

#pragma mark - 1. 禁用负一屏

static IMP gOrigAllowsHomeScreenOverlay = NULL;
static IMP gOrigAllowsCapabilityTodayView = NULL;
static IMP gOrigAllowsCapabilityLockScreenTodayView = NULL;

/// 原包 IMP 0x35fcc：SBIconController.allowsHomeScreenOverlay。
static BOOL BCSAllowsHomeScreenOverlay(id self, SEL _cmd) {
    if (BCSFlag(@"disabletodayView")) {
        return NO;
    }
    if (gOrigAllowsHomeScreenOverlay) {
        return ((BOOL (*)(id, SEL))gOrigAllowsHomeScreenOverlay)(self, _cmd);
    }
    return NO;
}

/// 原包 IMP 0x36c90：SBMainDisplayPolicyAggregator
/// ._allowsCapabilityTodayViewWithExplanation:。
static BOOL BCSAllowsCapabilityTodayView(id self, SEL _cmd, id explanation) {
    if (BCSFlag(@"disabletodayView")) {
        return NO;
    }
    if (gOrigAllowsCapabilityTodayView) {
        return ((BOOL (*)(id, SEL, id))gOrigAllowsCapabilityTodayView)(self, _cmd, explanation);
    }
    return NO;
}

/// 原包 IMP 0x36d44：
/// SBMainDisplayPolicyAggregator._allowsCapabilityLockScreenTodayViewWithExplanation:。
static BOOL BCSAllowsCapabilityLockScreenTodayView(id self, SEL _cmd, id explanation) {
    if (BCSFlag(@"disabletodayView")) {
        return NO;
    }
    if (gOrigAllowsCapabilityLockScreenTodayView) {
        return ((BOOL (*)(id, SEL, id))gOrigAllowsCapabilityLockScreenTodayView)(self, _cmd, explanation);
    }
    return NO;
}

#pragma mark - 2. 禁用资源库

static IMP gOrigIsAppLibrarySupported = NULL;
static IMP gOrigLibraryOverscrollInit = NULL;

/// 原包 IMP 0x35e08：SBIconController.isAppLibrarySupported。
static BOOL BCSIsAppLibrarySupported(id self, SEL _cmd) {
    if (BCSFlag(@"disableapplibrary")) {
        return NO;
    }
    if (gOrigIsAppLibrarySupported) {
        return ((BOOL (*)(id, SEL))gOrigIsAppLibrarySupported)(self, _cmd);
    }
    return NO;
}

/// 原包 IMP 0x36278：SBHLibraryOverscrollViewController.init。
/// 开关开时原包不调用原 init、直接返回 nil（跳转表索引1 -> 0x36370）。
/// 该类未自行实现 init，本函数用 class_addMethod 在本类覆盖，
/// 父类 UIViewController 的 init 不受影响。
static id BCSLibraryOverscrollInit(id self, SEL _cmd) {
    if (BCSFlag(@"disableapplibrary")) {
        return nil;
    }
    if (gOrigLibraryOverscrollInit) {
        return ((id (*)(id, SEL))gOrigLibraryOverscrollInit)(self, _cmd);
    }
    return nil;
}

#pragma mark - 3. 屏蔽粘贴提示

/// 原包门控键是 disablepastealert（偏好面板标签键 DISABLE_PASTE_ALERT，
/// 面板写入的实际键见 NiceBarX 二进制相邻字符串 "disablepastealert\0DISABLE_PASTE_ALERT"）。
/// 旧版本曾写 DISABLE_PASTE_ALERT / ntl_hidecopytag，这里继续接受用于迁移，
/// 但开关已改为写原包键。
static BOOL BCSPasteAlertEnabled(void) {
    return BCSFlag(@"disablepastealert")
        || BCSFlag(@"DISABLE_PASTE_ALERT")
        || BCSFlag(@"ntl_hidecopytag");
}

/// 原包 0x63060/0x630cc：先确认是 SBUserNotificationAlert 实例，
/// 再取 valueForKey:@"_alertSource" 与 "pasted" 比较。
static BOOL BCSIsPasteAlert(id alertItem) {
    if (alertItem == nil) return NO;

    Class alertClass = NSClassFromString(@"SBUserNotificationAlert");
    if (alertClass != Nil) {
        if (![alertItem isKindOfClass:alertClass]) return NO;
    } else {
        NSString *className = NSStringFromClass(object_getClass(alertItem));
        if (className != nil &&
            ![className isEqualToString:@"SBUserNotificationAlert"] &&
            ![className hasSuffix:@"UserNotificationAlert"]) {
            return NO;
        }
    }

    id source = nil;
    SEL valueForKeySel = NSSelectorFromString(@"valueForKey:");
    if ([alertItem respondsToSelector:valueForKeySel]) {
        source = ((id (*)(id, SEL, NSString *))objc_msgSend)(alertItem, valueForKeySel, @"_alertSource");
    }
    if ([source isKindOfClass:[NSString class]] &&
        [(NSString *)source isEqualToString:@"pasted"]) {
        return YES;
    }
    return NO;
}

/// 原包 0x631b0：调用 alert 自身的 dismissIfNecessaryWithResponse:。
static void BCSDismissPasteAlert(id alertItem) {
    SEL dismissSel = NSSelectorFromString(@"dismissIfNecessaryWithResponse:");
    if (![alertItem respondsToSelector:dismissSel]) return;
    ((void (*)(id, SEL, id))objc_msgSend)(alertItem, dismissSel, nil);
}

/// 原包 0x6364c/0x63690：读 requesterIdentifier 比对 "com.apple.DragUI.druid"。
static BOOL BCSPasteBannerRequester(id object) {
    if (object == nil) return NO;
    SEL requesterSel = NSSelectorFromString(@"requesterIdentifier");
    if (![object respondsToSelector:requesterSel]) return NO;
    id requester = ((id (*)(id, SEL))objc_msgSend)(object, requesterSel);
    if (![requester isKindOfClass:[NSString class]]) return NO;
    return [(NSString *)requester isEqualToString:@"com.apple.DragUI.druid"];
}

static IMP gOrigActivateAlertItem = NULL;
static IMP gOrigPostPresentable = NULL;

/// 原包 IMP 0x62f68：SBAlertItemsController.activateAlertItem:。
static void *BCSActivateAlertItem(id self, SEL _cmd, id alertItem) {
    if (BCSPasteAlertEnabled() && BCSIsPasteAlert(alertItem)) {
        BCSDismissPasteAlert(alertItem);
        return NULL;
    }
    if (gOrigActivateAlertItem) {
        return ((void *(*)(id, SEL, id))gOrigActivateAlertItem)(self, _cmd, alertItem);
    }
    return NULL;
}

/// 原包 IMP 0x63534：BNBannerSourceListener
/// .__postPresentableWithSpecification:options:userInfo:reply:。
static void *BCSPostPresentable(id self, SEL _cmd, id specification, id options, id userInfo, id reply) {
    if (BCSPasteAlertEnabled() && BCSPasteBannerRequester(specification)) {
        return NULL;
    }
    if (gOrigPostPresentable) {
        return ((void *(*)(id, SEL, id, id, id, id))gOrigPostPresentable)(self, _cmd, specification, options, userInfo, reply);
    }
    return NULL;
}

#pragma mark - 安装

static void BCSInstallSystemHooks(void) {
    // SpringBoard 有些私有类会晚于 tweak constructor 注册。每个 hook 只在成功后
    // 记录原 IMP；延迟重试时跳过已安装项，避免把替换函数再次当成原函数造成递归。
    Class icon = NSClassFromString(@"SBIconController");
    Class policy = NSClassFromString(@"SBMainDisplayPolicyAggregator");
    Class library = NSClassFromString(@"SBHLibraryOverscrollViewController");
    Class alerts = NSClassFromString(@"SBAlertItemsController");
    Class banner = NSClassFromString(@"BNBannerSourceListener");

    if (!gOrigAllowsHomeScreenOverlay)
        gOrigAllowsHomeScreenOverlay = BCSHook(icon, @"allowsHomeScreenOverlay",
                                               (IMP)BCSAllowsHomeScreenOverlay);
    if (!gOrigAllowsCapabilityTodayView)
        gOrigAllowsCapabilityTodayView = BCSHook(policy, @"_allowsCapabilityTodayViewWithExplanation:",
                                                 (IMP)BCSAllowsCapabilityTodayView);
    if (!gOrigAllowsCapabilityLockScreenTodayView)
        gOrigAllowsCapabilityLockScreenTodayView = BCSHook(policy, @"_allowsCapabilityLockScreenTodayViewWithExplanation:",
                                                           (IMP)BCSAllowsCapabilityLockScreenTodayView);
    if (!gOrigIsAppLibrarySupported)
        gOrigIsAppLibrarySupported = BCSHook(icon, @"isAppLibrarySupported", (IMP)BCSIsAppLibrarySupported);
    if (!gOrigLibraryOverscrollInit)
        gOrigLibraryOverscrollInit = BCSHook(library, @"init", (IMP)BCSLibraryOverscrollInit);
    if (!gOrigActivateAlertItem)
        gOrigActivateAlertItem = BCSHook(alerts, @"activateAlertItem:", (IMP)BCSActivateAlertItem);
    if (!gOrigPostPresentable)
        gOrigPostPresentable = BCSHook(banner, @"__postPresentableWithSpecification:options:userInfo:reply:",
                                       (IMP)BCSPostPresentable);

    BCSLog("system hooks retry/install: icon=%d policy=%d library=%d alerts=%d banner=%d "
           "overlayHook=%d capabilityHook=%d lockCapabilityHook=%d librarySupportedHook=%d initHook=%d pasteHook=%d bannerHook=%d",
           icon != Nil, policy != Nil, library != Nil, alerts != Nil, banner != Nil,
           gOrigAllowsHomeScreenOverlay != NULL, gOrigAllowsCapabilityTodayView != NULL,
           gOrigAllowsCapabilityLockScreenTodayView != NULL, gOrigIsAppLibrarySupported != NULL,
           gOrigLibraryOverscrollInit != NULL, gOrigActivateAlertItem != NULL, gOrigPostPresentable != NULL);
}

__attribute__((constructor))
static void BCSystemHooksBootstrap(void) {
    if (![[NSProcessInfo processInfo].processName isEqualToString:@"SpringBoard"]) return;
    BCSInstallSystemHooks();
    // 部分 SpringBoard 类可能在 dylib 加载后才就绪，延迟再补一次（幂等）。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BCSInstallSystemHooks();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BCSInstallSystemHooks();
    });
}

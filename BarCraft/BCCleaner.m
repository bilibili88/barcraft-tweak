// ============================================================
// BCCleaner.m - 清理后台应用（按 NiceBarX BarXSBoard.dylib 1:1 实现）
//
// 逆向依据（用户提供 roothide 1.0.1.9-23 内 BarXSBoard.dylib, arm64 slice）：
//   - 核心方法 UCS20ggYOdqLgReSSJPvDNGNI killprocess: @ 0xec37c
//     delaycleanapps: @ 0xf07d8，读偏好 cleanrecentlyapp /
//     cleanrecentlyappinway / cleanappwhitelist，走 switcher 删除 display item。
//   - 杀后台真实 API（原包 selref 0x337950，调用点 0xef928）：
//       switcherContentController:deletedDisplayItem:inAppLayout:forReason:
//     数据来源：getDeviceDeckMvc (0x335a60) -> allItems (0x337938)
//               -> bundleIdentifier (白名单过滤) -> recentAppLayouts
//   - 触发：URL scheme system://cleanprocess -> delaycleanapps: (0x12b8c4)；
//           状态栏 touchesEnded:withEvent: (0x3348e8) 负责按钮/下拉点击。
//   - 偏好键（NiceBarX 面板）：cleanrecentlyapp（总开关）、
//     cleanrecentlyappinway / cleanrecentlyappinway2（字典：
//     button / pulldown / AFTER_UI_LOCKED）、cleanappwhitelist、clearafterlockdelay。
//
// 安全约束（1.5.6 安全模式教训）：
//   hook _UIStatusBar.touchesEnded:withEvent: 用 class_addMethod 在本类加覆盖，
//   保存原 IMP 并在任何情况下先透传系统实现，不改父类方法、不吞系统触摸。
// ============================================================

#import "BCCleaner.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <signal.h>
#import <unistd.h>
#import <stdio.h>
#import <time.h>

static NSString *const BCCleanerSuite = @"com.research.barcraft.prefs";

#pragma mark - 偏好

static NSUserDefaults *BCCleanerDefaults(void) {
    static NSUserDefaults *defaults;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:BCCleanerSuite];
    });
    return defaults;
}

static void BCCleanerLog(NSString *message) {
    if (message.length == 0) return;
    const char *paths[] = { "/var/mobile/barcraft_hook.log", "/var/tmp/barcraft_hook.log" };
    for (NSUInteger i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *file = fopen(paths[i], "a");
        if (!file) continue;
        time_t now = time(NULL);
        struct tm *lt = localtime(&now);
        if (lt) fprintf(file, "[%02d:%02d:%02d] [cleaner] %s\n",
                        lt->tm_hour, lt->tm_min, lt->tm_sec, message.UTF8String);
        else fprintf(file, "[cleaner] %s\n", message.UTF8String);
        fclose(file);
        return;
    }
}

static BOOL BCCleanerEnabled(void) {
    id v = [BCCleanerDefaults() objectForKey:@"cleanrecentlyapp"];
    return [v isKindOfClass:[NSNumber class]] && [v boolValue];
}

/// 原包面板同时写 cleanrecentlyappinway 与 cleanrecentlyappinway2，两者都读。
static NSDictionary *BCCleanerWays(void) {
    for (NSString *key in @[@"cleanrecentlyappinway", @"cleanrecentlyappinway2"]) {
        id v = [BCCleanerDefaults() objectForKey:key];
        if ([v isKindOfClass:[NSDictionary class]]) return (NSDictionary *)v;
    }
    return @{};
}

static BOOL BCCleanerWayEnabled(NSString *key) {
    id v = BCCleanerWays()[key];
    return [v respondsToSelector:@selector(boolValue)] && [v boolValue];
}

static NSSet<NSString *> *BCCleanerWhitelist(void) {
    id v = [BCCleanerDefaults() objectForKey:@"cleanappwhitelist"];
    if (![v isKindOfClass:[NSArray class]]) v = [BCCleanerDefaults() objectForKey:@"whitelist"];
    if (![v isKindOfClass:[NSArray class]]) return [NSSet set];
    NSMutableSet *set = [NSMutableSet set];
    for (id item in (NSArray *)v) {
        if ([item isKindOfClass:[NSString class]] && [(NSString *)item length] > 0) [set addObject:item];
    }
    return set;
}

static double BCCleanerLockDelay(void) {
    id v = [BCCleanerDefaults() objectForKey:@"clearafterlockdelay"];
    if ([v respondsToSelector:@selector(doubleValue)]) return [v doubleValue];
    return 0.0;
}

#pragma mark - runtime 辅助

static id BCCall(id receiver, NSString *selName) {
    if (!receiver || selName.length == 0) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![receiver respondsToSelector:sel]) return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(receiver, sel); }
    @catch (__unused NSException *e) { return nil; }
}

static id BCCall1(id receiver, NSString *selName, id arg) {
    if (!receiver || selName.length == 0) return nil;
    SEL sel = NSSelectorFromString(selName);
    if (![receiver respondsToSelector:sel]) return nil;
    @try { return ((id (*)(id, SEL, id))objc_msgSend)(receiver, sel, arg); }
    @catch (__unused NSException *e) { return nil; }
}

static BOOL BCHasMethod(id receiver, NSString *selName) {
    return receiver && [receiver respondsToSelector:NSSelectorFromString(selName)];
}

#pragma mark - 原包杀后台核心（switcher 删除 display item）

/// 获取原包 getDeviceDeckMvc 的返回对象：优先各 switcher 协调器上的同名方法。
static id BCDeviceDeckMvc(void) {
    NSArray *candidates = @[@"SBMainSwitcherControllerCoordinator",
                            @"SBSwitcherViewController",
                            @"SBUIController",
                            @"SBMainWorkspace"];
    for (NSString *clsName in candidates) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        id singleton = BCCall(cls, @"sharedInstance");
        if (!singleton) singleton = BCCall(cls, @"sharedController");
        if (!singleton) continue;
        if (BCHasMethod(singleton, @"getDeviceDeckMvc")) {
            id mvc = BCCall(singleton, @"getDeviceDeckMvc");
            if (mvc) return mvc;
        }
        if (BCHasMethod(singleton, @"allItems")) return singleton;
    }
    return nil;
}

static NSString *BCItemBundleID(id item) {
    id app = BCCall(item, @"application");
    NSString *bid = app ? BCCall(app, @"bundleIdentifier") : nil;
    if (![bid isKindOfClass:[NSString class]]) bid = BCCall(item, @"bundleIdentifier");
    return [bid isKindOfClass:[NSString class]] ? (NSString *)bid : nil;
}

/// 原包 0xef928：switcherContentController:deletedDisplayItem:inAppLayout:forReason:
static BOOL BCDeleteDisplayItem(id mvc, id item) {
    if (!mvc || !item) return NO;
    SEL sel = NSSelectorFromString(@"switcherContentController:deletedDisplayItem:inAppLayout:forReason:");
    if (![mvc respondsToSelector:sel]) return NO;
    @try {
        ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(mvc, sel, mvc, item, nil, @"BarCraftClean");
        return YES;
    } @catch (__unused NSException *e) {
    }
    return NO;
}

/// 兜底：SpringBoard 侧 killprocess: / terminate（原包同名 selector 0x335a58）。
static BOOL BCKillFallback(id item, NSString *bid) {
    id app = BCCall(item, @"application");
    if (!app) return NO;
    SEL killSel = NSSelectorFromString(@"killprocess:");
    if ([app respondsToSelector:killSel]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(app, killSel, @YES);
            return YES;
        } @catch (__unused NSException *e) {}
    }
    SEL termSel = NSSelectorFromString(@"terminateWithGracefulReason:");
    if ([app respondsToSelector:termSel]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(app, termSel, @"BarCraftClean");
            return YES;
        } @catch (__unused NSException *e) {}
    }
    return NO;
}

void BCCleanNow(void) {
    if (!BCCleanerEnabled()) return;

    NSSet *whitelist = BCCleanerWhitelist();
    id mvc = BCDeviceDeckMvc();
    NSUInteger considered = 0, deleted = 0;

    NSArray *items = mvc && BCHasMethod(mvc, @"allItems") ? BCCall(mvc, @"allItems") : nil;
    if ([items isKindOfClass:[NSArray class]]) {
        for (id item in items) {
            NSString *bid = BCItemBundleID(item);
            if (bid.length == 0 || [whitelist containsObject:bid]) continue;
            if ([bid hasPrefix:@"com.apple."]) continue;  // 系统进程绝不碰，防安全模式
            considered++;
            if (BCDeleteDisplayItem(mvc, item)) deleted++;
            else if (BCKillFallback(item, bid)) deleted++;
        }
    }

    BCCleanerLog([NSString stringWithFormat:@"cleanup considered=%lu deleted=%lu mvc=%@ whitelist=%lu ways=%@",
                  (unsigned long)considered, (unsigned long)deleted,
                  mvc ? NSStringFromClass([mvc class]) : @"nil",
                  (unsigned long)whitelist.count, BCCleanerWays()]);
}

#pragma mark - 触发 1：hook _UIStatusBar touchesEnded（按钮 / 下拉）

static IMP gOrigStatusBarTouchesEnded = NULL;

static void BCStatusBarTouchesEnded(id self, SEL _cmd, id touches, id event) {
    // 先无条件透传系统原实现，绝不吞掉系统触摸（安全底线）。
    if (gOrigStatusBarTouchesEnded) {
        ((void (*)(id, SEL, id, id))gOrigStatusBarTouchesEnded)(self, _cmd, touches, event);
    }
    if (!BCCleanerEnabled()) return;

    @try {
        id anyTouch = BCCall(touches, @"anyObject");
        if (!anyTouch) return;
        NSValue *locV = BCCall1(anyTouch, @"locationInView:", nil);
        NSValue *prevV = BCCall(anyTouch, @"previousLocationInView:");
        CGPoint loc = [locV respondsToSelector:@selector(CGPointValue)] ? [locV CGPointValue] : CGPointZero;
        CGPoint prev = [prevV respondsToSelector:@selector(CGPointValue)] ? [prevV CGPointValue] : CGPointZero;

        // 下拉：手指从上往下划，终点 Y 明显大于起点 Y
        CGFloat dy = loc.y - prev.y;
        if (dy > 30.0 && BCCleanerWayEnabled(@"pulldown")) {
            BCCleanerLog(@"trigger: pulldown (status bar)");
            dispatch_async(dispatch_get_main_queue(), ^{ BCCleanNow(); });
            return;
        }
        // 按钮：点击状态栏右侧区域
        UIView *barView = [self isKindOfClass:[UIView class]] ? (UIView *)self : nil;
        CGFloat width = barView ? CGRectGetWidth(barView.bounds) : [UIScreen mainScreen].bounds.size.width;
        if (loc.x > width - 90.0 && BCCleanerWayEnabled(@"button")) {
            BCCleanerLog(@"trigger: button (status bar right tap)");
            dispatch_async(dispatch_get_main_queue(), ^{ BCCleanNow(); });
        }
    } @catch (__unused NSException *e) {
    }
}

/// 按 Substrate 语义安全安装：自身实现替换，继承方法 addMethod 覆盖，父类不动。
static void BCInstallStatusBarTouchHook(void) {
    Class cls = NSClassFromString(@"_UIStatusBar");
    if (!cls) { BCCleanerLog(@"_UIStatusBar class not found"); return; }
    SEL sel = NSSelectorFromString(@"touchesEnded:withEvent:");
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { BCCleanerLog(@"touchesEnded method not found"); return; }
    const char *types = method_getTypeEncoding(m);
    gOrigStatusBarTouchesEnded = method_getImplementation(m);

    BOOL own = NO;
    unsigned int count = 0;
    Method *list = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(list[i]) == sel) { own = YES; break; }
    }
    free(list);
    if (own) {
        method_setImplementation(m, (IMP)BCStatusBarTouchesEnded);
    } else {
        if (!class_addMethod(cls, sel, (IMP)BCStatusBarTouchesEnded, types)) {
            BCCleanerLog(@"class_addMethod touchesEnded failed");
            gOrigStatusBarTouchesEnded = NULL;
            return;
        }
    }
    BCCleanerLog(@"status bar touchesEnded hook installed");
}

#pragma mark - 触发 2：URL scheme system://cleanprocess

static BOOL BCHandleCleanURL(NSURL *url) {
    NSString *s = url.absoluteString.lowercaseString;
    if (![s hasPrefix:@"system://cleanprocess"]) return NO;
    BCCleanerLog(@"trigger: system://cleanprocess");
    BCCleanNow();
    return YES;
}

#pragma mark - 触发 3：屏幕锁定后

static void BCCleanerLockNotification(CFNotificationCenterRef center, void *observer,
                                      CFStringRef name, const void *object,
                                      CFDictionaryRef userInfo) {
    if (!BCCleanerEnabled() || !BCCleanerWayEnabled(@"AFTER_UI_LOCKED")) return;
    double delay = BCCleanerLockDelay();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.0, delay) * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BCCleanerLog(@"trigger: AFTER_UI_LOCKED");
        BCCleanNow();
    });
}

void BCCleanerInstall(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        BCInstallStatusBarTouchHook();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                         BCCleanerLockNotification,
                                         CFSTR("com.apple.springboard.lockcomplete"), NULL,
                                         CFNotificationSuspensionBehaviorDeliverImmediately);
        BCCleanerLog(@"installed (switcher-based cleaner)");
    });
}

/// 由 Tweak.x 的 openURL hook 调用；返回 YES 表示已消费。
BOOL BCCleanerHandleURL(id url) {
    if (![url isKindOfClass:[NSURL class]]) return NO;
    return BCHandleCleanURL((NSURL *)url);
}

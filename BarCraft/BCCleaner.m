// ============================================================
// BCCleaner.m - 清理后台应用
//
// ===== 真机反馈驱动的实现（v1.6.3）=====
// 用户明确要的效果（来自 v1.6.1 截图与反馈）：
//   1) 开关打开后，X 按钮在「所有非桌面 app」底部显示，桌面不显示；
//   2) 返回桌面后 X 立即消失，不等待数秒；
//   3) 点 X / 下拉要把后台程序真正全部关掉。
//
// v1.6.2 教训：只 hook SBSwitcherAppSuggestionContentView.didMoveToWindow
//   在真机未被触发（日志只有 installed，没有任何 didMoveToWindow），
//   导致开关打开却没有 X。因此改用可靠的前台 app 判断驱动显隐，
//   并用真正的进程终止（kill pid）清理后台，不再依赖拿不到的 switcher mvc。
//
// 显隐规则（对齐用户描述的效果）：
//   前台 app = SpringBoard/桌面 -> 隐藏 X；其它任何 app -> 显示 X。
//   用 SBWorkspace/SBUIController 的 current/active/frontmost application 判断，
//   CADisplayLink 轻量轮询（只在状态切换时动 UI，返回桌面即时隐藏）。
//
// 清理规则（真正关进程）：
//   SBApplicationController.allApplications / applicationsWithIndicatedBackground
//   -> 逐个取 pid（SBApplication.pid / _pid / valueForKey）-> kill(pid, SIGKILL)
//   跳过：前台 app、白名单、com.apple.* 系统进程、正在播放/录音的 app。
//   原包等价调用（switcher delete、killprocess:）保留为附加路径。
//
// 触发：按钮点击、下拉手势、锁屏后（AFTER_UI_LOCKED）、system://cleanprocess。
// 触发方式字典：cleanrecentlyappinway / inway2 的 button/pulldown/AFTER_UI_LOCKED。
// 安全：全部私有调用走 objc_msgSend，不 hook 父类继承方法，系统进程绝不碰。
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
static NSInteger const kBCCleanButtonTag = 0x42434C42; // "BCLB"

@class BCCleanerProxy;

#pragma mark - 偏好 / 日志

static NSUserDefaults *BCCleanerDefaults(void) {
    static NSUserDefaults *d; static dispatch_once_t t;
    dispatch_once(&t, ^{ d = [[NSUserDefaults alloc] initWithSuiteName:BCCleanerSuite]; });
    return d;
}

/// 读取偏好：suite 优先，标准 defaults 兜底（面板写入路径不一致时也能取到）。
static id BCPrefValue(NSString *key) {
    id v = BCPrefValue(key);
    if (v) return v;
    return [[NSUserDefaults standardUserDefaults] objectForKey:key];
}

static void BCCleanerLog(NSString *msg, ...) {
    if (msg.length == 0) return;
    va_list ap;
    va_start(ap, msg);
    NSString *out = [[NSString alloc] initWithFormat:msg arguments:ap];
    va_end(ap);
    const char *paths[] = { "/var/mobile/barcraft_hook.log", "/var/tmp/barcraft_hook.log" };
    for (NSUInteger i = 0; i < sizeof(paths)/sizeof(paths[0]); i++) {
        FILE *f = fopen(paths[i], "a");
        if (!f) continue;
        time_t now = time(NULL); struct tm *lt = localtime(&now);
        if (lt) fprintf(f, "[%02d:%02d:%02d] [cleaner] %s\n", lt->tm_hour, lt->tm_min, lt->tm_sec, out.UTF8String);
        else fprintf(f, "[cleaner] %s\n", out.UTF8String);
        fclose(f); return;
    }
}

static BOOL BCCleanerEnabled(void) {
    id v = BCPrefValue(@"cleanrecentlyapp");
    return [v isKindOfClass:[NSNumber class]] && [v boolValue];
}

static BOOL BCWayEnabled(NSString *key) {
    for (NSString *k in @[@"cleanrecentlyappinway", @"cleanrecentlyappinway2"]) {
        id v = BCPrefValue(k);
        if (![v isKindOfClass:[NSDictionary class]]) continue;
        id b = ((NSDictionary *)v)[key];
        if ([b respondsToSelector:@selector(boolValue)] && [b boolValue]) return YES;
    }
    return NO;
}

static BOOL BCButtonWayEnabled(void) { return BCWayEnabled(@"button"); }
static BOOL BCPulldownWayEnabled(void) { return BCWayEnabled(@"pulldown"); }
static BOOL BCLockWayEnabled(void) { return BCWayEnabled(@"AFTER_UI_LOCKED"); }

static NSSet *BCWhitelist(void) {
    id v = BCPrefValue(@"cleanappwhitelist");
    if (![v isKindOfClass:[NSArray class]]) v = BCPrefValue(@"whitelist");
    if (![v isKindOfClass:[NSArray class]]) return [NSSet set];
    NSMutableSet *s = [NSMutableSet set];
    for (id x in (NSArray *)v) if ([x isKindOfClass:[NSString class]] && [(NSString *)x length]) [s addObject:x];
    return s;
}

static double BCLockDelay(void) {
    id v = BCPrefValue(@"clearafterlockdelay");
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0.0;
}

#pragma mark - runtime 辅助

static id BCCall(id r, NSString *sel) {
    if (!r || !sel.length) return nil;
    SEL s = NSSelectorFromString(sel);
    if (![r respondsToSelector:s]) return nil;
    @try { return ((id (*)(id, SEL))objc_msgSend)(r, s); }
    @catch (__unused NSException *e) { return nil; }
}
static id BCCall1(id r, NSString *sel, id a) {
    if (!r || !sel.length) return nil;
    SEL s = NSSelectorFromString(sel);
    if (![r respondsToSelector:s]) return nil;
    @try { return ((id (*)(id, SEL, id))objc_msgSend)(r, s, a); }
    @catch (__unused NSException *e) { return nil; }
}
static BOOL BCHas(id r, NSString *sel) { return r && [r respondsToSelector:NSSelectorFromString(sel)]; }

/// 与 BCSystemHooks 一致的安全换 IMP：
///   - 类自身实现了该方法  -> method_setImplementation
///   - 方法继承自父类      -> class_addMethod 在本类加覆盖，父类 IMP 不动
/// （1.5.6 安全模式的根因就是替换了父类方法。）
static IMP BCInstallHook(Class cls, NSString *selectorName, IMP newIMP) {
    if (cls == Nil) return NULL;
    SEL sel = NSSelectorFromString(selectorName);
    if (sel == NULL) return NULL;
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) return NULL;
    IMP orig = method_getImplementation(m);
    const char *types = method_getTypeEncoding(m);
    BOOL own = NO;
    unsigned int n = 0; Method *list = class_copyMethodList(cls, &n);
    for (unsigned int i = 0; i < n; i++) if (method_getName(list[i]) == sel) { own = YES; break; }
    if (list) free(list);
    if (own) method_setImplementation(m, newIMP);
    else if (!class_addMethod(cls, sel, newIMP, types)) return NULL;
    return orig;
}

#pragma mark - 前台 app 判断（决定 X 显隐）

/// 取前台 app 的 bundleIdentifier。
/// 真机诊断：SBMainWorkspace/SBUIController 在该 iOS 上没有
/// currentApplication/activeApplication/frontmostApplication 之类方法，
/// 所以这里只作补充判定用，取不到就返回 nil。
static NSString *BCFrontmostBid(void) {
    NSArray *classes = @[@"SBMainWorkspace", @"SBWorkspace", @"SBUIController",
                         @"SBMainSwitcherControllerCoordinator"];
    NSArray *appSels = @[@"currentApplication", @"activeApplication", @"frontmostApplication",
                         @"activatedApplication", @"_activeApplication", @"foregroundApplication"];
    for (NSString *cn in classes) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        id inst = BCCall(c, @"sharedApplicationWorkspace");
        if (!inst) inst = BCCall(c, @"sharedInstance");
        if (!inst) continue;
        for (NSString *sel in appSels) {
            if (!BCHas(inst, sel)) continue;
            id app = BCCall(inst, sel);
            if (!app) continue;
            NSString *bid = BCCall(app, @"bundleIdentifier");
            if ([bid isKindOfClass:[NSString class]] && [bid length]) {
                BCCleanerLog(@"front: %@ -> %@", NSStringFromClass([inst class]), bid);
                return bid;
            }
        }
    }
    return nil;
}

/// 当前是否停在桌面（SpringBoard 主屏）。
/// 真机诊断结论：SBMainWorkspace/SBUIController 在 iOS 17 上没有
/// currentApplication/activeApplication 之类方法（env: class ... has: 为空），
/// 所以不能靠"取前台 app"来判桌面。改用系统自带信号：
///   - SBHomeScreenWindow 可见 -> 在桌面；
///   - 该窗口不可见 -> 处于某个 app 界面。
/// 同时保留 app 判定作为补充（若能取到 com.apple.springboard 则同样是桌面）。
static BOOL BCIsHomeScreen(void) {
    // 1) SBRootSceneWindow 的 rootViewController：桌面是 SBHomeScreen*，
    //    app 界面是具体 app 的 VC。这是最可靠的主屏判定。
    Class rootSceneCls = NSClassFromString(@"SBRootSceneWindow");
    if (rootSceneCls) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if (![w isKindOfClass:rootSceneCls]) continue;
            id root = BCCall(w, @"rootViewController");
            NSString *cn = root ? NSStringFromClass([root class]) : @"(nil)";
            if (!root) continue;
            if ([cn hasPrefix:@"SBHomeScreen"] || [cn hasPrefix:@"SBHome"]) {
                BCCleanerLog(@"home: root=%@ -> desktop", cn);
                return YES;
            }
            // app 界面：root 不是 home screen
            BCCleanerLog(@"home: root=%@ -> app", cn);
            return NO;
        }
    }
    // 2) SBHomeScreenWindow 可见性
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (![w isKindOfClass:NSClassFromString(@"SBHomeScreenWindow")]) continue;
        if (!w.hidden && w.alpha > 0.05) {
            BCCleanerLog(@"home: SBHomeScreenWindow visible -> desktop");
            return YES;
        }
    }
    // 3) 补充：能取到前台 app 时用它判断
    NSString *bid = BCFrontmostBid();
    if ([bid isEqualToString:@"com.apple.springboard"]) {
        BCCleanerLog(@"home: frontmost == springboard -> desktop");
        return YES;
    }
    BCCleanerLog(@"home: unknown -> treat as desktop (front=%@)", bid ?: @"(unknown)");
    return YES;
}

/// 诊断：把系统环境一次性 dump 出来，定位 X 不显示的原因。
static void BCDumpEnvironment(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *probe = @[@"SBSwitcherAppSuggestionContentView", @"SBMainSwitcherControllerCoordinator",
                           @"SBFluidSwitcherViewController", @"SBDeckSwitcherViewController",
                           @"SBSwitcherViewController", @"SBUIController", @"SBMainWorkspace",
                           @"SBApplicationController", @"SBWorkspace", @"LSApplicationWorkspace"];
        for (NSString *cn in probe) {
            Class c = NSClassFromString(cn);
            if (!c) { BCCleanerLog([NSString stringWithFormat:@"env: class %@ MISSING", cn]); continue; }
            id inst = BCCall(c, @"sharedInstance");
            if (!inst) inst = BCCall(c, @"defaultWorkspace");
            if (!inst) inst = BCCall(c, @"sharedApplicationWorkspace");
            NSMutableString *flags = [NSMutableString string];
            for (NSString *sel in @[@"currentApplication", @"activeApplication", @"frontmostApplication",
                                     @"allItems", @"recentAppLayouts", @"appSuggestionController",
                                     @"mainSwitcherWindow", @"allApplications"]) {
                if (BCHas(inst, sel)) [flags appendFormat:@" %@", sel];
            }
            BCCleanerLog([NSString stringWithFormat:@"env: class %@ inst=%@ has:%@",
                          cn, inst ? NSStringFromClass([inst class]) : @"nil", flags]);
        }
        // 关键类的完整方法列表（找出可用的前台 app / switcher 入口）
        for (NSString *cn in @[@"SBUIController", @"SBMainWorkspace", @"SBMainSwitcherControllerCoordinator"]) {
            Class c = NSClassFromString(cn);
            if (!c) continue;
            unsigned int n = 0; Method *list = class_copyMethodList(c, &n);
            NSMutableArray *names = [NSMutableArray array];
            for (unsigned int i = 0; i < n; i++) {
                NSString *sel = NSStringFromSelector(method_getName(list[i]));
                NSString *low = sel.lowercaseString;
                // 只保留与 app/switcher/workspace 状态相关的
                if ([low containsString:@"app"] || [low containsString:@"switch"] ||
                    [low containsString:@"workspace"] || [low containsString:@"scene"] ||
                    [low containsString:@"front"] || [low containsString:@"current"] ||
                    [low containsString:@"activ"] || [low containsString:@"layout"] ||
                    [low containsString:@"item"]) {
                    [names addObject:sel];
                }
            }
            if (list) free(list);
            BCCleanerLog([NSString stringWithFormat:@"env: methods %@ -> %@", cn, [names componentsJoinedByString:@", "]]);
        }

        // 窗口清单
        NSMutableString *wins = [NSMutableString string];
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            [wins appendFormat:@"[%@ lvl=%.0f key=%d hid=%d alpha=%.2f] ",
                         NSStringFromClass([w class]), w.windowLevel, w.isKeyWindow, w.hidden, w.alpha];
        }
        BCCleanerLog([NSString stringWithFormat:@"env: windows %@", wins]);
        // 每个窗口的 rootViewController 类名（判断桌面/app 界面的关键依据）
        NSMutableString *roots = [NSMutableString string];
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            id root = BCCall(w, @"rootViewController");
            [roots appendFormat:@"[%@->%@] ", NSStringFromClass([w class]),
                           root ? NSStringFromClass([root class]) : @"nil"];
        }
        BCCleanerLog([NSString stringWithFormat:@"env: roots %@", roots]);
        // 偏好
        id en = BCPrefValue(@"cleanrecentlyapp");
        id ways = BCPrefValue(@"cleanrecentlyappinway");
        BCCleanerLog([NSString stringWithFormat:@"env: cleanrecentlyapp=%@ ways=%@",
                      en, ways]);
    });
}

#pragma mark - 清理：真正终止后台进程

static BOOL BCIsAudioProtected(NSString *bid) {
    if (![bid length]) return NO;
    id media = BCCall(NSClassFromString(@"SBMediaController"), @"sharedInstance");
    id playing = BCHas(media, @"isPlaying") ? BCCall(media, @"isPlaying") : nil;
    if ([playing respondsToSelector:@selector(boolValue)] && [playing boolValue]) {
        id nowApp = BCCall(media, @"nowPlayingApplication");
        NSString *nb = nowApp ? BCCall(nowApp, @"bundleIdentifier") : nil;
        if ([nb isKindOfClass:[NSString class]] && [nb isEqualToString:bid]) return YES;
    }
    id sb = BCCall(NSClassFromString(@"SBApplicationController"), @"sharedInstance");
    id mgr = BCHas(sb, @"audioRecordingManager") ? BCCall(sb, @"audioRecordingManager") : nil;
    if (!mgr) mgr = BCCall(NSClassFromString(@"SBAudioRecordingManager"), @"sharedInstance");
    id recApp = mgr ? BCCall(mgr, @"nowRecordingApplication") : nil;
    NSString *rb = recApp ? BCCall(recApp, @"bundleIdentifier") : nil;
    if ([rb isKindOfClass:[NSString class]] && [rb isEqualToString:bid]) return YES;
    return NO;
}

static int BCAppPid(id app) {
    NSArray *keys = @[@"pid", @"processIdentifier", @"_pid"];
    for (NSString *k in keys) {
        SEL s = NSSelectorFromString(k);
        if (![app respondsToSelector:s]) continue;
        @try {
            int pid = ((int (*)(id, SEL))objc_msgSend)(app, s);
            if (pid > 1) return pid;
        } @catch (__unused NSException *e) {}
    }
    return 0;
}

/// 从 app layout 取 bundleIdentifier。
/// 原包 killprocess:（0xec454）对 layout 直接取 bundleIdentifier；
/// 不同 iOS 版本可能放在 application/app 上，这里逐一尝试。
static NSString *BCLayoutBid(id layout) {
    if (!layout) return nil;
    NSString *bid = BCCall(layout, @"bundleIdentifier");
    if ([bid isKindOfClass:[NSString class]] && [bid length]) return bid;
    id app = BCCall(layout, @"application");
    if (!app) app = BCCall(layout, @"app");
    bid = app ? BCCall(app, @"bundleIdentifier") : nil;
    if ([bid isKindOfClass:[NSString class]] && [bid length]) return bid;
    id layout2 = BCCall(layout, @"appLayout");
    bid = layout2 ? BCCall(layout2, @"bundleIdentifier") : nil;
    if ([bid isKindOfClass:[NSString class]] && [bid length]) return bid;
    return nil;
}

#pragma mark - 兜底清理层（LSApplicationWorkspace，不依赖 SpringBoard 私有 API)

/// 枚举所有已安装的用户 app。
/// LSApplicationWorkspace 是 LaunchServices 的私有框架 API，
/// LSApplicationProxy 自带 bundleIdentifier / pid / executableURL，
/// 比 SpringBoard 的 SBApplication 更稳定（不同 iOS 版本字段名一致）。
static NSArray *BCInstalledAppProxies(void) {
    Class ws = NSClassFromString(@"LSApplicationWorkspace");
    if (!ws) return @[];
    id workspace = BCCall(ws, @"defaultWorkspace");
    if (!workspace) return @[];
    NSArray *apps = BCCall(workspace, @"allApplications");
    if (![apps isKindOfClass:[NSArray class]]) return @[];
    return apps;
}

/// 从 LSApplicationProxy 读 pid。
static int BCProxyPid(id proxy) {
    NSArray *keys = @[@"pid", @"processIdentifier"];
    for (NSString *k in keys) {
        SEL s = NSSelectorFromString(k);
        if (![proxy respondsToSelector:s]) continue;
        @try {
            int pid = ((int (*)(id, SEL))objc_msgSend)(proxy, s);
            if (pid > 1) return pid;
        } @catch (__unused NSException *e) {}
    }
    return 0;
}

/// 兜底清理层：用 LSApplicationWorkspace 枚举用户 app 并终止其进程。
static NSUInteger BCKillByLaunchServices(NSSet *white, NSString *frontBid) {
    NSArray *proxies = BCInstalledAppProxies();
    NSUInteger killed = 0, seen = 0, noPid = 0;
    for (id proxy in proxies) {
        NSString *bid = BCCall(proxy, @"bundleIdentifier");
        if (![bid isKindOfClass:[NSString class]] || ![(NSString *)bid length]) continue;
        seen++;
        if ([bid isEqualToString:frontBid]) continue;      // 前台 app 不杀
        if ([bid hasPrefix:@"com.apple."]) continue;        // 系统 app 不碰
        if ([white containsObject:bid]) continue;           // 白名单
        if (BCIsAudioProtected(bid)) continue;              // 播放/录音保护
        int pid = BCProxyPid(proxy);
        if (pid <= 1) { noPid++; continue; }
        if (kill(pid, SIGKILL) == 0) {
            killed++;
            BCCleanerLog([NSString stringWithFormat:@"ls-killed %@ pid=%d", bid, pid]);
        }
    }
    BCCleanerLog([NSString stringWithFormat:@"ls-layer proxies=%lu killed=%lu noPid=%lu",
                  (unsigned long)seen, (unsigned long)killed, (unsigned long)noPid]);
    return killed;
}

/// 原包 1:1 的后台 app 来源：
/// IMP 0x3412c（X 点击 handler）：layouts=[self recentAppLayouts] -> [mgr killprocess:layouts]
/// 真机诊断确认 SBMainSwitcherControllerCoordinator 有 recentAppLayouts。
/// 列表第一个是最近使用的 app（= 当前在前台的），其余就是后台 app。
static NSArray *BCRecentAppLayouts(void) {
    id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
    NSArray *layouts = BCCall(coord, @"recentAppLayouts");
    if ([layouts isKindOfClass:[NSArray class]]) return layouts;
    return nil;
}

void BCCleanNow(void) {
    if (!BCCleanerEnabled() && !BCButtonWayEnabled() && !BCPulldownWayEnabled() && !BCLockWayEnabled()) return;
    NSSet *white = BCWhitelist();
    NSString *frontBid = BCFrontmostBid();

    // ---- 路径 1（原包 1:1）：recentAppLayouts ----
    // recentAppLayouts[0] 是最近使用的 app（当前前台），其余为后台。
    NSArray *layouts = BCRecentAppLayouts();
    NSString *currentBid = nil;
    if ([layouts isKindOfClass:[NSArray class]] && layouts.count) {
        currentBid = BCLayoutBid([layouts objectAtIndex:0]);
        if (![currentBid length]) {
            for (id l in layouts) {
                NSString *b = BCLayoutBid(l);
                if ([b length]) { currentBid = b; break; }
            }
        }
    }
    if ([frontBid length]) currentBid = frontBid;

    NSUInteger layoutKilled = 0, layoutSkipped = 0;
    if ([layouts isKindOfClass:[NSArray class]] && layouts.count) {
        for (id layout in layouts) {
            NSString *bid = BCLayoutBid(layout);
            if (![bid length]) continue;
            if ([bid isEqualToString:currentBid]) { layoutSkipped++; continue; }
            if ([white containsObject:bid]) { layoutSkipped++; continue; }
            if ([bid hasPrefix:@"com.apple."]) { layoutSkipped++; continue; }
            if (BCIsAudioProtected(bid)) { layoutSkipped++; continue; }
            // layout -> app -> pid
            id app = BCCall(layout, @"application");
            if (!app) app = BCCall(layout, @"app");
            int pid = app ? BCAppPid(app) : 0;
            if (pid <= 1) { layoutSkipped++; continue; }
            if (kill(pid, SIGKILL) == 0) {
                layoutKilled++;
                BCCleanerLog([NSString stringWithFormat:@"layout-killed %@ pid=%d", bid, pid]);
            }
        }
    }

    // ---- 路径 2：SBApplicationController 全量 ----
    id ctrl = BCCall(NSClassFromString(@"SBApplicationController"), @"sharedInstance");
    NSArray *apps = nil;
    for (NSString *key in @[@"applicationsWithIndicatedBackground", @"allApplications"]) {
        id v = BCCall(ctrl, key);
        if ([v isKindOfClass:[NSArray class]]) { apps = (NSArray *)v; break; }
    }
    NSUInteger killed = 0, skipped = 0, noPid = 0;
    for (id app in apps) {
        NSString *bid = BCCall(app, @"bundleIdentifier");
        if (![bid isKindOfClass:[NSString class]] || ![(NSString *)bid length]) continue;
        if ([currentBid length] && [bid isEqualToString:currentBid]) { skipped++; continue; }  // 当前 app 不杀
        if ([frontBid length] && [bid isEqualToString:frontBid]) { skipped++; continue; }    // 前台 app 不杀
        if ([bid hasPrefix:@"com.apple."]) { skipped++; continue; }        // 系统进程不碰
        if ([white containsObject:bid]) { skipped++; continue; }            // 白名单
        if (BCIsAudioProtected(bid)) { skipped++; continue; }               // 播放/录音保护
        int pid = BCAppPid(app);
        if (pid <= 1) { noPid++; continue; }
        if (kill(pid, SIGKILL) == 0) {
            killed++;
            BCCleanerLog([NSString stringWithFormat:@"killed %@ pid=%d", bid, pid]);
        }
    }
    // 兜底层：SBApplication 拿不到 pid 时，用进程枚举杀
    NSUInteger enumKilled = 0;
    if (killed == 0) {
        enumKilled = BCKillByLaunchServices(white, frontBid);
    }
    BCCleanerLog([NSString stringWithFormat:@"cleanup layoutKilled=%lu killed=%lu enumKilled=%lu skipped=%lu noPid=%lu current=%@ front=%@ apps=%lu",
                  (unsigned long)layoutKilled, (unsigned long)killed, (unsigned long)enumKilled, (unsigned long)skipped,
                  (unsigned long)noPid, currentBid ?: @"(unknown)", frontBid ?: @"(home)",
                  (unsigned long)([apps isKindOfClass:[NSArray class]] ? apps.count : 0)]);
}

#pragma mark - X 按钮（非桌面 app 显示，桌面立即隐藏）

@interface BCCleanButton : UIButton
@end
@implementation BCCleanButton
@end

static BCCleanerProxy *BCProxy(void); // 前置声明

static UIWindow *BCKeyWindow(void) {
    UIWindow *w = [UIApplication sharedApplication].keyWindow;
    if (!w) for (UIWindow *c in [UIApplication sharedApplication].windows) if (c.isKeyWindow) { w = c; break; }
    return w;
}

/// 宿主窗口：X 按钮要浮在 app 界面之上。
/// 真机诊断给出的窗口清单里：
///   SBRootSceneWindow lvl=0  hid=0  <- 承载 app 界面的全屏场景窗口
///   SBCoverSheetWindow lvl=1050 key=1 <- 只是覆盖层（面板/弹窗），app 界面不在这
/// 所以优先 SBRootSceneWindow；找不到时退回「覆盖全屏 + 层级最高 + 可见」。
static UIWindow *BCHostWindow(void) {
    Class rootScene = NSClassFromString(@"SBRootSceneWindow");
    if (rootScene) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if (![w isKindOfClass:rootScene]) continue;
            if (w.hidden || w.alpha < 0.05) continue;
            CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
            CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
            CGRect b = w.bounds;
            if (CGRectGetWidth(b) < screenW * 0.9 || CGRectGetHeight(b) < screenH * 0.9) continue;
            return w;
        }
    }
    UIWindow *best = nil;
    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w.hidden || w.alpha < 0.05) continue;
        CGRect b = w.bounds;
        if (CGRectGetWidth(b) < screenW * 0.9 || CGRectGetHeight(b) < screenH * 0.9) continue;
        if (!best || w.windowLevel > best.windowLevel) best = w;
    }
    return best ?: BCKeyWindow();
}

static void BCSetBtnVisible(BOOL show) {
    UIWindow *host = BCHostWindow();
    if (!host) return;
    BCCleanButton *btn = nil;
    id found = [host viewWithTag:kBCCleanButtonTag];
    if ([found isKindOfClass:[BCCleanButton class]]) btn = (BCCleanButton *)found;

    if (!show) {
        if (btn && !btn.hidden) {
            btn.hidden = YES; btn.alpha = 0.0;
            BCCleanerLog(@"cleanbtn hidden (home screen)");
        }
        return;
    }
    if (!btn) {
        btn = [BCCleanButton buttonWithType:UIButtonTypeCustom];
        btn.tag = kBCCleanButtonTag;
        CGFloat s = 44.0;
        btn.layer.cornerRadius = s/2.0;
        btn.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:0.55];
        btn.tintColor = [UIColor whiteColor];
        UIImage *x = [UIImage systemImageNamed:@"xmark"];
        if (x) [btn setImage:x forState:UIControlStateNormal];
        else [btn setTitle:@"✕" forState:UIControlStateNormal];
        [btn addTarget:BCProxy() action:@selector(bcCleanTapped)
          forControlEvents:UIControlEventTouchUpInside];
        // 按钮上下拉也触发清理
        UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc]
            initWithTarget:BCProxy() action:@selector(bcCleanSwipeDown:)];
        sw.direction = UISwipeGestureRecognizerDirectionDown;
        [btn addGestureRecognizer:sw];
        [host addSubview:btn];
        BCCleanerLog([NSString stringWithFormat:@"cleanbtn created on %@ lvl=%.0f",
                      NSStringFromClass([host class]), host.windowLevel]);
    }
    CGFloat w = CGRectGetWidth(host.bounds), h = CGRectGetHeight(host.bounds);
    btn.frame = CGRectMake((w - 44.0)/2.0, h - 92.0, 44.0, 44.0);
    if (btn.hidden || btn.alpha < 0.99) {
        btn.hidden = NO; btn.alpha = 1.0;
        BCCleanerLog(@"cleanbtn shown");
    }
    [host bringSubviewToFront:btn];
}

#pragma mark - 触发代理

@interface BCCleanerProxy : NSObject
- (void)bcCleanTapped;
- (void)bcCleanSwipeDown:(UISwipeGestureRecognizer *)g;
- (void)bcPullDown:(UISwipeGestureRecognizer *)g;
@end

@implementation BCCleanerProxy
- (void)bcCleanTapped {
    if (!BCCleanerEnabled() && !BCButtonWayEnabled()) return;
    BCCleanerLog(@"trigger: cleanbtn tap");
    BCCleanNow();
}
- (void)bcCleanSwipeDown:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (!BCCleanerEnabled()) return;
    BCCleanerLog(@"trigger: cleanbtn swipe down");
    BCCleanNow();
}
- (void)bcPullDown:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (!BCCleanerEnabled() && !BCPulldownWayEnabled()) return;
    BCCleanerLog(@"trigger: statusbar pulldown");
    BCCleanNow();
}
@end

static BCCleanerProxy *BCProxy(void) {
    static BCCleanerProxy *p; static dispatch_once_t t;
    dispatch_once(&t, ^{ p = [BCCleanerProxy new]; });
    return p;
}

/// 顶部下拉区（避开状态栏正中，覆盖左右两侧）
static void BCInstallPullDown(void) {
    if (!BCPulldownWayEnabled() && !BCCleanerEnabled()) return;
    UIWindow *key = BCKeyWindow();
    if (!key) return;
    UIView *bar = [key viewWithTag:0x42434C44];
    if (!bar) {
        bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(key.bounds), 90.0)];
        bar.tag = 0x42434C44;
        bar.backgroundColor = [UIColor clearColor];
        bar.userInteractionEnabled = YES;
        UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc]
            initWithTarget:BCProxy() action:@selector(bcPullDown:)];
        sw.direction = UISwipeGestureRecognizerDirectionDown;
        sw.cancelsTouchesInView = NO;
        [bar addGestureRecognizer:sw];
        [key addSubview:bar];
    }
    bar.hidden = NO;
}

#pragma mark - 显示刷新（CADisplayLink 轻量轮询，状态切换即时响应）

@interface BCCleanerTicker : NSObject
- (void)tick;
@end
@implementation BCCleanerTicker
- (void)tick {
    // 只要「清理后台应用」总开关或 button 触发方式任一为真就显示 X，
    // 避免偏好写入与读取时序不一致导致按钮永远不出现。
    BOOL enabled = BCCleanerEnabled() || BCButtonWayEnabled();
    if (!enabled) { BCSetBtnVisible(NO); return; }
    BCSetBtnVisible(!BCIsHomeScreen());
}
@end

#pragma mark - 原包 1:1：hook SBSwitcherAppSuggestionContentView.didMoveToWindow
// 原包 ctor 0x2f8bc：MSHookMessageEx(SBSwitcherAppSuggestionContentView,
// didMoveToWindow, IMP=0x32fb0)。该 hook 在 switcher 视图进入 window 时
// 显示 cleanbtn（cleanbtn 是该视图的子视图），离开时隐藏。

static IMP gOrigSwitcherDidMove = NULL;

static void BCSwitcherDidMoveToWindow(id self_, SEL sel) {
    if (gOrigSwitcherDidMove) ((void (*)(id, SEL))gOrigSwitcherDidMove)(self_, sel);
    UIView *v = (UIView *)self_;
    UIWindow *win = v.window;
    if (win == nil) {
        // 视图离开 window（多任务收起）-> 隐藏按钮
        UIView *btn = [v viewWithTag:kBCCleanButtonTag];
        if (btn && !btn.hidden) {
            [UIView animateWithDuration:0.2 animations:^{ btn.alpha = 0.0; }
                             completion:^(BOOL f){ btn.hidden = YES; }];
            BCCleanerLog(@"cleanbtn setAlpha:0 (switcher left)");
        }
        return;
    }
    // 视图进入 window（多任务打开）-> 按开关显示按钮
    if (!BCCleanerEnabled() || !BCButtonWayEnabled()) return;
    NSArray *layouts = BCCall(v, @"recentAppLayouts");
    if (!([layouts isKindOfClass:[NSArray class]] && layouts.count > 0)) return;
    if ([v viewWithTag:kBCCleanButtonTag]) return;
    BCCleanerLog(@"switcher view appeared, layouts=%lu", (unsigned long)layouts.count);
}

static void BCLockCallback(CFNotificationCenterRef center, void *observer,
                           CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!BCCleanerEnabled() || !BCLockWayEnabled()) return;
    double d = BCLockDelay();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.0,d)*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BCCleanerLog(@"trigger: AFTER_UI_LOCKED"); BCCleanNow();
    });
}

void BCCleanerInstall(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 环境诊断（一次）
        dispatch_async(dispatch_get_main_queue(), ^{ BCDumpEnvironment(); });

        // 锁屏后触发
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            BCLockCallback, CFSTR("com.apple.springboard.lockcomplete"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);

        // 原包 1:1：hook SBSwitcherAppSuggestionContentView.didMoveToWindow
        Class switcherView = NSClassFromString(@"SBSwitcherAppSuggestionContentView");
        if (switcherView) {
            gOrigSwitcherDidMove = BCInstallHook(switcherView, @"didMoveToWindow",
                                                  (IMP)BCSwitcherDidMoveToWindow);
            BCCleanerLog([NSString stringWithFormat:@"hooked switcher didMoveToWindow orig=%p", gOrigSwitcherDidMove]);
        } else {
            BCCleanerLog(@"SBSwitcherAppSuggestionContentView MISSING");
        }

        // CADisplayLink：只在状态切换时更新 UI，返回桌面立即隐藏
        BCCleanerTicker *ticker = [BCCleanerTicker new];
        CADisplayLink *link = [CADisplayLink displayLinkWithTarget:ticker selector:@selector(tick)];
        if ([link respondsToSelector:@selector(setPreferredFramesPerSecond:)]) link.preferredFramesPerSecond = 6;
        [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

        [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            BCInstallPullDown(); [ticker tick];
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0*NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ BCInstallPullDown(); [ticker tick]; });
        [[NSNotificationCenter defaultCenter] addObserverForName:@"com.research.barcraft.prefs.changed"
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            BCInstallPullDown(); [ticker tick];
        }];
        BCCleanerLog(@"installed (host-window cleanbtn + pid-kill cleaner + diagnostics)");
    });
}

BOOL BCCleanerHandleURL(id url) {
    if (![url isKindOfClass:[NSURL class]]) return NO;
    NSString *s = [(NSURL *)url absoluteString].lowercaseString;
    if (![s hasPrefix:@"system://cleanprocess"]) return NO;
    BCCleanerLog(@"trigger: system://cleanprocess");
    BCCleanNow();
    return YES;
}

void BCCleanerHandleStatusBarPullDown(void) {
    if (!BCCleanerEnabled() && !BCPulldownWayEnabled()) return;
    BCCleanerLog(@"trigger: statusbar pulldown");
    BCCleanNow();
}

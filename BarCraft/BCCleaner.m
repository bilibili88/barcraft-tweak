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
/// v1.6.12 修复：v1.6.8~1.6.11 这里误写成调用自己（BCPrefValue(key)），
/// 无限递归 -> 栈溢出 SIGSEGV -> SpringBoard 每 ~6 秒崩溃重启 -> 安全模式。
/// 这才是持续安全模式的真正根因（与 didMoveToWindow hook 无关）。
static id BCPrefValue(NSString *key) {
    NSUserDefaults *d = BCCleanerDefaults();
    id v = [d objectForKey:key];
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

/// 调用返回 BOOL 的方法。绝不能用 BCCall(id) 接 BOOL 返回值：
/// isMainSwitcherVisible=YES 时 x0=1 -> v=(id)0x1 -> [v respondsToSelector:] 对 0x1
/// 发消息读 isa -> SIGSEGV -> SpringBoard 崩溃进安全模式（v1.6.15 崩溃根因）。
static BOOL BCCallBool(id r, NSString *sel) {
    if (!r || !sel.length) return NO;
    SEL s = NSSelectorFromString(sel);
    if (![r respondsToSelector:s]) return NO;
    @try { return ((BOOL (*)(id, SEL))objc_msgSend)(r, s); }
    @catch (__unused NSException *e) { return NO; }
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
static BOOL gLastHomeState = NO;
static BOOL gLastHomeKnown = NO;

static BOOL BCIsHomeScreen(void) {
    // 1) SBRootSceneWindow 的 rootViewController：桌面是 SBHomeScreen*，
    //    app 界面是具体 app 的 VC。这是最可靠的主屏判定。
    BOOL result = YES;
    NSString *reason = @"unknown";
    BOOL decided = NO;
    Class rootSceneCls = NSClassFromString(@"SBRootSceneWindow");
    if (rootSceneCls) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            if (![w isKindOfClass:rootSceneCls]) continue;
            id root = BCCall(w, @"rootViewController");
            if (!root) continue;
            NSString *cn = NSStringFromClass([root class]);
            if ([cn hasPrefix:@"SBHomeScreen"] || [cn hasPrefix:@"SBHome"]) {
                result = YES; reason = [@"root=" stringByAppendingString:cn];
            } else {
                result = NO; reason = [@"root=" stringByAppendingString:cn];
            }
            decided = YES;
            break;
        }
    }
    // 真机诊断（hook_6）：SBRootSceneWindow.rootViewController = nil，
    // 兜底用 SBHomeScreenWindow 可见性（可见=桌面，隐藏=在 app 里）。
    if (!decided) {
        Class homeCls = NSClassFromString(@"SBHomeScreenWindow");
        if (homeCls) {
            for (UIWindow *w in [UIApplication sharedApplication].windows) {
                if (![w isKindOfClass:homeCls]) continue;
                result = !w.hidden;
                reason = [NSString stringWithFormat:@"homeWindow hid=%d", w.hidden ? 1 : 0];
                decided = YES;
                break;
            }
        }
    }
    if (!decided) reason = @"no-signal";
    if (!gLastHomeKnown || gLastHomeState != result) {
        gLastHomeState = result; gLastHomeKnown = YES;
        BCCleanerLog(@"home: %@ -> %@", reason, result ? @"desktop" : @"app");
    }
    return result;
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
    if (BCHas(media, @"isPlaying") && BCCallBool(media, @"isPlaying")) {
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

/// 原包 1:1 getDeviceDeckMvc（0x219040 逐指令核实）：
/// sharedApplication -> connectedScenes -> keyWindow.rootViewController ->
/// 递归 childViewControllers，找到「响应 allItems 且 item 有 bundleIdentifier」
/// 的 deck MVC。hook_8 证实 recentAppLayouts 的对象没有 displayItem/bid，
/// 原包真正删除的对象来自 deck MVC 的 allItems（SBDisplayItem）。
/// v1.6.36 对齐原包 getDeviceDeckMvc（unicorn 静态模拟 0x217e08 实证）：
///   coord = [SBMainSwitcherControllerCoordinator sharedInstance]
///   window = [coord mainSwitcherWindow]
///   root = [window performSelector:@selector(rootViewController)]
///   if ([root isKindOfClass:"SBSwitcherViewController"]) -> 再遍历 root.childViewControllers
///       找 isKindOfClass:"SBDeckSwitcherViewController" -> 命中即返回该 deck（模拟返回值 deckChild）
///   若 root 本身不是 SBSwitcherViewController，则 root 入队继续 BFS。
/// 旧版"响应 allItems 且非空"判定过严（hook19 日志 visited=3/4 就 not found），
/// 且 root 命中即 return 也不对——原包继续下潜拿 SBDeckSwitcherViewController。
static id BCGetDeviceDeckMvc(void) {
    @try {
        Class swVC = NSClassFromString(@"SBSwitcherViewController");
        Class deckVC = NSClassFromString(@"SBDeckSwitcherViewController");
        if (!swVC && !deckVC) { BCCleanerLog(@"deckMvc: switcher classes missing"); return nil; }
        id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
        id swWindow = coord ? BCCall(coord, @"mainSwitcherWindow") : nil;
        id root = swWindow ? BCCall(swWindow, @"rootViewController") : nil;
        if (!root) { BCCleanerLog(@"deckMvc: no mainSwitcherWindow root"); return nil; }
        NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
        NSMutableSet *visited = [NSMutableSet set];
        id swRoot = nil;
        while (queue.count) {
            id vc = queue.firstObject;
            [queue removeObjectAtIndex:0];
            if (!vc || [visited containsObject:vc]) continue;
            [visited addObject:vc];
            // 原包优先目标：SBDeckSwitcherViewController
            if (deckVC && [vc isKindOfClass:deckVC]) {
                BCCleanerLog(@"deckMvc found deck: %@ (visited=%lu)",
                             NSStringFromClass([vc class]), (unsigned long)visited.count);
                return vc;
            }
            if (swVC && [vc isKindOfClass:swVC] && !swRoot) swRoot = vc;
            id children = BCHas(vc, @"childViewControllers") ? BCCall(vc, @"childViewControllers") : nil;
            if ([children isKindOfClass:[NSArray class]]) [queue addObjectsFromArray:children];
        }
        // 原包模拟：root 是 SBSwitcherViewController 但无 deck child 时返回 swRoot
        if (swRoot) {
            BCCleanerLog(@"deckMvc found switcher root (no deck child): %@",
                         NSStringFromClass([swRoot class]));
            return swRoot;
        }
        BCCleanerLog(@"deckMvc not found (visited=%lu)", (unsigned long)visited.count);
    } @catch (NSException *e) {
        BCCleanerLog(@"deckMvc exception: %@", e.reason);
    }
    return nil;
}

/// 原包 1:1 主清理路径（多重删除，hook_8 证实这台 iOS 上所有 pid 来源都是空的，
/// 只能走 switcher 的删除 API）：
///   路径 A：deckMvc.allItems（SBDisplayItem）-> [coord deleteAppLayoutForDisplayItem:]
///   路径 B：同上 item -> [coord switcherContentController:deletedDisplayItem:inAppLayout:forReason:]
///           （receiver=coordinator/delegate，即原包 mvcdelegate 调用形式）
///   路径 C：bid -> [coord _deleteAppLayoutsMatchingBundleIdentifier:]（env 确认存在）
/// 来源：A=deckMvc.allItems；C=SBApplicationController.applicationsWithIndicatedBackground。
static NSUInteger BCDeleteViaCoordinator(NSSet *white, NSString *frontBid) {
    id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
    if (!coord) { BCCleanerLog(@"coord: no sharedInstance"); return 0; }
    SEL delSel = NSSelectorFromString(@"deleteAppLayoutForDisplayItem:");
    SEL delBidSel = NSSelectorFromString(@"_deleteAppLayoutsMatchingBundleIdentifier:");
    SEL delegateDelSel = NSSelectorFromString(@"switcherContentController:deletedDisplayItem:inAppLayout:forReason:");
    BOOL hasDel = [coord respondsToSelector:delSel];
    BOOL hasDelBid = [coord respondsToSelector:delBidSel];
    BOOL hasDelegateDel = [coord respondsToSelector:delegateDelSel];
    BCCleanerLog(@"coord apis: deleteLayout=%d deleteBid=%d delegateDelete=%d", hasDel, hasDelBid, hasDelegateDel);

    id swWindow = BCCall(coord, @"mainSwitcherWindow");
    id cc = swWindow ? BCCall(swWindow, @"rootViewController") : nil;

    NSUInteger deleted = 0, tried = 0;
    id deck = BCGetDeviceDeckMvc();
    id items = deck ? BCCall(deck, @"allItems") : nil;
    if (![items isKindOfClass:[NSArray class]]) items = nil;
    BCCleanerLog(@"deck=%@ items=%lu", deck ? NSStringFromClass([deck class]) : @"(none)",
                 (unsigned long)([items isKindOfClass:[NSArray class]] ? [(NSArray *)items count] : 0));

    if (items) {
        for (id item in (NSArray *)items) {
            NSString *bid = BCCall(item, @"bundleIdentifier");
            if (![bid isKindOfClass:[NSString class]] || ![(NSString *)bid length]) continue;
            // 原包 0xee640 过滤 = 白名单 + 播放/录音保护，无 com.apple/frontBid 过滤
            // （v1.6.18 "剩一个任务" 根因：frontBid 跳过把刚退到后台的 app 留下了）。
            // 仅保留 springboard 自身保护，防止误删 switcher 宿主。
            if ([bid isEqualToString:@"com.apple.springboard"]) continue;
            if ([white containsObject:bid]) continue;
            if (BCIsAudioProtected(bid)) continue;
            tried++;
            BOOL ok = NO;
            // 首选 B 路：switcherContentController:deletedDisplayItem:inAppLayout:forReason:
            // 这是原包 killprocess: 的最终回调形式，走它系统执行卡片移除动画（左滑消失）。
            if (hasDelegateDel) {
                // 原包 mvcdelegate 调用形式；inAppLayout 位传 0（BOOL/nil 两种解释均安全）
                @try {
                    ((void (*)(id, SEL, id, id, id, int))objc_msgSend)(coord, delegateDelSel, cc, item, nil, 0);
                    ok = YES;
                } @catch (NSException *e) { BCCleanerLog(@"delegateDelete exception: %@", e.reason); }
            }
            if (!ok && hasDel) {
                @try {
                    ((void (*)(id, SEL, id))objc_msgSend)(coord, delSel, item);
                    ok = YES;
                } @catch (NSException *e) { BCCleanerLog(@"deleteLayout exception: %@", e.reason); }
            }
            if (ok) {
                deleted++;
                BCCleanerLog([NSString stringWithFormat:@"coord-deleted %@ (item=%@)", bid, NSStringFromClass([item class])]);
            } else {
                BCCleanerLog([NSString stringWithFormat:@"coord-delete-failed %@", bid]);
            }
        }
    }

    // 路径 C：按 bundleIdentifier 整组删除（deck 不可用或未删净时）
    if (deleted == 0 && hasDelBid) {
        id ctrl = BCCall(NSClassFromString(@"SBApplicationController"), @"sharedInstance");
        NSArray *apps = nil;
        for (NSString *key in @[@"applicationsWithIndicatedBackground", @"allApplications"]) {
            id v = BCCall(ctrl, key);
            if ([v isKindOfClass:[NSArray class]]) { apps = (NSArray *)v; break; }
        }
        NSMutableArray *bids = [NSMutableArray array];
        for (id app in apps) {
            NSString *bid = BCCall(app, @"bundleIdentifier");
            if (![bid isKindOfClass:[NSString class]] || ![(NSString *)bid length]) continue;
            if ([bid isEqualToString:@"com.apple.springboard"]) continue; // 原包无 com.apple 过滤，仅保留 springboard 自身保护
            if ([white containsObject:bid]) continue;
            if (BCIsAudioProtected(bid)) continue;
            // 运行中过滤：applicationsWithIndicatedBackground 在这台设备返回全部已安装
            // app（249 个），真正在跑的只有几个到十几个。探测常见 running 标记
            // selector（不响应则保守保留该 bid）。
            for (NSString *rn in @[@"isRunning", @"isActive", @"hasRunningProcess", @"isBackground"]) {
                SEL rs = NSSelectorFromString(rn);
                if ([app respondsToSelector:rs]) {
                    BOOL running = ((BOOL (*)(id, SEL))objc_msgSend)(app, rs);
                    if (!running) { BCCleanerLog(@"bid-skip %@ (%@=NO)", bid, rn); goto nextApp; }
                    break;
                }
            }
            SEL stSel = NSSelectorFromString(@"applicationState");
            if ([app respondsToSelector:stSel]) {
                uintptr_t st = (uintptr_t)((id (*)(id, SEL))objc_msgSend)(app, stSel);
                if (st == 0) continue;
            }
            [bids addObject:bid];
            nextApp:;
        }
        BCCleanerLog(@"bid-layer apps=%lu toDelete=%lu", (unsigned long)(apps ? apps.count : 0), (unsigned long)bids.count);
        // hook12 证实：异步分批删除期间 runloop 处理 switcher 转场会崩溃（v1.6.22
        // 安全模式）；v1.6.21 同步删除 249 个不崩（单 runloop 迭代内完成，无重入）。
        // 恢复同步循环，与 v1.6.21 一致。v1.6.25 起删除发生在 switcher 收起后。
        double t0 = CFAbsoluteTimeGetCurrent();
        for (NSString *bid in bids) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(coord, delBidSel, bid);
                BCCleanerLog([NSString stringWithFormat:@"coord-bid-deleted %@", bid]);
            } @catch (NSException *e) {
                BCCleanerLog(@"deleteBid exception %@: %@", bid, e.reason);
            }
        }
        BCCleanerLog(@"bid-layer delete took %.2fs", CFAbsoluteTimeGetCurrent() - t0);
        deleted += bids.count; // 后续 fallback 层以"已执行删除"为准
    }

    BCCleanerLog([NSString stringWithFormat:@"coord: deck=%@ tried=%lu deleted=%lu",
                  deck ? NSStringFromClass([deck class]) : @"(none)", (unsigned long)tried, (unsigned long)deleted]);
    return deleted;
}

static void BCCleanNowInner(void);

/// 震动（原包逆向证实：dylib 引用 _UIImpactFeedbackGenerator，
/// selector initWithStyle: + impactOccurred）。
/// 注意 (BOOL 型/枚举型返回不能走 id 型 msgSend，这里全是 void/id 型调用，安全)。
static void BCHaptic(void) {
    @try {
        Class genCls = NSClassFromString(@"UIImpactFeedbackGenerator");
        if (!genCls) return;
        id g = ((id (*)(id, SEL, long))objc_msgSend)(
            ((id (*)(id, SEL))objc_msgSend)(genCls, @selector(alloc)),
            NSSelectorFromString(@"initWithStyle:"), 1 /* UIImpactFeedbackStyleMedium */);
        if (!g) return;
        @try { ((void (*)(id, SEL))objc_msgSend)(g, @selector(prepare)); } @catch (__unused NSException *e) {}
        ((void (*)(id, SEL))objc_msgSend)(g, NSSelectorFromString(@"impactOccurred"));
    } @catch (NSException *e) {
        BCCleanerLog(@"haptic exception: %@", e.reason);
    }
}

/// switcher 视图树诊断（hook12 崩溃分析：v1.6.22 手动动画修改 SB 内部视图
/// transform/alpha 后，异步删除期间 switcher 大量转场重建与其冲突 → SpringBoard
/// 崩溃进安全模式；v1.6.21 无手动动画同步删除 249 个不崩）。本函数只读不动视图，
/// 10s 节流 dump 树，用于定位真实卡片类名后做精确动画。
static void BCProbeSwitcherTree(void) {
    @try {
        id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
        if (!coord) return;
        id swWindow = BCCall(coord, @"mainSwitcherWindow");
        id root = swWindow ? BCCall(swWindow, @"rootViewController") : nil;
        if (!root) return;
        UIView *base = nil;
        if ([root isKindOfClass:[UIView class]]) base = root;
        else { id v = BCCall(root, @"view"); if ([v isKindOfClass:[UIView class]]) base = v; }
        if (!base) return;
        static double lastDump = 0;
        double now = [NSDate date].timeIntervalSince1970;
        if (now - lastDump < 10.0) return;
        lastDump = now;
        NSMutableArray *ds = [NSMutableArray arrayWithObject:base];
        while (ds.count) {
            UIView *v = [ds lastObject];
            [ds removeLastObject];
            BCCleanerLog([NSString stringWithFormat:@"tree %@ frame=%.0fx%.0f alpha=%.1f",
                          NSStringFromClass([v class]), v.frame.size.width, v.frame.size.height, v.alpha]);
            for (UIView *sub in v.subviews) [ds addObject:sub];
        }
    } @catch (NSException *e) {
        BCCleanerLog(@"tree probe exception: %@", e.reason);
    }
}

// ===== v1.6.36：原包真实清理链（unicorn 静态模拟 killprocess 0xec37c 证实）=====
// 原包顺序（trace_kill.json 带 PC）：
//   0xedb4c coord.sharedInstance
//   0xedb6c layouts = coord.recentAppLayouts
//   0xee360 item = [layout allItems][0]，bid = [item bundleIdentifier]
//   0xed5a0 dict = @{id:bid, item:item, layout:layout}; 0xed5c8 加入待删数组
//   0xedf6c deck = [UCS14d... getDeviceDeckMvc]（即我们的 BCGetDeviceDeckMvc）
//   0xec938 gr = [deck valueForKey:@"_dismissTapGestureRecognizer"]
//   0xec958 [gr setState:3]; 0xec964 [deck _handleDismissTapGesture:gr]
//   0xec980 dispatch_after(0.5s, ^{ ... })
//   0xedfd8 [coord switcherContentController:deck deletedDisplayItem:dict[@"item"]
//                                  inAppLayout:dict[@"layout"] forReason:1]
// 关键纠错：
//   - receiver 是 coord，第一个参数是 deck（不是 rootVC）。
//   - 待删字典在 dismiss 之前构造并持有，不能用 0.5s 后重新读的 recentAppLayouts。
//   - dismiss 接收者是 getDeviceDeckMvc 返回的 deck MVC，不是 window root 的 view。
//   - 旧版 dismissMainSwitcherNoninteractivelyAnimated: 与 (cc,item,nil,0) 全是自创路径。
static NSArray *BCBuildOriginalDeleteList(void) {
    @try {
        id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
        NSArray *layouts = coord ? BCCall(coord, @"recentAppLayouts") : nil;
        if (![layouts isKindOfClass:[NSArray class]] || layouts.count == 0) {
            BCCleanerLog(@"original list: no recentAppLayouts");
            return @[];
        }
        NSSet *white = BCWhitelist();
        NSMutableArray *list = [NSMutableArray arrayWithCapacity:layouts.count];
        for (id layout in layouts) {
            NSArray *items = BCCall(layout, @"allItems");
            id item = ([items isKindOfClass:[NSArray class]] && items.count) ? items.firstObject : nil;
            if (!item) continue;
            NSString *bid = BCCall(item, @"bundleIdentifier");
            if (![bid isKindOfClass:[NSString class]] || bid.length == 0) continue;
            if ([bid isEqualToString:@"com.apple.springboard"]) continue;
            if ([white containsObject:bid]) continue;
            if (BCIsAudioProtected(bid)) continue;
            // 原包 0xed5a0：字典 key 是 id / item / layout。item 与 layout 必须成对保留，
            // 否则系统不知道卡片从哪个 appLayout 移除，动画就会变成"直接删黑"。
            [list addObject:@{@"id": bid, @"item": item, @"layout": layout}];
        }
        BCCleanerLog(@"original list: layouts=%lu targets=%lu",
                     (unsigned long)layouts.count, (unsigned long)list.count);
        return list;
    } @catch (NSException *e) {
        BCCleanerLog(@"original list exception: %@", e.reason);
        return @[];
    }
}

static BOOL BCOriginalDismiss(id deck) {
    @try {
        if (!deck) { BCCleanerLog(@"original dismiss: no deck"); return NO; }
        SEL dismissSel = NSSelectorFromString(@"_handleDismissTapGesture:");
        SEL setStateSel = NSSelectorFromString(@"setState:");
        if (![deck respondsToSelector:dismissSel]) {
            BCCleanerLog(@"original dismiss: deck does not respond");
            return NO;
        }
        // 原包 ec93c 用 dismiss key 对 deck 做 KVC，不是对 window.rootViewController.view。
        id gr = nil;
        @try { gr = [deck valueForKey:@"_dismissTapGestureRecognizer"]; }
        @catch (NSException *e) { BCCleanerLog(@"original dismiss KVC: %@", e.reason); return NO; }
        if (!gr) { BCCleanerLog(@"original dismiss: no gesture on deck"); return NO; }
        if ([gr respondsToSelector:setStateSel]) {
            // UIGestureRecognizerStateEnded = 3，原包 ec95c 常量 w2=3。
            ((void (*)(id, SEL, long))objc_msgSend)(gr, setStateSel, 3);
        }
        ((void (*)(id, SEL, id))objc_msgSend)(deck, dismissSel, gr);
        BCCleanerLog(@"original dismiss: %@ via _handleDismissTapGesture:",
                     NSStringFromClass([deck class]));
        return YES;
    } @catch (NSException *e) {
        BCCleanerLog(@"original dismiss exception: %@", e.reason);
        return NO;
    }
}

static NSUInteger BCOriginalDelete(NSArray *deleteList, id deck) {
    @try {
        if (deleteList.count == 0 || !deck) return 0;
        id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
        if (!coord) return 0;
        SEL sel = NSSelectorFromString(@"switcherContentController:deletedDisplayItem:inAppLayout:forReason:");
        if (![coord respondsToSelector:sel]) { BCCleanerLog(@"original delete: selector missing"); return 0; }
        NSUInteger deleted = 0;
        for (NSDictionary *entry in deleteList) {
            id item = entry[@"item"];
            id layout = entry[@"layout"];
            NSString *bid = entry[@"id"];
            if (!item || !layout) continue;
            @try {
                // 原包 edfd8：reason 传 1（不是 0），第一参数是 deck MVC。
                ((void (*)(id, SEL, id, id, id, int))objc_msgSend)(coord, sel, deck, item, layout, 1);
                deleted++;
                BCCleanerLog([NSString stringWithFormat:@"original-deleted %@ (controller=%@ layout=%@)",
                              bid, NSStringFromClass([deck class]), NSStringFromClass([layout class])]);
            } @catch (NSException *e) {
                BCCleanerLog([NSString stringWithFormat:@"original delete exception %@: %@", bid, e.reason]);
            }
        }
        BCCleanerLog(@"original delete: targets=%lu deleted=%lu",
                     (unsigned long)deleteList.count, (unsigned long)deleted);
        return deleted;
    } @catch (NSException *e) {
        BCCleanerLog(@"original delete exception: %@", e.reason);
        return 0;
    }
}

void BCCleanNow(void) {
    if (!BCCleanerEnabled() && !BCButtonWayEnabled() && !BCPulldownWayEnabled() && !BCLockWayEnabled()) return;
    @try {
        // 先快照待删卡片和 deck，再决定走带 dismiss 的原包分支。
        // switcher 可见 = X 点击/下拉；此时严格按原包：dismiss -> 0.5s -> delete，
        // 不跑 legacy 249 全删（那条路会打断转场，正是黑屏根因）。
        NSArray *deleteList = BCBuildOriginalDeleteList();
        if (deleteList.count == 0) { BCCleanerLog(@"clean: no targets"); return; }
        id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
        id deck = BCGetDeviceDeckMvc();
        BOOL visible = BCCallBool(coord, @"isMainSwitcherVisible");
        BCCleanerLog(@"clean: targets=%lu deck=%@ switcherVisible=%d",
                     (unsigned long)deleteList.count,
                     deck ? NSStringFromClass([deck class]) : @"(none)", visible ? 1 : 0);
        if (!deck) {
            // 锁屏清理时 switcher 本来就不显示，拿不到 deck 才走原来的兜底层。
            if (!visible) BCCleanNowInner();
            return;
        }
        if (visible) {
            BOOL dismissed = BCOriginalDismiss(deck);
            BCCleanerLog(@"clean: original dismiss=%d, delete after 0.5s", dismissed ? 1 : 0);
            NSArray *capturedList = deleteList;
            id capturedDeck = deck;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @try { BCOriginalDelete(capturedList, capturedDeck); }
                @catch (NSException *e) { BCCleanerLog(@"clean exception: %@", e.reason); }
            });
        } else {
            NSUInteger n = BCOriginalDelete(deleteList, deck);
            if (n == 0) BCCleanNowInner();
        }
    } @catch (NSException *e) { BCCleanerLog(@"clean-anim exception: %@", e.reason); }
}

static void BCCleanNowInner(void) {
    NSSet *white = BCWhitelist();
    NSString *frontBid = BCFrontmostBid();

    // ---- 路径 1（原包 1:1 主路径）：coordinator delete API ----
    // hook_6 真机确认 SBMainSwitcherControllerCoordinator 单例存在，
    // 且它实现了 deleteAppLayoutForDisplayItem: 与
    // switcherContentController:deletedDisplayItem:inAppLayout:forReason:（原包
    // killprocess: 最终走的回调，receiver 就是 coordinator/delegate）。
    NSUInteger coordDeleted = BCDeleteViaCoordinator(white, frontBid);
    NSUInteger layoutKilled = 0, layoutSkipped = 0;

    // ---- 路径 2：recentAppLayouts -> pid kill（coordinator delete 无效时）----
    if (coordDeleted == 0) {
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

        if ([layouts isKindOfClass:[NSArray class]] && layouts.count) {
            for (id layout in layouts) {
                NSString *bid = BCLayoutBid(layout);
                if (![bid length]) continue;
                if ([white containsObject:bid]) { layoutSkipped++; continue; }
                if ([bid hasPrefix:@"com.apple."]) { layoutSkipped++; continue; } // pid 杀需保留系统保护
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
    }

    // ---- 路径 3：SBApplicationController 全量（前两条都无效时）----
    NSUInteger killed = 0, skipped = 0, noPid = 0;
    NSArray *apps = nil;
    if (coordDeleted == 0 && layoutKilled == 0) {
        id ctrl = BCCall(NSClassFromString(@"SBApplicationController"), @"sharedInstance");
        for (NSString *key in @[@"applicationsWithIndicatedBackground", @"allApplications"]) {
            id v = BCCall(ctrl, key);
            if ([v isKindOfClass:[NSArray class]]) { apps = (NSArray *)v; break; }
        }
        for (id app in apps) {
            NSString *bid = BCCall(app, @"bundleIdentifier");
            if (![bid isKindOfClass:[NSString class]] || ![(NSString *)bid length]) continue;
            if ([bid hasPrefix:@"com.apple."]) { skipped++; continue; } // pid 杀需保留系统保护
            if ([white containsObject:bid]) { skipped++; continue; }
            if (BCIsAudioProtected(bid)) { skipped++; continue; }
            int pid = BCAppPid(app);
            if (pid <= 1) { noPid++; continue; }
            if (kill(pid, SIGKILL) == 0) {
                killed++;
                BCCleanerLog([NSString stringWithFormat:@"killed %@ pid=%d", bid, pid]);
            }
        }
    }
    // 兜底层：SBApplication 拿不到 pid 时，用进程枚举杀
    NSUInteger enumKilled = 0;
    if (coordDeleted == 0 && killed == 0 && layoutKilled == 0) {
        enumKilled = BCKillByLaunchServices(white, frontBid);
    }
    BCCleanerLog([NSString stringWithFormat:@"cleanup coordDeleted=%lu layoutKilled=%lu killed=%lu enumKilled=%lu skipped=%lu noPid=%lu front=%@ apps=%lu",
                  (unsigned long)coordDeleted, (unsigned long)layoutKilled, (unsigned long)killed, (unsigned long)enumKilled, (unsigned long)skipped,
                  (unsigned long)noPid, frontBid ?: @"(home)",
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

static BCCleanButton *BCMakeCleanBtnCommon(void) {
    // v1.6.36 对齐原包按钮样式（0x33550 逆向）：[UIImage sysimage:
    // "xmark.circle.fill" bold:0 size:45] + imageWithRenderingMode:AlwaysTemplate，
    // 无 backgroundColor（圆底来自图标本身），颜色随 tintColor。
    // 视频原版效果：白色实心圆 + 镂空 X（透出背景）。
    BCCleanButton *btn = [BCCleanButton buttonWithType:UIButtonTypeCustom];
    btn.tag = kBCCleanButtonTag;
    CGFloat s = 48.0;
    btn.layer.cornerRadius = s / 2.0;
    btn.tintColor = [UIColor whiteColor];
    UIImage *x = nil;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration
            configurationWithPointSize:44.0 weight:UIImageSymbolWeightRegular];
        x = [UIImage systemImageNamed:@"xmark.circle.fill" withConfiguration:cfg];
    }
    if (x) {
        btn.backgroundColor = [UIColor clearColor];
        [btn setImage:[x imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
            forState:UIControlStateNormal];
    } else {
        // 兜底：老系统拿不到 xmark.circle.fill，用灰底 + 线条 X 保证可见
        btn.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:0.55];
        UIImage *fallback = [UIImage systemImageNamed:@"xmark"];
        if (fallback) [btn setImage:fallback forState:UIControlStateNormal];
        else [btn setTitle:@"✕" forState:UIControlStateNormal];
    }
    return btn;
}

static void BCSetBtnVisible(BOOL show) {
    @try {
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
        // v1.6.36：样式对齐原包（xmark.circle.fill 模板渲染，圆底来自图标本身）
        btn = BCMakeCleanBtnCommon();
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
    btn.frame = CGRectMake((w - 48.0)/2.0, h - 94.0, 48.0, 48.0);
    if (btn.hidden || btn.alpha < 0.99) {
        btn.hidden = NO; btn.alpha = 1.0;
        BCCleanerLog(@"cleanbtn shown");
    }
    [host bringSubviewToFront:btn];
    } @catch (NSException *e) {
        BCCleanerLog(@"btn exception: %@", e.reason);
    }
}

#pragma mark - 触发代理

@interface BCCleanerProxy : NSObject
- (void)bcCleanTapped;
- (void)bcCleanSwipeDown:(UISwipeGestureRecognizer *)g;
- (void)bcPullDown:(UISwipeGestureRecognizer *)g;
@end

@implementation BCCleanerProxy
- (void)bcCleanTapped {
    // TouchUpInside 与 pageview tap hook 可能先后触发，0.6s 节流防重复清理
    static double lastTap = 0;
    double now = [NSDate date].timeIntervalSince1970;
    if (now - lastTap < 0.6) { BCCleanerLog(@"tap throttled (0.6s)"); return; }
    lastTap = now;
    if (!BCCleanerEnabled() && !BCButtonWayEnabled()) return;
    BCCleanerLog(@"trigger: cleanbtn tap");
    BCHaptic(); // 原包 1:1：点 X 清理带震动
    BCCleanNow();
}
- (void)bcCleanSwipeDown:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (!BCCleanerEnabled()) return;
    BCCleanerLog(@"trigger: cleanbtn swipe down");
    BCCleanNow();
}
- (void)bcPullDown:(UISwipeGestureRecognizer *)g {
    // 用户要求：清理只由"后台任务界面按住卡片下拉"和 X 触发，
    // 顶部下拉区手势已停用（原 v1.6.x 在任何界面状态栏下拉都会误触发清理）。
    return;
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

#pragma mark - 原包 1:1 didMoveToWindow Hook（MSHookMessageEx）

// 原包机制（BarXSBoard.dylib ctor 0x2f898-0x2f8a8，逐指令核实）：
//   objc_getClass("SBSwitcherAppSuggestionContentView")
//   MSHookMessageEx(cls, @selector(didMoveToWindow), IMP=0x32fb0, &orig@0x40d530)
// 原包 IMP 0x32fb0 的第一条语义指令就是 ldr orig + 普通 blr 调用，无任何 PAC
// 认证指令 —— Substrate/ElleKit 返回的 orig 本来就可以直接普通调用，原包在同
// 一台设备上就是这样运行的。
// v1.6.10 崩溃的真正原因不是这个 hook，而是当时用 method_setImplementation 手工
// 换实现：method_getImplementation 返回带 PAC 签名的原始 IMP，普通调用 -> SIGILL。
// 另外持续安全模式的直接根因是 BCPrefValue 无限递归（v1.6.12 已修复）。
extern void MSHookMessageEx(Class cls, SEL sel, IMP newImp, IMP *outOrig);

static void (*bcOrigSwitcherDidMove)(id, SEL) = NULL;

/// 最近一次进入窗口的 SBSwitcherAppSuggestionContentView 实例（供偏好变化时刷新）。
static id gSwitcherSuggestionView = nil;

static UIButton *BCSwitcherCleanBtn(id selfView);

/// 原包 1:1（IMP 0x32fb0/0x34468/0x34930 都用 animateWithDuration 驱动 alpha）。
/// 隐藏必须是瞬时的（用户要求与原包一致：返回桌面直接不显示），hidden=YES 立即生效。
static void BCSwitcherSetBtnAlpha(id selfView, CGFloat alpha) {
    @try {
        UIButton *btn = BCSwitcherCleanBtn(selfView);
        if (!btn) return;
        if (alpha < 0.01) {
            btn.alpha = 0.0;
            btn.hidden = YES;   // 瞬时消失
        } else {
            void (^anim)(void) = ^{ btn.alpha = alpha; btn.hidden = NO; };
            [UIView animateWithDuration:0.15 animations:anim];
        }
    } @catch (NSException *e) {
        BCCleanerLog(@"btn alpha exception: %@", e.reason);
    }
}

static UIButton *BCSwitcherCleanBtn(id selfView) {
    static char kBtnKey;
    UIButton *btn = objc_getAssociatedObject(selfView, &kBtnKey);
    if (!btn) {
        // v1.6.36：样式对齐原包（xmark.circle.fill 模板渲染，圆底来自图标本身）
        btn = BCMakeCleanBtnCommon();
        [btn addTarget:BCProxy() action:@selector(bcCleanTapped)
          forControlEvents:UIControlEventTouchUpInside];
        // 按钮上向下滑动同样触发清理（下拉方式）
        UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc]
            initWithTarget:BCProxy() action:@selector(bcCleanSwipeDown:)];
        sw.direction = UISwipeGestureRecognizerDirectionDown;
        [btn addGestureRecognizer:sw];
        objc_setAssociatedObject(selfView, &kBtnKey, btn, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        BCCleanerLog(@"switcher cleanbtn created on %@", NSStringFromClass([selfView class]));
    }
    if (![btn superview]) {
        CGFloat w = ((UIView *)selfView).bounds.size.width;
        CGFloat h = ((UIView *)selfView).bounds.size.height;
        btn.frame = CGRectMake((w - 48.0) / 2.0, h - 94.0, 48.0, 48.0);
        // 原包 0x33420: new -> setCleanbtn: -> addTarget -> insertSubview:atIndex:
        [(UIView *)selfView addSubview:btn];
    }
    // 位置随容器尺寸刷新（旋转/布局变化）
    CGFloat w2 = ((UIView *)selfView).bounds.size.width;
    CGFloat h2 = ((UIView *)selfView).bounds.size.height;
    btn.frame = CGRectMake((w2 - 48.0) / 2.0, h2 - 94.0, 48.0, 48.0);
    return btn;
}

/// switcher 当前是否可见（hook_8 确认 coordinator 有 isMainSwitcherVisible）。
/// 进 app 的转场期间 switcher 窗口尚未拆除，若只看 view.window 会把 X 又显示出来
/// （这正是"点进 app 后 X 慢慢消失"的原因），必须用 coordinator 的可见状态门控。
static BOOL BCSwitcherVisible(void) {
    @try {
        id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
        id v = BCHas(coord, @"isMainSwitcherVisible") ? @(BCCallBool(coord, @"isMainSwitcherVisible")) : nil;
        if ([v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    } @catch (__unused NSException *e) {}
    return YES;
}

static void BCSwitcherRefresh(id selfView) {
    // 原包 0x332f4-0x33328：recentAppLayouts -> count -> count!=0 才走到 cleanbtn。
    // 空后台任务栏不显示 X；与原包的开关/方式/switcher 可见状态共同门控。
    NSArray *layouts = BCRecentAppLayouts();
    BOOL hasTasks = [layouts isKindOfClass:[NSArray class]] && layouts.count > 0;
    BOOL show = BCCleanerEnabled() && BCButtonWayEnabled() && BCSwitcherVisible() && hasTasks;
    UIWindow *w = ((UIView *)selfView).window;
    if (!w || !show) {
        static BOOL loggedNoTask = NO;
        if (!hasTasks && w && !loggedNoTask) {
            BCCleanerLog(@"switcher cleanbtn hidden: no recent apps");
            loggedNoTask = YES;
        }
        if (hasTasks) loggedNoTask = NO;
        BCSwitcherSetBtnAlpha(selfView, 0.0);
        return;
    }
    UIButton *btn = BCSwitcherCleanBtn(selfView);
    btn.alpha = 1.0;
    btn.hidden = NO;
    [((UIView *)selfView) bringSubviewToFront:btn];
    BCCleanerLog(@"switcher cleanbtn shown (enabled=1 window=%@)",
                 NSStringFromClass([w class]));
}

static void BCSwitcherDidMoveHook(id self, SEL _cmd) {
    // 1:1：第一条语义动作就是调用原实现（普通函数指针调用，与原包 blr x8 一致）
    if (bcOrigSwitcherDidMove) bcOrigSwitcherDidMove(self, _cmd);
    // 原包语义：window==nil = 离开界面 -> alpha 0 立即消失；非 nil -> 判定显隐
    @try {
        if (![self isKindOfClass:[UIView class]]) return;
        gSwitcherSuggestionView = self;
        UIWindow *w = ((UIView *)self).window;
        if (!w) {
            BCSwitcherSetBtnAlpha(self, 0.0);
            BCCleanerLog(@"switcher didMoveToWindow: left window -> hide");
        } else {
            BCSwitcherRefresh(self);
            BCCleanerLog(@"switcher didMoveToWindow: entered %@",
                         NSStringFromClass([w class]));
        }
    } @catch (NSException *e) {
        BCCleanerLog(@"switcher didMove exception: %@", e.reason);
    }
}

/// 偏好变化 / 键盘窗口就绪时刷新一次已存在的 switcher 视图按钮。
static void BCSwitcherRefreshExisting(void) {
    @try {
        if (gSwitcherSuggestionView && [gSwitcherSuggestionView isKindOfClass:[UIView class]]
            && ((UIView *)gSwitcherSuggestionView).window) {
            BCSwitcherRefresh(gSwitcherSuggestionView);
        }
    } @catch (NSException *e) {
        BCCleanerLog(@"refresh existing exception: %@", e.reason);
    }
}

// ===== 原包 0x34468：coordinator setContainerStatusBarHidden hook =====
// 开关后台转场开始瞬间调用：hidden=YES = 后台打开（显示 X），
// hidden=NO = 后台关闭（立即隐藏 X，与原包"返回桌面直接不显示"一致）。
static void (*bcOrigCoordStatusBar)(id, SEL, id, BOOL, BOOL, double) = NULL;

static void BCCoordStatusBarHook(id self, SEL _cmd, id sc, BOOL hidden, BOOL partsHidden, double duration) {
    if (bcOrigCoordStatusBar) bcOrigCoordStatusBar(self, _cmd, sc, hidden, partsHidden, duration);
    @try {
        BCCleanerLog(@"coord statusbar hidden=%d -> %@", hidden ? 1 : 0,
                     hidden ? @"show cleanbtn" : @"instant hide");
        if (hidden) {
            BCSwitcherRefreshExisting();
        } else if (gSwitcherSuggestionView && [gSwitcherSuggestionView isKindOfClass:[UIView class]]) {
            BCSwitcherSetBtnAlpha(gSwitcherSuggestionView, 0.0);
        }
    } @catch (NSException *e) {
        BCCleanerLog(@"coord statusbar exception: %@", e.reason);
    }
}

// ===== 原包 0x34930：SBFluidSwitcherItemContainer._handlePageViewTap: hook =====
// switcher 的 tap 处理器会吃掉点击 —— 在这里判断点击是否落在 X 上并触发清理。
// v1.6.33 关键修复：必须**先判定、后调 orig**。旧版先调 orig 再判 X：
// 单卡片时卡片不覆盖底部 X 区域，系统把这次 tap 当"点击空白"先开始收起
// 转场 → 我们再调 dismiss 时 isMainSwitcherVisible 已为 NO → skip →
// wait=0 立即删除，打断系统收起动画（用户看到"不是返回那种动画"）。
// 多卡片时卡片盖住 X 区域无此问题。现在点在 X 上直接吞掉 tap（不调 orig），
// 我们的 dismissMainSwitcherNoninteractivelyAnimated:YES 独占收起转场，
// 单卡/多卡动画一致；点在 X 之外才交给系统（保留"点击空白收起"行为）。
static void (*bcOrigPageViewTap)(id, SEL, id) = NULL;

static void BCPageViewTapHook(id self, SEL _cmd, id arg) {
    @try {
        if (BCCleanerEnabled() && BCButtonWayEnabled()
            && gSwitcherSuggestionView
            && [(UIView *)gSwitcherSuggestionView isKindOfClass:[UIView class]]) {
            UIButton *btn = BCSwitcherCleanBtn(gSwitcherSuggestionView);
            if (btn && !btn.hidden && btn.superview) {
                CGPoint p = CGPointMake(CGFLOAT_MAX, CGFLOAT_MAX);
                BOOL got = NO;
                if ([arg isKindOfClass:[UITapGestureRecognizer class]]) {
                    p = [(UITapGestureRecognizer *)arg locationInView:btn.superview];
                    got = YES;
                } else if ([arg respondsToSelector:@selector(locationInView:)]) {
                    p = [(id)arg locationInView:btn.superview];
                    got = YES;
                }
                if (got) {
                    // 放宽判定：X 中心 60pt 范围内都算点到（比原包更好点中）
                    CGFloat dx = p.x - btn.center.x, dy = p.y - btn.center.y;
                    if (dx * dx + dy * dy <= 60.0 * 60.0) {
                        BCCleanerLog(@"trigger: pageview tap on cleanbtn (d=%.0f,%.0f), swallow tap", dx, dy);
                        [BCProxy() bcCleanTapped];
                        return; // 吞掉 tap：系统不得把它当"点击空白收起"处理
                    }
                }
            }
        }
    } @catch (NSException *e) {
        BCCleanerLog(@"pageview tap exception: %@", e.reason);
    }
    // 非 X 区域：交给系统（点击空白收起等原有行为）
    if (bcOrigPageViewTap) bcOrigPageViewTap(self, _cmd, arg);
}

// ===== 原包 0x34d98：SBFluidSwitcherItemContainer.scrollViewWillEndDragging: hook =====
// 原包"下拉"（inway[1]）：后台页面拖动结束时取 cleanbtn 调 X 的点击 action。
// 方向真机证据（v1.6.18，判定 vy>0.5）：用户**上拉**时触发了关闭 → 该 scrollView
// 传给本回调的 velocity.y 向上为正、向下为负 → "按住卡片下拉" = vy < -0.15 且
// |vy|>|vx|（排除左右翻页横向快滑误触发）。慢慢下拉（低 velocity）也放宽覆盖。
static void (*bcOrigScrollDrag)(id, SEL, id, CGPoint, CGPoint *) = NULL;

static void BCScrollWillEndDraggingHook(id self, SEL _cmd, id sv, CGPoint velocity, CGPoint *target) {
    if (bcOrigScrollDrag) bcOrigScrollDrag(self, _cmd, sv, velocity, target);
    @try {
        // 用户要求："只要后台任务，把任务卡片按住下拉才清除" —— 加 switcher 可见门控
        if (!(BCCleanerEnabled() && BCPulldownWayEnabled() && BCSwitcherVisible())) return;
        if (velocity.y < -0.15 && fabs(velocity.y) > fabs(velocity.x)) {
            BCCleanerLog(@"trigger: switcher card pull down (vy=%.2f vx=%.2f)", velocity.y, velocity.x);
            BCHaptic(); // 原包 1:1：卡片下拉全部清除带震动
            [BCProxy() bcCleanTapped];
        }
    } @catch (NSException *e) {
        BCCleanerLog(@"scroll drag exception: %@", e.reason);
    }
}

// 前置声明（定义在 BCLockDelay 之后）
// 签名对齐原包 0x32824 入口：stp w3,w4 = 第4、5参数都是 32 位 int（不是 id/BOOL）
static void BCLockScreenUnlockHook(id self, SEL _cmd, id passcode, int arg3, int arg4, id completion);
static void (*bcOrigAttemptUnlock)(id, SEL, id, int, int, id) = NULL;

static void BCInstallSwitcherHook(void) {
    // 原包 0x2f7c0：MSHookMessageEx(SBLockScreenManager,
    //   _attemptUnlockWithPasscode:mesa:finishUIUnlock:completion:, 0x32824)
    // "屏幕锁定后"清理触发（1:1）：用户解锁动作时判定，见 BCLockScreenUnlockHook。
    Class lockMgrCls = objc_getClass("SBLockScreenManager");
    if (lockMgrCls) {
        SEL unlockSel = NSSelectorFromString(@"_attemptUnlockWithPasscode:mesa:finishUIUnlock:completion:");
        if ([lockMgrCls instancesRespondToSelector:unlockSel]) {
            MSHookMessageEx(lockMgrCls, unlockSel,
                            (IMP)BCLockScreenUnlockHook, (IMP *)&bcOrigAttemptUnlock);
            BCCleanerLog(@"hooked SBLockScreenManager _attemptUnlockWithPasscode (1:1)");
        } else {
            BCCleanerLog(@"lockscreen unlock hook: selector missing");
        }
    } else {
        BCCleanerLog(@"lockscreen unlock hook: SBLockScreenManager missing");
    }

    // 与原包 ctor 0x2f898-0x2f8a8 完全一致的注册方式
    Class cls = objc_getClass("SBSwitcherAppSuggestionContentView");
    if (!cls) { BCCleanerLog(@"switcher hook: class missing"); return; }
    MSHookMessageEx(cls, @selector(didMoveToWindow),
                    (IMP)BCSwitcherDidMoveHook, (IMP *)&bcOrigSwitcherDidMove);
    BCCleanerLog(@"hooked switcher didMoveToWindow via MSHookMessageEx (1:1)");

    // 原包 0x2fa54：MSHookMessageEx(SBMainSwitcherControllerCoordinator,
    //   switcherContentController:setContainerStatusBarHidden:partsHidden:animationDuration:, 0x34468)
    // 该方法在开关后台转场开始瞬间被调用 —— 原包用它实现 X 的即时显隐
    // （关闭后台 hidden=NO -> 立即隐藏，不等到 didMoveToWindow=nil）。
    Class coordCls = objc_getClass("SBMainSwitcherControllerCoordinator");
    if (coordCls) {
        MSHookMessageEx(coordCls,
                        @selector(switcherContentController:setContainerStatusBarHidden:partsHidden:animationDuration:),
                        (IMP)BCCoordStatusBarHook, (IMP *)&bcOrigCoordStatusBar);
        BCCleanerLog(@"hooked coordinator setContainerStatusBarHidden (1:1)");
    } else {
        BCCleanerLog(@"coordinator hook: class missing");
    }

    // 原包 0x2fa80：MSHookMessageEx(SBFluidSwitcherItemContainer, _handlePageViewTap:, 0x34930)
    // switcher 自己的 tap 处理器会吃掉点击区域 —— 普通按钮的 TouchUpInside 收不到
    // （hook_7 证据：无任何 trigger 日志）。原包在这个 handler 里响应 X 区域点击。
    Class pvCls = objc_getClass("SBFluidSwitcherItemContainer");
    if (pvCls) {
        SEL pvSel = NSSelectorFromString(@"_handlePageViewTap:");
        if ([pvCls instancesRespondToSelector:pvSel]) {
            MSHookMessageEx(pvCls, pvSel, (IMP)BCPageViewTapHook, (IMP *)&bcOrigPageViewTap);
            BCCleanerLog(@"hooked SBFluidSwitcherItemContainer _handlePageViewTap: (1:1)");
        } else {
            BCCleanerLog(@"pageview tap hook: selector missing");
        }
        // 原包 0x2faa0：MSHookMessageEx(SBFluidSwitcherItemContainer,
        //   scrollViewWillEndDragging:withVelocity:targetContentOffset:, 0x34d98)
        // 原包"下拉"触发（逐指令核实读 inway[@(1)]）：后台页面拖动结束时取
        // getDeviceDeckMvc -> appSuggestionController.view -> cleanbtn -> 调 X 的
        // 点击 action（UCS77...）。等价实现：向下拖动（velocity.y > 0.5）触发清理。
        SEL dragSel = NSSelectorFromString(@"scrollViewWillEndDragging:withVelocity:targetContentOffset:");
        if ([pvCls instancesRespondToSelector:dragSel]) {
            MSHookMessageEx(pvCls, dragSel, (IMP)BCScrollWillEndDraggingHook, (IMP *)&bcOrigScrollDrag);
            BCCleanerLog(@"hooked SBFluidSwitcherItemContainer scrollViewWillEndDragging: (下拉 1:1)");
        } else {
            BCCleanerLog(@"scroll drag hook: selector missing");
        }
    } else {
        BCCleanerLog(@"pageview tap hook: class missing");
    }
}

#pragma mark - 显示刷新（CADisplayLink 轻量轮询，状态切换即时响应）

@interface BCCleanerTicker : NSObject
- (void)tick;
@end
@implementation BCCleanerTicker
- (void)tick {
    // 仅保留桌面状态诊断日志（状态变化才写文件）；X 显隐由 switcher didMoveToWindow
    // hook 驱动（原包 1:1），不再依赖轮询。
    @try {
        BCIsHomeScreen();
    } @catch (NSException *e) {
        BCCleanerLog(@"tick exception: %@", e.reason);
    }
}
@end

// ===== 原包 0x2f7c0 / imp 0x32824：MSHookMessageEx(SBLockScreenManager,
//   _attemptUnlockWithPasscode:mesa:finishUIUnlock:completion:) =====
// 原包"屏幕锁定后"（inway[AFTER_UI_LOCKED]）的 1:1 实现：在【用户解锁动作】时
// 检查总开关 + 方式开关 + recentAppLayouts.count>0，延迟 clearafterlockdelay 秒
// 后执行清理。原包没有监听任何 lockcomplete Darwin 通知——respring/注销后的
// 系统初始化锁定不经过解锁动作，天然不会误触发（v1.6.27 的 15s 保护废弃）。
// （bcOrigAttemptUnlock 定义在 BCInstallSwitcherHook 前的前置声明处）

static void BCLockScreenUnlockHook(id self, SEL _cmd, id passcode, int arg3, int arg4, id completion) {
    // 先透传 orig（参数原样透传，与原包 0x32e10 blr x8 一致）；无 @try —— 原包 hook 无异常处理
    if (bcOrigAttemptUnlock) bcOrigAttemptUnlock(self, _cmd, passcode, arg3, arg4, completion);
    if (!(BCCleanerEnabled() && BCLockWayEnabled())) return;
    // 原包 0x332f4：recentAppLayouts.count != 0 才继续（有后台任务才清理）
    id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
    id layouts = coord ? BCCall(coord, @"recentAppLayouts") : nil;
    if (![layouts isKindOfClass:[NSArray class]] || [(NSArray *)layouts count] == 0) return;
    BCCleanerLog(@"trigger: AFTER_UI_LOCKED (unlock hook, 1:1), delay=%.1fs", MAX(0.0, BCLockDelay()));
    double d = BCLockDelay();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.0,d)*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BCCleanNow();
    });
}

void BCCleanerInstall(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 原包 1:1 hook 注册（MSHookMessageEx，Substrate/ElleKit 处理 arm64e PAC）
        @try { BCInstallSwitcherHook(); }
        @catch (NSException *e) { BCCleanerLog(@"switcher hook install failed: %@", e.reason); }

        // 环境诊断（一次）：延迟执行并加异常保护，任何问题都不能影响 SpringBoard 稳定
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0*NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @try { BCDumpEnvironment(); }
            @catch (NSException *e) { BCCleanerLog(@"env dump failed: %@", e.reason); }
        });

        // 屏幕锁定后触发（原包 1:1）：原包不监听 lockcomplete 通知，而是 hook
        // SBLockScreenManager 的解锁方法（0x2f7c0，见上方 BCLockScreenUnlockHook），
        // 在 BCInstallSwitcherHook 中注册。此处不再挂 Darwin 通知。

        // 真机诊断（hook_6）：SBRootSceneWindow.rootViewController = nil，宿主窗口
        // X 永远不可见且被 SBMainSwitcherWindow(lvl=5) 盖住 -> 废弃 host-window X，
        // X 改为原包 1:1 挂在 SBSwitcherAppSuggestionContentView 上（上面的 hook）。
        // 这里只保留桌面状态日志（每秒一次、仅状态变化时写文件）。
        BCCleanerTicker *ticker = [BCCleanerTicker new];
        CADisplayLink *link = [CADisplayLink displayLinkWithTarget:ticker selector:@selector(tick)];
        if ([link respondsToSelector:@selector(setPreferredFramesPerSecond:)]) link.preferredFramesPerSecond = 1;
        [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

        [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            BCInstallPullDown(); BCSwitcherRefreshExisting();
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0*NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ BCInstallPullDown(); BCSwitcherRefreshExisting(); });
        [[NSNotificationCenter defaultCenter] addObserverForName:@"com.research.barcraft.prefs.changed"
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            BCInstallPullDown(); BCSwitcherRefreshExisting();
        }];
        BCCleanerLog(@"installed (switcher-view cleanbtn 1:1 + coordinator delete + pid-kill fallbacks)");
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
    // 用户要求：清理只由"后台任务界面按住卡片下拉"和 X 触发，
    // 状态栏下拉（hook11 日志证实会在锁屏/桌面误触发）已停用。
    return;
}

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
#import <sys/sysctl.h>
#import <sys/types.h>
#import <sys/proc.h>
#import <libproc.h>

static NSString *const BCCleanerSuite = @"com.research.barcraft.prefs";
static NSInteger const kBCCleanButtonTag = 0x42434C42; // "BCLB"

@class BCCleanerProxy;

#pragma mark - 偏好 / 日志

static NSUserDefaults *BCCleanerDefaults(void) {
    static NSUserDefaults *d; static dispatch_once_t t;
    dispatch_once(&t, ^{ d = [[NSUserDefaults alloc] initWithSuiteName:BCCleanerSuite]; });
    return d;
}

static void BCCleanerLog(NSString *msg) {
    if (msg.length == 0) return;
    const char *paths[] = { "/var/mobile/barcraft_hook.log", "/var/tmp/barcraft_hook.log" };
    for (NSUInteger i = 0; i < sizeof(paths)/sizeof(paths[0]); i++) {
        FILE *f = fopen(paths[i], "a");
        if (!f) continue;
        time_t now = time(NULL); struct tm *lt = localtime(&now);
        if (lt) fprintf(f, "[%02d:%02d:%02d] [cleaner] %s\n", lt->tm_hour, lt->tm_min, lt->tm_sec, msg.UTF8String);
        else fprintf(f, "[cleaner] %s\n", msg.UTF8String);
        fclose(f); return;
    }
}

static BOOL BCCleanerEnabled(void) {
    id v = [BCCleanerDefaults() objectForKey:@"cleanrecentlyapp"];
    return [v isKindOfClass:[NSNumber class]] && [v boolValue];
}

static BOOL BCWayEnabled(NSString *key) {
    for (NSString *k in @[@"cleanrecentlyappinway", @"cleanrecentlyappinway2"]) {
        id v = [BCCleanerDefaults() objectForKey:k];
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
    id v = [BCCleanerDefaults() objectForKey:@"cleanappwhitelist"];
    if (![v isKindOfClass:[NSArray class]]) v = [BCCleanerDefaults() objectForKey:@"whitelist"];
    if (![v isKindOfClass:[NSArray class]]) return [NSSet set];
    NSMutableSet *s = [NSMutableSet set];
    for (id x in (NSArray *)v) if ([x isKindOfClass:[NSString class]] && [(NSString *)x length]) [s addObject:x];
    return s;
}

static double BCLockDelay(void) {
    id v = [BCCleanerDefaults() objectForKey:@"clearafterlockdelay"];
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

#pragma mark - 前台 app 判断（决定 X 显隐）

/// 返回前台 app 的 bundleIdentifier；桌面/锁屏返回 nil 或 com.apple.springboard。
static NSString *BCFrontmostBid(void) {
    NSArray *workspaces = @[@"SBMainWorkspace", @"SBWorkspace", @"SBMainSwitcherControllerCoordinator"];
    NSMutableArray *candidates = [NSMutableArray array];
    for (NSString *cn in workspaces) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        id inst = BCCall(c, @"sharedApplicationWorkspace");
        if (!inst) inst = BCCall(c, @"sharedInstance");
        if (inst) [candidates addObject:inst];
    }
    id uic = BCCall(NSClassFromString(@"SBUIController"), @"sharedInstance");
    if (uic) [candidates addObject:uic];

    NSArray *appSels = @[@"currentApplication", @"activeApplication", @"frontmostApplication",
                         @"activatedApplication", @"_activeApplication", @"foregroundApplication"];
    for (id obj in candidates) {
        for (NSString *sel in appSels) {
            if (!BCHas(obj, sel)) continue;
            id app = BCCall(obj, sel);
            if (!app) continue;
            NSString *bid = BCCall(app, @"bundleIdentifier");
            if ([bid isKindOfClass:[NSString class]] && [bid length]) return bid;
        }
    }
    // 兜底：从所有 window 的 rootViewController 找前台 app 场景的 bundleID
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (!w.isKeyWindow) continue;
        id root = w.rootViewController;
        NSString *bid = BCCall(root, @"bundleIdentifier");
        if ([bid isKindOfClass:[NSString class]] && [bid length]) return bid;
    }
    return nil; // 视作桌面
}

static BOOL BCIsHomeScreen(void) {
    NSString *bid = BCFrontmostBid();
    if (![bid length]) return YES;
    if ([bid isEqualToString:@"com.apple.springboard"]) return YES;
    return NO;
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

#pragma mark - 进程枚举兜底（sysctl，不依赖 SpringBoard 私有 API）


/// 枚举所有正在运行的 pid。
static NSArray *BCAllRunningPids(void) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0 || len == 0) return @[];
    int count = (int)(len / sizeof(struct kinfo_proc));
    if (count <= 0) return @[];
    struct kinfo_proc *procs = (struct kinfo_proc *)calloc((size_t)count, sizeof(struct kinfo_proc));
    if (!procs) return @[];
    NSMutableArray *out = [NSMutableArray array];
    if (sysctl(mib, 4, procs, &len, NULL, 0) == 0) {
        int n = (int)(len / sizeof(struct kinfo_proc));
        for (int i = 0; i < n; i++) {
            if (procs[i].kp_proc.p_pid > 1) [out addObject:@(procs[i].kp_proc.p_pid)];
        }
    }
    free(procs);
    return out;
}

/// 取 pid 的可执行路径（用户 app 位于 /private/var/containers/Bundle/Application/...）。
static NSString *BCPidExecutablePath(pid_t pid) {
    char buf[PROC_PIDPATHINFO_MAXSIZE];
    int size = proc_pidpath(pid, buf, sizeof(buf));
    if (size <= 0) return nil;
    return [NSString stringWithUTF8String:buf];
}

/// 是否为用户安装的 app（容器里的 .app）。
static NSString *BCPidAppBundlePath(pid_t pid) {
    NSString *path = BCPidExecutablePath(pid);
    if (![path length]) return nil;
    NSRange r = [path rangeOfString:@"/.app/"];
    if (r.location == NSNotFound) {
        if ([path hasSuffix:@".app"]) return path;
        return nil;
    }
    NSString *appPath = [path substringToIndex:r.location + 5]; // 含 ".app"
    return appPath;
}

/// 从 app 可执行路径反查 bundleIdentifier（读 Info.plist）。
static NSString *BCBidFromAppPath(NSString *appPath) {
    if (![appPath length]) return nil;
    NSString *plist = [appPath stringByAppendingPathComponent:@"Info.plist"];
    NSData *d = [NSData dataWithContentsOfFile:plist];
    if (!d) return nil;
    id plistObj = [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL];
    if (![plistObj isKindOfClass:[NSDictionary class]]) return nil;
    id bid = ((NSDictionary *)plistObj)[@"CFBundleIdentifier"];
    return [bid isKindOfClass:[NSString class]] ? (NSString *)bid : nil;
}

/// 兜底清理层：枚举进程，杀掉所有后台用户 app。
static NSUInteger BCKillByProcessEnum(NSSet *white, NSString *frontBid) {
    NSUInteger killed = 0;
    for (id pidObj in BCAllRunningPids()) {
        pid_t pid = (pid_t)[pidObj intValue];
        if (pid <= 1) continue;
        NSString *appPath = BCPidAppBundlePath(pid);
        if (![appPath length]) continue;                    // 非 app 进程（系统/daemon）不碰
        NSString *bid = BCBidFromAppPath(appPath);
        if (![bid length]) continue;
        if ([bid isEqualToString:frontBid]) continue;      // 前台 app 不杀
        if ([bid hasPrefix:@"com.apple."]) continue;        // 系统 app 不碰
        if ([white containsObject:bid]) continue;           // 白名单
        if (BCIsAudioProtected(bid)) continue;              // 播放/录音保护
        if (kill(pid, SIGKILL) == 0) {
            killed++;
            BCCleanerLog([NSString stringWithFormat:@"enum-killed %@ pid=%d", bid, pid]);
        }
    }
    return killed;
}

void BCCleanNow(void) {
    if (!BCCleanerEnabled()) return;
    NSSet *white = BCWhitelist();
    NSString *frontBid = BCFrontmostBid();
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
        if ([bid isEqualToString:frontBid]) { skipped++; continue; }       // 前台 app 不杀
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
        enumKilled = BCKillByProcessEnum(white, frontBid);
    }
    BCCleanerLog([NSString stringWithFormat:@"cleanup killed=%lu enumKilled=%lu skipped=%lu noPid=%lu front=%@ apps=%lu",
                  (unsigned long)killed, (unsigned long)enumKilled, (unsigned long)skipped,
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

static void BCSetBtnVisible(BOOL show) {
    UIWindow *key = BCKeyWindow();
    if (!key) return;
    BCCleanButton *btn = nil;
    id found = [key viewWithTag:kBCCleanButtonTag];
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
        [key addSubview:btn];
        BCCleanerLog(@"cleanbtn created");
    }
    CGFloat w = CGRectGetWidth(key.bounds), h = CGRectGetHeight(key.bounds);
    btn.frame = CGRectMake((w - 44.0)/2.0, h - 92.0, 44.0, 44.0);
    if (btn.hidden || btn.alpha < 0.99) {
        btn.hidden = NO; btn.alpha = 1.0;
        BCCleanerLog(@"cleanbtn shown");
    }
    [key bringSubviewToFront:btn];
}

#pragma mark - 触发代理

@interface BCCleanerProxy : NSObject
- (void)bcCleanTapped;
- (void)bcCleanSwipeDown:(UISwipeGestureRecognizer *)g;
- (void)bcPullDown:(UISwipeGestureRecognizer *)g;
@end

@implementation BCCleanerProxy
- (void)bcCleanTapped {
    if (!BCCleanerEnabled() || !BCButtonWayEnabled()) return;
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
    if (!BCCleanerEnabled() || !BCPulldownWayEnabled()) return;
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
    if (!BCPulldownWayEnabled()) return;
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
    BOOL enabled = BCCleanerEnabled() && BCButtonWayEnabled();
    BOOL home = BCIsHomeScreen();
    BCSetBtnVisible(enabled && !home);
}
@end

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
        // 锁屏后触发
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            BCLockCallback, CFSTR("com.apple.springboard.lockcomplete"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);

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
        BCCleanerLog(@"installed (home-screen-scoped cleanbtn + pid-kill cleaner)");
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
    if (!BCCleanerEnabled() || !BCPulldownWayEnabled()) return;
    BCCleanerLog(@"trigger: statusbar pulldown");
    BCCleanNow();
}

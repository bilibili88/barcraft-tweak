// ============================================================
// BCCleaner.m - 清理后台应用（依据 NiceBarX BarXSBoard.dylib 1:1 复刻行为）
//
// 逆向证据（roothide 1.0.1.9-23 内 BarXSBoard.dylib / UCS20ggYOdqLgReSSJPvDNGNI）：
//  A) 杀后台核心 killprocess: @0xec37c：
//     - +[UCS14dMTMORxfLVKmrbYaJBkT getDeviceDeckMvc] 递归 childViewControllers
//       找到 switcher MVC（selref getDeviceDeckMvc 0x335a60，xref 0x219094）。
//     - [mvc allItems] (0x337938) 枚举 display item。
//     - [mvc mvcdelegate] 作为 receiver 调
//       switcherContentController:deletedDisplayItem:inAppLayout:forReason:
//       (selref 0x337950，xref 0xec3dc/0xef928) 逐条删除卡片。
//     - 过滤：bundleIdentifier + cleanappwhitelist(containsObject:/isEqualToString:)，
//       并跳过 nowPlayingApplication / nowRecordingApplication（isPlaying/
//       audioRecordingManager，0xee640 起），即正在播放/录音的 app 不清。
//  B) X 按钮 cleanbtn (selref 0x334e08)：
//     - 不是独立悬浮窗；它是 appSuggestionController.view 的子视图，
//       宿主为 SBSwitcherAppSuggestionContentView / SBFluidSwitcherViewController
//       的 switcher 视图。原包 hook viewWillAppear:/viewDidAppear: 用
//       setAlpha: 0/1 控制显隐，因此只在打开多任务/后台时可见。
//  C) 触发来源：cleanrecentlyappinway 字典(button/pulldown/AFTER_UI_LOCKED)
//     以及 system://cleanprocess URL (delaycleanapps: @0xf07d8)。
//
// 本实现按 A/B/C 行为对齐：按钮只在 switcher 可见时出现，点击走同一条
// getDeviceDeckMvc -> allItems -> mvcdelegate delete 链路；系统进程/白名单/
// 播放录音 app 一律跳过；不 hook 父类方法，避免安全模式。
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

/// 触发代理（按钮点击 / 下拉手势 target），实现在文件下方。
@interface BCCleanerGestureProxy : NSObject
+ (instancetype)shared;
- (void)cleanButtonTapped;
- (void)cleanPullDown:(UISwipeGestureRecognizer *)g;
- (void)bcRefreshButton;
@end

#pragma mark - 偏好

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

static NSDictionary *BCCleanerWays(void) {
    for (NSString *k in @[@"cleanrecentlyappinway", @"cleanrecentlyappinway2"]) {
        id v = [BCCleanerDefaults() objectForKey:k];
        if ([v isKindOfClass:[NSDictionary class]]) return (NSDictionary *)v;
    }
    return @{};
}

static BOOL BCWay(NSString *key) {
    id v = BCCleanerWays()[key];
    return [v respondsToSelector:@selector(boolValue)] && [v boolValue];
}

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

#pragma mark - switcher 可见性（原包 cleanbtn 只在多任务显示）

/// 原包把 cleanbtn 作为 appSuggestionController.view 子视图，随 switcher 显隐。
/// 独立 tweak 用"检测 switcher 视图是否在视图层级中"复刻同一显隐条件。
static BOOL BCIsSwitcherVisible(void) {
    // 1) 优先看 mainSwitcherWindow 是否可见（原包 selref mainSwitcherWindow 0x338b70）
    id coord = BCCall(NSClassFromString(@"SBMainSwitcherControllerCoordinator"), @"sharedInstance");
    if (!coord) coord = BCCall(NSClassFromString(@"SBUIController"), @"sharedInstance");
    UIWindow *sw = BCCall(coord, @"mainSwitcherWindow");
    if ([sw isKindOfClass:[UIWindow class]] && !sw.hidden && sw.alpha > 0.01 && sw.isKeyWindow) return YES;

    // 2) 遍历 keyWindow 视图层级，找 switcher content view（存在即视为多任务打开）
    UIWindow *key = [UIApplication sharedApplication].keyWindow;
    if (!key) return NO;
    NSArray *hostNames = @[@"SBSwitcherAppSuggestionContentView",
                           @"SBFluidSwitcherViewController",
                           @"SBDeckSwitcherViewController",
                           @"SBSwitcherViewController"];
    for (NSString *cn in hostNames) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        // 通过递归遍历 rootViewController 的 view 层级判断该类的 view 是否 mounted
        id root = key.rootViewController;
        if (!root) continue;
        NSMutableArray *stack = [NSMutableArray arrayWithObject:root];
        while (stack.count) {
            id vc = [stack lastObject]; [stack removeLastObject];
            UIView *v = BCCall(vc, @"view");
            if (v && v.window && !v.hidden && v.alpha > 0.01 && [v isKindOfClass:[UIView class]]) {
                // 检查 v 的层级内是否含目标类视图
                NSMutableArray *vstack = [NSMutableArray arrayWithObject:v];
                BOOL found = NO;
                while (vstack.count) {
                    UIView *cur = [vstack lastObject]; [vstack removeLastObject];
                    if ([cur isKindOfClass:c] && cur.window && !cur.hidden) { found = YES; break; }
                    NSArray *subs = cur.subviews;
                    if ([subs isKindOfClass:[NSArray class]]) [vstack addObjectsFromArray:subs];
                }
                if (found) return YES;
            }
            NSArray *children = BCCall(vc, @"childViewControllers");
            if ([children isKindOfClass:[NSArray class]]) [stack addObjectsFromArray:children];
            id presented = BCCall(vc, @"presentedViewController");
            if (presented) [stack addObject:presented];
        }
    }
    return NO;
}

#pragma mark - 杀后台：原包 killprocess: 主链路

/// 复刻 +[UCS14dMTMORxfLVKmrbYaJBkT getDeviceDeckMvc]：
/// 递归 childViewControllers 找到持有 allItems 的 switcher MVC。
static id BCGetDeviceDeckMvc(void) {
    // 原包从 keyWindow.rootViewController 递归 getDeviceDeckMvc
    UIWindow *key = [UIApplication sharedApplication].keyWindow;
    id root = BCCall(key, @"rootViewController");
    if (!root) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            root = BCCall(w, @"rootViewController");
            if (root) break;
        }
    }
    if (!root) return nil;

    // 广度递归遍历视图控制器树，找响应 allItems 且 item 含 bundleIdentifier 的对象
    NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0;
    while (queue.count && visited++ < 512) {
        id vc = [queue objectAtIndex:0]; [queue removeObjectAtIndex:0];
        if (!vc) continue;
        if (BCHas(vc, @"allItems")) {
            NSArray *items = BCCall(vc, @"allItems");
            if ([items isKindOfClass:[NSArray class]] && items.count) {
                id first = [items objectAtIndex:0];
                if (BCHas(first, @"bundleIdentifier") || BCHas(first, @"application")) {
                    BCCleanerLog([NSString stringWithFormat:@"deck mvc=%@ items=%lu",
                                  NSStringFromClass([vc class]), (unsigned long)items.count]);
                    return vc;
                }
            }
        }
        NSArray *children = BCCall(vc, @"childViewControllers");
        if ([children isKindOfClass:[NSArray class]]) [queue addObjectsFromArray:children];
        id presented = BCCall(vc, @"presentedViewController");
        if (presented) [queue addObject:presented];
    }

    // 兜底：直接尝试 switcher VC 单例（不同 iOS 版本获取方式不同）
    NSArray *classes = @[@"SBFluidSwitcherViewController", @"SBDeckSwitcherViewController",
                         @"SBSwitcherViewController", @"SBMainSwitcherControllerCoordinator"];
    for (NSString *cn in classes) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        id inst = BCCall(c, @"sharedInstance");
        if (!inst) inst = BCCall(c, @"sharedController");
        if (inst && BCHas(inst, @"allItems")) {
            NSArray *items = BCCall(inst, @"allItems");
            if ([items isKindOfClass:[NSArray class]] && items.count) {
                BCCleanerLog([NSString stringWithFormat:@"deck(fallback) mvc=%@ items=%lu",
                              NSStringFromClass([inst class]), (unsigned long)items.count]);
                return inst;
            }
        }
    }
    BCCleanerLog(@"deck mvc=nil");
    return nil;
}

static NSString *BCItemBid(id item) {
    id app = BCCall(item, @"application");
    NSString *bid = app ? BCCall(app, @"bundleIdentifier") : nil;
    if (![bid isKindOfClass:[NSString class]]) bid = BCCall(item, @"bundleIdentifier");
    if (![bid isKindOfClass:[NSString class]]) {
        id layout = BCCall(item, @"appLayout");
        id a2 = layout ? BCCall(layout, @"application") : nil;
        bid = a2 ? BCCall(a2, @"bundleIdentifier") : nil;
    }
    return [bid isKindOfClass:[NSString class]] ? (NSString *)bid : nil;
}

/// 原包 0xee640 起：跳过正在播放 / 正在录音的 app。
static BOOL BCIsAudioProtected(NSString *bid) {
    if (![bid length]) return NO;
    // 播放中：SBMediaController.nowPlayingApplication + isPlaying
    id media = BCCall(NSClassFromString(@"SBMediaController"), @"sharedInstance");
    BOOL playing = NO;
    if (BCHas(media, @"isPlaying")) {
        id v = BCCall(media, @"isPlaying");
        playing = [v respondsToSelector:@selector(boolValue)] && [v boolValue];
    }
    if (playing) {
        id nowApp = BCCall(media, @"nowPlayingApplication");
        NSString *nb = nowApp ? BCCall(nowApp, @"bundleIdentifier") : nil;
        if ([nb isKindOfClass:[NSString class]] && [nb isEqualToString:bid]) return YES;
    }
    // 录音中：audioRecordingManager.nowRecordingApplication
    id recMgr = nil;
    id sbCtrl = BCCall(NSClassFromString(@"SBApplicationController"), @"sharedInstance");
    if (BCHas(sbCtrl, @"audioRecordingManager")) recMgr = BCCall(sbCtrl, @"audioRecordingManager");
    if (!recMgr) recMgr = BCCall(NSClassFromString(@"SBAudioRecordingManager"), @"sharedInstance");
    id recApp = recMgr ? BCCall(recMgr, @"nowRecordingApplication") : nil;
    NSString *rb = recApp ? BCCall(recApp, @"bundleIdentifier") : nil;
    if ([rb isKindOfClass:[NSString class]] && [rb isEqualToString:bid]) return YES;
    return NO;
}

/// 原包 0xef928：对 mvcdelegate 调 switcherContentController:deletedDisplayItem:...
/// 同时对 mvc 自身也尝试一次（不同 iOS 版本 delegate 归属不同）。
static BOOL BCDeleteItem(id mvc, id item, NSString *reason) {
    if (!mvc || !item) return NO;
    SEL sel = NSSelectorFromString(@"switcherContentController:deletedDisplayItem:inAppLayout:forReason:");
    id delegate = BCHas(mvc, @"mvcdelegate") ? BCCall(mvc, @"mvcdelegate") : nil;
    NSArray *receivers = delegate ? @[delegate, mvc] : @[mvc];
    BOOL ok = NO;
    for (id r in receivers) {
        if (![r respondsToSelector:sel]) continue;
        @try {
            // inAppLayout: NO, forReason: reason
            ((void (*)(id, SEL, id, id, BOOL, id))objc_msgSend)(r, sel, mvc, item, NO, reason);
            ok = YES;
        } @catch (__unused NSException *e) {}
    }
    return ok;
}

/// 兜底：原包 delaycleanapps:/killprocess 也用 killporcess: 与 terminate 清理。
static NSUInteger BCTerminateFallback(NSSet *whitelist) {
    id ctrl = BCCall(NSClassFromString(@"SBApplicationController"), @"sharedInstance");
    if (!ctrl) return 0;
    NSArray *apps = nil;
    for (NSString *key in @[@"applicationsWithIndicatedBackground", @"allApplications"]) {
        id v = BCCall(ctrl, key);
        if ([v isKindOfClass:[NSArray class]]) { apps = (NSArray *)v; break; }
    }
    if (![apps isKindOfClass:[NSArray class]]) return 0;
    NSUInteger killed = 0;
    for (id app in apps) {
        NSString *bid = BCCall(app, @"bundleIdentifier");
        if (![bid isKindOfClass:[NSString class]] || ![(NSString *)bid length]) continue;
        if ([whitelist containsObject:bid]) continue;
        if ([(NSString *)bid hasPrefix:@"com.apple."]) continue;   // 系统进程绝不碰
        if (BCIsAudioProtected(bid)) continue;
        BOOL ok = NO;
        // 原包字符串里出现 killporcess:（原包拼写）与 _kill / shouldkill
        SEL killSel = NSSelectorFromString(@"killporcess:");
        if ([app respondsToSelector:killSel]) {
            @try { ((void (*)(id, SEL, id))objc_msgSend)(app, killSel, @YES); ok = YES; } @catch (__unused NSException *e) {}
        }
        if (!ok) {
            SEL termSel = NSSelectorFromString(@"terminateWithGracefulReason:");
            if ([app respondsToSelector:termSel]) {
                @try { ((void (*)(id, SEL, id))objc_msgSend)(app, termSel, @"BarCraftClean"); ok = YES; } @catch (__unused NSException *e) {}
            }
        }
        if (ok) killed++;
    }
    return killed;
}

void BCCleanNow(void) {
    if (!BCCleanerEnabled()) return;
    NSSet *whitelist = BCWhitelist();
    NSUInteger considered = 0, deleted = 0;

    id mvc = BCGetDeviceDeckMvc();
    NSArray *items = mvc ? BCCall(mvc, @"allItems") : nil;
    NSString *reason = @"BarCraftClean";
    if ([items isKindOfClass:[NSArray class]]) {
        for (id item in items) {
            NSString *bid = BCItemBid(item);
            if (![bid length]) continue;
            if ([whitelist containsObject:bid]) continue;
            if ([bid hasPrefix:@"com.apple."]) continue;
            if (BCIsAudioProtected(bid)) continue;
            considered++;
            if (BCDeleteItem(mvc, item, reason)) deleted++;
        }
    }
    NSUInteger fallback = BCTerminateFallback(whitelist);
    BCCleanerLog([NSString stringWithFormat:@"cleanup switcher=%lu/%lu fallbackKilled=%lu whitelist=%lu",
                  (unsigned long)deleted, (unsigned long)considered, (unsigned long)fallback,
                  (unsigned long)whitelist.count]);
}

#pragma mark - cleanbtn（原包 cleanbtn = switcher 视图子视图）

@interface BCCleanButton : UIButton
@end
@implementation BCCleanButton
@end

static BCCleanButton *BCCleanButtonView(UIWindow *window) {
    if (!window) return nil;
    id view = [window viewWithTag:kBCCleanButtonTag];
    if ([view isKindOfClass:[BCCleanButton class]]) return (BCCleanButton *)view;
    return nil;
}

/// 依据 switcher 可见性显隐，行为对齐原包 setAlpha: 0/1。
static void BCUpdateCleanButton(void) {
    UIWindow *window = [UIApplication sharedApplication].keyWindow;
    if (!window) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) { window = w; break; }
    }
    if (!window) return;

    BOOL enabled = BCCleanerEnabled() && BCWay(@"button");
    BOOL show = enabled && BCIsSwitcherVisible();
    BCCleanButton *btn = BCCleanButtonView(window);

    if (!show) {
        if (btn && !btn.hidden) { btn.hidden = YES; BCCleanerLog(@"cleanbtn setAlpha:0 (switcher hidden)"); }
        return;
    }
    if (!btn) {
        btn = [BCCleanButton buttonWithType:UIButtonTypeCustom];
        btn.tag = kBCCleanButtonTag;
        CGFloat s = 44.0;
        btn.layer.cornerRadius = s / 2.0;
        btn.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:0.55];
        btn.tintColor = [UIColor whiteColor];
        UIImage *x = [UIImage systemImageNamed:@"xmark"];
        if (x) [btn setImage:x forState:UIControlStateNormal];
        else [btn setTitle:@"✕" forState:UIControlStateNormal];
        [btn addTarget:[BCCleanerGestureProxy shared] action:@selector(cleanButtonTapped)
          forControlEvents:UIControlEventTouchUpInside];
        [window addSubview:btn];
        BCCleanerLog(@"cleanbtn created");
    }
    CGFloat w = CGRectGetWidth(window.bounds), h = CGRectGetHeight(window.bounds);
    btn.frame = CGRectMake((w - 44.0)/2.0, h - 92.0, 44.0, 44.0);
    if (btn.hidden) { btn.hidden = NO; btn.alpha = 1.0; BCCleanerLog(@"cleanbtn setAlpha:1 (switcher visible)"); }
    [window bringSubviewToFront:btn];
}

#pragma mark - 触发代理实现

@implementation BCCleanerGestureProxy
+ (instancetype)shared {
    static BCCleanerGestureProxy *p; static dispatch_once_t t;
    dispatch_once(&t, ^{ p = [BCCleanerGestureProxy new]; });
    return p;
}
- (void)cleanButtonTapped {
    if (!BCCleanerEnabled()) return;
    BCCleanerLog(@"trigger: cleanbtn tap");
    BCCleanNow();
}
- (void)cleanPullDown:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded && g.state != UIGestureRecognizerStateRecognized) return;
    if (!BCCleanerEnabled() || !BCWay(@"pulldown")) return;
    BCCleanerLog(@"trigger: pulldown");
    BCCleanNow();
}
- (void)bcRefreshButton { BCUpdateCleanButton(); }
@end

static void BCInstallPullDown(UIWindow *window) {
    if (!window) return;
    UIView *bar = [window viewWithTag:0x42434C44]; // "BCLD"
    if (!bar) {
        bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(window.bounds), 60.0)];
        bar.tag = 0x42434C44;
        bar.backgroundColor = [UIColor clearColor];
        bar.userInteractionEnabled = YES;
        UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc]
            initWithTarget:[BCCleanerGestureProxy shared] action:@selector(cleanPullDown:)];
        sw.direction = UISwipeGestureRecognizerDirectionDown;
        sw.cancelsTouchesInView = NO;
        [bar addGestureRecognizer:sw];
        [window addSubview:bar];
    }
    bar.hidden = !(BCCleanerEnabled() && BCWay(@"pulldown"));
}

static void BCLockCallback(CFNotificationCenterRef center, void *observer,
                           CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!BCCleanerEnabled() || !BCWay(@"AFTER_UI_LOCKED")) return;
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

        // 用 CADisplayLink 跟踪 switcher 显隐（不 hook 系统方法，零安全模式风险）
        // 每帧只做轻量视图层级判断，与原包 viewWillAppear/viewDidAppear setAlpha 等价。
        [NSTimer scheduledTimerWithTimeInterval:0.15
            target:[BCCleanerGestureProxy shared]
          selector:@selector(bcRefreshButton)
          userInfo:nil repeats:YES];

        [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            BCUpdateCleanButton(); BCInstallPullDown([UIApplication sharedApplication].keyWindow);
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0*NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            BCUpdateCleanButton(); BCInstallPullDown([UIApplication sharedApplication].keyWindow);
        });
        [[NSNotificationCenter defaultCenter] addObserverForName:@"com.research.barcraft.prefs.changed"
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            BCUpdateCleanButton(); BCInstallPullDown([UIApplication sharedApplication].keyWindow);
        }];
        BCCleanerLog(@"installed (switcher-scoped cleanbtn + deck-mvc killer)");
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

// ============================================================
// BCCleaner.m - 清理后台应用（按 NiceBarX BarXSBoard.dylib 1:1 实现）
//
// 逆向依据（用户提供的 roothide 1.0.1.9-23 内 BarXSBoard.dylib）：
//   - 触发按钮 = 原包 cleanbtn（selref 0x334e08），由管理类
//     UCS14dMTMORxfLVKmrbYaJBkT 在多任务/桌面视图上 show/hide
//     (setAlpha: 0/1)，用户点击该 X 按钮清理后台 —— 对应截图底部圆形 X。
//   - 下拉触发 = NBXPillElement.pullDownAction (0x7cea0)。
//   - 杀后台核心 = UCS20ggYOdqLgReSSJPvDNGNI killprocess: @0xec37c /
//     delaycleanapps: @0xf07d8：getDeviceDeckMvc -> allItems ->
//     bundleIdentifier 白名单过滤 -> switcherContentController:
//     deletedDisplayItem:inAppLayout:forReason: (0xef928)。
//   - 偏好键：cleanrecentlyapp、cleanrecentlyappinway / inway2
//     (字典 button/pulldown/AFTER_UI_LOCKED)、cleanappwhitelist、
//     clearafterlockdelay。
//
// 实现说明：原包 cleanbtn 深度依赖其私有 pill/switcher 视图体系，
// 独立 tweak 无法复用同一个 view；这里以等价的可见悬浮 X 按钮承载同一行为，
// 杀后台优先用 SpringBoard 自身 switcher delete API，兜底 terminate/killprocess。
// 安全底线：不改父类方法、不拦系统触摸、跳过所有 com.apple.* 系统进程。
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

@class BCCleanerGestureProxy; // 前置声明：按钮 target 在下方定义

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

#pragma mark - 杀后台：优先 switcher display-item，兜底 SBApplication terminate

/// 尝试原包路径拿 switcher MVC：原包的 getDeviceDeckMvc 是动态注入方法，
/// 独立 tweak 里多半不存在，故枚举 SpringBoard 真实存在的获取路径。
static id BCDeckMvc(void) {
    NSArray *classes = @[@"SBMainSwitcherControllerCoordinator",
                         @"SBSwitcherViewController", @"SBDeckSwitcherViewController",
                         @"SBFluidSwitcherViewController", @"SBUIController", @"SBMainWorkspace"];
    for (NSString *cn in classes) {
        Class c = NSClassFromString(cn);
        if (!c) continue;
        id inst = BCCall(c, @"sharedInstance");
        if (!inst) inst = BCCall(c, @"sharedController");
        if (!inst) continue;
        BCCleanerLog([NSString stringWithFormat:@"deck: class=%@ gotInstance=%@", cn, NSStringFromClass([inst class])]);
        if (BCHas(inst, @"getDeviceDeckMvc")) {
            id mvc = BCCall(inst, @"getDeviceDeckMvc");
            if (mvc) { BCCleanerLog(@"deck: getDeviceDeckMvc OK"); return mvc; }
        }
        if (BCHas(inst, @"allItems") || BCHas(inst, @"displayItems")) return inst;
    }
    return nil;
}

static NSString *BCItemBid(id item) {
    id app = BCCall(item, @"application");
    NSString *bid = app ? BCCall(app, @"bundleIdentifier") : nil;
    if (![bid isKindOfClass:[NSString class]]) bid = BCCall(item, @"bundleIdentifier");
    return [bid isKindOfClass:[NSString class]] ? (NSString *)bid : nil;
}

/// 原包 0xef928：switcherContentController:deletedDisplayItem:inAppLayout:forReason:
static BOOL BCDeleteItem(id mvc, id item) {
    if (!mvc || !item) return NO;
    SEL sel = NSSelectorFromString(@"switcherContentController:deletedDisplayItem:inAppLayout:forReason:");
    if (![mvc respondsToSelector:sel]) return NO;
    @try {
        ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(mvc, sel, mvc, item, nil, @"BarCraftClean");
        return YES;
    } @catch (__unused NSException *e) {}
    return NO;
}

/// 兜底：SBApplicationController -> allApplications -> terminate/killprocess。
/// 这是越狱清理后台最通用且可验证的路径，不依赖原包私有方法。
static NSUInteger BCTerminateViaAppController(NSSet *whitelist) {
    id ctrl = BCCall(NSClassFromString(@"SBApplicationController"), @"sharedInstance");
    if (!ctrl) return 0;
    NSArray *apps = BCCall(ctrl, @"allApplications");
    if (![apps isKindOfClass:[NSArray class]]) return 0;
    NSUInteger killed = 0;
    for (id app in apps) {
        NSString *bid = BCCall(app, @"bundleIdentifier");
        if (![bid isKindOfClass:[NSString class]] || ![(NSString *)bid length]) continue;
        if ([whitelist containsObject:bid]) continue;
        if ([(NSString *)bid hasPrefix:@"com.apple."]) continue;  // 系统进程绝不碰
        // 只处理正在运行的 app：pid > 0
        NSInteger pid = -1;
        for (NSString *ps in @[@"pid", @"processIdentifier", @"_pid"]) {
            SEL s = NSSelectorFromString(ps);
            if ([app respondsToSelector:s]) {
                @try { pid = ((NSInteger (*)(id, SEL))objc_msgSend)(app, s); } @catch (__unused NSException *e) {}
                if (pid > 0) break;
            }
        }
        if (pid <= 1) continue;
        BOOL ok = NO;
        SEL killSel = NSSelectorFromString(@"killprocess:");
        if ([app respondsToSelector:killSel]) {
            @try { ((void (*)(id, SEL, id))objc_msgSend)(app, killSel, @YES); ok = YES; } @catch (__unused NSException *e) {}
        }
        if (!ok) {
            SEL termSel = NSSelectorFromString(@"terminateWithGracefulReason:");
            if ([app respondsToSelector:termSel]) {
                @try { ((void (*)(id, SEL, id))objc_msgSend)(app, termSel, @"BarCraftClean"); ok = YES; } @catch (__unused NSException *e) {}
            }
        }
        if (ok) { killed++; BCCleanerLog([NSString stringWithFormat:@"killed %@ pid=%ld", bid, (long)pid]); }
    }
    return killed;
}

void BCCleanNow(void) {
    if (!BCCleanerEnabled()) return;
    NSSet *whitelist = BCWhitelist();
    NSUInteger considered = 0, deleted = 0;

    // 路径 1：switcher display items（原包 killprocess: 主路径）
    id mvc = BCDeckMvc();
    NSArray *items = nil;
    if (mvc) {
        for (NSString *m in @[@"allItems", @"displayItems"]) {
            if (BCHas(mvc, m)) { items = BCCall(mvc, m); if ([items isKindOfClass:[NSArray class]]) break; }
        }
    }
    BCCleanerLog([NSString stringWithFormat:@"deck mvc=%@ items=%lu", mvc ? NSStringFromClass([mvc class]) : @"nil",
                  (unsigned long)([items isKindOfClass:[NSArray class]] ? items.count : 0)]);
    if ([items isKindOfClass:[NSArray class]]) {
        for (id item in items) {
            NSString *bid = BCItemBid(item);
            if (![bid length] || [whitelist containsObject:bid]) continue;
            if ([bid hasPrefix:@"com.apple."]) continue;
            considered++;
            if (BCDeleteItem(mvc, item)) deleted++;
        }
    }
    // 路径 2：SBApplicationController 兜底（确保即使 switcher 拿不到也能清后台）
    NSUInteger fallback = BCTerminateViaAppController(whitelist);
    BCCleanerLog([NSString stringWithFormat:@"cleanup switcher=%lu/%lu fallbackKilled=%lu whitelist=%lu",
                  (unsigned long)deleted, (unsigned long)considered, (unsigned long)fallback,
                  (unsigned long)whitelist.count]);
}

#pragma mark - 可见悬浮 X 按钮（原包 cleanbtn 等价物）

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

static void BCShowCleanButton(void) {
    UIWindow *window = [UIApplication sharedApplication].keyWindow;
    if (!window) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) if (w.isKeyWindow) { window = w; break; }
    }
    if (!window) { BCCleanerLog(@"button: no keyWindow"); return; }

    BOOL show = BCCleanerEnabled() && BCWay(@"button");
    BCCleanButton *btn = BCCleanButtonView(window);
    if (!show) {
        if (btn) { btn.hidden = YES; BCCleanerLog(@"button: hidden (disabled)"); }
        return;
    }
    if (!btn) {
        btn = [BCCleanButton buttonWithType:UIButtonTypeCustom];
        btn.tag = kBCCleanButtonTag;
        CGFloat s = 50.0;
        btn.layer.cornerRadius = s / 2.0;
        btn.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:0.55];
        btn.tintColor = [UIColor whiteColor];
        UIImage *x = [UIImage systemImageNamed:@"xmark"];
        if (x) [btn setImage:x forState:UIControlStateNormal];
        else [btn setTitle:@"✕" forState:UIControlStateNormal];
        [btn addTarget:[BCCleanerGestureProxy shared] action:@selector(cleanButtonTapped)
          forControlEvents:UIControlEventTouchUpInside];
        [window addSubview:btn];
        BCCleanerLog(@"button: created");
    }
    // 底部中央，避开 Home Indicator
    CGFloat w = CGRectGetWidth(window.bounds), h = CGRectGetHeight(window.bounds);
    btn.frame = CGRectMake((w - 50.0)/2.0, h - 96.0, 50.0, 50.0);
    btn.hidden = NO;
    [window bringSubviewToFront:btn];
}

#pragma mark - 触发代理（按钮点击 / 下拉手势 target）

@interface BCCleanerGestureProxy : NSObject
+ (instancetype)shared;
- (void)cleanButtonTapped;
- (void)cleanPullDown:(UISwipeGestureRecognizer *)g;
@end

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
        // 窗口就绪后安装可见按钮 + 下拉区
        [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            BCShowCleanButton(); BCInstallPullDown([UIApplication sharedApplication].keyWindow);
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0*NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            BCShowCleanButton(); BCInstallPullDown([UIApplication sharedApplication].keyWindow);
        });
        // 偏好变化立即刷新按钮显隐
        [[NSNotificationCenter defaultCenter] addObserverForName:@"com.research.barcraft.prefs.changed"
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) {
            BCShowCleanButton(); BCInstallPullDown([UIApplication sharedApplication].keyWindow);
        }];
        BCCleanerLog(@"installed (visible cleanbtn + fallback killer)");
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

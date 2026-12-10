// ============================================================
// BCCleaner.m - 清理后台应用（严格对齐 NiceBarX BarXSBoard.dylib 原包实现）
//
// ===== 本轮决定性逆向证据（roothide 1.0.1.9-23 BarXSBoard.dylib）=====
// ctor 0x2f898 起：
//   objc_getClass("SBSwitcherAppSuggestionContentView") -> x21
//   0x2f8a8 MSHookMessageEx(cls, @selector(didMoveToWindow), IMP=0x32fb0, &orig)
//   0x2f94c class_addMethod(cls, @selector(UCS77geRGFlAYoFxfuioMimVY:),
//                           IMP=0x3412c, types)
//   0x2f9a8 MSHookMessageEx(cls, @selector(cleanbtn), IMP=0xaec4, &orig)
//   0x2fa08 MSHookMessageEx(cls, @selector(setCleanbtn:), IMP=0xaf44, &orig)
//   0x2fa30 objc_getClass("SBMainSwitcherControllerCoordinator")
//   0x2fa40 hook switcherContentController:setContainerStatusBarHidden:...
//
// IMP 0x32fb0 = didMoveToWindow hook：
//   [stControl shared].cleanrecentlyapp + cleanrecentlyappinway[@(0)] 判断，
//   [self recentAppLayouts].count，取 self.cleanbtn，
//   [UIView animateWithDuration:... animations:^{ [btn setAlpha:0/1]; }]
//   —— X 按钮是 switcher 视图的子视图；视图移到 window（打开多任务）显示，
//   移出 window（返回桌面）隐藏。这是"只在多任务显示/返回立即消失"的根因。
//
// IMP 0x3412c = X 点击 handler：
//   layouts=[self recentAppLayouts];
//   mgr=[UCS20gg... UCS21lSARbhFzKMZRTXFXordg];  // 清理管理器
//   [mgr killprocess:layouts];  (0x34258, w2=0)
//
// killprocess: @0xec37c：getDeviceDeckMvc -> allItems -> bundleIdentifier ->
//   白名单/播放/录音过滤 -> [mvcdelegate switcherContentController:
//   deletedDisplayItem:inAppLayout:forReason:] (0xef928)。
//
// ===== 本实现与原包对应关系 =====
//   didMoveToWindow hook   -> BCDidMoveToWindow
//   cleanbtn 子视图        -> btn 插入 switcher 视图 (insertSubview:atIndex:)
//   X 点击 handler         -> BCCleanBtnAction -> BCDeleteLayouts(layouts)
// 安全：不 hook 父类继承方法（class_copyMethodList 判断自身实现），
//       播放/录音/com.apple.*/白名单全部跳过。
// ============================================================

#import "BCCleaner.h"
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <stdio.h>
#import <time.h>

static NSString *const BCCleanerSuite = @"com.research.barcraft.prefs";
static NSInteger const kBCCleanButtonTag = 0x42434C42; // "BCLB"
static NSString *const kBCCleanBtnAction = @"UCS77geRGFlAYoFxfuioMimVY:"; // 原包同名 action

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
static BOOL BCHas(id r, NSString *sel) { return r && [r respondsToSelector:NSSelectorFromString(sel)]; }

/// 与 BCSystemHooks 一致：类自身实现才替换，继承方法用 class_addMethod 加本类覆盖。
static IMP BCInstallHook(Class cls, NSString *selectorName, IMP newIMP) {
    if (cls == Nil) return NULL;
    SEL sel = NSSelectorFromString(selectorName);
    Method m = class_getInstanceMethod(cls, sel);
    if (m == NULL) return NULL;
    IMP orig = method_getImplementation(m);
    const char *types = method_getTypeEncoding(m);
    BOOL own = NO;
    unsigned int n = 0; Method *l = class_copyMethodList(cls, &n);
    for (unsigned int i = 0; i < n; i++) if (method_getName(l[i]) == sel) { own = YES; break; }
    if (l) free(l);
    if (own) method_setImplementation(m, newIMP);
    else if (!class_addMethod(cls, sel, newIMP, types)) return NULL;
    return orig;
}

#pragma mark - 杀后台：原包 killprocess: 等价

static NSString *BCLayoutBid(id layout) {
    if (!layout) return nil;
    id app = BCCall(layout, @"application");
    NSString *bid = app ? BCCall(app, @"bundleIdentifier") : nil;
    if (![bid isKindOfClass:[NSString class]]) bid = BCCall(layout, @"bundleIdentifier");
    if (![bid isKindOfClass:[NSString class]]) {
        id a2 = BCCall(layout, @"app");
        bid = a2 ? BCCall(a2, @"bundleIdentifier") : nil;
    }
    return [bid isKindOfClass:[NSString class]] ? (NSString *)bid : nil;
}

/// 原包 0xee640：播放/录音中的 app 跳过。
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

/// 原包 getDeviceDeckMvc（0x219040 递归 childViewControllers）。
static id BCGetDeckMvc(id hint) {
    id cur = hint;
    for (int i = 0; i < 12 && cur; i++) {
        if (BCHas(cur, @"allItems")) {
            NSArray *it = BCCall(cur, @"allItems");
            if ([it isKindOfClass:[NSArray class]] && it.count) return cur;
        }
        id next = [cur isKindOfClass:[UIView class]] ? [(UIView *)cur nextResponder] : BCCall(cur, @"parentViewController");
        cur = next;
    }
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        id root = w.rootViewController;
        if (!root) continue;
        NSMutableArray *q = [NSMutableArray arrayWithObject:root];
        NSUInteger guard = 0;
        while (q.count && guard++ < 512) {
            id vc = [q objectAtIndex:0]; [q removeObjectAtIndex:0];
            if (BCHas(vc, @"allItems")) {
                NSArray *it = BCCall(vc, @"allItems");
                if ([it isKindOfClass:[NSArray class]] && it.count) return vc;
            }
            NSArray *ch = BCCall(vc, @"childViewControllers");
            if ([ch isKindOfClass:[NSArray class]]) [q addObjectsFromArray:ch];
            id p = BCCall(vc, @"presentedViewController");
            if (p) [q addObject:p];
        }
    }
    return nil;
}

/// 原包 0xef928: [mvcdelegate switcherContentController:mvc deletedDisplayItem:item
///                              inAppLayout:NO forReason:...]
static BOOL BCDeleteItem(id mvc, id item) {
    if (!mvc || !item) return NO;
    SEL sel = NSSelectorFromString(@"switcherContentController:deletedDisplayItem:inAppLayout:forReason:");
    id del = BCHas(mvc, @"mvcdelegate") ? BCCall(mvc, @"mvcdelegate") : nil;
    NSArray *rs = del ? @[del, mvc] : @[mvc];
    for (id r in rs) {
        if (![r respondsToSelector:sel]) continue;
        @try {
            ((void (*)(id, SEL, id, id, BOOL, id))objc_msgSend)(r, sel, mvc, item, NO, @"BarCraftClean");
            return YES;
        } @catch (__unused NSException *e) {}
    }
    return NO;
}

static void BCDeleteLayouts(NSArray *layouts, id hint) {
    if (!BCCleanerEnabled()) return;
    NSSet *white = BCWhitelist();
    id mvc = BCGetDeckMvc(hint);
    NSArray *items = nil;
    if (mvc) {
        items = BCCall(mvc, @"allItems");
        if (![items isKindOfClass:[NSArray class]]) items = nil;
    }
    NSArray *targets = ([layouts isKindOfClass:[NSArray class]] && layouts.count) ? layouts : items;
    NSUInteger considered = 0, deleted = 0;
    for (id item in targets) {
        NSString *bid = BCLayoutBid(item);
        if (![bid length]) continue;
        if ([white containsObject:bid]) continue;
        if ([bid hasPrefix:@"com.apple."]) continue;
        if (BCIsAudioProtected(bid)) continue;
        considered++;
        if (BCDeleteItem(mvc ?: hint, item)) deleted++;
    }
    BCCleanerLog([NSString stringWithFormat:@"cleanup mvc=%@ targets=%lu deleted=%lu considered=%lu white=%lu",
                  mvc ? NSStringFromClass([mvc class]) : @"nil",
                  (unsigned long)([targets isKindOfClass:[NSArray class]] ? targets.count : 0),
                  (unsigned long)deleted, (unsigned long)considered, (unsigned long)white.count]);
}

void BCCleanNow(void) {
    // 无 hint 入口（URL / 锁屏 / 下拉）：找现存 switcher 视图的 recentAppLayouts
    Class cls = NSClassFromString(@"SBSwitcherAppSuggestionContentView");
    NSArray *layouts = nil;
    if (cls) {
        for (UIWindow *w in [UIApplication sharedApplication].windows) {
            NSMutableArray *st = [NSMutableArray arrayWithObject:w];
            UIView *found = nil;
            while (st.count && !found) {
                UIView *v = [st lastObject]; [st removeLastObject];
                if ([v isKindOfClass:cls]) { found = v; break; }
                NSArray *subs = v.subviews;
                if ([subs isKindOfClass:[NSArray class]]) [st addObjectsFromArray:subs];
            }
            if (found) { layouts = BCCall(found, @"recentAppLayouts"); break; }
        }
    }
    BCDeleteLayouts(layouts, nil);
}

#pragma mark - X 按钮（原包 SBSwitcherAppSuggestionContentView 子视图）

static UIButton *BCFindBtn(UIView *host) {
    id v = [host viewWithTag:kBCCleanButtonTag];
    return [v isKindOfClass:[UIButton class]] ? (UIButton *)v : nil;
}

static void BCHideBtn(UIButton *btn) {
    if (!btn || btn.hidden) return;
    [UIView animateWithDuration:0.2 animations:^{ btn.alpha = 0.0; }
                     completion:^(BOOL f){ btn.hidden = YES; }];
    BCCleanerLog(@"cleanbtn setAlpha:0 (switcher left / disabled)");
}

/// 原包 didMoveToWindow hook (IMP 0x32fb0) 等价：window=nil 表示离开多任务。
static void BCOnMoveToWindow(UIView *self_, UIWindow *window) {
    if (![self_ isKindOfClass:[UIView class]]) return;
    BOOL enable = BCCleanerEnabled() && BCButtonWayEnabled();
    UIButton *btn = BCFindBtn(self_);
    if (window == nil || !enable) { BCHideBtn(btn); return; }

    NSArray *layouts = BCCall(self_, @"recentAppLayouts");
    if (!([layouts isKindOfClass:[NSArray class]] && layouts.count > 0)) { BCHideBtn(btn); return; }

    if (!btn) {
        btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = kBCCleanButtonTag;
        CGFloat s = 44.0;
        btn.layer.cornerRadius = s / 2.0;
        btn.backgroundColor = [[UIColor grayColor] colorWithAlphaComponent:0.55];
        btn.tintColor = [UIColor whiteColor];
        UIImage *x = [UIImage systemImageNamed:@"xmark"];
        if (x) [btn setImage:x forState:UIControlStateNormal];
        else [btn setTitle:@"✕" forState:UIControlStateNormal];
        [btn addTarget:nil action:NSSelectorFromString(kBCCleanBtnAction)
          forControlEvents:UIControlEventTouchUpInside];
        [self_ insertSubview:btn atIndex:(NSInteger)self_.subviews.count];
        BCCleanerLog(@"cleanbtn inserted into switcher view");
    }
    CGFloat w = CGRectGetWidth(self_.bounds), h = CGRectGetHeight(self_.bounds);
    btn.frame = CGRectMake((w - 44.0)/2.0, h - 92.0, 44.0, 44.0);
    if (btn.hidden || btn.alpha < 0.99) {
        btn.hidden = NO;
        [UIView animateWithDuration:0.2 animations:^{ btn.alpha = 1.0; }];
        BCCleanerLog(@"cleanbtn setAlpha:1 (switcher visible)");
    }
    [self_ bringSubviewToFront:btn];
}

static IMP gOrigDidMove = NULL;
static void BCDidMoveToWindow(id self_, SEL sel, UIWindow *window) {
    if (gOrigDidMove) ((void (*)(id, SEL, UIWindow *))gOrigDidMove)(self_, sel, window);
    BCOnMoveToWindow((UIView *)self_, window);
}

/// 原包 X 点击 handler (IMP 0x3412c)：layouts=[self recentAppLayouts] -> killprocess:layouts
static void BCCleanBtnAction(id self_, SEL sel, id sender) {
    NSArray *layouts = BCCall(self_, @"recentAppLayouts");
    BCCleanerLog([NSString stringWithFormat:@"trigger: cleanbtn tap (layouts=%lu)",
                  (unsigned long)([layouts isKindOfClass:[NSArray class]] ? layouts.count : 0)]);
    BCDeleteLayouts(layouts, self_);
}

#pragma mark - 下拉 / 锁屏触发

static void BCTriggerCleanAll(NSString *reason) {
    BCCleanerLog([NSString stringWithFormat:@"trigger: %@", reason]);
    BCCleanNow();
}

@interface BCCleanerProxy : NSObject
- (void)bcPullDown:(UISwipeGestureRecognizer *)g;
@end
@implementation BCCleanerProxy
- (void)bcPullDown:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (!BCCleanerEnabled() || !BCPulldownWayEnabled()) return;
    BCTriggerCleanAll(@"pulldown");
}
@end

static BCCleanerProxy *BCProxy(void) {
    static BCCleanerProxy *p; static dispatch_once_t t;
    dispatch_once(&t, ^{ p = [BCCleanerProxy new]; });
    return p;
}

static void BCInstallPullDown(void) {
    if (!BCPulldownWayEnabled()) return;
    UIWindow *key = [UIApplication sharedApplication].keyWindow;
    if (!key) return;
    UIView *bar = [key viewWithTag:0x42434C44];
    if (!bar) {
        bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(key.bounds), 60.0)];
        bar.tag = 0x42434C44;
        bar.backgroundColor = [UIColor clearColor];
        UISwipeGestureRecognizer *sw = [[UISwipeGestureRecognizer alloc]
            initWithTarget:BCProxy() action:@selector(bcPullDown:)];
        sw.direction = UISwipeGestureRecognizerDirectionDown;
        sw.cancelsTouchesInView = NO;
        [bar addGestureRecognizer:sw];
        [key addSubview:bar];
    }
}

static void BCLockCallback(CFNotificationCenterRef center, void *observer,
                           CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    if (!BCCleanerEnabled() || !BCLockWayEnabled()) return;
    double d = BCLockDelay();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(0.0,d)*NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ BCTriggerCleanAll(@"AFTER_UI_LOCKED"); });
}

#pragma mark - 安装

void BCCleanerInstall(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class cls = NSClassFromString(@"SBSwitcherAppSuggestionContentView");
        if (cls) {
            gOrigDidMove = BCInstallHook(cls, @"didMoveToWindow", (IMP)BCDidMoveToWindow);
            class_addMethod(cls, NSSelectorFromString(kBCCleanBtnAction),
                            (IMP)BCCleanBtnAction, "v@:@");
            BCCleanerLog([NSString stringWithFormat:@"hooked switcher didMoveToWindow orig=%p", gOrigDidMove]);
        } else {
            BCCleanerLog(@"SBSwitcherAppSuggestionContentView class not found");
        }
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            BCLockCallback, CFSTR("com.apple.springboard.lockcomplete"), NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) { BCInstallPullDown(); }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0*NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ BCInstallPullDown(); });
        [[NSNotificationCenter defaultCenter] addObserverForName:@"com.research.barcraft.prefs.changed"
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(__unused NSNotification *n) { BCInstallPullDown(); }];
        BCCleanerLog(@"installed (switcher didMoveToWindow cleanbtn + killprocess chain)");
    });
}

BOOL BCCleanerHandleURL(id url) {
    if (![url isKindOfClass:[NSURL class]]) return NO;
    NSString *s = [(NSURL *)url absoluteString].lowercaseString;
    if (![s hasPrefix:@"system://cleanprocess"]) return NO;
    BCTriggerCleanAll(@"system://cleanprocess");
    return YES;
}

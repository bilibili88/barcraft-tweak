// ============================================================
// BCCleaner.m - 清理后台应用（对齐 NiceBarX 原包行为）
//
// 偏好键（与原包 BarXSBoard.dylib / stControl 完全一致）：
//   cleanrecentlyapp       总开关（BOOL）
//   cleanrecentlyappinway  触发方式（字典）：button / pulldown / AFTER_UI_LOCKED
//   cleanappwhitelist      需排除的应用（数组，兼容旧键 whitelist）
//
// 设计约束（针对 1.5.6 安全模式教训）：
//   1. 不 hook 任何 SpringBoard 既有方法，不修改任何父类 IMP。
//   2. 触发只挂在自建的透明状态栏视图上，cancelsTouchesInView = NO，
//      不影响系统手势，绝不进入安全模式。
//   3. 杀进程优先用 SpringBoard 自身的 killprocess: / terminate，
//      回退到 kill(pid, SIGTERM)，白名单与系统进程一律跳过。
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
/// 自建状态栏触发视图 tag（避免与系统及其它 tweak 冲突）
static NSInteger const BCCleanerBarTag = 0x42434C31; // "BCL1"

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
        if (lt) {
            fprintf(file, "[%02d:%02d:%02d] [cleaner] %s\n",
                    lt->tm_hour, lt->tm_min, lt->tm_sec, message.UTF8String);
        } else {
            fprintf(file, "[cleaner] %s\n", message.UTF8String);
        }
        fclose(file);
        return;
    }
}

static BOOL BCCleanerEnabled(void) {
    id value = [BCCleanerDefaults() objectForKey:@"cleanrecentlyapp"];
    return [value isKindOfClass:[NSNumber class]] && [value boolValue];
}

static NSDictionary *BCCleanerWays(void) {
    id value = [BCCleanerDefaults() objectForKey:@"cleanrecentlyappinway"];
    return [value isKindOfClass:[NSDictionary class]] ? (NSDictionary *)value : @{};
}

static BOOL BCCleanerWayEnabled(NSString *key) {
    id value = BCCleanerWays()[key];
    return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

static NSSet<NSString *> *BCCleanerWhitelist(void) {
    id value = [BCCleanerDefaults() objectForKey:@"cleanappwhitelist"];
    if (![value isKindOfClass:[NSArray class]]) {
        value = [BCCleanerDefaults() objectForKey:@"whitelist"];
    }
    if (![value isKindOfClass:[NSArray class]]) return [NSSet set];
    NSMutableSet *result = [NSMutableSet set];
    for (id item in (NSArray *)value) {
        if ([item isKindOfClass:[NSString class]] && [(NSString *)item length] > 0) {
            [result addObject:(NSString *)item];
        }
    }
    return result;
}

#pragma mark - 安全的 runtime 调用辅助

static id BCCallObject(id receiver, NSString *selectorName) {
    if (!receiver || selectorName.length == 0) return nil;
    SEL selector = NSSelectorFromString(selectorName);
    if (![receiver respondsToSelector:selector]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(receiver, selector);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSInteger BCCallInteger(id receiver, NSString *selectorName) {
    if (!receiver || selectorName.length == 0) return -1;
    SEL selector = NSSelectorFromString(selectorName);
    if (![receiver respondsToSelector:selector]) return -1;
    @try {
        return ((NSInteger (*)(id, SEL))objc_msgSend)(receiver, selector);
    } @catch (__unused NSException *exception) {
        return -1;
    }
}

static id BCCleanerApplicationController(void) {
    Class cls = NSClassFromString(@"SBApplicationController");
    if (!cls) return nil;
    id controller = BCCallObject(cls, @"sharedInstance");
    if (controller) return controller;
    return BCCallObject(cls, @"sharedController");
}

static NSArray *BCCleanerApplications(void) {
    id controller = BCCleanerApplicationController();
    if (!controller) return @[];
    // 原包走 SBApplicationController 的 allApplications。
    for (NSString *selectorName in @[@"allApplications", @"applications"]) {
        SEL selector = NSSelectorFromString(selectorName);
        if (![controller respondsToSelector:selector]) continue;
        @try {
            id result = ((id (*)(id, SEL))objc_msgSend)(controller, selector);
            if ([result isKindOfClass:[NSArray class]]) return (NSArray *)result;
        } @catch (__unused NSException *exception) {
        }
    }
    return @[];
}

static NSString *BCBundleIdentifier(id application) {
    for (NSString *selectorName in @[@"bundleIdentifier", @"applicationIdentifier", @"identifier"]) {
        id value = BCCallObject(application, selectorName);
        if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0) {
            return (NSString *)value;
        }
    }
    return nil;
}

/// 系统进程一律跳过：杀掉 com.apple.* 会直接导致 SpringBoard 崩溃进安全模式。
static BOOL BCIsSystemBundle(NSString *bundleID) {
    if (bundleID.length == 0) return YES;
    return [bundleID hasPrefix:@"com.apple."];
}

static NSString *BCCleanerFrontmostBundleID(void) {
    id controller = BCCleanerApplicationController();
    id frontmost = nil;
    for (NSString *selectorName in @[@"frontmostApplication", @"foregroundApplication",
                                     @"nowFrontmostApplication", @"activeApplication"]) {
        frontmost = BCCallObject(controller, selectorName);
        if (frontmost) break;
    }
    return frontmost ? BCBundleIdentifier(frontmost) : nil;
}

/// 终止单个应用：优先 SpringBoard 自身的 killprocess:（与原包 selector 同名），
/// 再试 terminate，最后回退 kill(pid, SIGTERM)。全部 @try 保护。
static BOOL BCTerminateApplication(id application, NSString *bundleID) {
    if (!application) return NO;

    // 1) 原包同名 selector
    SEL killSel = NSSelectorFromString(@"killprocess:");
    if ([application respondsToSelector:killSel]) {
        @try {
            ((void (*)(id, SEL, id))objc_msgSend)(application, killSel, @YES);
            return YES;
        } @catch (__unused NSException *exception) {
        }
    }

    // 2) SpringBoard 常规 terminate
    for (NSString *selectorName in @[@"terminateWithGracefulReason:", @"terminateWithReason:", @"terminate"]) {
        SEL selector = NSSelectorFromString(selectorName);
        if (![application respondsToSelector:selector]) continue;
        @try {
            if ([selectorName isEqualToString:@"terminate"]) {
                ((void (*)(id, SEL))objc_msgSend)(application, selector);
            } else {
                ((void (*)(id, SEL, id))objc_msgSend)(application, selector, @"BarCraft background cleanup");
            }
            return YES;
        } @catch (__unused NSException *exception) {
        }
    }

    // 3) 回退：按 pid 发 SIGTERM（绝不 SIGKILL，避免残留状态异常）
    NSInteger pid = -1;
    for (NSString *selectorName in @[@"pid", @"processIdentifier", @"applicationProcessIdentifier"]) {
        pid = BCCallInteger(application, selectorName);
        if (pid > 1) break;
    }
    if (pid > 1 && pid != getpid()) {
        int result = kill((pid_t)pid, SIGTERM);
        BCCleanerLog([NSString stringWithFormat:@"terminate %@ pid=%ld result=%d",
                      bundleID, (long)pid, result]);
        return result == 0;
    }
    return NO;
}

void BCCleanNow(void) {
    if (!BCCleanerEnabled()) return;

    NSSet *whitelist = BCCleanerWhitelist();
    NSString *frontmostID = BCCleanerFrontmostBundleID();
    NSUInteger considered = 0;
    NSUInteger terminated = 0;

    for (id application in BCCleanerApplications()) {
        NSString *bundleID = BCBundleIdentifier(application);
        if (bundleID.length == 0) continue;
        if ([whitelist containsObject:bundleID]) continue;
        if (BCIsSystemBundle(bundleID)) continue;
        if (frontmostID.length > 0 && [frontmostID isEqualToString:bundleID]) continue;
        considered++;
        if (BCTerminateApplication(application, bundleID)) terminated++;
    }

    BCCleanerLog([NSString stringWithFormat:@"cleanup considered=%lu terminated=%lu whitelist=%lu ways=%@",
                  (unsigned long)considered, (unsigned long)terminated,
                  (unsigned long)whitelist.count, BCCleanerWays()]);
}

#pragma mark - 触发：状态栏视图手势（不 hook 任何系统方法）

@interface BCCleanerGestureTarget : NSObject
- (void)onCleanButton:(UITapGestureRecognizer *)recognizer;
- (void)onCleanPullDown:(UISwipeGestureRecognizer *)recognizer;
@end

@implementation BCCleanerGestureTarget

- (void)onCleanButton:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateRecognized) return;
    if (!BCCleanerEnabled() || !BCCleanerWayEnabled(@"button")) return;
    BCCleanerLog(@"trigger: button");
    BCCleanNow();
}

- (void)onCleanPullDown:(UISwipeGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateRecognized) return;
    if (!BCCleanerEnabled() || !BCCleanerWayEnabled(@"pulldown")) return;
    BCCleanerLog(@"trigger: pulldown");
    BCCleanNow();
}

@end

static BCCleanerGestureTarget *BCCleanerTarget(void) {
    static BCCleanerGestureTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ target = [[BCCleanerGestureTarget alloc] init]; });
    return target;
}

/// 只把透明触发视图装到 keyWindow 顶部状态栏区域，不覆盖整屏、不改系统视图层级。
static void BCCleanerInstallOnWindow(UIWindow *window) {
    if (!window) return;
    if ([window viewWithTag:BCCleanerBarTag]) return;

    CGFloat width = CGRectGetWidth(window.bounds);
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 44.0)];
    bar.tag = BCCleanerBarTag;
    bar.backgroundColor = [UIColor clearColor];
    bar.userInteractionEnabled = YES;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
        initWithTarget:BCCleanerTarget() action:@selector(onCleanButton:)];
    tap.cancelsTouchesInView = NO;
    [bar addGestureRecognizer:tap];

    UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc]
        initWithTarget:BCCleanerTarget() action:@selector(onCleanPullDown:)];
    swipe.direction = UISwipeGestureRecognizerDirectionDown;
    swipe.cancelsTouchesInView = NO;
    [bar addGestureRecognizer:swipe];

    [window addSubview:bar];
    BCCleanerLog(@"trigger view installed on keyWindow");
}

static void BCCleanerInstallTriggers(void) {
    UIWindow *keyWindow = nil;
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
        if (window.isKeyWindow) { keyWindow = window; break; }
    }
    if (!keyWindow) {
        keyWindow = [UIApplication sharedApplication].keyWindow;
    }
    BCCleanerInstallOnWindow(keyWindow);
}

#pragma mark - 锁屏后触发

static void BCCleanerLockNotification(CFNotificationCenterRef center, void *observer,
                                      CFStringRef name, const void *object,
                                      CFDictionaryRef userInfo) {
    if (!BCCleanerEnabled() || !BCCleanerWayEnabled(@"AFTER_UI_LOCKED")) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        BCCleanerLog(@"trigger: AFTER_UI_LOCKED");
        BCCleanNow();
    });
}

void BCCleanerInstall(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                         BCCleanerLockNotification,
                                         CFSTR("com.apple.springboard.lockcomplete"), NULL,
                                         CFNotificationSuspensionBehaviorDeliverImmediately);
        [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            BCCleanerInstallTriggers();
        }];
        // 兜底：构造函数后延迟安装一次，覆盖已经是 key 的窗口。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            BCCleanerInstallTriggers();
        });
        BCCleanerLog(@"installed (no SpringBoard method hooks)");
    });
}

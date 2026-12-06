// ============================================================================
// BarCraft 诊断版 Tweak.x
// 目的：定位 RootHide arm64e 安装后直接安全模式的崩溃阶段
//
// 本版本：
//   - 保留 dylib 注入、%ctor、Cephei 偏好初始化、Darwin 通知注册
//   - 所有 Hook 只调用 %orig，不修改任何视图/状态
//   - 每一步写入 /var/mobile/barcraft_probe.log，便于判断崩溃发生在哪一步
//
// 判读方法：
//   1. 文件完全没生成        -> 注入阶段崩溃（dyld / 架构 / filter / 依赖）
//   2. 只有 ctor-enter       -> [BCPreferences sharedInstance] 崩溃
//   3. 有 prefs-ok/observer-ok，无 hook 标记 -> 系统未进入对应 Hook
//   4. 出现某个 hook 标记后崩溃 -> 该 Hook 的 %orig 或注入环境有问题
//   5. 全部正常、无安全模式   -> 崩溃来自完整版中 %orig 之后的自定义逻辑
// ============================================================================

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <time.h>
#import <unistd.h>
#import "Sources/BCPreferences.h"

// 私有类前向声明
@interface _UIStatusBarItem : NSObject
@end
@interface _UIStatusBarTimeItem : _UIStatusBarItem
@end
@interface _UIStatusBarSignalStrengthItem : _UIStatusBarItem
@end
@interface _UIStatusBarServiceItem : _UIStatusBarItem
@end
@interface _UIStatusBarWifiItem : _UIStatusBarItem
@end
@interface _UIStatusBarBatteryItem : _UIStatusBarItem
@end
@interface _UIStatusBarForegroundView : UIView
@end

#pragma mark - 诊断日志

static void BCProbeLog(const char *stage) {
    const char *paths[] = {
        "/var/mobile/barcraft_probe.log",
        "/var/tmp/barcraft_probe.log"
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *file = fopen(paths[i], "a");
        if (!file) continue;
        time_t now = time(NULL);
        struct tm *local = localtime(&now);
        if (local) {
            fprintf(file, "[%02d:%02d:%02d] pid=%d %s\n",
                    local->tm_hour, local->tm_min, local->tm_sec, getpid(), stage);
        } else {
            fprintf(file, "pid=%d %s\n", getpid(), stage);
        }
        fclose(file);
        return;
    }
}

#pragma mark - 只调用 %orig 的诊断 Hook

%hook _UIStatusBarTimeItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("hook:time-applyUpdate");
    }
    %orig;
}
%end

%hook _UIStatusBarSignalStrengthItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("hook:signal-applyUpdate");
    }
    %orig;
}
%end

%hook _UIStatusBarServiceItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("hook:service-applyUpdate");
    }
    %orig;
}
%end

%hook _UIStatusBarWifiItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("hook:wifi-applyUpdate");
    }
    %orig;
}
%end

%hook _UIStatusBarBatteryItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("hook:battery-applyUpdate");
    }
    %orig;
}
%end

%hook _UIStatusBarForegroundView
- (void)didMoveToWindow {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("hook:foreground-didMoveToWindow");
    }
    %orig;
}
- (void)layoutSubviews {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("hook:foreground-layoutSubviews");
    }
    %orig;
}
%end

#pragma mark - 构造器

static void BCProbeReloadCallback(CFNotificationCenterRef center,
                                  void *observer,
                                  CFStringRef name,
                                  const void *object,
                                  CFDictionaryRef userInfo) {
    BCProbeLog("notification:ReloadPrefs");
}

%ctor {
    BCProbeLog("ctor-enter");

    @try {
        (void)[BCPreferences sharedInstance];
        BCProbeLog("prefs-ok");
    } @catch (NSException *exception) {
        BCProbeLog("prefs-EXCEPTION");
    }

    @try {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        BCProbeReloadCallback,
                                        CFSTR("com.research.barcraft.prefs/ReloadPrefs"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorCoalesce);
        BCProbeLog("observer-ok");
    } @catch (NSException *exception) {
        BCProbeLog("observer-EXCEPTION");
    }

    BCProbeLog("ctor-exit");
}

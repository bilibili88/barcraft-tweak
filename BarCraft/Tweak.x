// ============================================================================
// BarCraft 诊断版 4：只保留状态栏 item Hook，移除前景视图 Hook
// 目的：确认安全模式是否由时间/信号/运营商/WiFi/电池的 item Hook 导致
//
// 保留：dylib 注入、构造器、Cephei 初始化、通知、日志
// Hook ：_UIStatusBarTimeItem / SignalStrengthItem / ServiceItem /
//        WifiItem / BatteryItem 的 applyUpdate:toDisplayItem:
//        全部只调用原始实现，不做任何修改
// ============================================================================

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <time.h>
#import <unistd.h>
#import "Sources/BCPreferences.h"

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

%hook _UIStatusBarTimeItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("probe4-hook:time");
    }
    %orig;
}
%end

%hook _UIStatusBarSignalStrengthItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("probe4-hook:signal");
    }
    %orig;
}
%end

%hook _UIStatusBarServiceItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("probe4-hook:service");
    }
    %orig;
}
%end

%hook _UIStatusBarWifiItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("probe4-hook:wifi");
    }
    %orig;
}
%end

%hook _UIStatusBarBatteryItem
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("probe4-hook:battery");
    }
    %orig;
}
%end

static void BCProbeReloadCallback(CFNotificationCenterRef center,
                                  void *observer,
                                  CFStringRef name,
                                  const void *object,
                                  CFDictionaryRef userInfo) {
    BCProbeLog("probe4-notification:ReloadPrefs");
}

%ctor {
    BCProbeLog("probe4-ctor-enter");

    @try {
        (void)[BCPreferences sharedInstance];
        BCProbeLog("probe4-prefs-ok");
    } @catch (NSException *exception) {
        BCProbeLog("probe4-prefs-EXCEPTION");
    }

    @try {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        BCProbeReloadCallback,
                                        CFSTR("com.research.barcraft.prefs/ReloadPrefs"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorCoalesce);
        BCProbeLog("probe4-observer-ok");
    } @catch (NSException *exception) {
        BCProbeLog("probe4-observer-EXCEPTION");
    }

    BCProbeLog("probe4-ctor-exit");
}

// ============================================================================
// BarCraft 诊断版 2：只保留构造器，移除全部 Hook
// 目的：判断安全模式是否由「Hook 动作本身」导致
//
// 保留：dylib 注入、%ctor、Cephei 偏好初始化、Darwin 通知注册、日志
// 移除：所有 %hook（完全不 hook 任何系统类）
// ============================================================================

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <time.h>
#import <unistd.h>
#import "Sources/BCPreferences.h"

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

static void BCProbeReloadCallback(CFNotificationCenterRef center,
                                  void *observer,
                                  CFStringRef name,
                                  const void *object,
                                  CFDictionaryRef userInfo) {
    BCProbeLog("probe2-notification:ReloadPrefs");
}

%ctor {
    BCProbeLog("probe2-ctor-enter");

    @try {
        (void)[BCPreferences sharedInstance];
        BCProbeLog("probe2-prefs-ok");
    } @catch (NSException *exception) {
        BCProbeLog("probe2-prefs-EXCEPTION");
    }

    @try {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        BCProbeReloadCallback,
                                        CFSTR("com.research.barcraft.prefs/ReloadPrefs"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorCoalesce);
        BCProbeLog("probe2-observer-ok");
    } @catch (NSException *exception) {
        BCProbeLog("probe2-observer-EXCEPTION");
    }

    BCProbeLog("probe2-ctor-exit");
}

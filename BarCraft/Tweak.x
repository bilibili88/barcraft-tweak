// ============================================================================
// BarCraft 诊断版 3：只保留 _UIStatusBarForegroundView 的两个 Hook
// 目的：判断安全模式是否由该私有类的 Hook 导致
//
// 保留：dylib 注入、构造器、Cephei 初始化、通知、日志
// Hook ：仅 _UIStatusBarForegroundView 的 didMoveToWindow / layoutSubviews
//        两个方法都只调用原始实现，不做任何修改
// ============================================================================

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <time.h>
#import <unistd.h>
#import "Sources/BCPreferences.h"

@interface _UIStatusBarForegroundView : UIView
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

%hook _UIStatusBarForegroundView
- (void)didMoveToWindow {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("probe3-hook:foreground-didMoveToWindow");
    }
    %orig;
}
- (void)layoutSubviews {
    static BOOL logged = NO;
    if (!logged) {
        logged = YES;
        BCProbeLog("probe3-hook:foreground-layoutSubviews");
    }
    %orig;
}
%end

static void BCProbeReloadCallback(CFNotificationCenterRef center,
                                  void *observer,
                                  CFStringRef name,
                                  const void *object,
                                  CFDictionaryRef userInfo) {
    BCProbeLog("probe3-notification:ReloadPrefs");
}

%ctor {
    BCProbeLog("probe3-ctor-enter");

    @try {
        (void)[BCPreferences sharedInstance];
        BCProbeLog("probe3-prefs-ok");
    } @catch (NSException *exception) {
        BCProbeLog("probe3-prefs-EXCEPTION");
    }

    @try {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        BCProbeReloadCallback,
                                        CFSTR("com.research.barcraft.prefs/ReloadPrefs"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorCoalesce);
        BCProbeLog("probe3-observer-ok");
    } @catch (NSException *exception) {
        BCProbeLog("probe3-observer-EXCEPTION");
    }

    BCProbeLog("probe3-ctor-exit");
}

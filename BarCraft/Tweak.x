// ============================================================================
// BarCraft 诊断版 5：只保留 _UIStatusBarTimeItem 一个 Hook
// 目的：确认时间 item Hook 是否导致安全模式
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
        BCProbeLog("probe5-hook:time");
    }
    %orig;
}
%end

static void BCProbeReloadCallback(CFNotificationCenterRef center,
                                  void *observer,
                                  CFStringRef name,
                                  const void *object,
                                  CFDictionaryRef userInfo) {
    BCProbeLog("probe5-notification:ReloadPrefs");
}

%ctor {
    BCProbeLog("probe5-ctor-enter");

    @try {
        (void)[BCPreferences sharedInstance];
        BCProbeLog("probe5-prefs-ok");
    } @catch (NSException *exception) {
        BCProbeLog("probe5-prefs-EXCEPTION");
    }

    @try {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL,
                                        BCProbeReloadCallback,
                                        CFSTR("com.research.barcraft.prefs/ReloadPrefs"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorCoalesce);
        BCProbeLog("probe5-observer-ok");
    } @catch (NSException *exception) {
        BCProbeLog("probe5-observer-EXCEPTION");
    }

    BCProbeLog("probe5-ctor-exit");
}

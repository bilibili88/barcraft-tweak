// ============================================================================
// BCUtilityHooks.m
// Port of NiceBarX's "实用功能设置" switches into SpringBoard.
//
// Every row in BCUtility.plist maps to a preference key that originally lived
// in the reference deb. NiceBarX stores all of them in stControl (an ivar
// bag) and each hook site reads one ivar. BarCraft reads the same key names
// straight from com.research.barcraft.prefs.
//
// Design rules:
//   - runtime lookup only (NSClassFromString / NSSelectorFromString); a class
//     that does not exist on the current iOS version is simply skipped.
//   - every hooked method calls the original IMP first unless the switch
//     explicitly forces its argument (hidden / alpha / enabled).
//   - no header, no Cephei, no third-party dependency.
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdarg.h>

#pragma mark - preference access

static NSString *const BCUtilitySuite = @"com.research.barcraft.prefs";

static NSUserDefaults *BCUtilityDefaults(void) {
    static NSUserDefaults *defaults = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:BCUtilitySuite];
    });
    return defaults;
}

static BOOL BCUFlag(NSString *key) {
    id value = [BCUtilityDefaults() objectForKey:key];
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    return [(NSNumber *)value boolValue];
}

static NSInteger BCUInt(NSString *key, NSInteger fallback) {
    id value = [BCUtilityDefaults() objectForKey:key];
    if (![value isKindOfClass:[NSNumber class]]) return fallback;
    return [(NSNumber *)value integerValue];
}

#pragma mark - table driven hooks

typedef NS_ENUM(NSUInteger, BCUAction) {
    BCUActionNone = 0,
    BCUActionHide,
    BCUActionUnhide,
    BCUActionAlphaZero,
    BCUActionDisable,
    BCUActionHideSelf,
};

typedef struct {
    const char *className;
    const char *selectorName;
    const char *prefKey;
    BCUAction action;
    Class cls;
    IMP original;
    BOOL installed;
} BCUHookEntry;

// All hooked methods return void and take at most one extra argument.
static BCUHookEntry gHooks[] = {
    {"SBSearchScrollView", "setHidden:", "DISABLE_PULL_SEARCH", BCUActionHide, Nil, NULL, NO},
    {"SBIconListPageControl", "setHidden:", "HIDE_PAGE_LIST_VIEW", BCUActionHide, Nil, NULL, NO},
    {"SBHomeGrabberView", "setHidden:", "ntl_hidebtmbar", BCUActionHide, Nil, NULL, NO},
    {"SBEmptyButtonView", "setHidden:", "ntl_hidelockscreenrtbar", BCUActionHide, Nil, NULL, NO},
    {"SBTodayViewController", "viewDidLoad", "disabletodayView", BCUActionHideSelf, Nil, NULL, NO},
    {"SBHLibraryOverscrollViewController", "viewDidLoad", "disableapplibrary", BCUActionHideSelf, Nil, NULL, NO},
    {"SBIconBadgeView", "setHidden:", "DIS_TEST_APP_TIP", BCUActionHide, Nil, NULL, NO},
    {"SBWiFiManager", "setWiFiEnabled:", "COMPLETE_OFF_WIFI", BCUActionDisable, Nil, NULL, NO},
    {"SBUIFlashlightController", "setFlashlightEnabled:", "HIDE_LIGHT_CAMERA", BCUActionDisable, Nil, NULL, NO},
    {"SBRecordingIndicatorManager", "setRecordingIndicatorVisible:", "disablesbsensor", BCUActionDisable, Nil, NULL, NO},
    {"SBBacklightController", "setBacklightEnabled:", "ntl_clicklockscreen", BCUActionDisable, Nil, NULL, NO},
    {"SBLockScreenManager", "setLockScreenCameraEnabled:", "DISABLE_CAMERA", BCUActionDisable, Nil, NULL, NO},
    {"SBMainDisplaySceneManager", "setScreenshotPreviewEnabled:", "SKIP_SCREEN_PREVIEW", BCUActionDisable, Nil, NULL, NO},
    {"SBDockIconListView", "setHidden:", "USE_IPAD_DOCK", BCUActionHide, Nil, NULL, NO},
    {"SBIconController", "setHomeScreenEditingEnabled:", "DONT_ALLOW_HSEDIT", BCUActionDisable, Nil, NULL, NO},
    {"SBFLockScreenDateViewController", "setWallpaperEditingEnabled:", "DONT_ALLOW_EDIT_WALLPAPER", BCUActionDisable, Nil, NULL, NO},
    {"SBSystemApertureViewController", "setHidden:", "BACK_TO_APERTURE", BCUActionHide, Nil, NULL, NO},
    {"LPMCenterView", "setHidden:", "LPM_LOCK_TIME", BCUActionHide, Nil, NULL, NO},
    {"LPMToastContentView", "setHidden:", "LOWER_MODE_TOAST", BCUActionHide, Nil, NULL, NO},
    {"MSGToastContentView", "setHidden:", "POWER_CONNECTED_TOAST", BCUActionHide, Nil, NULL, NO},
    {"SBMediaController", "setNowPlayingInfo:", "DISABLE_THIS_FUNCTION", BCUActionNone, Nil, NULL, NO},
    {"SBRingerControl", "setRingerMuted:", "ntl_clickunlockscreen", BCUActionNone, Nil, NULL, NO},
    {"SBUIController", "setBatterySaverMode:", "ntl_savemodel", BCUActionNone, Nil, NULL, NO},
};

static size_t const kHookCount = sizeof(gHooks) / sizeof(gHooks[0]);

/// Multiple classes share setHidden:; the receiver class disambiguates them.
static BCUHookEntry *BCUEntryFor(id self, SEL cmd) {
    if (!cmd) return NULL;
    const char *name = sel_getName(cmd);
    for (size_t i = 0; i < kHookCount; i++) {
        BCUHookEntry *e = &gHooks[i];
        if (e->installed && e->cls && self && [self isKindOfClass:e->cls] &&
            strcmp(name, e->selectorName) == 0) {
            return e;
        }
    }
    return NULL;
}

static void BCUTrampoline(id self, SEL _cmd, ...) {
    BCUHookEntry *entry = BCUEntryFor(self, _cmd);
    IMP original = entry ? entry->original : NULL;

    va_list ap;
    va_start(ap, _cmd);
    uintptr_t arg = (uintptr_t)va_arg(ap, uintptr_t);
    va_end(ap);

    BOOL on = entry ? BCUFlag([NSString stringWithUTF8String:entry->prefKey]) : NO;
    if (on) {
        switch (entry->action) {
            case BCUActionHide:      arg = 1; break;
            case BCUActionUnhide:    arg = 0; break;
            case BCUActionDisable:   arg = 0; break;
            case BCUActionAlphaZero: arg = 0; break;
            default: break;
        }
    }

    if (original) {
        ((void (*)(id, SEL, ...))original)(self, _cmd, (void *)arg);
    }

    if (on && entry->action == BCUActionHideSelf && [self isKindOfClass:[UIView class]]) {
        ((UIView *)self).hidden = YES;
    }
}

#pragma mark - CGFloat args (floating registers need their own signature)

static IMP gOrigFolderAlpha = NULL;
static IMP gOrigDockAlpha = NULL;

static void BCUFolderAlpha(id self, SEL cmd, CGFloat alpha) {
    if (BCUFlag(@"ntl_fdalpzero")) alpha = 0.0;
    if (gOrigFolderAlpha) ((void (*)(id, SEL, CGFloat))gOrigFolderAlpha)(self, cmd, alpha);
}

static void BCUDockAlpha(id self, SEL cmd, CGFloat alpha) {
    if (BCUFlag(@"ntl_dockalphazero")) alpha = 0.0;
    if (gOrigDockAlpha) ((void (*)(id, SEL, CGFloat))gOrigDockAlpha)(self, cmd, alpha);
}

static void BCUInstallAlphaHooks(void) {
    if (!gOrigFolderAlpha) {
        Class c = NSClassFromString(@"SBFolderBackgroundView");
        Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(@"setAlpha:")) : NULL;
        if (m) { gOrigFolderAlpha = method_getImplementation(m); method_setImplementation(m, (IMP)BCUFolderAlpha); }
    }
    if (!gOrigDockAlpha) {
        Class c = NSClassFromString(@"SBDockView");
        Method m = c ? class_getInstanceMethod(c, NSSelectorFromString(@"setAlpha:")) : NULL;
        if (m) { gOrigDockAlpha = method_getImplementation(m); method_setImplementation(m, (IMP)BCUDockAlpha); }
    }
}

#pragma mark - paste alert (BOOL return, separate signature)

static IMP gOriginalPasteCheck = NULL;

static BOOL BCUPasteCheck(id self, SEL _cmd, id pasteboard) {
    if (BCUFlag(@"DISABLE_PASTE_ALERT") || BCUFlag(@"ntl_hidecopytag")) return NO;
    if (!gOriginalPasteCheck) return NO;
    return ((BOOL (*)(id, SEL, id))gOriginalPasteCheck)(self, _cmd, pasteboard);
}

static void BCUInstallPasteHook(void) {
    if (gOriginalPasteCheck) return;
    Class cls = NSClassFromString(@"UIPasteboard");
    SEL sel = NSSelectorFromString(@"detectPasteFromPasteboard:generalPasteboard:");
    if (!cls || !sel) {
        cls = NSClassFromString(@"UIApplication");
        sel = NSSelectorFromString(@"detectPasteFromPasteboard:");
    }
    Method m = cls ? class_getInstanceMethod(cls, sel) : NULL;
    if (!m) return;
    gOriginalPasteCheck = method_getImplementation(m);
    method_setImplementation(m, (IMP)BCUPasteCheck);
}

#pragma mark - install

void BCUtilityHooksInstall(void) {
    for (size_t i = 0; i < kHookCount; i++) {
        BCUHookEntry *entry = &gHooks[i];
        if (entry->installed) continue;
        Class cls = NSClassFromString([NSString stringWithUTF8String:entry->className]);
        if (!cls) continue;
        SEL sel = NSSelectorFromString([NSString stringWithUTF8String:entry->selectorName]);
        if (!sel) continue;
        Method m = class_getInstanceMethod(cls, sel);
        if (!m) continue;
        IMP current = method_getImplementation(m);
        if (current == (IMP)BCUTrampoline) { entry->installed = YES; continue; }
        entry->cls = cls;
        entry->original = current;
        method_setImplementation(m, (IMP)BCUTrampoline);
        entry->installed = YES;
    }
    BCUInstallAlphaHooks();
    BCUInstallPasteHook();
}

// ============================================================================
// BCUtilityHooks.x - 实用功能 Hook（只保留原包可验证且逻辑正确的入口）
//
// 审计结论（output/audit_selectors.py）：
//   v1.3.7 里 14 个 selector 在 NiceBarX 原包中不存在，是推测出来的，
//   既不会生效也不该注入 SpringBoard；另有 4 个纯透传 hook 无任何作用。
//   本版本只保留类名 + selector 都能在原包中核对到、且语义正确的入口。
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <stdio.h>
#import <time.h>
#import <unistd.h>

// v1.6.68：BCU 诊断日志写入与 Tweak.x 的 BCLog 完全相同的文件，
// 用户导出的 barcraft_hook.log 里必须能看到这些行，便于确认门控是否命中。
static void BCUWriteLog(const char *stage) {
    const char *paths[] = {
        "/var/mobile/barcraft_hook.log",
        "/var/tmp/barcraft_hook.log"
    };
    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        FILE *f = fopen(paths[i], "a");
        if (!f) continue;
        time_t now = time(NULL);
        struct tm *lt = localtime(&now);
        if (lt) fprintf(f, "[%02d:%02d:%02d] pid=%d %s\n",
                        lt->tm_hour, lt->tm_min, lt->tm_sec, getpid(), stage);
        else fprintf(f, "pid=%d %s\n", getpid(), stage);
        fclose(f);
        return;
    }
}
#define BCULog(fmt, ...) BCUWriteLog([[NSString stringWithFormat:@"[BCU] " fmt, ##__VA_ARGS__] UTF8String])

static NSString *const BCUtilitySuite = @"com.research.barcraft.prefs";

static NSUserDefaults *BCUDefaults(void) {
    static NSUserDefaults *defaults = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = [[NSUserDefaults alloc] initWithSuiteName:BCUtilitySuite];
    });
    return defaults;
}

static BOOL BCUFlag(NSString *key) {
    id value = [BCUDefaults() objectForKey:key];
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    return [(NSNumber *)value boolValue];
}

static CGFloat BCUFloat(NSString *key, CGFloat fallback) {
    id value = [BCUDefaults() objectForKey:key];
    if (![value isKindOfClass:[NSNumber class]]) return fallback;
    return [(NSNumber *)value doubleValue];
}

#pragma mark - 桌面视图开关

%hook SBSearchScrollView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"DISABLE_PULL_SEARCH")) hidden = YES;
    %orig(hidden);
}
%end

%hook SBIconListPageControl
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"HIDE_PAGE_LIST_VIEW")) hidden = YES;
    %orig(hidden);
}
%end

%hook SBHomeGrabberView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"ntl_hidebtmbar")) hidden = YES;
    %orig(hidden);
}
%end

// 原包 1:1 对齐：禁用左上角返回按钮（英文面板 Hide Breadcrumbs）。
// BarXSBoard.dylib arm64：
//   0x30874  NSClassFromString("SBDeviceApplicationSceneStatusBarBreadcrumbProvider")
//   0x30880  bl 0x2c8324 = object_getClass(...)  ← 原包 hook 的是 metaclass（类方法）
//   0x30884  SEL _shouldAddBreadcrumbToActivatingSceneEntity:sceneHandle:withTransitionContext:
//   0x3089c  MSHookMessageEx(metaCls, sel, imp=0x370ec, old=&0x40d5c8)
//   0x371b8  读 stControl.shared.ntl_hidebackapp
//   跳转表 0x37c898：索引0 -> 0x371f8 调用原实现；索引1 -> 0x37228 返回 NO
// v1.6.64 误写成实例方法（-），所以真机上一直无效；v1.6.66 改回类方法（+）。
__attribute__((used)) static const char BCUBreadcrumbMarker[] = "BCU breadcrumb hook: ntl_hidebackapp class-method";
%hook SBDeviceApplicationSceneStatusBarBreadcrumbProvider
+ (BOOL)_shouldAddBreadcrumbToActivatingSceneEntity:(id)entity
                                        sceneHandle:(id)handle
                               withTransitionContext:(id)context {
    BOOL hidden = BCUFlag(@"ntl_hidebackapp");
    BCULog(@"breadcrumb class-method hit flag=%d entity=%@ handle=%@", hidden,
           NSStringFromClass([entity class]), NSStringFromClass([handle class]));
    if (hidden) return NO;
    return %orig;
}
%end

// 原包 1:1 对齐：禁用活动指示（英文面板 Disable mic and camera tip view）。
// BarXSBoard.dylib arm64：
//   0x2f6c8  MSHookMessageEx(SBRecordingIndicatorManager,
//                            activityDidChangeForSensorActivityDataProvider:,
//                            imp=0x31764)
//   0x317ac  读 stControl.shared.disablesbsensor
//   0x317d8  读 provider.activeCameraAndMicrophoneActivityAttributions
//   跳转表 0x379718：索引0 -> 0x31858 调用原实现；索引1 -> 0x31888 直接返回
__attribute__((used)) static const char BCUSensorHookMarker[] =
    "BCU sensor hook: disablesbsensor activeCameraAndMicrophoneActivityAttributions";
%hook SBRecordingIndicatorManager
- (void)activityDidChangeForSensorActivityDataProvider:(id)provider {
    if (BCUFlag(@"disablesbsensor")) {
        SEL sel = NSSelectorFromString(@"activeCameraAndMicrophoneActivityAttributions");
        id attributions = ((id (*)(id, SEL))objc_msgSend)(provider, sel);
        if (attributions) {
            BCULog(@"activity indicator suppressed attributions=%@",
                   NSStringFromClass([attributions class]));
            return;
        }
    }
    %orig(provider);
}
%end

// 原包 1:1 对齐：禁用组件名字（英文面板 Remove widget name in HS）。
// BarXSBoard.dylib arm64：
//   0x2f744  MSHookMessageEx(SBLeafIcon, displayNameForLocation:, imp=0x32238)
//   0x32280  读 stControl.shared.hidewidgetname
//   0x322b4  读 [self isWidgetIcon]
//   跳转表 0x379cb8：索引0 -> 0x32360 调用原实现；索引1 -> 0x32300 返回 @""
__attribute__((used)) static const char BCUWidgetNameHookMarker[] =
    "BCU widget-name hook: hidewidgetname isWidgetIcon empty display name";
%hook SBLeafIcon
- (NSString *)displayNameForLocation:(id)location {
    if (BCUFlag(@"hidewidgetname")) {
        BOOL widgetIcon = ((BOOL (*)(id, SEL))objc_msgSend)(
            self, NSSelectorFromString(@"isWidgetIcon"));
        if (widgetIcon) {
            BCULog(@"widget name suppressed location=%@",
                   NSStringFromClass([location class]));
            return @"";
        }
    }
    return %orig(location);
}
%end

%hook SBEmptyButtonView
- (void)setHidden:(BOOL)hidden {
    if (BCUFlag(@"ntl_hidelockscreenrtbar")) hidden = YES;
    %orig(hidden);
}
%end

%hook SBFolderBackgroundView
- (void)setAlpha:(CGFloat)alpha {
    if (BCUFlag(@"ntl_fdalpzero")) alpha = 0.0;
    %orig(alpha);
}
%end

%hook SBDockView
- (void)setAlpha:(CGFloat)alpha {
    if (BCUFlag(@"ntl_dockalphazero")) alpha = 0.0;
    %orig(alpha);
}
%end

#pragma mark - 负一屏 / 资源库 / 粘贴提示
//
// 这三项按原包 BarXSBoard.dylib 的真实实现迁移到 BCSystemHooks.m：
//   - 原包 hook 的是 spotlightPresenterAllowsPullToSearch: / isAppLibrarySupported
//     / allowsHomeScreenOverlay / SBHLibraryOverscrollViewController.init，
//     而不是隐藏 viewDidLoad 的视图（原包没有这两处 viewDidLoad hook）。
//   - 粘贴提示走 SBAlertItemsController + _alertSource=="pasted" 判定。
// 见 BCSystemHooks.m 内的反汇编地址注释。

#pragma mark - 预计充电时间（showcgtime）

// 原包 1:1 样式与入口（BarXSBoard.dylib arm64）：
//   0x2fadc  hook CSProminentDisplayView.layoutSubviews -> IMP 0x35970
//   0x35970  读 stControl.shared.showcgtime，锁屏可见时调用 updatenbxlswidget:
//   0x145754 取 [stControl shared] getLSChargeInfo 写进 NBXLSWidgetView.textLabel，
//            视图以 timeView.centerX 对齐，bottomAnchor 用 cgtimeoffsety 定位。
//   0xded0c  NBXLSWidgetView.configure：白色粗体 14pt 文案 + 绿色 battery.100.bolt
//            图标，V:|[imgview1]|  H:|[imgview1]-2-[label1]|。
//   0x146f30 getLSChargeInfo：AdapterDetails{Watts,InstantAmperage,
//            NominalChargeCapacity,FullyCharged} + isOnAC。
// 文案来自 NiceBarX.bundle/Localizable.strings（zh-Hans）：
//   LS_TIME_FULL_CHARGED_MIN / LS_TIME_FULL_CHARGED / LS_MORE_THAN_24HOURS /
//   LS_DISCHARGING_STATE / LS_FULL_CHARGED，均为 "%dW %dmA ..." 前缀。
__attribute__((used)) static const char BCUChargeTimeMarker[] = "BCU charge widget: CSProminentDisplayView layoutSubviews";
__attribute__((used)) static const char BCUChargeGateMarker[] = "BCU charge widget: v1.6.68 charging gate + aspect-fit icon";
__attribute__((used)) static const char BCUIconAspectMarker[] = "BCU charge icon: aspect-fit, no square constraint";
__attribute__((used)) static const char BCUPowerSourceMarker[] = "BCU charge power source: IOPMPowerSource AdapterDetails";

static NSInteger const BCUChargeLabelTag = 0x42434354; // 旧版黑底 label，仅用于升级清理
static NSInteger const BCUChargeWidgetTag = 0x42434357;
static __weak UIView *BCLastProminentView = nil;

static id BCUCall0(id obj, NSString *name) {
    if (!obj) return nil;
    SEL sel = NSSelectorFromString(name);
    if (![obj respondsToSelector:sel]) return nil;
    @try {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static id BCUObjectValue(id obj, NSString *key) {
    id value = BCUCall0(obj, key);
    if (value) return value;
    if (!obj) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static NSInteger BCUIntValue(id obj) {
    if (!obj || ![obj respondsToSelector:@selector(intValue)]) return 0;
    @try { return [obj intValue]; } @catch (__unused NSException *exception) { return 0; }
}

static id BCUSharedUIController(void) {
    Class cls = NSClassFromString(@"SBUIController");
    if (!cls) return nil;
    return BCUCall0(cls, @"sharedInstance");
}

// 原包 0xa9754-0xa97d8 的真实电池数据链：
//   dlopen IOKit -> dlsym IOServiceMatching/IOServiceGetMatchingService/
//   IORegistryEntryCreateCFProperties -> IOServiceMatching("IOPMPowerSource")
//   -> CFProperties["AdapterDetails"]{Watts, InstantAmperage, ...}
// 这里只用 Foundation/CoreFoundation 类型声明函数指针，不引入 IOKit 头文件。
typedef uint32_t BCUMachPort;
typedef uint32_t BCIOService;
typedef int BCKernReturn;
typedef uint32_t BCIOOptionBits;
typedef CFMutableDictionaryRef (*BCUIOServiceMatchingFn)(const char *);
typedef BCIOService (*BCUIOServiceGetMatchingServiceFn)(BCUMachPort, CFDictionaryRef);
typedef BCKernReturn (*BCUIORegistryEntryCreateCFPropertiesFn)(BCIOService,
                                                               CFMutableDictionaryRef *,
                                                               CFAllocatorRef,
                                                               BCIOOptionBits);
typedef void (*BCUIOObjectReleaseFn)(BCIOService);

static void *BCUIOKitHandle(void) {
    static void *handle = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/Frameworks/IOKit.framework/Versions/A/IOKit", RTLD_LAZY);
        if (!handle) handle = RTLD_DEFAULT;
    });
    return handle;
}

static NSDictionary *BCUIOPMPowerSourceAdapterDetails(void) {
    void *handle = BCUIOKitHandle();
    BCUIOServiceMatchingFn matchingFn =
        (BCUIOServiceMatchingFn)dlsym(handle, "IOServiceMatching");
    BCUIOServiceGetMatchingServiceFn getServiceFn =
        (BCUIOServiceGetMatchingServiceFn)dlsym(handle, "IOServiceGetMatchingService");
    BCUIORegistryEntryCreateCFPropertiesFn createPropsFn =
        (BCUIORegistryEntryCreateCFPropertiesFn)dlsym(handle, "IORegistryEntryCreateCFProperties");
    BCUIOObjectReleaseFn releaseFn =
        (BCUIOObjectReleaseFn)dlsym(handle, "IOObjectRelease");
    if (!matchingFn || !getServiceFn || !createPropsFn) {
        BCULog(@"IOPMPowerSource unavailable: matching=%d get=%d props=%d",
               matchingFn != NULL, getServiceFn != NULL, createPropsFn != NULL);
        return nil;
    }

    BCUMachPort port = 0;
    void *portSym = dlsym(handle, "kIOMasterPortDefault");
    if (!portSym) portSym = dlsym(handle, "kIOMainPortDefault");
    if (portSym) port = *(BCUMachPort *)portSym;

    CFMutableDictionaryRef matching = matchingFn("IOPMPowerSource");
    if (!matching) {
        BCULog(@"IOPMPowerSource matching returned NULL");
        return nil;
    }
    BCIOService service = getServiceFn(port, matching);
    if (!service) {
        BCULog(@"IOPMPowerSource service not found");
        return nil;
    }

    CFMutableDictionaryRef propsRef = NULL;
    BCKernReturn kr = createPropsFn(service, &propsRef, kCFAllocatorDefault, 0);
    NSDictionary *props = (__bridge NSDictionary *)propsRef;
    BCULog(@"IOPMPowerSource kr=%d props=%@", kr, props);

    NSMutableDictionary *result = [[props objectForKey:@"AdapterDetails"] mutableCopy];
    if (!result) result = [NSMutableDictionary dictionary];

    // 有些系统把功率键直接放在 CFProperties 顶层，按原包键名补齐。
    if (![[result objectForKey:@"Watts"] isKindOfClass:[NSNumber class]]) {
        NSInteger w = BCUIntValue([props objectForKey:@"Watts"]);
        if (w > 0) [result setObject:@(w) forKey:@"Watts"];
    }
    if (![[result objectForKey:@"InstantAmperage"] isKindOfClass:[NSNumber class]]) {
        NSInteger ma = BCUIntValue([props objectForKey:@"InstantAmperage"]);
        if (ma != 0) [result setObject:@(ma) forKey:@"InstantAmperage"];
    }
    if (![[result objectForKey:@"NominalChargeCapacity"] isKindOfClass:[NSNumber class]]) {
        NSInteger cap = BCUIntValue([props objectForKey:@"NominalChargeCapacity"]);
        if (cap > 0) [result setObject:@(cap) forKey:@"NominalChargeCapacity"];
    }
    if (![[result objectForKey:@"FullyCharged"] isKindOfClass:[NSNumber class]]) {
        NSInteger full = BCUIntValue([props objectForKey:@"FullyCharged"]);
        [result setObject:@(full > 0) forKey:@"FullyCharged"];
    }

    // IOPS 字典只有百分比，这里一并取真实容量，修正 UIDevice 首帧 0% 的问题。
    NSInteger currentCapacity = BCUIntValue([props objectForKey:@"Current Capacity"]);
    NSInteger maxCapacity = BCUIntValue([props objectForKey:@"Max Capacity"]);
    if (currentCapacity > 0 && maxCapacity > 0) {
        [result setObject:@((double)currentCapacity * 100.0 / (double)maxCapacity)
                   forKey:@"BarCraftPercent"];
    }
    BOOL charging = [[props objectForKey:@"Is Charging"] boolValue] ||
                    [[props objectForKey:@"Power Source State"] isEqualToString:@"AC Power"];
    [result setObject:@(charging) forKey:@"FullyChargedChargingState"];

    if (propsRef) CFRelease(propsRef);
    if (releaseFn) releaseFn(service);
    return result.count ? result : nil;
}

typedef CFTypeRef (*BCUCopyPowerSourcesInfoFn)(void);
typedef CFArrayRef (*BCUCopyPowerSourcesListFn)(CFTypeRef);
typedef CFDictionaryRef (*BCUGetPowerSourceDescriptionFn)(CFTypeRef, CFTypeRef);

static NSDictionary *BCUIOKitAdapterDetails(void) {
    BCUCopyPowerSourcesInfoFn copyInfo = (BCUCopyPowerSourcesInfoFn)dlsym(RTLD_DEFAULT, "IOPSCopyPowerSourcesInfo");
    BCUCopyPowerSourcesListFn copyList = (BCUCopyPowerSourcesListFn)dlsym(RTLD_DEFAULT, "IOPSCopyPowerSourcesList");
    BCUGetPowerSourceDescriptionFn getDesc = (BCUGetPowerSourceDescriptionFn)dlsym(RTLD_DEFAULT, "IOPSGetPowerSourceDescription");
    if (!copyInfo || !copyList || !getDesc) return nil;

    CFTypeRef blob = copyInfo();
    if (!blob) return nil;
    CFArrayRef sources = copyList(blob);
    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    if (sources && CFArrayGetCount(sources) > 0) {
        CFDictionaryRef descRef = getDesc(blob, CFArrayGetValueAtIndex(sources, 0));
        NSDictionary *desc = (__bridge NSDictionary *)descRef;
        BCULog(@"IOKit power source desc=%@", desc);
        NSInteger current = BCUIntValue([desc objectForKey:@"Current"]);
        NSInteger voltage = BCUIntValue([desc objectForKey:@"Voltage"]);
        NSInteger power = BCUIntValue([desc objectForKey:@"Power"]); // mW
        NSInteger capacity = BCUIntValue([desc objectForKey:@"NominalChargeCapacity"]);
        if (capacity <= 0) capacity = BCUIntValue([desc objectForKey:@"MaxCapacity"]);
        if (power > 0) {
            [result setObject:@((NSInteger)(power / 1000)) forKey:@"Watts"];
        } else if (current != 0 && voltage > 0) {
            [result setObject:@((NSInteger)(llabs((long long)current) * voltage / 1000000)) forKey:@"Watts"];
        }
        [result setObject:@(current) forKey:@"InstantAmperage"];
        if (capacity > 0) [result setObject:@(capacity) forKey:@"NominalChargeCapacity"];
        BOOL charging = [[desc objectForKey:@"Is Charging"] boolValue] ||
                        [[desc objectForKey:@"Power Source State"] isEqualToString:@"AC Power"];
        [result setObject:@(charging) forKey:@"FullyChargedChargingState"];
    }
    if (sources) CFRelease(sources);
    CFRelease(blob);
    return result.count ? result : nil;
}

static NSDictionary *BCUAdapterDetails(id ui) {
    // 原包真正的数据源是 IORegistryEntryCreateCFProperties("IOPMPowerSource")
    // 的 AdapterDetails，不是 IOPSCopyPowerSourcesInfo；后者在 iOS 上只有百分比。
    NSDictionary *powerSource = BCUIOPMPowerSourceAdapterDetails();
    if (powerSource) return powerSource;

    // 兼容旧路径：SBUIController 的 adapterDetails / IOPS 电源描述。
    NSArray *keys = @[@"AdapterDetails", @"adapterDetails", @"_adapterDetails",
                      @"batteryDetails", @"powerSourceDict", @"powerSourceInfo"];
    for (NSString *key in keys) {
        id value = BCUObjectValue(ui, key);
        if ([value isKindOfClass:[NSDictionary class]]) {
            NSDictionary *nested = [value objectForKey:@"AdapterDetails"];
            if ([nested isKindOfClass:[NSDictionary class]]) return nested;
            if ([[value objectForKey:@"Watts"] isKindOfClass:[NSNumber class]] ||
                [[value objectForKey:@"InstantAmperage"] isKindOfClass:[NSNumber class]]) {
                return value;
            }
        }
    }
    return BCUIOKitAdapterDetails();
}

static CGFloat BCUBatteryPercent(id ui) {
    SEL sel = NSSelectorFromString(@"batteryCapacityAsPercentage");
    if (ui && [ui respondsToSelector:sel]) {
        @try {
            CGFloat value = ((CGFloat (*)(id, SEL))objc_msgSend)(ui, sel);
            if (value > 0.0) return value;
        } @catch (__unused NSException *exception) { }
    }
    return [UIDevice currentDevice].batteryLevel * 100.0;
}

static BOOL BCUOnAC(id ui) {
    SEL sel = NSSelectorFromString(@"isOnAC");
    if (ui && [ui respondsToSelector:sel]) {
        @try {
            return ((BOOL (*)(id, SEL))objc_msgSend)(ui, sel);
        } @catch (__unused NSException *exception) { }
    }
    return [UIDevice currentDevice].batteryState == UIDeviceBatteryStateCharging;
}

static NSString *BCUChargeTimeText(void) {
    UIDevice *device = [UIDevice currentDevice];
    device.batteryMonitoringEnabled = YES;
    id ui = BCUSharedUIController();
    NSDictionary *adapter = BCUAdapterDetails(ui);

    NSInteger watts = BCUIntValue([adapter objectForKey:@"Watts"]);
    NSInteger milliamps = labs(BCUIntValue([adapter objectForKey:@"InstantAmperage"]));
    id storedPercent = [adapter objectForKey:@"BarCraftPercent"];
    CGFloat percent = [storedPercent isKindOfClass:[NSNumber class]]
                      ? [(NSNumber *)storedPercent doubleValue] : 0.0;
    if (percent <= 0.0) percent = BCUBatteryPercent(ui);
    BOOL onAC = BCUOnAC(ui) || [[adapter objectForKey:@"FullyChargedChargingState"] boolValue];
    BOOL full = [[adapter objectForKey:@"FullyCharged"] boolValue] ||
                device.batteryState == UIDeviceBatteryStateFull ||
                percent >= 99.5;
    BOOL charging = (device.batteryState == UIDeviceBatteryStateCharging) ||
                    (device.batteryState == UIDeviceBatteryStateFull) || onAC;

    BCULog(@"charge adapter=%@ watts=%ld mA=%ld percent=%.1f onAC=%d charging=%d full=%d",
           adapter, (long)watts, (long)milliamps, percent, onAC, charging, full);

    // 原包 updatenbxlswidget: 0x14585c 取 isOnAC，未接电源直接 removeFromSuperview。
    // 因此放电状态不能显示，更不能留下 0W 0mA。
    if (!charging) {
        BCULog(@"charge widget hidden: not charging, remove widget");
        return nil;
    }
    if (watts <= 0 && milliamps <= 0 && !full) {
        BCULog(@"charge widget hidden: adapter has no power data (0W/0mA)");
        return nil;
    }

    if (full) {
        return [NSString stringWithFormat:@"%ldW %ldmA 电池已完全充满",
                (long)watts, (long)milliamps];
    }

    NSInteger nominal = BCUIntValue([adapter objectForKey:@"NominalChargeCapacity"]); // mAh
    double remainingMah = nominal > 0 ? (double)nominal * (1.0 - percent / 100.0) : 0.0;
    NSInteger minutes = 0;
    if (milliamps > 0 && remainingMah > 0.0) {
        minutes = (NSInteger)(remainingMah * 60.0 / (double)milliamps + 0.5);
    } else if (device.batteryLevel >= 0.0) {
        minutes = (NSInteger)((1.0 - device.batteryLevel) * 120.0 + 0.5);
    }
    if (minutes <= 0) {
        return [NSString stringWithFormat:@"%ldW %ldmA 电池已完全充满",
                (long)watts, (long)milliamps];
    }
    if (minutes > 24 * 60) {
        return [NSString stringWithFormat:@"%ldW %ldmA 预计充满需超过24小时",
                (long)watts, (long)milliamps];
    }
    if (minutes < 60) {
        return [NSString stringWithFormat:@"%ldW %ldmA 预计充满还需%ld分钟",
                (long)watts, (long)milliamps, (long)minutes];
    }
    return [NSString stringWithFormat:@"%ldW %ldmA 预计充满还需%ld小时 %ld分钟",
            (long)watts, (long)milliamps, (long)(minutes / 60), (long)(minutes % 60)];
}

static BOOL BCULockScreenVisible(void) {
    Class manager = NSClassFromString(@"SBLockScreenManager");
    if (manager == Nil) return YES;
    id shared = BCUCall0(manager, @"sharedInstance");
    SEL locked = NSSelectorFromString(@"isUILocked");
    if (!shared || ![shared respondsToSelector:locked]) return YES;
    @try {
        return ((BOOL (*)(id, SEL))objc_msgSend)(shared, locked);
    } @catch (__unused NSException *exception) {
        return YES;
    }
}

static void BCURemoveLegacyChargeLabel(void) {
    UIWindow *window = [UIApplication sharedApplication].keyWindow;
    UIView *legacy = [window viewWithTag:BCUChargeLabelTag];
    if (legacy) [legacy removeFromSuperview];
}

@interface BCChargeWidgetView : UIView
@property (nonatomic, strong) UILabel *textLabel;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) NSArray<NSLayoutConstraint *> *positionConstraints;
@end

@implementation BCChargeWidgetView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    // 原包 configure：透明容器，不画黑底气泡。
    self.backgroundColor = [UIColor clearColor];
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.userInteractionEnabled = NO;

    UIImageView *icon = [[UIImageView alloc] init];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    // 原包只有 V:|[imgview1]|，没有 width==height 约束；用等比缩放避免电池图标被压扁。
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UIImage *bolt = [UIImage systemImageNamed:@"battery.100.bolt"];
    // 原包 0xdef24：imageWithTintColor:systemGreenColor renderingMode:1（AlwaysOriginal）。
    icon.image = [bolt imageWithTintColor:[UIColor systemGreenColor]
                             renderingMode:UIImageRenderingModeAlwaysOriginal];
    [self addSubview:icon];
    self.iconView = icon;

    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [UIFont boldSystemFontOfSize:14.0];
    label.textColor = [UIColor whiteColor];
    label.numberOfLines = 1;
    [self addSubview:label];
    self.textLabel = label;

    // 原包 0xdf10c/0xdf154 的 VFL：V:|[imgview1]|、H:|[imgview1]-2-[label1]|
    // 另有 centerYAnchor 约束（0xdefbc）把文字与图标垂直居中，绝不能强制 icon 正方形。
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [icon.topAnchor constraintEqualToAnchor:self.topAnchor],
        [icon.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [label.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:2.0],
        [label.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [label.centerYAnchor constraintEqualToAnchor:icon.centerYAnchor]
    ]];
    return self;
}
@end

static void BCUUpdateChargeWidgetInView(UIView *view) {
    BCURemoveLegacyChargeLabel();
    if (!view) return;
    BOOL enabled = BCUFlag(@"showcgtime") && BCULockScreenVisible();
    NSString *text = enabled ? BCUChargeTimeText() : nil;
    BCULog(@"charge widget update enabled=%d shown=%d text=%@ showcgtime=%d locked=%d offset=%.1f",
           enabled, text.length > 0, text, BCUFlag(@"showcgtime"), BCULockScreenVisible(),
           BCUFloat(@"cgtimeoffsety", 0.0));
    BCChargeWidgetView *widget = (BCChargeWidgetView *)[view viewWithTag:BCUChargeWidgetTag];
    if (text.length == 0) {
        if (widget) [widget removeFromSuperview];
        return;
    }
    if (![widget isKindOfClass:[BCChargeWidgetView class]]) {
        if (widget) [widget removeFromSuperview];
        widget = [[BCChargeWidgetView alloc] initWithFrame:CGRectZero];
        widget.tag = BCUChargeWidgetTag;
        [view addSubview:widget];
    }
    widget.textLabel.text = text;
    [widget invalidateIntrinsicContentSize];

    UIView *timeView = BCUObjectValue(view, @"timeView");
    if (![timeView isKindOfClass:[UIView class]]) {
        timeView = BCUObjectValue(BCUCall0(NSClassFromString(@"stControl"), @"shared"), @"timeView");
    }
    if (widget.positionConstraints.count) {
        [NSLayoutConstraint deactivateConstraints:widget.positionConstraints];
        widget.positionConstraints = nil;
    }
    NSLayoutXAxisAnchor *xAnchor = [timeView isKindOfClass:[UIView class]] ? timeView.centerXAnchor : view.centerXAnchor;
    NSLayoutYAxisAnchor *yAnchor = [timeView isKindOfClass:[UIView class]] ? timeView.bottomAnchor : view.topAnchor;
    // 原包 cgtimeoffsety（本地化 CGTIME_OFFSETY「模块上下位移」）直接叠加到 Y。
    CGFloat yConstant = ([timeView isKindOfClass:[UIView class]] ? 2.0 : CGRectGetHeight(view.bounds) * 0.28)
                        + BCUFloat(@"cgtimeoffsety", 0.0);
    widget.positionConstraints = @[
        [widget.centerXAnchor constraintEqualToAnchor:xAnchor],
        [widget.topAnchor constraintEqualToAnchor:yAnchor constant:yConstant]
    ];
    [NSLayoutConstraint activateConstraints:widget.positionConstraints];
}

%hook CSProminentDisplayView
- (void)layoutSubviews {
    %orig;
    if ([[NSProcessInfo processInfo].processName isEqualToString:@"SpringBoard"]) {
        BCLastProminentView = self;
        BCUUpdateChargeWidgetInView(self);
    }
}
%end

@interface BCChargeTimeController : NSObject
@property (nonatomic, strong) NSTimer *timer;
+ (instancetype)shared;
- (void)install;
- (void)update;
@end

@implementation BCChargeTimeController
+ (instancetype)shared {
    static BCChargeTimeController *instance = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[self alloc] init]; });
    return instance;
}

- (void)install {
    if (self.timer) return;
    self.timer = [NSTimer timerWithTimeInterval:5.0
                                         target:self
                                       selector:@selector(update)
                                       userInfo:nil
                                        repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    [self update];
}

- (void)update {
    BCURemoveLegacyChargeLabel();
    UIView *view = BCLastProminentView;
    if (!view || !view.window) return;
    BCUUpdateChargeWidgetInView(view);
}
@end

%ctor {
    if ([[NSProcessInfo processInfo].processName isEqualToString:@"SpringBoard"]) {
        Class cls = NSClassFromString(@"SBDeviceApplicationSceneStatusBarBreadcrumbProvider");
        Class meta = cls ? object_getClass(cls) : Nil;
        SEL sel = NSSelectorFromString(@"_shouldAddBreadcrumbToActivatingSceneEntity:sceneHandle:withTransitionContext:");
        BCULog(@"breadcrumb class=%@ meta=%@ responds=%d flag=%d",
               NSStringFromClass(cls), NSStringFromClass(meta),
               meta && [meta respondsToSelector:sel], BCUFlag(@"ntl_hidebackapp"));
        BCULog(@"utility hooks installed sensor=%@ widgetname=%@ disablesbsensor=%d hidewidgetname=%d",
               NSStringFromClass(NSClassFromString(@"SBRecordingIndicatorManager")),
               NSStringFromClass(NSClassFromString(@"SBLeafIcon")),
               BCUFlag(@"disablesbsensor"), BCUFlag(@"hidewidgetname"));
        [[BCChargeTimeController shared] install];
    }
}

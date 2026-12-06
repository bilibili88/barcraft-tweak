// ============================================================
// BCPreferences.m
// 所有键值集中注册默认值；HBPreferences 负责跨进程同步与自动刷新
// ============================================================

#import "BCPreferences.h"
#import <Cephei/HBPreferences.h>

static NSString * const kBCDomain = @"com.research.barcraft.prefs";

@interface BCPreferences ()
@property (nonatomic, strong) HBPreferences *preferences;
@end

#define BC_REG_BOOL(k, d)  [self.preferences registerBool:&_##k default:(d) forKey:@#k]
#define BC_REG_INT(k, d)   [self.preferences registerInteger:&_##k default:(d) forKey:@#k]
#define BC_REG_FLOAT(k, d) [self.preferences registerFloat:&_##k default:(d) forKey:@#k]
#define BC_REG_OBJ(k, d)   [self.preferences registerObject:&_##k default:(d) forKey:@#k]

@implementation BCPreferences

+ (instancetype)sharedInstance {
    static BCPreferences *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _preferences = [[HBPreferences alloc] initWithIdentifier:kBCDomain];

        // ---------- 全局 ----------
        BC_REG_BOOL(enabled, YES);
        BC_REG_BOOL(statusBarHidden, NO);
        BC_REG_FLOAT(statusBarHeight, 0.0);
        BC_REG_FLOAT(globalXOffset, 0.0);
        BC_REG_FLOAT(globalYOffset, 0.0);
        BC_REG_FLOAT(itemSpacing, 0.0);
        BC_REG_BOOL(statusBarBGEnabled, NO);
        BC_REG_OBJ(statusBarBGColor, @"#000000");
        BC_REG_FLOAT(statusBarBGAlpha, 0.0);
        BC_REG_OBJ(itemOrder, @"time,signal,carrier,wifi,battery");

        // ---------- 时间 ----------
        BC_REG_BOOL(timeHidden, NO);
        BC_REG_BOOL(timeCustomTextEnabled, NO);
        BC_REG_OBJ(timeCustomText, @"");
        BC_REG_OBJ(timeFormat, @"HH:mm");
        BC_REG_FLOAT(timeFontSize, 0.0);
        BC_REG_OBJ(timeColor, @"");
        BC_REG_FLOAT(timeXOffset, 0.0);
        BC_REG_FLOAT(timeYOffset, 0.0);
        BC_REG_BOOL(dateAppendEnabled, NO);
        BC_REG_OBJ(dateFormat, @"MM-dd");
        BC_REG_BOOL(ampmCustomEnabled, NO);
        BC_REG_OBJ(ampmAMText, @"AM");
        BC_REG_OBJ(ampmPMText, @"PM");

        // ---------- 蜂窝信号 ----------
        BC_REG_BOOL(signalHidden, NO);
        BC_REG_OBJ(signalColor, @"");
        BC_REG_INT(signalStyle, 0);
        BC_REG_BOOL(carrierCustomEnabled, NO);
        BC_REG_OBJ(carrierText, @"");
        BC_REG_OBJ(carrierColor, @"");
        BC_REG_BOOL(carrierHidden, NO);
        BC_REG_OBJ(signalSuffixText, @"");

        // ---------- WiFi ----------
        BC_REG_BOOL(wifiHidden, NO);
        BC_REG_INT(wifiIconStyle, 0);
        BC_REG_BOOL(wifiNameEnabled, NO);
        BC_REG_OBJ(wifiColor, @"");
        BC_REG_FLOAT(wifiXOffset, 0.0);
        BC_REG_FLOAT(wifiYOffset, 0.0);

        // ---------- 电池 ----------
        BC_REG_BOOL(batteryHidden, NO);
        BC_REG_BOOL(batteryCustomTextEnabled, NO);
        BC_REG_OBJ(batteryCustomText, @"");
        BC_REG_INT(batteryStyle, 0);
        BC_REG_OBJ(batteryColor, @"");
        BC_REG_BOOL(batteryIconCustom, NO);
        BC_REG_OBJ(chargingText, @"");

        // ---------- 独立图标 ----------
        BC_REG_BOOL(hideLocation, NO);
        BC_REG_BOOL(hideAlarm, NO);
        BC_REG_BOOL(hideBluetooth, NO);
        BC_REG_BOOL(hideVPN, NO);
        BC_REG_BOOL(hideFocus, NO);
        BC_REG_BOOL(hideHeadphones, NO);
        BC_REG_BOOL(hideHotspot, NO);
        BC_REG_BOOL(hideAirplane, NO);
        BC_REG_BOOL(hideRotation, NO);
        BC_REG_BOOL(hideAirPlay, NO);
        BC_REG_BOOL(hideCarPlay, NO);
        BC_REG_BOOL(hideTTY, NO);
        BC_REG_BOOL(hideBatteryPercent, NO);
        BC_REG_BOOL(hideDataNetwork, NO);

        // ---------- 附加功能 ----------
        BC_REG_BOOL(netSpeedEnabled, NO);
        BC_REG_FLOAT(netSpeedInterval, 1.0);
        BC_REG_FLOAT(netSpeedFontSize, 11.0);
        BC_REG_OBJ(netSpeedColor, @"");
        BC_REG_BOOL(customLabelEnabled, NO);
        BC_REG_OBJ(customLabelText, @"");
        BC_REG_OBJ(customLabelColor, @"");
        BC_REG_FLOAT(customLabelFontSize, 11.0);
        BC_REG_FLOAT(customLabelXOffset, 0.0);
        BC_REG_FLOAT(customLabelYOffset, 0.0);

        // ---------- 深浅色独立样式 ----------
        BC_REG_BOOL(useSeparateAppearance, NO);
        BC_REG_OBJ(darkTimeColor, @"");
        BC_REG_OBJ(darkCarrierColor, @"");
        BC_REG_OBJ(darkWiFiColor, @"");
        BC_REG_OBJ(darkBatteryColor, @"");
        BC_REG_OBJ(darkSignalColor, @"");
        BC_REG_OBJ(darkNetSpeedColor, @"");
        BC_REG_OBJ(darkLabelColor, @"");
        BC_REG_OBJ(darkBGColor, @"#FFFFFF");

        // ---------- 面板控件键（按截图对齐，无 Hook 消费） ----------
        BC_REG_FLOAT(appIconAlpha, 0.0);
        BC_REG_BOOL(appIconAutoHide, NO);
        BC_REG_INT(appIconBadgeCount, 0);
        BC_REG_INT(appIconBadgePosition, 0);
        BC_REG_FLOAT(appIconBadgeSize, 0.0);
        BC_REG_FLOAT(appIconCornerRadius, 0.0);
        BC_REG_OBJ(appIconCustomApps, @"");
        BC_REG_BOOL(appIconEnabled, NO);
        BC_REG_FLOAT(appIconHeight, 0.0);
        BC_REG_BOOL(appIconHidden, NO);
        BC_REG_OBJ(appIconModuleBGColor, @"");
        BC_REG_FLOAT(appIconSize, 0.0);
        BC_REG_FLOAT(appIconSpacing, 0.0);
        BC_REG_BOOL(appIconTapToOpen, NO);
        BC_REG_INT(appIconTextAlignment, 0);
        BC_REG_BOOL(appIconVertical, NO);
        BC_REG_FLOAT(appIconWidth, 0.0);
        BC_REG_FLOAT(appIconXOffset, 0.0);
        BC_REG_FLOAT(appIconYOffset, 0.0);
        BC_REG_OBJ(batteryBorderColor, @"");
        BC_REG_INT(batteryChargingSymbol, 0);
        BC_REG_BOOL(batteryControlCenter, NO);
        BC_REG_BOOL(batteryControlCenterNative, NO);
        BC_REG_BOOL(batteryCornerEnable, NO);
        BC_REG_FLOAT(batteryCornerRadius, 0.0);
        BC_REG_BOOL(batteryCustomShow, NO);
        BC_REG_BOOL(batteryDetail, NO);
        BC_REG_BOOL(batteryDisablePercentSymbol, NO);
        BC_REG_OBJ(batteryFillColor, @"");
        BC_REG_OBJ(batteryFontColor, @"");
        BC_REG_BOOL(batteryGelEffect, NO);
        BC_REG_BOOL(batteryHead, NO);
        BC_REG_BOOL(batteryHideFill, NO);
        BC_REG_FLOAT(batteryIconOffset, 0.0);
        BC_REG_INT(batteryMode, 0);
        BC_REG_FLOAT(batteryOverallSize, 0.0);
        BC_REG_FLOAT(batteryPercentFontSize, 0.0);
        BC_REG_BOOL(batteryShowPercentSymbol, NO);
        BC_REG_INT(batterySymbolWeight, 0);
        BC_REG_OBJ(batteryTextPrefix, @"");
        BC_REG_OBJ(batteryTextSuffix, @"");
        BC_REG_OBJ(escapeAppList, @"");
        BC_REG_BOOL(escapeEnabled, NO);
        BC_REG_BOOL(escapeEnhanced, NO);
        BC_REG_BOOL(escapeStatusNotice, NO);
        BC_REG_BOOL(gestureBatteryDetailUp, NO);
        BC_REG_INT(gestureBottomLeftUp, 0);
        BC_REG_INT(gestureBottomRightUp, 0);
        BC_REG_BOOL(gestureChangeTouchArea, NO);
        BC_REG_FLOAT(gestureCommandsPerRow, 0.0);
        BC_REG_BOOL(gestureDisableGroup, NO);
        BC_REG_INT(gestureDoubleLock, 0);
        BC_REG_INT(gestureDoubleTopRight, 0);
        BC_REG_INT(gestureHomeDown, 0);
        BC_REG_INT(gestureHomeLong, 0);
        BC_REG_INT(gestureHomeUp, 0);
        BC_REG_INT(gestureLongLock, 0);
        BC_REG_INT(gestureLongTopRight, 0);
        BC_REG_INT(gestureLongVolumeDown, 0);
        BC_REG_INT(gestureLongVolumeUp, 0);
        BC_REG_FLOAT(gestureMaxRows, 0.0);
        BC_REG_BOOL(gestureShowWeather, NO);
        BC_REG_INT(gestureSingleTopRight, 0);
        BC_REG_INT(gestureStatusLeft, 0);
        BC_REG_INT(gestureStatusRight, 0);
        BC_REG_FLOAT(gestureTouchWidth, 0.0);
        BC_REG_OBJ(gestureWeatherIcon, @"");
        BC_REG_FLOAT(netSpeedBGAlpha, 0.0);
        BC_REG_BOOL(netSpeedBold, NO);
        BC_REG_FLOAT(netSpeedCornerRadius, 0.0);
        BC_REG_FLOAT(netSpeedHeight, 0.0);
        BC_REG_BOOL(netSpeedHidden, NO);
        BC_REG_BOOL(netSpeedHideWhenZero, NO);
        BC_REG_OBJ(netSpeedModuleBGColor, @"");
        BC_REG_BOOL(netSpeedOnlyDownload, NO);
        BC_REG_INT(netSpeedPosition, 0);
        BC_REG_OBJ(netSpeedPrefix, @"");
        BC_REG_BOOL(netSpeedShowUpload, NO);
        BC_REG_OBJ(netSpeedStrokeColor, @"");
        BC_REG_FLOAT(netSpeedStrokeWidth, 0.0);
        BC_REG_OBJ(netSpeedStyle, @"");
        BC_REG_INT(netSpeedTextAlignment, 0);
        BC_REG_FLOAT(netSpeedWidth, 0.0);
        BC_REG_FLOAT(netSpeedXOffset, 0.0);
        BC_REG_FLOAT(netSpeedYOffset, 0.0);
        BC_REG_BOOL(systemIconsEnabled, NO);
        BC_REG_BOOL(systemIconsHidden, NO);
        BC_REG_BOOL(timeActivityView, NO);
        BC_REG_BOOL(timeAutoFit, NO);
        BC_REG_FLOAT(timeBGAlpha, 0.0);
        BC_REG_INT(timeBellPosition, 0);
        BC_REG_OBJ(timeCode, @"");
        BC_REG_FLOAT(timeCornerRadius, 0.0);
        BC_REG_BOOL(timeCustomLocale, NO);
        BC_REG_BOOL(timeCustomStyle, NO);
        BC_REG_BOOL(timeCustomWeekday, NO);
        BC_REG_INT(timeFontStyle, 0);
        BC_REG_FLOAT(timeHeight, 0.0);
        BC_REG_FLOAT(timeLineSpacing, 0.0);
        BC_REG_BOOL(timeLockScreenShow, NO);
        BC_REG_INT(timeLunarType, 0);
        BC_REG_OBJ(timeModuleBGColor, @"");
        BC_REG_BOOL(timeRefreshEverySecond, NO);
        BC_REG_BOOL(timeShowSystemIcons, NO);
        BC_REG_INT(timeTextAlignment, 0);
        BC_REG_FLOAT(timeWidth, 0.0);
        BC_REG_BOOL(utilityCallRecordNotice, NO);
        BC_REG_BOOL(utilityCameraWatermark, NO);
        BC_REG_BOOL(utilityDNDNotice, NO);
        BC_REG_BOOL(utilityDisableLowBattery, NO);
        BC_REG_BOOL(utilityDisableShutter, NO);
        BC_REG_BOOL(utilityDoublePower, NO);
        BC_REG_BOOL(utilityFlashlight, NO);
        BC_REG_BOOL(utilityHideNotch, NO);
        BC_REG_BOOL(utilityHideUpdateNotice, NO);
        BC_REG_BOOL(utilityLockScreen, NO);
        BC_REG_INT(utilityLockScreenMode, 0);
        BC_REG_BOOL(utilityLowBatteryNotice, NO);
        BC_REG_BOOL(utilitySilentNotice, NO);
        BC_REG_BOOL(weatherAutoColor, NO);
        BC_REG_FLOAT(weatherBGAlpha, 0.0);
        BC_REG_OBJ(weatherCode, @"");
        BC_REG_FLOAT(weatherCornerRadius, 0.0);
        BC_REG_BOOL(weatherEnabled, NO);
        BC_REG_FLOAT(weatherHeight, 0.0);
        BC_REG_BOOL(weatherHidden, NO);
        BC_REG_OBJ(weatherIconFile, @"");
        BC_REG_BOOL(weatherIconSize, NO);
        BC_REG_FLOAT(weatherLineSpacing, 0.0);
        BC_REG_OBJ(weatherModuleBGColor, @"");
        BC_REG_FLOAT(weatherRefreshInterval, 0.0);
        BC_REG_BOOL(weatherShowDistrict, NO);
        BC_REG_INT(weatherTextAlignment, 0);
        BC_REG_FLOAT(weatherWidth, 0.0);
        BC_REG_FLOAT(weatherXOffset, 0.0);
        BC_REG_FLOAT(weatherYOffset, 0.0);

        // ---------- 悬浮窗 / 时间扩展键 ----------
        BC_REG_FLOAT(floatAuroraSpeed, 0.0);
        BC_REG_FLOAT(floatCornerRadius, 0.0);
        BC_REG_BOOL(floatDoubleTapClose, NO);
        BC_REG_INT(floatEffect, 0);
        BC_REG_BOOL(floatEnabled, NO);
        BC_REG_OBJ(floatFontColor, @"");
        BC_REG_FLOAT(floatFontSize, 0.0);
        BC_REG_FLOAT(floatHeight, 0.0);
        BC_REG_FLOAT(floatHorizontalGap, 0.0);
        BC_REG_FLOAT(floatLayoutCornerRadius, 0.0);
        BC_REG_FLOAT(floatLeftRightPos, 0.0);
        BC_REG_FLOAT(floatOverallHeight, 0.0);
        BC_REG_FLOAT(floatOverallWidth, 0.0);
        BC_REG_BOOL(floatQuadrupleTapClose, NO);
        BC_REG_BOOL(floatTripleTapClose, NO);
        BC_REG_FLOAT(floatVerticalGap, 0.0);
        BC_REG_FLOAT(floatWidth, 0.0);
        BC_REG_BOOL(timeCalendarEnglish, NO);
        BC_REG_BOOL(timeCustomFormatSwitch, NO);
        BC_REG_BOOL(timeDesktopOnly, NO);
        BC_REG_BOOL(timeEnglishText, NO);
        BC_REG_BOOL(timeFollowDynamicIsland, NO);
        BC_REG_INT(timeFormatPreset, 0);
        BC_REG_BOOL(timeIndependentModule, NO);
        BC_REG_INT(timeLandscapeAngle, 0);
        BC_REG_INT(timeLandscapeMode, 0);
        BC_REG_FLOAT(timeNetSpeedSymbol, 0.0);
        BC_REG_OBJ(timePrefixMark, @"");
    }
    return self;
}

#undef BC_REG_BOOL
#undef BC_REG_INT
#undef BC_REG_FLOAT
#undef BC_REG_OBJ

- (BOOL)isDarkStyle {
    if (@available(iOS 13.0, *)) {
        UIUserInterfaceStyle style = [[UITraitCollection currentTraitCollection] userInterfaceStyle];
        if (style == UIUserInterfaceStyleDark) {
            return YES;
        }
    }
    // SpringBoard 的 currentTraitCollection 有时不随外观切换，回退到状态栏样式判断
    UIApplication *app = [UIApplication sharedApplication];
    if ([app respondsToSelector:@selector(statusBarStyle)]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        return app.statusBarStyle == UIStatusBarStyleLightContent;
#pragma clang diagnostic pop
    }
    return NO;
}

- (UIColor *)colorForKey:(NSString *)key fallback:(UIColor *)fallback {
    NSString *resolvedKey = key;
    if (self.useSeparateAppearance && [self isDarkStyle]) {
        NSString *darkKey = [@"dark" stringByAppendingString:[key capitalizedString]];
        NSString *darkValue = [self.preferences objectForKey:darkKey];
        if (darkValue && [darkValue isKindOfClass:[NSString class]] && [darkValue length] > 0) {
            resolvedKey = darkKey;
        }
    }
    NSString *hex = [self.preferences objectForKey:resolvedKey];
    if (![hex isKindOfClass:[NSString class]] || [hex length] == 0) {
        return fallback;
    }
    return [BCPreferences colorFromHex:hex fallback:fallback];
}

- (void)writeObject:(id)value forKey:(NSString *)key {
    if (key.length == 0) return;
    @try {
        [self.preferences setObject:value forKey:key];
    } @catch (__unused NSException *exception) {
        // 键不存在或类型不符时静默
    }
}

+ (UIColor *)colorFromHex:(NSString *)hex fallback:(UIColor *)fallback {
    if (![hex isKindOfClass:[NSString class]]) return fallback;
    NSString *s = [hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if (s.length != 3 && s.length != 6 && s.length != 8) return fallback;

    if (s.length == 3) {
        NSString *r = [s substringWithRange:NSMakeRange(0, 1)];
        NSString *g = [s substringWithRange:NSMakeRange(1, 1)];
        NSString *b = [s substringWithRange:NSMakeRange(2, 1)];
        s = [NSString stringWithFormat:@"%@%@%@%@%@%@", r, r, g, g, b, b];
    }

    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:s];
    if (![scanner scanHexInt:&value]) return fallback;

    CGFloat r, g, b, a = 1.0;
    if (s.length == 8) {
        a = ((value >> 24) & 0xFF) / 255.0;
        r = ((value >> 16) & 0xFF) / 255.0;
        g = ((value >> 8) & 0xFF) / 255.0;
        b = (value & 0xFF) / 255.0;
    } else {
        r = ((value >> 16) & 0xFF) / 255.0;
        g = ((value >> 8) & 0xFF) / 255.0;
        b = (value & 0xFF) / 255.0;
    }
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

@end

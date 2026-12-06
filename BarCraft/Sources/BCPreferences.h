// ============================================================
// BCPreferences.h
// 基于 Cephei HBPreferences 的统一配置层
// 偏好域：com.research.barcraft.prefs
// HBPreferences 会自动监听 <域>/ReloadPrefs 通知并刷新下方 ivar
// ============================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

@interface BCPreferences : NSObject

+ (instancetype)sharedInstance;

// ---------- 全局 ----------
@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, assign) BOOL statusBarHidden;
@property (nonatomic, assign) float statusBarHeight;
@property (nonatomic, assign) float globalXOffset;
@property (nonatomic, assign) float globalYOffset;
@property (nonatomic, assign) float itemSpacing;
@property (nonatomic, assign) BOOL statusBarBGEnabled;
@property (nonatomic, copy)   NSString *statusBarBGColor;
@property (nonatomic, assign) float statusBarBGAlpha;
@property (nonatomic, copy)   NSString *itemOrder;

// ---------- 时间 ----------
@property (nonatomic, assign) BOOL timeHidden;
@property (nonatomic, assign) BOOL timeCustomTextEnabled;
@property (nonatomic, copy)   NSString *timeCustomText;
@property (nonatomic, copy)   NSString *timeFormat;
@property (nonatomic, assign) float timeFontSize;
@property (nonatomic, copy)   NSString *timeColor;
@property (nonatomic, assign) float timeXOffset;
@property (nonatomic, assign) float timeYOffset;
@property (nonatomic, assign) BOOL dateAppendEnabled;
@property (nonatomic, copy)   NSString *dateFormat;
@property (nonatomic, assign) BOOL ampmCustomEnabled;
@property (nonatomic, copy)   NSString *ampmAMText;
@property (nonatomic, copy)   NSString *ampmPMText;

// ---------- 蜂窝信号 ----------
@property (nonatomic, assign) BOOL signalHidden;
@property (nonatomic, copy)   NSString *signalColor;
@property (nonatomic, assign) NSInteger signalStyle;
@property (nonatomic, assign) BOOL carrierCustomEnabled;
@property (nonatomic, copy)   NSString *carrierText;
@property (nonatomic, copy)   NSString *carrierColor;
@property (nonatomic, assign) BOOL carrierHidden;
@property (nonatomic, copy)   NSString *signalSuffixText;

// ---------- WiFi ----------
@property (nonatomic, assign) BOOL wifiHidden;
@property (nonatomic, assign) NSInteger wifiIconStyle;
@property (nonatomic, assign) BOOL wifiNameEnabled;
@property (nonatomic, copy)   NSString *wifiColor;
@property (nonatomic, assign) float wifiXOffset;
@property (nonatomic, assign) float wifiYOffset;

// ---------- 电池 ----------
@property (nonatomic, assign) BOOL batteryHidden;
@property (nonatomic, assign) BOOL batteryCustomTextEnabled;
@property (nonatomic, copy)   NSString *batteryCustomText;
@property (nonatomic, assign) NSInteger batteryStyle;
@property (nonatomic, copy)   NSString *batteryColor;
@property (nonatomic, assign) BOOL batteryIconCustom;
@property (nonatomic, copy)   NSString *chargingText;

// ---------- 独立图标开关 ----------
@property (nonatomic, assign) BOOL hideLocation;
@property (nonatomic, assign) BOOL hideAlarm;
@property (nonatomic, assign) BOOL hideBluetooth;
@property (nonatomic, assign) BOOL hideVPN;
@property (nonatomic, assign) BOOL hideFocus;
@property (nonatomic, assign) BOOL hideHeadphones;
@property (nonatomic, assign) BOOL hideHotspot;
@property (nonatomic, assign) BOOL hideAirplane;
@property (nonatomic, assign) BOOL hideRotation;
@property (nonatomic, assign) BOOL hideAirPlay;
@property (nonatomic, assign) BOOL hideCarPlay;
@property (nonatomic, assign) BOOL hideTTY;
@property (nonatomic, assign) BOOL hideBatteryPercent;
@property (nonatomic, assign) BOOL hideDataNetwork;

// ---------- 附加功能 ----------
@property (nonatomic, assign) BOOL netSpeedEnabled;
@property (nonatomic, assign) float netSpeedInterval;
@property (nonatomic, assign) float netSpeedFontSize;
@property (nonatomic, copy)   NSString *netSpeedColor;
@property (nonatomic, assign) BOOL customLabelEnabled;
@property (nonatomic, copy)   NSString *customLabelText;
@property (nonatomic, copy)   NSString *customLabelColor;
@property (nonatomic, assign) float customLabelFontSize;
@property (nonatomic, assign) float customLabelXOffset;
@property (nonatomic, assign) float customLabelYOffset;

// ---------- 深浅色独立样式 ----------
@property (nonatomic, assign) BOOL useSeparateAppearance;
@property (nonatomic, copy)   NSString *darkTimeColor;
@property (nonatomic, copy)   NSString *darkCarrierColor;
@property (nonatomic, copy)   NSString *darkWiFiColor;
@property (nonatomic, copy)   NSString *darkBatteryColor;
@property (nonatomic, copy)   NSString *darkSignalColor;
@property (nonatomic, copy)   NSString *darkNetSpeedColor;
@property (nonatomic, copy)   NSString *darkLabelColor;
@property (nonatomic, copy)   NSString *darkBGColor;


// ---------- 面板控件键（UI 可改可存，当前无 Hook 消费） ----------
@property (nonatomic, assign) float appIconAlpha;
@property (nonatomic, assign) BOOL appIconAutoHide;
@property (nonatomic, assign) NSInteger appIconBadgeCount;
@property (nonatomic, assign) NSInteger appIconBadgePosition;
@property (nonatomic, assign) float appIconBadgeSize;
@property (nonatomic, assign) float appIconCornerRadius;
@property (nonatomic, copy) NSString *appIconCustomApps;
@property (nonatomic, assign) BOOL appIconEnabled;
@property (nonatomic, assign) float appIconHeight;
@property (nonatomic, assign) BOOL appIconHidden;
@property (nonatomic, copy) NSString *appIconModuleBGColor;
@property (nonatomic, assign) float appIconSize;
@property (nonatomic, assign) float appIconSpacing;
@property (nonatomic, assign) BOOL appIconTapToOpen;
@property (nonatomic, assign) NSInteger appIconTextAlignment;
@property (nonatomic, assign) BOOL appIconVertical;
@property (nonatomic, assign) float appIconWidth;
@property (nonatomic, assign) float appIconXOffset;
@property (nonatomic, assign) float appIconYOffset;
@property (nonatomic, copy) NSString *batteryBorderColor;
@property (nonatomic, assign) NSInteger batteryChargingSymbol;
@property (nonatomic, assign) BOOL batteryControlCenter;
@property (nonatomic, assign) BOOL batteryControlCenterNative;
@property (nonatomic, assign) BOOL batteryCornerEnable;
@property (nonatomic, assign) float batteryCornerRadius;
@property (nonatomic, assign) BOOL batteryCustomShow;
@property (nonatomic, assign) BOOL batteryDetail;
@property (nonatomic, assign) BOOL batteryDisablePercentSymbol;
@property (nonatomic, copy) NSString *batteryFillColor;
@property (nonatomic, copy) NSString *batteryFontColor;
@property (nonatomic, assign) BOOL batteryGelEffect;
@property (nonatomic, assign) BOOL batteryHead;
@property (nonatomic, assign) BOOL batteryHideFill;
@property (nonatomic, assign) float batteryIconOffset;
@property (nonatomic, assign) NSInteger batteryMode;
@property (nonatomic, assign) float batteryOverallSize;
@property (nonatomic, assign) float batteryPercentFontSize;
@property (nonatomic, assign) BOOL batteryShowPercentSymbol;
@property (nonatomic, assign) NSInteger batterySymbolWeight;
@property (nonatomic, copy) NSString *batteryTextPrefix;
@property (nonatomic, copy) NSString *batteryTextSuffix;
@property (nonatomic, copy) NSString *escapeAppList;
@property (nonatomic, assign) BOOL escapeEnabled;
@property (nonatomic, assign) BOOL escapeEnhanced;
@property (nonatomic, assign) BOOL escapeStatusNotice;
@property (nonatomic, assign) BOOL gestureBatteryDetailUp;
@property (nonatomic, assign) NSInteger gestureBottomLeftUp;
@property (nonatomic, assign) NSInteger gestureBottomRightUp;
@property (nonatomic, assign) BOOL gestureChangeTouchArea;
@property (nonatomic, assign) float gestureCommandsPerRow;
@property (nonatomic, assign) BOOL gestureDisableGroup;
@property (nonatomic, assign) NSInteger gestureDoubleLock;
@property (nonatomic, assign) NSInteger gestureDoubleTopRight;
@property (nonatomic, assign) NSInteger gestureHomeDown;
@property (nonatomic, assign) NSInteger gestureHomeLong;
@property (nonatomic, assign) NSInteger gestureHomeUp;
@property (nonatomic, assign) NSInteger gestureLongLock;
@property (nonatomic, assign) NSInteger gestureLongTopRight;
@property (nonatomic, assign) NSInteger gestureLongVolumeDown;
@property (nonatomic, assign) NSInteger gestureLongVolumeUp;
@property (nonatomic, assign) float gestureMaxRows;
@property (nonatomic, assign) BOOL gestureShowWeather;
@property (nonatomic, assign) NSInteger gestureSingleTopRight;
@property (nonatomic, assign) NSInteger gestureStatusLeft;
@property (nonatomic, assign) NSInteger gestureStatusRight;
@property (nonatomic, assign) float gestureTouchWidth;
@property (nonatomic, copy) NSString *gestureWeatherIcon;
@property (nonatomic, assign) float netSpeedBGAlpha;
@property (nonatomic, assign) BOOL netSpeedBold;
@property (nonatomic, assign) float netSpeedCornerRadius;
@property (nonatomic, assign) float netSpeedHeight;
@property (nonatomic, assign) BOOL netSpeedHidden;
@property (nonatomic, assign) BOOL netSpeedHideWhenZero;
@property (nonatomic, copy) NSString *netSpeedModuleBGColor;
@property (nonatomic, assign) BOOL netSpeedOnlyDownload;
@property (nonatomic, assign) NSInteger netSpeedPosition;
@property (nonatomic, copy) NSString *netSpeedPrefix;
@property (nonatomic, assign) BOOL netSpeedShowUpload;
@property (nonatomic, copy) NSString *netSpeedStrokeColor;
@property (nonatomic, assign) float netSpeedStrokeWidth;
@property (nonatomic, copy) NSString *netSpeedStyle;
@property (nonatomic, assign) NSInteger netSpeedTextAlignment;
@property (nonatomic, assign) float netSpeedWidth;
@property (nonatomic, assign) float netSpeedXOffset;
@property (nonatomic, assign) float netSpeedYOffset;
@property (nonatomic, assign) BOOL systemIconsEnabled;
@property (nonatomic, assign) BOOL systemIconsHidden;
@property (nonatomic, assign) BOOL timeActivityView;
@property (nonatomic, assign) BOOL timeAutoFit;
@property (nonatomic, assign) float timeBGAlpha;
@property (nonatomic, assign) NSInteger timeBellPosition;
@property (nonatomic, copy) NSString *timeCode;
@property (nonatomic, assign) float timeCornerRadius;
@property (nonatomic, assign) BOOL timeCustomLocale;
@property (nonatomic, assign) BOOL timeCustomStyle;
@property (nonatomic, assign) BOOL timeCustomWeekday;
@property (nonatomic, assign) NSInteger timeFontStyle;
@property (nonatomic, assign) float timeHeight;
@property (nonatomic, assign) float timeLineSpacing;
@property (nonatomic, assign) BOOL timeLockScreenShow;
@property (nonatomic, assign) NSInteger timeLunarType;
@property (nonatomic, copy) NSString *timeModuleBGColor;
@property (nonatomic, assign) BOOL timeRefreshEverySecond;
@property (nonatomic, assign) BOOL timeShowSystemIcons;
@property (nonatomic, assign) NSInteger timeTextAlignment;
@property (nonatomic, assign) float timeWidth;
@property (nonatomic, assign) BOOL utilityCallRecordNotice;
@property (nonatomic, assign) BOOL utilityCameraWatermark;
@property (nonatomic, assign) BOOL utilityDNDNotice;
@property (nonatomic, assign) BOOL utilityDisableLowBattery;
@property (nonatomic, assign) BOOL utilityDisableShutter;
@property (nonatomic, assign) BOOL utilityDoublePower;
@property (nonatomic, assign) BOOL utilityFlashlight;
@property (nonatomic, assign) BOOL utilityHideNotch;
@property (nonatomic, assign) BOOL utilityHideUpdateNotice;
@property (nonatomic, assign) BOOL utilityLockScreen;
@property (nonatomic, assign) NSInteger utilityLockScreenMode;
@property (nonatomic, assign) BOOL utilityLowBatteryNotice;
@property (nonatomic, assign) BOOL utilitySilentNotice;
@property (nonatomic, assign) BOOL weatherAutoColor;
@property (nonatomic, assign) float weatherBGAlpha;
@property (nonatomic, copy) NSString *weatherCode;
@property (nonatomic, assign) float weatherCornerRadius;
@property (nonatomic, assign) BOOL weatherEnabled;
@property (nonatomic, assign) float weatherHeight;
@property (nonatomic, assign) BOOL weatherHidden;
@property (nonatomic, copy) NSString *weatherIconFile;
@property (nonatomic, assign) BOOL weatherIconSize;
@property (nonatomic, assign) float weatherLineSpacing;
@property (nonatomic, copy) NSString *weatherModuleBGColor;
@property (nonatomic, assign) float weatherRefreshInterval;
@property (nonatomic, assign) BOOL weatherShowDistrict;
@property (nonatomic, assign) NSInteger weatherTextAlignment;
@property (nonatomic, assign) float weatherWidth;
@property (nonatomic, assign) float weatherXOffset;
@property (nonatomic, assign) float weatherYOffset;


// ---------- 悬浮窗 / 时间扩展键（对齐演示视频，无 Hook 消费） ----------
@property (nonatomic, assign) float floatAuroraSpeed;
@property (nonatomic, assign) float floatCornerRadius;
@property (nonatomic, assign) BOOL floatDoubleTapClose;
@property (nonatomic, assign) NSInteger floatEffect;
@property (nonatomic, assign) BOOL floatEnabled;
@property (nonatomic, copy) NSString *floatFontColor;
@property (nonatomic, assign) float floatFontSize;
@property (nonatomic, assign) float floatHeight;
@property (nonatomic, assign) float floatHorizontalGap;
@property (nonatomic, assign) float floatLayoutCornerRadius;
@property (nonatomic, assign) float floatLeftRightPos;
@property (nonatomic, assign) float floatOverallHeight;
@property (nonatomic, assign) float floatOverallWidth;
@property (nonatomic, assign) BOOL floatQuadrupleTapClose;
@property (nonatomic, assign) BOOL floatTripleTapClose;
@property (nonatomic, assign) float floatVerticalGap;
@property (nonatomic, assign) float floatWidth;
@property (nonatomic, assign) BOOL timeCalendarEnglish;
@property (nonatomic, assign) BOOL timeCustomFormatSwitch;
@property (nonatomic, assign) BOOL timeDesktopOnly;
@property (nonatomic, assign) BOOL timeEnglishText;
@property (nonatomic, assign) BOOL timeFollowDynamicIsland;
@property (nonatomic, assign) NSInteger timeFormatPreset;
@property (nonatomic, assign) BOOL timeIndependentModule;
@property (nonatomic, assign) NSInteger timeLandscapeAngle;
@property (nonatomic, assign) NSInteger timeLandscapeMode;
@property (nonatomic, assign) float timeNetSpeedSymbol;
@property (nonatomic, copy) NSString *timePrefixMark;
// ---------- 工具 ----------
/// 当前是否为深色样式（优先用 traitCollection，SpringBoard 下回退到 statusBarStyle）
- (BOOL)isDarkStyle;
/// 按 key 取色：开启深浅色分离且当前为深色时，自动改取 dark<Key> 的值
- (UIColor *)colorForKey:(NSString *)key fallback:(UIColor *)fallback;
/// 十六进制字符串转 UIColor，支持 #RGB / #RRGGBB / #RRGGBBAA
+ (UIColor *)colorFromHex:(NSString *)hex fallback:(UIColor *)fallback;
/// 回写一个已注册的偏好（手势动作等需要改配置的场景）；HBPreferences 会自动发刷新通知
- (void)writeObject:(id)value forKey:(NSString *)key;

@end

// ============================================================
// BCSubListControllers.m
// 用宏统一生成子页面控制器，避免重复样板代码
// 每个控制器加载同名 plist（根 plist 里通过 file/controller 指定）
// ============================================================

#import "BCSubListControllers.h"

// 系统私有头未声明的三参数重载，运行时由 Preferences 提供
@interface PSListController (BCPrivate)
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name
                                  target:(id)target
                                  bundle:(NSBundle *)bundle;
@end

#define BC_DEFINE_PANE(CLASS_NAME, PLIST_NAME) \
@implementation CLASS_NAME { \
    NSArray *_bcSpecifiers; \
} \
- (NSArray *)specifiers { \
    if (!_bcSpecifiers) { \
        NSBundle *bundle = [NSBundle bundleForClass:[self class]]; \
        _bcSpecifiers = [self loadSpecifiersFromPlistName:PLIST_NAME target:self bundle:bundle]; \
        if (_bcSpecifiers.count == 0) { \
            _bcSpecifiers = [self loadSpecifiersFromPlistName:PLIST_NAME target:self]; \
        } \
    } \
    return _bcSpecifiers; \
} \
@end

BC_DEFINE_PANE(BCTimeListController,       @"Time")
BC_DEFINE_PANE(BCFloatingListController,   @"Floating")
BC_DEFINE_PANE(BCCellularListController,   @"Cellular")
BC_DEFINE_PANE(BCWiFiListController,       @"WiFi")
BC_DEFINE_PANE(BCBatteryListController,    @"Battery")
BC_DEFINE_PANE(BCSystemStatusListController, @"SystemStatus")
BC_DEFINE_PANE(BCIconsListController,      @"Icons")
BC_DEFINE_PANE(BCGlobalListController,     @"Global")
BC_DEFINE_PANE(BCExtrasListController,     @"Extras")
BC_DEFINE_PANE(BCAppearanceListController, @"Appearance")

// 面板结构页（底层 Hook 尚未实现，plist 中已明确标注）
BC_DEFINE_PANE(BCWeatherListController,     @"Weather")
BC_DEFINE_PANE(BCAppIconsListController,    @"AppIcons")
BC_DEFINE_PANE(BCEscapeListController,      @"Escape")
BC_DEFINE_PANE(BCGestureListController,     @"Gesture")
BC_DEFINE_PANE(BCUtilityListController,     @"Utility")

#undef BC_DEFINE_PANE

// ----------------------------------------------------------------------------
// 面板按钮 action：plist 里的「重置本页设置」等按钮都指向这里，
// 统一实现避免点击未实现 selector 崩溃
// ----------------------------------------------------------------------------
#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>

@implementation PSListController (BCPageActions)

/// 把本页所有绑定了 key 的控件重置回 plist 里的 default 值
- (void)resetPage {
    for (PSSpecifier *specifier in [self specifiers]) {
        NSString *key = [specifier propertyForKey:@"key"];
        id defaultValue = [specifier propertyForKey:@"default"];
        if (key.length == 0 || defaultValue == nil) continue;
        @try {
            [self setPreferenceValue:defaultValue specifier:specifier];
        } @catch (__unused NSException *exception) {
            // 个别控件类型不支持回写时跳过
        }
    }
    [self reloadSpecifiers];
}

- (void)resetGesture    { [self resetPage]; }
- (void)resetWeather    { [self resetPage]; }
- (void)resetUtility    { [self resetPage]; }
- (void)resetAppIcons   { [self resetPage]; }
- (void)resetEscape     { [self resetPage]; }
- (void)resetFloating   { [self resetPage]; }
- (void)resetTime       { [self resetPage]; }
- (void)resetBattery    { [self resetPage]; }
- (void)resetExtras     { [self resetPage]; }
- (void)resetSystem     { [self resetPage]; }
- (void)resetIcons      { [self resetPage]; }
- (void)resetFloatPosition { [self resetPage]; }
- (void)resetSpeed         { [self resetPage]; }
- (void)resetSystemStatus  { [self resetPage]; }

- (void)manageTimeStyles {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"时间样式"
                                                                   message:@"时间文本、格式与 AM/PM 文案在本页直接编辑，保存后自动生效。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)manageWeatherStyles {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"天气样式"
                                                                   message:@"位置来源在「位置（纬度,经度）」里填写，例如 31.23,121.47；留空则尝试自动定位。显示样式由本插件自动生成。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)weatherHelp {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"天气帮助"
                                                                   message:@"数据来自 Open-Meteo 免费接口，无需 API Key。刷新频率按分钟计（5~180）。「显示区县信息」需要定位授权。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

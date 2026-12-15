// ============================================================
// 各子页面控制器实现
// 每个控制器负责一个同名 plist，页面内容由基类统一渲染
// ============================================================

#import "BCSubListControllers.h"

// 参数本身已经是 ObjC 字符串字面量（@"Time"），宏里不要再加 @
#define BC_DEFINE_PANE(CLASS_NAME, PANE_NAME, PANE_TITLE) \
@implementation CLASS_NAME \
- (NSString *)paneName { return PANE_NAME; } \
- (NSString *)paneTitle { return PANE_TITLE; } \
- (void)viewDidLoad { \
    [super viewDidLoad]; \
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"返回" style:UIBarButtonItemStylePlain target:nil action:nil]; \
} \
@end

BC_DEFINE_PANE(BCTimeListController,         @"Time",         @"时间设置")
BC_DEFINE_PANE(BCWeatherListController,       @"Weather",      @"天气显示设置")
BC_DEFINE_PANE(BCBatteryListController,       @"Battery",      @"电池显示设置")
BC_DEFINE_PANE(BCExtrasListController,        @"Extras",       @"网速显示设置")
BC_DEFINE_PANE(BCSystemStatusListController,  @"SystemStatus", @"系统图标显示设置")
BC_DEFINE_PANE(BCAppIconsListController,      @"AppIcons",     @"图标显示设置")
BC_DEFINE_PANE(BCEscapeListController,        @"Escape",       @"临退模式设置")
BC_DEFINE_PANE(BCGestureListController,       @"Gesture",      @"常用手势设置")
BC_DEFINE_PANE(BCUtilityListController,       @"Utility",      @"实用功能设置")
BC_DEFINE_PANE(BCFloatingListController,      @"Floating",     @"悬浮时间窗设置")
BC_DEFINE_PANE(BCCellularListController,      @"Cellular",     @"蜂窝网络设置")
BC_DEFINE_PANE(BCWiFiListController,          @"WiFi",         @"Wi-Fi 显示设置")
BC_DEFINE_PANE(BCIconsListController,         @"Icons",        @"图标显示设置")
BC_DEFINE_PANE(BCGlobalListController,        @"Global",       @"全局布局设置")
BC_DEFINE_PANE(BCAppearanceListController,    @"Appearance",   @"深浅色独立样式")

#undef BC_DEFINE_PANE


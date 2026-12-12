// ============================================================
// 各子页面控制器声明
// 统一继承 BCBaseListController（内部是系统 PSListController）
// ============================================================

#import "BCBaseListController.h"

@interface BCTimeListController : BCBaseListController
@end

@interface BCWeatherListController : BCBaseListController
@end

@interface BCBatteryListController : BCBaseListController
@end

@interface BCExtrasListController : BCBaseListController
@end

@interface BCSystemStatusListController : BCBaseListController
@end

@interface BCAppIconsListController : BCBaseListController
@end

@interface BCEscapeListController : BCBaseListController
@end

@interface BCGestureListController : BCBaseListController
@end

@interface BCUtilityListController : BCBaseListController
@end

@interface BCFloatingListController : BCBaseListController
@end

@interface BCCellularListController : BCBaseListController
@end

@interface BCWiFiListController : BCBaseListController
@end

@interface BCIconsListController : BCBaseListController
@end

@interface BCGlobalListController : BCBaseListController
@end

@interface BCAppearanceListController : BCBaseListController
@end

/// 原包 customtmindicator 字典型图标列表入口。
@interface BCIndicatorListController : UITableViewController
@end

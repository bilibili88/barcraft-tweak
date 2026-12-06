// ============================================================
// 各子页面控制器声明
// 全部继承 Cephei HBListController（PSListController 子类）
// ============================================================

#import <CepheiPrefs/HBListController.h>

@interface BCTimeListController : HBListController
@end

@interface BCFloatingListController : HBListController
@end

@interface BCCellularListController : HBListController
@end

@interface BCWiFiListController : HBListController
@end

@interface BCBatteryListController : HBListController
@end

@interface BCSystemStatusListController : HBListController
@end

@interface BCIconsListController : HBListController
@end

@interface BCGlobalListController : HBListController
@end

@interface BCExtrasListController : HBListController
@end

@interface BCAppearanceListController : HBListController
@end

// 以下页面为「面板结构」：对应底层 Hook 尚未实现，plist 中用 footerText 明确标注
@interface BCWeatherListController : HBListController
@end

@interface BCAppIconsListController : HBListController
@end

@interface BCEscapeListController : HBListController
@end

@interface BCGestureListController : HBListController
@end

@interface BCUtilityListController : HBListController
@end

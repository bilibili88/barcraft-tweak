// ============================================================
// BarCraft 偏好面板公共头
//
// 依赖：系统 UIKit + Preferences 私有框架（PSListController 等）
// 不链接 Cephei / 任何第三方 framework。
//
// 注意：Preferences 是系统自带私有框架，必须在 Makefile 里用
// PRIVATE_FRAMEWORKS 显式链接（见 preference/Makefile 的说明）。
// 只靠 -undefined dynamic_lookup 的话，iOS 会把这些符号解析成 NULL，
// 导致继承自 PSListController 的类链断裂，点开面板直接闪退。
// ============================================================

#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>

/// 偏好存储 suite，与 Tweak 侧共用同一份 NSUserDefaults
#define BCPreferenceSuite @"com.research.barcraft.prefs"

/// 面板版本号：构建时由 preference/Makefile 从 ../control 的 Version 字段注入，
/// 保证面板里显示的版本号与 deb 包版本永远一致。
#ifndef BC_VERSION_STRING
#define BC_VERSION_STRING @"1.0.4"
#endif

/// 卡片行左侧图标边长
#define BCCardIconSize 26.0

/// 卡片行左侧图标左边距（相对分组卡片）
#define BCCardIconInset 16.0

/// 卡片行文字左边距（图标右侧）
#define BCCardTextInset 54.0

/// 卡片行右侧箭头 / 附件控件右边距
#define BCCardChevronInset 14.0

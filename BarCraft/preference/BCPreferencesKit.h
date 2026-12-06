// ============================================================
// BarCraft 偏好面板公共头
//
// 依赖：系统 UIKit + Preferences 私有框架的 PSListController
// 不链接 Cephei / 任何第三方 framework，运行时全部由设置进程提供
// ============================================================

#import <UIKit/UIKit.h>
#import <Preferences/PSListController.h>

/// 偏好存储 suite，与 Tweak 侧共用同一份 NSUserDefaults
#define BCPreferenceSuite @"com.research.barcraft.prefs"

/// 面板版本号：构建时由 preference/Makefile 从 ../control 的 Version 字段注入，
/// 保证面板里显示的版本号与 deb 包版本永远一致。
#ifndef BC_VERSION_STRING
#define BC_VERSION_STRING @"1.0.1"
#endif

/// 卡片行左侧图标边长
#define BCCardIconSize 26.0

/// 卡片行左侧图标左边距（相对分组卡片）
#define BCCardIconInset 16.0

/// 卡片行文字左边距（图标右侧）
#define BCCardTextInset 54.0

/// 卡片行右侧箭头 / 附件控件右边距
#define BCCardChevronInset 14.0

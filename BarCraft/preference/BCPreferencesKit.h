// ============================================================
// BarCraft 偏好面板公共头
//
// 依赖：系统 UIKit + Preferences 私有框架（PSListController 等）
// 不链接 Cephei / 任何第三方 framework。
//
// 注意：Preferences 是系统自带私有框架，必须在 Makefile 里用
// LDFLAGS 显式链接（见 preference/Makefile 的说明）。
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
#define BC_VERSION_STRING @"1.1.1"
#endif

/// 卡片行左侧图标边长（用户反馈偏小，从 22 调到 26）
#define BCCardIconSize 26.0

/// 图标距卡片左边缘（对齐 NiceBarX 的 ~19pt）
#define BCCardInnerPadding 18.0

/// 图标与文字之间的间距
#define BCCardIconTextGap 14.0

/// 卡片左右边距。系统 grouped table 自带约 18pt 的 section inset，
/// 这里再补 6pt，屏幕上的实际边距就接近 NiceBarX 的 ~19pt。
#define BCCardSideMargin 6.0

/// 卡片内右侧留白（箭头 / 附件距卡片右边缘）
#define BCCardRightPadding 13.0

/// 卡片圆角半径（对齐 NiceBarX）
#define BCCardCornerRadius 8.0

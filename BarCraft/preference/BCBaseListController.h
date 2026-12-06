// ============================================================
// BCBaseListController - 所有设置页的基类
//
// 继承系统 PSListController（PreferenceLoader 唯一认可的入口类型），
// 表格内容完全由 BCPaneModel 解析 plist 后自绘，不依赖 PSSpecifier 内部实现。
//
// 重要：本类刻意不覆写 init / initForContentSize: / initWithNibName:bundle:。
// PreferenceLoader 用 [[cls alloc] init]（部分系统走 initForContentSize:）创建入口控制器，
// 一旦覆写这些初始化方法，就会和父类的初始化流程互相递归，表现是「点开面板直接闪退」。
// 全部准备工作都放在 viewDidLoad 里做。
//
// 重要二：本类必须覆写系统的表格协议方法（见 .m 里的「系统表格协议兜底」一段）。
// PSListController 自己就是 UITableView 的 dataSource，它的一批可选方法实现会
// 按 section 下标去读自己的 _specifiers。我们面板完全自绘、_specifiers 是空的，
// 而表格有十几个 section，系统实现一取就越界崩溃。
// ============================================================

#import "BCBaseListController.h"
#import "BCPreferencesKit.h"
#import "BCPaneModel.h"
#import <Preferences/PSSpecifier.h>

@interface BCBaseListController : PSListController

/// 子类覆写：对应的 plist 文件名。
- (NSString *)paneName;

/// 子类覆写：导航栏显示的标题。
- (NSString *)paneTitle;

@end

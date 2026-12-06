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
// ============================================================

#import "BCBaseListController.h"
#import "BCPreferencesKit.h"
#import "BCPaneModel.h"

@interface BCBaseListController : PSListController

/// 子类覆写：对应的 plist 文件名。
- (NSString *)paneName;

/// 子类覆写：导航栏显示的标题。
- (NSString *)paneTitle;

@end

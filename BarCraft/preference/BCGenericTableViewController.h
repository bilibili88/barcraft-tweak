#import "BCPrivatePreferences.h"

@interface BCGenericTableViewController : PSViewController <UITableViewDataSource, UITableViewDelegate>

@property (nonatomic, strong, readonly) UITableView *tableView;

/// 用偏好 bundle 内的 plistName.plist 生成原生 UITableView 页面。
- (instancetype)initWithPlistName:(NSString *)plistName title:(NSString *)title;

/// PreferenceLoader 调用系统入口控制器时使用。
- (instancetype)initForContentSize:(CGSize)size;

@end

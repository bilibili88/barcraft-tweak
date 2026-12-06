#import <UIKit/UIKit.h>

/// 最小声明： PreferenceLoader 只接受 PSViewController 子类作为 isController 入口。
/// 这里不导入 Preferences.framework，也不声明 PSSpecifier，链接期用动态查找。
@interface PSViewController : UIViewController

- (instancetype)initForContentSize:(CGSize)size;
- (void)setRootController:(id)rootController;
- (void)setParentController:(id)parentController;
- (void)setSpecifier:(id)specifier;

@end

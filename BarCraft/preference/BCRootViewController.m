#import "BCRootViewController.h"

@implementation BCRootViewController

- (instancetype)init {
    return [self initWithPlistName:@"Root" title:@"BarCraft"];
}

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    return [self initWithPlistName:@"Root" title:@"BarCraft"];
}

- (instancetype)initForContentSize:(CGSize)size {
    return [self initWithPlistName:@"Root" title:@"BarCraft"];
}

/// PreferenceLoader 会向入口控制器注入宿主对象；这里不需要使用，保留接口避免未知 selector。
- (void)setRootController:(id)rootController {
}

- (void)setParentController:(id)parentController {
}

- (void)setSpecifier:(id)specifier {
}

@end

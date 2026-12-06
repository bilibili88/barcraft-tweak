#import "BCGenericTableViewController.h"

@interface BCRootViewController : BCGenericTableViewController

- (instancetype)initForContentSize:(CGSize)size;
- (void)setRootController:(id)rootController;
- (void)setSpecifier:(id)specifier;

@end

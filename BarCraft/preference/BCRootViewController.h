#import "BCGenericTableViewController.h"

@interface BCRootViewController : BCGenericTableViewController

- (instancetype)initForContentSize:(CGSize)size;
- (void)setRootController:(id)rootController;
- (void)setParentController:(id)parentController;
- (void)setSpecifier:(id)specifier;

@end

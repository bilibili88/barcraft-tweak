#import <CepheiPrefs/HBRootListController.h>

@interface BCRootListController : HBRootListController

/// 由 plist 中的按钮调用，重启 SpringBoard 让所有修改立即生效
- (void)respring;

@end

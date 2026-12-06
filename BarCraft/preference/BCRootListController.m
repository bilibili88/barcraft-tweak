// ============================================================
// BCRootListController.m
// 纯系统 PSListController 根设置页（零依赖，不使用 Cephei）
// ============================================================

#import "BCRootListController.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

@implementation BCRootListController {
    NSArray *_bcSpecifiers;
}

- (NSArray *)specifiers {
    if (!_bcSpecifiers) {
        _bcSpecifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _bcSpecifiers;
}

- (void)respring {
    // 零依赖 respring：结束 SpringBoard，由系统自动拉起
    system("killall -9 SpringBoard");
}

@end

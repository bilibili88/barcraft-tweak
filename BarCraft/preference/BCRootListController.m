// ============================================================
// BCRootListController.m
// 纯系统 PSListController 根设置页（零依赖，不使用 Cephei）
// ============================================================

#import "BCRootListController.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <spawn.h>

@implementation BCRootListController {
    NSArray *_bcSpecifiers;
}

/// 重写 bundle：让 loadSpecifiersFromPlistName 从我们的偏好 bundle 找 plist，
/// 而不是主 bundle（否则页面空白）。这是系统标准做法，不调用任何私有方法。
- (NSBundle *)bundle {
    return [NSBundle bundleForClass:[self class]];
}

- (NSArray *)specifiers {
    if (!_bcSpecifiers) {
        _bcSpecifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _bcSpecifiers;
}

- (void)respring {
    const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
    pid_t pid = 0;
    posix_spawn(&pid, "/usr/bin/killall", NULL, NULL, (char *const *)argv, NULL);
}

@end

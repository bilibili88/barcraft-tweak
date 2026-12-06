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

- (NSArray *)specifiers {
    if (!_bcSpecifiers) {
        _bcSpecifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _bcSpecifiers;
}

- (void)respring {
    // 零依赖 respring：posix_spawn 调用 killall 结束 SpringBoard，由系统自动拉起
    const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
    pid_t pid = 0;
    posix_spawn(&pid, "/usr/bin/killall", NULL, NULL, (char *const *)argv, NULL);
}

@end

// ============================================================
// BCRootListController.m
// 纯系统 PSListController 根设置页（零依赖，不使用 Cephei）
// ============================================================

#import "BCRootListController.h"
#import "BCSpecifierLoader.h"
#import <UIKit/UIKit.h>
#import <spawn.h>

@implementation BCRootListController {
    NSArray *_bcSpecifiers;
}

- (NSArray *)specifiers {
    if (!_bcSpecifiers) {
        _bcSpecifiers = BC_buildSpecifiers(self, @"Root");
    }
    return _bcSpecifiers;
}

- (void)respring {
    const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
    pid_t pid = 0;
    posix_spawn(&pid, "/usr/bin/killall", NULL, NULL, (char *const *)argv, NULL);
}

@end

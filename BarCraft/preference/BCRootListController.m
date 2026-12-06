// ============================================================
// BCRootListController.m
// 纯系统 PSListController 根设置页（零依赖，不使用 Cephei）
// ============================================================

#import "BCRootListController.h"
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <spawn.h>

// 系统私有头未声明的三参数重载，运行时由 Preferences 提供
@interface PSListController (BCPrivate)
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name
                                  target:(id)target
                                  bundle:(NSBundle *)bundle;
@end

@implementation BCRootListController {
    NSArray *_bcSpecifiers;
}

/// 关键：PSListController 默认从主 bundle 找 plist，
/// 必须指定我们自己的偏好 bundle，否则页面空白。
- (NSBundle *)bcBundle {
    return [NSBundle bundleForClass:[self class]];
}

- (NSArray *)specifiers {
    if (!_bcSpecifiers) {
        NSBundle *bundle = [self bcBundle];
        _bcSpecifiers = [self loadSpecifiersFromPlistName:@"Root" target:self bundle:bundle];
        if (_bcSpecifiers.count == 0) {
            _bcSpecifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        }
    }
    return _bcSpecifiers;
}

/// 顶部大标题 + 版本号（复刻参考版式，图标为原创）
- (void)viewDidLoad {
    [super viewDidLoad];
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 92)];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 18, 0, 34)];
    title.text = @"BarCraft";
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightLight];
    title.textColor = [UIColor colorWithWhite:0.35 alpha:1.0];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:title];

    UILabel *version = [[UILabel alloc] initWithFrame:CGRectZero];
    version.text = @"1.0.0";
    version.font = [UIFont systemFontOfSize:13];
    version.textColor = [UIColor colorWithWhite:0.6 alpha:1.0];
    version.textAlignment = NSTextAlignmentCenter;
    version.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:version];

    [NSLayoutConstraint activateConstraints:@[
        [title.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [title.topAnchor constraintEqualToAnchor:header.topAnchor constant:18],
        [title.widthAnchor constraintEqualToAnchor:header.widthAnchor],
        [version.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [version.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:2],
        [version.widthAnchor constraintEqualToAnchor:header.widthAnchor],
    ]];
    self.tableView.tableHeaderView = header;
}

- (void)respring {
    const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
    pid_t pid = 0;
    posix_spawn(&pid, "/usr/bin/killall", NULL, NULL, (char *const *)argv, NULL);
}

@end

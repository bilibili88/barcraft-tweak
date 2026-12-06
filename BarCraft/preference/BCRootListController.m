// ============================================================
// BCRootListController.m
// Cephei HBRootListController（继承 PSListController）根设置页
// ============================================================

#import "BCRootListController.h"
#import <Cephei/HBRespringController.h>
#import <CepheiPrefs/CepheiPrefs.h>

@implementation BCRootListController {
    NSArray *_bcSpecifiers;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // 原创视觉风格：蓝色主题 + 跟随系统外观
        HBAppearanceSettings *appearance = [[HBAppearanceSettings alloc] init];
        appearance.tintColor = [UIColor colorWithRed:0.11 green:0.51 blue:0.93 alpha:1.0];
        appearance.tableViewCellTextColor = nil; // 跟随系统，保证深浅色可读
        self.hb_appearanceSettings = appearance;
    }
    return self;
}

- (NSArray *)specifiers {
    if (!_bcSpecifiers) {
        _bcSpecifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _bcSpecifiers;
}

- (void)respring {
    // Cephei 提供的安全 respring，兼容 rootless / RootHide
    [HBRespringController respring];
}

@end

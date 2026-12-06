// ============================================================
// BCSpringBoardOverlay.h
// 原创：SpringBoard 主窗口覆盖层，统一管理：
//   1) 隐藏刘海（utilityHideNotch）—— 顶部黑色覆盖块
//   2) 状态栏 APP 图标（appIcon*）—— 自定应用的图标行，支持点击打开
//   3) 状态栏触摸手势（gesture*）—— 右上角单击/双击/长按、状态栏左右滑
//   4) 临时提示文字（手势「显示电池详情」等）
// 所有触摸识别器 cancelsTouchesInView = NO，不吞系统手势。
// ============================================================

#import <UIKit/UIKit.h>

@interface BCSpringBoardOverlay : NSObject

+ (instancetype)sharedInstance;

/// 在给定窗口上安装覆盖层（幂等：窗口相同则只 reload）
- (void)installWithWindow:(UIWindow *)window statusBarHeight:(CGFloat)statusBarHeight;

/// 重新读取偏好并应用（偏好刷新时调用）
- (void)reload;

/// 在状态栏下方显示一条临时提示，3 秒后自动消失
- (void)showTransientText:(NSString *)text;

@end

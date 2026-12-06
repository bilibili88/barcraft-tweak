// ============================================================
// BCStatusBarExtraView.h
// 挂在状态栏前景视图上的自定义标签层：实时网速 + 自定义文字
// ============================================================

#import <UIKit/UIKit.h>

@interface BCStatusBarExtraView : UIView

/// 按当前偏好刷新文本、字体、颜色与位置
- (void)refresh;

@end

// ============================================================
// BCFooterView - 分组下方的灰色说明文字
//
// 自绘 footer：左边缘可以对齐卡片内部的标题文字（而不是卡片外边缘），
// 这样说明文字正好落在上方标题的正下方，不会看起来「错位」。
// 文字颜色用 secondaryLabel，跟 iOS 设置 App 一致。
// ============================================================

#import <UIKit/UIKit.h>

@interface BCFooterView : UIView

/// @param text    说明文字
/// @param leftInset 文字左边缘距离表格左边缘的距离（用来对齐卡片标题）
- (instancetype)initWithText:(NSString *)text leftInset:(CGFloat)leftInset;

/// 按同样的字体 / 缩进计算 footer 需要的高度（含上下留白）
+ (CGFloat)heightForText:(NSString *)text
                   width:(CGFloat)width
               leftInset:(CGFloat)leftInset;

@end

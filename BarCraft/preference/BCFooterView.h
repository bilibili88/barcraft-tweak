// ============================================================
// BCFooterView - 分组下方的灰色说明文字
//
// 系统 grouped 样式的 footer 文字缩进是按「通栏行」算的，
// 和卡片内部的文字起点对不上。这里自己画，左边距跟卡片左边缘对齐，
// 文字颜色用 secondaryLabel，跟 iOS 设置 App 的说明文字一致。
// ============================================================

#import <UIKit/UIKit.h>

@interface BCFooterView : UIView

- (instancetype)initWithText:(NSString *)text;

@end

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

@implementation BCFooterView {
    UILabel *_label;
    NSString *_text;
}

- (instancetype)initWithText:(NSString *)text {
    self = [super initWithFrame:CGRectZero];
    if (self == nil) return nil;

    _text = [text copy];

    self.backgroundColor = [UIColor clearColor];

    _label = [[UILabel alloc] initWithFrame:CGRectZero];
    _label.numberOfLines = 0;
    _label.text = _text;
    _label.font = [UIFont systemFontOfSize:13.0];
    _label.textColor = [UIColor secondaryLabelColor];
    _label.textAlignment = NSTextAlignmentLeft;
    _label.backgroundColor = [UIColor clearColor];
    [self addSubview:_label];

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = CGRectGetWidth(self.bounds);
    if (width < 1.0) return;

    // 左边距跟卡片一致（卡片本身左右各留 16pt）
    CGFloat left = 16.0;
    CGFloat textWidth = width - left - 16.0;
    if (textWidth < 40.0) textWidth = 40.0;

    CGRect bounds = [_text boundingRectWithSize:CGSizeMake(textWidth, CGFLOAT_MAX)
                                         options:NSStringDrawingUsesLineFragmentOrigin
                                      attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:13.0]}
                                         context:nil];

    CGFloat textHeight = ceil(bounds.size.height);
    CGFloat available = CGRectGetHeight(self.bounds);
    if (textHeight > available) textHeight = available;

    _label.frame = CGRectMake(left, 0.0, textWidth, textHeight);
}

@end

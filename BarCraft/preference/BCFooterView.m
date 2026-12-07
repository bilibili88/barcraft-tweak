// ============================================================
// BCFooterView - 分组下方的灰色说明文字
//
// 自绘 footer：左边缘对齐卡片内部的标题文字，垂直方向上下各留 6pt，
// 说明文字正好落在上方标题的正下方，不再「错位」。
// ============================================================

#import "BCFooterView.h"
#import "BCPreferencesKit.h"

/// 说明文字上下留白
static CGFloat const BCFooterVerticalInset = 5.0;
/// 右侧留白（对称于卡片右边距）
static CGFloat const BCFooterRightInset = BCCardSideMargin;

@implementation BCFooterView {
    UILabel *_label;
    NSString *_text;
    CGFloat _leftInset;
}

- (instancetype)initWithText:(NSString *)text leftInset:(CGFloat)leftInset {
    self = [super initWithFrame:CGRectZero];
    if (self == nil) return nil;

    _text = [text copy];
    _leftInset = leftInset;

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

/// footer 需要的高度：文字实际高度 + 上下留白
+ (CGFloat)heightForText:(NSString *)text width:(CGFloat)width leftInset:(CGFloat)leftInset {
    if (text.length == 0) return 0.01;

    CGFloat textWidth = width - leftInset - BCFooterRightInset;
    if (textWidth < 40.0) textWidth = 40.0;

    CGRect bounds = [text boundingRectWithSize:CGSizeMake(textWidth, CGFLOAT_MAX)
                                       options:NSStringDrawingUsesLineFragmentOrigin
                                    attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:13.0]}
                                       context:nil];
    return ceil(bounds.size.height) + BCFooterVerticalInset * 2.0;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);
    if (width < 1.0 || height < 1.0) return;

    CGFloat textWidth = width - _leftInset - BCFooterRightInset;
    if (textWidth < 40.0) textWidth = 40.0;

    CGRect bounds = [_text boundingRectWithSize:CGSizeMake(textWidth, CGFLOAT_MAX)
                                         options:NSStringDrawingUsesLineFragmentOrigin
                                      attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:13.0]}
                                         context:nil];
    CGFloat textHeight = ceil(bounds.size.height);

    // 垂直居中：上下留白相等，整块说明文字居中落在 footer 区域内
    CGFloat y = (height - textHeight) / 2.0;
    if (y < 0.0) y = 0.0;

    _label.frame = CGRectMake(_leftInset, y, textWidth, textHeight);
}

@end

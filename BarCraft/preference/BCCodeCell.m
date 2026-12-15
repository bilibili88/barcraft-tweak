// ============================================================
// BCCodeCell - 多行代码编辑 + 工具按钮行
// ============================================================

#import "BCCodeCell.h"
#import "BCPreferencesKit.h"

@interface BCCodeCell () <UITextViewDelegate>

@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UIView *buttonArea;
@property (nonatomic, strong) NSArray<UIButton *> *toolButtons;
@property (nonatomic, weak) id eventTarget;
@property (nonatomic, assign) SEL eventAction;
@property (nonatomic, assign) NSInteger baseTag;
@property (nonatomic, copy, readwrite) NSString *currentCode;

@end

@implementation BCCodeCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self == nil) return nil;

    UIView *clear = [[UIView alloc] initWithFrame:CGRectZero];
    clear.backgroundColor = [UIColor clearColor];
    self.backgroundView = clear;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    self.textLabel.hidden = YES;

    _cardView = [[UIView alloc] initWithFrame:CGRectZero];
    _cardView.backgroundColor = [self bc_cardColor];
    _cardView.layer.cornerRadius = BCCardCornerRadius;
    if (@available(iOS 13.0, *)) {
        _cardView.layer.cornerCurve = kCACornerCurveContinuous;
        _cardView.layer.shadowColor = [UIColor blackColor].CGColor;
        _cardView.layer.shadowOpacity = 0.08;
        _cardView.layer.shadowRadius = 5.0;
        _cardView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    }
    [self.contentView addSubview:_cardView];

    _textView = [[UITextView alloc] initWithFrame:CGRectZero];
    // 原包 NiceBarX.bundle fmov 常量集（pref_codepage 实证）：代码编辑字号 17。
    _textView.font = [UIFont systemFontOfSize:17.0];
    _textView.textColor = [UIColor labelColor];
    _textView.backgroundColor = [UIColor clearColor];
    _textView.delegate = self;
    _textView.scrollEnabled = NO;   // 让 cell 自己按内容撑高
    [self.contentView addSubview:_textView];

    _buttonArea = [[UIView alloc] initWithFrame:CGRectZero];
    [self.contentView addSubview:_buttonArea];

    return self;
}

- (UIColor *)bc_cardColor {
    if (@available(iOS 13.0, *)) return [UIColor secondarySystemGroupedBackgroundColor];
    return [UIColor whiteColor];
}

- (UIColor *)bc_buttonColor {
    if (@available(iOS 13.0, *)) return [UIColor systemGray5Color];
    return [UIColor colorWithWhite:0.9 alpha:1.0];
}

/// 隐藏系统原生满宽分隔线
- (void)bc_hideSystemSeparator {
    for (UIView *view in self.subviews) {
        if (![view isKindOfClass:[UIImageView class]]) continue;
        if (CGRectGetHeight(view.frame) <= 1.5 && CGRectGetWidth(view.frame) > 40.0) {
            view.hidden = YES;
        }
    }
}

- (void)applyCode:(NSString *)code
           titles:(NSArray<NSString *> *)titles
           actions:(NSArray<NSString *> *)actions
           target:(id)target
           action:(SEL)action
              tag:(NSInteger)tag {
    self.currentCode = code ?: @"";
    // 原版版式（图3）：时间代码独立卡片，按钮组在另一张卡片（code 传 nil）。
    BOOL buttonsOnly = (code == nil);
    _textView.hidden = buttonsOnly;
    if (![_textView.text isEqualToString:self.currentCode]) {
        _textView.text = self.currentCode;
    }

    self.eventTarget = target;
    self.eventAction = action;
    self.baseTag = tag;
    self.cellTag = tag;

    for (UIView *v in _buttonArea.subviews) [v removeFromSuperview];

    NSMutableArray *buttons = [NSMutableArray array];
    // 原包模板：每个工具按钮带 SF Symbol 图标（图4 证据）。
    NSDictionary *iconNames = @{@"命令及属性":@"chevron.left.forwardslash.chevron.right",
                                @"常用颜色":@"paintpalette",
                                @"填充颜色":@"paintbrush",
                                @"视频教程":@"play.square",
                                @"通用图标":@"photo.on.rectangle"};
    for (NSInteger i = 0; i < (NSInteger)titles.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        NSString *title = titles[i];
        // 原包模板（图2）：白色 12pt 小图标在文字左侧，不撑大按钮。
        if (@available(iOS 13.0, *)) {
            UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration
                configurationWithPointSize:12.0 weight:UIImageSymbolWeightMedium];
            UIImage *icon = [UIImage systemImageNamed:iconNames[title] ?: @"wrench"
                                     withConfiguration:config];
            if (icon) {
                // 原版按钮图标与文字同色（深色可见）；白色图标在浅灰底上不可见。
                b.tintColor = [UIColor labelColor];
                [b setImage:[icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                    forState:UIControlStateNormal];
                b.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3);
            }
        }
        [b setTitle:title forState:UIControlStateNormal];
        [b setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
        b.backgroundColor = [self bc_buttonColor];
        b.layer.cornerRadius = 10.0;
        // tag = baseTag + 序号；actions 序号 == titles 序号（action 名由控制器按 tag 取）
        b.tag = tag + i;
        [b addTarget:self action:@selector(buttonTapped:)
            forControlEvents:UIControlEventTouchUpInside];
        [_buttonArea addSubview:b];
        [buttons addObject:b];
    }
    self.toolButtons = buttons;

    [self setNeedsLayout];
}

- (void)buttonTapped:(UIButton *)sender {
    if (self.eventTarget == nil || self.eventAction == NULL) return;
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [self.eventTarget performSelector:self.eventAction withObject:sender];
    #pragma clang diagnostic pop
}

- (void)textViewDidChange:(UITextView *)textView {
    self.currentCode = textView.text ?: @"";
    // 代码变化通过 tag 回调
    if (self.eventTarget != nil && self.eventAction != NULL) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [self.eventTarget performSelector:self.eventAction withObject:self];
        #pragma clang diagnostic pop
    }
}

/// 按给定宽度算需要的高度（含代码文字 + 按钮区 + 内边距）
+ (CGFloat)heightForCode:(NSString *)code width:(CGFloat)width {
    CGFloat cardW = width - BCCardSideMargin * 2.0;
    CGFloat textW = cardW - BCCardInnerPadding * 2.0;
    if (textW < 60.0) textW = 60.0;

    CGFloat buttonsH = 84.0;
    if (code == nil) {
        // 原版版式：纯按钮卡片（时间代码按钮组独立板块）。
        return buttonsH + 24.0;
    }

    NSString *text = code.length > 0 ? code : @" ";
    CGRect bounds = [text boundingRectWithSize:CGSizeMake(textW, CGFLOAT_MAX)
                                       options:NSStringDrawingUsesLineFragmentOrigin
                                    attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:17.0]}
                                       context:nil];
    CGFloat textH = ceil(bounds.size.height) + 8.0;
    // 原版截图实测：代码编辑框最小高 84pt（单行时代码区保持原版高度）。
    if (textH < 84.0) textH = 84.0;

    // 原版：时间代码卡片不再内嵌按钮，代码文本独立撑高。
    return textH + 24.0;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.eventTarget = nil;
    self.eventAction = NULL;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self bc_hideSystemSeparator];

    CGFloat width = CGRectGetWidth(self.contentView.bounds);
    CGFloat height = CGRectGetHeight(self.contentView.bounds);
    if (width < 1.0 || height < 1.0) return;

    CGFloat cardInset = BCCardSideMargin;
    CGRect card = CGRectMake(cardInset, 0.0, width - cardInset * 2.0, height);
    self.cardView.frame = card;
    self.cardView.layer.cornerRadius = BCCardCornerRadius;

    CGFloat pad = BCCardInnerPadding;
    BOOL buttonsOnly = _textView.hidden;
    CGFloat buttonsH = 84.0;
    if (!buttonsOnly) {
        // 原版：代码卡片只有代码文本，无按钮区。buttonArea 即使无按钮也不能
        // 留在 textView 之上占底部 84pt——它会拦截触摸，导致代码无法手动填写。
        self.textView.frame = CGRectMake(card.origin.x + pad, 12.0,
                                         CGRectGetWidth(card) - pad * 2.0,
                                         height - 24.0);
        self.buttonArea.frame = CGRectZero;
        self.buttonArea.hidden = YES;
        [self bringSubviewToFront:self.textView];
    } else {
        self.buttonArea.hidden = NO;
        self.buttonArea.frame = CGRectMake(card.origin.x + pad, 12.0,
                                           CGRectGetWidth(card) - pad * 2.0,
                                           buttonsH);
    }

    [self layoutToolButtons];
}

/// 5 个按钮按 3 + 2 排列，第二行两个各占一半宽
- (void)layoutToolButtons {
    NSInteger count = self.toolButtons.count;
    if (count == 0) return;

    CGFloat areaW = CGRectGetWidth(self.buttonArea.bounds);
    CGFloat areaH = CGRectGetHeight(self.buttonArea.bounds);
    CGFloat gap = 8.0;
    CGFloat rowH = 34.0;
    CGFloat rowGap = 8.0;

    NSInteger firstRow = MIN(count, 3);
    CGFloat w1 = (areaW - gap * (firstRow - 1)) / firstRow;
    for (NSInteger i = 0; i < firstRow; i++) {
        UIButton *b = self.toolButtons[i];
        b.frame = CGRectMake(i * (w1 + gap), 0.0, w1, rowH);
    }

    NSInteger rest = count - firstRow;
    if (rest > 0) {
        CGFloat w2 = (areaW - gap * (rest - 1)) / rest;
        for (NSInteger i = 0; i < rest; i++) {
            UIButton *b = self.toolButtons[firstRow + i];
            b.frame = CGRectMake(i * (w2 + gap), rowH + rowGap, w2, rowH);
        }
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            self.cardView.backgroundColor = [self bc_cardColor];
            for (UIButton *b in self.toolButtons) b.backgroundColor = [self bc_buttonColor];
        }
    }
}

@end

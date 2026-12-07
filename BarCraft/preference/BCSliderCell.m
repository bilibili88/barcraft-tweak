// ============================================================
// BCSliderCell - 数值滑块行
// ============================================================

#import "BCSliderCell.h"
#import "BCPreferencesKit.h"

@interface BCSliderCell ()

@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *leftButton;
@property (nonatomic, strong) UISlider *slider;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UIButton *rightButton;
@property (nonatomic, strong) UIView *separatorLine;
@property (nonatomic, assign) BOOL roundsTop;
@property (nonatomic, assign) BOOL roundsBottom;

@property (nonatomic, assign) CGFloat minValue;
@property (nonatomic, assign) CGFloat maxValue;
@property (nonatomic, assign) CGFloat stepValue;
@property (nonatomic, assign, readwrite) CGFloat currentValue;
@property (nonatomic, weak) id eventTarget;
@property (nonatomic, assign) SEL eventAction;

@end

@implementation BCSliderCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self == nil) return nil;

    UIView *clear = [[UIView alloc] initWithFrame:CGRectZero];
    clear.backgroundColor = [UIColor clearColor];
    self.backgroundView = clear;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.clipsToBounds = NO;
    self.contentView.clipsToBounds = NO;

    self.textLabel.hidden = YES;

    _cardView = [[UIView alloc] initWithFrame:CGRectZero];
    _cardView.backgroundColor = [self bc_cardColor];
    _cardView.layer.cornerRadius = BCCardCornerRadius;
    if (@available(iOS 13.0, *)) {
        _cardView.layer.cornerCurve = kCACornerCurveContinuous;
    }
    _roundsTop = YES;
    _roundsBottom = YES;
    [self.contentView addSubview:_cardView];

    // 行间细分隔线：和 BCCardCell 完全相同的细淡发丝线
    _separatorLine = [[UIView alloc] initWithFrame:CGRectZero];
    _separatorLine.backgroundColor = [self bc_separatorColor];
    _separatorLine.hidden = YES;
    [self.contentView addSubview:_separatorLine];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:16.0];
    _titleLabel.textColor = [UIColor labelColor];
    [self.contentView addSubview:_titleLabel];

    _leftButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _leftButton.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    [_leftButton setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    _leftButton.layer.cornerRadius = 6.0;
    _leftButton.backgroundColor = [self bc_buttonColor];
    [_leftButton addTarget:self
                    action:@selector(stepTapped:)
          forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_leftButton];

    _slider = [[UISlider alloc] initWithFrame:CGRectZero];
    [_slider addTarget:self
                action:@selector(sliderChanged:)
      forControlEvents:UIControlEventValueChanged];
    if (@available(iOS 13.0, *)) {
        _slider.tintColor = [UIColor systemBlueColor];
    }
    [self.contentView addSubview:_slider];

    _valueLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _valueLabel.font = [UIFont systemFontOfSize:14.0];
    _valueLabel.textColor = [UIColor labelColor];
    _valueLabel.textAlignment = NSTextAlignmentCenter;
    [self.contentView addSubview:_valueLabel];

    _rightButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _rightButton.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold];
    [_rightButton setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    _rightButton.layer.cornerRadius = 6.0;
    _rightButton.backgroundColor = [self bc_buttonColor];
    [_rightButton addTarget:self
                     action:@selector(stepTapped:)
           forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_rightButton];

    _minValue = 0.0;
    _maxValue = 100.0;
    _stepValue = 1.0;
    return self;
}

- (UIColor *)bc_separatorColor {
    if (@available(iOS 13.0, *)) {
        return self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.10]
            : [UIColor colorWithWhite:0.0 alpha:0.08];
    }
    return [UIColor colorWithWhite:0.0 alpha:0.08];
}

- (CGFloat)bc_hairline {
    CGFloat scale = [UIScreen mainScreen].scale;
    return scale > 0.0 ? (1.0 / scale) : (1.0 / 3.0);
}

- (UIColor *)bc_cardColor {
    if (@available(iOS 13.0, *)) return [UIColor secondarySystemGroupedBackgroundColor];
    return [UIColor whiteColor];
}

- (UIColor *)bc_buttonColor {
    if (@available(iOS 13.0, *)) return [UIColor systemGray5Color];
    return [UIColor colorWithWhite:0.9 alpha:1.0];
}

- (void)applyTitle:(NSString *)title
             value:(CGFloat)value
               min:(CGFloat)min
               max:(CGFloat)max
              step:(CGFloat)step
       leftSymbol:(NSString *)leftSymbol
      rightSymbol:(NSString *)rightSymbol
            target:(id)target
            action:(SEL)action
               tag:(NSInteger)tag {
    self.titleLabel.text = title;

    self.minValue = min;
    self.maxValue = max < min ? min : max;
    self.stepValue = step > 0.0 ? step : 1.0;
    self.currentValue = MAX(min, MIN(value, self.maxValue));

    self.slider.minimumValue = min;
    self.slider.maximumValue = self.maxValue;
    self.slider.value = self.currentValue;
    self.slider.tag = tag;
    self.leftButton.tag = tag;
    self.rightButton.tag = tag;

    [self.leftButton setTitle:leftSymbol forState:UIControlStateNormal];
    self.leftButton.hidden = (leftSymbol.length == 0);
    [self.rightButton setTitle:rightSymbol forState:UIControlStateNormal];
    self.rightButton.hidden = (rightSymbol.length == 0);

    self.eventTarget = target;
    self.eventAction = action;

    [self updateValueLabel];
    [self setNeedsLayout];
}

- (void)updateValueLabel {
    self.valueLabel.text = [NSString stringWithFormat:@"%.1f", self.currentValue];
}

- (void)sliderChanged:(UISlider *)sender {
    self.currentValue = sender.value;
    [self updateValueLabel];
    [self sendEvent];
}

- (void)stepTapped:(UIButton *)sender {
    CGFloat delta = (sender == self.leftButton) ? -self.stepValue : self.stepValue;
    CGFloat next = self.currentValue + delta;
    next = MAX(self.minValue, MIN(next, self.maxValue));
    self.currentValue = next;
    self.slider.value = next;
    [self updateValueLabel];
    [self sendEvent];
}

- (void)sendEvent {
    if (self.eventTarget == nil || self.eventAction == NULL) return;
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [self.eventTarget performSelector:self.eventAction withObject:self];
    #pragma clang diagnostic pop
}

/// 隐藏系统原生满宽分隔线，只保留自绘的缩进淡线
- (void)bc_hideSystemSeparator {
    for (UIView *view in self.subviews) {
        if (![view isKindOfClass:[UIImageView class]]) continue;
        if (CGRectGetHeight(view.frame) <= 1.5 && CGRectGetWidth(view.frame) > 40.0) {
            view.hidden = YES;
        }
    }
}

- (void)setCardRoundsTop:(BOOL)roundsTop bottom:(BOOL)roundsBottom {
    self.roundsTop = roundsTop;
    self.roundsBottom = roundsBottom;
    [self setNeedsLayout];
}

- (void)setShowsSeparator:(BOOL)shows {
    self.separatorLine.hidden = !shows;
    [self setNeedsLayout];
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.eventTarget = nil;
    self.eventAction = NULL;
    self.titleLabel.text = nil;
    self.separatorLine.hidden = YES;
    self.roundsTop = YES;
    self.roundsBottom = YES;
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
    if (@available(iOS 11.0, *)) {
        if (self.roundsTop && self.roundsBottom) {
            self.cardView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner |
                                                kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        } else if (self.roundsTop) {
            self.cardView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        } else if (self.roundsBottom) {
            self.cardView.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        } else {
            self.cardView.layer.maskedCorners = 0;
        }
    }

    // 左右对称贯通，1 物理像素细淡线
    if (!self.separatorLine.hidden) {
        CGFloat lineLeft = card.origin.x + BCCardInnerPadding;
        CGFloat lineRight = CGRectGetMaxX(card) - BCCardRightPadding;
        CGFloat lineH = [self bc_hairline];
        self.separatorLine.frame = CGRectMake(lineLeft, height - lineH,
                                              lineRight - lineLeft, lineH);
    }

    CGFloat pad = BCCardInnerPadding;
    CGFloat innerLeft = card.origin.x + pad;
    CGFloat innerRight = CGRectGetMaxX(card) - BCCardRightPadding;

    // 标题行：卡片内顶部
    self.titleLabel.frame = CGRectMake(innerLeft, 8.0, CGRectGetWidth(card) - pad - BCCardRightPadding, 22.0);

    // 控件行：标题下方
    CGFloat controlY = 36.0;
    CGFloat buttonW = 34.0;
    CGFloat buttonH = 30.0;
    CGFloat valueW = 44.0;
    CGFloat gap = 10.0;

    CGFloat x = innerLeft;
    if (!self.leftButton.hidden) {
        self.leftButton.frame = CGRectMake(x, controlY, buttonW, buttonH);
        x += buttonW + gap;
    }

    CGFloat valueX = self.rightButton.hidden ? innerRight - valueW : innerRight - valueW - gap - buttonW;
    CGFloat sliderW = valueX - gap - x;
    if (sliderW < 40.0) sliderW = 40.0;
    self.slider.frame = CGRectMake(x, controlY, sliderW, buttonH);
    self.valueLabel.frame = CGRectMake(valueX, controlY, valueW, buttonH);

    if (!self.rightButton.hidden) {
        self.rightButton.frame = CGRectMake(innerRight - buttonW, controlY, buttonW, buttonH);
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            self.cardView.backgroundColor = [self bc_cardColor];
            self.separatorLine.backgroundColor = [self bc_separatorColor];
            self.leftButton.backgroundColor = [self bc_buttonColor];
            self.rightButton.backgroundColor = [self bc_buttonColor];
        }
    }
}

@end

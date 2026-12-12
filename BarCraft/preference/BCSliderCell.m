// ============================================================
// BCSliderCell - 数值滑块行
// ============================================================

#import "BCSliderCell.h"
#import <math.h>
#import "BCPreferencesKit.h"

__attribute__((used)) static const char BCSliderAdaptiveLabelMarker[] =
    "BCSliderCell: adaptive value label width";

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
@property (nonatomic, strong) UIImpactFeedbackGenerator *feedback;
@property (nonatomic, copy) NSString *lastFeedbackValue;
@property (nonatomic, strong) NSTimer *repeatTimer;
@property (nonatomic, weak) UIButton *repeatButton;
@property (nonatomic, assign) BOOL suppressRelease;
@property (nonatomic, assign) CGFloat valueLabelWidth;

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

    // 行间细分隔线（贯通整行、很淡）
    _separatorLine = [[UIView alloc] initWithFrame:CGRectZero];
    if (@available(iOS 13.0, *)) {
        _separatorLine.backgroundColor = [[UIColor separatorColor] colorWithAlphaComponent:0.5];
    } else {
        _separatorLine.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.06];
    }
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

    for (UIButton *button in @[_leftButton, _rightButton]) {
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(stepHeld:)];
        [button addGestureRecognizer:hold];
    }
    UITapGestureRecognizer *precise = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(preciseInput:)];
    precise.numberOfTapsRequired = 2;
    precise.cancelsTouchesInView = NO;
    [self.contentView addGestureRecognizer:precise];
    _minValue = 0.0;
    _maxValue = 100.0;
    _stepValue = 1.0;
    _valueLabelWidth = 44.0;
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
    self.tag = tag;
    self.slider.tag = tag;
    self.leftButton.tag = tag;
    self.rightButton.tag = tag;

    [self.leftButton setTitle:leftSymbol forState:UIControlStateNormal];
    self.leftButton.hidden = (leftSymbol.length == 0);
    [self.rightButton setTitle:rightSymbol forState:UIControlStateNormal];
    self.rightButton.hidden = (rightSymbol.length == 0);

    self.eventTarget = target;
    self.eventAction = action;

    self.lastFeedbackValue = [NSString stringWithFormat:@"%.1f", self.currentValue];
    [self updateValueLabel];
    [self setNeedsLayout];
}

- (void)updateValueLabel {
    // 整数步进显示整数（与 NiceBarX 一致），小数步进才显示一位小数。
    // 数值标签宽度按实际文字测量，避免 -50pt / 428pt 被截成 "-50..."。
    NSString *number;
    if (fabs(self.currentValue - round(self.currentValue)) < 0.0005) {
        number = [NSString stringWithFormat:@"%.0f", self.currentValue];
    } else {
        number = [NSString stringWithFormat:@"%.1f", self.currentValue];
    }
    NSString *text = [NSString stringWithFormat:@"%@%@", number, self.unitSuffix ?: @""];
    self.valueLabel.text = text;

    CGFloat fitted = ceil([text sizeWithAttributes:@{NSFontAttributeName: self.valueLabel.font}].width) + 14.0;
    self.valueLabelWidth = MAX(44.0, MIN(96.0, fitted));
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}

- (void)emitValueFeedback {
    // NiceBarX valueChanged: 0x17a3a4-0x17a404：格式化数值变化才触发 style=3。
    NSString *formatted = [NSString stringWithFormat:@"%.1f", self.currentValue];
    if ([formatted isEqualToString:self.lastFeedbackValue]) return;
    self.lastFeedbackValue = formatted;
    if (!self.feedback) self.feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleSoft];
    [self.feedback prepare];
    [self.feedback impactOccurred];
}

- (void)preciseInput:(UITapGestureRecognizer *)gesture {
    // 原包 doubletaps: 0x17d8e4，空文本框显示当前值placeholder；确认后回到valueChanged:。
    UIResponder *responder = self;
    while (responder && ![responder isKindOfClass:UIViewController.class]) responder = responder.nextResponder;
    UIViewController *host = (UIViewController *)responder;
    if (!host || host.presentedViewController) return;
    [self.repeatTimer invalidate]; self.repeatTimer = nil;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"精确输入" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = [NSString stringWithFormat:@"%.1f", self.currentValue];
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *input = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!input.length) return;
        NSScanner *scanner = [NSScanner scannerWithString:input];
        double value = 0;
        if (![scanner scanDouble:&value] || !scanner.isAtEnd || !isfinite(value)) return;
        self.slider.value = MAX(self.minValue, MIN(value, self.maxValue));
        [self sliderChanged:self.slider];
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)sliderChanged:(UISlider *)sender {
    self.currentValue = round(sender.value * 10.0) / 10.0;
    [self updateValueLabel];
    [self emitValueFeedback];
    [self sendEvent];
}

- (void)stepHeld:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.repeatButton = (UIButton *)gesture.view;
        [self stepTapped:self.repeatButton];
        __weak typeof(self) weakSelf = self;
        self.repeatTimer = [NSTimer timerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
            BCSliderCell *cell = weakSelf;
            if (!cell) { [timer invalidate]; return; }
            [cell stepTapped:cell.repeatButton];
        }];
        [[NSRunLoop mainRunLoop] addTimer:self.repeatTimer forMode:NSRunLoopCommonModes];
    } else if (gesture.state != UIGestureRecognizerStateChanged) {
        [self.repeatTimer invalidate];
        self.repeatTimer = nil;
        self.repeatButton = nil;
    }
}

- (void)stepTapped:(UIButton *)sender {
    CGFloat delta = (sender == self.leftButton) ? -self.stepValue : self.stepValue;
    CGFloat next = self.currentValue + delta;
    next = MAX(self.minValue, MIN(next, self.maxValue));
    self.currentValue = next;
    self.slider.value = next;
    [self updateValueLabel];
    [self emitValueFeedback];
    [self sendEvent];
}

- (void)sendEvent {
    if (self.eventTarget == nil || self.eventAction == NULL) return;
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [self.eventTarget performSelector:self.eventAction withObject:self];
    #pragma clang diagnostic pop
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
    [self.repeatTimer invalidate];
    self.repeatTimer = nil;
    self.repeatButton = nil;
    self.lastFeedbackValue = nil;
    self.valueLabelWidth = 44.0;
    self.eventTarget = nil;
    self.eventAction = NULL;
    self.titleLabel.text = nil;
    self.separatorLine.hidden = YES;
    self.roundsTop = YES;
    self.roundsBottom = YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];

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

    // 分隔线贯通整行
    if (!self.separatorLine.hidden) {
        CGFloat lineLeft = card.origin.x + BCCardInnerPadding;
        CGFloat lineRight = CGRectGetMaxX(card) - BCCardSideMargin;
        self.separatorLine.frame = CGRectMake(lineLeft, height - 0.5, lineRight - lineLeft, 0.5);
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
    CGFloat valueW = self.valueLabelWidth > 0.0 ? self.valueLabelWidth : 44.0;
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
            self.leftButton.backgroundColor = [self bc_buttonColor];
            self.rightButton.backgroundColor = [self bc_buttonColor];
        }
    }
}

@end

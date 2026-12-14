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
@property (nonatomic, strong) UIView *referenceContainer;
@property (nonatomic, strong) UILabel *referenceDetail;
@property (nonatomic, copy) NSArray<NSLayoutConstraint *> *referenceConstraints;

// 原包复合控件：双滑块与比例行。保留单滑块实现给其它设置页使用。
@property (nonatomic, assign) BOOL dualMode;
@property (nonatomic, assign) BOOL ratioMode;
@property (nonatomic, assign, readwrite) NSInteger componentIndex;
@property (nonatomic, assign, readwrite) CGPoint currentPoint;
@property (nonatomic, strong) UILabel *title2Label;
@property (nonatomic, strong) UIButton *left2Button;
@property (nonatomic, strong) UISlider *slider2;
@property (nonatomic, strong) UILabel *value2Label;
@property (nonatomic, strong) UIButton *right2Button;
@property (nonatomic, assign) CGFloat minValue2;
@property (nonatomic, assign) CGFloat maxValue2;
@property (nonatomic, assign) CGFloat stepValue2;
@property (nonatomic, strong) UITextField *ratioField;
@property (nonatomic, strong) UILabel *ratioDetailLabel;
@property (nonatomic, weak) id ratioTextTarget;
@property (nonatomic, assign) SEL ratioTextAction;
@property (nonatomic, copy, readwrite) NSString *ratioText;
@property (nonatomic, assign) CGFloat ratioValueWidth;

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

- (void)ensureCompositeViews {
    if (!self.title2Label) {
        self.title2Label = [[UILabel alloc] initWithFrame:CGRectZero];
        self.title2Label.font = [UIFont systemFontOfSize:12.0];
        self.title2Label.textColor = [UIColor secondaryLabelColor];
        [self.contentView addSubview:self.title2Label];

        self.left2Button = [UIButton buttonWithType:UIButtonTypeSystem];
        self.left2Button.titleLabel.font = [UIFont systemFontOfSize:15.0];
        [self.left2Button setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
        [self.left2Button addTarget:self action:@selector(stepTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:self.left2Button];

        self.slider2 = [[UISlider alloc] initWithFrame:CGRectZero];
        [self.slider2 addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
        if (@available(iOS 13.0, *)) self.slider2.tintColor = [UIColor systemBlueColor];
        [self.contentView addSubview:self.slider2];

        self.value2Label = [[UILabel alloc] initWithFrame:CGRectZero];
        self.value2Label.font = [UIFont fontWithName:@"Helvetica" size:10.0] ?: [UIFont systemFontOfSize:10.0];
        self.value2Label.textColor = [UIColor labelColor];
        self.value2Label.textAlignment = NSTextAlignmentRight;
        [self.contentView addSubview:self.value2Label];

        self.right2Button = [UIButton buttonWithType:UIButtonTypeSystem];
        self.right2Button.titleLabel.font = [UIFont systemFontOfSize:15.0];
        [self.right2Button setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
        [self.right2Button addTarget:self action:@selector(stepTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:self.right2Button];

        for (UIButton *button in @[self.left2Button, self.right2Button]) {
            UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(stepHeld:)];
            [button addGestureRecognizer:hold];
        }
    }
    if (!self.ratioField) {
        self.ratioField = [[UITextField alloc] initWithFrame:CGRectZero];
        self.ratioField.font = [UIFont systemFontOfSize:16.0];
        self.ratioField.textColor = [UIColor labelColor];
        self.ratioField.textAlignment = NSTextAlignmentCenter;
        self.ratioField.borderStyle = UITextBorderStyleNone;
        self.ratioField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        self.ratioField.autocorrectionType = UITextAutocorrectionTypeNo;
        self.ratioField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
        self.ratioField.clearButtonMode = UITextFieldViewModeWhileEditing;
        [self.ratioField addTarget:self action:@selector(ratioTextChanged:) forControlEvents:UIControlEventEditingDidEndOnExit];
        [self.ratioField addTarget:self action:@selector(ratioTextEditingEnded:) forControlEvents:UIControlEventEditingDidEnd];
        [self.contentView addSubview:self.ratioField];

        self.ratioDetailLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        self.ratioDetailLabel.font = [UIFont systemFontOfSize:12.0];
        self.ratioDetailLabel.textColor = [UIColor secondaryLabelColor];
        [self.contentView addSubview:self.ratioDetailLabel];
    }
}

- (void)bc_applyReferenceControlStyle {
    self.titleLabel.font = [UIFont systemFontOfSize:12.0];
    self.titleLabel.textColor = [UIColor secondaryLabelColor];
    self.valueLabel.font = [UIFont fontWithName:@"Helvetica" size:10.0] ?: [UIFont systemFontOfSize:10.0];
    self.valueLabel.textColor = [UIColor labelColor];
    self.valueLabel.textAlignment = NSTextAlignmentRight;
    self.leftButton.titleLabel.font = [UIFont systemFontOfSize:15.0];
    self.rightButton.titleLabel.font = [UIFont systemFontOfSize:15.0];
    self.leftButton.backgroundColor = UIColor.clearColor;
    self.rightButton.backgroundColor = UIColor.clearColor;
    if (@available(iOS 13.0, *)) {
        self.slider.minimumTrackTintColor = UIColor.systemBlueColor;
        self.slider.maximumTrackTintColor = UIColor.systemGray3Color;
        self.slider2.minimumTrackTintColor = UIColor.systemBlueColor;
        self.slider2.maximumTrackTintColor = UIColor.systemGray3Color;
    }
    NSBundle *bundle = [NSBundle bundleForClass:self.class];
    UIImage *thumb = [UIImage imageNamed:@"bc_time_reference_thumb" inBundle:bundle compatibleWithTraitCollection:self.traitCollection];
    if (thumb) {
        [self.slider setThumbImage:thumb forState:UIControlStateNormal];
        [self.slider2 setThumbImage:thumb forState:UIControlStateNormal];
    }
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


- (void)applyXYTitle:(NSString *)title
               point:(CGPoint)point
                 min:(CGFloat)min
                 max:(CGFloat)max
                step:(CGFloat)step
      leftSymbolOne:(NSString *)leftOne
     rightSymbolOne:(NSString *)rightOne
      leftSymbolTwo:(NSString *)leftTwo
     rightSymbolTwo:(NSString *)rightTwo
              target:(id)target
              action:(SEL)action
                 tag:(NSInteger)tag {
    [self ensureCompositeViews];
    self.referenceTimeAppearance = NO;
    self.dualMode = YES;
    self.ratioMode = NO;
    self.unitSuffix = nil;
    for (UIView *view in @[self.title2Label, self.left2Button, self.slider2,
                           self.value2Label, self.right2Button]) view.hidden = NO;
    self.ratioField.hidden = YES;
    self.ratioDetailLabel.hidden = YES;
    [self bc_applyReferenceControlStyle];
    self.title2Label.font = [UIFont systemFontOfSize:12.0];
    self.title2Label.textColor = [UIColor secondaryLabelColor];
    self.value2Label.font = [UIFont fontWithName:@"Helvetica" size:10.0] ?: [UIFont systemFontOfSize:10.0];
    self.value2Label.textAlignment = NSTextAlignmentRight;
    self.left2Button.backgroundColor = UIColor.clearColor;
    self.right2Button.backgroundColor = UIColor.clearColor;

    self.titleLabel.text = title;
    self.title2Label.text = @"Y";
    self.minValue = min;
    self.maxValue = max < min ? min : max;
    self.stepValue = step > 0.0 ? step : 1.0;
    self.minValue2 = min;
    self.maxValue2 = self.maxValue;
    self.stepValue2 = self.stepValue;
    self.currentPoint = CGPointMake(MAX(min, MIN(point.x, self.maxValue)),
                                    MAX(min, MIN(point.y, self.maxValue)));
    self.currentValue = self.currentPoint.x;
    self.slider.minimumValue = min;
    self.slider.maximumValue = self.maxValue;
    self.slider.value = self.currentPoint.x;
    self.slider2.minimumValue = min;
    self.slider2.maximumValue = self.maxValue;
    self.slider2.value = self.currentPoint.y;

    [self.leftButton setTitle:leftOne forState:UIControlStateNormal];
    [self.rightButton setTitle:rightOne forState:UIControlStateNormal];
    [self.left2Button setTitle:leftTwo forState:UIControlStateNormal];
    [self.right2Button setTitle:rightTwo forState:UIControlStateNormal];
    self.leftButton.hidden = leftOne.length == 0;
    self.rightButton.hidden = rightOne.length == 0;
    self.left2Button.hidden = leftTwo.length == 0;
    self.right2Button.hidden = rightTwo.length == 0;

    self.eventTarget = target;
    self.eventAction = action;
    self.tag = tag;
    for (UIView *view in @[self.slider, self.leftButton, self.rightButton,
                           self.slider2, self.left2Button, self.right2Button]) view.tag = tag;
    [self bc_updateCompositeValueLabels];
    [self setNeedsLayout];
}

- (void)applyRatioValue:(CGFloat)value
                   ratio:(NSString *)ratio
                     min:(CGFloat)min
                     max:(CGFloat)max
                    step:(CGFloat)step
                  detail:(NSString *)detail
                  target:(id)target
                  action:(SEL)action
             textAction:(SEL)textAction
                    tag:(NSInteger)tag {
    [self ensureCompositeViews];
    self.dualMode = NO;
    self.ratioMode = YES;
    self.referenceTimeAppearance = NO;
    [self bc_applyReferenceControlStyle];
    self.title2Label.hidden = YES;
    self.slider2.hidden = YES;
    self.value2Label.hidden = YES;
    self.left2Button.hidden = YES;
    self.right2Button.hidden = YES;
    self.ratioField.hidden = NO;
    self.ratioDetailLabel.hidden = NO;
    self.ratioDetailLabel.text = detail;
    self.ratioText = ratio.length ? ratio : @"1.0:1.0";
    self.ratioField.text = self.ratioText;
    self.ratioField.placeholder = @"1.0:1.0";
    self.ratioTextTarget = target;
    self.ratioTextAction = textAction;

    self.titleLabel.text = @"比例";
    self.minValue = min;
    self.maxValue = max < min ? min : max;
    self.stepValue = step > 0.0 ? step : 1.0;
    self.currentValue = MAX(min, MIN(value, self.maxValue));
    self.slider.minimumValue = min;
    self.slider.maximumValue = self.maxValue;
    self.slider.value = self.currentValue;
    [self.leftButton setTitle:@"-" forState:UIControlStateNormal];
    [self.rightButton setTitle:@"+" forState:UIControlStateNormal];
    self.unitSuffix = @"%";
    self.eventTarget = target;
    self.eventAction = action;
    self.tag = tag;
    for (UIView *view in @[self.slider, self.leftButton, self.rightButton, self.ratioField]) view.tag = tag;
    [self updateValueLabel];
    [self setNeedsLayout];
}

- (void)bc_updateCompositeValueLabels {
    NSString *one = [NSString stringWithFormat:@"%.1f", self.currentPoint.x];
    NSString *two = [NSString stringWithFormat:@"%.1f", self.currentPoint.y];
    self.valueLabel.text = one;
    self.value2Label.text = two;
    CGFloat w1 = ceil([one sizeWithAttributes:@{NSFontAttributeName:self.valueLabel.font}].width) + 12.0;
    CGFloat w2 = ceil([two sizeWithAttributes:@{NSFontAttributeName:self.value2Label.font}].width) + 12.0;
    _valueLabelWidth = MAX(38.0, MIN(72.0, w1));
    _ratioValueWidth = MAX(38.0, MIN(72.0, w2));
}

// Verified original typography: title/detail system 12, numeric label Helvetica 10,
// button system 15. Original thumb asset is loaded from the supplied reference deb.
- (void)setReferenceTimeAppearance:(BOOL)enabled {
    if (_referenceTimeAppearance==enabled) return;
    _referenceTimeAppearance=enabled;
    NSArray *views=@[self.titleLabel,self.leftButton,self.slider,self.valueLabel,self.rightButton];
    if (enabled) {
        if (!self.referenceContainer) {
            self.referenceContainer=[UIView new];
            self.referenceDetail=[UILabel new];
            self.referenceDetail.font=[UIFont systemFontOfSize:12];
            self.referenceDetail.translatesAutoresizingMaskIntoConstraints=NO;
            [self.referenceContainer addSubview:self.referenceDetail];
            [self.cardView addSubview:self.referenceContainer];
        }
        for (UIView *view in views) {
            [view removeFromSuperview];
            view.translatesAutoresizingMaskIntoConstraints=NO;
            [self.referenceContainer addSubview:view];
        }
        self.referenceContainer.hidden=NO;
        self.titleLabel.font=[UIFont systemFontOfSize:12];
        self.valueLabel.font=[UIFont fontWithName:@"Helvetica" size:10] ?: [UIFont systemFontOfSize:10];
        self.valueLabel.textAlignment=NSTextAlignmentRight;
        self.leftButton.titleLabel.font=[UIFont systemFontOfSize:15];
        self.rightButton.titleLabel.font=[UIFont systemFontOfSize:15];
        self.titleLabel.textColor=UIColor.secondaryLabelColor;
        self.leftButton.backgroundColor=UIColor.clearColor;
        self.rightButton.backgroundColor=UIColor.clearColor;
        self.slider.minimumTrackTintColor=UIColor.systemGrayColor;
        self.slider.maximumTrackTintColor=UIColor.systemGray3Color;
        NSBundle *bundle=[NSBundle bundleForClass:self.class];
        UIImage *thumb=[UIImage imageNamed:@"bc_time_reference_thumb" inBundle:bundle compatibleWithTraitCollection:self.traitCollection];
        if (thumb) [self.slider setThumbImage:thumb forState:UIControlStateNormal];
        if (!self.referenceConstraints) {
            NSDictionary *items=@{@"titleLabel":self.titleLabel,@"leftbutton":self.leftButton,
                @"slider":self.slider,@"tipLabel":self.valueLabel,@"rightbutton":self.rightButton,
                @"detailLabel":self.referenceDetail};
            NSMutableArray *constraints=[NSMutableArray array];
            // Reference VFL literals at 0x20ec08 / 0x20ec28 / 0x20ec48 / 0x20ec88.
            for (NSString *format in @[@"H:|[leftbutton]-2-[slider]-2-[tipLabel]-2-[rightbutton]|",
                @"V:|-5-[titleLabel]-5-[leftbutton]-2-[detailLabel]-5-|",
                @"H:|[titleLabel]|",@"H:|[detailLabel]|"]) {
                [constraints addObjectsFromArray:[NSLayoutConstraint constraintsWithVisualFormat:format options:0 metrics:nil views:items]];
            }
            [constraints addObjectsFromArray:@[
                [self.leftButton.heightAnchor constraintEqualToConstant:20],
                [self.leftButton.widthAnchor constraintEqualToConstant:20],
                [self.rightButton.widthAnchor constraintEqualToConstant:20],
                [self.rightButton.heightAnchor constraintEqualToAnchor:self.leftButton.heightAnchor],
                [self.rightButton.centerYAnchor constraintEqualToAnchor:self.leftButton.centerYAnchor],
                [self.slider.centerYAnchor constraintEqualToAnchor:self.leftButton.centerYAnchor],
                [self.slider.heightAnchor constraintEqualToConstant:20],
                [self.valueLabel.centerYAnchor constraintEqualToAnchor:self.leftButton.centerYAnchor],
                [self.referenceDetail.heightAnchor constraintEqualToConstant:0]
            ]];
            [self.valueLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            [self.valueLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
            self.referenceConstraints=constraints;
        }
        [NSLayoutConstraint activateConstraints:self.referenceConstraints];
    } else {
        [NSLayoutConstraint deactivateConstraints:self.referenceConstraints];
        self.referenceContainer.hidden=YES;
        for (UIView *view in views) {
            [view removeFromSuperview];
            view.translatesAutoresizingMaskIntoConstraints=YES;
            [self.contentView addSubview:view];
        }
        self.titleLabel.font=[UIFont systemFontOfSize:16];
        self.titleLabel.textColor=UIColor.labelColor;
        self.valueLabel.font=[UIFont systemFontOfSize:14];
        self.valueLabel.textAlignment=NSTextAlignmentCenter;
        self.leftButton.titleLabel.font=[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        self.rightButton.titleLabel.font=[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        self.leftButton.backgroundColor=[self bc_buttonColor];
        self.rightButton.backgroundColor=[self bc_buttonColor];
        self.slider.minimumTrackTintColor=nil;
        self.slider.maximumTrackTintColor=nil;
        [self.slider setThumbImage:nil forState:UIControlStateNormal];
    }
    [self updateValueLabel];
    [self setNeedsLayout];
}

- (void)updateValueLabel {
    // 整数步进显示整数（与 NiceBarX 一致），小数步进才显示一位小数。
    // 数值标签宽度按实际文字测量，避免 -50pt / 428pt 被截成 "-50..."。
    NSString *number;
    if (self.referenceTimeAppearance) {
        number=[NSString stringWithFormat:@"%.1f",self.currentValue];
    } else if (self.ratioMode) {
        number=[NSString stringWithFormat:@"%.0f",self.currentValue];
    } else if (fabs(self.currentValue - round(self.currentValue)) < 0.0005) {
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
    BOOL second = self.dualMode && [gesture locationInView:self.contentView].y >= 48.0;
    CGFloat current = second ? self.currentPoint.y : self.currentValue;
    UISlider *inputSlider = second ? self.slider2 : self.slider;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"精确输入" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = [NSString stringWithFormat:@"%.1f", current];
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
        inputSlider.value = MAX(inputSlider.minimumValue, MIN(value, inputSlider.maximumValue));
        [self sliderChanged:inputSlider];
    }]];
    [host presentViewController:alert animated:YES completion:nil];
}

- (void)sliderChanged:(UISlider *)sender {
    CGFloat value = round(sender.value * 10.0) / 10.0;
    if (self.dualMode && sender == self.slider2) {
        self.currentPoint = CGPointMake(self.currentPoint.x, value);
        self.componentIndex = 2;
        [self bc_updateCompositeValueLabels];
    } else {
        self.currentValue = value;
        if (self.dualMode) {
            self.currentPoint = CGPointMake(value, self.currentPoint.y);
            [self bc_updateCompositeValueLabels];
        } else {
            [self updateValueLabel];
        }
        self.componentIndex = 1;
    }
    [self emitValueFeedback];
    [self sendEvent];
}

- (void)ratioTextChanged:(UITextField *)sender {
    self.ratioText = sender.text;
    self.componentIndex = 3;
    if (self.ratioTextTarget && self.ratioTextAction) {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
        [self.ratioTextTarget performSelector:self.ratioTextAction withObject:self];
        #pragma clang diagnostic pop
    }
}

- (void)ratioTextEditingEnded:(UITextField *)sender {
    [self ratioTextChanged:sender];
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
    BOOL second = self.dualMode && (sender == self.left2Button || sender == self.right2Button);
    CGFloat delta = (sender == self.leftButton || sender == self.left2Button) ? -self.stepValue : self.stepValue;
    if (second) {
        CGFloat next = MAX(self.minValue2, MIN(self.currentPoint.y + delta, self.maxValue2));
        self.currentPoint = CGPointMake(self.currentPoint.x, next);
        self.slider2.value = next;
        self.componentIndex = 2;
        [self bc_updateCompositeValueLabels];
    } else if (self.dualMode) {
        CGFloat next = MAX(self.minValue, MIN(self.currentPoint.x + delta, self.maxValue));
        self.currentPoint = CGPointMake(next, self.currentPoint.y);
        self.currentValue = next;
        self.slider.value = next;
        self.componentIndex = 1;
        [self bc_updateCompositeValueLabels];
    } else {
        CGFloat next = MAX(self.minValue, MIN(self.currentValue + delta, self.maxValue));
        self.currentValue = next;
        self.slider.value = next;
        self.componentIndex = 1;
        [self updateValueLabel];
    }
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
    self.referenceTimeAppearance=NO;
    self.dualMode = NO;
    self.ratioMode = NO;
    self.componentIndex = 0;
    self.currentPoint = CGPointZero;
    self.title2Label.hidden = YES;
    self.left2Button.hidden = YES;
    self.slider2.hidden = YES;
    self.value2Label.hidden = YES;
    self.right2Button.hidden = YES;
    self.ratioField.hidden = YES;
    self.ratioDetailLabel.hidden = YES;
    self.ratioField.text = nil;
    self.ratioText = nil;
    self.ratioTextTarget = nil;
    self.ratioTextAction = NULL;
    self.ratioValueWidth = 44.0;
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

    if (self.dualMode || self.ratioMode) {
        CGFloat pad = BCCardInnerPadding;
        CGFloat innerLeft = card.origin.x + pad;
        CGFloat innerRight = CGRectGetMaxX(card) - BCCardRightPadding;
        CGFloat buttonW = 20.0;
        CGFloat gap = 4.0;
        CGFloat valueW = self.valueLabelWidth > 0.0 ? self.valueLabelWidth : 44.0;

        if (self.dualMode) {
            self.titleLabel.frame = CGRectMake(innerLeft, 5.0, CGRectGetWidth(card) - pad - BCCardRightPadding, 15.0);
            self.title2Label.frame = CGRectMake(innerLeft, 50.0, CGRectGetWidth(self.titleLabel.frame), 15.0);
            CGFloat valueX = innerRight - valueW - gap - buttonW;
            CGFloat sliderX = innerLeft + buttonW + gap;
            CGFloat sliderW = MAX(30.0, valueX - gap - sliderX);
            self.leftButton.frame = CGRectMake(innerLeft, 23.0, buttonW, 20.0);
            self.slider.frame = CGRectMake(sliderX, 23.0, sliderW, 20.0);
            self.valueLabel.frame = CGRectMake(valueX, 23.0, valueW, 20.0);
            self.rightButton.frame = CGRectMake(innerRight - buttonW, 23.0, buttonW, 20.0);
            self.left2Button.frame = CGRectMake(innerLeft, 68.0, buttonW, 20.0);
            self.slider2.frame = CGRectMake(sliderX, 68.0, sliderW, 20.0);
            self.value2Label.frame = CGRectMake(valueX, 68.0, valueW, 20.0);
            self.right2Button.frame = CGRectMake(innerRight - buttonW, 68.0, buttonW, 20.0);
            return;
        }

        self.titleLabel.frame = CGRectMake(innerLeft, 5.0, CGRectGetWidth(card) - pad - BCCardRightPadding, 15.0);
        CGFloat fieldW = 70.0;
        self.ratioField.frame = CGRectMake(innerLeft, 25.0, fieldW, 20.0);
        CGFloat leftX = innerLeft + fieldW + gap;
        CGFloat valueX = innerRight - valueW - gap - buttonW;
        CGFloat sliderX = leftX + buttonW + gap;
        CGFloat sliderW = MAX(30.0, valueX - gap - sliderX);
        self.leftButton.frame = CGRectMake(leftX, 25.0, buttonW, 20.0);
        self.slider.frame = CGRectMake(sliderX, 25.0, sliderW, 20.0);
        self.valueLabel.frame = CGRectMake(valueX, 25.0, valueW, 20.0);
        self.rightButton.frame = CGRectMake(innerRight - buttonW, 25.0, buttonW, 20.0);
        self.ratioDetailLabel.frame = CGRectMake(innerLeft, 52.0,
                                                  CGRectGetWidth(self.titleLabel.frame), 16.0);
        return;
    }

    if (self.referenceTimeAppearance) {
        CGFloat inset=BCCardInnerPadding;
        self.referenceContainer.frame=CGRectMake(inset,0,MAX(0,card.size.width-2*inset),height);
        [self.referenceContainer layoutIfNeeded];
        return;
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
            self.leftButton.backgroundColor = self.referenceTimeAppearance ? UIColor.clearColor : [self bc_buttonColor];
            self.rightButton.backgroundColor = self.referenceTimeAppearance ? UIColor.clearColor : [self bc_buttonColor];
        }
    }
}

@end

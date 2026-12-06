#import "BCCardCell.h"

@interface BCCardCell ()

@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UILabel *chevronLabel;
@property (nonatomic, strong) UIView *rightAccessoryView;
@property (nonatomic, assign) BOOL centered;

@end

@implementation BCCardCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _cardView = [[UIView alloc] initWithFrame:CGRectZero];
        _cardView.backgroundColor = [UIColor whiteColor];
        _cardView.layer.cornerRadius = 12.0;
        _cardView.layer.shadowColor = [UIColor blackColor].CGColor;
        _cardView.layer.shadowOpacity = 0.06;
        _cardView.layer.shadowOffset = CGSizeMake(0, 1);
        _cardView.layer.shadowRadius = 4.0;
        [self.contentView addSubview:_cardView];

        _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.layer.cornerRadius = 7.0;
        _iconView.clipsToBounds = YES;
        [_cardView addSubview:_iconView];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        _titleLabel.textColor = [UIColor blackColor];
        _titleLabel.numberOfLines = 1;
        [_cardView addSubview:_titleLabel];

        _detailLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _detailLabel.font = [UIFont systemFontOfSize:12.5];
        _detailLabel.textColor = [UIColor colorWithWhite:0.60 alpha:1.0];
        _detailLabel.numberOfLines = 2;
        [_cardView addSubview:_detailLabel];

        _chevronLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _chevronLabel.text = @"›";
        _chevronLabel.font = [UIFont systemFontOfSize:26 weight:UIFontWeightLight];
        _chevronLabel.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
        _chevronLabel.textAlignment = NSTextAlignmentCenter;
        [_cardView addSubview:_chevronLabel];
    }
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.iconView.image = nil;
    self.iconView.hidden = NO;
    self.detailLabel.text = nil;
    self.detailLabel.hidden = NO;
    self.titleLabel.textColor = [UIColor blackColor];
    self.titleLabel.textAlignment = NSTextAlignmentLeft;
    self.chevronLabel.hidden = NO;
    self.centered = NO;
    [self setRightAccessoryView:nil];
}

- (void)setCardIcon:(UIImage *)image title:(NSString *)title detail:(NSString *)detail {
    self.centered = NO;
    self.iconView.image = image;
    self.iconView.hidden = (image == nil);
    self.titleLabel.text = title;
    self.titleLabel.textColor = [UIColor blackColor];
    self.titleLabel.textAlignment = NSTextAlignmentLeft;
    self.detailLabel.text = detail;
    self.detailLabel.hidden = (detail.length == 0);
    self.chevronLabel.hidden = NO;
    [self setNeedsLayout];
}

- (void)setShowsChevron:(BOOL)shows {
    self.chevronLabel.hidden = !shows || self.centered || self.rightAccessoryView != nil;
    [self setNeedsLayout];
}

- (void)setCenteredButtonTitle:(NSString *)title {
    self.centered = YES;
    self.iconView.hidden = YES;
    self.detailLabel.hidden = YES;
    self.chevronLabel.hidden = YES;
    self.titleLabel.text = title;
    self.titleLabel.textColor = [UIColor systemBlueColor];
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    [self setRightAccessoryView:nil];
    [self setNeedsLayout];
}

- (void)setRightAccessoryView:(UIView *)view {
    if (_rightAccessoryView != view) {
        [_rightAccessoryView removeFromSuperview];
        _rightAccessoryView = view;
        if (view != nil) {
            [_cardView addSubview:view];
        }
    }
    self.chevronLabel.hidden = (view != nil) || self.centered;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.contentView.bounds.size.width;
    CGFloat height = self.contentView.bounds.size.height;
    CGFloat cardX = 16.0;
    CGFloat cardY = 6.0;
    CGFloat cardW = width - 32.0;
    CGFloat cardH = height - 12.0;
    if (cardW < 40) return;

    self.cardView.frame = CGRectMake(cardX, cardY, cardW, cardH);

    if (self.centered) {
        self.titleLabel.frame = CGRectMake(10, 0, cardW - 20, cardH);
        return;
    }

    self.iconView.frame = CGRectMake(14, (cardH - 26) / 2.0, 26, 26);

    CGFloat rightW = 26.0;
    CGFloat rightH = 30.0;
    if (self.rightAccessoryView != nil) {
        CGSize intrinsic = [self.rightAccessoryView intrinsicContentSize];
        rightW = intrinsic.width > 0 ? intrinsic.width : CGRectGetWidth(self.rightAccessoryView.frame);
        rightH = intrinsic.height > 0 ? intrinsic.height : CGRectGetHeight(self.rightAccessoryView.frame);
        if (rightW <= 0) rightW = 100;
        if (rightH <= 0) rightH = 30;
        if (rightW > 150) rightW = 150;
        self.rightAccessoryView.frame = CGRectMake(cardW - rightW - 14,
                                                   (cardH - rightH) / 2.0,
                                                   rightW, rightH);
    } else {
        self.chevronLabel.frame = CGRectMake(cardW - 34, (cardH - 28) / 2.0, 20, 28);
    }

    CGFloat textX = 52.0;
    CGFloat textW = cardW - textX - rightW - 30.0;
    if (textW < 40) textW = 40;

    self.titleLabel.frame = CGRectMake(textX, 11, textW, 22);
    self.detailLabel.frame = CGRectMake(textX, 35, textW, cardH - 43);
}

@end

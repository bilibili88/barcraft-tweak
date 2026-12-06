// ============================================================
// BCCardCell - 设置面板的卡片行（全部自绘，不用系统 textLabel）
// ============================================================

#import "BCCardCell.h"
#import "BCPreferencesKit.h"

@interface BCCardCell ()

@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *emojiLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UIImageView *chevronView;
/// 纯文字行（底部信息卡 / 按钮行）用的整行标签
@property (nonatomic, strong) UILabel *plainLabel;
@property (nonatomic, strong) UIView *accessoryContainer;
/// 纯文字行模式：整行只有 plainLabel
@property (nonatomic, assign) BOOL plainRowMode;

@end

@implementation BCCardCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self == nil) return nil;

    // 分组样式下 cell 背景交给 UITableView 画成白色圆角卡片，这里保持透明。
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    // 系统自带的文字标签不用，全部自绘
    self.textLabel.hidden = YES;
    self.detailTextLabel.hidden = YES;

    _iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _iconView.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:_iconView];

    // 彩色 emoji 用系统字形渲染，任何机型、任何分辨率都是清晰的
    _emojiLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _emojiLabel.font = [UIFont systemFontOfSize:24.0];
    _emojiLabel.textAlignment = NSTextAlignmentCenter;
    _emojiLabel.hidden = YES;
    [self.contentView addSubview:_emojiLabel];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:17.0];
    _titleLabel.textColor = [UIColor labelColor];
    _titleLabel.numberOfLines = 1;
    // 长标题（例如「系统图标,运营商,蜂窝,WIFI显示设置」）自动缩小，避免被截断
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumScaleFactor = 0.78;
    [self.contentView addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.font = [UIFont systemFontOfSize:13.0];
    _subtitleLabel.textColor = [UIColor secondaryLabelColor];
    _subtitleLabel.numberOfLines = 2;
    [self.contentView addSubview:_subtitleLabel];

    UIImageSymbolConfiguration *chevronConfig =
        [UIImageSymbolConfiguration configurationWithPointSize:13.0
                                                        weight:UIImageSymbolWeightSemibold];
    UIImage *chevronImage = [UIImage systemImageNamed:@"chevron.right"
                                    withConfiguration:chevronConfig];
    _chevronView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _chevronView.image = [chevronImage imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    _chevronView.tintColor = [UIColor tertiaryLabelColor];
    _chevronView.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:_chevronView];

    _plainLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _plainLabel.font = [UIFont systemFontOfSize:16.0];
    _plainLabel.textColor = [UIColor labelColor];
    _plainLabel.hidden = YES;
    [self.contentView addSubview:_plainLabel];

    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];

    self.plainRowMode = NO;
    self.plainLabel.hidden = YES;
    self.plainLabel.text = nil;

    self.iconView.image = nil;
    self.iconView.hidden = YES;

    self.emojiLabel.text = nil;
    self.emojiLabel.hidden = YES;

    self.titleLabel.text = nil;
    self.titleLabel.textAlignment = NSTextAlignmentLeft;
    self.titleLabel.textColor = [UIColor labelColor];

    self.subtitleLabel.text = nil;
    self.subtitleLabel.hidden = YES;

    self.chevronView.hidden = YES;

    [self setAccessoryContainer:nil];
}

#pragma mark - 内容

- (void)applyIcon:(UIImage *)icon
             emoji:(NSString *)emoji
             title:(NSString *)title
          subtitle:(NSString *)subtitle
           chevron:(BOOL)chevron
      accessoryView:(UIView *)accessory {
    self.plainRowMode = NO;
    self.plainLabel.hidden = YES;

    self.iconView.image = icon;
    self.iconView.hidden = (icon == nil);

    self.emojiLabel.text = emoji;
    self.emojiLabel.hidden = (emoji.length == 0);

    self.titleLabel.text = title;
    self.titleLabel.textAlignment = NSTextAlignmentLeft;
    self.titleLabel.textColor = [UIColor labelColor];

    self.subtitleLabel.text = subtitle;
    self.subtitleLabel.hidden = (subtitle.length == 0);

    self.chevronView.hidden = !chevron;

    [self setAccessoryContainer:accessory];
    [self setNeedsLayout];
}

- (void)applyText:(NSString *)text centered:(BOOL)centered accent:(BOOL)accent {
    self.plainRowMode = YES;

    self.iconView.image = nil;
    self.iconView.hidden = YES;
    self.emojiLabel.text = nil;
    self.emojiLabel.hidden = YES;
    self.titleLabel.text = nil;
    self.subtitleLabel.text = nil;
    self.subtitleLabel.hidden = YES;
    self.chevronView.hidden = YES;

    [self setAccessoryContainer:nil];

    self.plainLabel.hidden = NO;
    self.plainLabel.text = text;
    self.plainLabel.textAlignment = centered ? NSTextAlignmentCenter : NSTextAlignmentLeft;
    self.plainLabel.textColor = accent ? [UIColor systemBlueColor] : [UIColor labelColor];
    [self setNeedsLayout];
}

- (void)setAccessoryContainer:(UIView *)view {
    if (_accessoryContainer == view) return;
    [_accessoryContainer removeFromSuperview];
    _accessoryContainer = view;
    if (view != nil) {
        [self.contentView addSubview:view];
    }
}

#pragma mark - 布局

- (void)layoutSubviews {
    [super layoutSubviews];

    CGRect bounds = self.contentView.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);

    if (self.plainRowMode) {
        self.plainLabel.frame = CGRectMake(16.0, 0.0, width - 32.0, height);
        return;
    }

    BOOL hasIcon = !self.iconView.hidden;
    BOOL hasEmoji = !self.emojiLabel.hidden;

    if (hasIcon) {
        self.iconView.frame = CGRectMake(BCCardIconInset,
                                          (height - BCCardIconSize) / 2.0,
                                          BCCardIconSize, BCCardIconSize);
    }
    if (hasEmoji) {
        CGFloat emojiSize = 28.0;
        self.emojiLabel.frame = CGRectMake(BCCardIconInset - 1.0,
                                           (height - emojiSize) / 2.0,
                                           emojiSize, emojiSize);
    }

    CGFloat textLeft = (hasIcon || hasEmoji) ? BCCardTextInset : BCCardIconInset;

    // 右侧占用宽度：箭头 或 附件控件
    CGFloat rightUsed = 0.0;
    if (!self.chevronView.hidden) {
        rightUsed = 10.0;
        self.chevronView.frame = CGRectMake(width - BCCardChevronInset - rightUsed,
                                            (height - 16.0) / 2.0,
                                            rightUsed, 16.0);
    }

    if (self.accessoryContainer != nil) {
        CGSize intrinsic = [self.accessoryContainer intrinsicContentSize];
        CGFloat accessoryWidth = intrinsic.width > 0.0 ? intrinsic.width
                                                       : CGRectGetWidth(self.accessoryContainer.frame);
        CGFloat accessoryHeight = intrinsic.height > 0.0 ? intrinsic.height
                                                         : CGRectGetHeight(self.accessoryContainer.frame);
        if (accessoryWidth <= 0.0) accessoryWidth = 120.0;
        if (accessoryHeight <= 0.0) accessoryHeight = 30.0;
        if (accessoryWidth > 160.0) accessoryWidth = 160.0;
        self.accessoryContainer.frame = CGRectMake(width - accessoryWidth - BCCardChevronInset,
                                                   (height - accessoryHeight) / 2.0,
                                                   accessoryWidth, accessoryHeight);
        rightUsed = accessoryWidth + 8.0;
    }

    CGFloat textWidth = width - textLeft - BCCardChevronInset - rightUsed;
    if (textWidth < 40.0) textWidth = 40.0;

    if (self.subtitleLabel.hidden) {
        self.titleLabel.frame = CGRectMake(textLeft, 0.0, textWidth, height);
        self.subtitleLabel.frame = CGRectZero;
    } else {
        self.titleLabel.frame = CGRectMake(textLeft, height / 2.0 - 24.0, textWidth, 22.0);
        self.subtitleLabel.frame = CGRectMake(textLeft, height / 2.0 - 2.0, textWidth, 18.0);
    }
}

@end

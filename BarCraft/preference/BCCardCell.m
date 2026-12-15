// ============================================================
// BCCardCell - 设置面板的卡片行（全部自绘，不用系统 textLabel）
//
// 卡片外观完全自己画，不依赖 UITableView 的 section 样式：
//   - 系统给的是 UITableViewStyleGrouped，整块白底通栏，没有圆角没有边框
//   - UITableViewStyleInsetGrouped 才有圆角卡片，但 UITableView.style
//     是只读属性，运行时改不了
//   - 所以这里在 cell 里画：白色圆角卡片 + 0.5pt 细边框 + 柔和投影，
//     左右各留 16pt，页面底色涂成浅灰，和系统「设置」App 一模一样。
//
// 卡片连续性：同一 section 内多行时，第一行只圆上两角、最后一行只圆下两角，
// 中间行四个角都是直角，视觉上连成一整张卡片。
// ============================================================

#import "BCCardCell.h"
#import "BCPreferencesKit.h"

@interface BCCardCell ()

@property (nonatomic, strong) UIView *cardView;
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
/// 卡片内多行时的细分隔线
@property (nonatomic, strong) UIView *separatorLine;
/// 卡片上下两角是否圆角（中间行直角）
@property (nonatomic, assign) BOOL roundsTop;
@property (nonatomic, assign) BOOL roundsBottom;
/// 原包时间开关行：副标题紧贴标题
@property (nonatomic, assign) BOOL timeSwitchLayout;

@end

@implementation BCCardCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self == nil) return nil;

    // cell 背景全透明，露出下面表格的浅灰底色。
    // grouped 样式下系统会给每个 cell 挂一个白色 backgroundView（通栏白底），
    // 这里换成一个透明 view，把那层白底去掉，卡片才能浮在灰底上。
    UIView *clearBackground = [[UIView alloc] initWithFrame:CGRectZero];
    clearBackground.backgroundColor = [UIColor clearColor];
    self.backgroundView = clearBackground;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];

    // 不裁剪，卡片投影才能完整显示出来
    self.clipsToBounds = NO;
    self.contentView.clipsToBounds = NO;

    // 选中反馈自己做：系统的 selectedBackgroundView 是通栏灰条，
    // 跟卡片形状对不上。改成无高亮 + 卡片自身变色。
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    // 系统自带的文字标签不用，全部自绘
    self.textLabel.hidden = YES;
    self.detailTextLabel.hidden = YES;

    // 卡片容器：白色圆角 + 描边 + 投影
    _cardView = [[UIView alloc] initWithFrame:CGRectZero];
    _cardView.backgroundColor = [self bc_cardColor];
    if (@available(iOS 13.0, *)) {
        _cardView.layer.cornerCurve = kCACornerCurveContinuous;
    }
    // NiceBarX / iOS 设置 App 的卡片没有描边，纯白底 + 很淡的柔和阴影。
    // 之前 0.5pt 的深色描边在浅色背景下会显出一条「黑边」，和参考图不符，
    // 这里直接去掉 borderWidth，只保留柔和投影来把卡片和灰底分开。
    _cardView.layer.borderWidth = 0.0;
    _cardView.layer.shadowColor = [UIColor blackColor].CGColor;
    // Each cell draws one slice of a continuous card. Per-row shadows spill
    // over the next slice and create thick grey bands instead of separators.
    _cardView.layer.shadowOpacity = 0.0;
    _cardView.layer.shadowRadius = 0.0;
    _cardView.layer.shadowOffset = CGSizeZero;
    [self.contentView addSubview:_cardView];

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
    _titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightRegular];
    _titleLabel.textColor = [UIColor labelColor];
    _titleLabel.numberOfLines = 1;
    // 长标题（例如「系统图标,运营商,蜂窝,WIFI显示设置」）自动缩小，避免被截断
    _titleLabel.adjustsFontSizeToFitWidth = YES;
    _titleLabel.minimumScaleFactor = 0.8;
    [self.contentView addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.font = [UIFont systemFontOfSize:12.0];
    _subtitleLabel.textColor = [UIColor secondaryLabelColor];
    _subtitleLabel.numberOfLines = 0;
    _subtitleLabel.lineBreakMode = NSLineBreakByWordWrapping;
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

    // 卡片内多行时的细分隔线：贯通整行（从卡片左内边距到右边缘），
    // 颜色用很淡的灰（参考图几乎看不见），不再在附件控件前断开。
    _separatorLine = [[UIView alloc] initWithFrame:CGRectZero];
    _separatorLine.backgroundColor = [self bc_separatorColor];
    _separatorLine.hidden = YES;
    [self.contentView addSubview:_separatorLine];

    // 默认整行四个角都圆
    _roundsTop = YES;
    _roundsBottom = YES;

    return self;
}

/// 隐藏系统原生分隔线。
/// grouped/plain 表格会给每个 cell 塞一条满宽的 _UITableViewCellSeparatorView
/// （UIImageView，高 <= 1pt）。它和我们自绘的缩进淡线叠在一起，
/// 就是「下面几条线满了、还灰蒙蒙」的原因。只留自绘那一条。
- (void)bc_hideSystemSeparator {
    for (UIView *view in self.subviews) {
        if (![view isKindOfClass:[UIImageView class]]) continue;
        if (CGRectGetHeight(view.frame) <= 1.5 && CGRectGetWidth(view.frame) > 40.0) {
            view.hidden = YES;
        }
    }
}

/// 设置是否显示底部细分隔线
- (void)setShowsSeparator:(BOOL)showsSeparator {
    _separatorLine.hidden = !showsSeparator;
    [self setNeedsLayout];
}

/// 设置卡片上下两角是否圆角
- (void)setCardRoundsTop:(BOOL)roundsTop bottom:(BOOL)roundsBottom {
    _roundsTop = roundsTop;
    _roundsBottom = roundsBottom;
    [self setNeedsLayout];
}

/// 分隔线颜色：对齐参考图那种细淡灰线。
/// 系统 separatorColor 在浅色模式已有约 0.29 alpha，之前又叠了 0.5，
/// 渲染出来是 #C1C1C3 的深灰带；这里直接用固定极淡灰，深浅模式都只比
/// 卡片底色暗一档，不再出现前后两段明显的深灰。
- (UIColor *)bc_separatorColor {
    if (@available(iOS 13.0, *)) {
        return self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.10]
            : [UIColor colorWithWhite:0.0 alpha:0.08];
    }
    return [UIColor colorWithWhite:0.0 alpha:0.08];
}

/// 真正的 1 物理像素发丝线。写死 0.5pt 在 @2x 是 1px、@3x 是 1.5px，
/// 参考图那种细线在任何屏上都应该是 1 个物理像素。
- (CGFloat)bc_hairline {
    CGFloat scale = [UIScreen mainScreen].scale;
    return scale > 0.0 ? (1.0 / scale) : (1.0 / 3.0);
}

/// 当前主题下的卡片底色。
///
/// 用动态系统色 secondarySystemGroupedBackgroundColor：浅色模式是白、暗黑模式是深灰，
/// 系统会在 traitCollection 变化时自动重新解析，不需要手动重绘。
- (UIColor *)bc_cardColor {
    if (@available(iOS 13.0, *)) {
        return [UIColor secondarySystemGroupedBackgroundColor];
    }
    return [UIColor whiteColor];
}

/// 当前主题下的按下高亮色。
///
/// 之前写死 colorWithWhite:0.92（近白）：暗黑模式按下那一瞬间卡片变成白色，
/// 抬手才变回深灰，看起来就是「标题栏卡白一下」。
/// 改成系统动态色 systemGray5 / lightGray，两种模式都是「比底色稍亮一档」，
/// 按下不会再白得刺眼。
- (UIColor *)bc_highlightColor {
    if (@available(iOS 13.0, *)) {
        return [UIColor systemGray5Color];
    }
    return [UIColor lightGrayColor];
}

/// 按下时卡片变灰，抬手恢复 —— 系统默认的高亮是通栏灰条，跟卡片对不上
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    self.cardView.backgroundColor = highlighted
        ? [self bc_highlightColor]
        : [self bc_cardColor];
}

/// 系统切换深浅模式时重新取色，避免 cell 复用后残留旧主题的边框 / 高亮色
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    if (@available(iOS 13.0, *)) {
        if ([self.traitCollection hasDifferentColorAppearanceComparedToTraitCollection:previousTraitCollection]) {
            self.separatorLine.backgroundColor = [self bc_separatorColor];
            self.cardView.backgroundColor = [self bc_cardColor];
        }
    }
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

    // 分隔线由 cellForRowAtIndexPath 按行位置决定，回收时先清掉
    self.separatorLine.hidden = YES;

    self.roundsTop = YES;
    self.roundsBottom = YES;

    // 回收时恢复卡片底色：上一条如果处于高亮状态被复用，会带着高亮色显示
    self.cardView.backgroundColor = [self bc_cardColor];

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

+ (CGFloat)heightForSubtitle:(NSString *)subtitle width:(CGFloat)width hasIcon:(BOOL)hasIcon {
    if (!subtitle.length) return 40.0;
    CGFloat left = BCCardSideMargin + BCCardInnerPadding;
    if (hasIcon) left += BCCardIconSize + BCCardIconTextGap;
    CGFloat available = MAX(40.0, width - BCCardSideMargin - BCCardRightPadding - left);
    CGRect measured = [subtitle boundingRectWithSize:CGSizeMake(available, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
        attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:12.0]} context:nil];
    // 原包版式：说明文字紧贴标题，仅留 2pt 行距。
    return MAX(44.0, 32.0 + ceil(measured.size.height) + 8.0);
}

// Reference time switches: title then subtitle directly beneath it. Keep the
// subtitle's full measured width (it may wrap to two lines on narrow screens).
+ (CGFloat)heightForTimeSwitchSubtitle:(NSString *)subtitle width:(CGFloat)width {
    if (!subtitle.length) return 56.0;
    CGFloat left = BCCardSideMargin + BCCardInnerPadding;
    CGFloat right = BCCardRightPadding + 62.0; // space for the UISwitch
    CGFloat available = MAX(60.0, width - left - right);
    CGRect measured = [subtitle boundingRectWithSize:CGSizeMake(available, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
        attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:12.0]} context:nil];
    // 10pt title top + 22pt title + 1pt gap + subtitle + 10pt bottom
    return ceil(10.0 + 22.0 + 1.0 + MAX(18.0, measured.size.height) + 10.0);
}

- (void)setTimeSwitchLayout:(BOOL)enabled {
    if (_timeSwitchLayout == enabled) return;
    _timeSwitchLayout = enabled;
    // 原包偏好二进制字体常量：标题 17pt / 说明 12pt。
    self.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightRegular];
    self.subtitleLabel.font = [UIFont systemFontOfSize:12.0];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self bc_hideSystemSeparator];

    CGRect bounds = self.contentView.bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    // 控件和标题保持原来的46pt顶行，说明在下面使用整行宽度。
    CGFloat controlHeight = self.subtitleLabel.hidden ? height : 46.0;

    // 卡片本体：左右边距对齐 NiceBarX（更贴边、卡片更宽）
    CGFloat cardInset = BCCardSideMargin;
    CGRect cardFrame = CGRectMake(cardInset, 0.0, width - cardInset * 2.0, height);
    self.cardView.frame = cardFrame;

    // 圆角：只有上下两角或两角都圆，中间行保持直角让卡片连成一片
    CGFloat radius = BCCardCornerRadius;
    self.cardView.layer.cornerRadius = radius;
    if (@available(iOS 11.0, *)) {
        if (self.roundsTop && self.roundsBottom) {
            self.cardView.layer.maskedCorners = kCALayerMinXMinYCorner |
                                                kCALayerMaxXMinYCorner |
                                                kCALayerMinXMaxYCorner |
                                                kCALayerMaxXMaxYCorner;
        } else if (self.roundsTop) {
            self.cardView.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        } else if (self.roundsBottom) {
            self.cardView.layer.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
        } else {
            self.cardView.layer.maskedCorners = 0;
        }
    }

    // 文字区起点：卡片左内边距
    CGFloat textLeft = cardFrame.origin.x + BCCardInnerPadding;

    if (self.plainRowMode) {
        self.plainLabel.frame = CGRectMake(textLeft, 0.0,
                                            CGRectGetWidth(cardFrame) - BCCardInnerPadding * 2.0,
                                            height);
        if (!self.separatorLine.hidden) {
            // 左右都缩进到内边距，和图二一样与文字 / 附件两端对齐
            CGFloat lineLeft = cardFrame.origin.x + BCCardInnerPadding;
            CGFloat lineRight = CGRectGetMaxX(cardFrame) - BCCardInnerPadding;
            CGFloat lineH = [self bc_hairline];
            self.separatorLine.frame = CGRectMake(lineLeft, height - lineH,
                                                  lineRight - lineLeft, lineH);
        }
        return;
    }

    BOOL hasIcon = !self.iconView.hidden;
    BOOL hasEmoji = !self.emojiLabel.hidden;

    if (hasIcon) {
        self.iconView.frame = CGRectMake(textLeft,
                                          (controlHeight - BCCardIconSize) / 2.0,
                                          BCCardIconSize, BCCardIconSize);
    }
    if (hasEmoji) {
        CGFloat emojiSize = BCCardIconSize + 2.0;
        self.emojiLabel.frame = CGRectMake(textLeft - 1.0,
                                           (controlHeight - emojiSize) / 2.0,
                                           emojiSize, emojiSize);
    }

    // 有图标时，文字从图标右侧开始
    if (hasIcon || hasEmoji) {
        textLeft = textLeft + BCCardIconSize + BCCardIconTextGap;
    }

    // 将值文本和 chevron 作为同一右侧组合：文本贴近箭头但保留间距，
    // 只让组合的最右边缘对齐卡片内边距，避免长文字与箭头重叠。
    CGFloat rightUsed = 0.0;
    CGFloat accessoryWidth = 0.0;
    CGFloat accessoryHeight = 0.0;
    if (self.accessoryContainer != nil) {
        CGSize intrinsic = [self.accessoryContainer intrinsicContentSize];
        accessoryWidth = intrinsic.width > 0.0 ? intrinsic.width
                                               : CGRectGetWidth(self.accessoryContainer.frame);
        accessoryHeight = intrinsic.height > 0.0 ? intrinsic.height
                                                 : CGRectGetHeight(self.accessoryContainer.frame);
        if (accessoryWidth <= 0.0) accessoryWidth = 120.0;
        if (accessoryHeight <= 0.0) accessoryHeight = 30.0;
        // 原包值摘要（如 "按钮, 下拉, 屏幕锁定后"）完整显示不截断；
        // 上限放宽到 240，标题仍有 textWidth<40 的最小宽度保护不会被挤没
        if (accessoryWidth > 240.0) accessoryWidth = 240.0;
    }
    CGFloat chevronWidth = self.chevronView.hidden ? 0.0 : 8.0;
    CGFloat gap = (accessoryWidth > 0.0 && chevronWidth > 0.0) ? 8.0 : 0.0;
    CGFloat groupRight = CGRectGetMaxX(cardFrame) - BCCardRightPadding;
    // 原包时间开关：附件（开关）在整行垂直居中，而不是顶行 46pt 内居中。
    CGFloat accessoryBaseline = self.timeSwitchLayout ? height : controlHeight;
    if (chevronWidth > 0.0) {
        self.chevronView.frame = CGRectMake(groupRight - chevronWidth,
                                             (accessoryBaseline - 15.0) / 2.0,
                                             chevronWidth, 15.0);
    }
    if (accessoryWidth > 0.0) {
        CGFloat accessoryRight = groupRight - chevronWidth - gap;
        self.accessoryContainer.frame = CGRectMake(accessoryRight - accessoryWidth,
                                                    (accessoryBaseline - accessoryHeight) / 2.0,
                                                    accessoryWidth, accessoryHeight);
    }
    rightUsed = accessoryWidth + chevronWidth + gap;
    if (rightUsed > 0.0) rightUsed += 8.0;

    CGFloat textWidth = CGRectGetMaxX(cardFrame) - BCCardRightPadding - textLeft - rightUsed;
    if (textWidth < 40.0) textWidth = 40.0;

    if (self.timeSwitchLayout) {
        // 原包时间开关：标题在上，副标题紧贴其下，开关垂直居中。
        self.titleLabel.frame = CGRectMake(textLeft, 8.0, textWidth, 22.0);
        if (self.subtitleLabel.hidden) {
            self.subtitleLabel.frame = CGRectZero;
        } else {
            CGFloat subTop = 31.0;
            CGFloat subH = MAX(18.0, height - subTop - 8.0);
            // 副标题不能压到右侧开关：与 heightForTimeSwitchSubtitle 使用同一可用宽度。
            CGFloat subW = MAX(40.0, textWidth);
            self.subtitleLabel.frame = CGRectMake(textLeft, subTop, subW, subH);
        }
    } else if (self.subtitleLabel.hidden) {
        self.titleLabel.frame = CGRectMake(textLeft, 0.0, textWidth, height);
        self.subtitleLabel.frame = CGRectZero;
    } else {
        // 说明文字允许按实际内容换行；行高由 heightForSubtitle: 与此处同一字体测量。
        // 原包版式：解释词紧贴标题，不再留大空档。
        CGFloat subtitleTop = 32.0;
        CGFloat subtitleHeight = MAX(17.0, height - subtitleTop - 7.0);
        self.titleLabel.frame = CGRectMake(textLeft, 0.0, textWidth, 28.0);
        CGFloat subtitleWidth = MAX(textWidth, CGRectGetMaxX(cardFrame) - BCCardRightPadding - textLeft);
        self.subtitleLabel.frame = CGRectMake(textLeft, subtitleTop - 1.0, subtitleWidth, subtitleHeight);
    }

    // 分隔线使用统一的卡片内边距，确保首组多值行与开关行端点一致，
    // 不受右侧 value 文本长度或 chevron 显隐状态影响。
    if (!self.separatorLine.hidden) {
        CGFloat lineLeft = cardFrame.origin.x + BCCardInnerPadding;
        CGFloat lineRight = CGRectGetMaxX(cardFrame) - BCCardInnerPadding;
        CGFloat lineH = [self bc_hairline];
        self.separatorLine.frame = CGRectMake(lineLeft, height - lineH,
                                              lineRight - lineLeft, lineH);
    }
}

@end

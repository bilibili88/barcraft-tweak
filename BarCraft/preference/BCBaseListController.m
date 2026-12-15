// ============================================================
// BCBaseListController - 所有设置页的基类
//
// 表格内容完全自绘：
//   - 根页面：大标题 + 版本号 + 9 张分类卡片 + 卡片下方灰色说明 + 底部信息卡
//   - 子页面：分组标题 + 卡片行（开关 / 输入框 / 分段控件）
// ============================================================

#import "BCBaseListController.h"
#import "../BCTimePreferences.h"
#import "../BCTimeCompositePreferences.h"
#import "BCPreferencesKit.h"
#import "BCPaneModel.h"
#import "BCCardCell.h"
#import "BCSliderCell.h"
#import "BCCodeCell.h"
#import "BCFooterView.h"
#import <spawn.h>
#import <math.h>
#import <notify.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <CoreFoundation/CoreFoundation.h>

/// 附件控件 tag 基准值，用来把回调事件还原回具体的 row
static NSInteger const BCTagBase = 700000;

/// 偏好写完后通知 SpringBoard 里的 Hook 立即重绘。
/// Hook 侧 BCRegisterPrefsObserver 监听同名 Darwin 通知；面板以前从不发，
/// 导致「生效」只能靠 respring。发出后无需重启即可应用设置。
static void BCPostPrefsChanged(void) {
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.research.barcraft.prefs.changed"),
        NULL, NULL, YES);
}

// 常用颜色页：与原包 NBXColorListViewController 分离于设置表单。
@interface BCCommonColorController : UIViewController
@property (nonatomic, copy) void (^useColor)(NSString *hex);
@property (nonatomic, copy) NSString *initialColor;
@property (nonatomic, strong) UITextField *preview;
@property (nonatomic, strong) NSArray<UISlider *> *channels;
@property (nonatomic, strong) NSArray<UILabel *> *channelLabels;
@property (nonatomic, strong) UIStackView *palette;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *savedColors;
@property (nonatomic, assign) BOOL editingColors;
@end

@implementation BCCommonColorController
- (UIColor *)colorFromHex:(NSString *)hex {
    NSString *value = [[hex stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] uppercaseString];
    if ([value hasPrefix:@"#"]) value = [value substringFromIndex:1];
    if (value.length != 6 && value.length != 8) return nil;
    if ([value rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEF"] invertedSet]].location != NSNotFound) return nil;
    unsigned int bits = 0;
    if (![[NSScanner scannerWithString:value] scanHexInt:&bits]) return nil;
    CGFloat alpha = value.length == 8 ? ((bits >> 24) & 255) / 255.0 : 1.0;
    return [UIColor colorWithRed:((bits >> 16) & 255) / 255.0 green:((bits >> 8) & 255) / 255.0 blue:(bits & 255) / 255.0 alpha:alpha];
}
- (NSString *)currentHex {
    unsigned int a = lround(self.channels[0].value * 255.0);
    unsigned int r = lround(self.channels[1].value * 255.0);
    unsigned int g = lround(self.channels[2].value * 255.0);
    unsigned int b = lround(self.channels[3].value * 255.0);
    return a == 255 ? [NSString stringWithFormat:@"#%02X%02X%02X", r,g,b]
                    : [NSString stringWithFormat:@"#%02X%02X%02X%02X", a,r,g,b];
}
- (UIButton *)button:(NSString *)title action:(SEL)action icon:(NSString *)iconName {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    // 原包模板按钮（图2/图3）：白色小号 SF Symbol 图标在文字左侧。
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration
            configurationWithPointSize:13.0 weight:UIImageSymbolWeightMedium];
        UIImage *icon = [UIImage systemImageNamed:iconName withConfiguration:config];
        if (icon) {
            button.tintColor = UIColor.whiteColor;
            [button setImage:[icon imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate]
                    forState:UIControlStateNormal];
            button.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3);
        }
    }
    [button setTitle:title forState:UIControlStateNormal];
    button.backgroundColor = UIColor.systemGray5Color;
    button.layer.cornerRadius = 6;
    button.titleLabel.font = [UIFont systemFontOfSize:14];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"编辑" style:UIBarButtonItemStylePlain target:self action:@selector(editPalette)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"新增" style:UIBarButtonItemStylePlain target:self action:@selector(addColor)];
    NSArray *stored = [[[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite] arrayForKey:@"bc.commonColors"];
    self.savedColors = [NSMutableArray array];
    for (id entry in stored) if ([entry isKindOfClass:NSDictionary.class] && [self colorFromHex:entry[@"hex"]]) [self.savedColors addObject:entry];
    if (!stored) {
        NSArray *names = @[@"红色",@"橙色",@"橙红色",@"黄色",@"浅绿色",@"深青色",@"淡蓝色",@"蓝色",@"海军蓝",@"葡萄紫",@"紫色",@"粉红色",@"灰蓝色",@"灰绿色",@"灰棕色",@"红色(低电)",@"橙色(省电)",@"绿色(充电)",@"白色",@"黑色"];
        NSArray *hexes = @[@"#F1585E",@"#FF7B5C",@"#F7A144",@"#EBC000",@"#36C452",@"#00CAA6",@"#00C7DC",@"#00AEF6",@"#3C5DC2",@"#7F4ABE",@"#B570E2",@"#F483D1",@"#7D8994",@"#8C998E",@"#968884",@"#FF3B30",@"#FFCC00",@"#4CD964",@"#FFFFFF",@"#000000"];
        for (NSUInteger i=0; i<hexes.count; i++) [self.savedColors addObject:@{@"name":names[i],@"hex":hexes[i]}];
    }
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[[scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],[scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],[scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],[scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]]];
    UIStackView *content = [[UIStackView alloc] init];
    content.axis = UILayoutConstraintAxisVertical; content.spacing = 8; content.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:content];
    [NSLayoutConstraint activateConstraints:@[[content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:8],[content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20],[content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:8],[content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-8],[content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-16]]];
    self.preview = [[UITextField alloc] init]; self.preview.textAlignment = NSTextAlignmentCenter;
    self.preview.font = [UIFont systemFontOfSize:24]; self.preview.layer.cornerRadius = 6;
    self.preview.autocorrectionType = UITextAutocorrectionTypeNo; self.preview.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    [self.preview addTarget:self action:@selector(hexEdited) forControlEvents:UIControlEventEditingDidEnd];
    [content addArrangedSubview:self.preview]; [self.preview.heightAnchor constraintEqualToConstant:42].active = YES;
    UIStackView *actions = [[UIStackView alloc] init]; actions.spacing = 8; actions.distribution = UIStackViewDistributionFillEqually;
    NSArray *titles = @[@"复制",@"粘贴",@"保存",@"使用"];
    NSArray *icons = @[@"doc.on.doc",@"doc.on.clipboard",@"plus",@"checkmark"];
    NSArray *selectors = @[@"copyColor",@"pasteColor",@"saveColor",@"applyColor"];
    for (NSUInteger i=0; i<titles.count; i++)
        [actions addArrangedSubview:[self button:titles[i] action:NSSelectorFromString(selectors[i]) icon:icons[i]]];
    [content addArrangedSubview:actions]; [actions.heightAnchor constraintEqualToConstant:38].active = YES;
    NSMutableArray *sliders = [NSMutableArray array], *labels = [NSMutableArray array];
    for (NSString *name in @[@"A",@"R",@"G",@"B"]) {
        UIStackView *row = [[UIStackView alloc] init]; row.spacing = 8; row.alignment = UIStackViewAlignmentCenter;
        UILabel *title = [[UILabel alloc] init]; title.text = name; [title.widthAnchor constraintEqualToConstant:18].active = YES;
        UISlider *slider = [[UISlider alloc] init]; slider.minimumValue = 0; slider.maximumValue = 1;
        [slider addTarget:self action:@selector(channelsChanged) forControlEvents:UIControlEventValueChanged];
        UILabel *number = [[UILabel alloc] init]; number.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold]; number.textAlignment = NSTextAlignmentRight;
        [number.widthAnchor constraintEqualToConstant:45].active = YES;
        [row addArrangedSubview:title]; [row addArrangedSubview:slider]; [row addArrangedSubview:number];
        [content addArrangedSubview:row]; [row.heightAnchor constraintEqualToConstant:32].active = YES;
        [sliders addObject:slider]; [labels addObject:number];
    }
    self.channels = sliders; self.channelLabels = labels;
    self.palette = [[UIStackView alloc] init]; self.palette.axis = UILayoutConstraintAxisVertical; self.palette.spacing = 10;
    [content addArrangedSubview:self.palette];
    [self selectHex:self.initialColor ?: @"#CDCDCD"];
    [self rebuildPalette];
}
- (void)selectHex:(NSString *)hex {
    UIColor *color = [self colorFromHex:hex]; if (!color) return;
    CGFloat r,g,b,a; if (![color getRed:&r green:&g blue:&b alpha:&a]) return;
    NSArray *values = @[@(a),@(r),@(g),@(b)];
    for (NSUInteger i=0; i<4; i++) self.channels[i].value = [values[i] floatValue];
    [self channelsChanged];
}
- (void)channelsChanged {
    NSString *hex = [self currentHex]; self.preview.text = hex; self.preview.backgroundColor = [self colorFromHex:hex];
    CGFloat luminance = self.channels[1].value * 0.299 + self.channels[2].value * 0.587 + self.channels[3].value * 0.114;
    self.preview.textColor = luminance > 0.7 ? UIColor.blackColor : UIColor.whiteColor;
    for (NSUInteger i=0; i<4; i++) self.channelLabels[i].text = i == 0 ? [NSString stringWithFormat:@"%.0f",self.channels[i].value*100] : [NSString stringWithFormat:@"%.2f",self.channels[i].value];
}
- (void)hexEdited { [self selectHex:self.preview.text]; [self channelsChanged]; }
- (void)copyColor { UIPasteboard.generalPasteboard.string = [self currentHex]; }
- (void)pasteColor { [self selectHex:UIPasteboard.generalPasteboard.string]; }
- (void)persistPalette {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite];
    [d setObject:self.savedColors forKey:@"bc.commonColors"]; [d synchronize];
}
- (void)saveColor {
    NSString *hex = [self currentHex];
    for (NSDictionary *entry in self.savedColors) if ([entry[@"hex"] isEqualToString:hex]) return;
    [self.savedColors addObject:@{@"name":@"自定义",@"hex":hex}]; [self persistPalette]; [self rebuildPalette];
}
- (void)addColor {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"新增颜色" message:@"输入 #RRGGBB 或 #AARRGGBB" preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = @"名称"; }];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.text = [self currentHex]; }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *hex = [alert.textFields[1].text uppercaseString]; if (![self colorFromHex:hex]) return;
        [self.savedColors addObject:@{@"name":alert.textFields[0].text.length ? alert.textFields[0].text : @"自定义",@"hex":hex}];
        [self persistPalette]; [self rebuildPalette];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)editPalette { self.editingColors = !self.editingColors; self.navigationItem.leftBarButtonItem.title = self.editingColors ? @"完成" : @"编辑"; [self rebuildPalette]; }
- (void)paletteTapped:(UIButton *)button {
    if ((NSUInteger)button.tag >= self.savedColors.count) return;
    if (self.editingColors) { [self.savedColors removeObjectAtIndex:button.tag]; [self persistPalette]; [self rebuildPalette]; }
    else [self selectHex:self.savedColors[button.tag][@"hex"]];
}
- (void)rebuildPalette {
    for (UIView *view in self.palette.arrangedSubviews) { [self.palette removeArrangedSubview:view]; [view removeFromSuperview]; }
    for (NSUInteger start=0; start<self.savedColors.count; start+=4) {
        UIStackView *row = [[UIStackView alloc] init]; row.spacing = 10; row.distribution = UIStackViewDistributionFillEqually;
        for (NSUInteger i=start; i<start+4; i++) {
            if (i>=self.savedColors.count) { [row addArrangedSubview:[[UIView alloc] init]]; continue; }
            NSDictionary *entry = self.savedColors[i]; UIButton *button = [self button:@"" action:@selector(paletteTapped:) icon:nil];
            [button setTitle:[NSString stringWithFormat:@"%@%@\n%@", self.editingColors ? @"删除 " : @"", entry[@"name"], entry[@"hex"]] forState:UIControlStateNormal];
            button.titleLabel.numberOfLines = 2; button.titleLabel.textAlignment = NSTextAlignmentCenter; button.titleLabel.font = [UIFont systemFontOfSize:12];
            button.backgroundColor = [self colorFromHex:entry[@"hex"]];
            [button setTitleColor:[entry[@"hex"] isEqualToString:@"#FFFFFF"] ? UIColor.blackColor : UIColor.whiteColor forState:UIControlStateNormal];
            button.tag = i; [row addArrangedSubview:button];
        }
        [self.palette addArrangedSubview:row]; [row.heightAnchor constraintEqualToConstant:42].active = YES;
    }
}
- (void)applyColor {
    [self hexEdited]; NSString *hex = [self currentHex]; if (self.useColor) self.useColor(hex);
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

// Native anchored popover, including on iPhone (no bottom action sheet).
@interface BCCompactMenuController : UIViewController
@property (nonatomic, copy) void (^selectionHandler)(NSInteger index);
@end

@implementation BCCompactMenuController
- (void)viewDidLoad {
    [super viewDidLoad];
    UIColor *background = [UIColor colorWithRed:0.263 green:0.302 blue:0.329 alpha:1.0];
    self.view.backgroundColor = background;
    // Match NiceBarX compact menu: about 124pt wide, 52pt per row.
    self.preferredContentSize = CGSizeMake(124.0, 104.0);
    NSArray<NSString *> *titles = @[@"安全注销", @"更新日志"];
    for (NSUInteger index = 0; index < titles.count; index++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [button setTitle:titles[index] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
        button.tag = index;
        [button addTarget:self action:@selector(selectItem:) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:button];
        [NSLayoutConstraint activateConstraints:@[
            [button.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
            [button.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
            [button.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:index * 52.0],
            [button.heightAnchor constraintEqualToConstant:52.0]
        ]];
    }
    UIView *line = [[UIView alloc] init];
    line.translatesAutoresizingMaskIntoConstraints = NO;
    line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.24];
    [self.view addSubview:line];
    [NSLayoutConstraint activateConstraints:@[
        [line.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [line.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [line.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:52.0],
        [line.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale]
    ]];
}
- (void)selectItem:(UIButton *)sender {
    NSInteger index = sender.tag;
    void (^handler)(NSInteger) = self.selectionHandler;
    [self dismissViewControllerAnimated:YES completion:^{
        if (handler) handler(index);
    }];
}
@end

// Compact custom menu matching the reference: small radius, small arrow, no system popover chrome.
@interface BCCompactMenuView : UIView
@property (nonatomic, copy) void (^selectionHandler)(NSInteger index);
@property (nonatomic, strong) UIView *panel;
@end

@implementation BCCompactMenuView
- (instancetype)initWithAnchorRect:(CGRect)anchorRect {
    self = [super initWithFrame:[UIScreen mainScreen].bounds];
    if (self == nil) return nil;
    self.backgroundColor = [UIColor clearColor];
    UIColor *bg = [UIColor colorWithRed:0.263 green:0.302 blue:0.329 alpha:1.0];

    // Geometry read from NiceBarX's KxMenu implementation:
    // titleFont 16pt, menuItemMarginY 12pt, cornerRadius 6pt, arrowSize 10x6,
    // horizontal padding 20pt -> width 4*16 + 2*20 = 104, row height ~43.
    CGFloat panelW = 104.0, rowH = 43.0, radius = 6.0;
    CGFloat x = CGRectGetMidX(anchorRect) - panelW / 2.0;
    x = MIN(MAX(x, 8.0), CGRectGetWidth(self.bounds) - panelW - 8.0);
    CGFloat y = CGRectGetMaxY(anchorRect) + 8.0;
    if (y + rowH * 2.0 > CGRectGetHeight(self.bounds) - 8.0) {
        y = CGRectGetMinY(anchorRect) - rowH * 2.0 - 8.0;
    }

    _panel = [[UIView alloc] initWithFrame:CGRectMake(x, y, panelW, rowH * 2.0)];
    _panel.backgroundColor = bg;
    _panel.layer.cornerRadius = radius;
    [self addSubview:_panel];

    CGFloat tw = 10.0, th = 6.0;
    CGFloat tx = CGRectGetMidX(anchorRect) - x - tw / 2.0;
    tx = MIN(MAX(tx, 16.0), panelW - tw - 16.0);
    UIBezierPath *triangle = [UIBezierPath bezierPath];
    [triangle moveToPoint:CGPointMake(0.0, th)];
    [triangle addLineToPoint:CGPointMake(tw / 2.0, 0.0)];
    [triangle addLineToPoint:CGPointMake(tw, th)];
    [triangle closePath];
    CAShapeLayer *arrow = [CAShapeLayer layer];
    arrow.path = triangle.CGPath;
    arrow.fillColor = bg.CGColor;
    arrow.frame = CGRectMake(tx, -th, tw, th);
    [_panel.layer addSublayer:arrow];

    NSArray<NSString *> *titles = @[@"安全注销", @"更新日志"];
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.frame = CGRectMake(0.0, i * rowH, panelW, rowH);
        [button setTitle:titles[i] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:16.0];
        // Reference rows center the label; keep edges clear so glyphs never clip.
        button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        button.titleEdgeInsets = UIEdgeInsetsZero;
        button.tag = i;
        [button addTarget:self action:@selector(itemTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_panel addSubview:button];
    }
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0.0, rowH, panelW, 1.0 / [UIScreen mainScreen].scale)];
    line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.24];
    [_panel addSubview:line];

    UITapGestureRecognizer *outside = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(outsideTapped:)];
    outside.cancelsTouchesInView = NO;
    [self addGestureRecognizer:outside];
    return self;
}
- (void)itemTapped:(UIButton *)button {
    NSInteger index = button.tag;
    void (^handler)(NSInteger) = self.selectionHandler;
    [self dismiss];
    if (handler) handler(index);
}
- (void)outsideTapped:(UITapGestureRecognizer *)gesture {
    CGPoint point = [gesture locationInView:self];
    if (!CGRectContainsPoint(self.panel.frame, point)) [self dismiss];
}
- (void)dismiss {
    [UIView animateWithDuration:0.12 animations:^{ self.alpha = 0.0; }
        completion:^(BOOL finished) { [self removeFromSuperview]; }];
}
@end

// Scrollable release notes with a fixed bottom close bar, like the reference.
@interface BCChangelogController : UIViewController
@property (nonatomic, copy) NSString *releaseText;
- (instancetype)initWithReleaseText:(NSString *)text;
@end

@implementation BCChangelogController
- (instancetype)initWithReleaseText:(NSString *)text {
    self = [super initWithNibName:nil bundle:nil];
    if (self) _releaseText = [text copy];
    return self;
}
- (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size bold:(BOOL)bold {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.numberOfLines = 0;
    label.font = [UIFont systemFontOfSize:size weight:bold ? UIFontWeightBold : UIFontWeightRegular];
    label.textColor = bold ? UIColor.labelColor : UIColor.secondaryLabelColor;
    return label;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];

    UIVisualEffectView *closeBar = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    closeBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:closeBar];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    close.titleLabel.font = [UIFont systemFontOfSize:18.0];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    [close setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    [close addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
    [closeBar.contentView addSubview:close];
    [NSLayoutConstraint activateConstraints:@[
        [closeBar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [closeBar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [closeBar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [closeBar.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-64.0],
        [close.leadingAnchor constraintEqualToAnchor:closeBar.contentView.leadingAnchor],
        [close.trailingAnchor constraintEqualToAnchor:closeBar.contentView.trailingAnchor],
        [close.topAnchor constraintEqualToAnchor:closeBar.contentView.topAnchor],
        [close.heightAnchor constraintEqualToConstant:64.0],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:closeBar.topAnchor]
    ]];

    UIStackView *content = [[UIStackView alloc] init];
    content.axis = UILayoutConstraintAxisVertical;
    content.alignment = UIStackViewAlignmentFill;
    content.spacing = 34.0;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:64.0],
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-32.0],
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:32.0],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-32.0],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-64.0]
    ]];
    UIStackView *header = [[UIStackView alloc] init];
    header.axis = UILayoutConstraintAxisVertical;
    header.alignment = UIStackViewAlignmentCenter;
    header.spacing = 18.0;
    NSBundle *bundle = [NSBundle bundleForClass:BCChangelogController.class];
    UIImage *image = [UIImage imageNamed:@"bc_entry" inBundle:bundle compatibleWithTraitCollection:nil];
    UIImageView *icon = [[UIImageView alloc] initWithImage:image];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.layer.cornerRadius = 18.0;
    icon.clipsToBounds = YES;
    [header addArrangedSubview:icon];
    [NSLayoutConstraint activateConstraints:@[
        [icon.widthAnchor constraintEqualToConstant:76.0],
        [icon.heightAnchor constraintEqualToConstant:76.0]
    ]];
    UILabel *title = [self labelWithText:@"BarCraft" size:32.0 bold:YES];
    title.textAlignment = NSTextAlignmentCenter;
    [header addArrangedSubview:title];
    [content addArrangedSubview:header];
    [content setCustomSpacing:56.0 afterView:header];

    NSRegularExpression *expression = [NSRegularExpression
        regularExpressionWithPattern:@"(?m)^([0-9]+\\.[0-9]+\\.[0-9]+)[ \\t]+" options:0 error:NULL];
    NSArray<NSTextCheckingResult *> *matches = [expression matchesInString:self.releaseText
        options:0 range:NSMakeRange(0, self.releaseText.length)];
    for (NSUInteger index = 0; index < matches.count; index++) {
        NSTextCheckingResult *match = matches[index];
        NSUInteger start = NSMaxRange(match.range);
        NSUInteger end = index + 1 < matches.count ? matches[index + 1].range.location : self.releaseText.length;
        NSString *version = [self.releaseText substringWithRange:[match rangeAtIndex:1]];
        NSString *body = [[self.releaseText substringWithRange:NSMakeRange(start, end - start)]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        // Existing history wraps lines with spaces; reflow prose on each device.
        body = [body stringByReplacingOccurrencesOfString:@"\n       " withString:@""];
        UIStackView *row = [[UIStackView alloc] init];
        row.axis = UILayoutConstraintAxisHorizontal;
        row.alignment = UIStackViewAlignmentCenter;
        row.spacing = 14.0;
        UIImageView *clip = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"paperclip"]];
        clip.tintColor = UIColor.systemBlueColor;
        clip.contentMode = UIViewContentModeScaleAspectFit;
        [NSLayoutConstraint activateConstraints:@[
            [clip.widthAnchor constraintEqualToConstant:30.0],
            [clip.heightAnchor constraintEqualToConstant:38.0]
        ]];
        UIStackView *text = [[UIStackView alloc] init];
        text.axis = UILayoutConstraintAxisVertical;
        text.spacing = 3.0;
        [text addArrangedSubview:[self labelWithText:version size:15.0 bold:YES]];
        [text addArrangedSubview:[self labelWithText:body size:14.0 bold:NO]];
        [row addArrangedSubview:clip];
        [row addArrangedSubview:text];
        [content addArrangedSubview:row];
    }
}
- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

@interface BCMultiValueListController : UITableViewController
@property (nonatomic, copy) NSArray<NSString *> *optionTitles;
@property (nonatomic, copy) NSArray *optionValues;
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, assign) BOOL multiSelect;
@property (nonatomic, strong) NSMutableDictionary *selectedValues;
@property (nonatomic, copy) void (^selectionHandler)(id value);
- (instancetype)initWithTitle:(NSString *)title
                       titles:(NSArray<NSString *> *)titles
                       values:(NSArray *)values
                selectedIndex:(NSInteger)selectedIndex
                 multiSelect:(BOOL)multiSelect
                selectedValues:(NSDictionary *)selectedValues
             selectionHandler:(void (^)(id value))handler;
@end

@implementation BCMultiValueListController
- (instancetype)initWithTitle:(NSString *)title
                       titles:(NSArray<NSString *> *)titles
                       values:(NSArray *)values
                selectedIndex:(NSInteger)selectedIndex
                 multiSelect:(BOOL)multiSelect
                selectedValues:(NSDictionary *)selectedValues
             selectionHandler:(void (^)(id value))handler {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _optionTitles = [titles copy] ?: @[];
        _optionValues = [values copy] ?: @[];
        _selectedIndex = selectedIndex;
        _multiSelect = multiSelect;
        _selectedValues = [NSMutableDictionary dictionary];
        if ([selectedValues isKindOfClass:[NSDictionary class]]) {
            [selectedValues enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
                if ([value boolValue]) self->_selectedValues[key] = @YES;
            }];
        }
        _selectionHandler = [handler copy];
        self.title = title;
        if (_multiSelect) {
            self.navigationItem.rightBarButtonItem =
                [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                               target:self
                                                               action:@selector(doneTapped)];
        }
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.rowHeight = 52.0;
    self.tableView.separatorInset = UIEdgeInsetsMake(0.0, 16.0, 0.0, 16.0);
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.optionTitles.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"BCMultiValueOptionCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    cell.textLabel.text = self.optionTitles[indexPath.row];
    cell.textLabel.font = [UIFont systemFontOfSize:17.0];
    cell.textLabel.textColor = UIColor.labelColor;
    id value = indexPath.row < (NSInteger)self.optionValues.count ? self.optionValues[indexPath.row] : @(indexPath.row);
    cell.accessoryType = self.multiSelect
        ? ([self.selectedValues[value] boolValue] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone)
        : (indexPath.row == self.selectedIndex ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone);
    cell.tintColor = UIColor.systemBlueColor;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    id value = indexPath.row < (NSInteger)self.optionValues.count ? self.optionValues[indexPath.row] : @(indexPath.row);
    if (self.multiSelect) {
        self.selectedValues[value] = @(![self.selectedValues[value] boolValue]);
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        if (self.selectionHandler) self.selectionHandler([self.selectedValues copy]);
        return;
    }
    self.selectedIndex = indexPath.row;
    if (self.selectionHandler) self.selectionHandler(value);
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}
- (void)doneTapped {
    if (self.selectionHandler) self.selectionHandler([self.selectedValues copy]);
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}
@end

/// 原包 AppShortCutItemsSelectViewController 的应用选择 cell：
/// 左图标（圆角 8）+ 名称 + bundleID 两行，1:1 复刻截图一。
@interface BCAppPickerCell : UITableViewCell
@property (nonatomic, strong) UIImageView *appIconView;
@property (nonatomic, strong) UILabel *appNameLabel;
@property (nonatomic, strong) UILabel *appBundleLabel;
@end

@interface BCAppWhitelistController : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *applications;
@property (nonatomic, copy) NSArray<NSDictionary *> *filteredApplications;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedBundleIDs;
@property (nonatomic, copy) NSString *preferenceKey;
@property (nonatomic, copy) NSString *preferenceSuite;
@property (nonatomic, strong) UISearchController *appSearchController;
- (instancetype)initWithPreferenceKey:(NSString *)key suite:(NSString *)suite;
@end

@implementation BCAppPickerCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    // 图标：44x44 圆角，对齐截图一里列表图标尺寸
    UIImageView *iconView = [[UIImageView alloc] initWithFrame:CGRectMake(16, 10, 44, 44)];
    iconView.contentMode = UIViewContentModeScaleAspectFill;
    iconView.layer.cornerRadius = 9.0;
    iconView.layer.masksToBounds = YES;
    iconView.tintColor = UIColor.secondaryLabelColor;
    [self.contentView addSubview:iconView];
    self.appIconView = iconView;

    UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(72, 12, 260, 22)];
    nameLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular];
    nameLabel.textColor = UIColor.labelColor;
    [self.contentView addSubview:nameLabel];
    self.appNameLabel = nameLabel;

    UILabel *bundleLabel = [[UILabel alloc] initWithFrame:CGRectMake(72, 36, 280, 16)];
    bundleLabel.font = [UIFont systemFontOfSize:11.0];
    bundleLabel.textColor = UIColor.secondaryLabelColor;
    [self.contentView addSubview:bundleLabel];
    self.appBundleLabel = bundleLabel;
    return self;
}
- (void)prepareForReuse {
    [super prepareForReuse];
    self.appIconView.image = nil;
}
@end

@implementation BCAppWhitelistController
- (instancetype)initWithPreferenceKey:(NSString *)key suite:(NSString *)suite {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (!self) return nil;
    _preferenceKey = [key copy];
    _preferenceSuite = [suite copy];
    NSUserDefaults *defaults = suite.length > 0 ? [[NSUserDefaults alloc] initWithSuiteName:suite] : NSUserDefaults.standardUserDefaults;
    NSArray *saved = [defaults objectForKey:key];
    _selectedBundleIDs = [NSMutableSet set];
    if ([saved isKindOfClass:NSArray.class]) {
        for (id value in saved) if ([value isKindOfClass:NSString.class]) [_selectedBundleIDs addObject:value];
    }
    _applications = [self installedApplications];
    _filteredApplications = _applications;
    // 截图一：顶部中间无标题，左侧返回文字来自父页，右侧「全不选」
    self.title = @"";

    // 原包 AppShortCutItemsSelectViewController：搜索框 + 右上角「全不选」。
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"搜索";
    if (@available(iOS 13.0, *)) self.navigationItem.searchController = search;
    else self.tableView.tableHeaderView = search.searchBar;
    // 原包截图：搜索框常驻顶部，不随滚动隐藏
    if (@available(iOS 11.0, *)) self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    _appSearchController = search;
    return self;
}
- (NSArray<NSDictionary *> *)installedApplications {
    Class workspaceClass = NSClassFromString(@"LSApplicationWorkspace");
    SEL sharedSelector = NSSelectorFromString(@"defaultWorkspace");
    SEL allSelector = NSSelectorFromString(@"allInstalledApplications");
    if (workspaceClass == Nil || ![workspaceClass respondsToSelector:sharedSelector]) return @[];
    id workspace = ((id (*)(id, SEL))objc_msgSend)(workspaceClass, sharedSelector);
    if (![workspace respondsToSelector:allSelector]) return @[];
    id result = ((id (*)(id, SEL))objc_msgSend)(workspace, allSelector);
    if (![result isKindOfClass:NSArray.class]) return @[];

    // 1:1 复刻原包：SpringBoard 侧用 allApplicationsForIconModel: + isHidden
    // 生成可见 App 清单写到这个文件，偏好面板只读清单里的 bundleID。
    // 清单不存在时退回图标过滤（见方法末尾），保证列表不会空。
    NSString *appListPath = @"/var/mobile/Library/Preferences/com.research.barcraft.applist.plist";
    NSArray *visibleList = [NSArray arrayWithContentsOfFile:appListPath];
    NSSet *visibleSet = ([visibleList isKindOfClass:NSArray.class] && visibleList.count > 0)
        ? [NSSet setWithArray:visibleList] : nil;

    NSMutableArray *items = [NSMutableArray array];
    for (id proxy in (NSArray *)result) {
        NSString *bundleID = nil;
        NSString *name = nil;
        @try {
            if ([proxy respondsToSelector:NSSelectorFromString(@"bundleIdentifier")])
                bundleID = ((id (*)(id, SEL))objc_msgSend)(proxy, NSSelectorFromString(@"bundleIdentifier"));
            if ([proxy respondsToSelector:NSSelectorFromString(@"localizedName")])
                name = ((id (*)(id, SEL))objc_msgSend)(proxy, NSSelectorFromString(@"localizedName"));
        } @catch (__unused NSException *exception) { continue; }
        if (bundleID.length == 0) continue;

        // 有 SpringBoard 生成的清单时，只保留清单内的 App（原包机制）
        if (visibleSet != nil && ![visibleSet containsObject:bundleID]) continue;

        // 已知隐藏服务 bundleID 精确黑名单（isHidden/applicationType 在偏好进程
        // 会把所有 App 都判成隐藏，实测导致列表全空，已弃用这两个信号）。
        // 真正可靠的过滤在下面：拿不到真实图标的条目直接跳过。
        static NSArray *hiddenIDs = nil;
        static NSArray *hiddenEndings = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            hiddenIDs = @[@"com.apple.datadetectors.DDActionsService",
                @"com.apple.PrintKit.Print-Center", @"com.apple.VSVViewService",
                @"com.apple.AAUIViewService", @"com.apple.AccountAuthenticationDialog",
                @"com.apple.AirDropUI", @"com.apple.CoreAuthUI",
                @"com.apple.MailCompositionService", @"com.apple.ProtectedCloudStorageUI",
                @"com.apple.SharingUI", @"com.apple.SiriUI"];
            hiddenEndings = @[@".DDActionsService", @".Print-Center", @".VSVViewService",
                @".AAUIViewService", @"AirDropUI", @".MailCompositionService"];
        });
        BOOL suffixHidden = [hiddenIDs containsObject:bundleID];
        if (!suffixHidden) {
            for (NSString *ending in hiddenEndings) {
                if ([bundleID hasSuffix:ending]) { suffixHidden = YES; break; }
            }
        }
        if (suffixHidden) continue;

        NSMutableDictionary *entry = [@{@"bundleID": bundleID,
                                        @"name": name.length ? name : bundleID} mutableCopy];

        // 原包 NiceBarX 用的是 UIImage 私有类方法
        // +_applicationIconImageForBundleIdentifier:format:scale:，按 bundleID 直接取图标。
        // iconDataForVariant: 在当前环境常返回 nil（截图里全是灰块），只能当兜底。
        UIImage *iconImage = nil;
        SEL iconForID = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
        if ([UIImage respondsToSelector:iconForID]) {
            CGFloat scale = UIScreen.mainScreen.scale;
            for (NSNumber *fmt in @[@0, @2]) {
                @try {
                    // 前两个参数是对象与 SEL，format 为 int，scale 为 CGFloat
                    UIImage *candidate =
                        ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)(
                            [UIImage class], iconForID, bundleID, fmt.intValue, scale);
                    if ([candidate isKindOfClass:UIImage.class]) {
                        iconImage = candidate;
                        break;
                    }
                } @catch (__unused NSException *exception) { }
            }
        }
        if (iconImage == nil) {
            // 兜底：LSApplicationProxy 的 iconDataForVariant:
            SEL iconSelector = NSSelectorFromString(@"iconDataForVariant:");
            if ([proxy respondsToSelector:iconSelector]) {
                for (NSNumber *variantNumber in @[@2, @1, @0]) {
                    @try {
                        NSData *candidate = ((id (*)(id, SEL, NSInteger))objc_msgSend)(proxy, iconSelector, variantNumber.integerValue);
                        if ([candidate isKindOfClass:NSData.class] && candidate.length > 0) {
                            UIImage *decoded = [UIImage imageWithData:candidate];
                            if (decoded != nil) { iconImage = decoded; break; }
                        }
                    } @catch (__unused NSException *exception) { }
                }
            }
        }
        if (iconImage != nil) entry[@"iconImage"] = iconImage;
        [items addObject:entry];
    }

    // 有 SpringBoard 清单时：清单已按 isHidden 精确过滤，直接用，不再按图标筛
    // （系统服务有白色占位图，图标可用性拦不住）。没有清单时才退回图标过滤降级。
    NSArray *finalItems = items;
    if (visibleSet == nil) {
        NSUInteger iconCount = 0;
        for (NSDictionary *entry in items) {
            if (entry[@"iconImage"] != nil) iconCount++;
        }
        if (iconCount > 0 && iconCount < items.count) {
            NSMutableArray *visible = [NSMutableArray arrayWithCapacity:iconCount];
            for (NSDictionary *entry in items) {
                if (entry[@"iconImage"] != nil) [visible addObject:entry];
            }
            finalItems = visible;
        }
    }

    NSArray *sorted = [finalItems sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    return sorted;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.rowHeight = 64.0;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    [self.tableView registerClass:[BCAppPickerCell class] forCellReuseIdentifier:@"BCAppPickerCell"];

    // 原包右上角「全不选」：一键清空已排除列表
    UIBarButtonItem *deselect = [[UIBarButtonItem alloc]
        initWithTitle:@"全不选" style:UIBarButtonItemStylePlain
               target:self action:@selector(deselectAll)];
    if (self.navigationController.viewControllers.count > 1) {
        self.navigationItem.rightBarButtonItem = deselect;
    } else if (self.presentingViewController != nil) {
        // 模态包裹时左侧 Done，右侧依然给「全不选」
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closePicker)];
        self.navigationItem.rightBarButtonItem = deselect;
    } else {
        self.navigationItem.rightBarButtonItem = deselect;
    }
}
- (void)closePicker {
    if (self.navigationController.viewControllers.count > 1)
        [self.navigationController popViewControllerAnimated:YES];
    else
        [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)deselectAll {
    [self.selectedBundleIDs removeAllObjects];
    [self persistSelection];
    [self.tableView reloadData];
}

#pragma mark - 搜索（对齐 AppShortCutItemsSelectViewController updateSearchResultsForSearchController:）
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    NSString *query = searchController.searchBar.text;
    if (query.length == 0) {
        self.filteredApplications = self.applications;
    } else {
        NSMutableArray *result = [NSMutableArray array];
        for (NSDictionary *app in self.applications) {
            NSString *name = app[@"name"] ?: @"";
            NSString *bundle = app[@"bundleID"] ?: @"";
            if ([name localizedCaseInsensitiveContainsString:query] ||
                [bundle localizedCaseInsensitiveContainsString:query]) {
                [result addObject:app];
            }
        }
        self.filteredApplications = result;
    }
    [self.tableView reloadData];
}

- (NSArray<NSDictionary *> *)visibleApplications {
    return self.filteredApplications ?: self.applications;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self visibleApplications].count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BCAppPickerCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BCAppPickerCell"
                                                            forIndexPath:indexPath];
    NSDictionary *app = [self visibleApplications][indexPath.row];

    // 图标：installedApplications 已按原包私有 API 取好 UIImage（含兜底），这里直接用。
    UIImage *icon = app[@"iconImage"];
    if (![icon isKindOfClass:UIImage.class]) icon = nil;
    if (icon == nil) {
        if (@available(iOS 13.0, *)) icon = [UIImage systemImageNamed:@"app.fill"];
    }
    cell.appIconView.image = icon;
    cell.appNameLabel.text = app[@"name"];
    cell.appBundleLabel.text = app[@"bundleID"];
    cell.accessoryType = [self.selectedBundleIDs containsObject:app[@"bundleID"]]
        ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    cell.tintColor = UIColor.systemBlueColor;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *bundleID = [self visibleApplications][indexPath.row][@"bundleID"];
    if ([self.selectedBundleIDs containsObject:bundleID]) [self.selectedBundleIDs removeObject:bundleID];
    else [self.selectedBundleIDs addObject:bundleID];
    [self persistSelection];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}
- (void)persistSelection {
    NSArray *sorted = [[self.selectedBundleIDs allObjects]
        sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    NSUserDefaults *defaults = self.preferenceSuite.length > 0
        ? [[NSUserDefaults alloc] initWithSuiteName:self.preferenceSuite]
        : NSUserDefaults.standardUserDefaults;
    [defaults setObject:sorted forKey:self.preferenceKey];
    [defaults synchronize];
}
@end

@interface BCBaseListController () <UITextFieldDelegate, UIDocumentPickerDelegate, UIPopoverPresentationControllerDelegate>

@property (nonatomic, copy) NSArray<BCPaneSection *> *allPaneSections;
@property (nonatomic, copy) NSArray<BCPaneSection *> *paneSections;
@property (nonatomic, strong) UITableView *paneTable;
@property (nonatomic, strong) NSBundle *paneBundle;
/// 导入配置时持有文件选择器，避免被释放后 delegate 回调丢失
@property (nonatomic, strong) UIDocumentPickerViewController *importPicker;
@property (nonatomic, assign) BOOL rootPane;

@end

@implementation BCBaseListController

#pragma mark - 加载自检

/// bundle 一被 dlopen 进来就会执行，这里把关键状态落到 /tmp，
/// 面板打开时也会把同样的信息显示在根页面底部，闪退时截图即可定位。
+ (void)load {
    [self bc_writeLog:[NSString stringWithFormat:
        @"[BarCraft] panel bundle loaded path=%@ PSListController=%@ PSViewController=%@",
        [[NSBundle bundleForClass:self] bundlePath],
        NSClassFromString(@"PSListController") ? @"linked" : @"(nil)",
        NSClassFromString(@"PSViewController") ? @"linked" : @"(nil)"]];
}

+ (void)bc_writeLog:(NSString *)line {
    NSString *path = @"/tmp/barcraft_panel.log";
    NSString *stamp = [NSString stringWithFormat:@"%@\n",
        [NSDate date].description];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (handle == nil) {
        [[NSFileManager defaultManager] createFileAtPath:path
                                                contents:[stamp dataUsingEncoding:NSUTF8StringEncoding]
                                              attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
    }
    if (handle == nil) return;
    [handle seekToEndOfFile];
    // NSString 没有 + 运算符，字符串拼接必须用 stringWithFormat:
    NSString *text = [NSString stringWithFormat:@"%@%@\n", stamp, line];
    [handle writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
    [handle closeFile];
}

#pragma mark - 子类接口

- (NSString *)paneName {
    return @"Root";
}

- (NSString *)paneTitle {
    return @"BarCraft";
}

#pragma mark - 生命周期

- (void)viewDidLoad {
    [super viewDidLoad];

    // 系统有可能在 super viewDidLoad 里绕过 specifiers getter 直接改写 _specifiers，
    // 这里再补一次占位，保证任何 _specifiers[section] 访问都落在合法范围内。
    [self specifiers];

    self.paneBundle = [NSBundle bundleForClass:[self class]];
    self.allPaneSections = [BCPaneModel sectionsFromPlistName:self.paneName bundle:self.paneBundle];
    self.rootPane = [self.paneName isEqualToString:@"Root"];
    self.paneSections = [self filteredSectionsFromSections:self.allPaneSections];
    self.title = self.paneTitle;

    // 页面配置没读到时给一行提示，避免出现「进得去但整页空白」这种情况
    if (self.paneSections.count == 0) {
        self.paneSections = @[[self placeholderSection]];
    }

    UITableView *table = [self resolveTableView];
    [self configureTable:table];
    self.paneTable = table;

    [self installHeaderView];
    [self installNavigationItem];
    [self appendDiagnosticsToFooter];

    [table reloadData];

    [BCBaseListController bc_writeLog:[NSString stringWithFormat:
        @"[BarCraft] page loaded name=%@ sections=%lu rows=%lu superclass=%@",
        self.paneName,
        (unsigned long)self.paneSections.count,
        (unsigned long)[self totalRowCount],
        class_getSuperclass([self class]) ? NSStringFromClass(class_getSuperclass([self class])) : @"(NULL)"]];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];

    // 系统可能在 viewWillAppear 里重新接管表格，这里确认我们的表格还挂在视图上，
    // 并且数据源 / 代理仍然是自己（否则会出现 v4 那种「进得去但是空白」）。
    UITableView *table = self.paneTable;
    BOOL attached = (table != nil) &&
                    ((table == self.view) || [table isDescendantOfView:self.view]);
    if (!attached) {
        table = [self resolveTableView];
        [self configureTable:table];
        self.paneTable = table;
        [self installHeaderView];
    } else {
        table.dataSource = self;
        table.delegate = self;
        // 系统在 viewWillAppear 里可能把 separatorStyle 复原，
        // 再关一次，避免原生深灰线和自绘淡线错位成两段灰。
        table.separatorStyle = UITableViewCellSeparatorStyleNone;
    }

    // 子页面返回时刷新开关 / 输入框的显示值，并重算依赖开关控制的条件行。
    [self refreshVisibleRows];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    // tableHeaderView 的宽度不会自动跟随 table，需要手动同步一次
    UIView *header = self.paneTable.tableHeaderView;
    if (header == nil) return;

    CGFloat width = CGRectGetWidth(self.paneTable.bounds);
    if (width < 1.0) return;

    CGRect frame = header.frame;
    if (fabs(frame.size.width - width) < 0.5) return;

    frame.size.width = width;
    frame.origin.x = 0.0;
    header.frame = frame;
    self.paneTable.tableHeaderView = header;
}

#pragma mark - 表格

/// 页面 plist 缺失时的兜底分组
- (BCPaneSection *)placeholderSection {
    BCPaneRow *row = [[BCPaneRow alloc] init];
    row.label = [NSString stringWithFormat:@"未读取到页面配置（缺少 BC%@.plist）", self.paneName];
    row.rowStyle = BCPaneRowStyleInfoCenter;

    BCPaneSection *section = [[BCPaneSection alloc] init];
    section.header = @"";
    section.footer = @"请确认 BarCraftPreference.bundle 已完整安装";
    section.rows = @[row];
    return section;
}

/// 找到承载内容的 UITableView。
///
/// PSListController 的 view 本身就是一张 UITableView，直接复用系统那张表。
///
/// v8 之前试过把 self.view 换成自建的 grouped 表，替换 self.view 属于 UIKit
/// 未定义行为：系统后续仍会往它自己那张已被摘掉的旧表格上写内容，
/// 表现是「进得去但整页空白」，重则直接崩。v9 起不再替换 self.view。
///
/// style 是 UITableView 的只读属性，改不了，所以卡片外观不靠系统样式，
/// 而是在 cell 里自己画（见 BCCardCell）。
- (UITableView *)resolveTableView {
    UITableView *table = nil;

    if ([self.view isKindOfClass:[UITableView class]]) {
        table = (UITableView *)self.view;
    }

    if (table == nil) {
        for (NSString *key in @[@"table", @"tableView"]) {
            id candidate = nil;
            @try {
                candidate = [self valueForKey:key];
            } @catch (__unused NSException *exception) {
                candidate = nil;
            }
            if ([candidate isKindOfClass:[UITableView class]]) {
                table = (UITableView *)candidate;
                break;
            }
        }
    }

    if (table == nil) {
        for (UIView *view in self.view.subviews) {
            if ([view isKindOfClass:[UITableView class]]) {
                table = (UITableView *)view;
                break;
            }
        }
    }

    if (table != nil) return table;

    // 极端情况：系统没给出表格，自建一张插到视图里（仍然不替换 self.view）
    UITableView *grouped = [[UITableView alloc] initWithFrame:self.view.bounds
                                                        style:UITableViewStyleGrouped];
    grouped.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:grouped];
    return grouped;
}

- (void)configureTable:(UITableView *)table {
    table.dataSource = self;
    table.delegate = self;
    table.separatorStyle = UITableViewCellSeparatorStyleNone;

    // 页面底色涂成浅灰：卡片自己画成白色圆角 + 描边，
    // 卡片与卡片之间露出灰底，就是 iOS 13+ 系统设置那种卡片列表的观感。
    //
    // 注意：UITableView.style 是只读属性，运行时改不了，
    // 所以不能靠 table.style = UITableViewStyleInsetGrouped 来拿卡片样式，
    // 必须在 cell 里自己画（见 BCCardCell）。
    table.backgroundColor = [UIColor systemGroupedBackgroundColor];
    // 原包卡片左右各 16pt；清掉系统 grouped table 的隐式 20pt cell inset，
    // 否则 BCCardSideMargin=16 会再叠加成 36pt。
    table.layoutMargins = UIEdgeInsetsZero;

    table.rowHeight = 44.0;
    table.estimatedRowHeight = 0.0;
    table.sectionHeaderHeight = UITableViewAutomaticDimension;
    table.sectionFooterHeight = UITableViewAutomaticDimension;
    table.contentInset = UIEdgeInsetsMake(0.0, 0.0, 28.0, 0.0);
    table.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    [table registerClass:[BCCardCell class] forCellReuseIdentifier:@"BCCardCell"];
    [table registerClass:[BCSliderCell class] forCellReuseIdentifier:@"BCSliderCell"];
    [table registerClass:[BCCodeCell class] forCellReuseIdentifier:@"BCCodeCell"];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.layoutMargins = UIEdgeInsetsZero;
    cell.contentView.layoutMargins = UIEdgeInsetsZero;
    cell.preservesSuperviewLayoutMargins = NO;
}

#pragma mark - 大标题与版本号

- (void)installHeaderView {
    if (!self.rootPane) return;
    if (self.paneTable == nil) return;

    CGFloat width = CGRectGetWidth(self.paneTable.bounds);
    if (width < 1.0) width = [UIScreen mainScreen].bounds.size.width;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, width, 112.0)];
    header.backgroundColor = [UIColor clearColor];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 24.0, width - 32.0, 42.0)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = self.paneTitle;
    // 原包偏好 bundle 二进制常量 0x52154：boldSystemFontOfSize: 24.0
    title.font = [UIFont boldSystemFontOfSize:24.0];
    // 系统动态色：浅色模式浅灰、暗黑模式浅灰白，不会在切换主题时发白刺眼
    if (@available(iOS 13.0, *)) {
        title.textColor = [UIColor secondaryLabelColor];
    } else {
        title.textColor = [UIColor colorWithWhite:0.48 alpha:1.0];
    }
    title.textAlignment = NSTextAlignmentCenter;
    [header addSubview:title];

    UILabel *version = [[UILabel alloc] initWithFrame:CGRectMake(16.0, 68.0, width - 32.0, 18.0)];
    version.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    version.text = BC_VERSION_STRING;
    version.font = [UIFont systemFontOfSize:13.0];
    if (@available(iOS 13.0, *)) {
        version.textColor = [UIColor tertiaryLabelColor];
    } else {
        version.textColor = [UIColor colorWithWhite:0.56 alpha:1.0];
    }
    version.textAlignment = NSTextAlignmentCenter;
    [header addSubview:version];

    self.paneTable.tableHeaderView = header;
}

#pragma mark - 导航栏

- (void)installNavigationItem {
    if (self.rootPane) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:@"菜单" forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:17.0];
        [button addTarget:self action:@selector(showPaneMenu) forControlEvents:UIControlEventTouchUpInside];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:button];
        return;
    }

    // 与原包一致：导航栏只保留「存档」「生效」，存档内提供保存/读取/删除。
    UIBarButtonItem *archive =
        [[UIBarButtonItem alloc] initWithTitle:@"存档"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(archivePage)];
    UIBarButtonItem *apply =
        [[UIBarButtonItem alloc] initWithTitle:@"生效"
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(applySettings)];
    self.navigationItem.rightBarButtonItems = @[apply, archive];
}

- (void)showPaneMenu {
    if (self.presentedViewController) return;
    UIView *anchor = self.navigationItem.rightBarButtonItem.customView;
    UIWindow *window = anchor.window ?: self.view.window;
    if (window == nil || [window viewWithTag:91452] != nil) return;

    CGRect anchorRect = [anchor convertRect:anchor.bounds toView:window];
    BCCompactMenuView *menu = [[BCCompactMenuView alloc] initWithAnchorRect:anchorRect];
    menu.tag = 91452;
    __weak __typeof(self) weakSelf = self;
    menu.selectionHandler = ^(NSInteger index) {
        if (index == 0) [weakSelf respring];
        else if (index == 1) [weakSelf showChangelog];
    };
    [window addSubview:menu];
}

#pragma mark - 运行时诊断

/// 页面总行数
- (NSUInteger)totalRowCount {
    NSUInteger total = 0;
    for (BCPaneSection *section in self.paneSections) {
        total += section.rows.count;
    }
    return total;
}

/// 生成自检文本。
/// 这几行会显示在根页面底部：面板只要还能打开，把这一段截图发回来
/// 就能直接判断是 bundle 没加载、PS 类没链接，还是继承链断了。
- (NSString *)diagnosticText {
    Class psList = NSClassFromString(@"PSListController");
    Class psView = NSClassFromString(@"PSViewController");
    Class superClass = class_getSuperclass([self class]);

    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"诊断 · 面板版本 %@ · 页面 %@\n", BC_VERSION_STRING, self.paneName];
    [out appendFormat:@"诊断 · bundle: %@\n", self.paneBundle.bundlePath ?: @"(未加载)"];
    [out appendFormat:@"诊断 · PSListController %@ · PSViewController %@\n",
        psList ? @"已链接" : @"缺失",
        psView ? @"已链接" : @"缺失"];
    [out appendFormat:@"诊断 · 本类父类: %@\n",
        superClass ? NSStringFromClass(superClass) : @"(NULL，继承链断裂)"];
    [out appendFormat:@"诊断 · 页面配置 %lu 组 / %lu 项",
        (unsigned long)self.paneSections.count,
        (unsigned long)[self totalRowCount]];
    return out;
}

/// 把诊断文本追加到根页面最后一个分组的说明文字里
- (void)appendDiagnosticsToFooter {
    if (!self.rootPane) return;
    BCPaneSection *last = self.paneSections.lastObject;
    if (last == nil) return;

    NSString *diag = [self diagnosticText];
    last.footer = last.footer.length > 0
        ? [NSString stringWithFormat:@"%@\n\n%@", last.footer, diag]
        : diag;
}

#pragma mark - 数据模型

- (BCPaneSection *)sectionAtIndex:(NSInteger)section {
    if (section < 0 || section >= (NSInteger)self.paneSections.count) return nil;
    return self.paneSections[section];
}

- (BCPaneRow *)rowAtIndexPath:(NSIndexPath *)indexPath {
    BCPaneSection *section = [self sectionAtIndex:indexPath.section];
    if (section == nil) return nil;
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)section.rows.count) return nil;
    return section.rows[indexPath.row];
}

- (NSInteger)tagForIndexPath:(NSIndexPath *)indexPath {
    return BCTagBase + indexPath.section * 1000 + indexPath.row;
}

- (BCPaneRow *)rowForTag:(NSInteger)tag {
    NSInteger offset = tag - BCTagBase;
    if (offset < 0) return nil;
    NSIndexPath *indexPath = [NSIndexPath indexPathForRow:(offset % 1000)
                                                inSection:(offset / 1000)];
    return [self rowAtIndexPath:indexPath];
}

/// 按依赖开关过滤条件行。全部模型保存在 allPaneSections，过滤只影响显示，
/// 因此关闭父开关后不会丢失子项值，也不会影响存档、重置和恢复。
- (NSArray<BCPaneSection *> *)filteredSectionsFromSections:(NSArray<BCPaneSection *> *)sections {
    NSMutableArray<BCPaneSection *> *visibleSections = [NSMutableArray array];
    for (BCPaneSection *source in sections) {
        NSMutableArray<BCPaneRow *> *visibleRows = [NSMutableArray array];
        for (BCPaneRow *row in source.rows) {
            NSString *dependencyKey = row.extras[@"bcVisibleWhenKey"];
            if (dependencyKey.length > 0) {
                id actual = [[[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite] objectForKey:dependencyKey];
                if (actual == nil) {
                    // 首次安装未落值时回退到依赖行自身的 plist default，
                    // 对齐原包 XLForm getValueByRow 的 default 语义。
                    // 例：timeCustomStyle plist default=YES，HBPreferences 未写值时
                    // 不能当成 NO，否则主开关显示开但子行全隐藏。
                    for (BCPaneSection *src in self.allPaneSections ?: @[]) {
                        BOOL found = NO;
                        for (BCPaneRow *dep in src.rows) {
                            if ([dep.key isEqualToString:dependencyKey]) {
                                actual = dep.defaultValue;
                                found = YES;
                                break;
                            }
                        }
                        if (found) break;
                    }
                }
                if (actual == nil) actual = @NO;
                id expected = row.extras[@"bcVisibleWhenValue"] ?: @YES;
                if (![actual isEqual:expected]) continue;
            }
            BOOL conditionsMet = YES;
            NSDictionary *conditions = row.extras[@"bcVisibleWhenAll"];
            for (NSString *key in conditions) {
                id actual = [[[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite] objectForKey:key];
                if (!actual) {
                    for (BCPaneSection *sec in self.allPaneSections) {
                        for (BCPaneRow *dep in sec.rows) {
                            if ([dep.key isEqual:key]) actual = dep.defaultValue;
                        }
                    }
                }
                if (![(actual ?: @NO) isEqual:conditions[key]]) { conditionsMet = NO; break; }
            }
            if (!conditionsMet) continue;
            // 字典型判定：bcVisibleWhenDictKey 指向一个 NSDictionary 偏好
            // （如 cleanrecentlyappinway = {button:1, pulldown:0, AFTER_UI_LOCKED:1}），
            // bcVisibleWhenDictValue 为其中的子键（如 AFTER_UI_LOCKED），为真才显示。
            NSString *dictPrefKey = row.extras[@"bcVisibleWhenDictKey"];
            NSString *dictEntryKey = row.extras[@"bcVisibleWhenDictValue"];
            if (dictPrefKey.length > 0 && dictEntryKey.length > 0) {
                id dict = [[[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite] objectForKey:dictPrefKey];
                BOOL entryOn = NO;
                if ([dict isKindOfClass:[NSDictionary class]]) {
                    id entry = [(NSDictionary *)dict objectForKey:dictEntryKey];
                    entryOn = [entry respondsToSelector:@selector(boolValue)] && [entry boolValue];
                }
                if (!entryOn) continue;
            }
            [visibleRows addObject:row];
        }
        if (visibleRows.count == 0) continue;
        BCPaneSection *visible = [[BCPaneSection alloc] init];
        visible.header = source.header ?: @"";
        visible.footer = source.footer ?: @"";
        visible.rows = visibleRows;
        [visibleSections addObject:visible];
    }
    return visibleSections;
}

- (void)refreshVisibleRows {
    self.paneSections = [self filteredSectionsFromSections:self.allPaneSections ?: @[]];
    [self.paneTable reloadData];
}

/// 行的稳定身份：优先偏好 key，其次 action，最后 label。
/// 过滤前后 BCPaneRow 是同一批对象，但 diff 用字符串身份更可靠（重置/导入会换默认值）。
- (NSString *)stableIdentityForRow:(BCPaneRow *)row {
    if (row.key.length > 0) return [@"k:" stringByAppendingString:row.key];
    if (row.action.length > 0) return [@"a:" stringByAppendingString:row.action];
    return [@"l:" stringByAppendingString:row.label ?: @""];
}

/// 分组身份：子页面用 header；header 为空时用首行身份，避免重名分组误判。
- (NSString *)stableIdentityForSection:(BCPaneSection *)section {
    if (section.header.length > 0) return [@"h:" stringByAppendingString:section.header];
    BCPaneRow *first = section.rows.firstObject;
    return first ? [@"s:" stringByAppendingString:[self stableIdentityForRow:first]] : @"s:empty";
}

/// 原包 XLForm 的显隐动画（UCS184... 0x19c5b8/0x19c730/0x19c8a8/0x19c9c4）：
///   tableView beginUpdates
///     insertRowsAtIndexPaths:withRowAnimation:[self insertRowAnimationForRow:]  -> Fade(0)
///     deleteRowsAtIndexPaths:withRowAnimation:[self deleteRowAnimationForRow:]  -> Fade(0)
///     insertSections:withRowAnimation:  -> Automatic(100)
///     deleteSections:withRowAnimation:  -> Automatic(100)
///   tableView endUpdates
/// 这里对过滤前后的 section/row 做同构 diff，然后用同样的增量 API + 动画类型刷新。
/// 只在开关切换（行数变化）时调用；首次加载 / 导入 / 重置仍用无动画 reloadData。
- (void)refreshVisibleRowsAnimated {
    NSArray<BCPaneSection *> *oldSections = self.paneSections ?: @[];
    NSArray<BCPaneSection *> *newSections = [self filteredSectionsFromSections:self.allPaneSections ?: @[]];

    // diff 身份表
    NSMutableDictionary<NSString *, NSNumber *> *oldSecIndex = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < oldSections.count; i++) {
        oldSecIndex[[self stableIdentityForSection:oldSections[i]]] = @(i);
    }
    NSMutableDictionary<NSString *, NSNumber *> *newSecIndex = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < newSections.count; i++) {
        newSecIndex[[self stableIdentityForSection:newSections[i]]] = @(i);
    }

    NSMutableIndexSet *insertedSections = [NSMutableIndexSet indexSet];
    NSMutableIndexSet *deletedSections = [NSMutableIndexSet indexSet];
    NSMutableArray<NSIndexPath *> *insertedRows = [NSMutableArray array];
    NSMutableArray<NSIndexPath *> *deletedRows = [NSMutableArray array];

    // section 增删
    for (NSUInteger i = 0; i < newSections.count; i++) {
        if (oldSecIndex[[self stableIdentityForSection:newSections[i]]] == nil) [insertedSections addIndex:i];
    }
    for (NSUInteger i = 0; i < oldSections.count; i++) {
        if (newSecIndex[[self stableIdentityForSection:oldSections[i]]] == nil) [deletedSections addIndex:i];
    }

    // 两边都存在的 section 内做行 diff（索引用新/旧各自的数组）
    for (NSUInteger ni = 0; ni < newSections.count; ni++) {
        NSNumber *oldIdx = oldSecIndex[[self stableIdentityForSection:newSections[ni]]];
        if (oldIdx == nil) continue;
        NSUInteger oi = oldIdx.unsignedIntegerValue;
        BCPaneSection *oldSec = oldSections[oi];
        BCPaneSection *newSec = newSections[ni];

        NSMutableSet<NSString *> *oldRowIDs = [NSMutableSet set];
        for (BCPaneRow *r in oldSec.rows) [oldRowIDs addObject:[self stableIdentityForRow:r]];
        NSMutableSet<NSString *> *newRowIDs = [NSMutableSet set];
        for (BCPaneRow *r in newSec.rows) [newRowIDs addObject:[self stableIdentityForRow:r]];

        for (NSUInteger r = 0; r < newSec.rows.count; r++) {
            if (![oldRowIDs containsObject:[self stableIdentityForRow:newSec.rows[r]]]) {
                [insertedRows addObject:[NSIndexPath indexPathForRow:r inSection:ni]];
            }
        }
        for (NSUInteger r = 0; r < oldSec.rows.count; r++) {
            if (![newRowIDs containsObject:[self stableIdentityForRow:oldSec.rows[r]]]) {
                [deletedRows addObject:[NSIndexPath indexPathForRow:r inSection:oi]];
            }
        }
    }

    BOOL changed = insertedSections.count || deletedSections.count || insertedRows.count || deletedRows.count;
    if (!changed) {
        self.paneSections = newSections;
        return;
    }

    // 先更新数据源，再提交增量动画；UIKit 要求 beginUpdates 前数据源已是目标状态。
    self.paneSections = newSections;
    UITableView *table = self.paneTable;
    @try {
        [table beginUpdates];
        if (deletedRows.count) {
            [table deleteRowsAtIndexPaths:deletedRows withRowAnimation:UITableViewRowAnimationFade];
        }
        if (insertedRows.count) {
            [table insertRowsAtIndexPaths:insertedRows withRowAnimation:UITableViewRowAnimationFade];
        }
        if (deletedSections.count) {
            [table deleteSections:deletedSections withRowAnimation:UITableViewRowAnimationAutomatic];
        }
        if (insertedSections.count) {
            [table insertSections:insertedSections withRowAnimation:UITableViewRowAnimationAutomatic];
        }
        [table endUpdates];
    } @catch (NSException *exception) {
        // 增量索引与数据源不一致时 UIKit 会抛 InternalInconsistencyException；
        // 数据源已是目标状态，直接整表刷新兜底，避免安全模式。
        [table reloadData];
    }
}

/// plist 里用 @VERSION@ 占位，运行时替换成真实版本号
- (NSString *)resolveVersionPlaceholder:(NSString *)text {
    if (text.length == 0) return text;
    if ([text rangeOfString:@"@VERSION@"].location == NSNotFound) return text;
    return [text stringByReplacingOccurrencesOfString:@"@VERSION@" withString:BC_VERSION_STRING];
}

#pragma mark - 偏好读写

- (NSUserDefaults *)defaultsForRow:(BCPaneRow *)row {
    if (row.suite.length > 0) {
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:row.suite];
        if ([row.suite isEqualToString:@"com.research.barcraft.prefs"]) BCTimeMigratePreferences(defaults);
        return defaults;
    }
    return [NSUserDefaults standardUserDefaults];
}

- (id)storedValueForRow:(BCPaneRow *)row {
    if (row.key.length == 0) return row.defaultValue;
    NSString *component = row.extras[@"bcTimeFrameComponent"];
    if (component.length) return BCTimeFrameComponent([self defaultsForRow:row], component);
    NSString *compositeKey=row.extras[@"bcCompositeKey"];
    NSString *compositeComponent=row.extras[@"bcCompositeComponent"];
    if (compositeKey.length && compositeComponent.length) return BCTimeCompositeValue([self defaultsForRow:row],compositeKey,compositeComponent);
    id value = [[self defaultsForRow:row] objectForKey:row.key];
    return value ?: row.defaultValue;
}

- (BOOL)boolForRow:(BCPaneRow *)row {
    id value = [self storedValueForRow:row];
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value boolValue];
    return NO;
}

- (NSInteger)indexForRow:(BCPaneRow *)row {
    id value = [self storedValueForRow:row];
    if (row.values.count > 0) {
        NSUInteger found = [row.values indexOfObject:value ?: [NSNull null]];
        if (found != NSNotFound) return (NSInteger)found;
    }
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value integerValue];
    return 0;
}

- (NSString *)titleForRow:(BCPaneRow *)row {
    id stored = [self storedValueForRow:row];
    if (row.multiSelect && [stored isKindOfClass:[NSDictionary class]]) {
        NSMutableArray<NSString *> *selectedTitles = [NSMutableArray array];
        for (NSUInteger index = 0; index < row.values.count && index < row.titles.count; index++) {
            id value = row.values[index];
            if (![stored[value] boolValue]) continue;
            id title = row.titles[index];
            [selectedTitles addObject:[title isKindOfClass:[NSString class]] ? title : [title description]];
        }
        // 原包截图：值摘要为 "按钮, 下拉, 屏幕锁定后"（逗号+空格分隔）
        return selectedTitles.count > 0 ? [selectedTitles componentsJoinedByString:@", "] : @"未选择";
    }

    NSInteger index = [self indexForRow:row];
    if (row.titles != nil && index >= 0 && index < (NSInteger)row.titles.count) {
        id title = row.titles[index];
        if ([title isKindOfClass:[NSString class]]) return (NSString *)title;
        return [title description];
    }
    return @"";
}

- (NSString *)stringForRow:(BCPaneRow *)row {
    id value = [self storedValueForRow:row];
    if ([value isKindOfClass:[NSString class]]) return (NSString *)value;
    if ([value isKindOfClass:[NSNumber class]]) {
        const char *type = [(NSNumber *)value objCType];
        if (strcmp(type, @encode(char)) == 0 || strcmp(type, @encode(BOOL)) == 0) {
            return [(NSNumber *)value boolValue] ? @"开" : @"关";
        }
        return [(NSNumber *)value stringValue];
    }
    if (value == nil) return @"";
    return [value description];
}

#pragma mark - 图标

- (UIImage *)iconForRow:(BCPaneRow *)row {
    if (row.iconName.length == 0) return nil;

    NSString *name = [row.iconName stringByDeletingPathExtension];
    NSString *path = [self.paneBundle pathForResource:name ofType:@"png"];
    if (path.length == 0) path = [self.paneBundle pathForResource:name ofType:nil];
    if (path.length == 0) return nil;

    UIImage *image = [UIImage imageWithContentsOfFile:path];
    if (image == nil) return nil;

    // 统一按 26pt 重绘，避免原图尺寸不一致导致的模糊
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(BCCardIconSize, BCCardIconSize)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0.0, 0.0, BCCardIconSize, BCCardIconSize)];
    }];
}

#pragma mark - 系统表格协议兜底

/// 占位 specifier 数量。
/// 系统的表格协议实现会按 section 下标去读 _specifiers；我们的 section 数随页面变化，
/// 这里给一个远大于任何页面 section 数的固定值，保证任何 _specifiers[section] 都不越界。
static NSInteger const BCPlaceholderSpecifiers = 64;

/// 返回一批占位 PSSpecifier。
///
/// 系统 PSListController 自己就是 UITableView 的 dataSource，它的一批
/// UITableViewDataSource / UITableViewDelegate 可选方法实现里会按 section 下标
/// 去读自己的 _specifiers。我们面板完全自绘、_specifiers 是空数组，
/// 而表格有十几个 section，系统实现一取就：
///   -[__NSArrayM objectAtIndex:] -> NSRangeException -> abort()
/// 塞一批占位之后，任何 _specifiers[section] 访问都落在合法范围内。
///
/// 这里用 runtime API 拿 ivar，而不是直接写 _specifiers：
/// 直接访问父类 ivar 会引入 _OBJC_IVAR_$_PSListController._specifiers 这个
/// 外部符号（非 fragile ABI 下 ivar 偏移由类所在的镜像导出），
/// 我们的链接 stub 并不提供它，直接访问会链接失败。
- (NSArray *)specifiers {
    Ivar ivar = class_getInstanceVariable([PSListController class], "_specifiers");
    if (ivar == NULL) {
        return @[];
    }

    NSArray *current = object_getIvar(self, ivar);
    if (current.count >= BCPlaceholderSpecifiers) {
        return current;
    }

    NSMutableArray *placeholders = [NSMutableArray arrayWithCapacity:BCPlaceholderSpecifiers];
    for (NSInteger i = 0; i < BCPlaceholderSpecifiers; i++) {
        [placeholders addObject:[PSSpecifier emptyGroupSpecifier]];
    }
    object_setIvar(self, ivar, placeholders);
    return placeholders;
}

/// v1.0.3 崩溃点（Preferences 进程，Preferences 框架内）：
///   -[BCBaseListController viewDidLoad] -> -[UITableView reloadData]
///     -> -[UISectionRowData refreshWithSection:tableView:tableViewRowData:]
///     -> -[UITableView _titleAlignmentForHeaderInSection:]
///     -> -[PSListController tableView:titleAlignmentForHeaderInSection:]
///     -> -[__NSArrayM objectAtIndex:] -> -[__NSCFString characterAtIndex:]
///     -> NSRangeException -> objc_exception_throw -> abort()
///
/// 系统的 PSListController 实现了这个可选方法且内部读 _specifiers，
/// 这里换成安全实现，分组标题按左对齐渲染。
- (NSTextAlignment)tableView:(UITableView *)tableView titleAlignmentForHeaderInSection:(NSInteger)section {
    return NSTextAlignmentLeft;
}

/// 下面这几个同样是系统会覆写的可选方法，一并接管，避免它们再去读 _specifiers。
- (NSString *)tableView:(UITableView *)tableView accessibilityLabelForHeaderInSection:(NSInteger)section {
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView accessibilityIdentifierForHeaderInSection:(NSInteger)section {
    return nil;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)indexPath {
    return UITableViewCellEditingStyleNone;
}

- (BOOL)tableView:(UITableView *)tableView shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

- (CGFloat)tableView:(UITableView *)tableView estimatedHeightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return NO;
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)self.paneSections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    BCPaneSection *target = [self sectionAtIndex:section];
    if (target == nil) return 0;
    return (NSInteger)target.rows.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    BCPaneRow *row = [self rowAtIndexPath:indexPath];
    if (row == nil) return 46.0;

    switch (row.rowStyle) {
        case BCPaneRowStyleInfoCenter:
        case BCPaneRowStyleInfoLeft:
        case BCPaneRowStyleButton:
            return 44.0;
        case BCPaneRowStyleSlider: {
            NSString *mode = row.extras[@"bcSliderMode"];
            if ([mode isEqualToString:@"xy"]) return 96.0;
            if ([mode isEqualToString:@"ratio"]) return 76.0;
            if ([row.extras[@"bcReferenceTimeSlider"] boolValue]) {
                return ceil(5+[UIFont systemFontOfSize:12].lineHeight+5+20+2+5);
            }
            return 78.0;
        }
        case BCPaneRowStyleCode: {
            CGFloat width = CGRectGetWidth(tableView.bounds);
            if (width < 1.0) width = [UIScreen mainScreen].bounds.size.width;
            // bcStyle=buttons 为纯按钮卡：code 传 nil 走 buttonsOnly 布局
            BOOL buttonsOnly = [row.extras[@"bcStyle"] isEqualToString:@"buttons"];
            NSString *code = buttonsOnly ? nil : [self stringForRow:row];
            return [BCCodeCell heightForCode:code width:width];
        }
        case BCPaneRowStyleCard:
        default:
            break;
    }

    if (row.detail.length > 0) {
        CGFloat width = CGRectGetWidth(tableView.bounds);
        if (width < 1.0) width = CGRectGetWidth(UIScreen.mainScreen.bounds);
        if ([row.extras[@"bcTimeSwitchLayout"] boolValue]) {
            return [BCCardCell heightForTimeSwitchSubtitle:row.detail width:width];
        }
        BOOL hasIcon = self.rootPane && ([self iconForRow:row] != nil || row.emoji.length > 0);
        return [BCCardCell heightForSubtitle:row.detail width:width hasIcon:hasIcon];
    }
    return 46.0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    BCPaneSection *target = [self sectionAtIndex:section];
    if (target == nil) return nil;
    return target.header.length > 0 ? target.header : nil;
}

/// 系统按字符串生成的 footer 会自己算缩进，和我们卡片里的文字起点对不上。
/// 全部交给 viewForFooterInSection 自绘，这里返回 nil。
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return nil;
}

/// 说明文字的左缩进，对齐 NiceBarX：落在上方图标的左边缘正下方。
///
/// 卡片左边缘 BCCardSideMargin + 图标距卡片左边缘 BCCardInnerPadding
/// = 图标左边缘的屏幕位置。说明文字从这里开始，跟 NiceBarX 一致
/// （500px 对比图上两者都在 x≈48）。
- (CGFloat)footerLeftInsetForSection:(NSInteger)section {
    return BCCardSideMargin + BCCardInnerPadding;
}

/// footer 说明文字自己画，左边缘对齐卡片标题文字的起点。
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    BCPaneSection *target = [self sectionAtIndex:section];
    if (target == nil) return nil;

    NSString *text = target.footer;
    if (text.length == 0) return nil;

    return [[BCFooterView alloc] initWithText:text
                                    leftInset:[self footerLeftInsetForSection:section]];
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    BCPaneSection *target = [self sectionAtIndex:section];
    if (target == nil) return 0.01;

    // 原版版式（图2）：组标题与上一张卡片之间留出明显空隙。
    if (target.header.length > 0) return 44.0;

    // 根页面：卡片之间的留白；子页面：分组之间的留白
    if (self.rootPane) {
        return (section == 0) ? 10.0 : 20.0;
    }
    return 12.0;
}

/// 系统默认 header 文字贴顶；原版组标题贴近本组卡片（文字沉底）。
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    BCPaneSection *target = [self sectionAtIndex:section];
    if (target == nil || target.header.length == 0) return nil;
    UILabel *label = [[UILabel alloc] init];
    label.text = target.header;
    label.font = [UIFont systemFontOfSize:13.0];
    label.textColor = [UIColor secondaryLabelColor];
    label.frame = CGRectMake(BCCardSideMargin + 4.0, 24.0,
                             CGRectGetWidth(tableView.bounds) - BCCardSideMargin * 2.0 - 8.0, 17.0);
    return label;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    BCPaneSection *target = [self sectionAtIndex:section];
    if (target == nil) return 0.01;
    if (target.footer.length == 0) return 0.01;

    // 跟 BCFooterView 用同一套缩进 / 字体算高度，保证多行文字不会被截断
    CGFloat width = CGRectGetWidth(tableView.bounds);
    if (width < 80.0) width = 80.0;
    return [BCFooterView heightForText:target.footer
                                 width:width
                             leftInset:[self footerLeftInsetForSection:section]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BCPaneRow *row = [self rowAtIndexPath:indexPath];

    // 滑块行：独立的 cell，标题 + 滑块 + 数值 + ± 按钮
    if (row != nil && row.rowStyle == BCPaneRowStyleSlider) {
        BCSliderCell *sliderCell = [tableView dequeueReusableCellWithIdentifier:@"BCSliderCell"
                                                                   forIndexPath:indexPath];
        sliderCell.referenceTimeAppearance=[row.extras[@"bcReferenceTimeSlider"] boolValue];
        sliderCell.unitSuffix = row.extras[@"unitSuffix"];
        CGFloat min = [row.extras[@"min"] doubleValue];
        CGFloat max = [row.extras[@"max"] doubleValue];
        CGFloat step = [row.extras[@"step"] doubleValue];
        // 原包 initializeForm 0xa7014-0xa7040 将 mainScreen.bounds.width 存入v8，
        // 距左及宽度最大值复用该宽度；428仅是参考设备的逻辑宽度。
        if ([row.extras[@"bcTimeFrameComponent"] isEqualToString:@"x"] || [row.extras[@"bcTimeFrameComponent"] isEqualToString:@"width"] || [row.extras[@"bcScreenWidthMax"] boolValue]) max = CGRectGetWidth(UIScreen.mainScreen.bounds);
        if ([row.extras[@"bcTimeFrameComponent"] isEqualToString:@"width"] || [row.extras[@"bcTimeFrameComponent"] isEqualToString:@"height"]) min = 0.0;
        if ([row.key isEqualToString:@"timelinespace"]) min = -1.0;
        if (max <= min) { min = 0.0; max = 100.0; }
        if (step <= 0.0) step = 1.0;
        NSString *leftSymbol = row.extras[@"leftSymbol"];
        NSString *rightSymbol = row.extras[@"rightSymbol"];
        if (leftSymbol.length == 0 && row.extras[@"directional"] == nil) leftSymbol = @"-";
        if (rightSymbol.length == 0 && row.extras[@"directional"] == nil) rightSymbol = @"+";
        NSString *sliderMode = row.extras[@"bcSliderMode"];
        NSUserDefaults *sliderDefaults = [self defaultsForRow:row];
        NSString *compositeKey = row.extras[@"bcCompositeKey"];
        NSInteger cellTag = [self tagForIndexPath:indexPath];
        BCPaneSection *sliderSectionForCell = [self sectionAtIndex:indexPath.section];
        BOOL firstForCell = (indexPath.row == 0);
        BOOL lastForCell = (sliderSectionForCell == nil) ||
                           (indexPath.row >= (NSInteger)sliderSectionForCell.rows.count - 1);

        if ([sliderMode isEqualToString:@"xy"]) {
            CGPoint p = CGPointMake([BCTimeCompositeValue(sliderDefaults, compositeKey, @"x") doubleValue],
                                    [BCTimeCompositeValue(sliderDefaults, compositeKey, @"y") doubleValue]);
            [sliderCell applyXYTitle:row.label
                               point:p
                                 min:min
                                 max:max
                                step:step
                      leftSymbolOne:leftSymbol
                     rightSymbolOne:rightSymbol
                      leftSymbolTwo:row.extras[@"leftSymbol2"]
                     rightSymbolTwo:row.extras[@"rightSymbol2"]
                              target:self
                              action:@selector(sliderCellChanged:)
                                 tag:cellTag];
            [sliderCell setCardRoundsTop:firstForCell bottom:lastForCell];
            [sliderCell setShowsSeparator:!lastForCell];
            return sliderCell;
        }
        if ([sliderMode isEqualToString:@"ratio"]) {
            CGFloat scale = [BCTimeCompositeValue(sliderDefaults, compositeKey, @"scale") doubleValue];
            NSString *ratio = BCTimeCompositeValue(sliderDefaults, compositeKey, @"ratio");
            [sliderCell applyRatioValue:scale
                                  ratio:ratio
                                    min:min
                                    max:max
                                   step:step
                                 detail:row.detail
                                 target:self
                                 action:@selector(sliderCellChanged:)
                            textAction:@selector(ratioTextChanged:)
                                   tag:cellTag];
            [sliderCell setCardRoundsTop:firstForCell bottom:lastForCell];
            [sliderCell setShowsSeparator:!lastForCell];
            return sliderCell;
        }

        [sliderCell applyTitle:row.label
                         value:[[self storedValueForRow:row] doubleValue]
                           min:min
                           max:max
                          step:step
                   leftSymbol:leftSymbol
                  rightSymbol:rightSymbol
                        target:self
                        action:@selector(sliderCellChanged:)
                           tag:cellTag];

        // 7 个滑块行连成一张卡片：首尾圆角衔接。
        // 全局统一：每个非末行之间都画一条淡灰细线（和图二参考线一致），
        // 不再按 plist 的 separator 字段挑着画，避免有的行有线有的行没线。
        BCPaneSection *sliderSection = [self sectionAtIndex:indexPath.section];
        BOOL first = (indexPath.row == 0);
        BOOL last = (sliderSection == nil) || (indexPath.row >= (NSInteger)sliderSection.rows.count - 1);
        [sliderCell setCardRoundsTop:first bottom:last];
        [sliderCell setShowsSeparator:!last];
        return sliderCell;
    }

    // 代码编辑 + 工具按钮行
    if (row != nil && row.rowStyle == BCPaneRowStyleCode) {
        BCCodeCell *codeCell = [tableView dequeueReusableCellWithIdentifier:@"BCCodeCell"
                                                               forIndexPath:indexPath];
        NSArray *titles = row.extras[@"buttons"];
        // bcStyle=buttons 为纯按钮卡：code 传 nil 隐藏文本框，只保留按钮组
        BOOL buttonsOnly = [row.extras[@"bcStyle"] isEqualToString:@"buttons"];
        [codeCell applyCode:(buttonsOnly ? nil : [self stringForRow:row])
                     titles:titles
                     actions:nil
                     target:self
                     action:@selector(codeCellEvent:)
                        tag:[self tagForIndexPath:indexPath]];
        return codeCell;
    }

    BCCardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BCCardCell"
                                                       forIndexPath:indexPath];
    BCPaneSection *section = [self sectionAtIndex:indexPath.section];

    // 卡片圆角衔接：同一 section 内第一行只圆上两角、最后一行只圆下两角，
    // 中间行直角，多行看起来才是一整张连续的卡片。
    BOOL isFirstRow = (indexPath.row == 0);
    BOOL isLastRow = (section == nil) || (indexPath.row >= (NSInteger)section.rows.count - 1);
    [cell setCardRoundsTop:isFirstRow bottom:isLastRow];

    // 除最后一行外都画一条细分隔线
    [cell setShowsSeparator:!isLastRow];

    if (row == nil) {
        [cell applyIcon:nil emoji:nil title:@"未读取到选项配置" subtitle:@"" chevron:NO accessoryView:nil];
        return cell;
    }

    if (row.rowStyle == BCPaneRowStyleInfoCenter ||
        row.rowStyle == BCPaneRowStyleInfoLeft) {
        NSString *text = [self resolveVersionPlaceholder:row.label];
        [cell applyText:text centered:(row.rowStyle == BCPaneRowStyleInfoCenter) accent:NO];
        return cell;
    }

    if (row.rowStyle == BCPaneRowStyleButton) {
        NSString *text = [self resolveVersionPlaceholder:row.label];
        [cell applyText:text centered:YES accent:YES];
        return cell;
    }

    NSString *detail = row.detail;

    // 图标只用在根页面的分类卡片上。子页面（第二页）是开关 / 输入 / 分段控件，
    // NiceBarX 这类页面都是纯文字 + 附件，不需要图标占位，
    // 去掉后标题从卡片内边距起点开始，整页更干净。
    UIImage *rowIcon = self.rootPane ? [self iconForRow:row] : nil;
    NSString *rowEmoji = self.rootPane ? row.emoji : nil;

    // 图二：3 项以上的多值行显示「当前值 >」，所以值按钮与箭头同时出现。
    // 开关 / 分段 / 输入框行不显示箭头，避免和附件重叠。
    BOOL wantsChevron = row.childController.length > 0 || [row.extras[@"bcAppPicker"] boolValue];
    if ([row.cellName isEqualToString:@"PSMultiValueSpecifier"] &&
        (row.titles.count > 2 || row.pushesMultiValuePage)) {
        wantsChevron = YES;
    }
    // 复用 cell 时必须显式同步，避免时间页紧凑排版残留到其它页面。
    [cell setTimeSwitchLayout:[row.extras[@"bcTimeSwitchLayout"] boolValue]];
    [cell applyIcon:rowIcon
              emoji:rowEmoji
              title:[self resolveVersionPlaceholder:row.label]
           subtitle:detail
            chevron:wantsChevron
      accessoryView:[self accessoryViewForRow:row indexPath:indexPath]];

    return cell;
}

#pragma mark - 附件控件

- (UIView *)accessoryViewForRow:(BCPaneRow *)row indexPath:(NSIndexPath *)indexPath {
    NSString *cellName = row.cellName;

    if ([cellName isEqualToString:@"PSSwitchCell"]) {
        UISwitch *control = [[UISwitch alloc] init];
        control.tag = [self tagForIndexPath:indexPath];
        control.on = [self boolForRow:row];
        [control addTarget:self
                    action:@selector(switchChanged:)
          forControlEvents:UIControlEventValueChanged];
        return control;
    }

    if ([row.key isEqualToString:@"tm_mode_mclolor"]) {
        // 原版样式（图4）：当前值 + 橙色描边「常用」小标签，右缘对齐不溢出。
        UILabel *value = [[UILabel alloc] init];
        value.text = [self stringForRow:row];
        value.font = [UIFont systemFontOfSize:15];
        value.textColor = [UIColor secondaryLabelColor];
        value.textAlignment = NSTextAlignmentRight;
        UILabel *badge = [[UILabel alloc] init];
        badge.text = @"常用";
        badge.font = [UIFont systemFontOfSize:11];
        badge.textColor = [UIColor colorWithRed:1.0 green:0.58 blue:0.0 alpha:1.0];
        badge.textAlignment = NSTextAlignmentCenter;
        badge.layer.cornerRadius = 4.0;
        badge.layer.borderWidth = 1.0;
        badge.layer.borderColor = badge.textColor.CGColor;
        badge.clipsToBounds = YES;
        badge.translatesAutoresizingMaskIntoConstraints = NO;
        [badge.widthAnchor constraintGreaterThanOrEqualToConstant:38.0].active = YES;
        [badge.heightAnchor constraintEqualToConstant:18.0].active = YES;
        UIStackView *box = [[UIStackView alloc] initWithArrangedSubviews:@[value, badge]];
        box.axis = UILayoutConstraintAxisHorizontal;
        box.spacing = 6.0;
        box.alignment = UIStackViewAlignmentCenter;
        [badge.widthAnchor constraintEqualToConstant:40.0].active = YES;
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = [self tagForIndexPath:indexPath];
        [button addTarget:self action:@selector(commonColorTapped:) forControlEvents:UIControlEventTouchUpInside];
        box.translatesAutoresizingMaskIntoConstraints = NO;
        box.userInteractionEnabled = NO;
        [button addSubview:box];
        [NSLayoutConstraint activateConstraints:@[
            [box.leadingAnchor constraintEqualToAnchor:button.leadingAnchor],
            [box.trailingAnchor constraintEqualToAnchor:button.trailingAnchor],
            [box.topAnchor constraintEqualToAnchor:button.topAnchor],
            [box.bottomAnchor constraintEqualToAnchor:button.bottomAnchor],
        ]];
        return button;
    }
    if ([cellName isEqualToString:@"PSEditTextCell"]) {
        UITextField *field = [[UITextField alloc] initWithFrame:CGRectZero];
        field.tag = [self tagForIndexPath:indexPath];
        field.text = [self stringForRow:row];
        NSString *placeholder = row.extras[@"bcPlaceholder"];
        field.placeholder = placeholder.length ? placeholder :
                            (row.defaultValue != nil ? [row.defaultValue description] : @"");
        field.textAlignment = NSTextAlignmentRight;
        field.font = [UIFont systemFontOfSize:15.0];
        field.textColor = [UIColor secondaryLabelColor];
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.delegate = self;
        [field addTarget:self
                  action:@selector(textFieldChanged:)
        forControlEvents:UIControlEventEditingChanged];
        return field;
    }

    if ([row.extras[@"bcAppPicker"] boolValue]) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        NSArray *selected = [[self defaultsForRow:row] objectForKey:row.key];
        NSString *value = [NSString stringWithFormat:@"%lu 个", (unsigned long)([selected isKindOfClass:NSArray.class] ? selected.count : 0)];
        [button setTitle:value forState:UIControlStateNormal];
        [button setTitleColor:UIColor.secondaryLabelColor forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:15.0];
        button.tag = [self tagForIndexPath:indexPath];
        [button addTarget:self action:@selector(appPickerTapped:) forControlEvents:UIControlEventTouchUpInside];
        [button sizeToFit];
        return button;
    }

    // PSSegmentCell 一律渲染成真正的分段控件（原包「最近打开应用」是 0/1/2/3 四段），
    // 只有普通多值行才走「当前值 >」按钮/二级页。
    if ([cellName isEqualToString:@"PSSegmentCell"]) {
        UISegmentedControl *segment = [[UISegmentedControl alloc] initWithItems:row.titles];
        segment.tag = [self tagForIndexPath:indexPath];
        NSInteger index = [self indexForRow:row];
        if (index < 0 || index >= (NSInteger)row.titles.count) index = 0;
        segment.selectedSegmentIndex = index;
        [segment addTarget:self
                    action:@selector(segmentChanged:)
          forControlEvents:UIControlEventValueChanged];
        return segment;
    }

    if ([cellName isEqualToString:@"PSMultiValueSpecifier"]) {
        if (row.titles.count == 2 && !row.pushesMultiValuePage) {
            UISegmentedControl *segment = [[UISegmentedControl alloc] initWithItems:row.titles];
            segment.tag = [self tagForIndexPath:indexPath];
            NSInteger index = [self indexForRow:row];
            segment.selectedSegmentIndex = (index >= 0 && index < 2) ? index : 0;
            [segment addTarget:self
                        action:@selector(segmentChanged:)
              forControlEvents:UIControlEventValueChanged];
            return segment;
        }

        // 3 项以上的多值行不能用静态 Label：点击必须能弹出选项，
        // 否则用户看到当前值却永远改不了（旧版「命令属性/常用颜色」就是这个 bug）。
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        [button setTitle:[self titleForRow:row] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:15.0];
        button.tag = [self tagForIndexPath:indexPath];
        [button addTarget:self
                   action:@selector(multiValueTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [button sizeToFit];
        return button;
    }

    return nil;
}

#pragma mark - 附件控件回调

- (void)switchChanged:(UISwitch *)sender {
    BCPaneRow *row = [self rowForTag:sender.tag];
    if (row == nil || row.key.length == 0) return;
    NSUserDefaults *defaults = [self defaultsForRow:row];
    [defaults setBool:sender.isOn forKey:row.key];
    [defaults synchronize];
    BCPostPrefsChanged();
    // 开关切换走原包 XLForm 的增量显隐动画（Fade 行 / Automatic 分组）。
    [self refreshVisibleRowsAnimated];

    // 原包 NiceBarX：开启 iPadDock 时弹安全模式提醒（USE_IPAD_DOCK_DETAIL_MORE）。
    // 截图二确认是系统 Alert：标题「提示」+ 单按钮「确定」，开关保持打开。
    if (sender.isOn && [row.key isEqualToString:@"USE_IPAD_DOCK"]) {
        NSString *message = @"如果开启该功能导致安全模式,可以尝试关闭接力(设置-通用-隔空播放与接力-接力)功能";
        UIAlertController *alert =
            [UIAlertController alertControllerWithTitle:@"提示"
                                                message:message
                                         preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定"
                                                 style:UIAlertActionStyleDefault
                                               handler:nil]];
        // reloadData 与 present 放同一帧会互相打断，下一轮主队列再弹保证稳定出现
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentViewController:alert animated:YES completion:nil];
        });
    }

    // 原包 ADAPTIVE_X_CODE_TIP：开启水平自动适应时的单次「提示 / 确定」弹窗。
    NSString *adaptiveMessage = row.extras[@"bcAlertMessage"];
    if (sender.isOn && adaptiveMessage.length > 0) {
        NSString *title = row.extras[@"bcAlertTitle"] ?: @"提示";
        NSString *button = row.extras[@"bcAlertButton"] ?: @"确定";
        UIAlertController *adaptiveAlert =
            [UIAlertController alertControllerWithTitle:title
                                                message:adaptiveMessage
                                         preferredStyle:UIAlertControllerStyleAlert];
        [adaptiveAlert addAction:[UIAlertAction actionWithTitle:button
                                                          style:UIAlertActionStyleDefault
                                                        handler:nil]];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self presentViewController:adaptiveAlert animated:YES completion:nil];
        });
    }
}

- (void)commonColorTapped:(UIButton *)sender {
    BCPaneRow *row = [self rowForTag:sender.tag];
    if (!row) return;
    BCCommonColorController *picker = [[BCCommonColorController alloc] init];
    picker.initialColor = [self stringForRow:row];
    __weak typeof(self) weakSelf = self;
    picker.useColor = ^(NSString *hex) {
        BCBaseListController *owner = weakSelf;
        if (!owner) return;
        NSUserDefaults *d = [owner defaultsForRow:row];
        [d setObject:hex forKey:row.key]; [d synchronize]; BCPostPrefsChanged();
        [owner.paneTable reloadData];
    };
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:picker];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}

- (void)textFieldChanged:(UITextField *)sender {
    BCPaneRow *row = [self rowForTag:sender.tag];
    if (row == nil || row.key.length == 0) return;
    NSUserDefaults *d = [self defaultsForRow:row];
    NSString *compositeKey=row.extras[@"bcCompositeKey"];
    NSString *compositeComponent=row.extras[@"bcCompositeComponent"];
    NSString *text=(sender.text ?: @"");
    if (compositeKey.length && compositeComponent.length) {
        // Composite string fields (e.g. indicatorscale ratio "1:1") write into the
        // backing value, never into the virtual key used only to lay out the cell.
        BCTimeWriteComposite(d,compositeKey,compositeComponent,text);
    } else if (row.extras[@"bcTimeFrameComponent"]) {
        double number=[text doubleValue];
        if (isfinite(number)) BCTimeWriteFrameComponent(d,row.extras[@"bcTimeFrameComponent"],number);
    } else {
        [d setObject:text forKey:row.key];
    }
    [d synchronize];
    BCPostPrefsChanged();
}

- (void)segmentChanged:(UISegmentedControl *)sender {
    BCPaneRow *row = [self rowForTag:sender.tag];
    NSInteger index = sender.selectedSegmentIndex;
    if (row == nil || row.key.length == 0 || index < 0 || index >= (NSInteger)row.titles.count) return;
    id value = index < (NSInteger)row.values.count ? row.values[index] : @(index);
    NSUserDefaults *defaults = [self defaultsForRow:row];
    [defaults setObject:value forKey:row.key];
    [defaults synchronize];
    BCPostPrefsChanged();
    [self refreshVisibleRows];
}

- (void)pushAppWhitelistPageForRow:(BCPaneRow *)row {
    if (row == nil || row.key.length == 0) return;
    BCAppWhitelistController *picker = [[BCAppWhitelistController alloc]
        initWithPreferenceKey:row.key suite:row.suite];
    UINavigationController *host = [self navigationHost];
    if (host != nil) [host pushViewController:picker animated:YES];
    else {
        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:picker];
        [self presentViewController:navigation animated:YES completion:nil];
    }
}

- (void)appPickerTapped:(UIButton *)sender {
    BCPaneRow *row = [self rowForTag:sender.tag];
    if ([row.extras[@"bcAppPicker"] boolValue]) [self pushAppWhitelistPageForRow:row];
}

/// 根据 plist 元数据进入二级选项页，选择后写入映射值并返回。
- (void)pushMultiValuePageForRow:(BCPaneRow *)row {
    if (row == nil || row.key.length == 0 || row.titles.count == 0) return;
    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithCapacity:row.titles.count];
    for (id title in row.titles) [titles addObject:[title description] ?: @""];
    NSInteger selected = [self indexForRow:row];
    if (selected < 0 || selected >= (NSInteger)titles.count) selected = 0;

    __weak typeof(self) weakSelf = self;
    NSArray *values = row.values.count == titles.count ? row.values : @[];
    id stored = [self storedValueForRow:row];
    NSDictionary *selectedValues = [stored isKindOfClass:[NSDictionary class]] ? stored : @{};
    BCMultiValueListController *picker = [[BCMultiValueListController alloc]
        initWithTitle:row.label
               titles:titles
               values:values
        selectedIndex:selected
         multiSelect:row.multiSelect
        selectedValues:selectedValues
     selectionHandler:^(id value) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        [[strongSelf defaultsForRow:row] setObject:value forKey:row.key];
        [[strongSelf defaultsForRow:row] synchronize];
        BCPostPrefsChanged();
        [strongSelf.paneTable reloadData];
    }];

    UINavigationController *host = [self navigationHost];
    if (host != nil) {
        [host pushViewController:picker animated:YES];
    } else {
        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:picker];
        [self presentViewController:navigation animated:YES completion:nil];
    }
}

/// 多值行：标记了 bcPushesMultiValuePage 的进入二级页，其余使用底部 action sheet。
- (void)multiValueTapped:(UIButton *)sender {
    BCPaneRow *row = [self rowForTag:sender.tag];
    if (row == nil || row.key.length == 0 || row.titles.count == 0) return;
    if (row.pushesMultiValuePage) {
        [self pushMultiValuePageForRow:row];
        return;
    }

    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:row.label
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSInteger i = 0; i < (NSInteger)row.titles.count; i++) {
        NSInteger index = i;
        NSString *title = [row.titles[i] description] ?: @"";
        UIAlertAction *action = [UIAlertAction actionWithTitle:title
                                                         style:UIAlertActionStyleDefault
                                                       handler:^(UIAlertAction *_) {
            id value = row.values.count == row.titles.count ? row.values[index] : @(index);
            [[self defaultsForRow:row] setObject:value forKey:row.key];
            [[self defaultsForRow:row] synchronize];
            BCPostPrefsChanged();
            [self.paneTable reloadData];
        }];
        [sheet addAction:action];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    sheet.popoverPresentationController.sourceView = sender;
    sheet.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

/// 滑块 / ± 按钮的值变化写回偏好
- (void)sliderCellChanged:(BCSliderCell *)sender {
    BCPaneRow *row = [self rowForTag:sender.tag];
    if (row == nil || row.key.length == 0) return;
    NSUserDefaults *d = [self defaultsForRow:row];
    NSString *component = row.extras[@"bcTimeFrameComponent"];
    NSString *compositeKey = row.extras[@"bcCompositeKey"];
    NSString *compositeComponent = row.extras[@"bcCompositeComponent"];
    NSString *sliderMode = row.extras[@"bcSliderMode"];
    NSString *writeDescription = nil;

    if ([sliderMode isEqualToString:@"xy"]) {
        NSString *part = sender.componentIndex == 2 ? @"y" : @"x";
        CGFloat value = sender.componentIndex == 2 ? sender.currentPoint.y : sender.currentPoint.x;
        if (!BCTimeWriteComposite(d, compositeKey, part, @(value))) return;
        writeDescription = [NSString stringWithFormat:@"%@.%@=%.1f", compositeKey, part, value];
    } else if ([sliderMode isEqualToString:@"ratio"]) {
        if (!BCTimeWriteComposite(d, compositeKey, @"scale", @(sender.currentValue))) return;
        writeDescription = [NSString stringWithFormat:@"%@.scale=%.1f", compositeKey, sender.currentValue];
    } else if (component.length) {
        if (!BCTimeWriteFrameComponent(d, component, sender.currentValue)) return;
        writeDescription = [NSString stringWithFormat:@"%@=%.1f", row.key, sender.currentValue];
    } else if (compositeKey.length && compositeComponent.length) {
        if (!BCTimeWriteComposite(d, compositeKey, compositeComponent, @(sender.currentValue))) return;
        writeDescription = [NSString stringWithFormat:@"%@.%@=%.1f", compositeKey, compositeComponent, sender.currentValue];
    } else {
        [d setObject:@(sender.currentValue) forKey:row.key];
        writeDescription = [NSString stringWithFormat:@"%@=%.1f", row.key, sender.currentValue];
    }
    NSLog(@"BarCraft slider write: %@ suite=%@", writeDescription, row.suite);
    [d synchronize];
    // 本项目使用同 suite + Darwin 通知传递实时值。
    BCPostPrefsChanged();
}

- (void)ratioTextChanged:(BCSliderCell *)sender {
    BCPaneRow *row = [self rowForTag:sender.tag];
    if (row == nil || row.key.length == 0) return;
    NSUserDefaults *d = [self defaultsForRow:row];
    NSString *compositeKey = row.extras[@"bcCompositeKey"];
    NSString *ratio = [sender.ratioText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!BCTimeWriteComposite(d, compositeKey, @"ratio", ratio ?: @"")) return;
    NSLog(@"BarCraft ratio write: %@.ratio=%@ suite=%@", compositeKey, ratio, row.suite);
    [d synchronize];
    BCPostPrefsChanged();
}

/// 代码框内容变化 / 工具按钮点击。
/// 按钮 tag = 行 tag + 序号，通过 tag 范围区分是代码还是按钮。
- (void)codeCellEvent:(id)sender {
    if ([sender isKindOfClass:[BCCodeCell class]]) {
        BCCodeCell *cell = (BCCodeCell *)sender;
        BCPaneRow *row = [self rowForTag:cell.cellTag];
        // 纯按钮卡（bcSkipSave）无代码可存，避免把空串写进虚拟键
        if (row != nil && row.key.length > 0 && row.extras[@"bcSkipSave"] == nil) {
            NSUserDefaults *defaults = [self defaultsForRow:row];
            [defaults setObject:(cell.currentCode ?: @"") forKey:row.key];
            [defaults synchronize];
        }
        return;
    }

    if ([sender isKindOfClass:[UIButton class]]) {
        UIButton *button = (UIButton *)sender;
        NSArray *actions = @[@"timeCodeCommands", @"timeCodeColors",
                             @"timeCodeFillColors", @"timeCodeVideo", @"timeCodeIcons"];
        NSInteger index = button.tag - BCTagBase;
        if (index >= 0 && index < (NSInteger)actions.count) {
            SEL sel = NSSelectorFromString(actions[index]);
            if ([self respondsToSelector:sel]) {
                #pragma clang diagnostic push
                #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
                [self performSelector:sel];
                #pragma clang diagnostic pop
            }
        }
    }
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];

    BCPaneRow *row = [self rowAtIndexPath:indexPath];
    if (row == nil) return;

    if (row.childController.length > 0) {
        [self pushChildControllerNamed:row.childController];
        return;
    }

    if ([row.extras[@"bcAppPicker"] boolValue]) {
        [self pushAppWhitelistPageForRow:row];
        return;
    }

    if ([row.cellName isEqualToString:@"PSMultiValueSpecifier"] && row.pushesMultiValuePage) {
        [self pushMultiValuePageForRow:row];
        return;
    }

    if (row.rowStyle == BCPaneRowStyleInfoCenter ||
        row.rowStyle == BCPaneRowStyleInfoLeft) {
        if ([row.label containsString:@"更新日志"]) {
            [self showChangelog];
            return;
        }
        if ([row.label containsString:@"关于"]) {
            [self showAbout];
            return;
        }
        return;
    }

    if (row.action.length == 0) return;
    if (![self respondsToSelector:NSSelectorFromString(row.action)]) return;

    SEL action = NSSelectorFromString(row.action);
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    [self performSelector:action];
    #pragma clang diagnostic pop
}

#pragma mark - 子页面跳转

- (void)pushChildControllerNamed:(NSString *)name {
    Class childClass = NSClassFromString(name);
    if (childClass == Nil) return;
    if (![childClass isSubclassOfClass:[BCBaseListController class]]) return;

    UIViewController *next = [[childClass alloc] init];
    if (next == nil) return;

    UINavigationController *host = [self navigationHost];
    if (host != nil) {
        [host pushViewController:next animated:YES];
        return;
    }

    // 没有导航栈就自己包一个模态出来
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:next];
    [self presentViewController:nav animated:YES completion:nil];
}

- (UINavigationController *)navigationHost {
    if (self.navigationController != nil) return self.navigationController;

    UIViewController *parent = self.parentViewController;
    while (parent != nil) {
        if (parent.navigationController != nil) return parent.navigationController;
        parent = parent.parentViewController;
    }
    return nil;
}

#pragma mark - 页面动作

/// 时间代码相关的 5 个工具按钮（对齐 NiceBarX 底部）
- (void)timeCodeCommands {
    [self showMessageWithTitle:@"命令及属性"
                       message:@"可用命令：text 文本 / size 字号 / weight 字重 / offset 偏移 / color 颜色。\n示例：(text=HH:mm,size=19,weight=7)"];
}
- (void)timeCodeColors {
    [self showMessageWithTitle:@"常用颜色" message:@"常用颜色：#FFFFFF 白 / #000000 黑 / #CDCDCD 灰 / #FF4FA3 粉 / #34C77B 绿。"];
}
- (void)timeCodeFillColors {
    [self showMessageWithTitle:@"填充颜色" message:@"在代码里用 color=#RRGGBB 指定文字颜色，用 bg=#RRGGBB 指定背景色。"];
}
- (void)timeCodeVideo {
    [self showMessageWithTitle:@"视频教程" message:@"时间代码写法：每个模块用括号包裹，逗号分隔属性。\n例如 (text=HH:mm,size=19,weight=7)"];
}
- (void)timeCodeIcons {
    [self showMessageWithTitle:@"通用图标" message:@"可在 text 里直接写 SF Symbols 名称，例如 moon.fill、sun.fill。"];
}

/// 导航栏「存档」：对应参考插件的保存/读取/删除存档操作表。
- (void)archivePage {
    UIAlertController *sheet =
        [UIAlertController alertControllerWithTitle:@"菜单选择"
                                            message:nil
                                     preferredStyle:UIAlertControllerStyleActionSheet];
    __weak __typeof(self) weakSelf = self;
    [sheet addAction:[UIAlertAction actionWithTitle:@"保存存档"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        [weakSelf saveArchiveSnapshot];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"读取存档"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        [weakSelf loadArchiveSnapshot];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"删除存档"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
        [weakSelf deleteArchiveSnapshot];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover != nil) {
        UIBarButtonItem *archiveButton = self.navigationItem.rightBarButtonItems.lastObject;
        popover.barButtonItem = archiveButton;
        popover.permittedArrowDirections = UIPopoverArrowDirectionUp;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (NSDictionary<NSString *, id> *)currentPageSnapshot {
    NSMutableDictionary *snapshot = [NSMutableDictionary dictionary];
    for (BCPaneSection *section in self.allPaneSections) {
        for (BCPaneRow *row in section.rows) {
            if (row.key.length == 0) continue;
            id value = [self storedValueForRow:row];
            NSString *compositeKey=row.extras[@"bcCompositeKey"];
            if (row.extras[@"bcTimeFrameComponent"]) {
                snapshot[@"timeframe"] = NSStringFromCGRect(BCTimeReadFrame([self defaultsForRow:row]));
            } else if (compositeKey.length) {
                // Store the real backing key so archive/restore round-trips composite values.
                id backing=[[self defaultsForRow:row] objectForKey:compositeKey];
                if (backing != nil) snapshot[compositeKey]=backing;
            } else if (value != nil && value != [NSNull null]) snapshot[row.key] = value;
        }
    }
    return snapshot;
}

- (void)saveArchiveSnapshot {
    NSDictionary *snapshot = [self currentPageSnapshot];
    if (snapshot.count == 0) {
        [self showMessageWithTitle:@"存档" message:@"当前没有可保存的设置。"];
        return;
    }
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite];
    [defaults setObject:snapshot forKey:@"bc.utility.savedArchive"];
    [defaults synchronize];
    [self showMessageWithTitle:@"存档" message:@"当前实用功能设置已保存。"];
}

- (void)loadArchiveSnapshot {
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite];
    NSDictionary *snapshot = [defaults dictionaryForKey:@"bc.utility.savedArchive"];
    if (![snapshot isKindOfClass:NSDictionary.class] || snapshot.count == 0) {
        [self showMessageWithTitle:@"存档" message:@"没有已保存的实用功能存档。"];
        return;
    }
    NSMutableSet<NSString *> *allowedKeys = [NSMutableSet set];
    for (BCPaneSection *section in self.allPaneSections) {
        for (BCPaneRow *row in section.rows) {
            NSString *compositeKey=row.extras[@"bcCompositeKey"];
            if (row.extras[@"bcTimeFrameComponent"]) [allowedKeys addObject:@"timeframe"];
            else if (compositeKey.length) [allowedKeys addObject:compositeKey];
            else if (row.key.length > 0) [allowedKeys addObject:row.key];
        }
    }
    NSUInteger restored = 0;
    for (NSString *key in snapshot) {
        if (![allowedKeys containsObject:key]) continue;
        [defaults setObject:snapshot[key] forKey:key];
        restored++;
    }
    [defaults synchronize];
    BCPostPrefsChanged();
    [self refreshVisibleRows];
    [self showMessageWithTitle:@"存档" message:[NSString stringWithFormat:@"已读取 %lu 项实用功能设置。", (unsigned long)restored]];
}

- (void)deleteArchiveSnapshot {
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite];
    if ([defaults objectForKey:@"bc.utility.savedArchive"] == nil) {
        [self showMessageWithTitle:@"存档" message:@"没有可删除的实用功能存档。"];
        return;
    }
    [defaults removeObjectForKey:@"bc.utility.savedArchive"];
    [defaults synchronize];
    [self showMessageWithTitle:@"存档" message:@"实用功能存档已删除。"];
}

/// 实际落盘：把本页所有值写入偏好并通知 Hook（供「生效」调用）。
- (void)saveCurrentPage {
    [self.view endEditing:YES];
    // 生效读取当前代码框，不依赖旧偏好缓存或先重置页面。
    for (UITableViewCell *cell in self.paneTable.visibleCells) {
        if ([cell isKindOfClass:BCCodeCell.class]) [self codeCellEvent:cell];
    }
    NSUserDefaults *suite = [[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite];
    for (BCPaneSection *section in self.allPaneSections ?: self.paneSections) {
        for (BCPaneRow *row in section.rows) {
            if (row.key.length == 0) continue;
            NSUserDefaults *defaults = [self defaultsForRow:row];
            // Composite rows only define a virtual key for cell layout. Writing the
            // component value back to it would corrupt preferences; the real backing
            // key was already updated by sliderCellChanged:/textFieldChanged:.
            if (row.extras[@"bcTimeFrameComponent"] || row.extras[@"bcCompositeKey"] || row.extras[@"bcSkipSave"]) continue;
            id value = [self storedValueForRow:row];
            if (value != nil) {
                [defaults setObject:value forKey:row.key];
                // 兜底：时间页的键再同步进固定 suite，保证 Hook 侧一定读得到
                if ([row.key hasPrefix:@"time"]) [suite setObject:value forKey:row.key];
            }
        }
    }
    [suite synchronize];
    BCPostPrefsChanged();
}

/// 导航栏「生效」：把改好的设置落盘并立即让 Hook 应用。
/// 不再 respring —— Hook 监听 Darwin 通知即时重绘，重启只会拖慢并可能进安全模式。
- (void)applySettings {
    [self saveCurrentPage];
    [self showMessageWithTitle:@"生效" message:@"设置已保存并即时生效。"];
}

/// 导航栏「导出」：把全部 BarCraft 偏好导出成 plist 文件并调起系统分享。
- (void)exportArchive {
    NSUserDefaults *suite = [[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite];
    NSMutableDictionary *archive = [NSMutableDictionary dictionary];
    NSDictionary *all = [suite dictionaryRepresentation];
    for (NSString *key in all) {
        // 只导出 BarCraft 自己的键，避免把 NSUserDefaults 的系统内部键一起带出去。
        if ([key hasPrefix:@"time"] || [key hasPrefix:@"bc"] ||
            [key rangeOfString:@"barcraft" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            archive[key] = all[key];
        }
    }

    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    [fmt setDateFormat:@"yyyyMMdd-HHmmss"];
    NSString *name = [NSString stringWithFormat:@"BarCraft-%@-%@.plist",
                      BC_VERSION_STRING, [fmt stringFromDate:[NSDate date]]];
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:name];

    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:archive
                                                             format:NSPropertyListXMLFormat_v1_0
                                                            options:0
                                                              error:&error];
    if (data == nil || ![data writeToFile:path atomically:YES]) {
        [self showMessageWithTitle:@"导出失败"
                           message:error.localizedDescription ?: @"无法写入临时文件。"];
        return;
    }

    NSURL *url = [NSURL fileURLWithPath:path];
    UIActivityViewController *activity =
        [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                          applicationActivities:nil];
    UIPopoverPresentationController *popover = activity.popoverPresentationController;
    if (popover != nil) {
        popover.sourceView = self.view;
        popover.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds),
                                        CGRectGetMaxY(self.view.bounds) - 40.0, 1.0, 1.0);
        popover.permittedArrowDirections = 0;
    }
    [self presentViewController:activity animated:YES completion:nil];
}

/// 「导入配置」：调起系统文件选择器，选之前导出的 plist，读回偏好并刷新 Hook。
- (void)importArchive {
    if (@available(iOS 14.0, *)) {
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc]
                initWithDocumentTypes:@[@"com.apple.property-list"]
                               inMode:UIDocumentPickerModeImport];
        picker.delegate = self;
        picker.allowsMultipleSelection = NO;
        self.importPicker = picker;
        [self presentViewController:picker animated:YES completion:nil];
    } else {
        [self showMessageWithTitle:@"导入配置"
                           message:@"需要 iOS 14 或更高版本。"];
    }
}

#pragma mark - UIDocumentPickerDelegate

- (void)documentPicker:(UIDocumentPickerViewController *)controller
 didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    self.importPicker = nil;
    if (urls.count == 0) return;
    NSURL *url = urls[0];
    BOOL accessing = [url startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:url];
    NSError *error = nil;
    NSDictionary *dict = nil;
    if (data != nil) {
        dict = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                          format:NULL
                                                           error:&error];
    }
    if (accessing) [url stopAccessingSecurityScopedResource];

    if (![dict isKindOfClass:[NSDictionary class]]) {
        [self showMessageWithTitle:@"导入失败"
                           message:error.localizedDescription ?: @"文件不是有效的配置。"];
        return;
    }

    NSUserDefaults *suite = [[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite];
    for (NSString *key in dict) {
        if ([key hasPrefix:@"time"] || [key hasPrefix:@"bc"] ||
            [key rangeOfString:@"barcraft" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            [suite setObject:dict[key] forKey:key];
        }
    }
    [suite synchronize];
    BCPostPrefsChanged();
    [self.paneTable reloadData];
    [self showMessageWithTitle:@"导入配置"
                       message:[NSString stringWithFormat:@"已导入 %lu 项设置，状态栏已刷新。",
                                (unsigned long)dict.count]];
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    self.importPicker = nil;
}

- (void)resetPage {
    // 跨进程读取（Hook 进程）需要显式 synchronize；滑块写入链有这一步，重置之前遗漏。
    for (BCPaneSection *section in self.allPaneSections ?: self.paneSections) {
        for (BCPaneRow *row in section.rows) {
            if (row.key.length == 0) continue;
            NSUserDefaults *d = [self defaultsForRow:row];
            NSString *compositeKey=row.extras[@"bcCompositeKey"];
            if (row.extras[@"bcTimeFrameComponent"]) {
                [d setObject:@"{{10,2},{80,40}}" forKey:@"timeframe"];
            } else if (compositeKey.length) {
                // Restore the backing value from the row default (a plain string) once;
                // repeated components of the same key resolve to the same default.
                NSString *fallback=BCTimeCompositeDefault(compositeKey);
                if (fallback) [d setObject:fallback forKey:compositeKey];
                else [d removeObjectForKey:compositeKey];
            } else if (row.defaultValue != nil) {
                [d setObject:row.defaultValue forKey:row.key];
            } else {
                [d removeObjectForKey:row.key];
            }
            [d synchronize];
        }
    }
    [self refreshVisibleRows];
    BCPostPrefsChanged();
}

- (void)resetGesture        { [self resetPage]; }
- (void)resetWeather        { [self resetPage]; }
- (void)resetUtility        { [self resetPage]; }
- (void)resetAppIcons       { [self resetPage]; }
- (void)resetEscape         { [self resetPage]; }
- (void)resetFloating       { [self resetPage]; }
- (void)resetTime           { [self resetPage]; }
- (void)resetBattery        { [self resetPage]; }
- (void)resetExtras         { [self resetPage]; }
- (void)resetSpeed          { [self resetPage]; }
- (void)resetIcons          { [self resetPage]; }
- (void)resetFloatPosition  { [self resetPage]; }
- (void)resetSystemStatus   { [self resetPage]; }

- (void)manageTimeStyles {
    [self showMessageWithTitle:@"时间样式"
                        message:@"时间文本、格式与 AM/PM 文案在本页直接编辑，保存后自动生效。"];
}

- (void)manageWeatherStyles {
    [self showMessageWithTitle:@"天气样式"
                        message:@"位置来源在「位置（纬度,经度）」里填写，例如 31.23,121.47；留空则尝试自动定位。"];
}

- (void)weatherHelp {
    [self showMessageWithTitle:@"天气帮助"
                        message:@"数据来自 Open-Meteo 免费接口，无需 API Key，刷新频率按分钟计。"];
}

- (void)respring {
    [self.view endEditing:YES];
    if (notify_post("com.research.barcraft/logout") != NOTIFY_STATUS_OK) {
        [self showMessageWithTitle:@"安全注销未执行" message:@"发送注销通知失败。"];
    }
}

#pragma mark - 弹窗

- (void)showAbout {
    NSString *message =
        [NSString stringWithFormat:@"BarCraft %@\n\n"
                                   "原创 iOS 状态栏定制 Tweak，零第三方依赖。\n"
                                   "时间显示设置已接入 SpringBoard 真实 Hook，改好点「生效」即时刷新。",
                                   BC_VERSION_STRING];
    [self showMessageWithTitle:@"关于 BarCraft" message:message];
}

- (void)showChangelog {
    NSString *message =
        [NSString stringWithFormat:@"BarCraft %@\n\n"
                                   "1.5.0  排除应用 1:1 复刻原包：SpringBoard 侧 isHidden 生成可见 App 清单，\n"
                                   "       面板只读清单，杜绝白色占位图标的系统服务。\n"
                                   "1.4.9  充电小窗按原包 isOnAC 信号判定，开关打开即补弹。\n"
                                   "1.4.8  修复排除应用列表全空：改用图标可用性过滤 + 降级保护。\n"
                                   "1.4.7  排除应用按原包 isHidden 规则过滤系统服务；移植充电小窗提示 Toast。\n"
                                   "1.4.6  排除应用图标改用原包私有 API 按 bundleID 取图（灰占位修复）；\n"
                                   "       「最近打开应用」改为 0/1/2/3 四段控件。\n"
                                   "1.4.5  点击 iPadDock 弹出原包安全模式提示（标题「提示」/单按钮「确定」）；\n"
                                   "       排除应用页 1:1 复刻原包：搜索框 + 右上角「全不选」+ 圆角应用图标 cell。\n"
                                   "1.3.5  按 NiceBarX 原包二进制实测常量重做菜单：字号16、边距12、圆角6、箭头10x6、内边距20。\n"
                                   "1.3.4  菜单右移贴近按钮、上移、字号16。\n"
                                   "1.3.3  菜单字号恢复20、每行48、文字居中，对齐 NiceBarX 参考图大字排版。\n"
                                   "1.3.2  菜单对齐参考图下方尺寸：宽100、每行34、圆角8、字号12、箭头10x7。\n"
                                   "1.3.1  菜单按参考图红框重排：宽120、每行40、圆角10、字号14，文字左对齐。\n"
                                   "1.3.0  菜单改为紧凑浮层：小圆角、小箭头、字号对齐参考图，去掉系统弹窗的大圆角。\n"
                                   "1.2.9  缩小安全注销、更新日志菜单：宽124点、每行52点、字号16点。\n"
                                   "1.2.8  菜单改为右上角深灰箭头浮窗；更新日志改为版本分组滚动页面，底部固定关闭按钮；移除卡片行间阴影带，统一淡灰细分隔线。\n"
                                   "1.2.7  菜单仅保留安全注销和更新日志，移除强制终止进程。\n"
                                   "1.2.6  按 NiceBarX 反编译对齐 hook 链：\n"
                                   "       updatedDisplayItemsWithData / applyUpdate:toDisplayItem，\n"
                                   "       用 shortTimeDisplayIdentifier 精确定位时间项；\n"
                                   "       存档改为弹出「导出配置 / 导入配置」两个选项\n"
                                   "1.2.5  修复安装后电池图标消失（不再误隐藏系统图标）；\n"
                                   "       时间默认字号改 14pt、不再强制撑大 label；\n"
                                   "       「生效/存档」写入即通知 Hook 即时刷新，无需 respring；\n"
                                   "       新增「导出」按钮导出全部偏好为 plist\n"
                                   "1.2.4  时间页全部 21 项真实 Hook：锁屏 / 铃铛 / 活动视图 /\n"
                                   "       系统图标 / 农历 / 语言 / 字体全部生效\n"
                                   "1.2.3  时间显示设置真实 Hook：状态栏时间按代码 / 位置 /\n"
                                   "       字体 / 颜色 / 每秒刷新全部生效\n"
                                   "1.1.3  隐藏系统原生满宽分隔线，全局只保留自绘淡灰细线\n"
                                   "1.1.2  全局分隔线统一：所有滑块行都显示淡灰细线\n"
                                   "1.1.1  分隔线统一为参考图细淡发丝线：1 物理像素、\n"
                                   "       左右对称贯通，关闭系统原生分隔线避免双线灰段\n"
                                   "1.1.0  分隔线贯通整行并调淡；滑块行连成一张卡片\n"
                                   "        （首尾圆角衔接、行间细线）\n"
                                   "1.0.9  时间设置页 1:1 重排：滑块行 / 代码框 /\n"
                                   "        工具按钮 / 存档生效按钮\n"
                                   "1.0.8  去掉卡片黑色描边改柔和阴影；图标放大并重做\n"
                                   "        为 iOS SF Symbols 风格（纯色符号/圆形徽标）\n"
                                   "1.0.7  排版对齐 NiceBarX：卡片更贴边更宽、图标缩小、\n"
                                   "        说明文字对齐图标左边缘\n"
                                   "1.0.6  说明文字缩进对齐卡片标题；子页面去掉图标；\n"
                                   "        修复暗黑模式按下标题栏闪白\n"
                                   "1.0.5  UI 重做：卡片改为自绘（白底 + 圆角 + 描边 + 投影），\n"
                                   "        页面底色改浅灰、左右留 16pt，多行卡片首尾圆角衔接；\n"
                                   "        全套图标重做（渐变 + 高光 + 内阴影 + 符号投影）\n"
                                   "1.0.4  修复点击面板闪退（第二处）：接管系统表格协议方法，\n"
                                   "        避免 PSListController 读空 _specifiers 时越界\n"
                                   "1.0.3  显式链接 Preferences 私有框架，PSListController 有提供方；\n"
                                   "        面板不再替换 self.view；根页面新增运行时诊断行\n"
                                   "1.0.2  入口用 detail 键指定控制器，补齐 NSPrincipalClass\n"
                                   "1.0.1  设置面板按 NiceBarX 卡片样式 1:1 重绘\n"
                                   "1.0.0  首个可运行版本",
                                   BC_VERSION_STRING];
    BCChangelogController *controller = [[BCChangelogController alloc] initWithReleaseText:message];
    controller.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        controller.sheetPresentationController.detents = @[[UISheetPresentationControllerDetent largeDetent]];
        controller.sheetPresentationController.prefersGrabberVisible = NO;
        controller.sheetPresentationController.preferredCornerRadius = 12.0;
    }
    [self presentViewController:controller animated:YES completion:nil];
}

- (void)showMessageWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
                                               style:UIAlertActionStyleDefault
                                             handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

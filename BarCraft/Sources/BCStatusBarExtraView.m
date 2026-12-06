// ============================================================
// BCStatusBarExtraView.m
// 不改动系统 Item 的绘制逻辑，额外叠加三个 UILabel：
//   1) 实时网速（↑ 上行 / ↓ 下行）
//   2) 用户自定义状态栏标签
//   3) 天气（Open-Meteo，经 BCWeatherManager 刷新）
// 位置默认居中，可用 X/Y 偏移微调。
// ============================================================

#import "BCStatusBarExtraView.h"
#import "BCPreferences.h"
#import "BCNetworkSpeedMonitor.h"
#import "BCWeatherManager.h"

@interface BCStatusBarExtraView ()
@property (nonatomic, strong) UILabel *speedLabel;
@property (nonatomic, strong) UILabel *customLabel;
@property (nonatomic, strong) UILabel *weatherLabel;
@end

@implementation BCStatusBarExtraView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];

        _speedLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _speedLabel.backgroundColor = [UIColor clearColor];
        _speedLabel.textAlignment = NSTextAlignmentLeft;
        _speedLabel.lineBreakMode = NSLineBreakByClipping;
        [self addSubview:_speedLabel];

        _customLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _customLabel.backgroundColor = [UIColor clearColor];
        _customLabel.textAlignment = NSTextAlignmentLeft;
        _customLabel.lineBreakMode = NSLineBreakByClipping;
        [self addSubview:_customLabel];

        _weatherLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _weatherLabel.backgroundColor = [UIColor clearColor];
        _weatherLabel.textAlignment = NSTextAlignmentLeft;
        _weatherLabel.lineBreakMode = NSLineBreakByClipping;
        _weatherLabel.hidden = YES;
        [self addSubview:_weatherLabel];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onSpeedUpdated:)
                                                     name:BCNetworkSpeedDidUpdateNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onWeatherUpdated:)
                                                     name:BCWeatherDidUpdateNotification
                                                   object:nil];
        [self refresh];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)onSpeedUpdated:(NSNotification *)notification {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled || !prefs.netSpeedEnabled) {
        self.speedLabel.text = nil;
        return;
    }
    self.speedLabel.text = [BCNetworkSpeedMonitor sharedInstance].combinedText;
    [self setNeedsLayout];
}

- (void)onWeatherUpdated:(NSNotification *)notification {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled || !prefs.weatherEnabled) return;
    // 统一走 refresh：覆盖显隐开关（手势切换）与文本更新两种情况
    [self refresh];
}

- (void)refresh {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    BOOL showSpeed = prefs.enabled && prefs.netSpeedEnabled;
    BOOL showCustom = prefs.enabled && prefs.customLabelEnabled && prefs.customLabelText.length > 0;
    BOOL showWeather = prefs.enabled && prefs.weatherEnabled
                       && [BCWeatherManager sharedInstance].showWeatherNow
                       && [BCWeatherManager sharedInstance].displayText.length > 0;

    self.speedLabel.hidden = !showSpeed;
    self.customLabel.hidden = !showCustom;
    self.weatherLabel.hidden = !showWeather;

    UIColor *defaultColor = [UIColor whiteColor];
    self.speedLabel.text = showSpeed ? [BCNetworkSpeedMonitor sharedInstance].combinedText : nil;
    self.customLabel.text = showCustom ? prefs.customLabelText : nil;
    self.weatherLabel.text = showWeather ? [BCWeatherManager sharedInstance].displayText : nil;

    CGFloat speedSize = prefs.netSpeedFontSize > 0 ? prefs.netSpeedFontSize : 11.0;
    CGFloat customSize = prefs.customLabelFontSize > 0 ? prefs.customLabelFontSize : 11.0;
    self.speedLabel.font = [UIFont systemFontOfSize:speedSize weight:UIFontWeightMedium];
    self.customLabel.font = [UIFont systemFontOfSize:customSize weight:UIFontWeightMedium];
    self.weatherLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];

    self.speedLabel.textColor = [prefs colorForKey:@"netSpeedColor" fallback:defaultColor];
    self.customLabel.textColor = [prefs colorForKey:@"customLabelColor" fallback:defaultColor];

    // weatherAutoColor：跟随深浅色自动取色；关闭时保持白色
    if (prefs.weatherAutoColor) {
        self.weatherLabel.textColor = [prefs isDarkStyle] ? [UIColor whiteColor] : [UIColor blackColor];
    } else {
        self.weatherLabel.textColor = [UIColor whiteColor];
    }

    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    BCPreferences *prefs = [BCPreferences sharedInstance];
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat height = CGRectGetHeight(self.bounds);

    [self.speedLabel sizeToFit];
    [self.customLabel sizeToFit];
    [self.weatherLabel sizeToFit];

    CGFloat gap = 8.0;
    CGFloat totalWidth = 0;
    if (!self.speedLabel.hidden) totalWidth += CGRectGetWidth(self.speedLabel.frame);
    if (!self.customLabel.hidden) {
        totalWidth += CGRectGetWidth(self.customLabel.frame);
        if (!self.speedLabel.hidden) totalWidth += gap;
    }
    if (!self.weatherLabel.hidden) {
        totalWidth += CGRectGetWidth(self.weatherLabel.frame);
        if (!self.speedLabel.hidden || !self.customLabel.hidden) totalWidth += gap;
    }

    CGFloat baseX = (width - totalWidth) / 2.0 + prefs.customLabelXOffset + prefs.globalXOffset;
    CGFloat baseY = (height - MAX(MAX(CGRectGetHeight(self.speedLabel.frame),
                                      CGRectGetHeight(self.customLabel.frame)),
                                  CGRectGetHeight(self.weatherLabel.frame))) / 2.0
                    + prefs.customLabelYOffset + prefs.globalYOffset;

    CGFloat x = baseX;
    if (!self.speedLabel.hidden) {
        self.speedLabel.frame = CGRectMake(x, baseY,
                                           CGRectGetWidth(self.speedLabel.frame),
                                           CGRectGetHeight(self.speedLabel.frame));
        x += CGRectGetWidth(self.speedLabel.frame) + gap;
    }
    if (!self.customLabel.hidden) {
        self.customLabel.frame = CGRectMake(x, baseY,
                                            CGRectGetWidth(self.customLabel.frame),
                                            CGRectGetHeight(self.customLabel.frame));
        x += CGRectGetWidth(self.customLabel.frame) + gap;
    }
    if (!self.weatherLabel.hidden) {
        self.weatherLabel.frame = CGRectMake(x, baseY,
                                             CGRectGetWidth(self.weatherLabel.frame),
                                             CGRectGetHeight(self.weatherLabel.frame));
    }
}

@end

// ============================================================================
// BarCraft - SpringBoard 全局状态栏 Hook
// 原创实现 | iOS 15 ~ iOS 17 | RootHide + ElleKit | Cephei 配置
//
// iOS 状态栏私有类版本差异说明（重要）：
//   iOS 15 ~ 15.7 : 大量使用 UIStatusBarXxxItemView / UIStatusBarForegroundView
//   iOS 16.0 ~ 16.3: 引入 _UIStatusBarItem 体系，item 通过 -applyUpdate:toDisplayItem:
//                    把数据写入 _UIStatusBarStringView / _UIStatusBarImageView
//   iOS 16.4 ~ 16.7: 灵动岛机型时间视图改为 -pillTimeView，其余 item 仍走老路径
//   iOS 17.x       : 沿用 _UIStatusBarItem 体系，部分 view 的 ivar 名有微调，
//                    因此本工程统一使用 KVC 多候选键查找，避免写死单一 ivar。
//
// 所有 hook 均在 %orig 之后修改视图，不改变系统原有数据流与布局计算。
// 只 Hook SpringBoard（Makefile 的 INSTALL_TARGET_PROCESSES），不做 App 内公开 API 方案。
// ============================================================================

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <SystemConfiguration/CaptiveNetwork.h>
#import <objc/runtime.h>
#import "Sources/BCPreferences.h"
#import "Sources/BCNetworkSpeedMonitor.h"
#import "Sources/BCStatusBarExtraView.h"
#import "Sources/BCWeatherManager.h"
#import "Sources/BCSpringBoardOverlay.h"

// ----------------------------------------------------------------------------
// 私有类前向声明：仅为编译期类型检查，不依赖任何 SDK 私有头文件
// ----------------------------------------------------------------------------
@interface _UIStatusBarItem : NSObject
@end
@interface _UIStatusBarTimeItem : _UIStatusBarItem
@end
@interface _UIStatusBarSignalStrengthItem : _UIStatusBarItem
@end
@interface _UIStatusBarServiceItem : _UIStatusBarItem
@end
@interface _UIStatusBarWifiItem : _UIStatusBarItem
@end
@interface _UIStatusBarBatteryItem : _UIStatusBarItem
@end
@interface _UIStatusBarForegroundView : UIView
@end

// 附加视图在前景视图上的 tag，避免重复添加
static NSInteger const kBCExtraViewTag = 0x42435246; // "BCRF"
// 自定义后缀/SSID 标签的 tag
static NSInteger const kBCSuffixTag = 0x42435346;    // "BCSF"
// 记录状态栏原始高度，避免 layoutSubviews 中重复叠加高度调整
static char kBCOriginalHeightKey;
// 标记某个 view 是被本插件隐藏的，便于偏好改回时恢复
static char kBCHiddenByUsKey;

#pragma mark - 通用工具

/// 按顺序尝试多个 KVC 键，返回第一个 UIView。不同 iOS 版本 ivar 名不同，这里做兼容。
static UIView *BCFirstView(id owner, NSArray<NSString *> *keys) {
    if (!owner) return nil;
    for (NSString *key in keys) {
        id value = nil;
        @try {
            value = [owner valueForKey:key];
        } @catch (__unused NSException *exception) {
            continue;
        }
        if ([value isKindOfClass:[UIView class]]) return value;
    }
    return nil;
}

/// 递归查找 root 下第一个 UILabel
static UILabel *BCDeepLabel(UIView *root) {
    if (!root) return nil;
    if ([root isKindOfClass:[UILabel class]]) return (UILabel *)root;
    for (UIView *subview in root.subviews) {
        UILabel *found = BCDeepLabel(subview);
        if (found) return found;
    }
    return nil;
}

/// 递归查找 root 下第一个 UIImageView
static UIImageView *BCDeepImageView(UIView *root) {
    if (!root) return nil;
    if ([root isKindOfClass:[UIImageView class]]) return (UIImageView *)root;
    for (UIView *subview in root.subviews) {
        UIImageView *found = BCDeepImageView(subview);
        if (found) return found;
    }
    return nil;
}

/// 安全读取 KVC 整数值
static NSInteger BCIntValue(id owner, NSString *key) {
    if (!owner) return 0;
    id value = nil;
    @try {
        value = [owner valueForKey:key];
    } @catch (__unused NSException *exception) {
        return 0;
    }
    return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
}

/// 按用户格式生成时间文本（自定义文案 / 日期追加 / AM-PM 替换）
static NSString *BCFormattedTimeString(BCPreferences *prefs) {
    NSString *result = nil;

    if (prefs.timeCustomTextEnabled && prefs.timeCustomText.length > 0) {
        result = prefs.timeCustomText;
    } else {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [NSLocale currentLocale];
        NSString *format = prefs.timeFormat.length > 0 ? prefs.timeFormat : @"HH:mm";
        [formatter setDateFormat:format];
        result = [formatter stringFromDate:[NSDate date]];
    }

    if (prefs.ampmCustomEnabled) {
        NSString *lower = [result lowercaseString];
        if ([lower containsString:@"am"]) {
            result = [result stringByReplacingOccurrencesOfString:@"AM" withString:prefs.ampmAMText];
            result = [result stringByReplacingOccurrencesOfString:@"am" withString:prefs.ampmAMText];
        } else if ([lower containsString:@"pm"]) {
            result = [result stringByReplacingOccurrencesOfString:@"PM" withString:prefs.ampmPMText];
            result = [result stringByReplacingOccurrencesOfString:@"pm" withString:prefs.ampmPMText];
        } else if ([lower containsString:@"上午"]) {
            result = [result stringByReplacingOccurrencesOfString:@"上午" withString:prefs.ampmAMText];
        } else if ([lower containsString:@"下午"]) {
            result = [result stringByReplacingOccurrencesOfString:@"下午" withString:prefs.ampmPMText];
        }
    }

    if (prefs.dateAppendEnabled && prefs.dateFormat.length > 0) {
        NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
        dateFormatter.locale = [NSLocale currentLocale];
        [dateFormatter setDateFormat:prefs.dateFormat];
        NSString *date = [dateFormatter stringFromDate:[NSDate date]];
        result = [result stringByAppendingFormat:@" %@", date];
    }
    return result ?: @"";
}

/// 读取当前 Wi-Fi 名称。注意：iOS 14+ 需要定位授权，SpringBoard 无授权时可能返回 nil，
/// 此时回退为 @"WiFi"，不做任何网络请求。
static NSString *BCCurrentSSID(void) {
    NSArray *interfaces = CFBridgingRelease(CNCopySupportedInterfaces());
    for (NSString *interface in interfaces) {
        NSDictionary *info = CFBridgingRelease(CNCopyCurrentNetworkInfo((__bridge CFStringRef)interface));
        if (info[@"SSID"]) return info[@"SSID"];
    }
    return @"WiFi";
}

/// 画一个自定义信号图（圆点或条形），用于「自定义信号样式」
static UIImage *BCSignalImage(NSInteger style, NSInteger bars, UIColor *color) {
    UIColor *tint = color ?: [UIColor whiteColor];
    // block 捕获的是常量副本，clamp 必须在 block 外完成
    if (bars < 0) bars = 0;
    if (bars > 4) bars = 4;
    CGSize size = CGSizeMake(24, 16);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        if (style == 1) {
            // 圆点样式
            for (NSInteger i = 0; i < 4; i++) {
                CGFloat x = 2 + i * 6;
                CGRect dot = CGRectMake(x, 5, 4, 4);
                UIColor *fill = (i < bars) ? tint : [tint colorWithAlphaComponent:0.25];
                [fill setFill];
                CGContextFillEllipseInRect(context.CGContext, dot);
            }
        } else {
            // 条形样式
            for (NSInteger i = 0; i < 4; i++) {
                CGFloat h = 3 + i * 3;
                CGRect bar = CGRectMake(2 + i * 6, size.height - h, 4, h);
                UIColor *fill = (i < bars) ? tint : [tint colorWithAlphaComponent:0.25];
                [fill setFill];
                CGContextFillRect(context.CGContext, bar);
            }
        }
    }];
}

/// 画一个自定义电池外框，用于「替换电池图标」
static UIImage *BCBatteryImage(NSInteger level, UIColor *color) {
    UIColor *tint = color ?: [UIColor whiteColor];
    // block 捕获的是常量副本，clamp 必须在 block 外完成
    if (level < 0) level = 0;
    if (level > 100) level = 100;
    CGSize size = CGSizeMake(28, 14);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGRect body = CGRectMake(0.5, 1.5, 23, 11);
        [tint setStroke];
        CGContextSetLineWidth(context.CGContext, 1.2);
        CGContextStrokeRect(context.CGContext, body);
        CGRect cap = CGRectMake(24.5, 4.5, 2, 5);
        [tint setFill];
        CGContextFillRect(context.CGContext, cap);
        if (level < 0) level = 0;
        if (level > 100) level = 100;
        CGFloat innerW = 20.0 * (level / 100.0);
        CGRect fill = CGRectMake(2, 3, innerW, 8);
        [tint setFill];
        CGContextFillRect(context.CGContext, fill);
    }];
}

/// 在 view 上挂一个自定义后缀标签（运营商附属文字 / WiFi 名称 / 充电文字）
static void BCSetSuffixLabel(UIView *view, NSString *text, UIFont *font, UIColor *color) {
    if (!view) return;
    UILabel *label = [view viewWithTag:kBCSuffixTag];
    if (!label) {
        label = [[UILabel alloc] initWithFrame:CGRectZero];
        label.tag = kBCSuffixTag;
        label.backgroundColor = [UIColor clearColor];
        [view addSubview:label];
    }
    if (text.length == 0) {
        label.hidden = YES;
        label.text = nil;
        return;
    }
    label.hidden = NO;
    label.text = text;
    label.font = font ?: [UIFont systemFontOfSize:10];
    label.textColor = color ?: [UIColor whiteColor];
    [label sizeToFit];
    CGRect viewBounds = view.bounds;
    label.frame = CGRectMake(CGRectGetWidth(viewBounds) + 1,
                             (CGRectGetHeight(viewBounds) - CGRectGetHeight(label.frame)) / 2.0,
                             CGRectGetWidth(label.frame), CGRectGetHeight(label.frame));
}

/// 独立图标开关：按类名关键字匹配并隐藏，规避 iOS 15~17 类名差异
static void BCApplyIconVisibility(UIView *root) {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled) return;

    NSMutableArray<NSString *> *keywords = [NSMutableArray array];
    if (prefs.hideLocation)      [keywords addObject:@"location"];
    if (prefs.hideAlarm)         [keywords addObject:@"alarm"];
    if (prefs.hideBluetooth)     [keywords addObject:@"bluetooth"];
    if (prefs.hideVPN)           [keywords addObject:@"vpn"];
    if (prefs.hideFocus)         [keywords addObjectsFromArray:@[@"focus", @"dnd"]];
    if (prefs.hideHeadphones)    [keywords addObjectsFromArray:@[@"headphone", @"headset", @"audio"]];
    if (prefs.hideHotspot)       [keywords addObjectsFromArray:@[@"hotspot", @"tethering"]];
    if (prefs.hideAirplane)      [keywords addObject:@"airplane"];
    if (prefs.hideRotation)      [keywords addObject:@"rotation"];
    if (prefs.hideAirPlay)       [keywords addObject:@"airplay"];
    if (prefs.hideCarPlay)       [keywords addObject:@"carplay"];
    if (prefs.hideTTY)           [keywords addObject:@"tty"];
    if (prefs.hideBatteryPercent)[keywords addObjectsFromArray:@[@"batterypercent", @"batterypct"]];
    if (prefs.hideDataNetwork)   [keywords addObjectsFromArray:@[@"datanetwork", @"datanet"]];

    // 即使 keywords 为空也要遍历，用于恢复之前被隐藏的图标
    NSMutableArray *stack = [NSMutableArray arrayWithObject:root];
    while (stack.count > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        NSString *className = NSStringFromClass([view class]);
        NSString *lower = [className lowercaseString];
        BOOL matched = NO;
        for (NSString *keyword in keywords) {
            if ([lower containsString:keyword]) {
                matched = YES;
                break;
            }
        }
        if (matched) {
            view.hidden = YES;
            objc_setAssociatedObject(view, &kBCHiddenByUsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else if (objc_getAssociatedObject(view, &kBCHiddenByUsKey)) {
            // 开关关闭后恢复，避免之前隐藏的图标永久消失
            view.hidden = NO;
            objc_setAssociatedObject(view, &kBCHiddenByUsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *subview in view.subviews) [stack addObject:subview];
    }
}

#pragma mark - 时间模块

%hook _UIStatusBarTimeItem

// iOS 16.0+：item 把数据写入 displayItem；我们在 %orig 之后改写最终视图
// iOS 15.x 该方法名相同（来自 _UIStatusBarItem 基类），因此可跨版本工作
- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    %orig;

    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled) return;

    // iOS 16.4+ 灵动岛机型使用 pillTimeView；老版本使用 timeView / shortTimeView
    UIView *timeView = BCFirstView(self, @[@"pillTimeView", @"timeView", @"shortTimeView", @"timeLabel"]);
    if (!timeView) return;

    timeView.hidden = prefs.timeHidden;

    UILabel *label = BCDeepLabel(timeView);
    if (label) {
        NSString *text = BCFormattedTimeString(prefs);
        if (text.length > 0) label.text = text;

        if (prefs.timeFontSize > 0) {
            label.font = [UIFont systemFontOfSize:prefs.timeFontSize weight:UIFontWeightSemibold];
        }
        label.textColor = [prefs colorForKey:@"timeColor" fallback:label.textColor];
        label.textAlignment = NSTextAlignmentCenter;
        [label sizeToFit];
    }

    // XY 偏移
    CGAffineTransform transform = CGAffineTransformMakeTranslation(prefs.timeXOffset + prefs.globalXOffset,
                                                                   prefs.timeYOffset + prefs.globalYOffset);
    timeView.transform = transform;
}

%end

#pragma mark - 蜂窝信号 / 运营商模块

%hook _UIStatusBarSignalStrengthItem

- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    %orig;

    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled) return;

    UIView *signalView = BCFirstView(self, @[@"signalStrengthView", @"signalView", @"signalStrengthItemView"]);
    if (!signalView) return;

    signalView.hidden = prefs.signalHidden;

    UIColor *color = [prefs colorForKey:@"signalColor" fallback:nil];
    if (color) {
        signalView.tintColor = color;
        UIImageView *imageView = BCDeepImageView(signalView);
        if (imageView.image) {
            imageView.image = [imageView.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
    }

    // 自定义信号样式：1=圆点，2=条形，3=数字
    if (prefs.signalStyle == 1 || prefs.signalStyle == 2) {
        UIImageView *imageView = BCDeepImageView(signalView);
        NSInteger bars = BCIntValue(update, @"signalStrength");
        if (bars == 0) bars = BCIntValue(self, @"signalStrength");
        imageView.image = BCSignalImage(prefs.signalStyle, bars, color);
    } else if (prefs.signalStyle == 3) {
        UILabel *label = BCDeepLabel(signalView);
        if (label) {
            NSInteger bars = BCIntValue(update, @"signalStrength");
            label.text = [NSString stringWithFormat:@"%ld", (long)bars];
        }
    }

    // 信号附属文字
    BCSetSuffixLabel(signalView,
                     prefs.signalSuffixText,
                     [UIFont systemFontOfSize:10 weight:UIFontWeightMedium],
                     color);
}

%end

%hook _UIStatusBarServiceItem

- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    %orig;

    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled) return;

    UIView *serviceView = BCFirstView(self, @[@"serviceView", @"carrierView", @"stringView", @"serviceItemView"]);
    if (!serviceView) return;

    serviceView.hidden = prefs.carrierHidden;

    UILabel *label = BCDeepLabel(serviceView);
    if (label) {
        if (prefs.carrierCustomEnabled) {
            label.text = prefs.carrierText.length > 0 ? prefs.carrierText : @"";
        }
        UIColor *color = [prefs colorForKey:@"carrierColor" fallback:nil];
        if (color) label.textColor = color;
        [label sizeToFit];
    }
}

%end

#pragma mark - WiFi 模块

%hook _UIStatusBarWifiItem

- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    %orig;

    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled) return;

    UIView *wifiView = BCFirstView(self, @[@"wifiView", @"wifiStrengthView", @"wifiItemView"]);
    if (!wifiView) return;

    wifiView.hidden = prefs.wifiHidden;

    UIColor *color = [prefs colorForKey:@"wifiColor" fallback:nil];
    if (color) {
        wifiView.tintColor = color;
        UIImageView *imageView = BCDeepImageView(wifiView);
        if (imageView.image) {
            imageView.image = [imageView.image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
    }

    // 图标替换：1=实心圆点，2=自定义描边（用信号图近似绘制）
    if (prefs.wifiIconStyle == 1 || prefs.wifiIconStyle == 2) {
        UIImageView *imageView = BCDeepImageView(wifiView);
        NSInteger bars = 3;
        imageView.image = BCSignalImage(prefs.wifiIconStyle == 1 ? 1 : 2, bars, color);
    }

    wifiView.transform = CGAffineTransformMakeTranslation(prefs.wifiXOffset + prefs.globalXOffset,
                                                          prefs.wifiYOffset + prefs.globalYOffset);

    if (prefs.wifiNameEnabled) {
        BCSetSuffixLabel(wifiView, BCCurrentSSID(),
                         [UIFont systemFontOfSize:10 weight:UIFontWeightMedium],
                         color);
    }
}

%end

#pragma mark - 电池模块

%hook _UIStatusBarBatteryItem

- (void)applyUpdate:(id)update toDisplayItem:(id)displayItem {
    %orig;

    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled) return;

    UIView *batteryView = BCFirstView(self, @[@"batteryView", @"batteryItemView", @"batteryPercentView"]);
    if (!batteryView) return;

    batteryView.hidden = prefs.batteryHidden;

    UIColor *color = [prefs colorForKey:@"batteryColor" fallback:nil];
    if (color) batteryView.tintColor = color;

    NSInteger level = BCIntValue(update, @"batteryLevel");
    if (level == 0) level = BCIntValue(self, @"batteryLevel");

    if (prefs.batteryIconCustom) {
        UIImageView *imageView = BCDeepImageView(batteryView);
        imageView.image = BCBatteryImage(level, color);
    }

    UILabel *label = BCDeepLabel(batteryView);
    if (label) {
        if (prefs.batteryCustomTextEnabled) {
            label.text = prefs.batteryCustomText.length > 0 ? prefs.batteryCustomText : @"";
        }
        if (color) label.textColor = color;
        [label sizeToFit];
    }

    // 充电标识文字：优先用独立标签，避免覆盖系统百分比
    NSString *charging = @"";
    NSInteger chargingState = BCIntValue(update, @"batteryCharging");
    if (chargingState != 0 && prefs.chargingText.length > 0) charging = prefs.chargingText;
    // 低电量提示（实用功能）：非充电且电量 <= 20% 时附加提醒文字
    if (charging.length == 0 && prefs.utilityLowBatteryNotice && level > 0 && level <= 20) {
        charging = @"低电量";
    }
    if (charging.length > 0) {
        BCSetSuffixLabel(batteryView, charging,
                         [UIFont systemFontOfSize:10 weight:UIFontWeightMedium],
                         color);
    }
}

%end

#pragma mark - 全局状态栏 / 独立图标 / 附加层

%hook _UIStatusBarForegroundView

- (void)didMoveToWindow {
    %orig;

    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled) return;

    // 一键隐藏整个状态栏
    self.hidden = prefs.statusBarHidden;

    // 背景色 / 透明度
    if (prefs.statusBarBGEnabled) {
        UIColor *bg = [prefs colorForKey:@"statusBarBGColor" fallback:[UIColor blackColor]];
        self.backgroundColor = [bg colorWithAlphaComponent:prefs.statusBarBGAlpha];
    }

    // 记录原始高度，后续在 layoutSubviews 中按差值应用，避免重复叠加
    if (!objc_getAssociatedObject(self, &kBCOriginalHeightKey)) {
        objc_setAssociatedObject(self, &kBCOriginalHeightKey,
                                 @(self.bounds.size.height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    // 网速 + 自定义标签层
    BCStatusBarExtraView *extra = [self viewWithTag:kBCExtraViewTag];
    if (!extra) {
        extra = [[BCStatusBarExtraView alloc] initWithFrame:self.bounds];
        extra.tag = kBCExtraViewTag;
        [self addSubview:extra];
    }
    extra.frame = self.bounds;
    [extra refresh];

    if (prefs.netSpeedEnabled) [[BCNetworkSpeedMonitor sharedInstance] start];
    else [[BCNetworkSpeedMonitor sharedInstance] stop];

    // SpringBoard 覆盖层：隐藏刘海 / APP 图标 / 状态栏手势 / 临时提示
    CGFloat baseHeight = MAX(20.0, [objc_getAssociatedObject(self, &kBCOriginalHeightKey) doubleValue] ?: self.bounds.size.height);
    [[BCSpringBoardOverlay sharedInstance] installWithWindow:self.window
                                              statusBarHeight:baseHeight];

    // 天气数据层（面板 weatherEnabled 控制）
    if (prefs.weatherEnabled) [[BCWeatherManager sharedInstance] start];
    else [[BCWeatherManager sharedInstance] stop];

    BCApplyIconVisibility(self);
}

- (void)layoutSubviews {
    %orig;

    BCPreferences *prefs = [BCPreferences sharedInstance];
    if (!prefs.enabled) return;

    // 整体 XY 偏移（始终设置，偏角为 0 时恢复 identity）
    self.transform = CGAffineTransformMakeTranslation(prefs.globalXOffset, prefs.globalYOffset);

    // 高度调整：按首次记录的原始高度计算目标值，带容差避免 layout 循环
    CGFloat originalHeight = [objc_getAssociatedObject(self, &kBCOriginalHeightKey) doubleValue];
    if (originalHeight > 0) {
        CGFloat targetHeight = MAX(0, originalHeight + prefs.statusBarHeight);
        if (fabs(self.bounds.size.height - targetHeight) > 0.5) {
            CGRect bounds = self.bounds;
            bounds.size.height = targetHeight;
            self.bounds = bounds;
        }
    }

    // 图标间距：按 prefs.itemSpacing 对子视图做水平微调
    if (prefs.itemSpacing != 0) {
        CGFloat cursor = 0;
        for (UIView *subview in self.subviews) {
            if (subview.tag == kBCExtraViewTag) continue;
            CGRect frame = subview.frame;
            frame.origin.x += cursor;
            subview.frame = frame;
            cursor += prefs.itemSpacing;
        }
    }

    // 自定义排序：按 itemOrder 中类关键字的顺序调整 subview 层级
    if (prefs.itemOrder.length > 0) {
        NSArray *order = [prefs.itemOrder componentsSeparatedByString:@","];
        NSMutableArray *ordered = [NSMutableArray array];
        for (NSString *token in order) {
            NSString *key = [token stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (key.length == 0) continue;
            for (UIView *subview in self.subviews) {
                NSString *cls = [NSStringFromClass([subview class]) lowercaseString];
                if ([cls containsString:[key lowercaseString]] && ![ordered containsObject:subview]) {
                    [ordered addObject:subview];
                }
            }
        }
        for (UIView *subview in ordered) [self bringSubviewToFront:subview];
    }

    BCStatusBarExtraView *extra = [self viewWithTag:kBCExtraViewTag];
    if (extra) extra.frame = self.bounds;

    BCApplyIconVisibility(self);
}

%end

#pragma mark - 构造器

/// Cephei 保存偏好后会向 Darwin Notify Center 发送 <域>/ReloadPrefs
static void BCPreferencesReloadCallback(CFNotificationCenterRef center,
                                        void *observer,
                                        CFStringRef name,
                                        const void *object,
                                        CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        BCPreferences *prefs = [BCPreferences sharedInstance];
        if (prefs.netSpeedEnabled) {
            [[BCNetworkSpeedMonitor sharedInstance] setInterval:prefs.netSpeedInterval];
            [[BCNetworkSpeedMonitor sharedInstance] start];
        } else {
            [[BCNetworkSpeedMonitor sharedInstance] stop];
        }

        // 覆盖层与天气随偏好刷新
        [[BCSpringBoardOverlay sharedInstance] reload];
        if (prefs.enabled && prefs.weatherEnabled) {
            [[BCWeatherManager sharedInstance] start];
        } else {
            [[BCWeatherManager sharedInstance] stop];
        }
    });
}

%ctor {
    // 初始化配置层（HBPreferences 自动注册所有默认值与跨进程刷新）
    (void)[BCPreferences sharedInstance];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    NULL,
                                    BCPreferencesReloadCallback,
                                    CFSTR("com.research.barcraft.prefs/ReloadPrefs"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorCoalesce);
}

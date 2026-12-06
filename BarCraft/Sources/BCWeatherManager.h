// ============================================================
// BCWeatherManager.h
// 原创：状态栏天气数据层
// 数据源：Open-Meteo 免费接口（无需任何 API Key）
// 位置来源（二选一）：
//   1) weatherCode 填 "纬度,经度"（如 31.23,121.47）—— 优先使用
//   2) weatherCode 留空 —— 尝试 CLLocationManager 定位（需用户授权）
// ============================================================

#import <Foundation/Foundation.h>

/// 拉取到新天气数据后发出；userInfo 见 BCWeatherDidUpdateUserInfoText
extern NSString * const BCWeatherDidUpdateNotification;
/// userInfo 中携带格式化文本的键
extern NSString * const BCWeatherDidUpdateUserInfoText;

@interface BCWeatherManager : NSObject

+ (instancetype)sharedInstance;

/// 按 weatherRefreshInterval 启动周期刷新（会先立即刷一次）
- (void)start;
- (void)stop;

/// 立即刷新一次
- (void)refreshNow;

/// 手势「显示天气」的运行时开关（切换状态栏天气标签显隐，不落盘）
@property (nonatomic, assign) BOOL showWeatherNow;

/// 最近一次格式化文本（如 "☀️ 23°"），无数据时为 nil
@property (nonatomic, copy, readonly) NSString *displayText;

@end

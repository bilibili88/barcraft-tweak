// ============================================================
// BCNetworkSpeedMonitor.h
// 实时网速（上/下行）采集器，基于 getifaddrs 读取系统级 if_data 计数
// ============================================================

#import <Foundation/Foundation.h>

/// 网速文本更新时发出，附加视图监听此通知刷新
extern NSNotificationName const BCNetworkSpeedDidUpdateNotification;

@interface BCNetworkSpeedMonitor : NSObject

+ (instancetype)sharedInstance;

/// 启动采样（幂等）
- (void)start;
/// 停止采样
- (void)stop;
/// 更新采样间隔（秒），内部会做 0.5~5 秒的钳制
- (void)setInterval:(NSTimeInterval)interval;

@property (nonatomic, readonly, copy) NSString *uploadText;
@property (nonatomic, readonly, copy) NSString *downloadText;
/// 形如 "↑ 12.3 KB/s  ↓ 1.1 MB/s"
@property (nonatomic, readonly, copy) NSString *combinedText;

@end

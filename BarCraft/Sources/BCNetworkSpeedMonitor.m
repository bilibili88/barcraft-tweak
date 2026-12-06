// ============================================================
// BCNetworkSpeedMonitor.m
// 通过 getifaddrs 读取 en*(Wi-Fi) 与 pdp_ip*(蜂窝) 的 ifi_obytes / ifi_ibytes，
// 两次采样求差得到实时速率。只读取系统公开的网络接口统计，不涉及任何账号/ priv 数据。
// ============================================================

#import "BCNetworkSpeedMonitor.h"
#import "BCPreferences.h"
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <arpa/inet.h>

NSNotificationName const BCNetworkSpeedDidUpdateNotification = @"com.research.barcraft.netspeed.updated";

static NSString *BCFormatSpeed(double bytesPerSecond) {
    if (bytesPerSecond < 1.0) return @"0 B/s";
    if (bytesPerSecond < 1024.0) return [NSString stringWithFormat:@"%.0f B/s", bytesPerSecond];
    if (bytesPerSecond < 1024.0 * 1024.0) return [NSString stringWithFormat:@"%.1f KB/s", bytesPerSecond / 1024.0];
    return [NSString stringWithFormat:@"%.1f MB/s", bytesPerSecond / (1024.0 * 1024.0)];
}

@interface BCNetworkSpeedMonitor ()
@property (nonatomic, copy) NSString *uploadText;
@property (nonatomic, copy) NSString *downloadText;
@property (nonatomic, copy) NSString *combinedText;
@property (nonatomic, assign) uint64_t lastSent;
@property (nonatomic, assign) uint64_t lastReceived;
@property (nonatomic, assign) NSTimeInterval lastSampleTime;
@property (nonatomic, strong) dispatch_source_t timer;
@property (nonatomic, strong) dispatch_queue_t workQueue;
@property (nonatomic, assign) NSTimeInterval interval;
@end

@implementation BCNetworkSpeedMonitor

+ (instancetype)sharedInstance {
    static BCNetworkSpeedMonitor *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _uploadText = @"0 B/s";
        _downloadText = @"0 B/s";
        _combinedText = @"↑ 0 B/s  ↓ 0 B/s";
        _workQueue = dispatch_queue_create("com.research.barcraft.netspeed", DISPATCH_QUEUE_SERIAL);
        _lastSampleTime = 0;
    }
    return self;
}

/// 读取系统累计收发字节数（开机至今），en* 为 Wi-Fi，pdp_ip* 为蜂窝
- (void)readTotalSent:(uint64_t *)sent received:(uint64_t *)received {
    uint64_t s = 0, r = 0;
    struct ifaddrs *addrs = NULL;
    if (getifaddrs(&addrs) == 0 && addrs != NULL) {
        for (struct ifaddrs *cursor = addrs; cursor != NULL; cursor = cursor->ifa_next) {
            if (cursor->ifa_addr == NULL || cursor->ifa_data == NULL) continue;
            if (cursor->ifa_addr->sa_family != AF_LINK) continue;

            NSString *name = [NSString stringWithUTF8String:cursor->ifa_name ?: ""];
            if (!([name hasPrefix:@"en"] || [name hasPrefix:@"pdp_ip"])) continue;

            const struct if_data *stats = (const struct if_data *)cursor->ifa_data;
            s += stats->ifi_obytes;
            r += stats->ifi_ibytes;
        }
        freeifaddrs(addrs);
    }
    if (sent) *sent = s;
    if (received) *received = r;
}

- (void)sample {
    uint64_t sent = 0, received = 0;
    [self readTotalSent:&sent received:&received];

    NSDate *now = [NSDate date];
    NSTimeInterval nowTime = [now timeIntervalSince1970];
    NSTimeInterval deltaTime = nowTime - self.lastSampleTime;

    if (self.lastSampleTime > 0 && deltaTime > 0) {
        uint64_t sentDelta = (sent >= self.lastSent) ? (sent - self.lastSent) : 0;
        uint64_t recvDelta = (received >= self.lastReceived) ? (received - self.lastReceived) : 0;
        double up = (double)sentDelta / deltaTime;
        double down = (double)recvDelta / deltaTime;
        // 每秒变化 < 1KB 时视为空闲，避免计数器抖动导致数字乱跳
        if (up < 1024.0) up = 0;
        if (down < 1024.0) down = 0;

        NSString *upText = BCFormatSpeed(up);
        NSString *downText = BCFormatSpeed(down);
        self.uploadText = upText;
        self.downloadText = downText;
        self.combinedText = [NSString stringWithFormat:@"↑ %@  ↓ %@", upText, downText];

        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:BCNetworkSpeedDidUpdateNotification
                                                                object:self];
        });
    }

    self.lastSent = sent;
    self.lastReceived = received;
    self.lastSampleTime = nowTime;
}

- (void)setInterval:(NSTimeInterval)interval {
    if (interval < 0.5) interval = 0.5;
    if (interval > 5.0) interval = 5.0;
    // 先与旧值比较，再写入合成 ivar（消除 -Wunused-property-ivar）
    if (self.timer != nil && fabs(interval - _interval) < 0.01) return;
    _interval = interval;

    [self stop];
    [self startWithInterval:interval];
}

- (void)start {
    [self startWithInterval:[BCPreferences sharedInstance].netSpeedInterval];
}

- (void)startWithInterval:(NSTimeInterval)interval {
    if (self.timer != nil) return;
    if (interval < 0.5) interval = 0.5;
    if (interval > 5.0) interval = 5.0;

    // 立即采一次基线，下一周期开始才有速率
    [self sample];

    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.workQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(interval * NSEC_PER_SEC)),
                              (uint64_t)(interval * NSEC_PER_SEC),
                              (uint64_t)(0.1 * NSEC_PER_SEC));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        [weakSelf sample];
    });
    self.timer = timer;
    self.interval = interval;
    dispatch_resume(timer);
}

- (void)stop {
    if (self.timer == nil) return;
    dispatch_source_cancel(self.timer);
    self.timer = nil;
    self.lastSampleTime = 0;
}

@end

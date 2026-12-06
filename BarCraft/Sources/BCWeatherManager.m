// ============================================================
// BCWeatherManager.m
// 原创：Open-Meteo 免密钥天气 + 可选 CLLocationManager 定位
// 注意：本文件不涉及任何第三方闭源插件代码。
// ============================================================

#import "BCWeatherManager.h"
#import "BCPreferences.h"
#import <CoreLocation/CoreLocation.h>

NSString * const BCWeatherDidUpdateNotification = @"BCWeatherDidUpdateNotification";
NSString * const BCWeatherDidUpdateUserInfoText = @"text";

@interface BCWeatherManager () <CLLocationManagerDelegate>
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) CLLocationManager *locationManager;
@property (nonatomic, strong) NSURLSessionDataTask *currentTask;
@property (nonatomic, copy) NSString *text;
/// 最近一次定位到的位置（供重试与逆地理用）
@property (nonatomic, strong) CLLocation *lastLocation;
@property (nonatomic, copy) NSString *district;
@property (nonatomic, strong) CLGeocoder *geocoder;
@end

@implementation BCWeatherManager

+ (instancetype)sharedInstance {
    static BCWeatherManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _showWeatherNow = YES;
    }
    return self;
}

@synthesize displayText = _text;

#pragma mark - 生命周期

- (void)start {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.timer invalidate];
        NSTimeInterval interval = [BCWeatherManager refreshInterval];
        [self refreshNow];
        self.timer = [NSTimer timerWithTimeInterval:interval
                                             target:self
                                           selector:@selector(refreshNow)
                                           userInfo:nil
                                            repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
    });
}

- (void)stop {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.timer invalidate];
        self.timer = nil;
        [self.currentTask cancel];
        self.currentTask = nil;
    });
}

/// 面板「天气刷新频率」（分钟），钳制到 5 ~ 180 分钟
+ (NSTimeInterval)refreshInterval {
    BCPreferences *prefs = [BCPreferences sharedInstance];
    NSTimeInterval minutes = prefs.weatherRefreshInterval > 0 ? prefs.weatherRefreshInterval : 15.0;
    if (minutes < 5.0) minutes = 5.0;
    if (minutes > 180.0) minutes = 180.0;
    return minutes * 60.0;
}

#pragma mark - 刷新

- (void)refreshNow {
    dispatch_async(dispatch_get_main_queue(), ^{
        BCPreferences *prefs = [BCPreferences sharedInstance];
        if (!prefs.enabled || !prefs.weatherEnabled) return;

        CLLocation *location = [BCWeatherManager locationFromWeatherCode:prefs.weatherCode];
        if (location) {
            [self fetchWeatherForLocation:location];
        } else {
            // weatherCode 留空：尝试定位
            [self requestLocation];
        }
    });
}

/// 解析 "纬度,经度"（允许空格与中文逗号）；解析失败返回 nil
+ (CLLocation *)locationFromWeatherCode:(NSString *)code {
    if (code.length == 0) return nil;
    NSString *s = [code stringByReplacingOccurrencesOfString:@"，" withString:@","];
    NSArray *parts = [s componentsSeparatedByString:@","];
    if (parts.count != 2) return nil;
    double lat = [parts[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].doubleValue;
    double lon = [parts[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].doubleValue;
    if (lat < -90.0 || lat > 90.0 || lon < -180.0 || lon > 180.0) return nil;
    if (lat == 0.0 && lon == 0.0) return nil;
    return [[CLLocation alloc] initWithLatitude:lat longitude:lon];
}

- (void)requestLocation {
    if (!self.locationManager) {
        self.locationManager = [[CLLocationManager alloc] init];
        self.locationManager.delegate = self;
        self.locationManager.desiredAccuracy = kCLLocationAccuracyKilometer;
    }
    CLAuthorizationStatus status;
    if (@available(iOS 14.0, *)) {
        status = self.locationManager.authorizationStatus;
    } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        status = [CLLocationManager authorizationStatus];
#pragma clang diagnostic pop
    }
    if (status == kCLAuthorizationStatusNotDetermined) {
        [self.locationManager requestWhenInUseAuthorization];
    } else if (status == kCLAuthorizationStatusAuthorizedWhenInUse ||
               status == kCLAuthorizationStatusAuthorizedAlways) {
        [self.locationManager requestLocation];
    }
    // 被拒绝时不弹窗不重试，保持静默（README 中已说明）
}

#pragma mark - CLLocationManagerDelegate

- (void)locationManager:(CLLocationManager *)manager
     didUpdateLocations:(NSArray<CLLocation *> *)locations {
    self.lastLocation = locations.lastObject;
    if (self.lastLocation) [self fetchWeatherForLocation:self.lastLocation];
}

- (void)locationManager:(CLLocationManager *)manager
       didFailWithError:(NSError *)error {
    // 静默失败：状态栏天气保持上一次数据
}

- (void)locationManager:(CLLocationManager *)manager
didChangeAuthorizationStatus:(CLAuthorizationStatus)status {
    [self handleAuthorizationStatus:status];
}

// iOS 14+ 使用新回调；与上面的旧回调并存，两个版本都能收到
- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
    if (@available(iOS 14.0, *)) {
        [self handleAuthorizationStatus:manager.authorizationStatus];
    }
}

- (void)handleAuthorizationStatus:(CLAuthorizationStatus)status {
    if (status == kCLAuthorizationStatusAuthorizedWhenInUse ||
        status == kCLAuthorizationStatusAuthorizedAlways) {
        [self.locationManager requestLocation];
    }
}

#pragma mark - 网络请求（Open-Meteo，免密钥）

- (void)fetchWeatherForLocation:(CLLocation *)location {
    [self.currentTask cancel];

    // 「显示区县信息」开启时做一次逆地理，拿区县名
    if ([BCPreferences sharedInstance].weatherShowDistrict) {
        [self reverseGeocode:location];
    }

    NSString *urlString = [NSString stringWithFormat:
        @"https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f&current_weather=true",
        location.coordinate.latitude, location.coordinate.longitude];
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return;

    NSURLRequest *request = [NSURLRequest requestWithURL:url
                                             cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                         timeoutInterval:15.0];
    __weak typeof(self) weakSelf = self;
    self.currentTask = [[NSURLSession sharedSession] dataTaskWithURL:url
                                                    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.currentTask = nil;
            if (error || !data) return;

            NSDictionary *json = nil;
            @try {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            } @catch (__unused NSException *exception) {
                return;
            }
            NSDictionary *current = json[@"current_weather"];
            if (![current isKindOfClass:[NSDictionary class]]) return;

            double temp = [current[@"temperature"] doubleValue];
            NSInteger wmo = [current[@"weathercode"] integerValue];
            strongSelf.text = [BCWeatherManager formatTemperature:temp wmoCode:wmo district:strongSelf.district];
            [[NSNotificationCenter defaultCenter] postNotificationName:BCWeatherDidUpdateNotification
                                                                object:nil
                                                              userInfo:@{BCWeatherDidUpdateUserInfoText: strongSelf.text}];
        });
    }];
    [self.currentTask resume];
}

/// WMO 天气代码 → 简单图标（原创映射表，只覆盖常见分组）
+ (NSString *)emojiForWMOCode:(NSInteger)code {
    if (code == 0) return @"☀️";                    // 晴
    if (code >= 1 && code <= 3) return @"⛅️";       // 少云 ~ 阴
    if (code == 45 || code == 48) return @"🌫";      // 雾
    if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82)) return @"🌧"; // 雨/阵雨
    if (code >= 71 && code <= 77) return @"🌨";      // 雪
    if (code == 85 || code == 86) return @"🌨";      // 阵雪
    if (code >= 95 && code <= 99) return @"⛈";      // 雷雨
    return @"🌡";
}

+ (NSString *)formatTemperature:(double)temp wmoCode:(NSInteger)wmo district:(NSString *)district {
    NSString *tempText = [NSString stringWithFormat:@"%.0f°", temp];
    NSString *result = [NSString stringWithFormat:@"%@ %@", [BCWeatherManager emojiForWMOCode:wmo], tempText];
    if (district.length > 0) {
        result = [NSString stringWithFormat:@"%@ %@", district, result];
    }
    return result;
}

- (void)reverseGeocode:(CLLocation *)location {
    if (!self.geocoder) self.geocoder = [[CLGeocoder alloc] init];
    [self.geocoder reverseGeocodeLocation:location
                        completionHandler:^(NSArray<CLPlacemark *> *placemarks, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            CLPlacemark *placemark = placemarks.firstObject;
            NSString *name = placemark.subLocality.length > 0 ? placemark.subLocality : placemark.locality;
            if (name.length > 0) self.district = name;
        });
    }];
}

@end

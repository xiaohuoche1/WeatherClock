// WCWeatherBridge —— 注入「天气」App
//
// 为什么需要它：SpringBoard 进程在越狱环境下拿不到定位授权（系统不会给系统进程弹权限框，
// locationd 直接按 denied 处理），插件只能退到 IP 定位，精度掉到市级，卡片就显示不出城区/县。
// 「天气」App 本身有定位授权，所以在它启动时顺手取一次精确坐标，写进插件共用的偏好域，
// SpringBoard 侧读到就直接用，地名反查和温度都能精确到区县。

#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>

static NSString *const kWCBridgeSuite = @"com.jiboteng.weatherclock";
static NSString *const kWCBridgeFixKey = @"WCWeatherAppFix";

@interface WCWeatherBridge : NSObject <CLLocationManagerDelegate>
@property (nonatomic, strong) CLLocationManager *mgr;
@property (nonatomic, assign) BOOL running;
@end

@implementation WCWeatherBridge

+ (instancetype)shared {
    static WCWeatherBridge *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[WCWeatherBridge alloc] init]; });
    return s;
}

- (void)start {
    if (self.running) return;
    if (![CLLocationManager locationServicesEnabled]) return;
    CLAuthorizationStatus st = [CLLocationManager authorizationStatus];
    if (st != kCLAuthorizationStatusAuthorizedWhenInUse && st != kCLAuthorizationStatusAuthorizedAlways) return;

    self.running = YES;
    self.mgr = [[CLLocationManager alloc] init];
    self.mgr.delegate = self;
    self.mgr.desiredAccuracy = kCLLocationAccuracyHundredMeters;
    self.mgr.distanceFilter = kCLDistanceFilterNone;
    [self.mgr startUpdatingLocation];

    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        [s.mgr stopUpdatingLocation];
        s.running = NO;
    });
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    for (CLLocation *loc in locations) {
        if (![loc isKindOfClass:[CLLocation class]]) continue;
        if (loc.horizontalAccuracy <= 0 || loc.horizontalAccuracy > 1500.0) continue;
        if (fabs([loc.timestamp timeIntervalSinceNow]) > 120.0) continue;

        NSDictionary *fix = @{
            @"lat": @(loc.coordinate.latitude),
            @"lon": @(loc.coordinate.longitude),
            @"acc": @(loc.horizontalAccuracy),
            @"at":  @([[NSDate date] timeIntervalSince1970]),
        };
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCBridgeSuite];
        [d setObject:fix forKey:kWCBridgeFixKey];
        NSString *info = [NSString stringWithFormat:
            @"天气 App 同步到精确坐标 %.4f,%.4f 精度=±%.0fm（SpringBoard 侧可直接用）",
            loc.coordinate.latitude, loc.coordinate.longitude, loc.horizontalAccuracy];
        [d setObject:info forKey:@"WCWeatherAppFixInfo"];
        [d synchronize];

        [manager stopUpdatingLocation];
        self.running = NO;
        return;
    }
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    if (error.code == kCLErrorDenied) {
        [manager stopUpdatingLocation];
        self.running = NO;
    }
}

@end

__attribute__((constructor))
static void wc_bridge_init(void) {
    // 晚一点再起，不与天气 App 自己的定位抢第一帧
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[WCWeatherBridge shared] start];
    });
}

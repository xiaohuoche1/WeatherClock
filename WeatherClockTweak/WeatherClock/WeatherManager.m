#import "WeatherManager.h"
#import "WeatherClockPrefs.h"
#import "WCWeatherKitClient.h"
#import <math.h>
#import <CoreLocation/CoreLocation.h>

/// 「自动定位」模式下使用的卡片城市键（不是真实城市名，仅当缓存键/代次标识）
NSString *const kWCAutoCityKey = @"@auto";

/// 缓存有效期（秒）。内存缓存 10 分钟，磁盘缓存 6 小时（过期后用 stale-while-revalidate）
static const NSTimeInterval WCCacheTTL      = 600;
static const NSTimeInterval WCDiskTTL       = 21600;
/// 单个数据源超时
static const NSTimeInterval WCSourceTimeout = 8.0;

static NSString *const kWCDiskCacheDir = @"/var/mobile/Library/Caches/com.jiboteng.weatherclock";
static NSString *const kWCDiskCacheFile = @"weather-cache.plist";

#pragma mark - 自动定位（SpringBoard 进程内取一次坐标）

/// 只负责「拿到一次经纬度」。失败/被拒都只是回调 NO，调用方自己回退到手动城市。
@interface WCLocator : NSObject <CLLocationManagerDelegate>
@property (nonatomic, strong) CLLocationManager *mgr;
@property (nonatomic, copy, nullable) void (^pending)(double, double, BOOL);
@property (nonatomic, assign) BOOL waiting;
@property (nonatomic, strong) CLLocation *best;      // 本次等待里精度最好的一次
@property (nonatomic, assign) NSTimeInterval startedAt;
@property (nonatomic, assign) double lastLat;
@property (nonatomic, assign) double lastLon;
@property (nonatomic, assign) NSTimeInterval lastAt;
@property (nonatomic, assign) double lastAcc;        // 上次采用的精度（米），>1500 就不复用
+ (instancetype)shared;
- (void)coordinateWithTimeout:(NSTimeInterval)timeout
                   completion:(void (^)(double lat, double lon, BOOL ok))done;
@end

/// SpringBoard 里没有定位权限时用户看不到任何提示，所以把每次定位的过程写成一行字存进偏好域，
/// 设置页「定位自检」直接读这行字，就能看出到底是没权限、还是精度太差。
static void wc_storeFixInfo(NSString *s) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.jiboteng.weatherclock"];
    [d setObject:(s ?: @"") forKey:@"WCLastFixInfo"];
    [d synchronize];
}

static NSString *wc_authName(CLAuthorizationStatus st) {
    switch (st) {
        case kCLAuthorizationStatusNotDetermined: return @"未决定";
        case kCLAuthorizationStatusRestricted:    return @"受限";
        case kCLAuthorizationStatusDenied:        return @"被拒绝";
        case kCLAuthorizationStatusAuthorizedAlways: return @"始终允许";
        case kCLAuthorizationStatusAuthorizedWhenInUse: return @"使用期间";
        default: return @"未知";
    }
}

@implementation WCLocator

+ (instancetype)shared {
    static WCLocator *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[WCLocator alloc] init]; });
    return s;
}

- (CLLocationManager *)mgr {
    if (!_mgr) {
        _mgr = [[CLLocationManager alloc] init];
        _mgr.delegate = self;
        // 以前给的是「公里级」，iOS 会立刻塞一个基站/Wi-Fi 粗定位（偏差几百公里也照样回调），
        // 卡片就会显示成隔壁省的城市。改成百米级，并且自己在回调里筛精度。
        _mgr.desiredAccuracy = kCLLocationAccuracyHundredMeters;
        _mgr.distanceFilter = kCLDistanceFilterNone;
        _mgr.pausesLocationUpdatesAutomatically = NO;
    }
    return _mgr;
}

- (void)coordinateWithTimeout:(NSTimeInterval)timeout
                   completion:(void (^)(double, double, BOOL))done {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    // 10 分钟内复用上一次定位，避免每次呼出都唤醒 GPS（只复用精度够的那次）
    if (self.lastAt > 0 && now - self.lastAt < 600.0 && self.lastAcc > 0 && self.lastAcc <= 1500.0 &&
        self.lastLat != 0 && self.lastLon != 0) {
        if (done) done(self.lastLat, self.lastLon, YES);
        return;
    }
    // 同一时间只等一次，后来的直接失败回退（不让卡片卡住）
    if (self.waiting) { if (done) done(0, 0, NO); return; }
    self.waiting = YES;
    self.best = nil;
    self.startedAt = now;
    self.pending = done;

    CLAuthorizationStatus st = [CLLocationManager authorizationStatus];
    NSString *auth = wc_authName(st);
    if (st == kCLAuthorizationStatusDenied || st == kCLAuthorizationStatusRestricted) {
        wc_storeFixInfo([NSString stringWithFormat:@"授权=%@（SpringBoard 没有定位权限）→ 已回退手动城市",
                                                   auth]);
        [self finishLat:0 lon:0 ok:NO];
        return;
    }
    if (st == kCLAuthorizationStatusNotDetermined) {
        [[self mgr] requestWhenInUseAuthorization];
    }
    [[self mgr] startUpdatingLocation];

    NSTimeInterval wait = (timeout > 0 ? timeout : 10.0);
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(ws) s2 = ws;
        if (!s2 || !s2.waiting) return;
        [s2.mgr stopUpdatingLocation];
        // 超时但手里有一次「勉强能用」的定位（精度 ≤6km、5 分钟内）就用它，否则老实回退
        CLLocation *b = s2.best;
        BOOL usable = b && b.horizontalAccuracy > 0 && b.horizontalAccuracy <= 6000.0 &&
                      fabs([b.timestamp timeIntervalSinceNow]) <= 300.0;
        if (usable) {
            wc_storeFixInfo([NSString stringWithFormat:@"授权=%@ 坐标=%.4f,%.4f 精度=±%.0fm 超时后采用（偏差可能较大）",
                                                       wc_authName([CLLocationManager authorizationStatus]),
                                                       b.coordinate.latitude, b.coordinate.longitude,
                                                       b.horizontalAccuracy]);
            [s2.mgr stopUpdatingLocation];
            [s2 finishLat:b.coordinate.latitude lon:b.coordinate.longitude ok:YES];
            s2.lastAcc = b.horizontalAccuracy;
        } else {
            wc_storeFixInfo([NSString stringWithFormat:@"授权=%@ 结果=超时，没有精度合格的坐标%@",
                                                       wc_authName([CLLocationManager authorizationStatus]),
                                                       b ? [NSString stringWithFormat:@"（最好一次 ±%.0fm）", b.horizontalAccuracy] : @""]);
            [s2 finishLat:0 lon:0 ok:NO];
        }
    });
}

- (void)finishLat:(double)lat lon:(double)lon ok:(BOOL)ok {
    if (!self.waiting) return;
    self.waiting = NO;
    self.best = nil;
    void (^cb)(double, double, BOOL) = self.pending;
    self.pending = nil;
    if (ok) {
        self.lastLat = lat;
        self.lastLon = lon;
        self.lastAt = [[NSDate date] timeIntervalSince1970];
    }
    if (cb) cb(lat, lon, ok);
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    if (!self.waiting) return;
    for (CLLocation *loc in locations) {
        if (![loc isKindOfClass:[CLLocation class]]) continue;
        if (loc.horizontalAccuracy <= 0) continue;                       // 无效定位
        if (fabs([loc.timestamp timeIntervalSinceNow]) > 300.0) continue; // 太旧的缓存点
        // 精度 ≤1.5km 且是新鲜定位才当真；否则记下最好的一次继续等
        BOOL good = (loc.horizontalAccuracy <= 1500.0);
        if (!self.best || loc.horizontalAccuracy < self.best.horizontalAccuracy) self.best = loc;
        if (good) {
            NSTimeInterval cost = [[NSDate date] timeIntervalSince1970] - self.startedAt;
            wc_storeFixInfo([NSString stringWithFormat:@"授权=%@ 坐标=%.4f,%.4f 精度=±%.0fm 用时%.1fs",
                                                       wc_authName(manager.authorizationStatus),
                                                       loc.coordinate.latitude, loc.coordinate.longitude,
                                                       loc.horizontalAccuracy, cost]);
            [manager stopUpdatingLocation];
            [self finishLat:loc.coordinate.latitude lon:loc.coordinate.longitude ok:YES];
            self.lastAcc = loc.horizontalAccuracy;
            return;
        }
    }
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    if (!self.waiting) { [manager stopUpdatingLocation]; return; }
    // kCLErrorLocationUnknown 是「暂时定不出来」，继续等超时再决定，不要立刻判死
    if (error.code == kCLErrorDenied) {
        [manager stopUpdatingLocation];
        wc_storeFixInfo([NSString stringWithFormat:@"授权=%@（系统回报定位被拒绝）→ 已回退手动城市",
                                                   wc_authName(manager.authorizationStatus)]);
        [self finishLat:0 lon:0 ok:NO];
    }
}

- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
    CLAuthorizationStatus st = manager.authorizationStatus;
    if (st == kCLAuthorizationStatusAuthorizedWhenInUse || st == kCLAuthorizationStatusAuthorizedAlways) {
        if (self.waiting) [manager startUpdatingLocation];
    } else if (st == kCLAuthorizationStatusDenied || st == kCLAuthorizationStatusRestricted) {
        [self finishLat:0 lon:0 ok:NO];
    }
}

@end


#pragma mark - 城市码表（中国天气网 d1 / toy1 共用）

/// WMO weather code → 中文天气词（Open-Meteo / WeatherKit 共用）
static NSString *wc_textFromWMO(NSInteger code) {
    if (code == 0) return @"晴";
    if (code == 1) return @"晴间多云";
    if (code == 2) return @"多云";
    if (code == 3) return @"阴";
    if (code == 45 || code == 48) return @"雾";
    if (code >= 51 && code <= 57) return @"毛毛雨";
    if (code >= 61 && code <= 65) return @"雨";
    if (code == 66 || code == 67) return @"冻雨";
    if (code >= 71 && code <= 77) return @"雪";
    if (code >= 80 && code <= 82) return @"阵雨";
    if (code == 85 || code == 86) return @"阵雪";
    if (code == 95) return @"雷阵雨";
    if (code >= 96) return @"雷阵雨伴冰雹";
    return @"多云";
}

/// 中国天气网 weathercode（d00 / n00 / d01 ...）→ 中文
static NSString *wc_textFromCNCode(NSString *code, NSString *fallback) {
    if (code.length < 3) return fallback.length ? fallback : @"多云";
    NSString *digits = [code substringFromIndex:1];
    NSInteger n = digits.integerValue;
    // 中国天气网 00-30 现象的简化映射
    if (n == 0) return @"晴";
    if (n == 1) return @"多云";
    if (n == 2) return @"阴";
    if (n >= 3 && n <= 4) return @"阵雨";
    if (n >= 5 && n <= 6) return @"雷阵雨";
    if (n >= 7 && n <= 8) return @"小雨";
    if (n == 9) return @"中雨";
    if (n >= 10 && n <= 12) return @"大雨";
    if (n >= 13 && n <= 15) return @"暴雨";
    if (n >= 16 && n <= 17) return @"大暴雨";
    if (n == 18) return @"特大暴雨";
    if (n >= 19 && n <= 21) return @"小雪";
    if (n >= 22 && n <= 23) return @"中雪";
    if (n >= 24 && n <= 25) return @"大雪";
    if (n >= 26 && n <= 28) return @"暴雪";
    if (n == 29) return @"浮尘";
    if (n == 30) return @"扬沙";
    if (n == 31) return @"沙尘暴";
    if (n >= 45 && n <= 46) return @"雾";
    if (n >= 53 && n <= 54) return @"霾";
    return fallback.length ? fallback : @"多云";
}

/// AQI 数值 → 等级中文
static NSString *wc_aqiLevel(NSInteger aqi) {
    if (aqi <= 0) return @"--";
    if (aqi <= 50) return @"优";
    if (aqi <= 100) return @"良";
    if (aqi <= 150) return @"轻度污染";
    if (aqi <= 200) return @"中度污染";
    if (aqi <= 300) return @"重度污染";
    return @"严重污染";
}

#pragma mark - WeatherManager

@interface WeatherManager ()
/// 每城市独立在途请求（关键修复：不再共用一个 pending，避免轮播互相覆盖）
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<WCWeatherCompletion> *> *pendingByCity;
/// 每城市请求序号，用于丢弃过期回调
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *generationByCity;
/// 内存缓存
@property (nonatomic, strong) NSMutableDictionary<NSString *, WCCurrentCondition *> *memCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *memCacheTime;

/// 城市搜索中间结果
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *codeNames;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *codeProvinces;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *codeLevel;   // 1=省 2=市 3=区县 4=街道
@property (nonatomic, assign) BOOL nameAmbiguous;
@property (nonatomic, assign) BOOL provinceSpecified;

/// 自动定位失败后改走手动城市链的一次性开关
@property (nonatomic, assign) BOOL bypassAuto;
/// 自动定位最近一次失败时间（120s 内不再等 GPS）
@property (nonatomic, assign) NSTimeInterval autoFailAt;
/// 定位兜底时手动城市名（用于卡片上的地名显示）
@property (nonatomic, copy, nullable) NSString *autoFallbackCity;

- (void)fallbackFromAutoForCity:(NSString *)city generation:(NSInteger)gen;
- (NSString *)manualCityName;
- (NSString *)labelForCity:(NSString *)city;

- (void)resolveCandidates:(NSArray<NSString *> *)codes province:(NSString *)prov
                     query:(NSString *)query completion:(void (^)(NSArray<NSString *> *))done;

// —— 前置声明：这些返回值不是对象类型，先声明可避免 clang 误推断为 id 造成截断
- (BOOL)isChineseText:(NSString *)text;
- (BOOL)isDistrictLevel:(NSString *)name;
- (BOOL)isStreetLevel:(NSString *)name;
- (BOOL)isAllDigits:(NSString *)s;
- (NSString *)stripAdminSuffix:(NSString *)name;
- (NSString *)numberFromText:(NSString *)text;
- (NSInteger)extractInt:(NSString *)text;
- (NSInteger)feelsLikeWithTemp:(double)t humidity:(NSInteger)rh windLevel:(NSInteger)wl;
- (NSString *)iconNameForText:(NSString *)text;
- (NSString *)dressTipForLow:(NSInteger)low condition:(NSString *)cond;
- (NSString *)compassForDegree:(double)deg;
- (NSString *)timePartOfISO:(NSString *)iso;
- (NSString *)weekdayLabelForOffset:(NSInteger)off;
- (NSString *)displayNameFor:(NSString *)base code:(NSString *)code typed:(NSString *)typed;
- (nullable NSDictionary *)jsonObjectFromJS:(NSString *)src varName:(NSString *)name;
- (nullable WCCurrentCondition *)parseCN:(NSData *)data code:(NSString *)code city:(NSString *)city;
- (nullable WCCurrentCondition *)parseOpenMeteo:(NSDictionary *)json city:(NSString *)city;
- (nullable WCCurrentCondition *)parseWeather:(NSDictionary *)json city:(NSString *)city code:(NSString *)code;
- (double)cachedLatForCity:(NSString *)city;
- (double)cachedLonForCity:(NSString *)city;
- (void)storeCoord:(double)lat lon:(double)lon forCity:(NSString *)city;
- (void)geocodeOne:(NSString *)city completion:(void (^)(NSDictionary *_Nullable))done;
- (void)geocodeLegacy:(NSString *)city completion:(void (^)(NSDictionary *_Nullable))done;
- (BOOL)autoLocationEnabled;
- (NSString *)autoPlaceName;
- (void)refreshAutoPlaceNameLat:(double)lat lon:(double)lon;
@end

@implementation WCDayForecast
- (instancetype)init { if (self = [super init]) { _precipProb = -1; } return self; }
@end

@implementation WCCurrentCondition

- (instancetype)init {
    if (self = [super init]) {
        _precipProb = -1;
        _aqiLevel = @"--";
        _conditionText = @"--";
        _forecasts = @[];
        _fetchedAt = [[NSDate date] timeIntervalSince1970];
    }
    return self;
}

/// 磁盘缓存需要序列化，手写 encode/decode（不依赖 NSSecureCoding 声明）
- (void)encodeWithCoder:(NSCoder *)c {
    [c encodeObject:_locationName forKey:@"locationName"];
    [c encodeObject:_cityCode     forKey:@"cityCode"];
    [c encodeObject:_conditionText forKey:@"conditionText"];
    [c encodeObject:_aqiLevel     forKey:@"aqiLevel"];
    [c encodeObject:_windText     forKey:@"windText"];
    [c encodeObject:_dressTip     forKey:@"dressTip"];
    [c encodeObject:_sunrise      forKey:@"sunrise"];
    [c encodeObject:_sunset       forKey:@"sunset"];
    [c encodeObject:_sourceName   forKey:@"sourceName"];
    [c encodeInteger:_tempC      forKey:@"tempC"];
    [c encodeInteger:_feelsLikeC forKey:@"feelsLikeC"];
    [c encodeInteger:_lowC       forKey:@"lowC"];
    [c encodeInteger:_highC      forKey:@"highC"];
    [c encodeInteger:_aqi        forKey:@"aqi"];
    [c encodeInteger:_humidity   forKey:@"humidity"];
    [c encodeInteger:_windLevel  forKey:@"windLevel"];
    [c encodeInteger:_precipProb forKey:@"precipProb"];
    [c encodeDouble:_fetchedAt   forKey:@"fetchedAt"];
    NSMutableArray *arr = [NSMutableArray array];
    for (WCDayForecast *d in _forecasts) {
        [arr addObject:@{@"w":d.weekday ?: @"", @"c":d.conditionText ?: @"",
                         @"i":d.iconName ?: @"", @"lo":@(d.lowC), @"hi":@(d.highC), @"pp":@(d.precipProb)}];
    }
    [c encodeObject:arr forKey:@"forecasts"];
}

- (instancetype)initWithCoder:(NSCoder *)c {
    if (self = [super init]) {
        _locationName  = [c decodeObjectForKey:@"locationName"];
        _cityCode      = [c decodeObjectForKey:@"cityCode"];
        _conditionText = [c decodeObjectForKey:@"conditionText"];
        _aqiLevel      = [c decodeObjectForKey:@"aqiLevel"];
        _windText      = [c decodeObjectForKey:@"windText"];
        _dressTip      = [c decodeObjectForKey:@"dressTip"];
        _sunrise       = [c decodeObjectForKey:@"sunrise"];
        _sunset        = [c decodeObjectForKey:@"sunset"];
        _sourceName    = [c decodeObjectForKey:@"sourceName"];
        _tempC      = [c decodeIntegerForKey:@"tempC"];
        _feelsLikeC = [c decodeIntegerForKey:@"feelsLikeC"];
        _lowC       = [c decodeIntegerForKey:@"lowC"];
        _highC      = [c decodeIntegerForKey:@"highC"];
        _aqi        = [c decodeIntegerForKey:@"aqi"];
        _humidity   = [c decodeIntegerForKey:@"humidity"];
        _windLevel  = [c decodeIntegerForKey:@"windLevel"];
        _precipProb = [c decodeIntegerForKey:@"precipProb"];
        _fetchedAt  = [c decodeDoubleForKey:@"fetchedAt"];
        NSMutableArray *days = [NSMutableArray array];
        for (NSDictionary *dd in [c decodeObjectForKey:@"forecasts"]) {
            WCDayForecast *d = [[WCDayForecast alloc] init];
            d.weekday       = dd[@"w"];
            d.conditionText = dd[@"c"];
            d.iconName      = dd[@"i"];
            d.lowC          = [dd[@"lo"] integerValue];
            d.highC         = [dd[@"hi"] integerValue];
            d.precipProb    = [dd[@"pp"] integerValue];
            [days addObject:d];
        }
        _forecasts = days;
    }
    return self;
}
@end

@implementation WeatherManager

+ (instancetype)shared {
    static WeatherManager *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (instancetype)init {
    if (self = [super init]) {
        _pendingByCity    = [NSMutableDictionary dictionary];
        _generationByCity = [NSMutableDictionary dictionary];
        _memCache         = [NSMutableDictionary dictionary];
        _memCacheTime     = [NSMutableDictionary dictionary];
        _codeNames        = [NSMutableDictionary dictionary];
        _codeProvinces    = [NSMutableDictionary dictionary];
        _codeLevel        = [NSMutableDictionary dictionary];

        // 坐标缓存版本 2：旧版用拼音地理编码，同名区县会串到别的省，导致预报温度离谱。
        // 升级后清一次旧坐标，让新版走 Apple 地理编码重新解点。
        NSUserDefaults *d = [WCPPrefs defaults];
        if ([d integerForKey:@"WCGeoCoordCacheVer"] < 2) {
            [d removeObjectForKey:@"WCGeoCoordCache"];
            [d setInteger:2 forKey:@"WCGeoCoordCacheVer"];
            [d synchronize];
        }
        // 定位精度修复版本 2：旧版可能被 iOS 塞过几百公里外的粗定位，@auto 缓存留着会继续显示错的省份
        if ([d integerForKey:@"WCAutoFixVer"] < 2) {
            [d setInteger:2 forKey:@"WCAutoFixVer"];
            [d synchronize];
            [self clearCacheForCity:kWCAutoCityKey];
        }
    }
    return self;
}

#pragma mark - 对外入口

- (void)requestLocationAndWeather:(WCWeatherCompletion)completion {
    NSString *city = [[WCPPrefs stringForKey:kWCWeatherCity default:@""]
                      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    [self requestWeatherForCity:city completion:completion];
}

- (WCCurrentCondition *)cachedConditionForCity:(NSString *)city {
    if (city.length == 0) return nil;
    WCCurrentCondition *c = self.memCache[city];
    if (!c) c = [self diskCacheForCity:city];
    if (!c) return nil;
    // 标记是否已经过期（UI 可据此决定要不要显示刷新中）
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval age = now - c.fetchedAt;
    if (age > WCDiskTTL) return nil;
    c.stale = (age > WCCacheTTL);
    return c;
}

- (void)clearCacheForCity:(NSString *)city {
    if (!city.length) {
        [self.memCache removeAllObjects];
        [self.memCacheTime removeAllObjects];
        [self removeDiskCache];
        return;
    }
    [self.memCache removeObjectForKey:city];
    [self.memCacheTime removeObjectForKey:city];
    [self removeDiskCacheForCity:city];
}

#pragma mark - 单城市

- (void)requestWeatherForCity:(NSString *)city completion:(WCWeatherCompletion)completion {
    city = [city stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!completion) return;

    // —— 无城市：占位直接返回
    if (city.length == 0) {
        WCCurrentCondition *p = [self placeholderWithCity:@""];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(p, nil); });
        return;
    }

    // —— 内存缓存命中（未过期）：直接回，不排队
    WCCurrentCondition *mem = self.memCache[city];
    NSNumber *ts = self.memCacheTime[city];
    if (mem && ts && ([[NSDate date] timeIntervalSince1970] - ts.doubleValue) < WCCacheTTL) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(mem, nil); });
        return;
    }

    // —— 内存过期 / 无：先给磁盘旧数据（stale 标记），再后台刷新
    if (!mem) {
        WCCurrentCondition *disk = [self diskCacheForCity:city];
        if (disk && ([[NSDate date] timeIntervalSince1970] - disk.fetchedAt) < WCDiskTTL) {
            disk.stale = YES;
            self.memCache[city] = disk;              // 写回内存，下次呼出秒开
            self.memCacheTime[city] = @(disk.fetchedAt);
            dispatch_async(dispatch_get_main_queue(), ^{ completion(disk, nil); });
        }
    }

    // —— 同一城市在途：只排队，不重复打网络
    NSMutableArray *queue = self.pendingByCity[city];
    if (queue) {
        [queue addObject:[completion copy]];
        return;
    }
    self.pendingByCity[city] = [NSMutableArray arrayWithObject:[completion copy]];

    // 请求序号 +1，旧回调到达时丢弃
    NSInteger gen = [self bumpGeneration:city];
    __weak typeof(self) weakSelf = self;

    // 自动定位不需要城市码，直接进主链（省一次 toy1 检索）
    if ([self autoLocationEnabled]) {
        [self fetchWeatherWithCodes:@[] city:city generation:gen];
        return;
    }

    [self fetchCityCodes:city completion:^(NSArray<NSString *> *codes) {
        __strong typeof(weakSelf) self_ = weakSelf;
        if (!self_) return;
        [self_ fetchWeatherWithCodes:codes city:city generation:gen];
    }];
}

- (void)requestWeatherForCities:(NSArray<NSString *> *)cities
                     completion:(void (^)(NSDictionary<NSString *, WCCurrentCondition *> *))completion {
    if (!completion) return;
    NSMutableArray<NSString *> *list = [NSMutableArray array];
    for (NSString *c in cities) {
        NSString *t = [c stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (t.length) [list addObject:t];
    }
    if (list.count == 0) { completion(@{}); return; }

    // 全部命中内存缓存 → 直接返回
    NSMutableDictionary<NSString *, WCCurrentCondition *> *hit = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *miss = [NSMutableArray array];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    for (NSString *c in list) {
        WCCurrentCondition *m = self.memCache[c];
        NSNumber *t = self.memCacheTime[c];
        if (m && t && now - t.doubleValue < WCCacheTTL) hit[c] = m;
        else [miss addObject:c];
    }
    if (miss.count == 0) { [self finishBatch:hit completion:completion]; return; }

    // 只用一个批量请求打通全部 miss（Open-Meteo 支持多点）
    [self geocodeBatch:miss completion:^(NSDictionary<NSString *, NSDictionary *> *geo) {
        [self fetchOpenMeteoBatch:geo original:miss completion:^(NSDictionary<NSString *, WCCurrentCondition *> *got) {
            [hit addEntriesFromDictionary:got];
            [self finishBatch:hit completion:completion];
        }];
    }];
}

- (NSInteger)bumpGeneration:(NSString *)city {
    NSInteger g = [self.generationByCity[city] integerValue] + 1;
    self.generationByCity[city] = @(g);
    return g;
}

- (BOOL)isGenerationCurrent:(NSInteger)gen forCity:(NSString *)city {
    return [self.generationByCity[city] integerValue] == gen;
}

#pragma mark - 城市名 → 城市码

- (NSString *)stripAdminSuffix:(NSString *)name {
    static NSArray *suffixes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        suffixes = @[@"街道办事处", @"自治区", @"特别行政区", @"地区", @"盟", @"街道", @"镇",
                     @"区", @"县", @"市", @"旗"];
    });
    for (NSString *suf in suffixes) {
        if (name.length > suf.length && [name hasSuffix:suf]) {
            return [name substringToIndex:name.length - suf.length];
        }
    }
    return name;
}

- (BOOL)isChineseText:(NSString *)text {
    if (text.length == 0) return NO;
    NSCharacterSet *cjk = [NSCharacterSet characterSetWithRange:NSMakeRange(0x4E00, 0x9FA5)];
    return [text rangeOfCharacterFromSet:cjk].location != NSNotFound;
}

- (BOOL)isDistrictLevel:(NSString *)name {
    static NSSet *suffix;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ suffix = [NSSet setWithObjects:@"区", @"县", @"旗", @"自治县", @"自治旗", nil]; });
    for (NSString *suf in suffix) {
        if ([name hasSuffix:suf] && name.length > suf.length) return YES;
    }
    return NO;
}

- (BOOL)isStreetLevel:(NSString *)name {
    static NSArray *suffix;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ suffix = @[@"街道", @"街道办事处", @"镇", @"乡"]; });
    for (NSString *suf in suffix) {
        if ([name hasSuffix:suf] && name.length > suf.length) return YES;
    }
    return NO;
}

- (BOOL)isAllDigits:(NSString *)s {
    if (s.length == 0) return NO;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar ch = [s characterAtIndex:i];
        if (ch < '0' || ch > '9') return NO;
    }
    return YES;
}

- (NSString *)provinceFromInput:(NSString *)input rest:(NSString **)restOut {
    static NSArray<NSString *> *shortNames;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shortNames = @[@"内蒙古", @"黑龙江", @"北京", @"天津", @"河北", @"山西", @"辽宁", @"吉林",
                       @"上海", @"江苏", @"浙江", @"安徽", @"福建", @"江西", @"山东", @"河南",
                       @"湖北", @"湖南", @"广东", @"广西", @"海南", @"重庆", @"四川", @"贵州",
                       @"云南", @"西藏", @"陕西", @"甘肃", @"青海", @"宁夏", @"新疆", @"香港",
                       @"澳门", @"台湾"];
    });
    if (input.length < 3) return nil;
    NSArray *suffixes = @[@"维吾尔自治区", @"壮族自治区", @"回族自治区", @"特别行政区",
                          @"自治区", @"省", @"市"];
    for (NSString *sn in shortNames) {
        if (![input hasPrefix:sn]) continue;
        NSString *rest = [input substringFromIndex:sn.length];
        for (NSString *sf in suffixes) {
            if ([rest hasPrefix:sf] && rest.length > sf.length) {
                rest = [rest substringFromIndex:sf.length];
                break;
            }
        }
        rest = [rest stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (rest.length >= 2) {
            if (restOut) *restOut = rest;
            return sn;
        }
    }
    return nil;
}

- (NSArray<NSString *> *)expandCandidates:(NSArray<NSString *> *)codes {
    NSMutableOrderedSet<NSString *> *set = [NSMutableOrderedSet orderedSet];
    for (NSString *code in codes) {
        if (![code isKindOfClass:[NSString class]] || code.length == 0) continue;
        [set addObject:code];
        if (code.length > 9) [set addObject:[code substringToIndex:9]];
    }
    return [set array];
}

- (void)fetchCityCodes:(NSString *)city completion:(void (^)(NSArray<NSString *> *codes))done {
    self.nameAmbiguous = NO;
    self.provinceSpecified = NO;

    // ① 9 位城市码直填
    if ([self isAllDigits:city] && city.length >= 9) { done(@[city]); return; }

    NSString *prov = nil;
    NSString *rest = nil;
    prov = [self provinceFromInput:city rest:&rest];
    if (prov.length) self.provinceSpecified = YES;
    NSString *query = rest.length ? rest : city;

    __weak typeof(self) weakSelf = self;
    [self queryToy1:query completion:^(NSArray<NSString *> *codes) {
        __strong typeof(weakSelf) self_ = weakSelf;
        if (!self_) { done(@[]); return; }
        if (codes.count) {
            [self_ resolveCandidates:codes province:prov query:query completion:done];
            return;
        }
        NSString *stripped = [self_ stripAdminSuffix:query];
        if (stripped.length && ![stripped isEqualToString:query]) {
            [self_ queryToy1:stripped completion:^(NSArray<NSString *> *c2) {
                [self_ resolveCandidates:c2 province:prov query:stripped completion:done];
            }];
        } else {
            // ② toy1 完全失败（服务抖动/网络）：用 Open-Meteo 地理编码兜底成"经纬度型城市码"
            [self_ geocodeSingleFallback:query completion:done];
        }
    }];
}

/// toy1 全挂时，用 Open-Meteo 地理编码拿坐标，编码成特殊城市码 "geo:lat,lng" 供下游识别
- (void)geocodeSingleFallback:(NSString *)query completion:(void (^)(NSArray<NSString *> *))done {
    NSString *pinyin = nil;
    // 中文名优先转拼音（用系统转写，iOS 自带）
    if ([self isChineseText:query]) {
        NSMutableString *py = [query mutableCopy];
        CFStringTransform((__bridge CFMutableStringRef)py, NULL, kCFStringTransformMandarinLatin, NO);
        CFStringTransform((__bridge CFMutableStringRef)py, NULL, kCFStringTransformStripDiacritics, NO);
        pinyin = [py lowercaseString];
        pinyin = [pinyin stringByReplacingOccurrencesOfString:@" " withString:@""];
    }
    NSArray<NSString *> *tries = pinyin.length ? @[query, pinyin] : @[query];
    [self geocodeTry:tries index:0 province:nil completion:^(NSArray<NSString *> *codes) {
        if (codes.count) { done(codes); return; }
        done(@[]);
    }];
}

- (void)geocodeTry:(NSArray<NSString *> *)tries index:(NSUInteger)idx province:(NSString *)prov
        completion:(void (^)(NSArray<NSString *> *))done {
    if (idx >= tries.count) { done(@[]); return; }
    NSString *name = tries[idx];
    NSString *enc = [name stringByAddingPercentEncodingWithAllowedCharacters:
                     [NSCharacterSet alphanumericCharacterSet]];
    NSString *u = [NSString stringWithFormat:
        @"https://geocoding-api.open-meteo.com/v1/search?name=%@&count=5&language=en", enc];
    __weak typeof(self) weakSelf = self;
    [self httpJSON:u timeout:6.0 completion:^(id json, NSError *err) {
        __strong typeof(weakSelf) self_ = weakSelf;
        if (!self_) { done(@[]); return; }
        NSMutableArray<NSString *> *out = [NSMutableArray array];
        NSArray *res = [json isKindOfClass:[NSDictionary class]] ? json[@"results"] : nil;
        if ([res isKindOfClass:[NSArray class]]) {
            for (NSDictionary *r in res) {
                if (![r isKindOfClass:[NSDictionary class]]) continue;
                NSNumber *lat = r[@"latitude"], *lon = r[@"longitude"];
                NSString *country = [r[@"country_code"] description];
                if (!lat || !lon) continue;
                if (country.length && ![country.lowercaseString isEqualToString:@"cn"]) continue;
                [out addObject:[NSString stringWithFormat:@"geo:%.4f,%.4f", lat.doubleValue, lon.doubleValue]];
            }
        }
        if (out.count) { done(out); return; }
        [self_ geocodeTry:tries index:idx + 1 province:prov completion:done];
    }];
}

- (void)resolveCandidates:(NSArray<NSString *> *)codes province:(NSString *)prov
                     query:(NSString *)query completion:(void (^)(NSArray<NSString *> *))done {
    NSString *base = [self stripAdminSuffix:query];
    if (base.length == 0) base = query;

    NSArray<NSString *> *result = codes;
    if (prov.length && codes.count > 1) {
        NSMutableArray<NSString *> *filtered = [NSMutableArray array];
        for (NSString *c in codes) {
            NSString *cp = self.codeProvinces[c] ?: @"";
            if (cp.length && ([cp containsString:prov] || [prov containsString:cp])) [filtered addObject:c];
        }
        if (filtered.count) result = filtered;
    }

    // 排序权重：等级优先（区县 > 市 > 省）→ 名字完全匹配 → 码长度短（行政区优先于街道）
    NSArray<NSString *> *sorted = [result sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSInteger la = [self.codeLevel[a] integerValue] ?: 9;
        NSInteger lb = [self.codeLevel[b] integerValue] ?: 9;
        if (la != lb) return la < lb ? NSOrderedAscending : NSOrderedDescending;

        NSString *na = self.codeNames[a] ?: @"";
        NSString *nb = self.codeNames[b] ?: @"";
        BOOL ea = [[self stripAdminSuffix:na] isEqualToString:base];
        BOOL eb = [[self stripAdminSuffix:nb] isEqualToString:base];
        if (ea != eb) return ea ? NSOrderedAscending : NSOrderedDescending;

        if (a.length != b.length) return a.length < b.length ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
    result = sorted;

    // 同名跨省检测
    NSMutableSet<NSString *> *provs = [NSMutableSet set];
    for (NSString *c in result) {
        NSString *nb = [self stripAdminSuffix:self.codeNames[c] ?: @""];
        if (base.length && ![nb isEqualToString:base]) continue;
        NSString *cp = self.codeProvinces[c] ?: @"";
        if (cp.length) [provs addObject:cp];
    }
    if (provs.count > 1) self.nameAmbiguous = YES;
    done(result);
}

- (void)queryToy1:(NSString *)name completion:(void (^)(NSArray<NSString *> *codes))done {
    NSString *enc = [name stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
    // https 可用（实测），省一次 ATS 例外配置
    NSString *u = [NSString stringWithFormat:@"https://toy1.weather.com.cn/search?cityname=%@", enc];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]];
    [req setValue:@"https://www.weather.com.cn/" forHTTPHeaderField:@"Referer"];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_5 like Mac OS X) AppleWebKit/605.1.15"
        forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 6.0;

    [[[self session] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSArray<NSString *> *codes = @[];
        @try {
            if (data.length) {
                // toy1 返回 JSONP：([{...}])
                NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (!s.length) s = [[NSString alloc] initWithData:data encoding:0x80000632 /* GB18030 */];
                NSRange r1 = [s rangeOfString:@"["];
                NSRange r2 = [s rangeOfString:@"]" options:NSBackwardsSearch];
                if (r1.location != NSNotFound && r2.location != NSNotFound && r2.location > r1.location) {
                    s = [s substringWithRange:NSMakeRange(r1.location, r2.location - r1.location + 1)];
                    NSArray *arr = [NSJSONSerialization JSONObjectWithData:[s dataUsingEncoding:NSUTF8StringEncoding]
                                                                  options:0 error:nil];
                    if ([arr isKindOfClass:[NSArray class]]) {
                        NSMutableOrderedSet<NSString *> *set = [NSMutableOrderedSet orderedSet];
                        for (id item in arr) {
                            if (![item isKindOfClass:[NSDictionary class]]) continue;
                            NSString *ref = item[@"ref"];
                            if (![ref isKindOfClass:[NSString class]] || !ref.length) continue;
                            NSArray *parts = [ref componentsSeparatedByString:@"~"];
                            NSString *code = parts.count ? parts[0] : @"";
                            if (!code.length) continue;
                            [set addObject:code];

                            // ref: 码~省拼音~区县名~拼音~市名~拼音~区号~邮编~简写~省中文
                            if (parts.count > 4) {
                                NSString *district = [parts[2] description];
                                NSString *cityName = [parts[4] description];
                                if ([self isChineseText:district]) self.codeNames[code] = district;
                                if ([self isChineseText:cityName]) self.codeNames[code] = cityName;
                                // 街道级（码长 > 9 且名字像街道）单独标注
                                if (code.length > 9 && [self isChineseText:district]) self.codeNames[code] = district;
                            }
                            NSString *provName = parts.count > 9 ? [parts.lastObject description] : @"";
                            if ([self isChineseText:provName]) self.codeProvinces[code] = provName;

                            // 等级：省(码 9 位且末 2 位 00)->1；市(9 位)->2；区县(11 位)->3；街道(>11)->4
                            NSInteger lvl = 2;
                            if (code.length > 11) lvl = 4;
                            else if (code.length == 11) lvl = 3;
                            else if (code.length == 9 && [code hasSuffix:@"00"]) lvl = 2;
                            self.codeLevel[code] = @(lvl);
                        }
                        codes = [set array];
                    }
                }
            }
        } @catch (NSException *e) { }
        dispatch_async(dispatch_get_main_queue(), ^{ done(codes); });
    }] resume];
}

#pragma mark - 坐标缓存（WeatherKit 需要经纬度）

/// 城市名 → 坐标缓存（内存 + 偏好持久化，避免每次呼出都地理编码）
- (NSArray *)coordPairForCity:(NSString *)city {
    NSUserDefaults *d = [WCPPrefs defaults];
    NSDictionary *m = [d dictionaryForKey:@"WCGeoCoordCache"];
    id pair = [m isKindOfClass:[NSDictionary class]] ? m[city] : nil;
    return ([pair isKindOfClass:[NSArray class]] && [pair count] == 2) ? pair : nil;
}

- (double)cachedLatForCity:(NSString *)city {
    return [[self coordPairForCity:city][0] doubleValue];
}

- (double)cachedLonForCity:(NSString *)city {
    return [[self coordPairForCity:city][1] doubleValue];
}

- (void)storeCoord:(double)lat lon:(double)lon forCity:(NSString *)city {
    if (city.length == 0) return;
    NSUserDefaults *d = [WCPPrefs defaults];
    NSMutableDictionary *m = [[d dictionaryForKey:@"WCGeoCoordCache"] mutableCopy];
    if (!m) m = [NSMutableDictionary dictionary];
    m[city] = @[@(lat), @(lon)];
    [d setObject:m forKey:@"WCGeoCoordCache"];
    [d synchronize];
}

#pragma mark - 取数主链（CN → itboy → Open-Meteo）

/// 设置里开了「自动定位」就用手机当前位置，忽略城市列表
- (BOOL)autoLocationEnabled {
    return [[WCPPrefs defaults] boolForKey:@"WCAutoLocation"];
}

/// 手动模式下的城市名（城市列表第一个 / 或「天气城市」输入框）
- (NSString *)manualCityName {
    NSUserDefaults *d = [WCPPrefs defaults];
    NSArray *raw = [d arrayForKey:kWCCityList];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (id it in raw) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            NSString *n = [((NSDictionary *)it)[@"n"] description];
            BOOL on = ((NSDictionary *)it)[@"on"] ? [((NSDictionary *)it)[@"on"] boolValue] : YES;
            if (on && n.length) return [n stringByTrimmingCharactersInSet:
                                        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
    }
    NSString *c = [d stringForKey:@"WCWeatherCity"];
    if (!c.length) c = [d stringForKey:@"WCCityName"];
    return [c stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

/// 卡片上显示的地名：自动定位用反查地名 / 兜底用手动城市名，别把 @auto 漏到界面上
- (NSString *)labelForCity:(NSString *)city {
    if (![city isEqualToString:kWCAutoCityKey]) return city;
    if (self.autoFallbackCity.length) return self.autoFallbackCity;
    return [self autoPlaceName];
}

/// 定位取不到（被拒 / 超时 / 无信号）：改用手动城市的地名，但数据仍写在 @auto 这个缓存键下
- (void)fallbackFromAutoForCity:(NSString *)city generation:(NSInteger)gen {
    NSString *manual = [self manualCityName];
    if (manual.length == 0) {
        // 没填城市：拿上次定位反查到的地名再试一次（IP 定位成功过一次就够用）
        NSString *last = [[WCPPrefs defaults] stringForKey:@"WCAutoPlaceName"];
        if (last.length && ![last isEqualToString:@"当前位置"]) manual = last;
    }
    if (manual.length == 0) {
        // 没配城市：给个明确的失败占位，别让卡片一直停在「获取中」
        WCCurrentCondition *p = [self placeholderWithCity:@"未设置城市"];
        p.errorText = @"定位不可用，请到设置里填一个城市";
        [self commitCondition:p city:city generation:gen];
        return;
    }
    self.autoFallbackCity = manual;
    __weak typeof(self) ws = self;
    [self fetchCityCodes:manual completion:^(NSArray<NSString *> *codes) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        s.bypassAuto = YES;
        [s fetchWeatherWithCodes:codes city:city generation:gen];
    }];
}

/// 定位反查到的地名（没查到就用「当前位置」）
- (NSString *)autoPlaceName {
    NSUserDefaults *d = [WCPPrefs defaults];
    NSString *n = [d stringForKey:@"WCAutoPlaceName"];
    if (n.length) return n;
    // 反查还没回来（SpringBoard 里 CLGeocoder 经常直接失败）时，先用 IP 给的省市名顶上，别显示「当前位置」
    NSString *ip = [d stringForKey:@"WCAutoIpName"];
    return ip.length ? ip : @"当前位置";
}

/// 坐标反查区县地名：优先走 HTTP 反查（SpringBoard 里 CLGeocoder 常被系统挡），拿到就写 WCAutoPlaceName
- (void)refreshAutoPlaceNameLat:(double)lat lon:(double)lon {
    NSString *u = [NSString stringWithFormat:
        @"https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=%.5f&longitude=%.5f&localityLanguage=zh",
        lat, lon];
    __weak typeof(self) ws = self;
    [self httpJSON:u timeout:5.0 completion:^(id json, NSError *e) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        NSString *name = [s districtNameFromRevGeo:json];
        if (name.length) {
            NSUserDefaults *d = [WCPPrefs defaults];
            [d setObject:name forKey:@"WCAutoPlaceName"];
            [d synchronize];
            return;
        }
        [s clGeocodeNameLat:lat lon:lon];
    }];
}

/// 从 bigdatacloud 的反查结果里挑出「市 + 区/县」
- (NSString *)districtNameFromRevGeo:(NSDictionary *)j {
    if (![j isKindOfClass:[NSDictionary class]]) return nil;
    NSString *city = [j[@"city"] description];
    if (![self isChineseText:city]) city = nil;
    NSString *district = nil;
    id info = j[@"localityInfo"];
    if ([info isKindOfClass:[NSDictionary class]]) {
        id adm = ((NSDictionary *)info)[@"administrative"];
        if ([adm isKindOfClass:[NSArray class]]) {
            for (id it in (NSArray *)adm) {
                if (![it isKindOfClass:[NSDictionary class]]) continue;
                NSString *n = [it[@"name"] description];
                if (![self isChineseText:n]) continue;
                if ([n hasSuffix:@"区"] || [n hasSuffix:@"县"] || [n hasSuffix:@"旗"] ||
                    [n hasSuffix:@"市"] || [n hasSuffix:@"盟"]) {
                    if ([n hasSuffix:@"市"] && city.length) continue;  // 地级市本身跳过
                    district = n;
                }
            }
        }
        if (!city.length) {
            id loc = ((NSDictionary *)info)[@"locality"];
            NSString *ln = [loc isKindOfClass:[NSArray class]] ? [((NSArray *)loc).firstObject description] : nil;
            if ([self isChineseText:ln]) city = ln;
        }
    }
    if (!city.length) city = [j[@"principalSubdivision"] description];
    if (![self isChineseText:city]) city = nil;
    if (district.length && city.length && ![district isEqualToString:city] &&
        ![district hasPrefix:city]) {
        return [city stringByAppendingString:district];
    }
    return district.length ? district : city;
}

/// 兜底：Apple 自己的反查（能成功就用它，一样的区县级）
- (void)clGeocodeNameLat:(double)lat lon:(double)lon {
    CLLocation *loc = [[CLLocation alloc] initWithLatitude:lat longitude:lon];
    CLGeocoder *gc = [[CLGeocoder alloc] init];
    [gc reverseGeocodeLocation:loc completionHandler:^(NSArray<CLPlacemark *> *marks, NSError *err) {
        CLPlacemark *p = marks.firstObject;
        if (!p) return;
        NSString *cityD = p.locality.length ? p.locality : @"";
        NSString *distD = p.subLocality.length ? p.subLocality : @"";
        NSString *area  = p.administrativeArea.length ? p.administrativeArea : @"";
        NSString *name = nil;
        if (distD.length && cityD.length && ![distD isEqualToString:cityD] &&
            ![distD hasPrefix:cityD] && ![cityD hasPrefix:distD]) {
            name = [cityD stringByAppendingString:distD];
        } else if (distD.length) {
            name = distD;
        } else if (cityD.length) {
            name = cityD;
        } else if (area.length) {
            name = area;
        }
        if ([name length]) {
            NSUserDefaults *d = [WCPPrefs defaults];
            [d setObject:name forKey:@"WCAutoPlaceName"];
            [d synchronize];
        }
    }];
}

/// 从 IP 定位服务的返回里抠坐标 + 地名（各家字段名不同，统一在这里兼容）
- (BOOL)parseIPGeo:(NSDictionary *)j lat:(double *)lat lon:(double *)lon name:(NSString **)name {
    if (![j isKindOfClass:[NSDictionary class]]) return NO;
    id st = j[@"status"];
    if ([st isKindOfClass:[NSString class]] && ![st isEqualToString:@"success"]) return NO;
    NSString *cc = [j[@"countryCode"] description] ?: [j[@"country_code"] description];
    NSString *country = [j[@"country"] description];
    BOOL cn = [cc.uppercaseString isEqualToString:@"CN"] ||
              [country.uppercaseString isEqualToString:@"CN"] ||
              [country containsString:@"中国"] || [country containsString:@"China"];
    if (!cn) return NO;
    double la = [j[@"lat"] doubleValue], lo = [j[@"lon"] doubleValue];
    if (la == 0 && lo == 0) { la = [j[@"latitude"] doubleValue]; lo = [j[@"longitude"] doubleValue]; }
    if (la == 0 && lo == 0) {
        // ipinfo.io 给的是 "loc":"39.3312,112.4321"
        NSString *loc = [j[@"loc"] description];
        NSArray *parts = [loc componentsSeparatedByString:@","];
        if (parts.count == 2) { la = [parts[0] doubleValue]; lo = [parts[1] doubleValue]; }
    }
    if (la == 0 || lo == 0) return NO;
    if (la < -90 || la > 90 || lo < -180 || lo > 180) return NO;
    if (lat) *lat = la;
    if (lon) *lon = lo;
    if (name) {
        NSString *city = [j[@"city"] description];
        NSString *region = [j[@"regionName"] description] ?: [j[@"region"] description];
        NSString *nm = nil;
        if (city.length && region.length) nm = [NSString stringWithFormat:@"%@·%@", region, city];
        else nm = city.length ? city : region;
        // 有的源给英文（Shanxi / Shuozhou），英文名宁可不显示，交给后面的中文反查
        if (name) *name = [self isChineseText:nm] ? nm : nil;
    }
    return YES;
}

/// IP 定位：SpringBoard 拿不到定位权限时用它顶上（城市级精度，不需要任何授权）
/// 多个源并行问，谁先给出中国坐标就用谁；6 秒还没结果就用上次成功过的坐标。
- (void)ipLocateWithCompletion:(void (^)(double lat, double lon, NSString *name, BOOL ok))done {
    NSArray<NSString *> *urls = @[
        @"https://api.ip.sb/geoip",
        @"https://ipapi.co/json/",
        @"https://ipinfo.io/json",
        @"http://ip-api.com/json/?lang=zh-CN&fields=status,country,countryCode,regionName,city,lat,lon",
    ];
    __weak typeof(self) ws = self;
    __block BOOL finished = NO;
    __block NSUInteger pending = urls.count;

    void (^finishOK)(double, double, NSString *) = ^(double la, double lo, NSString *nm) {
        if (finished) return;
        finished = YES;
        NSUserDefaults *d = [WCPPrefs defaults];
        [d setObject:@{@"lat": @(la), @"lon": @(lo), @"name": (nm ?: @""),
                       @"at": @([[NSDate date] timeIntervalSince1970])}
              forKey:@"WCLastAutoFix"];
        if (nm.length) [d setObject:nm forKey:@"WCAutoIpName"];
        [d synchronize];
        if (done) done(la, lo, nm, YES);
    };
    void (^finishFail)(void) = ^{
        if (finished) return;
        finished = YES;
        if (done) done(0, 0, nil, NO);
    };

    for (NSString *u in urls) {
        [self httpJSON:u timeout:4.0 completion:^(id json, NSError *e) {
            __strong typeof(ws) s = ws;
            if (!s) return;
            double la = 0, lo = 0;
            NSString *nm = nil;
            if (!finished && [s parseIPGeo:json lat:&la lon:&lo name:&nm]) {
                wc_storeFixInfo([NSString stringWithFormat:@"IP定位 %@ 坐标=%.4f,%.4f（城市级，精度约 5-50km，只到市/区）",
                                                           nm.length ? nm : @"中国", la, lo]);
                finishOK(la, lo, nm);
                return;
            }
            pending--;
            if (pending == 0) finishFail();
        }];
    }

    __weak typeof(self) wsf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(wsf) s = wsf;
        if (!s || finished) return;
        id f = [[WCPPrefs defaults] objectForKey:@"WCLastAutoFix"];
        if ([f isKindOfClass:[NSDictionary class]]) {
            double la = [f[@"lat"] doubleValue], lo = [f[@"lon"] doubleValue];
            double at = [f[@"at"] doubleValue];
            if (la != 0 && lo != 0 && at > 0 &&
                [[NSDate date] timeIntervalSince1970] - at < 24 * 3600.0) {
                NSString *nm = [f[@"name"] description];
                if (finished) return;
                finished = YES;
                wc_storeFixInfo([NSString stringWithFormat:@"IP 源都没回，用上次成功坐标 %.4f,%.4f（%@）",
                                                           la, lo, nm.length ? nm : @"中国"]);
                if (done) done(la, lo, nm, YES);
                return;
            }
        }
        finishFail();
    });
}

/// 自动定位取坐标：SpringBoard 自己的定位（越狱机上常被系统拒绝）→ IP 定位（无需权限，到市/区）
- (void)resolveAutoCoordinate:(void (^)(double lat, double lon, NSString *src, BOOL ok))done {
    __weak typeof(self) ws = self;
    [[WCLocator shared] coordinateWithTimeout:2.5 completion:^(double lat, double lon, BOOL ok) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        if (ok) { if (done) done(lat, lon, @"GPS", YES); return; }
        [s ipLocateWithCompletion:^(double ilat, double ilon, NSString *name, BOOL iok) {
            if (iok) { if (done) done(ilat, ilon, name ?: @"IP", YES); return; }
            if (done) done(0, 0, nil, NO);
        }];
    }];
}


- (void)fetchWeatherWithCodes:(NSArray<NSString *> *)codes city:(NSString *)city generation:(NSInteger)gen {
    NSMutableArray<NSString *> *mut = [NSMutableArray arrayWithArray:[self expandCandidates:codes]];

    // ⓪ 自动定位：直接拿当前坐标打 WeatherKit，取不到就回退手动城市
    if ([self autoLocationEnabled] && !self.bypassAuto) {
        // 刚失败过：2 分钟内不再等 GPS，直接用手动城市，避免每次都卡 8 秒
        if (self.autoFailAt > 0 && [[NSDate date] timeIntervalSince1970] - self.autoFailAt < 120.0) {
            [self fallbackFromAutoForCity:city generation:gen];
            return;
        }
        __weak typeof(self) wSelf = self;
        [self resolveAutoCoordinate:^(double lat, double lon, NSString *src, BOOL ok) {
            __strong typeof(wSelf) s0 = wSelf;
            if (!s0) return;
            if (!ok) {
                s0.autoFailAt = [[NSDate date] timeIntervalSince1970];
                [s0 fallbackFromAutoForCity:city generation:gen];
                return;
            }
            [s0 refreshAutoPlaceNameLat:lat lon:lon];
            [[WCWeatherKitClient shared] requestForLatitude:lat longitude:lon
                                                 completion:^(WCCurrentCondition *c, NSError *e) {
                __strong typeof(wSelf) s1 = wSelf;
                if (!s1) return;
                if (c && c.conditionText.length && ![c.conditionText isEqualToString:@"--"]) {
                    s1.autoFailAt = 0;
                    c.locationName = [s1 autoPlaceName];
                    [s1 commitCondition:c city:city generation:gen];
                    return;
                }
                s1.autoFailAt = [[NSDate date] timeIntervalSince1970];
                [s1 fallbackFromAutoForCity:city generation:gen];
            }];
        }];
        return;
    }
    // 走的就是「定位失败后的手动兜底」，用完立刻复位，别拖累下一次
    self.bypassAuto = NO;

    // ① 首选：系统天气同源（Apple WeatherKit）。先把城市解成坐标（有缓存秒出）
    __weak typeof(self) weakSelf = self;
    [self resolveCoordinateForCity:city completion:^(double lat, double lon, BOOL ok) {
        __strong typeof(weakSelf) self_ = weakSelf;
        if (!self_) return;
        if (!ok) {
            [self_ fallbackChainForCodes:mut city:city generation:gen];
            return;
        }
        [[WCWeatherKitClient shared] requestForLatitude:lat longitude:lon
                                             completion:^(WCCurrentCondition *c, NSError *e) {
            __strong typeof(weakSelf) s2 = weakSelf;
            if (!s2) return;
            if (c && c.conditionText.length && ![c.conditionText isEqualToString:@"--"]) {
                c.locationName = [s2 labelForCity:city];
                [s2 commitCondition:c city:city generation:gen];
                return;
            }
            // ② 苹果源不可用 → 原有 CN/itboy/Open-Meteo 链
            [s2 fallbackChainForCodes:mut city:city generation:gen];
        }];
    }];
}

/// 城市 → 坐标（内存/偏好缓存 → Open-Meteo 地理编码 → toy1 城市码反查）
- (void)resolveCoordinateForCity:(NSString *)city completion:(void (^)(double lat, double lon, BOOL ok))done {
    double la = [self cachedLatForCity:city];
    double lo = [self cachedLonForCity:city];
    if (la != 0.0 && lo != 0.0) { done(la, lo, YES); return; }

    [self geocodeOne:city completion:^(NSDictionary *coord) {
        if (coord) {
            double a = [coord[@"latitude"] doubleValue];
            double b = [coord[@"longitude"] doubleValue];
            [self storeCoord:a lon:b forCity:city];
            done(a, b, YES);
            return;
        }
        done(0, 0, NO);
    }];
}

- (void)fallbackChainForCodes:(NSArray<NSString *> *)codes city:(NSString *)city generation:(NSInteger)gen {
    if (codes.count == 0) {
        [self fetchByCoordinatesForCity:city generation:gen];
        return;
    }
    [self tryCodeAtIndex:0 codes:codes city:city generation:gen];
}

- (void)tryCodeAtIndex:(NSUInteger)idx codes:(NSArray<NSString *> *)codes
                  city:(NSString *)city generation:(NSInteger)gen {
    if (idx >= codes.count) {
        [self fetchByCoordinatesForCity:city generation:gen];
        return;
    }
    NSString *code = codes[idx];
    // geo: 前缀 → 走坐标链
    if ([code hasPrefix:@"geo:"]) {
        [self fetchByCoordinatesForCity:city generation:gen];
        return;
    }

    __weak typeof(self) weakSelf = self;
    [self fetchCNWeather:code city:city completion:^(WCCurrentCondition *cond) {
        __strong typeof(weakSelf) self_ = weakSelf;
        if (!self_) return;
        if (cond) { [self_ commitCondition:cond city:city generation:gen]; return; }
        // CN 失败 → itboy
        [self_ fetchItboyWeather:code city:city completion:^(WCCurrentCondition *c2) {
            if (c2) { [self_ commitCondition:c2 city:city generation:gen]; return; }
            // itboy 失败 → 换下一个候选码
            [self_ tryCodeAtIndex:idx + 1 codes:codes city:city generation:gen];
        }];
    }];
}

/// 中国天气网 d1（需要 http + Referer；提供温度/AQI/风力/穿衣指数，无日出日落）
- (void)fetchCNWeather:(NSString *)code city:(NSString *)city
            completion:(void (^)(WCCurrentCondition *_Nullable))done {
    NSString *u = [NSString stringWithFormat:@"http://d1.weather.com.cn/weather_index/%@.html", code];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]];
    [req setValue:@"http://www.weather.com.cn/" forHTTPHeaderField:@"Referer"];
    [req setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 16_5 like Mac OS X) AppleWebKit/605.1.15"
        forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = WCSourceTimeout;

    [[[self session] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        WCCurrentCondition *cond = nil;
        @try {
            if (data.length) cond = [self parseCN:data code:code city:city];
        } @catch (NSException *e) { }
        dispatch_async(dispatch_get_main_queue(), ^{ done(cond); });
    }] resume];
}

- (nullable WCCurrentCondition *)parseCN:(NSData *)data code:(NSString *)code city:(NSString *)city {
    NSString *s = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!s.length) s = [[NSString alloc] initWithData:data encoding:0x80000632 /* GB18030 */];
    if (!s.length) return nil;

    // 逐段抠 JS 变量
    NSDictionary *sk  = [self jsonObjectFromJS:s varName:@"dataSK"];
    NSDictionary *fc  = [self jsonObjectFromJS:s varName:@"fc"];
    NSDictionary *zs  = [self jsonObjectFromJS:s varName:@"dataZS"];

    if (![sk isKindOfClass:[NSDictionary class]]) return nil;

    NSString *cityName = [sk[@"cityname"] description];
    if (![self isChineseText:cityName]) cityName = city;

    WCCurrentCondition *c = [[WCCurrentCondition alloc] init];
    c.cityCode      = code;
    c.sourceName    = @"中国天气网";
    c.locationName  = [self displayNameFor:cityName code:code typed:city];
    c.tempC         = (NSInteger)round([[self numberFromText:[sk[@"temp"] description]] doubleValue]);
    c.humidity      = [self extractInt:[sk[@"SD"] description]];
    c.aqi           = [self extractInt:[sk[@"aqi"] description]];
    c.aqiLevel      = wc_aqiLevel(c.aqi);
    c.windText      = [NSString stringWithFormat:@"%@ %@",
                       [sk[@"WD"] description] ?: @"", [sk[@"WS"] description] ?: @""];
    c.windLevel     = [self extractInt:[sk[@"WS"] description]];
    NSString *wx    = [sk[@"weather"] description];
    NSString *wcode = [sk[@"weathercode"] description];
    c.conditionText = [self isChineseText:wx] ? wx : wc_textFromCNCode(wcode, wx);

    // —— 7 天预报
    NSArray *fs = [fc isKindOfClass:[NSDictionary class]] ? fc[@"f"] : nil;
    if ([fs isKindOfClass:[NSArray class]] && fs.count) {
        NSMutableArray<WCDayForecast *> *days = [NSMutableArray array];
        for (NSDictionary *f in fs) {
            if (![f isKindOfClass:[NSDictionary class]]) continue;
            WCDayForecast *d = [[WCDayForecast alloc] init];
            d.highC = [self extractInt:[f[@"fc"] description]];
            d.lowC  = [self extractInt:[f[@"fd"] description]];
            NSString *ftxt = [f[@"fa"] description];   // 00=晴 01=多云 ...
            d.conditionText = wc_textFromCNCode([NSString stringWithFormat:@"d%@", ftxt ?: @"00"], nil);
            d.iconName = [self iconNameForText:d.conditionText];
            d.weekday  = [f[@"fj"] description];
            d.precipProb = -1;
            [days addObject:d];
            if (days.count >= 7) break;
        }
        c.forecasts = days;
        if (days.count) { c.highC = days[0].highC; c.lowC = days[0].lowC; }
    }

    // —— 穿衣 / 防晒等生活指数（比本地推算准）
    NSDictionary *zsi = [zs isKindOfClass:[NSDictionary class]] ? zs[@"zs"] : nil;
    if ([zsi isKindOfClass:[NSDictionary class]]) {
        NSString *ctHint = [zsi[@"ct_hint"] description];
        NSString *ctDes  = [zsi[@"ct_des_s"] description];
        if ([self isChineseText:ctDes]) {
            c.dressTip = ctDes;
        } else if ([self isChineseText:ctHint]) {
            c.dressTip = [NSString stringWithFormat:@"穿衣指数：%@", ctHint];
        }
        NSString *uvHint = [zsi[@"uv_hint"] description];
        if ([self isChineseText:uvHint] && [uvHint containsString:@"强"]) {
            // 紫外线强 → 叠加防晒提示
            NSString *base = c.dressTip ?: @"";
            c.dressTip = base.length ? [base stringByAppendingString:@"，注意防晒"] : @"注意防晒";
        }
    }
    if (!c.dressTip.length) c.dressTip = [self dressTipForLow:c.lowC condition:c.conditionText];

    if (c.feelsLikeC == 0) {
        c.feelsLikeC = [self feelsLikeWithTemp:c.tempC humidity:c.humidity windLevel:c.windLevel];
    }
    return c;
}

/// 从 "var X = {...};" 里抠并解析 JSON
- (nullable NSDictionary *)jsonObjectFromJS:(NSString *)src varName:(NSString *)name {
    NSRange kr = [src rangeOfString:[NSString stringWithFormat:@"var %@", name]];
    if (kr.location == NSNotFound) return nil;
    NSUInteger start = kr.location + kr.length;
    // 找第一个 {
    NSRange ob = [src rangeOfString:@"{" options:0 range:NSMakeRange(start, src.length - start)];
    if (ob.location == NSNotFound) return nil;
    // 括号配对（考虑字符串内的花括号）
    NSInteger depth = 0;
    BOOL inStr = NO;
    NSUInteger i = ob.location;
    for (; i < src.length; i++) {
        unichar ch = [src characterAtIndex:i];
        if (inStr) {
            if (ch == '\\') { i++; continue; }
            if (ch == '"') inStr = NO;
            continue;
        }
        if (ch == '"') { inStr = YES; continue; }
        if (ch == '{') depth++;
        else if (ch == '}') {
            depth--;
            if (depth == 0) break;
        }
    }
    if (depth != 0 || i >= src.length) return nil;
    NSString *json = [src substringWithRange:NSMakeRange(ob.location, i - ob.location + 1)];
    NSData *d = [json dataUsingEncoding:NSUTF8StringEncoding];
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
}

/// itboy（HTTP；其 TLS 已不可用，不可用 https）
- (void)fetchItboyWeather:(NSString *)code city:(NSString *)city
               completion:(void (^)(WCCurrentCondition *_Nullable))done {
    NSString *u = [NSString stringWithFormat:@"http://t.weather.itboy.net/api/weather/city/%@", code];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]];
    req.timeoutInterval = WCSourceTimeout;
    [[[self session] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        WCCurrentCondition *cond = nil;
        @try {
            if (data.length) {
                NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([json[@"status"] integerValue] == 200 && [json[@"data"] isKindOfClass:[NSDictionary class]]) {
                    cond = [self parseWeather:json city:city code:code];
                }
            }
        } @catch (NSException *e) { }
        dispatch_async(dispatch_get_main_queue(), ^{ done(cond); });
    }] resume];
}

#pragma mark - 坐标链（Open-Meteo：体感、日出日落、降水概率都在这里补）

- (void)fetchByCoordinatesForCity:(NSString *)city generation:(NSInteger)gen {
    [self geocodeSingleFallback:city completion:^(NSArray<NSString *> *codes) {
        NSString *geo = nil;
        for (NSString *c in codes) { if ([c hasPrefix:@"geo:"]) { geo = c; break; } }
        if (!geo) {
            // 彻底失败：占位
            WCCurrentCondition *p = [self placeholderWithCity:city];
            p.errorText = @"城市解析失败";
            [self commitCondition:p city:city generation:gen];
            return;
        }
        NSString *pair = [geo substringFromIndex:4];
        NSArray *pv = [pair componentsSeparatedByString:@","];
        if (pv.count != 2) {
            WCCurrentCondition *p = [self placeholderWithCity:city];
            p.errorText = @"坐标解析失败";
            [self commitCondition:p city:city generation:gen];
            return;
        }
        double lat = [pv[0] doubleValue], lon = [pv[1] doubleValue];
        __weak typeof(self) weakSelf = self;
        [self fetchOpenMeteoForLat:lat lon:lon city:city completion:^(WCCurrentCondition *c) {
            __strong typeof(weakSelf) self_ = weakSelf;
            if (!self_) return;
            if (c) {
                [self_ augmentWithSunAndFeels:c lat:lat lon:lon completion:^(WCCurrentCondition *full) {
                    [self_ commitCondition:full city:city generation:gen];
                }];
            } else {
                WCCurrentCondition *p = [self_ placeholderWithCity:city];
                p.errorText = @"所有数据源失败";
                [self_ commitCondition:p city:city generation:gen];
            }
        }];
    }];
}

- (void)fetchOpenMeteoForLat:(double)lat lon:(double)lon city:(NSString *)city
                  completion:(void (^)(WCCurrentCondition *_Nullable))done {
    NSString *u = [NSString stringWithFormat:
        @"https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f"
        @"&current=temperature_2m,relative_humidity_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m"
        @"&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max"
        @"&timezone=Asia%%2FShanghai&forecast_days=7", lat, lon];
    [self httpJSON:u timeout:WCSourceTimeout completion:^(id json, NSError *err) {
        WCCurrentCondition *c = nil;
        @try { if ([json isKindOfClass:[NSDictionary class]]) c = [self parseOpenMeteo:json city:city]; } @catch (NSException *e) {}
        done(c);
    }];
}

- (nullable WCCurrentCondition *)parseOpenMeteo:(NSDictionary *)json city:(NSString *)city {
    NSDictionary *cur = json[@"current"];
    NSDictionary *daily = json[@"daily"];
    if (![cur isKindOfClass:[NSDictionary class]]) return nil;

    WCCurrentCondition *c = [[WCCurrentCondition alloc] init];
    c.sourceName = @"Open-Meteo";
    c.locationName = city;
    c.tempC = (NSInteger)round([cur[@"temperature_2m"] doubleValue]);
    c.feelsLikeC = (NSInteger)round([cur[@"apparent_temperature"] doubleValue]);
    c.humidity = [cur[@"relative_humidity_2m"] integerValue];
    c.conditionText = wc_textFromWMO([cur[@"weather_code"] integerValue]);
    double dir = [cur[@"wind_direction_10m"] doubleValue];
    double spd = [cur[@"wind_speed_10m"] doubleValue];
    c.windText = [NSString stringWithFormat:@"%@%.0fkm/h", [self compassForDegree:dir], spd];
    c.windLevel = (NSInteger)round(spd / 5.0);
    c.aqi = 0; c.aqiLevel = @"--";

    if ([daily isKindOfClass:[NSDictionary class]]) {
        NSArray *codes = daily[@"weather_code"];
        NSArray *tmax  = daily[@"temperature_2m_max"];
        NSArray *tmin  = daily[@"temperature_2m_min"];
        NSArray *sr    = daily[@"sunrise"];
        NSArray *ss    = daily[@"sunset"];
        NSArray *pp    = daily[@"precipitation_probability_max"];
        if ([sr isKindOfClass:[NSArray class]] && sr.count && [sr[0] isKindOfClass:[NSString class]]) {
            c.sunrise = [self timePartOfISO:sr[0]];
        }
        if ([ss isKindOfClass:[NSArray class]] && ss.count && [ss[0] isKindOfClass:[NSString class]]) {
            c.sunset = [self timePartOfISO:ss[0]];
        }
        if ([pp isKindOfClass:[NSArray class]] && pp.count) c.precipProb = [pp[0] integerValue];

        NSMutableArray<WCDayForecast *> *days = [NSMutableArray array];
        NSUInteger n = [codes isKindOfClass:[NSArray class]] ? codes.count : 0;
        for (NSUInteger i = 0; i < n; i++) {
            WCDayForecast *d = [[WCDayForecast alloc] init];
            d.conditionText = wc_textFromWMO([codes[i] integerValue]);
            d.iconName = [self iconNameForText:d.conditionText];
            d.highC = i < tmax.count ? (NSInteger)round([tmax[i] doubleValue]) : 0;
            d.lowC  = i < tmin.count ? (NSInteger)round([tmin[i] doubleValue]) : 0;
            d.precipProb = i < pp.count ? [pp[i] integerValue] : -1;
            d.weekday = [self weekdayLabelForOffset:(NSInteger)i];
            [days addObject:d];
        }
        c.forecasts = days;
        if (days.count) { c.highC = days[0].highC; c.lowC = days[0].lowC; }
    }
    c.dressTip = [self dressTipForLow:c.lowC condition:c.conditionText];
    return c;
}

/// 已经有主源数据时，只补日出日落 + 体感 + 降水概率（不覆盖已有字段）
- (void)augmentWithSunAndFeels:(WCCurrentCondition *)c lat:(double)lat lon:(double)lon
                    completion:(void (^)(WCCurrentCondition *))done {
    NSString *u = [NSString stringWithFormat:
        @"https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f"
        @"&current=apparent_temperature"
        @"&daily=sunrise,sunset,precipitation_probability_max"
        @"&timezone=Asia%%2FShanghai&forecast_days=2", lat, lon];
    [self httpJSON:u timeout:6.0 completion:^(id json, NSError *err) {
        @try {
            if ([json isKindOfClass:[NSDictionary class]]) {
                NSDictionary *cur = json[@"current"];
                if ([cur isKindOfClass:[NSDictionary class]] && c.feelsLikeC == 0) {
                    c.feelsLikeC = (NSInteger)round([cur[@"apparent_temperature"] doubleValue]);
                }
                NSDictionary *daily = json[@"daily"];
                if ([daily isKindOfClass:[NSDictionary class]]) {
                    NSArray *sr = daily[@"sunrise"], *ss = daily[@"sunset"], *pp = daily[@"precipitation_probability_max"];
                    if (!c.sunrise.length && sr.count) c.sunrise = [self timePartOfISO:[sr[0] description]];
                    if (!c.sunset.length && ss.count)  c.sunset  = [self timePartOfISO:[ss[0] description]];
                    if (c.precipProb < 0 && pp.count)  c.precipProb = [pp[0] integerValue];
                    if (c.forecasts.count && pp.count) {
                        for (NSUInteger i = 0; i < c.forecasts.count && i < pp.count; i++) {
                            if (c.forecasts[i].precipProb < 0) c.forecasts[i].precipProb = [pp[i] integerValue];
                        }
                    }
                }
            }
        } @catch (NSException *e) {}
        done(c);
    }];
}

#pragma mark - 批量多城市（Open-Meteo 多点）

- (void)geocodeBatch:(NSArray<NSString *> *)cities
          completion:(void (^)(NSDictionary<NSString *, NSDictionary *> *geo))done {
    // 逐个地理编码（Open-Meteo geocoding 不支持批量），但并发，且命中本地名字缓存
    dispatch_group_t g = dispatch_group_create();
    NSMutableDictionary<NSString *, NSDictionary *> *out = [NSMutableDictionary dictionary];
    NSLock *lock = [[NSLock alloc] init];
    for (NSString *city in cities) {
        dispatch_group_enter(g);
        [self geocodeOne:city completion:^(NSDictionary *coord) {
            if (coord) { [lock lock]; out[city] = coord; [lock unlock]; }
            dispatch_group_leave(g);
        }];
    }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{ done(out); });
}

/// 城市名 → 坐标（Open-Meteo 地理编码；中文自动转拼音，全部试完才放弃）
/// 城市 → 坐标：先让 Apple 地图地理编码（中文地名准、不会把同名区县串到别的省），
/// 失败再回退 Open-Meteo 的拼音检索。
- (void)geocodeOne:(NSString *)city completion:(void (^)(NSDictionary *_Nullable))done {
    if (city.length == 0) { done(nil); return; }
    NSString *base = [self stripAdminSuffix:city];
    if (base.length == 0) base = city;

    CLGeocoder *gc = [[CLGeocoder alloc] init];
    CLLocationCoordinate2D center = CLLocationCoordinate2DMake(35.0, 105.0);
    CLRegion *cnRegion = [[CLCircularRegion alloc] initWithCenter:center
                                                          radius:3000000.0
                                                      identifier:@"CN"];
    __weak typeof(self) weakSelf = self;
    [gc geocodeAddressString:city inRegion:cnRegion completionHandler:^(NSArray<CLPlacemark *> *marks, NSError *err) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) { done(nil); return; }
        CLPlacemark *pick = nil;
        for (CLPlacemark *p in marks) {
            if (!p.location) continue;
            NSString *cc = p.ISOcountryCode ?: @"";
            if (cc.length && ![cc.uppercaseString isEqualToString:@"CN"]) continue;
            NSString *nm  = p.name ?: @"";
            NSString *loc = p.locality ?: @"";
            NSString *sub = p.subLocality ?: @"";
            if (!pick) pick = p;
            if ([nm containsString:base] || [loc containsString:base] || [sub containsString:base]) {
                pick = p;
                break;
            }
        }
        if (pick.location) {
            NSDictionary *coord = @{@"latitude":  @(pick.location.coordinate.latitude),
                                    @"longitude": @(pick.location.coordinate.longitude),
                                    @"name": pick.locality.length ? pick.locality : city};
            dispatch_async(dispatch_get_main_queue(), ^{ done(coord); });
            return;
        }
        [s geocodeLegacy:city completion:done];
    }];
}

- (void)geocodeLegacy:(NSString *)city completion:(void (^)(NSDictionary *_Nullable))done {
    NSString *q = city;
    NSMutableArray<NSString *> *tries = [NSMutableArray array];
    if ([self isChineseText:city]) {
        NSMutableString *py = [city mutableCopy];
        CFStringTransform((__bridge CFMutableStringRef)py, NULL, kCFStringTransformMandarinLatin, NO);
        CFStringTransform((__bridge CFMutableStringRef)py, NULL, kCFStringTransformStripDiacritics, NO);
        NSString *cand = [[py lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
        if (cand.length) [tries addObject:cand];
        // 去后缀再试一次拼音（白云区 → 白云 → baiyun）
        NSString *stripped = [self stripAdminSuffix:city];
        if (stripped.length && ![stripped isEqualToString:city]) {
            NSMutableString *py2 = [stripped mutableCopy];
            CFStringTransform((__bridge CFMutableStringRef)py2, NULL, kCFStringTransformMandarinLatin, NO);
            CFStringTransform((__bridge CFMutableStringRef)py2, NULL, kCFStringTransformStripDiacritics, NO);
            NSString *c2 = [[py2 lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
            if (c2.length && ![tries containsObject:c2]) [tries addObject:c2];
        }
    } else {
        [tries addObject:q];
    }
    [self geocodeQueryList:tries index:0 completion:done];
}

- (void)geocodeQueryList:(NSArray<NSString *> *)tries index:(NSUInteger)idx
              completion:(void (^)(NSDictionary *_Nullable))done {
    if (idx >= tries.count) { done(nil); return; }
    NSString *q = tries[idx];
    NSString *enc = [q stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]];
    NSString *u = [NSString stringWithFormat:
        @"https://geocoding-api.open-meteo.com/v1/search?name=%@&count=5", enc];
    __weak typeof(self) weakSelf = self;
    [self httpJSON:u timeout:6.0 completion:^(id json, NSError *err) {
        __strong typeof(weakSelf) self_ = weakSelf;
        if (!self_) { done(nil); return; }
        NSArray *res = [json isKindOfClass:[NSDictionary class]] ? json[@"results"] : nil;
        NSDictionary *best = nil;
        for (NSDictionary *r in res) {
            if (![r isKindOfClass:[NSDictionary class]]) continue;
            NSString *cc = [r[@"country_code"] description];
            if (cc.length && ![cc.lowercaseString isEqualToString:@"cn"]) continue;
            if (!best) { best = r; continue; }
            // 人口多的优先（朔州 vs 朔州机场）
            NSInteger p1 = [[r[@"population"] description] integerValue];
            NSInteger p0 = [[best[@"population"] description] integerValue];
            if (p1 > p0) best = r;
        }
        if (best) { done(best); return; }
        [self_ geocodeQueryList:tries index:idx + 1 completion:done];
    }];
}

- (void)fetchOpenMeteoBatch:(NSDictionary<NSString *, NSDictionary *> *)geo
                   original:(NSArray<NSString *> *)cities
                 completion:(void (^)(NSDictionary<NSString *, WCCurrentCondition *> *))done {
    if (geo.count == 0) { done(@{}); return; }
    NSMutableString *lats = [NSMutableString string];
    NSMutableString *lons = [NSMutableString string];
    NSMutableArray<NSString *> *ordered = [NSMutableArray array];
    for (NSString *c in cities) {
        NSDictionary *g = geo[c];
        if (!g) continue;
        if (lats.length) { [lats appendString:@","]; [lons appendString:@","]; }
        [lats appendFormat:@"%.4f", [g[@"latitude"] doubleValue]];
        [lons appendFormat:@"%.4f", [g[@"longitude"] doubleValue]];
        [ordered addObject:c];
    }
    if (ordered.count == 0) { done(@{}); return; }

    NSString *u = [NSString stringWithFormat:
        @"https://api.open-meteo.com/v1/forecast?latitude=%@&longitude=%@"
        @"&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code"
        @"&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset"
        @"&timezone=Asia%%2FShanghai&forecast_days=3", lats, lons];
    [self httpJSON:u timeout:12.0 completion:^(id json, NSError *err) {
        NSMutableDictionary<NSString *, WCCurrentCondition *> *out = [NSMutableDictionary dictionary];
        @try {
            NSArray *arr = [json isKindOfClass:[NSArray class]] ? json : ([json isKindOfClass:[NSDictionary class]] ? @[json] : nil);
            for (NSUInteger i = 0; i < arr.count && i < ordered.count; i++) {
                NSDictionary *one = arr[i];
                if (![one isKindOfClass:[NSDictionary class]]) continue;
                WCCurrentCondition *c = [self parseOpenMeteo:one city:ordered[i]];
                if (c) {
                    out[ordered[i]] = c;
                    self.memCache[ordered[i]] = c;
                    self.memCacheTime[ordered[i]] = @([[NSDate date] timeIntervalSince1970]);
                }
            }
        } @catch (NSException *e) {}
        done(out);
    }];
}

#pragma mark - itboy 解析（保留原逻辑）

- (nullable WCCurrentCondition *)parseWeather:(NSDictionary *)json city:(NSString *)city code:(NSString *)code {
    NSDictionary *d = json[@"data"];
    NSDictionary *cityInfo = json[@"cityInfo"];
    NSString *cityName = [cityInfo isKindOfClass:[NSDictionary class]]
        ? [[cityInfo[@"city"] description] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
        : nil;

    WCCurrentCondition *cond = [[WCCurrentCondition alloc] init];
    cond.cityCode = code ?: @"";
    cond.sourceName = @"itboy";
    cond.locationName = [self displayNameFor:([self isChineseText:cityName] ? cityName : city) code:code typed:city];

    double nowTemp = [[self numberFromText:[d[@"wendu"] description]] doubleValue];
    cond.humidity = [self extractInt:[d[@"shidu"] description]];
    cond.tempC = (NSInteger)round(nowTemp);
    cond.aqi = [d[@"pm25"] integerValue];
    cond.aqiLevel = [d[@"quality"] description].length ? d[@"quality"] : wc_aqiLevel(cond.aqi);

    NSArray *forecast = d[@"forecast"];
    if (!([forecast isKindOfClass:[NSArray class]] && forecast.count)) return nil;

    NSDictionary *today = forecast[0];
    cond.conditionText = [today[@"type"] description];
    cond.lowC  = [self extractInt:[today[@"low"] description]];
    cond.highC = [self extractInt:[today[@"high"] description]];
    cond.windLevel = [self extractInt:[today[@"fl"] description]];
    cond.windText = [NSString stringWithFormat:@"%@ %@", [today[@"fx"] description], [today[@"fl"] description]];
    cond.aqi = [today[@"aqi"] integerValue] ?: cond.aqi;
    cond.feelsLikeC = [self feelsLikeWithTemp:nowTemp humidity:cond.humidity windLevel:cond.windLevel];

    NSMutableArray<WCDayForecast *> *days = [NSMutableArray array];
    for (NSInteger i = 0; i < forecast.count && days.count < 7; i++) {
        NSDictionary *f = forecast[i];
        WCDayForecast *day = [[WCDayForecast alloc] init];
        day.weekday = [f[@"week"] description];
        day.conditionText = [f[@"type"] description];
        day.iconName = [self iconNameForText:day.conditionText];
        day.lowC  = [self extractInt:[f[@"low"] description]];
        day.highC = [self extractInt:[f[@"high"] description]];
        day.precipProb = -1;
        [days addObject:day];
    }
    cond.forecasts = days;
    cond.dressTip = [self dressTipForLow:cond.lowC condition:cond.conditionText];

    // 日出日落（itboy 就在 forecast[0] 里）
    for (NSDictionary *src in @[today, d]) {
        for (NSString *k in @[@"sunrise", @"sunriseTime"]) {
            id v = src[k];
            if ([v isKindOfClass:[NSString class]] && [v length] && !cond.sunrise) cond.sunrise = v;
        }
        for (NSString *k in @[@"sunset", @"sunsetTime"]) {
            id v = src[k];
            if ([v isKindOfClass:[NSString class]] && [v length] && !cond.sunset) cond.sunset = v;
        }
    }
    return cond;
}

#pragma mark - 地名显示

- (NSString *)displayNameFor:(NSString *)base code:(NSString *)code typed:(NSString *)typed {
    NSString *disp = code.length ? self.codeNames[code] : nil;
    NSString *shown = base;
    if (disp.length) shown = disp;
    if (![self isChineseText:shown]) shown = typed ?: @"";

    // 用户填了区县/街道级名字 → 以填写的为准
    if ([self isChineseText:typed] && ([self isDistrictLevel:typed] || [self isStreetLevel:typed])) {
        shown = typed;
    }
    // 同名跨省 → 加地级市前缀
    if (self.nameAmbiguous || self.provinceSpecified) {
        NSString *prov = self.codeProvinces[code] ?: @"";
        if (prov.length && [self isChineseText:shown] && ![shown containsString:prov]) {
            shown = [NSString stringWithFormat:@"%@·%@", prov, shown];
        }
    }
    return shown ?: @"";
}

#pragma mark - 工具

- (NSURLSession *)session {
    static NSURLSession *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = WCSourceTimeout;
        cfg.timeoutIntervalForResource = WCSourceTimeout * 2;
        cfg.HTTPMaximumConnectionsPerHost = 4;
        cfg.HTTPShouldUsePipelining = YES;
        // 卡片场景：允许走蜂窝，但别让系统无谓等待
        cfg.allowsCellularAccess = YES;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        s = [NSURLSession sessionWithConfiguration:cfg];
    });
    return s;
}

- (void)httpJSON:(NSString *)u timeout:(NSTimeInterval)to completion:(void (^)(id _Nullable, NSError *_Nullable))done {
    NSURL *url = [NSURL URLWithString:u];
    if (!url) { done(nil, [NSError errorWithDomain:@"WC" code:-1 userInfo:nil]); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = to;
    [req setValue:@"WeatherClock/2.4 (iPhone)" forHTTPHeaderField:@"User-Agent"];
    [[[self session] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        id json = nil;
        @try { if (data.length) json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil]; }
        @catch (NSException *e) {}
        dispatch_async(dispatch_get_main_queue(), ^{ done(json, err); });
    }] resume];
}

- (NSInteger)extractInt:(NSString *)text {
    NSString *num = [self numberFromText:text];
    return num.length ? [num integerValue] : 0;
}

- (NSString *)numberFromText:(NSString *)text {
    if (!text.length) return nil;
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"-?\\d+(\\.\\d+)?" options:0 error:nil];
    });
    NSTextCheckingResult *m = [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!m) return nil;
    return [text substringWithRange:m.range];
}

- (NSString *)timePartOfISO:(NSString *)iso {
    if (iso.length >= 16) return [iso substringWithRange:NSMakeRange(11, 5)];
    return iso ?: @"";
}

- (NSString *)weekdayLabelForOffset:(NSInteger)off {
    if (off == 0) return @"今天";
    if (off == 1) return @"明天";
    if (off == 2) return @"后天";
    static NSArray *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ names = @[@"周日", @"周一", @"周二", @"周三", @"周四", @"周五", @"周六"]; });
    NSDate *d = [NSDate dateWithTimeIntervalSinceNow:off * 86400];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSInteger wd = [cal component:NSCalendarUnitWeekday fromDate:d];
    return names[(wd - 1 + 7) % 7];
}

- (NSString *)compassForDegree:(double)deg {
    static NSArray *dirs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ dirs = @[@"北风", @"东北风", @"东风", @"东南风", @"南风", @"西南风", @"西风", @"西北风"]; });
    NSInteger idx = (NSInteger)round(deg / 45.0) % 8;
    return dirs[idx];
}

- (NSInteger)feelsLikeWithTemp:(double)t humidity:(NSInteger)rh windLevel:(NSInteger)wl {
    double feel = t;
    if (t < 20) {
        double factor = t < 10 ? 1.6 : 0.8;
        feel -= wl * 1.0 * factor;
    }
    if (t >= 20) {
        double humidity = MAX(0, rh - 50);
        double factor = t >= 28 ? 1.4 : 0.8;
        feel += humidity / 10.0 * factor;
    }
    return (NSInteger)round(feel);
}

- (NSString *)iconNameForText:(NSString *)text {
    if ([text containsString:@"雷"])  return @"thunder";
    if ([text containsString:@"雪"])  return @"snow";
    if ([text containsString:@"雹"])  return @"thunder";
    if ([text containsString:@"雨"])  return @"rain";
    if ([text containsString:@"雾"] || [text containsString:@"霾"]) return @"fog";
    if ([text containsString:@"沙"] || [text containsString:@"尘"]) return @"fog";
    if ([text containsString:@"阴"])  return @"cloudy";
    if ([text containsString:@"云"])  return @"partlycloudy";
    return @"sunny";
}

- (NSString *)dressTipForLow:(NSInteger)low condition:(NSString *)cond {
    NSMutableArray *parts = [NSMutableArray array];
    NSString *main;
    if (low < 0)        main = @"羽绒服配保暖内衣，帽子围巾手套齐备";
    else if (low <= 4)  main = @"厚羽绒服或棉服，注意头颈保暖";
    else if (low <= 11) main = @"厚外套加毛衣/卫衣";
    else if (low <= 19) main = @"长袖外搭薄外套";
    else if (low <= 27) main = @"薄长袖或短袖，早晚添件外衣";
    else                main = @"短袖短裤，注意防晒补水";
    [parts addObject:main];
    if ([cond containsString:@"雨"]) [parts addObject:@"出门带伞"];
    if ([cond containsString:@"雪"]) [parts addObject:@"路滑慢行注意防滑"];
    if ([cond containsString:@"晴"] && low >= 12) [parts addObject:@"注意防晒"];
    return [parts componentsJoinedByString:@"，"];
}

- (WCCurrentCondition *)placeholderWithCity:(NSString *)city {
    WCCurrentCondition *c = [[WCCurrentCondition alloc] init];
    c.locationName = city ?: @"";
    c.conditionText = @"--";
    c.aqiLevel = @"--";
    return c;
}

#pragma mark - 收尾与缓存写入

- (void)commitCondition:(WCCurrentCondition *)cond city:(NSString *)city generation:(NSInteger)gen {
    if (![self isGenerationCurrent:gen forCity:city]) {
        return;   // 旧请求，只丢弃，不回调（避免闪回旧数据）
    }

    // @auto 只是内部缓存键，任何情况下都不要把字面量显示到卡片上
    if ([city isEqualToString:kWCAutoCityKey] &&
        (!cond.locationName.length || [cond.locationName isEqualToString:kWCAutoCityKey])) {
        cond.locationName = [self labelForCity:city];
    }

    // 占位（全源失败）不写缓存，否则下次呼出 6 小时内都只看到 "--"
    BOOL failed = (cond.conditionText.length == 0 || [cond.conditionText isEqualToString:@"--"]);
    if (!failed) {
        cond.fetchedAt = [[NSDate date] timeIntervalSince1970];
        cond.stale = NO;
        self.memCache[city] = cond;
        self.memCacheTime[city] = @(cond.fetchedAt);
        [self writeDiskCache:cond city:city];
    }

    NSArray<WCWeatherCompletion> *waiters = [self.pendingByCity[city] copy];
    [self.pendingByCity removeObjectForKey:city];
    dispatch_async(dispatch_get_main_queue(), ^{
        for (WCWeatherCompletion cb in waiters) {
            if (cb) cb(cond, failed ? [NSError errorWithDomain:@"WCWeather" code:-2
                                                       userInfo:@{NSLocalizedDescriptionKey: cond.errorText ?: @"取数失败"}] : nil);
        }
    });
}

- (void)finishForCity:(NSString *)city condition:(WCCurrentCondition *)cond error:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSArray<WCWeatherCompletion> *waiters = [self.pendingByCity[city] copy];
        [self.pendingByCity removeObjectForKey:city];
        for (WCWeatherCompletion cb in waiters) {
            if (cb) cb(cond, error);
        }
    });
}

- (void)finishBatch:(NSDictionary<NSString *, WCCurrentCondition *> *)result
         completion:(void (^)(NSDictionary<NSString *, WCCurrentCondition *> *))completion {
    dispatch_async(dispatch_get_main_queue(), ^{ completion(result ?: @{}); });
}

#pragma mark - 磁盘缓存

- (NSString *)diskCachePath {
    [[NSFileManager defaultManager] createDirectoryAtPath:kWCDiskCacheDir
                              withIntermediateDirectories:YES attributes:nil error:nil];
    return [kWCDiskCacheDir stringByAppendingPathComponent:kWCDiskCacheFile];
}

- (NSMutableDictionary *)loadDiskCache {
    id obj = [NSKeyedUnarchiver unarchiveObjectWithFile:[self diskCachePath]];
    return [obj isKindOfClass:[NSMutableDictionary class]] ? obj : [NSMutableDictionary dictionary];
}

- (WCCurrentCondition *)diskCacheForCity:(NSString *)city {
    NSDictionary *all = [self loadDiskCache];
    id v = all[city];
    return [v isKindOfClass:[WCCurrentCondition class]] ? v : nil;
}

- (void)writeDiskCache:(WCCurrentCondition *)cond city:(NSString *)city {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableDictionary *all = [self loadDiskCache];
        all[city] = cond;
        // 最多保留 20 个城市，超出删最老的
        if (all.count > 20) {
            NSArray *sorted = [all keysSortedByValueUsingComparator:^NSComparisonResult(id a, id b) {
                NSTimeInterval ta = [a isKindOfClass:[WCCurrentCondition class]] ? [(WCCurrentCondition *)a fetchedAt] : 0;
                NSTimeInterval tb = [b isKindOfClass:[WCCurrentCondition class]] ? [(WCCurrentCondition *)b fetchedAt] : 0;
                return ta < tb ? NSOrderedAscending : NSOrderedDescending;
            }];
            for (NSUInteger i = 0; i < sorted.count - 20; i++) [all removeObjectForKey:sorted[i]];
        }
        [NSKeyedArchiver archiveRootObject:all toFile:[self diskCachePath]];
    });
}

- (void)removeDiskCacheForCity:(NSString *)city {
    NSMutableDictionary *all = [self loadDiskCache];
    [all removeObjectForKey:city];
    [NSKeyedArchiver archiveRootObject:all toFile:[self diskCachePath]];
}

- (void)removeDiskCache {
    [[NSFileManager defaultManager] removeItemAtPath:[self diskCachePath] error:nil];
}

@end

#import "WCWeatherKitClient.h"
#import "WeatherClockPrefs.h"
#import <Security/Security.h>

/**
 WCWeatherKitClient —— 直接吃「系统天气同源」数据

 两条路径，自动择优：
   A. 复用系统令牌（默认，零配置）
      系统天气 App 把自己的 WDS JWT 存在
        /var/mobile/Containers/Data/Application/<UUID>/Library/Preferences/com.apple.weather.plist
      键名 wdsAuthToken。有效期约 30 天（Apple 每 ~30 天换一次）。
      本类跨所有 App 容器扫描这份 plist，拿令牌直接打 weatherkit.apple.com，
      与系统天气 App 的数据一模一样（同一条链路、同一个 token、同一份数据集）。
   B. 自建密钥（可选，令牌过期/系统重签时兜底）
      配 WKServiceID / WKKeyID / WKTeamID / WKP8Path，自己签 ES256 JWT。
 */

static NSString *const kWKServiceID = @"WKServiceID";
static NSString *const kWKKeyID     = @"WKKeyID";
static NSString *const kWKTeamID    = @"WKTeamID";
static NSString *const kWKP8Path    = @"WKP8Path";

/// 自建 JWT 有效期（苹果上限 1 小时，留余量）
static const NSTimeInterval WKSelfTokenTTL = 3000;
/// 系统令牌扫描节流
static const NSTimeInterval WKScanThrottle = 300;

@interface WCWeatherKitClient ()
@property (nonatomic, copy, readwrite, nullable) NSString *lastError;

// —— A：系统令牌
@property (nonatomic, copy, nullable) NSString *sysToken;
@property (nonatomic, assign) NSTimeInterval sysTokenExp;
@property (nonatomic, assign) NSTimeInterval lastScanAt;
@property (nonatomic, copy, nullable) NSString *sysTokenSource;   // 命中的 plist 路径

// —— B：自建令牌
@property (nonatomic, copy, nullable) NSString *selfToken;
@property (nonatomic, assign) NSTimeInterval selfTokenAt;

@property (nonatomic, strong, nullable) NSURLSession *session;
@end

@implementation WCWeatherKitClient

+ (instancetype)shared {
    static WCWeatherKitClient *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (NSURLSession *)session {
    if (!_session) {
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 10.0;
        cfg.timeoutIntervalForResource = 16.0;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        _session = [NSURLSession sessionWithConfiguration:cfg];
    }
    return _session;
}

#pragma mark - 可用性

- (BOOL)canUse {
    if ([self currentToken].length) return YES;
    _lastError = @"未找到系统天气令牌，也未配置自建密钥（WKServiceID/WKKeyID/WKTeamID/WKP8Path）";
    return NO;
}

/// 当前最优令牌：系统令牌优先，过期则用自建
- (nullable NSString *)currentToken {
    NSString *t = [self systemToken];
    if (t.length) return t;
    return [self selfSignedToken:NO];
}

#pragma mark - A：抓系统令牌

- (nullable NSString *)systemToken {
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (self.sysToken.length && self.sysTokenExp > now + 60) return self.sysToken;
    if (now - self.lastScanAt < WKScanThrottle) {
        // 节流期内不重复扫盘，直接回旧值（可能已过期）
        return (self.sysToken.length && self.sysTokenExp > now) ? self.sysToken : nil;
    }
    self.lastScanAt = now;
    [self scanForSystemToken];
    if (self.sysToken.length && self.sysTokenExp > now) return self.sysToken;
    return nil;
}

/// 跨所有 App 数据容器找 com.apple.weather.plist 里的 wdsAuthToken
- (void)scanForSystemToken {
    NSString *base = @"/var/mobile/Containers/Data/Application";
    NSFileManager *fm = [NSFileManager defaultManager];

    NSMutableArray<NSString *> *candidates = [NSMutableArray array];

    // ① 已知天气容器（最快路径）
    NSString *weatherContainer = [self containerPathForBundle:@"com.apple.weather"];
    if (weatherContainer.length) {
        [candidates addObject:[weatherContainer stringByAppendingPathComponent:@"Library/Preferences/com.apple.weather.plist"]];
    }
    [candidates addObject:@"/var/mobile/Library/Preferences/com.apple.weather.plist"];

    // ② 全量扫描（限制 400 个目录，避免卡顿）
    NSArray *dirs = [fm contentsOfDirectoryAtPath:base error:nil];
    NSUInteger scanned = 0;
    for (NSString *d in dirs) {
        if (scanned++ > 400) break;
        NSString *p = [base stringByAppendingPathComponent:
                       [d stringByAppendingPathComponent:@"Library/Preferences/com.apple.weather.plist"]];
        [candidates addObject:p];
    }

    for (NSString *path in candidates) {
        if (![fm fileExistsAtPath:path]) continue;
        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:path];
        NSString *token = plist[@"wdsAuthToken"];
        if (![token isKindOfClass:[NSString class]] || token.length < 50) continue;
        if ([self adoptToken:token from:path]) return;
    }
}

- (BOOL)adoptToken:(NSString *)token from:(NSString *)path {
    NSTimeInterval exp = [self expiryOfJWT:token];
    if (exp > 0 && exp < [[NSDate date] timeIntervalSince1970]) {
        self.lastError = [NSString stringWithFormat:@"令牌已过期：%@", path];
        return NO;
    }
    self.sysToken = token;
    self.sysTokenExp = exp;
    self.sysTokenSource = path;
    return YES;
}

/// 解 JWT payload 拿 exp（base64url 手解，不依赖第三方）
- (NSTimeInterval)expiryOfJWT:(NSString *)jwt {
    NSArray *parts = [jwt componentsSeparatedByString:@"."];
    if (parts.count < 2) return 0;
    NSString *p = parts[1];
    p = [p stringByReplacingOccurrencesOfString:@"-" withString:@"+"];
    p = [p stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (p.length % 4) p = [p stringByAppendingString:@"="];
    NSData *d = [[NSData alloc] initWithBase64EncodedString:p options:0];
    if (!d) return 0;
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
    id exp = [json isKindOfClass:[NSDictionary class]] ? json[@"exp"] : nil;
    return [exp isKindOfClass:[NSNumber class]] ? [exp doubleValue] : 0;
}

/// 用 MCM 元数据把 bundleID 映射到容器 UUID（不改配置也能定位）
- (nullable NSString *)containerPathForBundle:(NSString *)bundleID {
    NSString *base = @"/var/mobile/Containers/Data/Application";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *dirs = [fm contentsOfDirectoryAtPath:base error:nil];
    for (NSString *d in dirs) {
        NSString *dir = [base stringByAppendingPathComponent:d];
        NSString *meta = [dir stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
        if (![fm fileExistsAtPath:meta]) continue;
        NSDictionary *m = [NSDictionary dictionaryWithContentsOfFile:meta];
        if ([m[@"MCMMetadataIdentifier"] isEqualToString:bundleID]) return dir;
    }
    return nil;
}

#pragma mark - B：自建 ES256 JWT（兜底）

- (NSString *)serviceID { return [WCPPrefs stringForKey:kWKServiceID default:@""]; }
- (NSString *)keyID     { return [WCPPrefs stringForKey:kWKKeyID     default:@""]; }
- (NSString *)teamID    { return [WCPPrefs stringForKey:kWKTeamID    default:@""]; }

- (NSString *)p8Path {
    NSString *p = [WCPPrefs stringForKey:kWKP8Path default:@""];
    return p.length ? p : @"/var/mobile/Library/Preferences/wc_weatherkit.p8";
}

static NSString *wc_b64url(NSData *data) {
    NSString *s = [data base64EncodedStringWithOptions:0];
    s = [s stringByReplacingOccurrencesOfString:@"+" withString:@"-"];
    s = [s stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    s = [s stringByReplacingOccurrencesOfString:@"=" withString:@""];
    return s;
}

- (nullable NSString *)selfSignedToken:(BOOL)force {
    if (self.serviceID.length == 0 || self.keyID.length < 8 || self.teamID.length < 8) return nil;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (!force && self.selfToken.length && now - self.selfTokenAt < WKSelfTokenTTL) return self.selfToken;

    NSData *rawKey = [self rawP256Key];
    if (!rawKey) return nil;

    NSDictionary *header = @{@"alg": @"ES256", @"kid": self.keyID, @"typ": @"JWT", @"id": self.serviceID};
    NSDictionary *payload = @{@"iss": self.teamID, @"iat": @((long long)now),
                              @"exp": @((long long)(now + 3600)), @"sub": self.serviceID};
    NSData *h = [NSJSONSerialization dataWithJSONObject:header options:0 error:nil];
    NSData *p = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    NSString *input = [NSString stringWithFormat:@"%@.%@", wc_b64url(h), wc_b64url(p)];

    NSData *sig = [self signES256:[input dataUsingEncoding:NSUTF8StringEncoding] rawKey:rawKey];
    if (!sig) return nil;

    NSString *jwt = [NSString stringWithFormat:@"%@.%@", input, wc_b64url(sig)];
    self.selfToken = jwt;
    self.selfTokenAt = now;
    return jwt;
}

/// PKCS#8 PEM → P-256 raw 私钥（32B，取 DER 尾部）
- (nullable NSData *)rawP256Key {
    NSString *pem = [NSString stringWithContentsOfFile:[self p8Path] encoding:NSUTF8StringEncoding error:nil];
    if (!pem.length) { self.lastError = @"p8 私钥读取失败"; return nil; }
    NSMutableString *body = [pem mutableCopy];
    NSArray *junk = @[@"-----BEGIN PRIVATE KEY-----", @"-----END PRIVATE KEY-----",
                      @"-----BEGIN EC PRIVATE KEY-----", @"-----END EC PRIVATE KEY-----",
                      @"\n", @"\r", @" "];
    for (NSString *j in junk) {
        [body replaceOccurrencesOfString:j withString:@"" options:0 range:NSMakeRange(0, body.length)];
    }
    NSData *der = [[NSData alloc] initWithBase64EncodedString:body options:0];
    if (der.length < 32) { self.lastError = @"p8 解析失败"; return nil; }
    return [der subdataWithRange:NSMakeRange(der.length - 32, 32)];
}

- (nullable NSData *)signES256:(NSData *)input rawKey:(NSData *)rawKey {
    NSDictionary *attrs = @{(__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeECSECPrimeRandom,
                            (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPrivate,
                            (__bridge id)kSecAttrKeySizeInBits: @256};
    CFErrorRef err = NULL;
    SecKeyRef sk = SecKeyCreateWithData((__bridge CFDataRef)rawKey, (__bridge CFDictionaryRef)attrs, &err);
    if (!sk) { self.lastError = @"p8 无法导入 SecKey（需 PKCS#8 P-256）"; return nil; }
    SecKeyAlgorithm alg = kSecKeyAlgorithmECDSASignatureMessageX962SHA256;
    if (!SecKeyIsAlgorithmSupported(sk, kSecKeyOperationTypeSign, alg)) {
        CFRelease(sk); self.lastError = @"设备不支持 ECDSA P-256"; return nil;
    }
    CFDataRef sig = SecKeyCreateSignature(sk, alg, (__bridge CFDataRef)input, &err);
    CFRelease(sk);
    if (!sig) { self.lastError = @"JWT 签名失败"; return nil; }
    return [self derToRaw:(__bridge_transfer NSData *)sig];
}

/// DER {INTEGER r, INTEGER s} → 64B raw
- (nullable NSData *)derToRaw:(NSData *)der {
    if (der.length < 8) return nil;
    const uint8_t *b = der.bytes;
    NSUInteger i = 0;
    if (b[i++] != 0x30) return nil;
    NSUInteger len = b[i++];
    if (len & 0x80) {
        NSUInteger n = len & 0x7F;
        if (n == 0 || n > 2) return nil;
        len = 0;
        for (NSUInteger k = 0; k < n; k++) len = (len << 8) | b[i++];
    }
    uint8_t out[64]; memset(out, 0, sizeof(out));
    for (int part = 0; part < 2; part++) {
        if (i >= der.length || b[i] != 0x02) return nil;
        i++;
        if (i >= der.length) return nil;
        NSUInteger ilen = b[i++];
        if (ilen & 0x80) return nil;
        if (i + ilen > der.length) return nil;
        NSUInteger src = i, n = ilen;
        while (n > 1 && b[src] == 0x00) { src++; n--; }
        if (n > 32) return nil;
        memcpy(out + (part == 0 ? 32 - n : 64 - n), b + src, n);
        i += ilen;
    }
    return [NSData dataWithBytes:out length:64];
}

#pragma mark - 请求

- (NSString *)languageTag {
    NSString *lang = [NSLocale preferredLanguages].firstObject ?: @"zh-Hans";
    if ([lang hasPrefix:@"zh-Hant"] || [lang hasPrefix:@"zh-TW"] || [lang hasPrefix:@"zh-HK"]) return @"zh-Hant";
    if ([lang hasPrefix:@"zh"]) return @"zh-Hans";
    return @"en";
}

- (void)requestForLatitude:(double)lat longitude:(double)lon completion:(WCWeatherCompletion)completion {
    if (!completion) return;
    NSString *token = [self currentToken];
    if (!token.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(nil, [NSError errorWithDomain:@"WCWeatherKit" code:-1
                                            userInfo:@{NSLocalizedDescriptionKey: self.lastError ?: @"无可用令牌"}]);
        });
        return;
    }
    [self send:token lat:lat lon:lon retried:NO completion:completion];
}

- (void)send:(NSString *)token lat:(double)lat lon:(double)lon retried:(BOOL)retried
  completion:(WCWeatherCompletion)completion {
    NSString *u = [NSString stringWithFormat:
        @"https://weatherkit.apple.com/api/v1/weather/%@/%.4f/%.4f"
        @"?dataSets=currentWeather,forecastDaily,forecastHourly", [self languageTag], lat, lon];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:u]];
    [req setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    [req setValue:@"WeatherClock/2.4 (iPhone)" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 10.0;

    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
        NSInteger code = [(NSHTTPURLResponse *)resp statusCode];
        if ((code == 401 || code == 403) && !retried) {
            // 令牌失效：强制重扫系统 plist → 再试自建 → 再试一次
            self.sysToken = nil; self.sysTokenExp = 0; self.lastScanAt = 0;
            NSString *next = [self currentToken];
            if (next.length) { [self send:next lat:lat lon:lon retried:YES completion:completion]; return; }
        }
        WCCurrentCondition *cond = nil;
        @try {
            if (code == 200 && data.length) {
                NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([json isKindOfClass:[NSDictionary class]]) cond = [self parse:json];
            } else if (code == 401) {
                self.lastError = @"WeatherKit 401：令牌被拒（系统天气令牌已换，或需自建密钥）";
            } else if (code == 403) {
                self.lastError = @"WeatherKit 403：无权限/额度用尽";
            } else if (code == 429) {
                self.lastError = @"WeatherKit 429：请求超限";
            } else if (code != 0) {
                self.lastError = [NSString stringWithFormat:@"WeatherKit HTTP %ld", (long)code];
            }
        } @catch (NSException *e) { }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(cond, cond ? nil : [NSError errorWithDomain:@"WCWeatherKit"
                                                             code:code
                                                         userInfo:@{NSLocalizedDescriptionKey: self.lastError ?: @"解析失败"}]);
        });
    }] resume];
}

#pragma mark - 解析（实测得到的真实结构）

- (nullable WCCurrentCondition *)parse:(NSDictionary *)json {
    NSDictionary *cur = json[@"currentWeather"];
    if (![cur isKindOfClass:[NSDictionary class]]) return nil;

    WCCurrentCondition *c = [[WCCurrentCondition alloc] init];
    c.sourceName = @"Apple Weather";

    NSNumber *temp = cur[@"temperature"];
    NSNumber *feels = cur[@"temperatureApparent"];
    NSNumber *hum = cur[@"humidity"];
    NSNumber *windS = cur[@"windSpeed"];
    NSNumber *windD = cur[@"windDirection"];
    NSNumber *uv = cur[@"uvIndex"];

    c.tempC      = temp  ? (NSInteger)round(temp.doubleValue)  : 0;
    c.feelsLikeC = feels ? (NSInteger)round(feels.doubleValue) : c.tempC;
    // humidity 是 0-1 比例
    if (hum) c.humidity = (NSInteger)round(hum.doubleValue <= 1.0 ? hum.doubleValue * 100 : hum.doubleValue);
    if (windS) {
        c.windLevel = (NSInteger)round(windS.doubleValue / 5.0);
        c.windText = [NSString stringWithFormat:@"%@ %.1fkm/h",
                      [self compass:windD ? windD.doubleValue : 0], windS.doubleValue];
    }
    (void)uv;

    NSString *code = [cur[@"conditionCode"] description];
    c.conditionText = [self textFromConditionCode:code];

    // —— 逐日（days 是数组，不是 {data:[]}）
    NSDictionary *daily = json[@"forecastDaily"];
    NSArray *days = [daily isKindOfClass:[NSDictionary class]] ? daily[@"days"] : nil;
    if ([days isKindOfClass:[NSArray class]] && days.count) {
        NSMutableArray<WCDayForecast *> *list = [NSMutableArray array];
        for (NSUInteger i = 0; i < days.count && i < 7; i++) {
            NSDictionary *d = days[i];
            if (![d isKindOfClass:[NSDictionary class]]) continue;
            WCDayForecast *day = [[WCDayForecast alloc] init];
            day.highC = [d[@"temperatureMax"] isKindOfClass:[NSNumber class]]
                        ? (NSInteger)round([d[@"temperatureMax"] doubleValue]) : 0;
            day.lowC  = [d[@"temperatureMin"] isKindOfClass:[NSNumber class]]
                        ? (NSInteger)round([d[@"temperatureMin"] doubleValue]) : 0;
            NSString *dc = [d[@"conditionCode"] description];
            day.conditionText = [self textFromConditionCode:dc];
            day.iconName = [self iconForCode:dc];
            NSNumber *pp = d[@"precipitationChance"];
            day.precipProb = [pp isKindOfClass:[NSNumber class]]
                             ? (NSInteger)round(pp.doubleValue <= 1.0 ? pp.doubleValue * 100 : pp.doubleValue) : -1;
            day.weekday = [self weekdayForOffset:(NSInteger)i];
            [list addObject:day];
        }
        c.forecasts = list;
        if (list.count) { c.highC = list[0].highC; c.lowC = list[0].lowC; }

        // 日出日落：UTC 时间字符串 → 本地 HH:mm
        NSDictionary *d0 = [days[0] isKindOfClass:[NSDictionary class]] ? days[0] : nil;
        if (d0) {
            c.sunrise = [self localHHmm:d0[@"sunrise"]];
            c.sunset  = [self localHHmm:d0[@"sunset"]];
            NSNumber *pp0 = d0[@"precipitationChance"];
            if ([pp0 isKindOfClass:[NSNumber class]]) {
                c.precipProb = (NSInteger)round(pp0.doubleValue <= 1.0 ? pp0.doubleValue * 100 : pp0.doubleValue);
            }
        }
    } else {
        // 没有 daily 也给当前值兜底
        NSNumber *tmax = cur[@"temperatureTodayMax"];
        NSNumber *tmin = cur[@"temperatureTodayMin"];
        if (tmax) c.highC = (NSInteger)round(tmax.doubleValue);
        if (tmin) c.lowC  = (NSInteger)round(tmin.doubleValue);
    }

    c.aqi = 0;
    c.aqiLevel = @"--";
    c.dressTip = [self dressTipForLow:c.lowC condition:c.conditionText];
    if (!c.locationName.length) c.locationName = @"当前位置";
    return c;
}

/// "2026-12-18T23:45:17Z" → 设备本地 "07:45"
- (NSString *)localHHmm:(id)v {
    if (![v isKindOfClass:[NSString class]]) return @"";
    NSISO8601DateFormatter *f = [[NSISO8601DateFormatter alloc] init];
    f.formatOptions = NSISO8601DateFormatWithFullDate | NSISO8601DateFormatWithFullTime;
    NSDate *date = [f dateFromString:v];
    if (!date) return @"";
    NSDateFormatter *out = [[NSDateFormatter alloc] init];
    out.dateFormat = @"HH:mm";
    out.timeZone = [NSTimeZone localTimeZone];
    return [out stringFromDate:date];
}

- (NSString *)textFromConditionCode:(NSString *)code {
    if (!code.length) return @"多云";
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"Clear": @"晴", @"MostlyClear": @"晴", @"PartlyCloudy": @"多云", @"Cloudy": @"阴",
            @"MostlyCloudy": @"多云", @"Foggy": @"雾", @"Haze": @"霾", @"Smoky": @"烟",
            @"BlowingDust": @"扬沙", @"Snow": @"雪", @"ScatteredSnow": @"阵雪", @"HeavySnow": @"大雪",
            @"Rain": @"雨", @"Drizzle": @"毛毛雨", @"FreezingDrizzle": @"冻雨", @"FreezingRain": @"冻雨",
            @"HeavyRain": @"大雨", @"ScatteredShowers": @"阵雨", @"Thunderstorm": @"雷阵雨",
            @"StrongStorms": @"强雷阵雨", @"Hail": @"冰雹", @"Sleet": @"雨夹雪",
            @"WintryMix": @"雨夹雪", @"Blizzard": @"暴雪", @"TropicalStorm": @"热带风暴",
            @"Hurricane": @"飓风", @"Windy": @"大风", @"Hot": @"炎热", @"Cold": @"寒冷",
            @"Breezy": @"微风", @"IsolatedThunderstorms": @"局部雷阵雨",
            @"Flurries": @"小雪", @"BlowingSnow": @"风雪"
        };
    });
    return map[code] ?: code;
}

- (NSString *)iconForCode:(NSString *)code {
    NSString *t = [self textFromConditionCode:code];
    if ([t containsString:@"雷"]) return @"cloud.bolt.fill";
    if ([t containsString:@"雪"] || [t containsString:@"冰雹"]) return @"cloud.snow.fill";
    if ([t containsString:@"雨"]) return @"cloud.rain.fill";
    if ([t containsString:@"雾"] || [t containsString:@"霾"] || [t containsString:@"沙"] || [t containsString:@"烟"])
        return @"cloud.fog.fill";
    if ([t containsString:@"阴"]) return @"cloud.fill";
    if ([t containsString:@"云"]) return @"cloud.sun.fill";
    if ([t containsString:@"晴"]) return @"sun.max.fill";
    return @"cloud.fill";
}

- (NSString *)weekdayForOffset:(NSInteger)off {
    if (off == 0) return @"今天";
    if (off == 1) return @"明天";
    if (off == 2) return @"后天";
    NSArray *names = @[@"周日", @"周一", @"周二", @"周三", @"周四", @"周五", @"周六"];
    NSDate *d = [NSDate dateWithTimeIntervalSinceNow:off * 86400];
    NSInteger wd = [[NSCalendar currentCalendar] component:NSCalendarUnitWeekday fromDate:d];
    return names[(wd - 1 + 7) % 7];
}

- (NSString *)compass:(double)deg {
    NSArray *dirs = @[@"北风", @"东北风", @"东风", @"东南风", @"南风", @"西南风", @"西风", @"西北风"];
    return dirs[(NSInteger)round(deg / 45.0) % 8];
}

- (NSString *)dressTipForLow:(NSInteger)low condition:(NSString *)cond {
    NSMutableArray *p = [NSMutableArray array];
    if (low < 0) [p addObject:@"羽绒服配保暖内衣"];
    else if (low <= 4) [p addObject:@"厚羽绒服或棉服"];
    else if (low <= 11) [p addObject:@"厚外套加毛衣"];
    else if (low <= 19) [p addObject:@"长袖外搭薄外套"];
    else if (low <= 27) [p addObject:@"薄长袖或短袖"];
    else [p addObject:@"短袖短裤，注意防晒"];
    if ([cond containsString:@"雨"]) [p addObject:@"出门带伞"];
    if ([cond containsString:@"雪"]) [p addObject:@"路滑慢行"];
    return [p componentsJoinedByString:@"，"];
}

@end
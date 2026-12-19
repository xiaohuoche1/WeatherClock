#import "RainAlert.h"

static NSString *const kRLCity = @"WCRL_City";
static NSString *const kRLLat  = @"WCRL_Lat";
static NSString *const kRLLon  = @"WCRL_Lon";
static NSString *const kRLTime = @"WCRL_Time";

@implementation WCRainAlert

+ (NSURLSession *)wc_session {
    static NSURLSession *s = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 8.0;
        cfg.timeoutIntervalForResource = 12.0;
        cfg.HTTPShouldUsePipelining = YES;
        s = [NSURLSession sessionWithConfiguration:cfg];
    });
    return s;
}

+ (void)wc_get:(NSString *)urlString completion:(void (^)(id _Nullable json))completion {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) { completion(nil); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 8.0;
    [req setValue:@"WeatherClock/2.3.7" forHTTPHeaderField:@"User-Agent"];
    NSURLSessionDataTask *t = [[self wc_session] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            id json = nil;
            if (data.length) {
                json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            }
            completion(json);
        }];
    [t resume];
}

/// 从 "2026-12-04T07:12" 取 "07:12"
static NSString *wc_shortTime(id v) {
    if (![v isKindOfClass:[NSString class]]) return nil;
    NSString *s = (NSString *)v;
    if (s.length >= 5) return [s substringFromIndex:s.length - 5];
    return s.length ? s : nil;
}

+ (void)requestDailyInfoForCity:(NSString *)city
                     completion:(void (^)(NSInteger, NSString *_Nullable, NSString *_Nullable))completion {
    NSString *name = [city stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name.length == 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(-1, nil, nil); });
        return;
    }
    void (^done)(NSInteger, NSString *, NSString *) = ^(NSInteger m, NSString *rise, NSString *set) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(m, rise, set); });
    };

    // 坐标缓存 24 小时，避免每次呼出都做地理编码
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *cachedCity = [d stringForKey:kRLCity];
    double lat = [d doubleForKey:kRLLat];
    double lon = [d doubleForKey:kRLLon];
    NSTimeInterval ts = [d doubleForKey:kRLTime];
    BOOL cacheOK = [cachedCity isEqualToString:name] && lat != 0.0 && lon != 0.0
                   && ([[NSDate date] timeIntervalSince1970] - ts) < 86400.0;

    void (^fetchDaily)(double, double) = ^(double la, double lo) {
        NSString *u = [NSString stringWithFormat:
            @"https://api.open-meteo.com/v1/forecast?latitude=%.4f&longitude=%.4f"
            @"&minutely_15=precipitation&forecast_minutely_15=4"
            @"&daily=sunrise,sunset&forecast_days=1&timezone=Asia%%2FShanghai",
            la, lo];
        [self wc_get:u completion:^(id json) {
            if (![json isKindOfClass:[NSDictionary class]]) { done(-1, nil, nil); return; }

            NSInteger found = -1;
            NSDictionary *m15 = json[@"minutely_15"];
            NSArray *arr = [m15 isKindOfClass:[NSDictionary class]] ? m15[@"precipitation"] : nil;
            if ([arr isKindOfClass:[NSArray class]]) {
                for (NSInteger i = 0; i < (NSInteger)arr.count && i < 4; i++) {
                    id v = arr[i];
                    double mm = [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : 0.0;
                    if (mm > 0.05) { found = i * 15; break; }
                }
            }

            NSString *rise = nil, *set = nil;
            NSDictionary *daily = json[@"daily"];
            if ([daily isKindOfClass:[NSDictionary class]]) {
                NSArray *ra = daily[@"sunrise"];
                NSArray *sa = daily[@"sunset"];
                if ([ra isKindOfClass:[NSArray class]] && ra.count) rise = wc_shortTime(ra[0]);
                if ([sa isKindOfClass:[NSArray class]] && sa.count) set = wc_shortTime(sa[0]);
            }
            done(found, rise, set);
        }];
    };

    if (cacheOK) {
        fetchDaily(lat, lon);
        return;
    }

    // 依次尝试：原名 → 去行政区后缀 → 前两字，逐个查地理编码
    NSMutableArray<NSString *> *cands = [NSMutableArray array];
    void (^push)(NSString *) = ^(NSString *v) {
        if (v.length >= 2 && ![cands containsObject:v]) [cands addObject:v];
    };
    push(name);
    NSArray *suffixes = @[@"特别行政区", @"自治区", @"自治州", @"自治县", @"地区", @"新区", @"省", @"市", @"区", @"县", @"盟", @"旗"];
    for (NSString *suf in suffixes) {
        if ([name hasSuffix:suf] && name.length > suf.length) {
            push([name substringToIndex:name.length - suf.length]);
        }
    }
    if (name.length >= 4) push([name substringToIndex:2]);

    // 全部城市名都解析不出来时，用 IP 粗定位兜底（日出日落差几分钟，不影响体验）
    void (^ipFallback)(void) = ^{
        [self wc_get:@"http://ip-api.com/json/?fields=status,lat,lon&lang=zh-CN" completion:^(id json) {
            NSDictionary *d = [json isKindOfClass:[NSDictionary class]] ? json : nil;
            double la = [d[@"lat"] doubleValue];
            double lo = [d[@"lon"] doubleValue];
            if (![d[@"status"] isEqual:@"success"] || (la == 0.0 && lo == 0.0)) {
                done(-1, nil, nil);
                return;
            }
            fetchDaily(la, lo);
        }];
    };

    __block NSInteger idx = 0;
    __block __weak void (^weakNext)(void);
    void (^tryNext)(void);
    weakNext = tryNext = ^{
        if (idx >= (NSInteger)cands.count) { ipFallback(); return; }
        NSString *q = cands[idx];
        idx++;
        NSString *enc = [q stringByAddingPercentEncodingWithAllowedCharacters:
                         [NSCharacterSet URLQueryAllowedCharacterSet]];
        NSString *geo = [NSString stringWithFormat:
            @"https://geocoding-api.open-meteo.com/v1/search?name=%@&count=1&language=zh&format=json", enc];
        [self wc_get:geo completion:^(id json) {
            NSArray *results = [json isKindOfClass:[NSDictionary class]] ? json[@"results"] : nil;
            NSDictionary *first = ([results isKindOfClass:[NSArray class]] && results.count > 0) ? results[0] : nil;
            double la = [first[@"latitude"] doubleValue];
            double lo = [first[@"longitude"] doubleValue];
            if (![first isKindOfClass:[NSDictionary class]] || (la == 0.0 && lo == 0.0)) {
                void (^nxt)(void) = weakNext;
                if (nxt) nxt();
                return;
            }
            NSUserDefaults *dd = [NSUserDefaults standardUserDefaults];
            [dd setObject:name forKey:kRLCity];
            [dd setDouble:la forKey:kRLLat];
            [dd setDouble:lo forKey:kRLLon];
            [dd setDouble:[[NSDate date] timeIntervalSince1970] forKey:kRLTime];
            [dd synchronize];
            fetchDaily(la, lo);
        }];
    };
    tryNext();
}

@end
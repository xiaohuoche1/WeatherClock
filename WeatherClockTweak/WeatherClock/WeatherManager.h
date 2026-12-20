#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 「自动定位」模式的缓存键（不是真实城市名）
extern NSString *const kWCAutoCityKey;

/// 数据源
typedef NS_ENUM(NSInteger, WCWeatherSource) {
    WCWeatherSourceAuto = 0,   // 自动：Apple → CN(d1) → itboy → Open-Meteo
    WCWeatherSourceCN,         // 中国天气网 d1.weather.com.cn（HTTP+Referer）
    WCWeatherSourceItboy,      // t.weather.itboy.net（HTTP，TLS 已坏）
    WCWeatherSourceOpenMeteo,  // api.open-meteo.com（HTTPS，可批量、可体感、可 AQI）
    WCWeatherSourceWeatherKit, // weatherkit.apple.com（苹果系统天气同源，需 JWT）
};

/// 单日预报
@interface WCDayForecast : NSObject
@property (nonatomic, copy)   NSString *weekday;
@property (nonatomic, copy)   NSString *conditionText;
@property (nonatomic, copy)   NSString *iconName;
@property (nonatomic, assign) NSInteger lowC;
@property (nonatomic, assign) NSInteger highC;
/// 降水概率（0-100，拿不到为 -1）
@property (nonatomic, assign) NSInteger precipProb;
@end

/// 当前天气
@interface WCCurrentCondition : NSObject <NSCoding>
@property (nonatomic, copy)   NSString *locationName;
@property (nonatomic, copy)   NSString *cityCode;
@property (nonatomic, copy)   NSString *conditionText;
@property (nonatomic, assign) NSInteger tempC;
@property (nonatomic, assign) NSInteger feelsLikeC;
@property (nonatomic, assign) NSInteger lowC;
@property (nonatomic, assign) NSInteger highC;
@property (nonatomic, assign) NSInteger aqi;
@property (nonatomic, copy)   NSString *aqiLevel;
@property (nonatomic, copy)   NSString *windText;
@property (nonatomic, copy)   NSString *dressTip;
@property (nonatomic, copy)   NSString *sunrise;
@property (nonatomic, copy)   NSString *sunset;
@property (nonatomic, copy)   NSArray<WCDayForecast *> *forecasts;

/// 新增（不破坏旧代码，旧调用照旧）
@property (nonatomic, assign) NSInteger humidity;             // 相对湿度 %
@property (nonatomic, assign) NSInteger windLevel;             // 风力等级
@property (nonatomic, assign) NSInteger precipProb;            // 今日降水概率 0-100 / -1
@property (nonatomic, copy, nullable) NSString *sourceName;    // 实际生效的数据源名
@property (nonatomic, assign) BOOL stale;                       // YES = 这是旧数据，正在后台更新
@property (nonatomic, copy, nullable) NSString *errorText;      // 失败原因（给日志/自检用）
@property (nonatomic, assign) NSTimeInterval fetchedAt;         // 取数时间戳
@end

typedef void (^WCWeatherCompletion)(WCCurrentCondition * _Nullable condition, NSError * _Nullable error);

@interface WeatherManager : NSObject

+ (instancetype)shared;

/// 主城市
- (void)requestLocationAndWeather:(WCWeatherCompletion)completion;

/// 指定城市
- (void)requestWeatherForCity:(NSString *)city completion:(WCWeatherCompletion)completion;

/// 一次拿多个城市（Open-Meteo 可批量，轮播省流量）；字典 city -> condition
- (void)requestWeatherForCities:(NSArray<NSString *> *)cities
                     completion:(void (^)(NSDictionary<NSString *, WCCurrentCondition *> *result))completion;

/// 立即返回本地缓存/上次成功结果（用于卡片一呼出就先填字，不出现「获取中…」空窗）
- (nullable WCCurrentCondition *)cachedConditionForCity:(NSString *)city;

/// 丢弃缓存；传 nil 清全部
- (void)clearCacheForCity:(nullable NSString *)city;

@end

NS_ASSUME_NONNULL_END
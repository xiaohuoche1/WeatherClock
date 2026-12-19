#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 未来一小时降雨 + 今日日出日落（Open-Meteo 免费接口，不需要 key）
@interface WCRainAlert : NSObject

/// minutesUntilRain：0 = 正在下；>0 = 还有多少分钟开始下；-1 = 一小时内有雨的可能性很低 / 查询失败
/// sunrise / sunset：形如 "07:12"、"16:58"，取不到为 nil
+ (void)requestDailyInfoForCity:(NSString *)city
                     completion:(void (^)(NSInteger minutesUntilRain,
                                          NSString *_Nullable sunrise,
                                          NSString *_Nullable sunset))completion;

@end

NS_ASSUME_NONNULL_END
#import <Foundation/Foundation.h>
#import "WeatherManager.h"

NS_ASSUME_NONNULL_BEGIN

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
@interface WCWeatherKitClient : NSObject

+ (instancetype)shared;

/// 有可用令牌（系统天气令牌 或 自建密钥）→ YES
@property (nonatomic, readonly) BOOL canUse;

/// 诊断用：最近一次失败原因 / 当前令牌来源
@property (nonatomic, copy, readonly, nullable) NSString *lastError;
@property (nonatomic, copy, readonly, nullable) NSString *sysTokenSource;

/// 按坐标取天气；语言跟随系统（zh-Hans / zh-Hant / en）
- (void)requestForLatitude:(double)lat
                 longitude:(double)lon
                completion:(WCWeatherCompletion)completion;

@end

NS_ASSUME_NONNULL_END
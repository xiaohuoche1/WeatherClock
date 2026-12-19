#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 卡片内的天气氛围动效层：雨丝 / 飘雪 / 阳光扫光 / 云影 / 雷闪
/// 铺满整张卡片、放在文字之下，不接收触摸
@interface WCWeatherFXView : UIView

/// 按天气文字（含「雨」「雪」「晴」等）切换动效类型
- (void)setConditionText:(nullable NSString *)cond;

/// 开关：NO 时立即停止所有动画并清空图层
- (void)setActive:(BOOL)active;

/// 色调跟随卡片文字色，深色主题下粒子改白、浅色主题下改灰
- (void)setDarkMode:(BOOL)dark;

/// 呼吸/飘动是否已经在跑（用于避免重复添加动画）
- (BOOL)isRunning;

@end

NS_ASSUME_NONNULL_END
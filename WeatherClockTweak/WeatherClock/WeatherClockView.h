#import <UIKit/UIKit.h>
#import "WeatherManager.h"

NS_ASSUME_NONNULL_BEGIN

/// 弹出的天气时钟卡片视图
@interface WeatherClockView : UIView

/// 传入当前天气（可空，空则显示占位）
- (void)setCurrentCondition:(nullable WCCurrentCondition *)condition;
/// 按偏好设置刷新显隐与内容
- (void)refreshPreferences;
/// 灵动岛模式（YES 时卡片顶部三角居中、宽度由外部约束控制）
@property (nonatomic, assign) BOOL islandMode;

/// 开始/停止秒级时钟定时器
- (void)startTicker;
- (void)stopTicker;

@end

NS_ASSUME_NONNULL_END
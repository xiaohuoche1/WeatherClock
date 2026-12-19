#import <UIKit/UIKit.h>

/// 卡片上的小胶囊指示器：亮度 / 音量（竖向填充 + 百分比 + 图标）
@interface WCMiniGauge : UIView

typedef NS_ENUM(NSInteger, WCMiniGaugeKind) {
    WCMiniGaugeKindBrightness = 0,
    WCMiniGaugeKindVolume = 1,
};

- (instancetype)initWithKind:(WCMiniGaugeKind)kind;
- (void)refresh;

@end
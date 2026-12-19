#import <Foundation/Foundation.h>

/// 通过 IOKit 读取电池温度与充电功率（不使用 UIDevice 私有 KVC）
@interface BatteryInfo : NSObject

+ (instancetype)shared;

/// 电池温度（摄氏度）；读不到返回 NAN
- (double)temperatureCelsius;

/// 充电功率（瓦）；未充电或读不到返回 NAN
- (double)chargingPowerW;

/// 电池循环次数；读不到返回 -1
- (NSInteger)cycleCount;

/// 充电电流（安培）；读不到返回 NAN
- (double)chargingCurrentA;

/// 估算充满剩余时间（分钟）；未充电、已充满或读不到功率时返回 -1
- (NSInteger)minutesToFull;

/// 当前电量百分比（0-100）；读不到返回 -1
- (NSInteger)batteryPercent;

/// 是否正在充电
- (BOOL)isCharging;

@end
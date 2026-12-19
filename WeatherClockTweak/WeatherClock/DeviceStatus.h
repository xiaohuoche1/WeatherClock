#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 设备状态小工具：低电量模式、个人热点、下一个闹钟、存储与内存
@interface WCDeviceStatus : NSObject

+ (BOOL)isLowPowerMode;
+ (BOOL)isPersonalHotspotActive;

/// 「闹钟 06:30」；没有启用的闹钟或读不到返回 nil
+ (nullable NSString *)nextAlarmText;

/// 「存储 42.3G」；读不到返回 nil
+ (nullable NSString *)storageText;

/// 「内存 1.2G」；读不到返回 nil
+ (nullable NSString *)memoryText;

@end

NS_ASSUME_NONNULL_END
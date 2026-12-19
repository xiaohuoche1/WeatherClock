#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 实时网速监控：读取 /proc/net/dev 字节差值，计算上行 / 下行速率
@interface SpeedMonitor : NSObject

/// 每秒回调一次，up = 上行字符串，down = 下行字符串
@property (nonatomic, copy, nullable) void (^onUpdate)(NSString *up, NSString *down);

- (void)start;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
#import "BatteryInfo.h"
#import <UIKit/UIKit.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#import <IOKit/IOKitLib.h>
#import <math.h>

@interface BatteryInfo ()
@property (nonatomic, copy) NSDictionary *lastSource;
/// 上一次读到的温度，用来消歧「0.1°C 还是 0.01°C」这类二义单位
@property (nonatomic, assign) double lastTemp;
@end

/// 把一个原始值按所有可能的单位换算成摄氏度，只保留物理上说得通的
static NSArray<NSNumber *> *wc_tempCandidates(NSNumber *raw) {
    if (![raw isKindOfClass:[NSNumber class]]) return @[];
    double r = raw.doubleValue;
    NSMutableArray<NSNumber *> *out = [NSMutableArray array];
    NSArray<NSNumber *> *vals = @[@(r / 10.0),          // 0.1°C
                                  @(r / 100.0),         // 0.01°C
                                  @(r / 10.0 - 273.15), // 0.1K
                                  @(r)];                // 已经是 °C
    for (NSNumber *n in vals) {
        double c = n.doubleValue;
        if (isnan(c)) continue;
        if (c > -35.0 && c < 65.0) [out addObject:n];
    }
    return out;
}

@implementation BatteryInfo

- (instancetype)init {
    self = [super init];
    if (self) _lastTemp = NAN;
    return self;
}

+ (instancetype)shared {
    static BatteryInfo *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

/// 路径一：IOPS 电源字典
- (NSDictionary *)iopsBattery {
    CFTypeRef blob = IOPSCopyPowerSourcesInfo();
    if (!blob) return nil;

    CFArrayRef list = IOPSCopyPowerSourcesList(blob);
    NSDictionary *battery = nil;

    if (list && CFArrayGetCount(list) > 0) {
        for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
            CFTypeRef ps = CFArrayGetValueAtIndex(list, i);
            CFDictionaryRef info = IOPSGetPowerSourceDescription(blob, ps);
            if (!info) continue;
            NSString *type = (__bridge NSString *)CFDictionaryGetValue(info, CFSTR("Type"));
            if ([type isEqualToString:@"Internal Battery"] || type == nil) {
                battery = (__bridge NSDictionary *)info;
                break;
            }
        }
    }

    if (list) CFRelease(list);
    CFRelease(blob);
    return battery;
}

/// 路径二：直接遍历 IOKit 电源服务注册表读取电池属性
- (NSDictionary *)ioServiceBattery {
    io_iterator_t iter = 0;
    CFMutableDictionaryRef match = IOServiceMatching("IOPMPowerSource");
    if (!match) return nil;

    NSDictionary *found = nil;
    if (IOServiceGetMatchingServices(0, match, &iter) == KERN_SUCCESS) {
        io_service_t svc;
        while ((svc = IOIteratorNext(iter)) != 0) {
            CFMutableDictionaryRef props = NULL;
            if (IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS && props) {
                NSDictionary *d = (__bridge NSDictionary *)props;
                if (d[@"Temperature"] != nil || d[@"Voltage"] != nil || d[@"Amperage"] != nil) {
                    found = d;
                    CFRelease(props);
                    IOObjectRelease(svc);
                    break;
                }
                CFRelease(props);
            }
            IOObjectRelease(svc);
        }
        IOObjectRelease(iter);
    }
    return found;
}

/// 合并两条路径：优先 IOPS，取不到再用 IOKit
- (NSDictionary *)currentBatterySource {
    @try {
        NSDictionary *src = [self iopsBattery];
        if (src && (src[@"Temperature"] != nil || src[@"Voltage"] != nil)) return src;
        return [self ioServiceBattery];
    } @catch (NSException *e) {
        return nil;
    }
}

/// 按候选键名顺序取第一个非空数值
- (NSNumber *)valueForKey:(NSDictionary *)src keys:(NSArray<NSString *> *)keys {
    for (NSString *k in keys) {
        NSNumber *n = src[k];
        if (n) return n;
    }
    return nil;
}

- (NSInteger)batteryPercent {
    @try {
        UIDevice *dev = [UIDevice currentDevice];
        dev.batteryMonitoringEnabled = YES;
        float lv = dev.batteryLevel;
        if (lv >= 0.0f && lv <= 1.0f) return (NSInteger)lround(lv * 100.0);
        NSDictionary *src = [self currentBatterySource];
        NSNumber *cur = src[@"Current Capacity"] ?: src[@"CurrentCapacity"];
        if (cur && cur.doubleValue > 0) {
            double v = cur.doubleValue;
            return (NSInteger)lround(v > 1.0 ? v : v * 100.0);
        }
    } @catch (NSException *e) { }
    return -1;
}

- (NSInteger)minutesToFull {
    @try {
        if (![self isCharging]) return -1;
        double p = [self chargingPowerW];
        if (isnan(p) || p <= 0.05) return -1;

        NSInteger pct = [self batteryPercent];
        if (pct < 0) return -1;
        if (pct >= 100) return 0;

        NSDictionary *src = [self currentBatterySource];
        NSNumber *cap = src[@"AppleRawMaxCapacity"] ?: src[@"NominalChargeCapacity"]
                        ?: src[@"DesignCapacity"] ?: src[@"BatteryCapacity"];
        double mah = cap ? cap.doubleValue : 4400.0;
        if (mah < 1000.0 || mah > 12000.0) mah = 4400.0;   // 过滤掉「百分比」型字段

        NSNumber *volt = [self valueForKey:src keys:@[@"Voltage", @"VoltageNow", @"BatteryVoltage"]];
        double v = volt ? volt.doubleValue / 1000.0 : 3.87;
        if (v < 2.5 || v > 5.5) v = 3.87;

        double needWh = (1.0 - pct / 100.0) * (mah / 1000.0) * v;
        double hours = needWh / (p * 0.85);      // 按 85% 充电效率折算
        double mins = hours * 60.0;
        if (mins < 1.0) return 0;
        if (mins > 300.0) return 300;
        return (NSInteger)lround(mins);
    } @catch (NSException *e) { }
    return -1;
}

- (double)chargingCurrentA {
    @try {
        NSDictionary *src = [self currentBatterySource];
        NSNumber *cur = [self valueForKey:src keys:@[@"Amperage", @"Current", @"AmperageNow", @"CurrentAmperage"]];
        if (!cur) return NAN;
        double a = fabs(cur.doubleValue) / 1000.0;   // mA -> A
        if (a <= 0.0 || a > 20.0) return NAN;
        return a;
    } @catch (NSException *e) { }
    return NAN;
}

- (NSInteger)cycleCount {
    @try {
        NSDictionary *src = [self currentBatterySource];
        NSNumber *c = src[@"CycleCount"] ?: src[@"Cycle Count"];
        if (!c) c = [self ioServiceBattery][@"CycleCount"];
        if (!c) return -1;
        return c.integerValue;
    } @catch (NSException *e) { }
    return -1;
}

- (double)temperatureCelsius {
    @try {
        NSDictionary *src = [self currentBatterySource];
        // 同一个原始值可能是 0.1°C、0.01°C 或 0.1K，直接按区间猜会出错
        // （如 raw=879：0.1°C 得 87.9 明显不合理，0.01°C 得 8.8 才对）
        NSArray<NSNumber *> *tc = wc_tempCandidates(src[@"Temperature"]);
        NSArray<NSNumber *> *vc = wc_tempCandidates(src[@"VirtualTemperature"]);

        // 两键同源，取「差值最小」的那组解释；差值大说明至少一边单位猜错了
        if (tc.count && vc.count) {
            double bestDiff = 1e9, bestV = NAN;
            for (NSNumber *a in tc) {
                for (NSNumber *b in vc) {
                    double d = fabs(a.doubleValue - b.doubleValue);
                    if (d < bestDiff) { bestDiff = d; bestV = b.doubleValue; }
                }
            }
            if (!isnan(bestV) && bestDiff < 4.0) {
                self.lastTemp = bestV;
                return bestV;
            }
        }

        NSArray<NSNumber *> *pick = vc.count ? vc : tc;
        if (pick.count == 0) return NAN;
        if (pick.count == 1) {
            self.lastTemp = pick.firstObject.doubleValue;
            return pick.firstObject.doubleValue;
        }
        // 单键多候选：温度一秒内不会跳 15 度，挑跟上次连续的
        if (self.lastTemp > -34.0 && self.lastTemp < 64.0) {
            double best = pick.firstObject.doubleValue, bestD = 1e9;
            for (NSNumber *n in pick) {
                double d = fabs(n.doubleValue - self.lastTemp);
                if (d < bestD) { bestD = d; best = n.doubleValue; }
            }
            if (bestD < 15.0) {
                self.lastTemp = best;
                return best;
            }
        }
        double v = pick.firstObject.doubleValue;
        self.lastTemp = v;
        return v;
    } @catch (NSException *e) { }
    return NAN;
}

/// 当前是否处于充电状态
- (BOOL)isCharging {
    @try {
        // 优先用系统 UIDevice 电池状态，比 IOKit 键名可靠
        UIDevice *dev = [UIDevice currentDevice];
        dev.batteryMonitoringEnabled = YES;
        UIDeviceBatteryState state = dev.batteryState;
        if (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull) return YES;
        if (state == UIDeviceBatteryStateUnplugged) return NO;

        // Unknown 时兜底读 IOKit 字典
        NSDictionary *src = [self currentBatterySource];
        if (!src) return NO;
        NSNumber *charging = src[@"IsCharging"] ?: src[@"ExternalChargeCapable"];
        if (charging) return charging.boolValue;
        NSNumber *amperage = [self valueForKey:src keys:@[@"Amperage", @"Current", @"AmperageNow", @"CurrentAmperage"]];
        if (amperage) return fabs(amperage.doubleValue) / 1000.0 > 0.05;
        return NO;
    } @catch (NSException *e) { }
    return NO;
}

- (double)chargingPowerW {
    @try {
        NSDictionary *src = [self currentBatterySource];
        if (!src) return NAN;
        // 未充电时不计算功率，避免自放电噪声显示成小功率
        if (![self isCharging]) return NAN;

        // 优先读取字典里直接给出的功率字段（单位 W）
        NSArray *powerKeys = @[@"Power", @"Wattage", @"ChargingPower", @"PowerW", @"ExternalChargePower"];
        for (NSString *k in powerKeys) {
            NSNumber *p = src[k];
            if (p) {
                double w = p.doubleValue;
                if (w > 0.01) return w;
            }
        }

        // 否则用电池端电压 × 电流估算（补全不同系统版本的候选键名）
        NSNumber *voltage = [self valueForKey:src keys:@[@"Voltage", @"VoltageNow", @"BatteryVoltage"]];
        NSNumber *amperage = [self valueForKey:src keys:@[@"Amperage", @"Current", @"AmperageNow", @"CurrentAmperage"]];
        if (voltage && amperage) {
            double v = voltage.doubleValue / 1000.0;
            double a = fabs(amperage.doubleValue) / 1000.0;
            if (v > 0 && a > 0.001) return v * a;
        }
    } @catch (NSException *e) { }
    return NAN;
}

@end
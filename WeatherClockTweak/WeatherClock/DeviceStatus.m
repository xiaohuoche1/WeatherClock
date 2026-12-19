#import "DeviceStatus.h"
#import <mach/mach.h>
#import <mach/mach_host.h>
#import <dlfcn.h>

@implementation WCDeviceStatus

+ (BOOL)isLowPowerMode {
    @try {
        return [NSProcessInfo processInfo].isLowPowerModeEnabled;
    } @catch (NSException *e) { }
    return NO;
}

+ (BOOL)isPersonalHotspotActive {
    @try {
        Class tele = NSClassFromString(@"SBTelephonyManager");
        id mgr = nil;
        SEL shared = NSSelectorFromString(@"sharedTelephonyManager");
        if (tele && [tele respondsToSelector:shared]) {
            mgr = ((id (*)(id, SEL))[tele methodForSelector:shared])(tele, shared);
        }
        NSArray *sels = @[@"isPersonalHotspotActive", @"isTetheringActive",
                          @"isHotspotActive", @"isInternetTetheringActive"];
        for (NSString *name in sels) {
            SEL s = NSSelectorFromString(name);
            if (mgr && [mgr respondsToSelector:s]) {
                BOOL b = ((BOOL (*)(id, SEL))[mgr methodForSelector:s])(mgr, s);
                if (b) return YES;
            }
        }
    } @catch (NSException *e) { }

    // 兜底：读 com.apple.MobileInternetSharing 的 State（1023 = 开启）
    // SCPreferences 在 iOS SDK 里被标 unavailable，这里用 dlsym 动态取
    @try {
        void *h = dlopen("/System/Library/Frameworks/SystemConfiguration.framework/SystemConfiguration", RTLD_LAZY);
        if (h) {
            typedef struct __SCPreferences *WCPrefsRef;
            typedef WCPrefsRef (*WCCreateFn)(CFAllocatorRef, CFStringRef, CFStringRef);
            typedef CFPropertyListRef (*WCGetFn)(WCPrefsRef, CFStringRef);
            WCCreateFn create = (WCCreateFn)dlsym(h, "SCPreferencesCreate");
            WCGetFn get = (WCGetFn)dlsym(h, "SCPreferencesGetValue");
            if (create && get) {
                WCPrefsRef prefs = create(NULL, CFSTR("WeatherClock"), CFSTR("com.apple.MobileInternetSharing"));
                if (prefs) {
                    BOOL on = NO;
                    CFPropertyListRef v = get(prefs, CFSTR("State"));
                    if (v && CFGetTypeID(v) == CFNumberGetTypeID()) {
                        int st = 0;
                        if (CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &st)) on = (st == 1023);
                    }
                    CFRelease(prefs);
                    if (on) return YES;
                }
            }
        }
    } @catch (NSException *e) { }
    return NO;
}

static BOOL wc_alarmIsOn(id a) {
    if ([a isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)a;
        id v = d[@"enabled"] ?: d[@"MTAlarmEnabled"] ?: d[@"Enabled"];
        if (!v) return YES;
        return [v boolValue];
    }
    @try {
        id v = nil;
        @try { v = [a valueForKey:@"enabled"]; } @catch (NSException *e) { v = nil; }
        if (v) return [v boolValue];
        SEL s = NSSelectorFromString(@"isEnabled");
        if ([a respondsToSelector:s]) {
            return ((BOOL (*)(id, SEL))[a methodForSelector:s])(a, s);
        }
    } @catch (NSException *e) { }
    return YES;
}

/// 返回闹钟的“当天第几分钟”，解析失败返回 -1
static NSInteger wc_alarmMinutes(id a) {
    NSInteger h = -1, m = -1;
    if ([a isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)a;
        for (NSString *k in @[@"hour", @"MTAlarmHour", @"Hour"]) {
            id v = d[k]; if (v) { h = [v integerValue]; break; }
        }
        for (NSString *k in @[@"minute", @"MTAlarmMinute", @"Minute"]) {
            id v = d[k]; if (v) { m = [v integerValue]; break; }
        }
    } else {
        @try {
            SEL sh = NSSelectorFromString(@"hour");
            SEL sm = NSSelectorFromString(@"minute");
            if ([a respondsToSelector:sh]) h = [[a valueForKey:@"hour"] integerValue];
            if ([a respondsToSelector:sm]) m = [[a valueForKey:@"minute"] integerValue];
        } @catch (NSException *e) { return -1; }
    }
    if (h < 0 || h > 23 || m < 0 || m > 59) return -1;
    return h * 60 + m;
}

static BOOL wc_dictLooksLikeAlarm(NSDictionary *d) {
    if (![d isKindOfClass:[NSDictionary class]]) return NO;
    BOOL hasH = d[@"hour"] != nil || d[@"MTAlarmHour"] != nil || d[@"Hour"] != nil;
    BOOL hasM = d[@"minute"] != nil || d[@"MTAlarmMinute"] != nil || d[@"Minute"] != nil;
    return hasH && hasM;
}

/// 递归扒任何 plist 结构，找出像闹钟的字典（不依赖具体键名与层级）
static void wc_scanForAlarms(id obj, NSMutableArray *out, NSInteger depth) {
    if (!obj || depth > 5) return;
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)obj;
        if (wc_dictLooksLikeAlarm(d)) [out addObject:d];
        for (id k in d) wc_scanForAlarms(d[k], out, depth + 1);
    } else if ([obj isKindOfClass:[NSArray class]]) {
        for (id v in (NSArray *)obj) wc_scanForAlarms(v, out, depth + 1);
    } else if ([obj isKindOfClass:[NSSet class]]) {
        for (id v in [(NSSet *)obj allObjects]) wc_scanForAlarms(v, out, depth + 1);
    } else if ([obj isKindOfClass:[NSData class]]) {
        NSData *data = (NSData *)obj;
        if (data.length > 4 && data.length < 400000) {
            id plist = [NSPropertyListSerialization propertyListWithData:data
                                                                options:NSPropertyListImmutable
                                                                 format:NULL error:NULL];
            if (plist) wc_scanForAlarms(plist, out, depth + 1);
        }
    }
}

/// 收集所有可能的闹钟对象；同时把探测过程写进 probe
static NSArray *wc_collectAlarms(NSMutableString *probe) {
    NSMutableArray *out = [NSMutableArray array];

    // 1) MobileTimer 私有类
    @try {
        dlopen("/System/Library/PrivateFrameworks/MobileTimer.framework/MobileTimer", RTLD_LAZY);
    } @catch (NSException *e) { }
    Class mgrClass = NSClassFromString(@"MTAlarmManager");
    [probe appendFormat:@"MT:%@;", mgrClass ? @"有" : @"无"];
    if (mgrClass) {
        id mgr = nil;
        @try { mgr = [[mgrClass alloc] init]; } @catch (NSException *e) { }
        for (NSString *name in @[@"alarmsIncludingSleepAlarms", @"alarms"]) {
            SEL sel = NSSelectorFromString(name);
            if (mgr && [mgr respondsToSelector:sel]) {
                @try {
                    id v = ((id (*)(id, SEL))[mgr methodForSelector:sel])(mgr, sel);
                    NSUInteger before = out.count;
                    wc_scanForAlarms(v, out, 0);
                    [probe appendFormat:@"%@:%lu;", name, (unsigned long)(out.count - before)];
                } @catch (NSException *e) {
                    [probe appendFormat:@"%@:异常;", name];
                }
            } else {
                [probe appendFormat:@"%@:无;", name];
            }
        }
    }

    // 2) 时钟偏好域：不猜键名，全部键扫一遍
    if (out.count == 0) {
        CFStringRef domain = CFSTR("com.apple.mobiletimer");
        CFArrayRef keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser,
                                                   kCFPreferencesAnyHost);
        [probe appendFormat:@"keys:%ld;", keys ? (long)CFArrayGetCount(keys) : -1L];
        if (keys) {
            for (CFIndex i = 0; i < CFArrayGetCount(keys); i++) {
                CFStringRef k = (CFStringRef)CFArrayGetValueAtIndex(keys, i);
                CFPropertyListRef v = CFPreferencesCopyAppValue(k, domain);
                if (v) {
                    if (out.count == 0) wc_scanForAlarms((__bridge id)v, out, 0);
                    CFRelease(v);
                }
            }
            CFRelease(keys);
        }
    }

    // 3) 磁盘 plist：已知路径 + MobileTimer 目录下所有 plist
    if (out.count == 0) {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithObjects:
            @"/var/mobile/Library/Preferences/com.apple.mobiletimer.plist", nil];
        NSArray *dirs = @[@"/var/mobile/Library/MobileTimer",
                          @"/var/mobile/Library/Preferences"];
        for (NSString *dir in dirs) {
            NSArray *files = [fm contentsOfDirectoryAtPath:dir error:nil];
            for (NSString *f in files) {
                if (![[f pathExtension] isEqualToString:@"plist"]) continue;
                if ([dir hasSuffix:@"Preferences"]) {
                    NSString *low = f.lowercaseString;
                    if (![low containsString:@"timer"] && ![low containsString:@"clock"]) continue;
                }
                [paths addObject:[dir stringByAppendingPathComponent:f]];
            }
        }
        for (NSString *path in paths) {
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
            if (!d) continue;
            [probe appendFormat:@"%@;", [path lastPathComponent]];
            wc_scanForAlarms(d, out, 0);
        }
    }

    // 明细：前 3 条的开关状态与时间，便于判断字段是否解析对了
    NSMutableString *detail = [NSMutableString string];
    NSInteger shown = 0;
    for (id a in out) {
        if (shown >= 3) break;
        shown++;
        NSInteger mins = wc_alarmMinutes(a);
        [detail appendFormat:@"#%ld(%@,%02ld:%02ld)",
         (long)shown, wc_alarmIsOn(a) ? @"on" : @"off",
         (long)(mins < 0 ? -1 : mins / 60), (long)(mins < 0 ? -1 : mins % 60)];
    }
    [probe appendFormat:@"%@命中:%lu", detail, (unsigned long)out.count];
    return out;
}

+ (nullable NSString *)nextAlarmText {
    NSMutableString *probe = [NSMutableString string];
    NSArray *alarms = @[];
    @try { alarms = wc_collectAlarms(probe) ?: @[]; } @catch (NSException *e) { alarms = @[]; }

    if (alarms.count == 0) return nil;

    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *nowC = [cal components:(NSCalendarUnitHour | NSCalendarUnitMinute)
                                      fromDate:[NSDate date]];
    NSInteger nowMin = nowC.hour * 60 + nowC.minute;

    // 只要有一条明确是开启的，就按开启的挑；全都读成关闭时退化为“取最近的一条”，
    // 避免字段名对不上导致整行消失
    BOOL anyOn = NO;
    for (id a in alarms) {
        if (wc_alarmIsOn(a)) { anyOn = YES; break; }
    }

    NSInteger bestDelta = -1, bestMinOfDay = -1;
    for (id a in alarms) {
        @try {
            if (anyOn && !wc_alarmIsOn(a)) continue;
            NSInteger mins = wc_alarmMinutes(a);
            if (mins < 0) continue;
            NSInteger delta = mins - nowMin;
            if (delta <= 0) delta += 1440;
            if (bestDelta < 0 || delta < bestDelta) {
                bestDelta = delta;
                bestMinOfDay = mins;
            }
        } @catch (NSException *e) { }
    }
    if (bestMinOfDay < 0) return nil;
    return [NSString stringWithFormat:@"闹钟 %02ld:%02ld",
            (long)(bestMinOfDay / 60), (long)(bestMinOfDay % 60)];
}

+ (nullable NSString *)storageText {
    @try {
        NSDictionary *attr = [[NSFileManager defaultManager] attributesOfFileSystemForPath:@"/var" error:nil];
        NSNumber *freeBytes = attr[NSFileSystemFreeSize];
        if (!freeBytes) return nil;
        double gb = freeBytes.doubleValue / 1024.0 / 1024.0 / 1024.0;
        if (gb >= 100.0) return [NSString stringWithFormat:@"存储 %.0fG", gb];
        return [NSString stringWithFormat:@"存储 %.1fG", gb];
    } @catch (NSException *e) {
        return nil;
    }
}

+ (nullable NSString *)memoryText {
    @try {
        vm_statistics64_data_t stat;
        mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
        kern_return_t kr = host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&stat, &count);
        if (kr != KERN_SUCCESS) return nil;
        double pageSize = (double)vm_page_size;
        double freeMB = (stat.free_count + stat.inactive_count) * pageSize / 1024.0 / 1024.0;
        if (freeMB >= 1024.0) return [NSString stringWithFormat:@"内存 %.1fG", freeMB / 1024.0];
        return [NSString stringWithFormat:@"内存 %.0fM", freeMB];
    } @catch (NSException *e) {
        return nil;
    }
}

@end
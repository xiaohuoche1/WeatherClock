#import "WeatherClockPrefs.h"

NSString *const kWCPreferenceSuite = @"com.jiboteng.weatherclock";
NSString *const kWCShowSeconds      = @"WCShowSeconds";
NSString *const kWCShowLunar       = @"WCShowLunar";
NSString *const kWCShowDivider     = @"WCShowDivider";
NSString *const kWCShowWeather      = @"WCShowWeather";
NSString *const kWCShowForecast     = @"WCShowForecast";
NSString *const kWCForecastDays     = @"WCForecastDays";
NSString *const kWCShowSpeed        = @"WCShowSpeed";
NSString *const kWCShowUptime       = @"WCShowUptime";
NSString *const kWCShowPower        = @"WCShowPower";
NSString *const kWCShowBattery      = @"WCShowBattery";
NSString *const kWCShowCycle      = @"WCShowCycle";

NSString *const kWCShowCurrent   = @"WCShowCurrent";
NSString *const kWCIislandLyrics = @"WCIslandLyrics";
NSString *const kWCLyricSwap = @"WCLyricSwap";
NSString *const kWCDynamicIsland = @"WCDynamicIsland";
NSString *const kWCIslandZoneW = @"WCIslandZoneW";
NSString *const kWCIslandZoneH = @"WCIslandZoneH";
NSString *const kWCIslandX       = @"WCIslandX";
NSString *const kWCIslandY       = @"WCIslandY";
NSString *const kWCIslandCardW   = @"WCIslandCardW";
NSString *const kWCShowHoliday      = @"WCShowHoliday";
NSString *const kWCHolidayCount    = @"WCHolidayCount";
NSString *const kWCShowCustomHoliday = @"WCShowCustomHoliday";
NSString *const kWCCustomHolidayName = @"WCCustomHolidayName";
NSString *const kWCCustomHolidayDate = @"WCCustomHolidayDate";
NSString *const kWCCityName         = @"WCCityName";
NSString *const kWCWeatherCity      = @"WCWeatherCity";
NSString *const kWCCustomColor      = @"WCCustomColor";
NSString *const kWCCardBgColor      = @"WCCardBgColor";
NSString *const kWCCardBgAlpha      = @"WCCardBgAlpha";
NSString *const kWCCardTextColor    = @"WCCardTextColor";
NSString *const kWCEnabled          = @"WCEnabled";
NSString *const kWCGestureMode      = @"WCGestureMode";
NSString *const kWCBorderEffect     = @"WCBorderEffect";
NSString *const kWCBorderColor      = @"WCBorderColor";
NSString *const kWCBorderStyle     = @"WCBorderStyle";
NSString *const kWCBorderColorMode  = @"WCBorderColorMode";
NSString *const kWCTapOutsideDismiss = @"WCTapOutsideDismiss";
NSString *const kWCTapCardDismiss   = @"WCTapCardDismiss";
NSString *const kWCShowUpdateTime   = @"WCShowUpdateTime";
NSString *const kWCShowCustomHoliday2 = @"WCShowCustomHoliday2";
NSString *const kWCCustomHolidayName2 = @"WCCustomHolidayName2";
NSString *const kWCCustomHolidayDate2 = @"WCCustomHolidayDate2";

NSString *const kWCLongPressSettings = @"WCLongPressSettings";

NSString *const kWCZonePreview     = @"WCZonePreview";
NSString *const kWCZoneX           = @"WCZoneX";
NSString *const kWCZoneY           = @"WCZoneY";
NSString *const kWCZoneW           = @"WCZoneW";
NSString *const kWCZoneH           = @"WCZoneH";

NSString *const kWCThemePreset      = @"WCThemePreset";
NSString *const kWCScale            = @"WCScale";
NSString *const kWCRowOrder         = @"WCRowOrder";
NSString *const kWCRowOrderCustom   = @"WCRowOrderCustom";
NSString *const kWCTimeFont          = @"WCTimeFont";
NSString *const kWCUse12Hour         = @"WCUse12Hour";
NSString *const kWCShowAQI           = @"WCShowAQI";
NSString *const kWCContentAlign      = @"WCContentAlign";
NSString *const kWCTextScale         = @"WCTextScale";
NSString *const kWCScheduleEnable    = @"WCScheduleEnable";
NSString *const kWCScheduleStart     = @"WCScheduleStart";
NSString *const kWCScheduleEnd       = @"WCScheduleEnd";
NSString *const kWCLockCard          = @"WCLockCard";
NSString *const kWCLockCardY         = @"WCLockCardY";
NSString *const kWCLockCardW         = @"WCLockCardW";
NSString *const kWCLockCardAspect    = @"WCLockCardAspect";
NSString *const kWCWeatherFX         = @"WCWeatherFX";
NSString *const kWCTimeTheme         = @"WCTimeTheme";
NSString *const kWCTimeThemeStrength = @"WCTimeThemeStrength";
NSString *const kWCChargeChart       = @"WCChargeChart";
NSString *const kWCShowAnim          = @"WCShowAnim";
NSString *const kWCChargeBreath      = @"WCChargeBreath";
NSString *const kWCWeatherRotateSec  = @"WCWeatherRotateSec";
NSString *const kWCWeatherRotateReverse = @"WCWeatherRotateReverse";
NSString *const kWCCityList          = @"WCCityList";
NSString *const kWCCardX            = @"WCCardX";
NSString *const kWCCompactMode      = @"WCCompactMode";
NSString *const kWCShowChargeETA    = @"WCShowChargeETA";
NSString *const kWCShowRainAlert    = @"WCShowRainAlert";
NSString *const kWCShowSolarTerm    = @"WCShowSolarTerm";
NSString *const kWCShowSunTime      = @"WCShowSunTime";
NSString *const kWCShowStatusLine   = @"WCShowStatusLine";
NSString *const kWCShowAlarm        = @"WCShowAlarm";
NSString *const kWCShowPowerState   = @"WCShowPowerState";
NSString *const kWCShowResource     = @"WCShowResource";
NSString *const kWCWeatherCity2     = @"WCWeatherCity2";
NSString *const kWCWeatherRotate    = @"WCWeatherRotate";
NSString *const kWCAutoDismiss      = @"WCAutoDismiss";
NSString *const kWCGlassEffect      = @"WCGlassEffect";
NSString *const kWCGlassShine       = @"WCGlassShine";
NSString *const kWCShowDevice      = @"WCShowDevice";
NSString *const kWCDeviceModel     = @"WCDeviceModel";
NSString *const kWCDeviceiOS       = @"WCDeviceiOS";

@implementation WCPPrefs

+ (NSUserDefaults *)defaults {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCPreferenceSuite];
    // 设置在 Preferences 进程写入，注入 SpringBoard 的本进程需先与磁盘对齐，避免读到内存里的旧值
    [d synchronize];
    return d;
}

+ (BOOL)boolForKey:(NSString *)key default:(BOOL)def {
    NSNumber *n = [[self defaults] objectForKey:key];
    return n ? n.boolValue : def;
}

+ (NSInteger)integerForKey:(NSString *)key default:(NSInteger)def {
    NSNumber *n = [[self defaults] objectForKey:key];
    return n ? n.integerValue : def;
}

+ (NSString *)stringForKey:(NSString *)key default:(NSString *)def {
    NSString *s = [[self defaults] stringForKey:key];
    return s.length ? s : def;
}

+ (void)setBool:(BOOL)value forKey:(NSString *)key {
    [[self defaults] setBool:value forKey:key];
}

+ (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    [[self defaults] setInteger:value forKey:key];
}

+ (void)setString:(NSString *)value forKey:(NSString *)key {
    [[self defaults] setObject:value ?: @"" forKey:key];
}

+ (CGFloat)doubleForKey:(NSString *)key default:(CGFloat)def {
    NSNumber *n = [[self defaults] objectForKey:key];
    if (!n) return def;
    if ([n isKindOfClass:[NSNumber class]]) return n.doubleValue;
    if ([n isKindOfClass:[NSString class]]) return [(NSString *)n doubleValue];
    return def;
}

@end
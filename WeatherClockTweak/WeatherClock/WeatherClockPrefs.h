#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 偏好设置 suite 名（与设置 bundle 读取同一套 NSUserDefaults）
extern NSString *const kWCPreferenceSuite;

/// 开关：实时秒级时钟（YES 显示 HH:mm:ss，NO 显示 HH:mm）
extern NSString *const kWCShowSeconds;
/// 开关：卡片公历日期下方显示农历年月日
extern NSString *const kWCShowLunar;
/// 开关：卡片各行之间显示分隔横线
extern NSString *const kWCShowDivider;
/// 开关：定位天气（当前温度 / 高低温 / AQI / 定位）
extern NSString *const kWCShowWeather;
/// 开关：天气预报区域
extern NSString *const kWCShowForecast;
/// 预报天数：@1 或 @3
extern NSString *const kWCForecastDays;
/// 开关：底部实时网速（上行 / 下行）
extern NSString *const kWCShowSpeed;
/// 开关：开机时长（本次开机以来运行时间）
extern NSString *const kWCShowUptime;
/// 开关：充电功率
extern NSString *const kWCShowPower;
/// 开关：电池温度
extern NSString *const kWCShowBattery;
/// 开关：电池循环次数
extern NSString *const kWCShowCycle;
/// 开关：充电电流
extern NSString *const kWCShowCurrent;
/// 开关：卡片显示当前播放（专辑图/歌名/歌词扫光/节奏），无播放时整行隐藏
extern NSString *const kWCIislandLyrics;
/// YES 时歌名/歌词上下强制对调（自动判断反了时手动纠偏）
extern NSString *const kWCLyricSwap;
/// 开关：灵动岛模式（从灵动岛弹出卡片，关闭则仍用状态栏热区）
extern NSString *const kWCDynamicIsland;
/// 灵动岛模式：岛体触发红区宽度（pt）
extern NSString *const kWCIslandZoneW;
/// 灵动岛模式：岛体触发红区高度（pt）
extern NSString *const kWCIslandZoneH;
/// 灵动岛模式：卡片水平偏移（pt，正数向右）
extern NSString *const kWCIslandX;
/// 灵动岛模式：卡片垂直偏移（pt，正数向下）
extern NSString *const kWCIslandY;
/// 灵动岛模式：卡片宽度（pt）
extern NSString *const kWCIslandCardW;
/// 开关：节假日倒计时（未来若干法定节日及剩余天数）
extern NSString *const kWCShowHoliday;
/// 倒计时显示的节日个数（1 / 2 / 3）
extern NSString *const kWCHolidayCount;
/// 开关：自定义节日/纪念日倒计时
extern NSString *const kWCShowCustomHoliday;
/// 自定义节日名称（如 生日、纪念日）
extern NSString *const kWCCustomHolidayName;
/// 自定义节日日期（YYYY-MM-DD）
extern NSString *const kWCCustomHolidayDate;
/// 城市名（手动填写，作为定位显示）
extern NSString *const kWCCityName;
/// 天气城市名（用于查询天气，与上方个性名称独立）
extern NSString *const kWCWeatherCity;
/// 自定义配色开关
extern NSString *const kWCCustomColor;
/// 卡片背景色（hex 字符串，如 #F6F6F7）
extern NSString *const kWCCardBgColor;
/// 卡片背景透明度（0-100，百分比）
extern NSString *const kWCCardBgAlpha;
/// 字体颜色（hex 字符串，如 #1A1A1A）
extern NSString *const kWCCardTextColor;
/// 总开关：关闭后插件不拦截状态栏触摸、不呼出卡片
extern NSString *const kWCEnabled;
/// 呼出方式：single=单击 / double=双击 / long=长按
extern NSString *const kWCGestureMode;
/// 开关：卡片边框跑马灯特效
extern NSString *const kWCBorderEffect;
/// 边框颜色（hex 字符串，留空跟随字体颜色）
extern NSString *const kWCBorderColor;
/// 边框样式：flash=常亮实线 / marquee=跑马灯转圈
extern NSString *const kWCBorderStyle;
/// 边框颜色模式：rainbow=七彩色 / custom=自定义颜色
extern NSString *const kWCBorderColorMode;
/// 开关：点击卡片外的空白区域自动关闭卡片
extern NSString *const kWCTapOutsideDismiss;
extern NSString *const kWCTapCardDismiss;
extern NSString *const kWCShowUpdateTime;
extern NSString *const kWCShowCustomHoliday2;
extern NSString *const kWCCustomHolidayName2;
extern NSString *const kWCCustomHolidayDate2;
/// 开关：长按卡片直接打开设置页
extern NSString *const kWCLongPressSettings;

/// 触发热区：预览开关（红色显示）
extern NSString *const kWCZonePreview;
/// 触发热区：左距 x（pt）
extern NSString *const kWCZoneX;
/// 触发热区：上距 y（pt）
extern NSString *const kWCZoneY;
/// 触发热区：宽度（pt）
extern NSString *const kWCZoneW;
/// 触发热区：高度（pt）
extern NSString *const kWCZoneH;

/// 主题预设：default=跟随系统 / white=白卡 / gray=深灰 / morandi=莫兰迪 / black=纯黑 / beige=米黄
extern NSString *const kWCThemePreset;
/// 行顺序：default=默认 / time=时间优先 / info=信息优先 / custom=自定义（拖动排序）
extern NSString *const kWCRowOrder;
/// 自定义行顺序：行 key 数组（city/date/lunar/clock/holiday/ch1/ch2/speed/info/cycle/eta/bottom/status/resource/device/weather/music）
extern NSString *const kWCRowOrderCustom;
/// 时间字体：bold=系统粗体 / rounded=SF Rounded / mono=等宽数字
extern NSString *const kWCTimeFont;
extern NSString *const kWCUse12Hour;
extern NSString *const kWCShowAQI;
extern NSString *const kWCContentAlign;
extern NSString *const kWCTextScale;
extern NSString *const kWCScheduleEnable;
extern NSString *const kWCScheduleStart;
extern NSString *const kWCScheduleEnd;
extern NSString *const kWCLockCard;
extern NSString *const kWCLockCardY;
extern NSString *const kWCLockCardW;
extern NSString *const kWCLockCardAspect;
extern NSString *const kWCWeatherFX;
extern NSString *const kWCTimeTheme;
extern NSString *const kWCTimeThemeStrength;
extern NSString *const kWCChargeChart;
/// 呼出动画：slide=自上滑下 / fade=淡入 / zoom=放大 / none=无
extern NSString *const kWCShowAnim;
/// 开关：充电时卡片顶部呼吸渐变条
extern NSString *const kWCChargeBreath;
/// 多城市轮播间隔（秒，5-120）
extern NSString *const kWCWeatherRotateSec;
/// 多城市轮播方向：YES 倒序（从列表末尾往前走）
extern NSString *const kWCWeatherRotateReverse;
/// 多城市列表：@[@{@"n":城市名, @"on":@(是否参与轮播)}]
extern NSString *const kWCCityList;
/// 卡片大小（百分比 80-150，默认 100）：缩放卡片真实布局宽度，不是 transform
extern NSString *const kWCScale;
/// 时间呼出卡片的左右位置（pt 偏移，-80~120，默认 0）
extern NSString *const kWCCardX;
/// 开关：简约模式（只留时间、天气当前、音乐条）
extern NSString *const kWCCompactMode;
/// 开关：充电剩余时间（充电时显示约多少分钟充满）
extern NSString *const kWCShowChargeETA;
/// 开关：未来一小时降雨提醒
extern NSString *const kWCShowRainAlert;
/// 开关：农历行后显示节气
extern NSString *const kWCShowSolarTerm;
/// 开关：天气区显示今日日出日落
extern NSString *const kWCShowSunTime;
/// 开关：底部状态行（闹钟 / 低电量 / 热点）
extern NSString *const kWCShowStatusLine;
/// 开关：状态行里显示下一个闹钟
extern NSString *const kWCShowAlarm;
/// 开关：状态行里显示低电量模式 / 个人热点
extern NSString *const kWCShowPowerState;
/// 开关：底部显示存储与内存剩余
extern NSString *const kWCShowResource;
/// 第二天气城市（轮播用）
extern NSString *const kWCWeatherCity2;
/// 开关：多城市轮播（主城市 ↔ 第二城市，20 秒切换）
extern NSString *const kWCWeatherRotate;
/// 卡片自动收起时间（秒，0 = 不自动收起）
extern NSString *const kWCAutoDismiss;
/// 开关：毛玻璃质感背景（关闭则回退纯色实底）
extern NSString *const kWCGlassEffect;
/// 开关：液态流光（卡片表面缓慢扫过的高光）
extern NSString *const kWCGlassShine;

/// 开关：卡片最底部显示「机型 · iOS 版本」
extern NSString *const kWCShowDevice;
/// 手填机型名称（留空自动读取硬件型号，如 iPhone14,3）
extern NSString *const kWCDeviceModel;
/// 手填 iOS 版本（留空自动读取系统版本，如 16.5）
extern NSString *const kWCDeviceiOS;

@interface WCPPrefs : NSObject

+ (NSUserDefaults *)defaults;
+ (BOOL)boolForKey:(NSString *)key default:(BOOL)def;
+ (NSInteger)integerForKey:(NSString *)key default:(NSInteger)def;
+ (NSString *)stringForKey:(NSString *)key default:(NSString *)def;
+ (void)setBool:(BOOL)value forKey:(NSString *)key;
+ (void)setInteger:(NSInteger)value forKey:(NSString *)key;
+ (void)setString:(NSString *)value forKey:(NSString *)key;
+ (CGFloat)doubleForKey:(NSString *)key default:(CGFloat)def;

@end

NS_ASSUME_NONNULL_END
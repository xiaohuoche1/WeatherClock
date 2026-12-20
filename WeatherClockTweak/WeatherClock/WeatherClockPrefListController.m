#import "WeatherClockPrefListController.h"
#import <CoreFoundation/CoreFoundation.h>

/// SpringBoard 那边的 dylib 监听这个名字，收到就重新读偏好并重绘卡片
static NSString *const kWCReloadNotify = @"com.jiboteng.weatherclock.reload";

static void WCPostReloadNotify(void) {
    CFNotificationCenterRef c = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kWCReloadNotify, NULL, NULL, true);
}
#import <spawn.h>

/// 与主 dylib 同一套偏好 suite（不引用主 dylib 里的 WCPPrefs 类，避免 bundle 载入时符号缺失）
static NSString *const kWCSuiteName = @"com.jiboteng.weatherclock";

/// 本次进程内是否已经检查过「热区说明」，避免每次回到页面都弹
static BOOL sZoneTipCheckedThisRun = NO;
/// 2.4.0 更新说明弹窗：每次进设置页只判定一次
static BOOL sUpdateTipCheckedThisRun = NO;
static NSString *const kWCCityKey   = @"WCCityName";
static NSString *const kWCWeatherCityKey = @"WCWeatherCity";
static NSString *const kWCCardBgKey = @"WCCardBgColor";
static NSString *const kWCCardTextKey = @"WCCardTextColor";
static NSString *const kWCBorderColorKey = @"WCBorderColor";
static NSString *const kWCCustomHolidayNameKey = @"WCCustomHolidayName";
static NSString *const kWCCustomHolidayDateKey = @"WCCustomHolidayDate";

@interface WeatherClockPrefListController (WCTips)
- (void)showUpdateTip;
- (void)markUpdateTipShown;
- (void)showUpdateTipAgain;
@end

@implementation WeatherClockPrefListController

/// 每个格子改完立刻通知 SpringBoard 重读，滑块/开关不用退出去才生效
- (void)setPreferenceValue:(id)value specifier:(id)specifier {
    @try {
        [super setPreferenceValue:value specifier:specifier];
    } @catch (NSException *e) { }
    WCPostReloadNotify();
}

/// PSButtonCell 点击分发（部分系统版本不会自动调 action，这里手动兜住）
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    id spec = nil;
    @try { spec = [self specifierAtIndexPath:indexPath]; } @catch (NSException *e) { }
    NSString *action = [spec propertyForKey:@"action"];
    if ([action isKindOfClass:[NSString class]] && action.length) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        SEL sel = NSSelectorFromString(action);
        if ([self respondsToSelector:sel]) {
            [self performSelector:sel];
        }
        return;
    }
    [super tableView:tableView didSelectRowAtIndexPath:indexPath];
}

- (id)specifiers {
    if (_specifiers == nil) {
        _specifiers = (NSMutableArray *)[[self loadSpecifiersFromPlistName:@"Root" target:self] retain];
    }
    return _specifiers;
}

/// 城市名称：读取（PSEditTextCell 自动调用）
- (NSString *)WCCityName {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:kWCCityKey];
    return s.length ? s : @"";
}

/// 城市名称：写入（PSEditTextCell 自动调用）
- (void)setWCCityName:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:kWCCityKey];
}

/// 天气城市：读取
- (NSString *)WCWeatherCity {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:kWCWeatherCityKey];
    return s.length ? s : @"";
}

/// 天气城市：写入
- (void)setWCWeatherCity:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:kWCWeatherCityKey];
}

/// 卡片背景色：读取
- (NSString *)WCCardBgColor {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:kWCCardBgKey];
    return s.length ? s : @"";
}

/// 卡片背景色：写入
- (void)setWCCardBgColor:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:kWCCardBgKey];
}

/// 字体颜色：读取
- (NSString *)WCCardTextColor {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:kWCCardTextKey];
    return s.length ? s : @"";
}

/// 字体颜色：写入
- (void)setWCCardTextColor:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:kWCCardTextKey];
}

/// 边框颜色：读取
- (NSString *)WCBorderColor {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:kWCBorderColorKey];
    return s.length ? s : @"";
}

/// 边框颜色：写入
- (void)setWCBorderColor:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:kWCBorderColorKey];
}

/// 自定义节日名称：读取
- (NSString *)WCCustomHolidayName {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:kWCCustomHolidayNameKey];
    return s.length ? s : @"";
}

/// 自定义节日名称：写入
- (void)setWCCustomHolidayName:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:kWCCustomHolidayNameKey];
}

/// 自定义节日日期：读取
- (NSString *)WCCustomHolidayDate {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:kWCCustomHolidayDateKey];
    return s.length ? s : @"";
}

/// 自定义节日日期：写入
- (void)setWCCustomHolidayDate:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:kWCCustomHolidayDateKey];
}

/// 自定义节日 2：名称读写
- (NSString *)WCCustomHolidayName2 {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:@"WCCustomHolidayName2"];
    return s.length ? s : @"";
}

- (void)setWCCustomHolidayName2:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:@"WCCustomHolidayName2"];
}

/// 自定义节日 2：日期读写
- (NSString *)WCCustomHolidayDate2 {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *s = [d stringForKey:@"WCCustomHolidayDate2"];
    return s.length ? s : @"";
}

- (void)setWCCustomHolidayDate2:(NSString *)value {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:value ?: @"" forKey:@"WCCustomHolidayDate2"];
}

#pragma mark - 美化：顶部横幅

/// 版本号取自 bundle 的 Info.plist，避免写死后忘记改
static NSString *WCBundleVersion(void) {
    NSString *v = [[[NSBundle bundleForClass:NSClassFromString(@"WeatherClockPrefListController")] infoDictionary] objectForKey:@"CFBundleShortVersionString"];
    return v.length ? [NSString stringWithFormat:@"v%@", v] : @"";
}

/// 圆角渐变胶囊：白字 + 图标 + 版本角标
- (void)installHeaderBanner {
    UITableView *tv = self.table;
    if (!tv) return;
    CGFloat w = CGRectGetWidth(tv.bounds);
    if (w <= 0) w = CGRectGetWidth([UIScreen mainScreen].bounds);
    if (w <= 0) return;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 158.0)];
    header.backgroundColor = [UIColor clearColor];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 12.0, w - 32.0, 132.0)];
    card.tag = 7101;
    card.layer.cornerRadius = 18.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:card];

    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = card.bounds;
    g.colors = @[(id)[UIColor colorWithRed:0.18 green:0.45 blue:0.98 alpha:1.0].CGColor,
                 (id)[UIColor colorWithRed:0.55 green:0.26 blue:0.95 alpha:1.0].CGColor];
    g.startPoint = CGPointMake(0.0, 0.0);
    g.endPoint = CGPointMake(1.0, 1.0);
    [card.layer insertSublayer:g atIndex:0];

    // 左侧图标：白底半透明圆角块 + 「时」字
    UIView *iconBox = [[UIView alloc] initWithFrame:CGRectMake(18.0, 26.0, 52.0, 52.0)];
    iconBox.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
    iconBox.layer.cornerRadius = 14.0;
    iconBox.layer.cornerCurve = kCACornerCurveContinuous;
    iconBox.layer.borderWidth = 1.0;
    iconBox.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    [card addSubview:iconBox];

    UILabel *glyph = [[UILabel alloc] initWithFrame:iconBox.bounds];
    glyph.text = @"时";
    glyph.font = [UIFont boldSystemFontOfSize:26.0];
    glyph.textColor = [UIColor whiteColor];
    glyph.textAlignment = NSTextAlignmentCenter;
    [iconBox addSubview:glyph];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(CGRectGetMaxX(iconBox.frame) + 14.0, 24.0, 0, 0)];
    title.text = @"时间卡片";
    title.font = [UIFont boldSystemFontOfSize:20.0];
    title.textColor = [UIColor whiteColor];
    [title sizeToFit];
    [card addSubview:title];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(title.frame.origin.x, CGRectGetMaxY(title.frame) + 4.0, 0, 0)];
    sub.text = @"点状态栏时间呼出 · 作者 季伯腾";
    sub.font = [UIFont systemFontOfSize:12.0];
    sub.textColor = [UIColor colorWithWhite:1.0 alpha:0.86];
    [sub sizeToFit];
    [card addSubview:sub];

    // 状态胶囊：城市 + 开关状态（进页面时刷新一次，改完城市回来也能看到最新值）
    UILabel *cityChip = [[UILabel alloc] initWithFrame:CGRectMake(CGRectGetMinX(sub.frame), 84.0, 0, 24.0)];
    cityChip.tag = 7201;
    cityChip.font = [UIFont systemFontOfSize:12.0];
    cityChip.textColor = [UIColor whiteColor];
    cityChip.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
    cityChip.layer.cornerRadius = 12.0;
    cityChip.layer.cornerCurve = kCACornerCurveContinuous;
    cityChip.layer.masksToBounds = YES;
    [card addSubview:cityChip];

    UILabel *stateChip = [[UILabel alloc] initWithFrame:CGRectMake(0, 84.0, 0, 24.0)];
    stateChip.tag = 7202;
    stateChip.font = [UIFont systemFontOfSize:12.0];
    stateChip.textColor = [UIColor whiteColor];
    stateChip.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
    stateChip.layer.cornerRadius = 12.0;
    stateChip.layer.cornerCurve = kCACornerCurveContinuous;
    stateChip.layer.masksToBounds = YES;
    [card addSubview:stateChip];

    // 版本角标：右上角小胶囊
    NSString *ver = WCBundleVersion();
    if (ver.length) {
        UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake(0, 20.0, 0, 22.0)];
        badge.text = ver;
        badge.font = [UIFont boldSystemFontOfSize:11.0];
        badge.textColor = [UIColor whiteColor];
        badge.textAlignment = NSTextAlignmentCenter;
        badge.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.22];
        badge.layer.cornerRadius = 11.0;
        badge.layer.cornerCurve = kCACornerCurveContinuous;
        badge.layer.masksToBounds = YES;
        [badge sizeToFit];
        CGRect bf = badge.frame;
        bf.size.width += 18.0;
        bf.size.height = 22.0;
        bf.origin.x = CGRectGetWidth(card.bounds) - bf.size.width - 16.0;
        bf.origin.y = 20.0;
        badge.frame = bf;
        badge.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [card addSubview:badge];
        sub.frame = CGRectMake(sub.frame.origin.x, sub.frame.origin.y,
                               MIN(CGRectGetWidth(card.bounds) - CGRectGetMinX(sub.frame) - 16.0, sub.frame.size.width),
                               sub.frame.size.height);
    }

    tv.tableHeaderView = header;
    [self refreshStatusChips];
}

/// 刷新横幅上的「城市」「开关状态」两个胶囊
- (void)refreshStatusChips {
    UIView *card = [self.table.tableHeaderView viewWithTag:7101];
    if (!card) return;
    UILabel *cityChip = (UILabel *)[card viewWithTag:7201];
    UILabel *stateChip = (UILabel *)[card viewWithTag:7202];
    if (!cityChip || !stateChip) return;

    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *city = [[d stringForKey:kWCWeatherCityKey] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    cityChip.text = city.length ? [NSString stringWithFormat:@"  📍 %@  ", city] : @"  📍 未设置城市  ";
    id enabled = [d objectForKey:@"WCEnabled"];
    BOOL on = enabled ? [d boolForKey:@"WCEnabled"] : YES;
    stateChip.text = on ? @"  ● 已开启  " : @"  ● 已关闭  ";
    stateChip.backgroundColor = on ? [UIColor colorWithWhite:1.0 alpha:0.20]
                                   : [UIColor colorWithRed:1.0 green:0.35 blue:0.35 alpha:0.45];

    [cityChip sizeToFit];
    CGRect cf = cityChip.frame;
    cf.size.height = 24.0;
    cf.size.width += 14.0;
    cityChip.frame = cf;
    CGRect cframe = cityChip.frame;
    cframe.origin.y = 84.0;
    cityChip.frame = cframe;

    [stateChip sizeToFit];
    CGRect sf = stateChip.frame;
    sf.size.height = 24.0;
    sf.size.width += 14.0;
    sf.origin.x = CGRectGetMaxX(cityChip.frame) + 8.0;
    sf.origin.y = 84.0;
    stateChip.frame = sf;
}

/// 视口变化（尤其横竖屏/分屏）时重排横幅
- (void)layoutHeaderBanner {
    UIView *header = self.table.tableHeaderView;
    if (!header || header.tag == 9999) return;
    UIView *card = [header viewWithTag:7101];
    if (!card) return;
    CGFloat w = CGRectGetWidth(self.table.bounds);
    if (w <= 0) return;
    header.frame = CGRectMake(0, 0, w, 158.0);
    card.frame = CGRectMake(16.0, 12.0, w - 32.0, 132.0);
    CALayer *first = card.layer.sublayers.count ? card.layer.sublayers[0] : nil;
    if ([first isKindOfClass:[CAGradientLayer class]]) first.frame = card.bounds;
    [card setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!self.table.tableHeaderView) [self installHeaderBanner];
    [self layoutHeaderBanner];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self wc_migrateNumericPrefs];
    [self installHeaderBanner];
}

/// 旧版把触发区、灵动岛位置值存成字符串（文本输入框），改成滑块后统一转成数字。
/// 不转的话滑块读不到数字会停在最左端，看着像 0。
- (void)wc_migrateNumericPrefs {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSArray *keys = @[@"WCZoneX", @"WCZoneY", @"WCZoneW", @"WCZoneH",
                      @"WCIslandZoneW", @"WCIslandZoneH", @"WCIslandX",
                      @"WCIslandY", @"WCIslandCardW", @"WCScale", @"WCCardX",
                      @"WCCardBgAlpha", @"WCWeatherRotateSec"];
    BOOL changed = NO;
    for (NSString *k in keys) {
        id v = [d objectForKey:k];
        if ([v isKindOfClass:[NSString class]]) {
            NSString *s = [(NSString *)v stringByTrimmingCharactersInSet:
                           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (s.length) { [d setDouble:s.doubleValue forKey:k]; changed = YES; }
        }
    }
    if (changed) [d synchronize];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshStatusChips];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];

    // 2.4.0 更新说明：优先弹一次，讲清「每月开一次系统天气」这件事
    if (!sUpdateTipCheckedThisRun) {
        sUpdateTipCheckedThisRun = YES;
        if (![d boolForKey:@"WCUpdateTip240Shown"]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (self.view.window) [self showUpdateTip];
            });
            return;
        }
    }

    // 热区说明：没点过「明白」就进页面弹一次，点过之后不再打扰
    if (sZoneTipCheckedThisRun) return;
    sZoneTipCheckedThisRun = YES;
    if ([d boolForKey:@"WCZoneTipShown"]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self.view.window) [self showZoneHelp];
    });
}

#pragma mark - 热区说明

/// 2.4.0 更新说明：进设置页弹一次；「关于」里留了入口可随时再看
- (void)showUpdateTip {
    if ([self presentedViewController]) return;
    NSString *msg =
        @"这次天气整个换了一批数据：直接接苹果系统「天气」App 的同源数据（WeatherKit），"
        @"实时温度、体感温度、小时级天气、降水概率都跟系统天气一致，城市也不用再填城市码。\n\n"
        @"另外新增「自动定位」：默认打开，按手机当前坐标取天气，在「🌤️ 天气」里可以关掉改回手动城市。"
        @"（首次会问一次定位权限，拒绝也能用，只是回到手动城市。）\n\n"
        @"⚠️ 唯一要记住的一件事：这份数据靠系统天气的令牌，苹果大约 30 天换一次。\n"
        @"所以请每个月打开一次系统「天气」App，滑到你的城市看一眼就行，令牌会自动续上——"
        @"插件不用重装、也不用更新版本。\n\n"
        @"忘了打开也不影响用：会自动退回中国天气网等国内源，照样有天气，只是体感温度和小时数据会糙一点，"
        @"AQI 也只有走国内源时才显示。\n\n"
        @"卡片天气长时间不更新时，先打开系统「天气」看一眼，再重新呼出卡片即可。";
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"2.4.0 更新：天气接苹果同源"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"明白，不再提示"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self markUpdateTipShown];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"稍后再说"
                                           style:UIAlertActionStyleCancel
                                         handler:^(UIAlertAction *a) { }]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)markUpdateTipShown {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setBool:YES forKey:@"WCUpdateTip240Shown"];
    [d synchronize];
}

/// 「定位自检」：SpringBoard 里定位失败是静默的（没有系统弹窗），所以把上次定位的过程显示出来
- (void)locatorDiag {
    if ([self presentedViewController]) return;
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSString *info = [d objectForKey:@"WCLastFixInfo"];
    NSString *place = [d objectForKey:@"WCAutoPlaceName"];
    NSString *bridge = [d objectForKey:@"WCWeatherAppFixInfo"];
    BOOL autoOn = [d objectForKey:@"WCAutoLocation"] ? [d boolForKey:@"WCAutoLocation"] : YES;
    NSString *city = [d objectForKey:@"WCWeatherCity"];
    NSMutableString *msg = [NSMutableString string];
    [msg appendFormat:@"上次取坐标：%@\n\n", info.length ? info
        : @"还没有记录（装上这版后，第一次呼出卡片时才会写一条）"];
    [msg appendFormat:@"天气 App 同步：%@\n\n", bridge.length ? bridge
        : @"还没有（打开一次系统「天气」App，它会把精确坐标同步过来）"];
    [msg appendFormat:@"卡片地名：%@\n\n", place.length ? place : @"（空）"];
    [msg appendFormat:@"当前模式：%@\n", autoOn ? @"自动定位（失败自动回退下面的城市）"
                                              : @"手动城市"];
    [msg appendFormat:@"手动城市：%@\n\n", city.length ? city : @"（没填）"];
    [msg appendString:
        @"取坐标顺序：① SpringBoard 自己的定位（越狱机上通常被系统拒绝，属正常）→ "
        @"② 「天气」App 同步过来的精确坐标（打开天气 App 后 6 小时内有效，能精确到区/县）→ "
        @"③ IP 定位（无需权限，但只到市/区，温度会有 1–3 度偏差）→ ④ 手动城市。\n\n"
        @"想让自动定位显示到「朔城区」这种区县，就打开一次系统天气 App 再呼出卡片。"];
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"定位自检"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"知道了"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { }]];
    [self presentViewController:al animated:YES completion:nil];
}

/// 「关于」里的入口：随时再看，不影响「不再提示」状态
- (void)showUpdateTipAgain {
    [self showUpdateTip];
}

/// 热区调试说明弹窗：点「明白」后写 WCZoneTipShown，以后不再自动弹；组内按钮可随时再看
- (void)showZoneHelp {
    if ([self presentedViewController]) return;
    NSString *msg =
        @"① 先打开「显示热区范围（红色框）」，屏幕上会出现一个红框。红框就是「点状态栏时间」能弹出卡片的范围。\n\n"
        @"② 用下面 4 个滑块把红框挪到状态栏时间那儿：左边界往右加大、上边界往下加大，宽度和高度决定能点的面积。\n\n"
        @"③ 调完关掉预览，点红框里任意位置试一下，能弹出卡片就成了。\n\n"
        @"④ 调乱了别慌，点「恢复默认热区」，回到 左 40 / 上 18 / 宽 70 / 高 25。";
    UIAlertController *al = [UIAlertController alertControllerWithTitle:@"热区调试怎么用"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [al addAction:[UIAlertAction actionWithTitle:@"明白，不再提示"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self markZoneTipShown];
    }]];
    [al addAction:[UIAlertAction actionWithTitle:@"恢复默认热区"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self markZoneTipShown];
        [self resetZoneDefaults];
    }]];
    [self presentViewController:al animated:YES completion:nil];
}

- (void)markZoneTipShown {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setBool:YES forKey:@"WCZoneTipShown"];
    [d synchronize];
}

#pragma mark - 行顺序

/// 打开「卡片行顺序」拖动排序页（类在同一个 bundle 里，用字符串取避免编译期耦合）
- (void)editRowOrder {
    Class cls = NSClassFromString(@"WCRowOrderController");
    if (!cls) return;
    UIViewController *vc = [[cls alloc] init];
    if (!vc) return;
    [self.navigationController pushViewController:vc animated:YES];
}

/// 打开「城市列表」管理页
- (void)editCityList {
    Class cls = NSClassFromString(@"WCCityListController");
    if (!cls) return;
    UIViewController *vc = [[cls alloc] init];
    if (!vc) return;
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - 恢复默认

/// 状态栏时间块热区恢复默认（左 40 / 上 18 / 宽 70 / 高 25）
- (void)resetZoneDefaults {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setDouble:40.0 forKey:@"WCZoneX"];
    [d setDouble:18.0 forKey:@"WCZoneY"];
    [d setDouble:70.0 forKey:@"WCZoneW"];
    [d setDouble:25.0 forKey:@"WCZoneH"];
    [d synchronize];
    [self reloadSpecifiers];
    WCPostReloadNotify();
}

/// 灵动岛可点区与卡片位置恢复默认
- (void)resetIslandDefaults {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setDouble:88.0 forKey:@"WCIslandZoneW"];
    [d setDouble:32.0 forKey:@"WCIslandZoneH"];
    [d setDouble:0.0 forKey:@"WCIslandX"];
    [d setDouble:0.0 forKey:@"WCIslandY"];
    [d setDouble:230.0 forKey:@"WCIslandCardW"];
    [d synchronize];
    [self reloadSpecifiers];
    WCPostReloadNotify();
}

#pragma mark - 方案 / 备份 / 配色速选

- (void)wc_alert:(NSString *)title msg:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

/// 当前所有设置项的 key（从 specifiers 里取，避免手写清单漏项）
- (NSArray *)wc_allPreferenceKeys {
    NSMutableArray *keys = [NSMutableArray array];
    for (id spec in self.specifiers) {
        @try {
            NSString *k = [spec propertyForKey:@"key"];
            if ([k isKindOfClass:[NSString class]] && k.length && ![keys containsObject:k]) [keys addObject:k];
        } @catch (NSException *e) { }
    }
    return keys;
}

/// 把当前所有设置导出成字典
- (NSDictionary *)wc_snapshotPreferences {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    for (NSString *k in [self wc_allPreferenceKeys]) {
        id v = [d objectForKey:k];
        if (v) m[k] = v;
    }
    return m;
}

/// 把一份字典写回设置，写完刷新界面并通知 SpringBoard
- (void)wc_applySnapshot:(NSDictionary *)snap {
    if (![snap isKindOfClass:[NSDictionary class]] || snap.count == 0) return;
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSInteger n = 0;
    for (NSString *k in snap) {
        id v = snap[k];
        if (![k isKindOfClass:[NSString class]]) continue;
        if ([v isKindOfClass:[NSNull class]]) continue;
        if ([v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[NSString class]]
            || [v isKindOfClass:[NSArray class]] || [v isKindOfClass:[NSDictionary class]]) {
            [d setObject:v forKey:k];
            n++;
        }
    }
    [d synchronize];
    [self reloadSpecifiers];
    WCPostReloadNotify();
    NSLog(@"[WeatherClock] 恢复设置 %ld 项", (long)n);
}

- (void)wc_savePresetSlot:(NSString *)slot {
    NSDictionary *snap = [self wc_snapshotPreferences];
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    [d setObject:snap forKey:[@"WCPreset" stringByAppendingString:slot]];
    [d synchronize];
    [self wc_alert:[NSString stringWithFormat:@"已存到方案 %@", slot]
               msg:[NSString stringWithFormat:@"记下了 %lu 项设置。以后点「应用方案 %@」一键切回来。", (unsigned long)snap.count, slot]];
}

- (void)wc_applyPresetSlot:(NSString *)slot {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    NSDictionary *snap = [d objectForKey:[@"WCPreset" stringByAppendingString:slot]];
    if (![snap isKindOfClass:[NSDictionary class]] || snap.count == 0) {
        [self wc_alert:@"这个方案还是空的" msg:@"先在下面「保存当前设置到方案…」存一次。"];
        return;
    }
    [self wc_applySnapshot:snap];
    [self wc_alert:[NSString stringWithFormat:@"已切换到方案 %@", slot]
               msg:[NSString stringWithFormat:@"恢复了 %lu 项设置，退回桌面点一下状态栏时间看看效果。", (unsigned long)snap.count]];
}

- (void)savePresetA { [self wc_savePresetSlot:@"A"]; }
- (void)savePresetB { [self wc_savePresetSlot:@"B"]; }
- (void)savePresetC { [self wc_savePresetSlot:@"C"]; }
- (void)applyPresetA { [self wc_applyPresetSlot:@"A"]; }
- (void)applyPresetB { [self wc_applyPresetSlot:@"B"]; }
- (void)applyPresetC { [self wc_applyPresetSlot:@"C"]; }

/// 导出：整份设置转成 JSON 文本复制到剪贴板
- (void)exportBackup {
    NSDictionary *snap = [self wc_snapshotPreferences];
    NSError *err = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:snap options:0 error:&err];
    if (!data) {
        [self wc_alert:@"导出失败" msg:(err.localizedDescription ?: @"未知错误")];
        return;
    }
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    [UIPasteboard generalPasteboard].string = json;
    [self wc_alert:@"已复制到剪贴板"
               msg:[NSString stringWithFormat:@"共 %lu 项设置。粘到备忘录或发给自己存着；重装插件后复制这段文字，点「导入备份」粘回来就能恢复。", (unsigned long)snap.count]];
}

/// 导入：粘贴 JSON 文本，解析后写回
- (void)importBackup {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"导入备份"
                                                                message:@"把之前导出的那段文字整段粘进来"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"{\"WCEnabled\":true,...}";
        tf.font = [UIFont systemFontOfSize:13];
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"恢复" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *text = ac.textFields.firstObject.text;
        NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
        NSError *err = nil;
        id obj = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&err] : nil;
        if (![obj isKindOfClass:[NSDictionary class]]) {
            [self wc_alert:@"这段内容不对" msg:@"要粘贴「导出备份」复制出来的那整段文字，中间不要删改。"];
            return;
        }
        [self wc_applySnapshot:(NSDictionary *)obj];
        [self wc_alert:@"恢复完成" msg:[NSString stringWithFormat:@"写回了 %lu 项设置。", (unsigned long)[(NSDictionary *)obj count]]];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

/// 常用颜色（名字好认，不用记十六进制）
- (NSArray *)wc_palette {
    return @[
        @[@"纯白", @"FFFFFF"], @[@"浅灰", @"F2F2F7"], @[@"深灰", @"1C1C1E"],
        @[@"纯黑", @"000000"], @[@"米黄", @"FBF3E4"], @[@"雾蓝", @"E8F0FB"],
        @[@"淡绿", @"E9F7EF"], @[@"淡粉", @"FDECEF"], @[@"莫兰迪灰", @"D8D3CD"],
        @[@"暖棕", @"6D4C41"], @[@"墨绿", @"1B4332"], @[@"藏蓝", @"1D3557"],
    ];
}

- (void)wc_showPaletteForKey:(NSString *)key title:(NSString *)title {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                               message:@"点一个颜色直接用，不用自己填色号"
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *p in [self wc_palette]) {
        NSString *name = p[0], *hex = p[1];
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@   #%@", name, hex]
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) {
            NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
            [d setObject:hex forKey:key];
            [d synchronize];
            [self reloadSpecifiers];
            WCPostReloadNotify();
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.view;
    ac.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2,
                                                            self.view.bounds.size.height / 2, 1, 1);
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)pickBgColor { [self wc_showPaletteForKey:kWCCardBgKey title:@"挑一个背景色"]; }
- (void)pickTextColor { [self wc_showPaletteForKey:kWCCardTextKey title:@"挑一个文字色"]; }

/// 打开「拖动调整位置」页
- (void)editCardPosition {
    Class cls = NSClassFromString(@"WCCardDragController");
    if (!cls) return;
    UIViewController *vc = [[cls alloc] init];
    if (!vc) return;
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - 赞助

/// 弹出微信收款码，用户用微信扫一扫付款
- (void)showSponsor {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.view.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];

    UIControl *backdrop = [[UIControl alloc] initWithFrame:vc.view.bounds];
    backdrop.backgroundColor = [UIColor clearColor];
    [backdrop addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:backdrop];

    UIView *card = [[UIView alloc] init];
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 16.0;
    card.layer.masksToBounds = YES;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:card];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"赞助一下（喝杯饮料）";
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UIImageView *qr = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"SponsorQR.png" inBundle:[NSBundle bundleForClass:[self class]] compatibleWithTraitCollection:nil]];
    qr.contentMode = UIViewContentModeScaleAspectFit;
    qr.layer.cornerRadius = 8.0;
    qr.layer.masksToBounds = YES;
    qr.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:qr];

    UILabel *hint = [[UILabel alloc] init];
    hint.text = @"微信扫一扫上面的二维码即可赞助，也可以截图后从相册选图付款";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"关闭" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:15];
    [close addTarget:self action:@selector(closeSponsorPanel) forControlEvents:UIControlEventTouchUpInside];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:300.0],
        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:16.0],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16.0],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16.0],
        [qr.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:12.0],
        [qr.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [qr.widthAnchor constraintEqualToConstant:200.0],
        [qr.heightAnchor constraintEqualToConstant:272.0],
        [hint.topAnchor constraintEqualToAnchor:qr.bottomAnchor constant:10.0],
        [hint.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
        [hint.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
        [close.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:6.0],
        [close.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [close.heightAnchor constraintEqualToConstant:40.0],
        [close.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10.0],
    ]];

    [self presentViewController:vc animated:YES completion:nil];
}

/// 关闭收款码弹层
- (void)closeSponsorPanel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

/// 加入 QQ 群：优先 QQ 群名片深链，失败退回网页
- (void)joinQQGroup {
    NSURL *qq = [NSURL URLWithString:@"mqqapi://card/show_pslcard?src_type=internal&version=1&uin=934601686&card_type=group&source=qrcode"];
    if (qq) {
        [[UIApplication sharedApplication] openURL:qq options:@{} completionHandler:^(BOOL ok) {
            if (!ok) {
                NSURL *web = [NSURL URLWithString:@"https://qun.qq.com/"];
                if (web) [[UIApplication sharedApplication] openURL:web options:@{} completionHandler:nil];
            }
        }];
        return;
    }
}

- (void)dismissSponsor {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

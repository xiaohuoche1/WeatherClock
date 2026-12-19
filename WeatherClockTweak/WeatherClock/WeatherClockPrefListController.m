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
static NSString *const kWCCityKey   = @"WCCityName";
static NSString *const kWCWeatherCityKey = @"WCWeatherCity";
static NSString *const kWCCardBgKey = @"WCCardBgColor";
static NSString *const kWCCardTextKey = @"WCCardTextColor";
static NSString *const kWCBorderColorKey = @"WCBorderColor";
static NSString *const kWCCustomHolidayNameKey = @"WCCustomHolidayName";
static NSString *const kWCCustomHolidayDateKey = @"WCCustomHolidayDate";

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
    // 热区说明：没点过「明白」就进页面弹一次，点过之后不再打扰
    if (sZoneTipCheckedThisRun) return;
    sZoneTipCheckedThisRun = YES;
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuiteName];
    if ([d boolForKey:@"WCZoneTipShown"]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self.view.window) [self showZoneHelp];
    });
}

#pragma mark - 热区说明

/// 热区调试说明弹窗：点「明白」后
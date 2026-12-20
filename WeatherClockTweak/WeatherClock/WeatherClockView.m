#import "WeatherClockView.h"
#import "WeatherClockPrefs.h"
#import "SpeedMonitor.h"
#import "BatteryInfo.h"
#import "NowPlaying.h"
#import "RainAlert.h"
#import "DeviceStatus.h"
#import "WCWeatherFXView.h"
#import <sys/sysctl.h>
#import <math.h>
#import <objc/runtime.h>

/// 液态玻璃卡片的统一圆角
static const CGFloat kWCCardRadius = 30.0;

/// AQI 数值 → 颜色（优绿、良黄、轻度橙、中度红、重度及以下紫）
static UIColor *wc_aqiColor(NSInteger aqi) {
    if (aqi <= 50)  return [UIColor systemGreenColor];
    if (aqi <= 100) return [UIColor systemYellowColor];
    if (aqi <= 150) return [UIColor systemOrangeColor];
    if (aqi <= 200) return [UIColor systemRedColor];
    return [UIColor systemPurpleColor];
}

/// 按时段给背景色叠一层色调：清晨暖橙 / 白天透蓝 / 黄昏紫粉 / 夜间深蓝
static UIColor *wc_timeTintedColor(UIColor *base, NSInteger hour, CGFloat strength) {
    if (!base) return base;
    UIColor *tint = nil;
    CGFloat k = 0.0;
    if (hour >= 5 && hour < 8) {            // 清晨
        tint = [UIColor colorWithRed:1.00 green:0.76 blue:0.52 alpha:1];
        k = 0.26;
    } else if (hour >= 8 && hour < 17) {    // 白天
        tint = [UIColor colorWithRed:0.74 green:0.89 blue:1.00 alpha:1];
        k = 0.10;
    } else if (hour >= 17 && hour < 20) {   // 黄昏
        tint = [UIColor colorWithRed:0.88 green:0.62 blue:0.94 alpha:1];
        k = 0.26;
    } else {                                 // 夜间
        tint = [UIColor colorWithRed:0.14 green:0.22 blue:0.45 alpha:1];
        k = 0.22;
    }
    CGFloat f = MAX(0.0, MIN(1.0, strength)) * k;
    if (f <= 0.001) return base;
    CGFloat br = 0, bg = 0, bb = 0, ba = 1, tr = 0, tg = 0, tb = 0, ta = 1;
    if (![base getRed:&br green:&bg blue:&bb alpha:&ba]) return base;
    if (![tint getRed:&tr green:&tg blue:&tb alpha:&ta]) return base;
    return [UIColor colorWithRed:br + (tr - br) * f
                           green:bg + (tg - bg) * f
                            blue:bb + (tb - bb) * f
                           alpha:ba];
}

/// 天气文字 → SF Symbol 名
static NSString *wc_weatherSymbol(NSString *cond) {
    if (cond.length == 0) return @"cloud.fill";
    if ([cond containsString:@"雷"]) return @"cloud.bolt.fill";
    if ([cond containsString:@"雪"]) return @"cloud.snow.fill";
    if ([cond containsString:@"雨"]) return @"cloud.rain.fill";
    if ([cond containsString:@"雾"] || [cond containsString:@"霾"]) return @"cloud.fog.fill";
    if ([cond containsString:@"阴"]) return @"cloud.fill";
    if ([cond containsString:@"云"]) return @"cloud.sun.fill";
    if ([cond containsString:@"晴"]) return @"sun.max.fill";
    return @"cloud.fill";
}

/// 给一行文字加前置小图标（富文本实现，不改布局）
static NSAttributedString *wc_textWithIcon(NSString *symbol, UIColor *color,
                                           NSString *text, UIFont *font) {
    UIFont *f = font ?: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    NSMutableAttributedString *out = [[NSMutableAttributedString alloc] init];
    UIImageConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:f.pointSize + 0.5
                                                                              weight:UIImageSymbolWeightSemibold];
    UIImage *img = [UIImage systemImageNamed:symbol withConfiguration:cfg];
    if (img) {
        UIImage *tinted = [img imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
        NSTextAttachment *att = [[NSTextAttachment alloc] init];
        att.image = tinted;
        att.bounds = CGRectMake(0, -1.5, tinted.size.width, tinted.size.height);
        [out appendAttributedString:[NSAttributedString attributedStringWithAttachment:att]];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
    }
    [out appendAttributedString:[[NSAttributedString alloc] initWithString:(text ?: @"") attributes:@{
        NSFontAttributeName: f,
        NSForegroundColorAttributeName: color ?: [UIColor labelColor],
    }]];
    return out;
}

@interface WeatherClockView ()
@property (nonatomic, strong) UIStackView *mainStack;
@property (nonatomic, strong) NSArray<UIView *> *defaultRowOrder;

@property (nonatomic, strong) UILabel *cityLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *lunarLabel;
@property (nonatomic, strong) UILabel *clockLabel;

// 天气区块
@property (nonatomic, strong) UIStackView *weatherContainer;
@property (nonatomic, strong) UILabel *weatherNowLabel;
@property (nonatomic, copy) NSString *weatherLineText;
@property (nonatomic, copy) NSString *weatherSymbolName;
@property (nonatomic, strong) UIStackView *forecastStack;
@property (nonatomic, strong) NSMutableArray<UILabel *> *forecastWeekLabels;
@property (nonatomic, strong) NSMutableArray<UILabel *> *forecastCondLabels;
@property (nonatomic, strong) NSMutableArray<UILabel *> *forecastTempLabels;
@property (nonatomic, strong) UILabel *dressLabel;
@property (nonatomic, strong) UILabel *aqiLabel;
@property (nonatomic, strong) UILabel *holidayLabel;
@property (nonatomic, strong) UILabel *customHolidayLabel;
@property (nonatomic, strong) UILabel *customHoliday2Label;

@property (nonatomic, strong) UIStackView *bottomStack;
@property (nonatomic, strong) UIStackView *infoRowStack;
@property (nonatomic, strong) UIStackView *cycleRowStack;
@property (nonatomic, strong) UILabel *cycleLabel;
@property (nonatomic, strong) UILabel *currentLabel;
@property (nonatomic, strong) UILabel *powerValue;
@property (nonatomic, strong) UILabel *currentValue;
@property (nonatomic, strong) UILabel *cycleValue;
@property (nonatomic, strong) UILabel *batteryValue;
@property (nonatomic, strong) UIStackView *powerCell;
@property (nonatomic, strong) UIStackView *currentCell;
@property (nonatomic, strong) UIStackView *cycleCell;
@property (nonatomic, strong) UIStackView *batteryCell;
@property (nonatomic, strong) UILabel *speedLabel;
@property (nonatomic, strong) UILabel *uptimeLabel;
@property (nonatomic, strong) UILabel *powerLabel;
@property (nonatomic, strong) UILabel *batteryLabel;
@property (nonatomic, strong) UILabel *updateLabel;
@property (nonatomic, strong) UILabel *deviceInfoLabel;
@property (nonatomic, strong) UILabel *sunLabel;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *resourceLabel;
@property (nonatomic, copy) NSString *activeWeatherCity;
@property (nonatomic, assign) NSInteger rotateIndex;
@property (nonatomic, strong) NSTimer *rotateTimer;
@property (nonatomic, copy) NSString *rotateConfigKey;
@property (nonatomic, strong) UILabel *rainLabel;
@property (nonatomic, strong) UILabel *chargeETALabel;
@property (nonatomic, assign) BOOL compactMode;
@property (nonatomic, assign) CGFloat panStartValue;
@property (nonatomic, assign) NSInteger rainMinutes;
@property (nonatomic, assign) NSInteger statusTick;

// 日期行两侧的亮度 / 音量竖条
@property (nonatomic, strong) UIView *brightnessPill;
@property (nonatomic, strong) UIView *volumePill;

// 灵动岛音乐条
@property (nonatomic, strong) UIStackView *musicRow;
@property (nonatomic, strong) UIView *musicPill;
@property (nonatomic, strong) UIImageView *artView;
@property (nonatomic, strong) UILabel *songTitleLabel;
@property (nonatomic, strong) UIView *lyricBox;
@property (nonatomic, strong) UILabel *lyricBaseLabel;
@property (nonatomic, strong) UIView *lyricHiClip;
@property (nonatomic, strong) NSLayoutConstraint *lyricClipW;
@property (nonatomic, strong) UILabel *lyricHiLabel;
@property (nonatomic, strong) NSArray<UIView *> *waveBars;
@property (nonatomic, copy) NSString *lastSongKey;
@property (nonatomic, strong) NSTimer *npTimer;
- (void)wc_setLyricText:(NSString *)text duration:(NSTimeInterval)suggested;
- (NSString *)wc_cityForIndex:(NSInteger)idx;
- (void)wc_startRotationIfNeeded;
- (void)wc_stopRotation;
- (void)wc_manualRefreshWeather;
- (void)refreshStatusLine;
- (void)refreshResourceLine;
- (void)refreshRainAlertForCity:(NSString *)city;
@property (nonatomic, assign) NSInteger lyricToken;
@property (nonatomic, assign) double npLineEst;
// 行为学习：同一首歌里标题频繁变、歌手不变，说明标题字段装的是歌词
@property (nonatomic, assign) NSInteger npTitleChanges;
@property (nonatomic, copy) NSString *npPrevTitle;
@property (nonatomic, copy) NSString *npPrevArtist;
@property (nonatomic, assign) double npLineStart;
@property (nonatomic, strong) UIView *brightnessFill;
@property (nonatomic, strong) UIView *volumeFill;
@property (nonatomic, strong) UILabel *brightnessPct;
@property (nonatomic, strong) UILabel *volumePct;
@property (nonatomic, strong) NSLayoutConstraint *brightnessFillH;
@property (nonatomic, strong) NSLayoutConstraint *volumeFillH;
@property (nonatomic, assign) CGFloat pillFillMax;

@property (nonatomic, strong) SpeedMonitor *speedMonitor;
@property (nonatomic, strong) NSTimer *ticker;
@property (nonatomic, strong, nullable) WCCurrentCondition *condition;
@property (nonatomic, strong) CAShapeLayer *arrowLayer;
@property (nonatomic, strong) NSMutableArray<UIView *> *dividers;
@property (nonatomic, strong) NSMutableArray<UIView *> *dividerOwners;
@property (nonatomic, strong) CAShapeLayer *borderLayer;
@property (nonatomic, assign) CGFloat borderPerimeter;
@property (nonatomic, strong) UIColor *textColor;
@property (nonatomic, strong) UIView *glassView;
@property (nonatomic, strong) UIView *glassTint;
@property (nonatomic, strong) CAShapeLayer *cardStrokeLayer;
@property (nonatomic, strong) CAGradientLayer *glassHighlight;
@property (nonatomic, strong) CAGradientLayer *strokeGradient;
@property (nonatomic, strong) CAGradientLayer *bottomShade;
@property (nonatomic, strong) CALayer *shineHost;
@property (nonatomic, strong) CAShapeLayer *shineMask;
@property (nonatomic, strong) CAGradientLayer *glassShine;
@property (nonatomic, assign) CGFloat shineLastWidth;
@property (nonatomic, assign) CGFloat shineLastHeight;
@property (nonatomic, strong) CAShapeLayer *innerRing;
@property (nonatomic, assign) BOOL shineRaised;
@property (nonatomic, strong) CAGradientLayer *chargeGlow;
@property (nonatomic, strong) WCWeatherFXView *fxView;
@property (nonatomic, strong) UIView *chartBox;
@property (nonatomic, strong) CAShapeLayer *chartLine;
@property (nonatomic, strong) CAShapeLayer *chartFill;
@property (nonatomic, strong) UILabel *chartPeak;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *powerSamples;
@property (nonatomic, assign) NSInteger noChargeTicks;
@property (nonatomic, strong) CAGradientLayer *liquidBase;
@property (nonatomic, strong) CAGradientLayer *liquidEdge;
@property (nonatomic, strong) CAGradientLayer *liquidRefract;
@property (nonatomic, strong) CAGradientLayer *liquidSpecular;
@end

@implementation WeatherClockView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self setupCard];
        [self setupSubviews];
        [self wc_setupFXAndChart];
    }
    return self;
}

- (void)setupCard {
    self.backgroundColor = [UIColor colorWithWhite:0.965 alpha:1];
    self.layer.cornerRadius = kWCCardRadius;
    self.layer.shadowColor = [UIColor blackColor].CGColor;
    self.layer.shadowOpacity = 0.18;
    self.layer.shadowRadius = 28;
    self.layer.shadowOffset = CGSizeMake(0, 14);

    // 底色板：纯自绘半透明，能直接透出后面的壁纸/App（跨窗口模糊采不到背景，
    // 系统材质在独立窗口里只会渲染成一块死灰，所以这里不用 UIVisualEffectView）
    UIView *glass = [[UIView alloc] init];
    glass.translatesAutoresizingMaskIntoConstraints = NO;
    glass.layer.cornerRadius = kWCCardRadius;
    glass.layer.masksToBounds = YES;
    glass.userInteractionEnabled = NO;
    glass.backgroundColor = [UIColor clearColor];
    [self addSubview:glass];
    self.glassView = glass;

    UIView *tint = [[UIView alloc] init];
    tint.translatesAutoresizingMaskIntoConstraints = NO;
    tint.userInteractionEnabled = NO;
    [glass addSubview:tint];
    self.glassTint = tint;

    // 顶部高光：玻璃在浅色壁纸/设置页上也能看出层次
    UIView *hlHost = [[UIView alloc] init];
    hlHost.translatesAutoresizingMaskIntoConstraints = NO;
    hlHost.userInteractionEnabled = NO;
    hlHost.layer.masksToBounds = YES;
    CAGradientLayer *hl = [CAGradientLayer layer];
    hl.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.46].CGColor,
                  (id)[UIColor colorWithWhite:1.0 alpha:0.10].CGColor,
                  (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
    hl.locations = @[@0.0, @0.22, @0.48];
    [hlHost.layer addSublayer:hl];
    self.glassHighlight = hl;
    [glass addSubview:hlHost];

    // 底部内阴影：玻璃的“厚度”，上亮下暗才有块体感
    CAGradientLayer *shade = [CAGradientLayer layer];
    shade.colors = @[(id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
                     (id)[UIColor colorWithWhite:0.0 alpha:0.085].CGColor];
    shade.locations = @[@0.62, @1.0];
    [glass.layer addSublayer:shade];
    self.bottomShade = shade;

    [NSLayoutConstraint activateConstraints:@[
        [glass.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [glass.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [glass.topAnchor constraintEqualToAnchor:self.topAnchor],
        [glass.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [tint.leadingAnchor constraintEqualToAnchor:glass.leadingAnchor],
        [tint.trailingAnchor constraintEqualToAnchor:glass.trailingAnchor],
        [tint.topAnchor constraintEqualToAnchor:glass.topAnchor],
        [tint.bottomAnchor constraintEqualToAnchor:glass.bottomAnchor],

        [hlHost.leadingAnchor constraintEqualToAnchor:glass.leadingAnchor],
        [hlHost.trailingAnchor constraintEqualToAnchor:glass.trailingAnchor],
        [hlHost.topAnchor constraintEqualToAnchor:glass.topAnchor],
        [hlHost.bottomAnchor constraintEqualToAnchor:glass.bottomAnchor],
    ]];

    self.arrowLayer = [CAShapeLayer layer];
    self.arrowLayer.fillColor = self.backgroundColor.CGColor;
    [self.layer addSublayer:self.arrowLayer];

    // 内环：卡内 4pt 处一条极细亮线，做出玻璃的“厚度台阶”
    self.innerRing = [CAShapeLayer layer];
    self.innerRing.fillColor = [UIColor clearColor].CGColor;
    self.innerRing.lineWidth = 0.5;
    self.innerRing.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    [self.layer addSublayer:self.innerRing];

    // 镜面描边：1pt 一圈，颜色由渐变给（左上亮 → 右下暗），像玻璃边缘折光
    self.cardStrokeLayer = [CAShapeLayer layer];
    self.cardStrokeLayer.fillColor = [UIColor clearColor].CGColor;
    self.cardStrokeLayer.strokeColor = [UIColor whiteColor].CGColor;
    self.cardStrokeLayer.lineWidth = 1.0;

    CAGradientLayer *sg = [CAGradientLayer layer];
    sg.startPoint = CGPointMake(0.08, 0.0);
    sg.endPoint = CGPointMake(0.92, 1.0);
    sg.locations = @[@0.0, @0.32, @0.62, @1.0];
    sg.mask = self.cardStrokeLayer;
    [self.layer addSublayer:sg];
    self.strokeGradient = sg;

    // 液态流光：一条极淡的斜向高光，慢慢扫过卡片表面（像玻璃在动）
    CALayer *host = [CALayer layer];
    host.masksToBounds = NO;
    CAShapeLayer *hm = [CAShapeLayer layer];
    hm.fillColor = [UIColor whiteColor].CGColor;
    host.mask = hm;
    [self.layer addSublayer:host];
    self.shineHost = host;
    self.shineMask = hm;

    CAGradientLayer *shine = [CAGradientLayer layer];
    shine.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
                     (id)[UIColor colorWithWhite:1.0 alpha:0.22].CGColor,
                     (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
    shine.locations = @[@0.0, @0.5, @1.0];
    shine.startPoint = CGPointMake(0.0, 0.0);
    shine.endPoint = CGPointMake(1.0, 1.0);
    [host addSublayer:shine];
    self.glassShine = shine;

    // 充电呼吸条：卡片顶部 3pt 渐变，只在充电时呼吸闪烁
    CAGradientLayer *glow = [CAGradientLayer layer];
    glow.colors = @[(id)[UIColor systemGreenColor].CGColor,
                    (id)[UIColor systemTealColor].CGColor,
                    (id)[UIColor systemGreenColor].CGColor];
    glow.startPoint = CGPointMake(0.0, 0.5);
    glow.endPoint = CGPointMake(1.0, 0.5);
    glow.cornerRadius = 1.5;
    glow.opacity = 0.0;
    glow.hidden = YES;
    [self.layer addSublayer:glow];
    self.chargeGlow = glow;

    // 液态玻璃（iOS 26 风格）四层：底色不均 + 左上强折光 + 底部聚光 + 斜向流动高光
    // 系统材质在独立窗口里采不到背后内容，这里用自绘高光模拟玻璃的折射与厚度
    UIView *glassHost = self.glassView;
    if (glassHost) {
        CAGradientLayer *base = [CAGradientLayer layer];
        base.startPoint = CGPointMake(0.0, 0.0);
        base.endPoint = CGPointMake(1.0, 1.0);
        base.locations = @[@0.0, @0.46, @1.0];
        base.hidden = YES;
        [glassHost.layer insertSublayer:base below:self.glassTint.layer];
        self.liquidBase = base;

        CAGradientLayer *edge = [CAGradientLayer layer];
        edge.type = kCAGradientLayerRadial;
        edge.startPoint = CGPointMake(0.18, 0.02);
        edge.endPoint = CGPointMake(1.0, 0.92);
        edge.locations = @[@0.0, @0.42, @1.0];
        edge.hidden = YES;
        [glassHost.layer insertSublayer:edge below:self.glassTint.layer];
        self.liquidEdge = edge;

        CAGradientLayer *refract = [CAGradientLayer layer];
        refract.startPoint = CGPointMake(0.5, 0.0);
        refract.endPoint = CGPointMake(0.5, 1.0);
        refract.locations = @[@0.0, @1.0];
        refract.hidden = YES;
        [glassHost.layer insertSublayer:refract below:self.glassTint.layer];
        self.liquidRefract = refract;

        CAGradientLayer *spec = [CAGradientLayer layer];
        spec.startPoint = CGPointMake(0.0, 0.0);
        spec.endPoint = CGPointMake(1.0, 1.0);
        spec.locations = @[@0.0, @0.40, @0.55, @0.70, @1.0];
        spec.transform = CATransform3DMakeRotation(-0.30, 0.0, 0.0, 1.0);
        spec.hidden = YES;
        [glassHost.layer insertSublayer:spec below:self.glassTint.layer];
        self.liquidSpecular = spec;
    }

    // 边框跑马灯层：圆角矩形描边，dash 段沿边框循环转动（开关控制显隐与动画）
    self.borderLayer = [CAShapeLayer layer];
    self.borderLayer.fillColor = [UIColor clearColor].CGColor;
    self.borderLayer.lineWidth = 2;
    self.borderLayer.lineJoin = kCALineJoinRound;
    self.borderLayer.hidden = YES;
    [self.layer addSublayer:self.borderLayer];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutArrow];
    [self layoutBorder];
    [self layoutCardStroke];
    // 内容布局完成后重算充电曲线（尺寸变了要重画）
    [self wc_redrawChargeChart];
}

- (void)layoutCardStroke {
    // 流光要盖在内容之上才像玻璃表面的反光；只在首次提升层级，避免反复移动打断动画
    if (!self.shineRaised && self.shineHost) {
        self.shineRaised = YES;
        [self.layer addSublayer:self.shineHost];
        [self.layer addSublayer:self.borderLayer];
        [self.layer addSublayer:self.arrowLayer];
    }

    CGRect b = self.bounds;
    CGRect inset = CGRectInset(b, 0.5, 0.5);
    if (inset.size.width <= 1.0 || inset.size.height <= 1.0) return;

    self.strokeGradient.frame = b;
    self.cardStrokeLayer.frame = b;
    self.cardStrokeLayer.path = [UIBezierPath bezierPathWithRoundedRect:inset
                                                             cornerRadius:(kWCCardRadius - 0.5)].CGPath;

    self.innerRing.frame = b;
    CGRect ringRect = CGRectInset(b, 4.0, 4.0);
    if (ringRect.size.width > 2 && ringRect.size.height > 2) {
        self.innerRing.path = [UIBezierPath bezierPathWithRoundedRect:ringRect
                                                          cornerRadius:(kWCCardRadius - 4.0)].CGPath;
    }

    self.glassHighlight.frame = b;
    self.bottomShade.frame = b;

    // 液态玻璃四层跟随卡片尺寸
    CGFloat lw = b.size.width, lh = b.size.height;
    if (lw > 2 && lh > 2) {
        self.liquidBase.frame = b;
        self.liquidEdge.frame = b;
        self.liquidRefract.frame = CGRectMake(0.0, lh * 0.70, lw, lh * 0.30);
        self.liquidSpecular.frame = CGRectMake(0.0, 0.0, MAX(48.0, lw * 0.42), lh * 1.7);
    }
    self.chargeGlow.frame = CGRectMake(14.0, 1.0, MAX(b.size.width - 28.0, 20.0), 3.0);

    // 流光容器与裁切
    self.shineHost.frame = b;
    self.shineMask.frame = b;
    self.shineMask.path = [UIBezierPath bezierPathWithRoundedRect:b
                                                      cornerRadius:kWCCardRadius].CGPath;

    // 背景可能是透明的（玻璃模式），显式给阴影路径，否则阴影会变淡
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:b
                                                        cornerRadius:kWCCardRadius].CGPath;

    [self wc_layoutShine];
}

/// 液态高光的横向漂移，做出「液体在玻璃里走」的感觉
- (void)wc_startLiquidDrift {
    CAGradientLayer *spec = self.liquidSpecular;
    if (!spec || [spec animationForKey:@"liquidDrift"]) return;
    CGFloat w = MAX(60.0, self.bounds.size.width);
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position.x"];
    a.fromValue = @(-w * 0.35);
    a.toValue = @(w * 1.35);
    a.duration = 9.5;
    a.autoreverses = YES;
    a.repeatCount = HUGE_VALF;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [spec addAnimation:a forKey:@"liquidDrift"];
}

/// 流光带尺寸与动画：带宽斜向铺满整张卡片，宽度或高度变化时重建，避免只盖住上半截
- (void)wc_layoutShine {
    CGRect b = self.bounds;
    // 液态玻璃自带折光与流动高光，这里不再叠一条扫光，避免两条白条打架
    NSString *preset = [WCPPrefs stringForKey:kWCThemePreset default:@"default"];
    BOOL liquidPreset = ([preset isEqualToString:@"liquid"] || [preset isEqualToString:@"liquidDark"]);
    BOOL on = [WCPPrefs boolForKey:kWCGlassEffect default:YES]
              && [WCPPrefs boolForKey:kWCGlassShine default:YES]
              && !liquidPreset;
    if (!on || b.size.width < 40.0 || b.size.height < 24.0) {
        self.shineHost.hidden = YES;
        [self.glassShine removeAllAnimations];
        self.shineLastWidth = 0;
        self.shineLastHeight = 0;
        return;
    }
    self.shineHost.hidden = NO;

    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    // 带宽 52% 屏宽；高度取卡片高度的 1.2 倍并居中，斜向渐变才能从顶到底扫满
    CGFloat sw = w * 0.52;
    CGFloat sh = h * 1.2;

    BOOL widthChanged = fabs(self.shineLastWidth - w) >= 1.0;
    BOOL heightChanged = fabs(self.shineLastHeight - h) >= 1.0;
    self.shineLastWidth = w;
    self.shineLastHeight = h;

    if (!widthChanged && !heightChanged && [self.glassShine animationForKey:@"shine"]) {
        return;
    }

    self.glassShine.bounds = CGRectMake(0, 0, sw, sh);
    self.glassShine.position = CGPointMake(-sw, h / 2.0);
    [self.glassShine removeAllAnimations];

    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"position.x"];
    a.fromValue = @(-sw);
    a.toValue = @(w + sw);
    a.duration = 3.0;
    a.repeatCount = HUGE_VALF;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [self.glassShine addAnimation:a forKey:@"shine"];
}

- (void)layoutBorder {
    CGRect inset = CGRectInset(self.bounds, 1, 1);
    if (inset.size.width <= 0 || inset.size.height <= 0) return;
    UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:inset cornerRadius:(kWCCardRadius - 1.0)];
    self.borderLayer.path = p.CGPath;
    self.borderPerimeter = 2 * (inset.size.width + inset.size.height);
    NSString *style = [WCPPrefs stringForKey:kWCBorderStyle default:@"marquee"];
    if ([style isEqualToString:@"flash"]) {
        // 爆闪：整条四边实线，不使用虚线分段
        self.borderLayer.lineDashPattern = nil;
    } else {
        CGFloat arc = self.borderPerimeter * 0.25;
        self.borderLayer.lineDashPattern = @[@(arc), @(self.borderPerimeter - arc)];
    }
}

- (void)layoutArrow {
    // 三角在卡片顶部、偏左对准状态栏时间
    CGFloat cx = self.islandMode ? self.bounds.size.width / 2.0 : self.bounds.size.width / 2.0 - 26;
    CGFloat aw = 16;
    CGFloat ah = 10;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(cx, -ah)];
    [p addLineToPoint:CGPointMake(cx - aw / 2, 0)];
    [p addLineToPoint:CGPointMake(cx + aw / 2, 0)];
    [p closePath];
    self.arrowLayer.path = p.CGPath;
}

- (UILabel *)makeLabel {
    UILabel *l = [[UILabel alloc] init];
    l.translatesAutoresizingMaskIntoConstraints = NO;
    // 单行标签随宽度自动缩小字号，避免不同机型/系统大字体下显示不全
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.7;
    l.lineBreakMode = NSLineBreakByTruncatingTail;
    return l;
}

/// 一个信息格：标签定宽 54pt + 数值自适应，保证冒号竖直对齐
- (UIStackView *)infoCellWithLabel:(UILabel *)lab value:(UILabel *)val {
    UIStackView *c = [[UIStackView alloc] init];
    c.axis = UILayoutConstraintAxisHorizontal;
    c.alignment = UIStackViewAlignmentCenter;
    c.spacing = 0;
    c.translatesAutoresizingMaskIntoConstraints = NO;
    // 标签按自身文字宽度紧贴，不留固定空白；四个标签同为 5 个字，冒号自然上下对齐
    [lab setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [lab setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [val setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [c addArrangedSubview:lab];
    [c addArrangedSubview:val];
    return c;
}

/// 一行两格：等宽排布
- (UIStackView *)infoRowWithCell:(UIStackView *)left right:(UIStackView *)right {
    UIStackView *s = [[UIStackView alloc] init];
    s.axis = UILayoutConstraintAxisHorizontal;
    s.alignment = UIStackViewAlignmentCenter;
    s.distribution = UIStackViewDistributionFillEqually;
    s.spacing = 4;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [s addArrangedSubview:left];
    [s addArrangedSubview:right];
    return s;
}

/// 一行两列：左列靠左、右列靠右，两列等宽
- (UIStackView *)pairRowWithLeft:(UILabel *)left right:(UILabel *)right {
    UIStackView *s = [[UIStackView alloc] init];
    s.axis = UILayoutConstraintAxisHorizontal;
    s.alignment = UIStackViewAlignmentCenter;
    s.distribution = UIStackViewDistributionFillEqually;
    s.spacing = 6;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    left.textAlignment = NSTextAlignmentLeft;
    right.textAlignment = NSTextAlignmentRight;
    [s addArrangedSubview:left];
    [s addArrangedSubview:right];
    return s;
}

- (UIStackView *)columnStack {
    UIStackView *s = [[UIStackView alloc] init];
    s.axis = UILayoutConstraintAxisVertical;
    s.alignment = UIStackViewAlignmentFill;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}

- (void)setupSubviews {
    self.mainStack = [self columnStack];
    self.mainStack.spacing = 7;
    self.mainStack.alignment = UIStackViewAlignmentCenter;
    [self addSubview:self.mainStack];

    UILayoutGuide *g = self.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.mainStack.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [self.mainStack.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:14],
        [self.mainStack.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-14],
        [self.mainStack.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-10],
    ]];

    // 城市名称（日期上方，可留空）
    self.cityLabel = [self makeLabel];
    self.cityLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.cityLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    self.cityLabel.textAlignment = NSTextAlignmentCenter;
    self.cityLabel.adjustsFontSizeToFitWidth = NO;
    [self.mainStack addArrangedSubview:self.cityLabel];

    // 日期
    self.dateLabel = [self makeLabel];
    self.dateLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.dateLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    self.dateLabel.textAlignment = NSTextAlignmentCenter;
    self.dateLabel.numberOfLines = 0;
    self.dateLabel.adjustsFontSizeToFitWidth = YES;
    self.dateLabel.minimumScaleFactor = 0.6;
    self.dateLabel.numberOfLines = 1;
    [self.dateLabel setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.dateLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    // 年月日星期上方：灵动岛音乐条，左亮度模块 / 右音量模块夹在两侧
    self.pillFillMax = 34.0;
    UIControl *bPill = [self wc_buildPill:[UIColor systemYellowColor]
                                     icon:@"sun.max.fill"
                                     fill:&_brightnessFill
                                      pct:&_brightnessPct
                                heightCon:&_brightnessFillH];
    [bPill addTarget:self action:@selector(wc_touchBrightness) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *bPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(wc_panBrightness:)];
    bPan.maximumNumberOfTouches = 1;
    [bPill addGestureRecognizer:bPan];
    self.brightnessPill = bPill;

    UIControl *vPill = [self wc_buildPill:[UIColor systemTealColor]
                                     icon:@"speaker.wave.2.fill"
                                     fill:&_volumeFill
                                      pct:&_volumePct
                                heightCon:&_volumeFillH];
    UIPanGestureRecognizer *vPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(wc_panVolume:)];
    vPan.maximumNumberOfTouches = 1;
    [vPill addGestureRecognizer:vPan];
    self.volumePill = vPill;

    @try {
        [self wc_setupMusicRowWithBrightness:bPill volume:vPill];
    } @catch (NSException *e) {
        NSLog(@"[WeatherClock] music row setup failed: %@", e);
        self.musicRow = nil;
    }
    [self.mainStack addArrangedSubview:self.dateLabel];

    // 农历日期（公历日期下方一行）
    self.lunarLabel = [self makeLabel];
    self.lunarLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.lunarLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    self.lunarLabel.textAlignment = NSTextAlignmentCenter;
    self.lunarLabel.adjustsFontSizeToFitWidth = NO;
    [self.mainStack addArrangedSubview:self.lunarLabel];

    // 时钟
    self.clockLabel = [self makeLabel];
    self.clockLabel.font = [UIFont monospacedDigitSystemFontOfSize:30 weight:UIFontWeightHeavy];
    self.clockLabel.textColor = [UIColor colorWithWhite:0.1 alpha:1];
    self.clockLabel.textAlignment = NSTextAlignmentCenter;
    self.clockLabel.minimumScaleFactor = 0.62;
    [self.mainStack addArrangedSubview:self.clockLabel];

    // 天气区块
    [self setupWeatherBlock];

    // 节假日倒计时（单独一行）
    self.holidayLabel = [self makeLabel];
    self.holidayLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.holidayLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.holidayLabel.textAlignment = NSTextAlignmentCenter;
    self.holidayLabel.numberOfLines = 0;
    [self.mainStack addArrangedSubview:self.holidayLabel];

    // 自定义节日/纪念日倒计时（单独一行）
    self.customHolidayLabel = [self makeLabel];
    self.customHolidayLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.customHolidayLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.customHolidayLabel.textAlignment = NSTextAlignmentCenter;
    self.customHolidayLabel.numberOfLines = 0;
    [self.mainStack addArrangedSubview:self.customHolidayLabel];

    self.customHoliday2Label = [self makeLabel];
    self.customHoliday2Label.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.customHoliday2Label.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.customHoliday2Label.textAlignment = NSTextAlignmentCenter;
    self.customHoliday2Label.numberOfLines = 0;
    [self.mainStack addArrangedSubview:self.customHoliday2Label];

    // 网速（单独一行）
    self.speedLabel = [self makeLabel];
    self.speedLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    self.speedLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.speedLabel.textAlignment = NSTextAlignmentCenter;
    [self.mainStack addArrangedSubview:self.speedLabel];

    // 系统信息：两行两列。每格 =「固定宽度的标签 + 数值」，
    // 标签宽度一致 → 冒号上下严格对齐；四格等宽 → 左右两列也对齐
    self.powerLabel = [self makeLabel];
    self.currentLabel = [self makeLabel];
    self.cycleLabel = [self makeLabel];
    self.batteryLabel = [self makeLabel];
    self.powerValue = [self makeLabel];
    self.currentValue = [self makeLabel];
    self.cycleValue = [self makeLabel];
    self.batteryValue = [self makeLabel];

    UIFont *infoFont = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
    for (UILabel *l in @[self.powerLabel, self.currentLabel, self.cycleLabel, self.batteryLabel,
                         self.powerValue, self.currentValue, self.cycleValue, self.batteryValue]) {
        l.font = infoFont;
        l.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    }
    self.powerLabel.text = @"充电功率：";
    self.currentLabel.text = @"当前电流：";
    self.cycleLabel.text = @"循环次数：";
    self.batteryLabel.text = @"手机温度：";
    for (UILabel *l in @[self.powerLabel, self.currentLabel, self.cycleLabel, self.batteryLabel]) {
        l.textAlignment = NSTextAlignmentLeft;
    }

    self.powerCell = [self infoCellWithLabel:self.powerLabel value:self.powerValue];
    // 充电功率整体左移半格（约半个字宽），右侧「当前电流」保持不动
    self.powerCell.transform = CGAffineTransformMakeTranslation(-5.5, 0);
    self.currentCell = [self infoCellWithLabel:self.currentLabel value:self.currentValue];
    self.cycleCell = [self infoCellWithLabel:self.cycleLabel value:self.cycleValue];
    self.batteryCell = [self infoCellWithLabel:self.batteryLabel value:self.batteryValue];

    self.infoRowStack = [self infoRowWithCell:self.powerCell right:self.currentCell];
    [self.mainStack addArrangedSubview:self.infoRowStack];

    self.cycleRowStack = [self infoRowWithCell:self.cycleCell right:self.batteryCell];
    [self.mainStack addArrangedSubview:self.cycleRowStack];

    // 充电剩余时间（仅充电时显示）
    self.chargeETALabel = [self makeLabel];
    self.chargeETALabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
    self.chargeETALabel.textColor = [UIColor systemGreenColor];
    self.chargeETALabel.textAlignment = NSTextAlignmentCenter;
    self.chargeETALabel.hidden = YES;
    [self.mainStack addArrangedSubview:self.chargeETALabel];

    // 底部行：开机时长靠左、更新时间靠右
    self.bottomStack = [[UIStackView alloc] init];
    self.bottomStack.axis = UILayoutConstraintAxisHorizontal;
    self.bottomStack.alignment = UIStackViewAlignmentCenter;
    self.bottomStack.distribution = UIStackViewDistributionFill;
    self.bottomStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.mainStack addArrangedSubview:self.bottomStack];

    self.uptimeLabel = [self makeLabel];
    self.uptimeLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.uptimeLabel.textColor = [UIColor colorWithWhite:0.4 alpha:1];
    self.uptimeLabel.textAlignment = NSTextAlignmentLeft;
    [self.bottomStack addArrangedSubview:self.uptimeLabel];

    UIView *spacer = [UIView new];
    spacer.translatesAutoresizingMaskIntoConstraints = NO;
    [spacer setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.bottomStack addArrangedSubview:spacer];

    self.updateLabel = [self makeLabel];
    self.updateLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    self.updateLabel.textColor = [UIColor colorWithWhite:0.55 alpha:1];
    self.updateLabel.textAlignment = NSTextAlignmentRight;
    [self.bottomStack addArrangedSubview:self.updateLabel];

    // 设备状态：闹钟 / 低电量模式 / 个人热点（有内容才显示）
    self.statusLabel = [self makeLabel];
    self.statusLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
    self.statusLabel.textColor = [UIColor systemOrangeColor];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.hidden = YES;
    [self.mainStack addArrangedSubview:self.statusLabel];

    // 存储 / 内存剩余
    self.resourceLabel = [self makeLabel];
    self.resourceLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
    self.resourceLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    self.resourceLabel.textAlignment = NSTextAlignmentCenter;
    self.resourceLabel.hidden = YES;
    [self.mainStack addArrangedSubview:self.resourceLabel];

    // 最底部一行：机型 · iOS 版本（设置里可手填，留空自动读取）
    self.deviceInfoLabel = [self makeLabel];
    self.deviceInfoLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    self.deviceInfoLabel.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    self.deviceInfoLabel.textAlignment = NSTextAlignmentCenter;
    self.deviceInfoLabel.hidden = YES;
    [self.mainStack addArrangedSubview:self.deviceInfoLabel];

    [self setupDividers];
    [self applyConstraints];
}

/// 卡片内的天气氛围动效层 + 底部充电曲线小图
- (void)wc_setupFXAndChart {
    self.powerSamples = [NSMutableArray array];
    self.noChargeTicks = 0;

    self.fxView = [[WCWeatherFXView alloc] initWithFrame:CGRectZero];
    self.fxView.translatesAutoresizingMaskIntoConstraints = NO;
    self.fxView.hidden = NO;
    [self insertSubview:self.fxView belowSubview:self.mainStack];
    [NSLayoutConstraint activateConstraints:@[
        [self.fxView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.fxView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.fxView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.fxView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
    ]];

    UIView *box = [[UIView alloc] initWithFrame:CGRectZero];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    box.userInteractionEnabled = NO;
    box.hidden = YES;
    self.chartBox = box;

    CAShapeLayer *fill = [CAShapeLayer layer];
    fill.fillColor = [[UIColor systemGreenColor] colorWithAlphaComponent:0.16].CGColor;
    fill.strokeColor = [UIColor clearColor].CGColor;
    [box.layer addSublayer:fill];
    self.chartFill = fill;

    CAShapeLayer *line = [CAShapeLayer layer];
    line.fillColor = [UIColor clearColor].CGColor;
    line.strokeColor = [[UIColor systemGreenColor] colorWithAlphaComponent:0.92].CGColor;
    line.lineWidth = 1.7;
    line.lineJoin = kCALineJoinRound;
    line.lineCap = kCALineCapRound;
    [box.layer addSublayer:line];
    self.chartLine = line;

    UILabel *peak = [[UILabel alloc] initWithFrame:CGRectZero];
    peak.font = [UIFont monospacedDigitSystemFontOfSize:9 weight:UIFontWeightMedium];
    peak.textAlignment = NSTextAlignmentRight;
    peak.textColor = [[UIColor systemGreenColor] colorWithAlphaComponent:0.85];
    peak.userInteractionEnabled = NO;
    peak.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:peak];
    self.chartPeak = peak;
    [NSLayoutConstraint activateConstraints:@[
        [peak.topAnchor constraintEqualToAnchor:box.topAnchor],
        [peak.leadingAnchor constraintEqualToAnchor:box.leadingAnchor],
        [peak.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
        [peak.heightAnchor constraintEqualToConstant:12.0],
    ]];

    [self.mainStack addArrangedSubview:box];
    [NSLayoutConstraint activateConstraints:@[
        [box.widthAnchor constraintEqualToAnchor:self.mainStack.widthAnchor],
        [box.heightAnchor constraintEqualToConstant:36.0],
    ]];
}

/// 每秒采样充电功率，滚存最近 90 个点
- (void)wc_sampleChargeChart {
    if (!self.chartBox) return;
    BOOL on = [WCPPrefs boolForKey:kWCChargeChart default:YES];
    if (!on) {
        self.chartBox.hidden = YES;
        [self.powerSamples removeAllObjects];
        return;
    }
    BOOL charging = NO;
    double w = NAN;
    @try {
        BatteryInfo *bi = [BatteryInfo shared];
        charging = [bi isCharging];
        if (charging) w = [bi chargingPowerW];
    } @catch (NSException *e) {
        charging = NO;
    }
    BOOL usable = charging && (w == w) && w >= 0.2;
    if (!usable) {
        if (!charging) {
            self.noChargeTicks += 1;
            // 拔电 4 分钟后清空，下次插电重新积累
            if (self.noChargeTicks > 240) [self.powerSamples removeAllObjects];
        }
        self.chartBox.hidden = self.powerSamples.count < 3;
        return;
    }
    self.noChargeTicks = 0;
    [self.powerSamples addObject:@(w)];
    while (self.powerSamples.count > 90) [self.powerSamples removeObjectAtIndex:0];
    BOOL show = (self.powerSamples.count >= 3);
    self.chartBox.hidden = !show;
    if (show) [self wc_redrawChargeChart];
}

- (void)wc_redrawChargeChart {
    CGRect b = self.chartBox.bounds;
    if (b.size.width < 24 || b.size.height < 12 || self.powerSamples.count < 2) return;

    NSInteger n = (NSInteger)self.powerSamples.count;
    double maxV = 0, minV = 1e9, lastV = 0;
    for (NSNumber *num in self.powerSamples) {
        double v = num.doubleValue;
        if (v > maxV) maxV = v;
        if (v < minV) minV = v;
        lastV = v;
    }
    if (maxV < 1.0) maxV = 1.0;
    if (minV > maxV) minV = maxV;
    double span = MAX(1.0, maxV - minV);

    CGFloat top = 12.0, bottom = b.size.height - 3.0;
    CGFloat usable = MAX(6.0, bottom - top);
    CGFloat step = b.size.width / (CGFloat)MAX(1, n - 1);

    UIBezierPath *line = [UIBezierPath bezierPath];
    for (NSInteger i = 0; i < n; i++) {
        double v = [self.powerSamples[(NSUInteger)i] doubleValue];
        CGFloat norm = (CGFloat)((v - minV) / span);
        norm = 0.10 + norm * 0.82;
        CGPoint p = CGPointMake(step * (CGFloat)i, bottom - norm * usable);
        if (i == 0) [line moveToPoint:p];
        else [line addLineToPoint:p];
    }

    UIBezierPath *area = [line copy];
    [area addLineToPoint:CGPointMake(b.size.width, bottom)];
    [area addLineToPoint:CGPointMake(0.0, bottom)];
    [area closePath];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.chartLine.frame = b;
    self.chartFill.frame = b;
    self.chartLine.path = line.CGPath;
    self.chartFill.path = area.CGPath;
    [CATransaction commit];

    self.chartPeak.text = [NSString stringWithFormat:@"近 %ld 秒 · 峰值 %.1fW · 当前 %.1fW",
                           (long)n, maxV, lastV];
}

- (void)setupWeatherBlock {
    self.forecastWeekLabels = [NSMutableArray array];
    self.forecastCondLabels = [NSMutableArray array];
    self.forecastTempLabels = [NSMutableArray array];

    self.weatherContainer = [self columnStack];
    self.weatherContainer.spacing = 5;

    self.weatherNowLabel = [self makeLabel];
    self.weatherNowLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.weatherNowLabel.textColor = [UIColor colorWithWhite:0.25 alpha:1];
    self.weatherNowLabel.textAlignment = NSTextAlignmentCenter;
    [self.weatherContainer addArrangedSubview:self.weatherNowLabel];

    self.aqiLabel = [self makeLabel];
    self.aqiLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    self.aqiLabel.textColor = [UIColor colorWithWhite:0.35 alpha:1];
    self.aqiLabel.textAlignment = NSTextAlignmentCenter;
    self.aqiLabel.hidden = YES;
    [self.weatherContainer addArrangedSubview:self.aqiLabel];

    self.forecastStack = [[UIStackView alloc] init];
    self.forecastStack.axis = UILayoutConstraintAxisHorizontal;
    self.forecastStack.distribution = UIStackViewDistributionFillEqually;
    self.forecastStack.alignment = UIStackViewAlignmentCenter;
    self.forecastStack.spacing = 6;
    self.forecastStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.forecastStack addArrangedSubview:[self makeDayColumn]];
    [self.forecastStack addArrangedSubview:[self makeDayColumn]];
    [self.forecastStack addArrangedSubview:[self makeDayColumn]];
    [self.weatherContainer addArrangedSubview:self.forecastStack];

    self.dressLabel = [self makeLabel];
    self.dressLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    self.dressLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    self.dressLabel.textAlignment = NSTextAlignmentCenter;
    self.dressLabel.numberOfLines = 0;
    self.dressLabel.adjustsFontSizeToFitWidth = NO;
    [self.weatherContainer addArrangedSubview:self.dressLabel];

    // 日出日落（有数据才显示，双击天气行可手动刷新）
    self.sunLabel = [self makeLabel];
    self.sunLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
    self.sunLabel.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    self.sunLabel.textAlignment = NSTextAlignmentCenter;
    self.sunLabel.numberOfLines = 1;
    self.sunLabel.adjustsFontSizeToFitWidth = YES;
    self.sunLabel.minimumScaleFactor = 0.75;
    self.sunLabel.hidden = YES;
    [self.weatherContainer addArrangedSubview:self.sunLabel];

    // 未来一小时降雨提醒（有雨才显示）
    self.rainLabel = [self makeLabel];
    self.rainLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    self.rainLabel.textColor = [UIColor systemBlueColor];
    self.rainLabel.textAlignment = NSTextAlignmentCenter;
    self.rainLabel.numberOfLines = 1;
    self.rainLabel.adjustsFontSizeToFitWidth = YES;
    self.rainLabel.minimumScaleFactor = 0.7;
    self.rainLabel.hidden = YES;
    [self.weatherContainer addArrangedSubview:self.rainLabel];

    [self.mainStack addArrangedSubview:self.weatherContainer];

    // 双击天气区：手动刷新（tag 供 Tweak 侧放行触摸）
    self.weatherContainer.tag = 9902;
    self.weatherContainer.userInteractionEnabled = YES;
    UITapGestureRecognizer *dblTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                            action:@selector(wc_manualRefreshWeather)];
    dblTap.numberOfTapsRequired = 2;
    [self.weatherContainer addGestureRecognizer:dblTap];
}

- (UIView *)makeDayColumn {
    UIStackView *col = [self columnStack];
    col.spacing = 2;

    UILabel *week = [self makeLabel];
    week.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    week.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    week.textAlignment = NSTextAlignmentCenter;
    [col addArrangedSubview:week];

    UILabel *cond = [self makeLabel];
    cond.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    cond.textColor = [UIColor colorWithWhite:0.2 alpha:1];
    cond.textAlignment = NSTextAlignmentCenter;
    [col addArrangedSubview:cond];

    UILabel *temp = [self makeLabel];
    temp.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    temp.textColor = [UIColor colorWithWhite:0.45 alpha:1];
    temp.textAlignment = NSTextAlignmentCenter;
    [col addArrangedSubview:temp];

    [self.forecastWeekLabels addObject:week];
    [self.forecastCondLabels addObject:cond];
    [self.forecastTempLabels addObject:temp];
    return col;
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    if (previous && previous.userInterfaceStyle != self.traitCollection.userInterfaceStyle) {
        [self applyThemeColors];
    }
}

- (void)applyThemeColors {
    BOOL custom = [WCPPrefs boolForKey:kWCCustomColor default:NO];
    // 默认配色跟随系统深浅色：浅色白卡黑字，深色深底白字
    UIColor *defaultBg = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        if (t.userInterfaceStyle == UIUserInterfaceStyleDark) return [UIColor colorWithWhite:0.10 alpha:1];
        return [UIColor colorWithWhite:0.965 alpha:1];
    }];
    UIColor *defaultTxt = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        if (t.userInterfaceStyle == UIUserInterfaceStyleDark) return [UIColor colorWithWhite:0.96 alpha:1];
        return [UIColor colorWithWhite:0.10 alpha:1];
    }];
    UIColor *bg = defaultBg;
    UIColor *txt = defaultTxt;
    if (custom) {
        bg = [self wc_colorFromHex:[WCPPrefs stringForKey:kWCCardBgColor default:@""] default:defaultBg];
        txt = [self wc_colorFromHex:[WCPPrefs stringForKey:kWCCardTextColor default:@""] default:defaultTxt];
    }

    // 主题预设优先于自定义配色（选了预设就用预设，选「跟随系统」才走上面的自定义）
    NSString *preset = [WCPPrefs stringForKey:kWCThemePreset default:@"default"];
    if (preset.length && ![preset isEqualToString:@"default"]) {
        NSString *pb = nil, *pt = nil;
        if ([preset isEqualToString:@"white"]) {
            pb = @"#FFFFFF"; pt = @"#111111";
        } else if ([preset isEqualToString:@"gray"]) {
            pb = @"#1C1C1E"; pt = @"#F2F2F7";
        } else if ([preset isEqualToString:@"morandi"]) {
            pb = @"#EFE9E3"; pt = @"#4A4340";
        } else if ([preset isEqualToString:@"black"]) {
            pb = @"#000000"; pt = @"#FFFFFF";
        } else if ([preset isEqualToString:@"beige"]) {
            pb = @"#F7F1E3"; pt = @"#3E3A33";
        } else if ([preset isEqualToString:@"liquid"]) {
            pb = @"#F3F7FC"; pt = @"#12151A";
        } else if ([preset isEqualToString:@"liquidDark"]) {
            pb = @"#0B0D11"; pt = @"#F5F8FC";
        }
        if (pb && pt) {
            bg = [self wc_colorFromHex:pb default:defaultBg];
            txt = [self wc_colorFromHex:pt default:defaultTxt];
        }
    }
    // 时段自动换肤：在最终底色上再叠一层时段色调（只动背景，文字色不变，保证对比度）
    if ([WCPPrefs boolForKey:kWCTimeTheme default:YES]) {
        NSInteger hour = [[NSCalendar currentCalendar] components:NSCalendarUnitHour
                                                          fromDate:[NSDate date]].hour;
        CGFloat strength = [WCPPrefs doubleForKey:kWCTimeThemeStrength default:60.0] / 100.0;
        bg = wc_timeTintedColor(bg, hour, strength);
    }

    CGFloat alpha = [self bgAlpha];
    BOOL glassOn = [WCPPrefs boolForKey:kWCGlassEffect default:YES];
    BOOL liquid = ([preset isEqualToString:@"liquid"] || [preset isEqualToString:@"liquidDark"]);
    if (liquid) glassOn = YES;   // 液态玻璃本身就是玻璃，不等同于普通毛玻璃开关
    self.backgroundColor = [UIColor clearColor];
    if (liquid) {
        // 液态玻璃：底色压得很淡，让「折光 + 聚光 + 流动高光」说话
        BOOL dk = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
        CGFloat tintA = dk ? 0.34 : 0.40;
        self.glassTint.backgroundColor = [bg colorWithAlphaComponent:tintA];
        self.arrowLayer.fillColor = [bg colorWithAlphaComponent:MAX(0.78, tintA)].CGColor;
    } else if (glassOn) {
        // 雾面玻璃：半透明主题色，后面的壁纸/App 直接透过来（可见但不刺眼）
        CGFloat tintA = MAX(0.55, MIN(0.92, 0.40 + alpha * 0.42));
        self.glassTint.backgroundColor = [bg colorWithAlphaComponent:tintA];
        self.arrowLayer.fillColor = [bg colorWithAlphaComponent:MAX(0.80, tintA)].CGColor;
    } else {
        // 关掉玻璃就是实底，完全挡背景
        self.glassTint.backgroundColor = [bg colorWithAlphaComponent:MAX(0.96, alpha)];
        self.arrowLayer.fillColor = bg.CGColor;
    }
    self.glassHighlight.hidden = NO;

    // 液态玻璃四层：浅色玻璃用白系折光，深色玻璃用低强度白边
    BOOL dkLiquid = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    self.liquidBase.hidden = !liquid;
    self.liquidEdge.hidden = !liquid;
    self.liquidRefract.hidden = !liquid;
    self.liquidSpecular.hidden = !liquid;
    if (liquid) {
        CGFloat hi = dkLiquid ? 0.5 : 1.0;
        self.liquidBase.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.30 * hi].CGColor,
                                   (id)[UIColor colorWithWhite:1.0 alpha:0.12 * hi].CGColor,
                                   (id)[UIColor colorWithWhite:1.0 alpha:0.24 * hi].CGColor];
        self.liquidEdge.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.58 * hi].CGColor,
                                   (id)[UIColor colorWithWhite:1.0 alpha:0.12 * hi].CGColor,
                                   (id)[UIColor clearColor].CGColor];
        self.liquidRefract.colors = @[(id)[UIColor clearColor].CGColor,
                                      (id)[UIColor colorWithWhite:1.0 alpha:0.22 * hi].CGColor];
        self.liquidSpecular.colors = @[(id)[UIColor clearColor].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.20 * hi].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
                                       (id)[UIColor clearColor].CGColor];
        // 液态的基础色块上再压一层深色，避免纯白底在暗色壁纸上「发光」
        if (dkLiquid) {
            self.liquidBase.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.10].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.04].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.09].CGColor];
        }
        [self wc_startLiquidDrift];
    }

    // 镜面描边：浅色下白得亮、深色下压低，避免发灰
    BOOL darkMode = (self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
    [self.fxView setDarkMode:darkMode];
    if (darkMode) {
        self.strokeGradient.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.58].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.10].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.34].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.06].CGColor];
    } else {
        self.strokeGradient.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:0.82].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.24].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.52].CGColor,
                                       (id)[UIColor colorWithWhite:1.0 alpha:0.14].CGColor];
    }
    self.innerRing.strokeColor =
        [UIColor colorWithWhite:1.0 alpha:(darkMode ? 0.10 : 0.20)].CGColor;
    [self wc_layoutShine];
    self.textColor = txt;

    // 富文本（前置天气图标）不吃 textColor，按新主题重建一次
    if (self.weatherLineText.length && self.weatherSymbolName.length) {
        self.weatherNowLabel.attributedText = wc_textWithIcon(self.weatherSymbolName,
                                                             txt,
                                                             self.weatherLineText,
                                                             self.weatherNowLabel.font);
    }

    self.clockLabel.textColor = txt;
    self.weatherNowLabel.textColor = txt;

    UIColor *sub = [txt colorWithAlphaComponent:0.7];
    UIColor *weak = [txt colorWithAlphaComponent:0.55];
    self.dateLabel.textColor = sub;
    self.cityLabel.textColor = weak;
    self.lunarLabel.textColor = weak;
    self.speedLabel.textColor = sub;
    self.holidayLabel.textColor = sub;
    self.customHolidayLabel.textColor = sub;
    self.customHoliday2Label.textColor = sub;
    self.powerLabel.textColor = sub;
    self.batteryLabel.textColor = sub;
    self.cycleLabel.textColor = sub;
    self.currentLabel.textColor = sub;
    self.powerValue.textColor = sub;
    self.currentValue.textColor = sub;
    self.cycleValue.textColor = sub;
    self.batteryValue.textColor = sub;
    self.speedLabel.textColor = sub;
    self.uptimeLabel.textColor = sub;
    self.updateLabel.textColor = weak;
    self.deviceInfoLabel.textColor = weak;
    self.dressLabel.textColor = weak;
    self.sunLabel.textColor = weak;
    self.resourceLabel.textColor = weak;
    for (UILabel *l in self.forecastWeekLabels) l.textColor = weak;
    for (UILabel *l in self.forecastCondLabels) l.textColor = txt;
    for (UILabel *l in self.forecastTempLabels) l.textColor = sub;
    for (UIView *d in self.dividers) d.backgroundColor = weak;
}

/// 解析 #RGB / #RRGGBB hex 颜色，失败回退默认色
- (UIColor *)wc_colorFromHex:(NSString *)hex default:(UIColor *)def {
    if (!hex.length) return def;
    NSScanner *sc = [NSScanner scannerWithString:hex];
    [sc scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@"#"] intoString:nil];
    unsigned int rgb = 0;
    if (![sc scanHexInt:&rgb]) return def;
    CGFloat r = ((rgb >> 16) & 0xff) / 255.0;
    CGFloat g = ((rgb >> 8) & 0xff) / 255.0;
    CGFloat b = (rgb & 0xff) / 255.0;
    return [UIColor colorWithRed:r green:g blue:b alpha:1];
}

/// 背景透明度：滑块 0-100（百分比），回主线程数值区间并换算为 0~1
- (CGFloat)bgAlpha {
    NSNumber *n = [[WCPPrefs defaults] objectForKey:kWCCardBgAlpha];
    double v = n ? n.doubleValue : 100.0;
    if (v < 0) v = 0;
    if (v > 100) v = 100;
    return v / 100.0;
}

- (void)applyConstraints {
    // 底部行撑满卡片宽度：开机靠左、更新靠右
    [self.bottomStack.leadingAnchor constraintEqualToAnchor:self.layoutMarginsGuide.leadingAnchor].active = YES;
    [self.bottomStack.trailingAnchor constraintEqualToAnchor:self.layoutMarginsGuide.trailingAnchor].active = YES;
}

/// 为主 stack 每个可见行的底部生成一条分隔横线（开关控制显隐）
- (void)setupDividers {
    self.dividers = [NSMutableArray array];
    self.dividerOwners = [NSMutableArray array];
    NSArray<UIView *> *subs = self.mainStack.arrangedSubviews;
    for (NSInteger i = 0; i < (NSInteger)subs.count - 1; i++) {
        UIView *v = subs[i];
        UIView *d = [UIView new];
        d.translatesAutoresizingMaskIntoConstraints = NO;
        d.backgroundColor = [UIColor colorWithWhite:0.85 alpha:1];
        [self addSubview:d];
        [NSLayoutConstraint activateConstraints:@[
            [d.leadingAnchor constraintEqualToAnchor:self.layoutMarginsGuide.leadingAnchor],
            [d.trailingAnchor constraintEqualToAnchor:self.layoutMarginsGuide.trailingAnchor],
            [d.bottomAnchor constraintEqualToAnchor:v.bottomAnchor],
            [d.heightAnchor constraintEqualToConstant:0.5],
        ]];
        [self.dividers addObject:d];
        [self.dividerOwners addObject:v];
    }
}

/// 边框特效：样式爆闪/跑马灯可选；颜色七彩循环或自定义；开关控制显隐
- (void)applyBorderEffect {
    BOOL on = [WCPPrefs boolForKey:kWCBorderEffect default:NO];
    if (!on) {
        self.borderLayer.hidden = YES;
        [self.borderLayer removeAllAnimations];
        return;
    }
    NSString *style = [WCPPrefs stringForKey:kWCBorderStyle default:@"marquee"];
    NSString *colorMode = [WCPPrefs stringForKey:kWCBorderColorMode default:@"rainbow"];
    BOOL rainbow = [colorMode isEqualToString:@"rainbow"];

    if (!rainbow) {
        NSString *hex = [WCPPrefs stringForKey:kWCBorderColor default:@""];
        UIColor *border = [self wc_colorFromHex:hex default:self.textColor];
        self.borderLayer.strokeColor = border.CGColor;
    } else {
        self.borderLayer.strokeColor = [UIColor colorWithRed:1.0 green:0.231 blue:0.188 alpha:1.0].CGColor;
    }
    self.borderLayer.hidden = NO;
    [self.borderLayer removeAllAnimations];

    if ([style isEqualToString:@"flash"]) {
        // 爆闪：整条四边实线，整体同步一亮一灭（不做分段虚线）
        self.borderLayer.lineDashPattern = nil;
        self.borderLayer.opacity = 1.0;
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @1.0;
        a.toValue = @0.2;
        a.duration = 0.55;
        a.repeatCount = INFINITY;
        a.autoreverses = YES;
        [self.borderLayer addAnimation:a forKey:@"borderFlash"];
    } else {
        // 跑马灯：dash 段沿边框循环转圈
        CGFloat arc = self.borderPerimeter * 0.25;
        self.borderLayer.lineDashPattern = @[@(arc), @(self.borderPerimeter - arc)];
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"lineDashPhase"];
        anim.fromValue = @0;
        anim.toValue = @(-self.borderPerimeter);
        anim.duration = 2.4;
        anim.repeatCount = INFINITY;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        [self.borderLayer addAnimation:anim forKey:@"borderSpin"];
    }

    // 七彩：边框颜色按红橙黄绿青蓝紫循环
    if (rainbow) {
        NSArray *rainbowHex = @[@"FF3B30", @"FF9500", @"FFCC00", @"34C759", @"5AC8FA", @"007AFF", @"AF52DE"];
        NSMutableArray *colors = [NSMutableArray array];
        for (NSString *h in rainbowHex) {
            UIColor *c = [self wc_colorFromHex:h default:self.textColor];
            [colors addObject:(id)c.CGColor];
        }
        CAKeyframeAnimation *ca = [CAKeyframeAnimation animationWithKeyPath:@"strokeColor"];
        ca.values = colors;
        ca.duration = 4.0;
        ca.repeatCount = INFINITY;
        [self.borderLayer addAnimation:ca forKey:@"borderRainbow"];
    }
}

#pragma mark - 数据刷新

- (void)setCurrentCondition:(WCCurrentCondition *)condition {
    _condition = condition;
    [self refreshPreferences];
}

- (void)refreshWeather {
    WCCurrentCondition *c = self.condition;
    if (!c) {
        [self.fxView setConditionText:nil];
        self.weatherNowLabel.text = @"天气获取中…";
        self.forecastStack.hidden = YES;
        self.dressLabel.hidden = YES;
        return;
    }

    BOOL valid = c.conditionText.length && ![c.conditionText isEqualToString:@"--"];
    if (valid) {
        NSString *line = [NSString stringWithFormat:@"%@  %ld°  体感%ld°  %@",
                          c.locationName, (long)c.tempC, (long)c.feelsLikeC, c.conditionText];
        self.weatherLineText = line;
        self.weatherSymbolName = wc_weatherSymbol(c.conditionText);
        self.weatherNowLabel.attributedText = wc_textWithIcon(self.weatherSymbolName,
                                                             self.textColor,
                                                             line,
                                                             self.weatherNowLabel.font);
    } else {
        self.weatherLineText = nil;
        self.weatherSymbolName = nil;
        self.weatherNowLabel.attributedText = nil;
        self.weatherNowLabel.text = @"天气暂不可用";
    }

    // 空气质量行：只在开关打开且拿到数值时显示
    [self.fxView setConditionText:(valid ? c.conditionText : nil)];

    BOOL showAQI = [WCPPrefs boolForKey:kWCShowAQI default:NO];
    if (showAQI && valid && c.aqi > 0) {
        NSString *level = c.aqiLevel.length && ![c.aqiLevel isEqualToString:@"--"] ? c.aqiLevel : @"";
        self.aqiLabel.text = level.length ? [NSString stringWithFormat:@"空气质量 %ld  %@", (long)c.aqi, level]
                                         : [NSString stringWithFormat:@"空气质量 %ld", (long)c.aqi];
        self.aqiLabel.textColor = wc_aqiColor(c.aqi);
        self.aqiLabel.hidden = NO;
    } else {
        self.aqiLabel.hidden = YES;
    }

    NSArray<WCDayForecast *> *days = c.forecasts;
    BOOL showForecast = [WCPPrefs boolForKey:kWCShowForecast default:YES];
    NSArray *dayPrefix = @[@"今天", @"明天", @"后天"];

    // ★ 改动3：接通 kWCForecastDays（原先这个设置项是死的，选「1 天」没反应）
    NSInteger wantDays = [WCPPrefs integerForKey:kWCForecastDays default:3];
    if (wantDays < 1) wantDays = 1;
    if (wantDays > 3) wantDays = 3;
    NSInteger shownDays = MIN((NSInteger)days.count, wantDays);

    self.forecastStack.hidden = !showForecast || shownDays == 0;
    for (NSInteger i = 0; i < self.forecastWeekLabels.count; i++) {
        UILabel *week = self.forecastWeekLabels[i];
        UILabel *cond = self.forecastCondLabels[i];
        UILabel *temp = self.forecastTempLabels[i];
        if (i < shownDays) {
            WCDayForecast *d = days[i];
            week.hidden = NO; cond.hidden = NO; temp.hidden = NO;
            week.text = i < dayPrefix.count ? dayPrefix[i] : d.weekday;

            // 降水概率 ≥30% 时在天气词后面挂个百分比，比单独开一行省空间
            NSString *condText = d.conditionText ?: @"--";
            if (d.precipProb >= 30) {
                condText = [NSString stringWithFormat:@"%@ %ld%%", condText, (long)d.precipProb];
            }
            cond.text = condText;
            temp.text = [NSString stringWithFormat:@"%ld~%ld°", (long)d.lowC, (long)d.highC];
        } else {
            week.hidden = YES; cond.hidden = YES; temp.hidden = YES;
        }
    }

    self.dressLabel.hidden = (c.dressTip.length == 0);
    self.dressLabel.text = c.dressTip;

    // 日出日落：接口本身就带（d1/itboy/苹果源都在同一份数据里），
    // ★ 改动4：删掉原来的全局 WCSunCache。那个缓存用 standardUserDefaults、
    //   还不校验城市，会把上一个城市的日落拿来用（朔州显示广州的日落）。
    //   现在只信当前 condition，取不到就灰字提示，绝不串城市。
    BOOL sunOn = [WCPPrefs boolForKey:kWCShowSunTime default:YES];
    NSString *rise = c.sunrise, *set = c.sunset;
    if (sunOn && !self.compactMode && !self.weatherContainer.hidden) {
        if (rise.length && set.length) {
            self.sunLabel.text = [NSString stringWithFormat:@"日出 %@ · 日落 %@", rise, set];
        } else {
            self.sunLabel.text = @"日出日落暂无";
        }
        self.sunLabel.hidden = NO;
    } else {
        self.sunLabel.hidden = YES;
    }
}

#pragma mark - 灵动岛音乐条

/// 日期下方那条：左亮度 / 中间音乐岛（专辑图转圈 + 歌名 + 歌词扫光 + 节奏）/ 右音量
- (void)wc_setupMusicRowWithBrightness:(UIControl *)bPill volume:(UIControl *)vPill {
    UIView *pill = [[UIView alloc] init];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = [UIColor colorWithWhite:0.05 alpha:0.94];
    pill.layer.cornerRadius = 23.0;
    pill.layer.masksToBounds = YES;
    pill.tag = 9901;   // 音乐条标记：Tweak 侧据此不把点击当成「点卡片收起」
    self.musicPill = pill;

    UIImageView *art = [[UIImageView alloc] init];
    art.translatesAutoresizingMaskIntoConstraints = NO;
    art.contentMode = UIViewContentModeScaleAspectFill;
    art.clipsToBounds = YES;
    art.layer.cornerRadius = 16.0;
    art.backgroundColor = [UIColor colorWithWhite:0.20 alpha:1];
    UIImage *ph = [UIImage systemImageNamed:@"music.note"];
    if (ph) art.image = [ph imageWithTintColor:[UIColor colorWithWhite:0.95 alpha:0.85] renderingMode:UIImageRenderingModeAlwaysOriginal];
    [pill addSubview:art];
    self.artView = art;

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    title.textColor = [UIColor colorWithWhite:0.97 alpha:1];
    title.textAlignment = NSTextAlignmentCenter;
    title.numberOfLines = 1;
    title.adjustsFontSizeToFitWidth = YES;
    title.minimumScaleFactor = 0.55;
    [pill addSubview:title];
    self.songTitleLabel = title;

    UIView *lyricBox = [[UIView alloc] init];
    lyricBox.translatesAutoresizingMaskIntoConstraints = NO;
    lyricBox.clipsToBounds = YES;
    [pill addSubview:lyricBox];
    self.lyricBox = lyricBox;

    UILabel *base = [[UILabel alloc] init];
    base.translatesAutoresizingMaskIntoConstraints = NO;
    base.font = [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    base.textColor = [UIColor colorWithWhite:1.0 alpha:0.36];
    base.textAlignment = NSTextAlignmentCenter;
    base.numberOfLines = 1;
    base.adjustsFontSizeToFitWidth = YES;
    base.minimumScaleFactor = 0.55;
    [lyricBox addSubview:base];
    self.lyricBaseLabel = base;

    UIView *clip = [[UIView alloc] init];
    clip.translatesAutoresizingMaskIntoConstraints = NO;
    clip.clipsToBounds = YES;
    [lyricBox addSubview:clip];
    self.lyricHiClip = clip;

    UILabel *hi = [[UILabel alloc] init];
    hi.translatesAutoresizingMaskIntoConstraints = NO;
    hi.font = [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    hi.textColor = [UIColor systemYellowColor];
    hi.textAlignment = NSTextAlignmentCenter;
    hi.numberOfLines = 1;
    hi.adjustsFontSizeToFitWidth = YES;
    hi.minimumScaleFactor = 0.55;
    [clip addSubview:hi];
    self.lyricHiLabel = hi;

    // 右侧节奏柱
    UIStackView *wave = [[UIStackView alloc] init];
    wave.translatesAutoresizingMaskIntoConstraints = NO;
    wave.axis = UILayoutConstraintAxisHorizontal;
    wave.alignment = UIStackViewAlignmentCenter;
    wave.spacing = 2.5;
    NSMutableArray<UIView *> *bars = [NSMutableArray array];
    for (NSInteger i = 0; i < 4; i++) {
        UIView *bar = [[UIView alloc] init];
        bar.translatesAutoresizingMaskIntoConstraints = NO;
        bar.backgroundColor = [UIColor colorWithWhite:0.96 alpha:0.8];
        bar.layer.cornerRadius = 1.25;
        [bar.widthAnchor constraintEqualToConstant:2.5].active = YES;
        [bar.heightAnchor constraintEqualToConstant:(6 + i * 2.2)].active = YES;
        [wave addArrangedSubview:bar];
        [bars addObject:bar];
    }
    [pill addSubview:wave];
    self.waveBars = bars;

    // 点专辑图：播放 / 暂停；左滑上一首、右滑下一首；长按：切简约模式
    art.userInteractionEnabled = YES;
    UITapGestureRecognizer *artTap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                            action:@selector(wc_togglePlayPause)];
    [art addGestureRecognizer:artTap];

    // 左滑 = 上一首，右滑 = 下一首
    UISwipeGestureRecognizer *swPrev = [[UISwipeGestureRecognizer alloc] initWithTarget:self
                                                                                 action:@selector(wc_swipePrev:)];
    swPrev.direction = UISwipeGestureRecognizerDirectionLeft;
    [pill addGestureRecognizer:swPrev];

    UISwipeGestureRecognizer *swNext = [[UISwipeGestureRecognizer alloc] initWithTarget:self
                                                                                action:@selector(wc_swipeNext:)];
    swNext.direction = UISwipeGestureRecognizerDirectionRight;
    [pill addGestureRecognizer:swNext];

    UILongPressGestureRecognizer *pillLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                         action:@selector(wc_toggleCompact)];
    pillLP.minimumPressDuration = 0.6;
    pillLP.cancelsTouchesInView = NO;
    [pill addGestureRecognizer:pillLP];

    NSLayoutConstraint *clipW = [clip.widthAnchor constraintEqualToConstant:0.0];
    self.lyricClipW = clipW;

    [NSLayoutConstraint activateConstraints:@[
        [art.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:7.0],
        [art.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor],
        [art.widthAnchor constraintEqualToConstant:32.0],
        [art.heightAnchor constraintEqualToConstant:32.0],

        [title.topAnchor constraintEqualToAnchor:pill.topAnchor constant:7.0],
        [title.leadingAnchor constraintEqualToAnchor:art.trailingAnchor constant:7.0],
        [title.trailingAnchor constraintEqualToAnchor:wave.leadingAnchor constant:-7.0],

        [lyricBox.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:2.0],
        [lyricBox.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [lyricBox.trailingAnchor constraintEqualToAnchor:title.trailingAnchor],
        [lyricBox.heightAnchor constraintEqualToConstant:14.0],

        [base.leadingAnchor constraintEqualToAnchor:lyricBox.leadingAnchor],
        [base.trailingAnchor constraintEqualToAnchor:lyricBox.trailingAnchor],
        [base.topAnchor constraintEqualToAnchor:lyricBox.topAnchor],
        [base.bottomAnchor constraintEqualToAnchor:lyricBox.bottomAnchor],

        [clip.leadingAnchor constraintEqualToAnchor:lyricBox.leadingAnchor],
        [clip.topAnchor constraintEqualToAnchor:lyricBox.topAnchor],
        [clip.bottomAnchor constraintEqualToAnchor:lyricBox.bottomAnchor],
        clipW,

        [hi.leadingAnchor constraintEqualToAnchor:clip.leadingAnchor],
        [hi.topAnchor constraintEqualToAnchor:lyricBox.topAnchor],
        [hi.bottomAnchor constraintEqualToAnchor:lyricBox.bottomAnchor],
        [hi.widthAnchor constraintEqualToAnchor:lyricBox.widthAnchor],

        [wave.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-7.0],
        [wave.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor],
        [wave.heightAnchor constraintEqualToConstant:16.0],
        [pill.heightAnchor constraintEqualToConstant:46.0],
    ]];

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[bPill, pill, vPill]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentFill;
    row.spacing = 5.0;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.hidden = YES;
    self.musicRow = row;
    // 必须先加进层级再激活跨视图约束，否则「无共同父视图」会抛异常导致卡片出不来
    [self.mainStack addArrangedSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.widthAnchor constraintEqualToAnchor:self.mainStack.widthAnchor constant:16.0],
        [bPill.widthAnchor constraintEqualToConstant:14.0],
        [vPill.widthAnchor constraintEqualToConstant:14.0],
    ]];
}

/// 拉一次当前播放，更新歌名/封面/歌词，无歌或开关关闭时整行隐藏
- (void)wc_refreshNowPlaying {
    @try {
        [self wc_refreshNowPlayingUnsafe];
    } @catch (NSException *e) {
        NSLog(@"[WeatherClock] now playing refresh failed: %@", e);
    }
}

- (void)wc_refreshNowPlayingUnsafe {
    if (!self.musicRow) return;
    BOOL on = [WCPPrefs boolForKey:kWCIislandLyrics default:YES];
    if (!on) {
        self.musicRow.hidden = YES;
        [self wc_stopMusicAnim];
        self.lastSongKey = nil;
        return;
    }
    __weak typeof(self) weakSelf = self;
    [[WCNowPlaying shared] fetch:^(WCNowPlayingItem *item) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (!item || !item.playing) {
            s.musicRow.hidden = YES;
            [s wc_stopMusicAnim];
            s.lastSongKey = nil;
            s.npPrevTitle = nil; s.npPrevArtist = nil;
            s.npTitleChanges = 0;
            return;
        }
        s.musicRow.hidden = NO;
        NSString *key = [NSString stringWithFormat:@"%@|%@", item.title ?: @"", item.artist ?: @""];
        BOOL newSong = (s.lastSongKey == nil) || ![key isEqualToString:s.lastSongKey];
        s.lastSongKey = key;

        // 歌手字段变了就是换歌，计数清零；同一首歌里标题每句都变，说明标题装的是歌词
        NSString *curTitle = item.title ?: @"";
        NSString *curArtist = item.artist ?: @"";
        BOOL artistChanged = (s.npPrevArtist != nil && ![s.npPrevArtist isEqualToString:curArtist]);
        if (artistChanged) {
            s.npTitleChanges = 0;
        } else if (s.npPrevTitle != nil && ![s.npPrevTitle isEqualToString:curTitle]) {
            s.npTitleChanges++;
        }
        s.npPrevTitle = curTitle;
        s.npPrevArtist = curArtist;

        // QQ 音乐：标题字段放的是「当前歌词行」，艺术家字段是「歌名 - 歌手」；
        // 苹果音乐相反。按内容特征判断，保证上面永远是歌名、下面永远是歌词行。
        // 分隔符不止 “-”：QQ 音乐常用全角破折号「—」，网易云用「-」或「－」
        // 连接符放宽成字符集：QQ 音乐常见“歌名 - 歌手”“歌名-歌手”，全角半角破折号都可能出现
        NSRange sepR = NSMakeRange(NSNotFound, 0);
        NSRange anySep = [item.artist rangeOfCharacterFromSet:
                          [NSCharacterSet characterSetWithCharactersInString:@"-—–－~～"]];
        if (anySep.location != NSNotFound && anySep.location > 0
            && anySep.location + 1 < item.artist.length) {
            sepR = anySep;
        }
        // 按播放来源 App 判断：汽水/QQ/酷狗/网易云这类把「当前歌词行」塞进标题字段
        NSString *bundle = [(item.bundleId ?: @"") lowercaseString];
        // 汽水音乐真实 bundle 是 com.luna.music，不含 soda/qishui 字样，必须显式列出
        BOOL appLyricInTitle = ([bundle containsString:@"qqmusic"] || [bundle containsString:@"soda"] ||
                                [bundle containsString:@"qishui"] || [bundle containsString:@"luna"] ||
                                [bundle containsString:@"kugou"] || [bundle containsString:@"kuwo"] ||
                                [bundle containsString:@"migu"] || [bundle containsString:@"163"] ||
                                [bundle containsString:@"netease"] || [bundle containsString:@"douyin"]);
        BOOL artistIsSong = (sepR.location != NSNotFound);
        // 不在上述名单里也再用内容兜底：标题带歌词标点，或标题明显比歌手长，就认为标题是歌词
        BOOL titleLooksLikeLyric = NO;
        if (!appLyricInTitle && !artistIsSong
            && item.artist.length > 0 && item.title.length > 0 && item.title.length <= 40) {
            NSCharacterSet *punct = [NSCharacterSet characterSetWithCharactersInString:@"，,。？！?!、"];
            BOOL hasPunct = ([item.title rangeOfCharacterFromSet:punct].location != NSNotFound);
            // 歌词是一整句，通常比“歌手名”长；歌名一般短短几个字
            BOOL titleLonger = (item.title.length >= 10 && item.title.length > item.artist.length);
            titleLooksLikeLyric = (hasPunct || titleLonger);
        }
        // 标题明显长于歌手名（歌词是整句），或已经观察到标题在歌内频繁变化，也当歌词处理
        BOOL titleMuchLonger = (item.title.length >= 12 && item.title.length >= item.artist.length + 4);
        BOOL titleIsLyricByLearning = (s.npTitleChanges >= 2);

        // 现实里绝大多数第三方播放器（QQ/酷狗/网易云/汽水）都把「当前歌词行」塞进标题字段，
        // 只有苹果自带音乐是「标题=歌名、艺术家=歌手」。所以默认按歌词处理，苹果音乐才反过来。
        BOOL appleMusic = ([bundle containsString:@"mobileipod"] ||
                           [bundle containsString:@"music.apple"] ||
                           [bundle containsString:@"com.apple.music"]);
        // 上面那些特征只用来佐证“标题确实是歌词”，结论对非苹果音乐都成立，所以直接取 YES
        BOOL swap = appleMusic ? NO : YES;
        if (!swap && (artistIsSong || appLyricInTitle || titleLooksLikeLyric
                      || titleMuchLonger || titleIsLyricByLearning)) {
            swap = YES;   // 万一包名误判成苹果音乐，特征仍可纠正
        }
        // 手动纠偏：自动判断反了时，用户可在这里强制对调
        if ([WCPPrefs boolForKey:kWCLyricSwap default:NO]) swap = !swap;
        NSString *topText = nil;
        NSString *bottomText = nil;
        if (swap && item.title.length > 0) {
            // 上：破折号前的歌名部分（去掉歌手）；下：当前歌词行
            NSString *songPart = nil;
            if (sepR.location != NSNotFound) {
                songPart = [[item.artist substringToIndex:sepR.location]
                            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            }
            topText = (songPart.length > 0) ? songPart : item.artist;
            bottomText = item.title;
        } else {
            topText = (item.title.length > 0) ? item.title : item.artist;
            bottomText = (item.artist.length > 0 && ![item.artist isEqualToString:topText]) ? item.artist : nil;
            if (!bottomText && item.album.length > 0) bottomText = item.album;
            if (!bottomText) bottomText = @"♪";
        }
        s.songTitleLabel.text = (topText.length > 0) ? topText : @"正在播放";

        UIImage *fallback = [UIImage systemImageNamed:@"music.note"];
        if (item.artwork) {
            s.artView.image = item.artwork;
        } else if (newSong && fallback) {
            s.artView.image = [fallback imageWithTintColor:[UIColor colorWithWhite:0.95 alpha:0.85] renderingMode:UIImageRenderingModeAlwaysOriginal];
        }

        if (newSong) {
            // QQ 音乐每唱一句就换一次标题字段，用上一句的实际停留时长估这一句的扫光时长
            double now = CFAbsoluteTimeGetCurrent();
            if (s.npLineStart > 0) {
                double delta = now - s.npLineStart;
                if (delta >= 1.0 && delta <= 12.0) {
                    s.npLineEst = (s.npLineEst > 0) ? (s.npLineEst * 0.6 + delta * 0.4) : delta;
                }
            }
            s.npLineStart = now;
            [s wc_setLyricText:bottomText duration:s.npLineEst];
        }
        [s wc_startMusicAnim];
    }];
}

- (void)wc_setLyricText:(NSString *)text duration:(NSTimeInterval)suggested {
    self.lyricBaseLabel.text = text;
    self.lyricHiLabel.text = text;
    self.lyricToken += 1;
    NSInteger token = self.lyricToken;

    [self layoutIfNeeded];

    CGFloat full = MAX(1.0, self.lyricBox.bounds.size.width);
    // 优先用实测的「一句歌词停留时长」；没有实测就按字数估（每字 0.30 秒）
    NSTimeInterval dur = (suggested > 0.5) ? suggested : MAX(2.6, MIN(9.0, text.length * 0.30));
    dur = MAX(2.0, MIN(10.0, dur));
    // 提前量 0.01 秒：起点几乎从 0 开始，剩下时间线性扫完
    CGFloat lead = MIN(0.55, 0.01 / dur);
    self.lyricClipW.constant = full * lead;
    [self.musicPill layoutIfNeeded];
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:dur * (1.0 - lead) delay:0.0 options:UIViewAnimationOptionCurveLinear|UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.lyricClipW.constant = full;
        [self.musicPill layoutIfNeeded];
    } completion:^(BOOL finished) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.lyricToken != token || s.musicRow.hidden) return;
        // 只扫一遍：扫满就停住，不再重复刷新
    }];
}

- (void)wc_startMusicAnim {
    if (self.artView.layer.animationKeys.count == 0) {
        CABasicAnimation *spin = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        spin.fromValue = @0.0;
        spin.toValue = @(M_PI * 2);
        spin.duration = 9.0;
        spin.repeatCount = HUGE_VALF;
        spin.removedOnCompletion = NO;
        [self.artView.layer addAnimation:spin forKey:@"wcspin"];
    }
    for (NSInteger i = 0; i < self.waveBars.count; i++) {
        UIView *bar = self.waveBars[i];
        if (bar.layer.animationKeys.count > 0) continue;
        CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale.y"];
        k.values = @[@0.35, @1.0, @0.55, @0.9, @0.4];
        k.duration = 0.9 + i * 0.18;
        k.repeatCount = HUGE_VALF;
        k.beginTime = CACurrentMediaTime() + i * 0.12;
        k.removedOnCompletion = NO;
        [bar.layer addAnimation:k forKey:@"wcwave"];
    }
}

- (void)wc_stopMusicAnim {
    [self.artView.layer removeAnimationForKey:@"wcspin"];
    for (UIView *bar in self.waveBars) [bar.layer removeAnimationForKey:@"wcwave"];
    self.lyricToken += 1;
    self.lyricClipW.constant = 0.0;
}

/// 造一个竖直小条：底部按百分比填充 + 顶部百分比数字 + 底部图标
- (UIControl *)wc_buildPill:(UIColor *)tint
                       icon:(NSString *)iconName
                       fill:(UIView * __strong *)fillOut
                        pct:(UILabel * __strong *)pctOut
                  heightCon:(NSLayoutConstraint * __strong *)conOut {
    UIControl *pill = [[UIControl alloc] init];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.16];
    pill.layer.cornerRadius = 7.0;
    pill.layer.masksToBounds = YES;

    UIView *fill = [[UIView alloc] init];
    fill.translatesAutoresizingMaskIntoConstraints = NO;
    fill.backgroundColor = tint;
    fill.userInteractionEnabled = NO;
    [pill addSubview:fill];

    UILabel *pct = [[UILabel alloc] init];
    pct.translatesAutoresizingMaskIntoConstraints = NO;
    pct.font = [UIFont systemFontOfSize:7.5 weight:UIFontWeightSemibold];
    pct.textColor = [UIColor secondaryLabelColor];
    pct.textAlignment = NSTextAlignmentCenter;
    pct.userInteractionEnabled = NO;
    [pill addSubview:pct];

    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:iconName]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.tintColor = [UIColor secondaryLabelColor];
    icon.userInteractionEnabled = NO;
    [pill addSubview:icon];

    NSLayoutConstraint *fillH = [fill.heightAnchor constraintEqualToConstant:0];
    [NSLayoutConstraint activateConstraints:@[
        [fill.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor],
        [fill.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor],
        [fill.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor],
        fillH,
        [pct.topAnchor constraintEqualToAnchor:pill.topAnchor constant:2.0],
        [pct.centerXAnchor constraintEqualToAnchor:pill.centerXAnchor],
        [pct.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:1.0],
        [pct.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-1.0],
        [icon.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-3.0],
        [icon.centerXAnchor constraintEqualToAnchor:pill.centerXAnchor],
        [icon.widthAnchor constraintEqualToConstant:10.0],
        [icon.heightAnchor constraintEqualToConstant:10.0],
    ]];

    if (fillOut) *fillOut = fill;
    if (pctOut) *pctOut = pct;
    if (conOut) *conOut = fillH;
    return pill;
}

/// 系统音量 0~1，读不到返回 -1
static double wc_hudVolume(void) {
    @try {
        Class avsc = NSClassFromString(@"AVSystemController");
        SEL shared = NSSelectorFromString(@"sharedAVSystemController");
        if (avsc && [avsc respondsToSelector:shared]) {
            id sys = ((id (*)(id, SEL))[avsc methodForSelector:shared])(avsc, shared);
            SEL getVol = NSSelectorFromString(@"getVolume:forCategory:");
            if (sys && [sys respondsToSelector:getVol]) {
                float vol = 0;
                BOOL ok = ((BOOL (*)(id, SEL, float *, NSString *))[sys methodForSelector:getVol])(sys, getVol, &vol, @"Audio/Video");
                if (ok) return vol;
            }
        }
    } @catch (NSException *e) { }
    return -1;
}

/// 刷新亮度/音量竖条
- (void)refreshHUD {
    CGFloat b = 0;
    @try { b = [UIScreen mainScreen].brightness; } @catch (NSException *e) { b = 0; }
    b = MAX(0.0, MIN(1.0, b));
    self.brightnessFillH.constant = self.pillFillMax * b;
    self.brightnessPct.text = [NSString stringWithFormat:@"%.0f%%", b * 100];

    double v = wc_hudVolume();
    if (v < 0) {
        self.volumeFill.hidden = YES;
        self.volumePct.text = @"--";
    } else {
        v = MAX(0.0, MIN(1.0, v));
        self.volumeFill.hidden = NO;
        self.volumeFillH.constant = self.pillFillMax * v;
        self.volumePct.text = [NSString stringWithFormat:@"%.0f%%", v * 100];
    }
}

/// 点亮度条：跳到 100% / 回到 50%（方便快速试效果）
- (void)wc_touchBrightness {
    CGFloat b = [UIScreen mainScreen].brightness;
    [UIScreen mainScreen].brightness = (b >= 0.95) ? 0.5 : 1.0;
    [self refreshHUD];
}

#pragma mark - 亮度 / 音量拖动

/// 设置系统音量（AVSystemController 私有接口），成功返回 YES
static BOOL wc_setHUDVolume(double v) {
    @try {
        Class avsc = NSClassFromString(@"AVSystemController");
        SEL shared = NSSelectorFromString(@"sharedAVSystemController");
        if (!avsc || ![avsc respondsToSelector:shared]) return NO;
        id sys = ((id (*)(id, SEL))[avsc methodForSelector:shared])(avsc, shared);
        SEL setVol = NSSelectorFromString(@"setVolumeTo:forCategory:");
        if (sys && [sys respondsToSelector:setVol]) {
            return ((BOOL (*)(id, SEL, float, NSString *))[sys methodForSelector:setVol])(sys, setVol, (float)v, @"Audio/Video");
        }
    } @catch (NSException *e) { }
    return NO;
}

- (void)wc_panBrightness:(UIPanGestureRecognizer *)g {
    UIView *v = g.view;
    if (g.state == UIGestureRecognizerStateBegan) {
        @try { self.panStartValue = [UIScreen mainScreen].brightness; } @catch (NSException *e) { self.panStartValue = 0.5; }
    } else if (g.state == UIGestureRecognizerStateChanged) {
        CGFloat h = MAX(1.0, v.bounds.size.height);
        CGFloat nv = self.panStartValue - [g translationInView:v].y / h;
        nv = MAX(0.0, MIN(1.0, nv));
        @try { [UIScreen mainScreen].brightness = nv; } @catch (NSException *e) { }
        self.brightnessFillH.constant = self.pillFillMax * nv;
        self.brightnessPct.text = [NSString stringWithFormat:@"%.0f%%", nv * 100];
    }
}

- (void)wc_panVolume:(UIPanGestureRecognizer *)g {
    UIView *v = g.view;
    if (g.state == UIGestureRecognizerStateBegan) {
        double cur = wc_hudVolume();
        self.panStartValue = (cur < 0) ? 0.5 : cur;
    } else if (g.state == UIGestureRecognizerStateChanged) {
        CGFloat h = MAX(1.0, v.bounds.size.height);
        CGFloat nv = self.panStartValue - [g translationInView:v].y / h;
        nv = MAX(0.0, MIN(1.0, nv));
        wc_setHUDVolume(nv);
        self.volumeFill.hidden = NO;
        self.volumeFillH.constant = self.pillFillMax * nv;
        self.volumePct.text = [NSString stringWithFormat:@"%.0f%%", nv * 100];
    }
}

#pragma mark - 音乐控制

- (void)wc_togglePlayPause {
    [WCNowPlaying sendCommand:2];   // 2 = 播放/暂停切换
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf wc_refreshNowPlaying];
    });
}

- (void)wc_swipeNext:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    [WCNowPlaying sendCommand:4];   // 4 = 下一首
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf wc_refreshNowPlaying];
    });
}

- (void)wc_swipePrev:(UISwipeGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    [WCNowPlaying sendCommand:5];   // 5 = 上一首
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf wc_refreshNowPlaying];
    });
}

#pragma mark - 简约模式 / 缩放

- (void)wc_toggleCompact {
    BOOL c = ![WCPPrefs boolForKey:kWCCompactMode default:NO];
    [WCPPrefs setBool:c forKey:kWCCompactMode];
    self.compactMode = c;
    [self refreshPreferences];
}

/// 简约模式：只留城市、日期、时间、当前天气、音乐条
- (void)applyCompactMode {
    self.compactMode = [WCPPrefs boolForKey:kWCCompactMode default:NO];
    if (!self.compactMode) {
        // 退出简约：把没有独立开关的几行放回来（其余行由 refreshPreferences 统一决定）
        self.forecastStack.hidden = NO;
        self.dressLabel.hidden = NO;
        self.bottomStack.hidden = NO;
        return;
    }

    self.lunarLabel.hidden = YES;
    self.forecastStack.hidden = YES;
    self.dressLabel.hidden = YES;
    self.rainLabel.hidden = YES;
    self.sunLabel.hidden = YES;
    self.statusLabel.hidden = YES;
    self.resourceLabel.hidden = YES;
    self.holidayLabel.hidden = YES;
    self.customHolidayLabel.hidden = YES;
    self.customHoliday2Label.hidden = YES;
    self.speedLabel.hidden = YES;
    self.infoRowStack.hidden = YES;
    self.cycleRowStack.hidden = YES;
    self.chargeETALabel.hidden = YES;
    self.bottomStack.hidden = YES;
    self.deviceInfoLabel.hidden = YES;
    for (UIView *d in self.dividers) d.hidden = YES;
}

- (void)applyCardScale {
    // 「卡片大小」改为直接缩放卡片布局宽度（见 Tweak.m wc_scaledCardWidth:）：
    // transform 只是把像素放大，每格可用宽度不变，截断比例照旧，所以这里恒为 identity
    self.transform = CGAffineTransformIdentity;
}

#pragma mark - 节气

static NSString *const kWCSolarTermNames[24] = {
    @"小寒", @"大寒", @"立春", @"雨水", @"惊蛰", @"春分",
    @"清明", @"谷雨", @"立夏", @"小满", @"芒种", @"夏至",
    @"小暑", @"大暑", @"立秋", @"处暑", @"白露", @"秋分",
    @"寒露", @"霜降", @"立冬", @"小雪", @"大雪", @"冬至"
};

static const long long kWCSolarTermInfo[24] = {
    0, 21208, 42467, 63836, 85337, 107014, 128867, 150921,
    173149, 195551, 218072, 240693, 263343, 285989, 308563, 331033,
    353350, 375494, 397447, 419210, 440795, 462224, 483532, 504758
};

/// 某年第 idx 个节气（0=小寒）发生的时刻（北京时间按 NSDate 表示）
static NSDate *wc_solarTermDate(NSInteger year, NSInteger idx) {
    // 基准：1900-01-06 02:05 UTC（小寒），回归年 31556925.9747 秒
    double sec = 31556925.9747 * (year - 1900) + kWCSolarTermInfo[idx] * 60.0 - 2208559300.0;
    return [NSDate dateWithTimeIntervalSince1970:sec];
}

/// 今天所处的节气名（如 小雪）；算不出返回 nil
static NSString *wc_currentSolarTerm(NSDate *now) {
    @try {
        NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        cal.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"] ?: [NSTimeZone localTimeZone];
        NSDateComponents *dc = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:now];
        NSInteger year = dc.year;

        NSDate *best = nil;
        NSString *bestName = nil;
        for (NSInteger y = year - 1; y <= year + 1; y++) {
            for (NSInteger i = 0; i < 24; i++) {
                NSDate *t = wc_solarTermDate(y, i);
                if ([t compare:now] == NSOrderedDescending) continue;
                if (!best || [t compare:best] == NSOrderedDescending) {
                    best = t;
                    bestName = kWCSolarTermNames[i];
                }
            }
        }
        return bestName;
    } @catch (NSException *e) {
        return nil;
    }
}

#pragma mark - 充电剩余 / 降雨

- (void)refreshChargeETA {
    if (self.compactMode) { self.chargeETALabel.hidden = YES; return; }
    BOOL on = [WCPPrefs boolForKey:kWCShowChargeETA default:YES];
    if (!on) { self.chargeETALabel.hidden = YES; return; }

    NSInteger m = [[BatteryInfo shared] minutesToFull];
    if (m < 0) { self.chargeETALabel.hidden = YES; return; }

    NSString *t = nil;
    if (m == 0) {
        t = @"电量已满";
    } else if (m >= 300) {
        t = @"充电中 · 预计 5 小时以上";
    } else if (m >= 60) {
        t = [NSString stringWithFormat:@"充满还需 %ld 小时 %ld 分", (long)(m / 60), (long)(m % 60)];
    } else {
        t = [NSString stringWithFormat:@"充满还需 %ld 分钟", (long)m];
    }
    self.chargeETALabel.text = t;
    self.chargeETALabel.hidden = (t.length == 0);
}

- (void)refreshRainAlertForCity:(NSString *)city {
    BOOL rainOn = [WCPPrefs boolForKey:kWCShowRainAlert default:YES];
    BOOL sunOn = [WCPPrefs boolForKey:kWCShowSunTime default:YES];
    if ((!rainOn && !sunOn) || city.length == 0 || self.compactMode) {
        self.rainLabel.hidden = YES;
        return;
    }
    __weak typeof(self) weakSelf = self;
    [WCRainAlert requestDailyInfoForCity:city completion:^(NSInteger m, NSString *rise, NSString *set) {
        WeatherClockView *s = weakSelf;
        if (!s) return;

        // 仅当天气接口没给日出日落时，才用这条兜底
        if (sunOn && s.sunLabel.text.length == 0 && rise.length && set.length) {
            s.sunLabel.text = [NSString stringWithFormat:@"日出 %@ · 日落 %@", rise, set];
            s.sunLabel.hidden = s.compactMode || s.weatherContainer.hidden;
        }

        s.rainMinutes = m;
        if (!rainOn || m < 0 || m >= 60) {
            s.rainLabel.hidden = YES;
            return;
        }
        if (m == 0) {
            s.rainLabel.text = @"正在下雨，出门带伞";
        } else {
            s.rainLabel.text = [NSString stringWithFormat:@"约 %ld 分钟后有雨", (long)m];
        }
        s.rainLabel.hidden = s.compactMode || s.weatherContainer.hidden;
    }];
}

#pragma mark - 状态行 / 资源行 / 多城市轮播

- (void)refreshStatusLine {
    if (self.compactMode) { self.statusLabel.hidden = YES; return; }
    if (![WCPPrefs boolForKey:kWCShowStatusLine default:YES]) {
        self.statusLabel.hidden = YES;
        return;
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if ([WCPPrefs boolForKey:kWCShowAlarm default:YES]) {
        NSString *alarm = [WCDeviceStatus nextAlarmText];
        if (alarm.length) [parts addObject:alarm];
    }
    if ([WCPPrefs boolForKey:kWCShowPowerState default:YES]) {
        if ([WCDeviceStatus isLowPowerMode]) [parts addObject:@"低电量模式"];
        if ([WCDeviceStatus isPersonalHotspotActive]) [parts addObject:@"热点开启"];
    }
    if (parts.count == 0) {
        self.statusLabel.hidden = YES;
        return;
    }
    self.statusLabel.text = [parts componentsJoinedByString:@" · "];
    self.statusLabel.hidden = NO;
}

- (void)refreshResourceLine {
    if (self.compactMode) { self.resourceLabel.hidden = YES; return; }
    if (![WCPPrefs boolForKey:kWCShowResource default:YES]) {
        self.resourceLabel.hidden = YES;
        return;
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSString *st = [WCDeviceStatus storageText];
    NSString *mem = [WCDeviceStatus memoryText];
    if (st.length) [parts addObject:st];
    if (mem.length) [parts addObject:mem];
    if (parts.count == 0) {
        self.resourceLabel.hidden = YES;
        return;
    }
    self.resourceLabel.text = [parts componentsJoinedByString:@" · "];
    self.resourceLabel.hidden = NO;
}

/// 城市列表：优先读「多城市管理」里的列表，没有就退回旧的「天气城市 / 第二城市」两项
- (NSArray<NSDictionary *> *)wc_cityEntries {
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSArray *raw = [[WCPPrefs defaults] arrayForKey:kWCCityList];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (id it in raw) {
            if (![it isKindOfClass:[NSDictionary class]]) continue;
            id nObj = ((NSDictionary *)it)[@"n"];
            if (![nObj isKindOfClass:[NSString class]]) continue;
            NSString *n = [(NSString *)nObj stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (n.length == 0) continue;
            id onObj = ((NSDictionary *)it)[@"on"];
            BOOL on = onObj ? [onObj boolValue] : YES;
            [out addObject:@{@"n": n, @"on": @(on)}];
        }
    }
    if (out.count == 0) {
        NSString *c1 = [[WCPPrefs stringForKey:kWCWeatherCity default:@""]
                        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *c2 = [[WCPPrefs stringForKey:kWCWeatherCity2 default:@""]
                        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (c1.length) [out addObject:@{@"n": c1, @"on": @YES}];
        if (c2.length) [out addObject:@{@"n": c2, @"on": @YES}];
    }
    return out;
}

/// 参与轮播的城市（列表里被关掉的会被跳过）
- (NSArray<NSString *> *)wc_enabledCities {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (NSDictionary *e in [self wc_cityEntries]) {
        if ([e[@"on"] boolValue]) [out addObject:e[@"n"]];
    }
    return out;
}

/// 轮播城市：按启用顺序取第 idx 个，越界就用第一个
- (NSString *)wc_cityForIndex:(NSInteger)idx {
    // 自动定位：忽略城市列表，统一用定位键（WeatherManager 内部换成当前坐标）
    if ([WCPPrefs boolForKey:@"WCAutoLocation" default:NO]) return kWCAutoCityKey;
    NSArray<NSString *> *cities = [self wc_enabledCities];
    if (cities.count == 0) return @"";
    if (idx < 0) idx = 0;
    if (idx >= (NSInteger)cities.count) idx = 0;
    return cities[(NSUInteger)idx];
}

- (void)wc_startRotationIfNeeded {
    // 自动定位时只有「当前位置」一个点，轮播直接停掉
    if ([WCPPrefs boolForKey:@"WCAutoLocation" default:NO]) {
        [self wc_stopRotation];
        self.rotateIndex = 0;
        self.activeWeatherCity = kWCAutoCityKey;
        return;
    }
    BOOL on = [WCPPrefs boolForKey:kWCWeatherRotate default:NO];
    NSInteger sec = [WCPPrefs integerForKey:kWCWeatherRotateSec default:20];
    if (sec < 5) sec = 5;
    if (sec > 120) sec = 120;
    BOOL reverse = [WCPPrefs boolForKey:kWCWeatherRotateReverse default:NO];
    NSArray<NSString *> *cities = [self wc_enabledCities];
    NSString *key = [NSString stringWithFormat:@"%d|%ld|%d|%@", on ? 1 : 0, (long)sec, reverse ? 1 : 0,
                     [cities componentsJoinedByString:@"|"]];
    // 配置没变就别重建定时器，否则每次刷新都会把轮播计时清零
    if (self.rotateTimer && [key isEqualToString:self.rotateConfigKey]) return;
    self.rotateConfigKey = key;

    [self wc_stopRotation];
    if (!on || cities.count < 2) {
        self.rotateIndex = 0;
        self.activeWeatherCity = nil;
        return;
    }
    if (self.rotateIndex < 0 || self.rotateIndex >= (NSInteger)cities.count) self.rotateIndex = 0;
    self.activeWeatherCity = cities[(NSUInteger)self.rotateIndex];

    __weak typeof(self) weakSelf = self;
    self.rotateTimer = [NSTimer scheduledTimerWithTimeInterval:(NSTimeInterval)sec repeats:YES block:^(NSTimer *t) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (![WCPPrefs boolForKey:kWCWeatherRotate default:NO]) { [s wc_stopRotation]; return; }
        NSArray<NSString *> *list = [s wc_enabledCities];
        if (list.count < 2) return;
        BOOL rev = [WCPPrefs boolForKey:kWCWeatherRotateReverse default:NO];
        NSInteger idx = s.rotateIndex;
        if (idx >= (NSInteger)list.count) idx = 0;
        idx = rev ? (idx - 1 + (NSInteger)list.count) : ((idx + 1) % (NSInteger)list.count);
        s.rotateIndex = idx;
        s.activeWeatherCity = list[(NSUInteger)idx];
        [s fetchWeather];
    }];
}

- (void)wc_stopRotation {
    [self.rotateTimer invalidate];
    self.rotateTimer = nil;
}

/// 双击天气区：强制重新拉一次天气
- (void)wc_manualRefreshWeather {
    if (self.weatherContainer.hidden) return;
    NSString *city = self.activeWeatherCity.length ? self.activeWeatherCity : [self wc_cityForIndex:0];
    if (city.length == 0) return;

    self.weatherNowLabel.text = @"正在刷新…";
    // ★ 改动2：只清 WeatherManager 一处缓存（含内存 + 磁盘），
    //   不再需要单独的 cityConditionCache / cityConditionTime。
    [[WeatherManager shared] clearCacheForCity:city];

    __weak typeof(self) weakSelf = self;
    [[WeatherManager shared] requestWeatherForCity:city completion:^(WCCurrentCondition *c, NSError *e) {
        WeatherClockView *s = weakSelf;
        if (!s) return;
        // 城市可能已被轮播切走
        NSString *nowCity = s.activeWeatherCity.length ? s.activeWeatherCity : [s wc_cityForIndex:0];
        if (![nowCity isEqualToString:city]) return;

        if (c && c.conditionText.length && ![c.conditionText isEqualToString:@"--"]) {
            s.condition = c;
        } else if (e) {
            // 全源失败：保留旧数据，只在行尾挂一个轻量提示，不把卡片清空
            s.condition = c ?: s.condition;
        }
        [s refreshPreferences];
        [s refreshRainAlertForCity:city];
    }];
}

/// 行顺序 key，和设置页里「拖动排序」用的是同一套
- (NSString *)wc_rowKeyForView:(UIView *)v {
    if (v == self.cityLabel) return @"city";
    if (v == self.dateLabel) return @"date";
    if (v == self.lunarLabel) return @"lunar";
    if (v == self.clockLabel) return @"clock";
    if (v == self.holidayLabel) return @"holiday";
    if (v == self.customHolidayLabel) return @"ch1";
    if (v == self.customHoliday2Label) return @"ch2";
    if (v == self.speedLabel) return @"speed";
    if (v == self.infoRowStack) return @"info";
    if (v == self.cycleRowStack) return @"cycle";
    if (v == self.chargeETALabel) return @"eta";
    if (v == self.bottomStack) return @"bottom";
    if (v == self.statusLabel) return @"status";
    if (v == self.resourceLabel) return @"resource";
    if (v == self.deviceInfoLabel) return @"device";
    if (v == self.weatherContainer) return @"weather";
    if (v == self.musicRow) return @"music";
    return nil;
}

- (UIView *)wc_rowViewForKey:(NSString *)key {
    if ([key isEqualToString:@"city"]) return self.cityLabel;
    if ([key isEqualToString:@"date"]) return self.dateLabel;
    if ([key isEqualToString:@"lunar"]) return self.lunarLabel;
    if ([key isEqualToString:@"clock"]) return self.clockLabel;
    if ([key isEqualToString:@"holiday"]) return self.holidayLabel;
    if ([key isEqualToString:@"ch1"]) return self.customHolidayLabel;
    if ([key isEqualToString:@"ch2"]) return self.customHoliday2Label;
    if ([key isEqualToString:@"speed"]) return self.speedLabel;
    if ([key isEqualToString:@"info"]) return self.infoRowStack;
    if ([key isEqualToString:@"cycle"]) return self.cycleRowStack;
    if ([key isEqualToString:@"eta"]) return self.chargeETALabel;
    if ([key isEqualToString:@"bottom"]) return self.bottomStack;
    if ([key isEqualToString:@"status"]) return self.statusLabel;
    if ([key isEqualToString:@"resource"]) return self.resourceLabel;
    if ([key isEqualToString:@"device"]) return self.deviceInfoLabel;
    if ([key isEqualToString:@"weather"]) return self.weatherContainer;
    if ([key isEqualToString:@"music"]) return self.musicRow;
    return nil;
}

/// 行顺序：默认 / 时间优先 / 信息优先 / 自定义（设置页拖动排出来的顺序）
/// 只重排已经在栈里的行，隐藏状态原样保留，新加的行会自动补在末尾
- (void)applyRowOrder {
    NSArray<UIView *> *cur = self.mainStack.arrangedSubviews;
    if (cur.count == 0) return;
    if (self.defaultRowOrder.count == 0) self.defaultRowOrder = [cur copy];

    NSString *mode = [WCPPrefs stringForKey:kWCRowOrder default:@"default"];
    NSMutableArray<UIView *> *want = [NSMutableArray arrayWithArray:self.defaultRowOrder];

    if ([mode isEqualToString:@"time"]) {
        NSArray<NSString *> *head = @[@"clock", @"date", @"lunar", @"city", @"holiday", @"ch1", @"ch2"];
        NSMutableArray<UIView *> *tmp = [NSMutableArray array];
        for (NSString *k in head) {
            UIView *v = [self wc_rowViewForKey:k];
            if (v && [want containsObject:v] && ![tmp containsObject:v]) [tmp addObject:v];
        }
        for (UIView *v in want) if (![tmp containsObject:v]) [tmp addObject:v];
        want = tmp;
    } else if ([mode isEqualToString:@"info"]) {
        NSArray<NSString *> *head = @[@"weather", @"info", @"cycle", @"speed", @"clock"];
        NSMutableArray<UIView *> *tmp = [NSMutableArray array];
        for (NSString *k in head) {
            UIView *v = [self wc_rowViewForKey:k];
            if (v && [want containsObject:v] && ![tmp containsObject:v]) [tmp addObject:v];
        }
        for (UIView *v in want) if (![tmp containsObject:v]) [tmp addObject:v];
        want = tmp;
    } else if ([mode isEqualToString:@"custom"]) {
        NSArray *saved = [[WCPPrefs defaults] arrayForKey:kWCRowOrderCustom];
        if ([saved isKindOfClass:[NSArray class]] && saved.count) {
            NSMutableArray<UIView *> *tmp = [NSMutableArray array];
            for (id k in saved) {
                if (![k isKindOfClass:[NSString class]]) continue;
                UIView *v = [self wc_rowViewForKey:k];
                if (v && [want containsObject:v] && ![tmp containsObject:v]) [tmp addObject:v];
            }
            for (UIView *v in want) if (![tmp containsObject:v]) [tmp addObject:v];
            want = tmp;
        }
    }

    // 顺序没变就不动，避免每次刷新都重排引发布局抖动
    NSArray<UIView *> *current = self.mainStack.arrangedSubviews;
    BOOL same = (current.count == want.count);
    if (same) {
        for (NSInteger i = 0; i < (NSInteger)want.count; i++) {
            if (current[(NSUInteger)i] != want[(NSUInteger)i]) { same = NO; break; }
        }
    }
    if (same) return;

    for (UIView *v in [self.mainStack.arrangedSubviews copy]) {
        [v removeFromSuperview];
    }
    for (UIView *v in want) {
        [self.mainStack addArrangedSubview:v];
    }
}

- (void)refreshPreferences {
    [self applyThemeColors];
    [self applyRowOrder];
    [self applyContentAlign];
    [self applyTextScale];
    self.clockLabel.font = [self wc_clockFont];
    [self refreshChargeBreath];
    BOOL showSeconds = [WCPPrefs boolForKey:kWCShowSeconds default:YES];
    BOOL showSpeed = [WCPPrefs boolForKey:kWCShowSpeed default:YES];
    BOOL showUptime = [WCPPrefs boolForKey:kWCShowUptime default:YES];
    BOOL showPower = [WCPPrefs boolForKey:kWCShowPower default:YES];
    BOOL showBattery = [WCPPrefs boolForKey:kWCShowBattery default:YES];

    NSString *city = [WCPPrefs stringForKey:kWCCityName default:@""];
    self.cityLabel.text = city;
    self.cityLabel.hidden = (city.length == 0);

    BOOL showLunar = [WCPPrefs boolForKey:kWCShowLunar default:YES];
    self.lunarLabel.hidden = !showLunar;

    [self refreshClockWithSeconds:showSeconds];

    // 天气区块：开关开启且填了天气城市才显示
    BOOL showWeather = [WCPPrefs boolForKey:kWCShowWeather default:NO];
    NSString *wCity = self.activeWeatherCity.length ? self.activeWeatherCity : [self wc_cityForIndex:0];
    BOOL weatherOn = showWeather && (wCity.length > 0);
    self.weatherContainer.hidden = !weatherOn;
    if (weatherOn) [self refreshWeather];

    // 天气氛围动效：只有天气区块显示时才跑，省电
    BOOL fxOn = [WCPPrefs boolForKey:kWCWeatherFX default:YES];
    [self.fxView setActive:(fxOn && weatherOn)];
    [self wc_sampleChargeChart];

    BOOL showCycle = [WCPPrefs boolForKey:kWCShowCycle default:NO];
    BOOL showCurrent = [WCPPrefs boolForKey:kWCShowCurrent default:NO];
    self.speedLabel.hidden = !showSpeed;
    self.cycleLabel.hidden = !showCycle;
    self.currentLabel.hidden = !showCurrent;
    self.uptimeLabel.hidden = !showUptime;
    self.powerCell.hidden = !showPower;
    self.currentCell.hidden = !showCurrent;
    self.cycleCell.hidden = !showCycle;
    self.batteryCell.hidden = !showBattery;
    // 两列都关掉时整行收起
    self.infoRowStack.hidden = (self.powerCell.hidden && self.currentCell.hidden);
    self.cycleRowStack.hidden = (self.cycleCell.hidden && self.batteryCell.hidden);

    BOOL showHoliday = [WCPPrefs boolForKey:kWCShowHoliday default:YES];
    if (showHoliday) {
        NSString *ht = [self holidayCountdownText];
        self.holidayLabel.text = ht;
        self.holidayLabel.hidden = (ht.length == 0);
    } else {
        self.holidayLabel.hidden = YES;
    }

    BOOL showCustom = [WCPPrefs boolForKey:kWCShowCustomHoliday default:NO];
    if (showCustom) {
        NSString *ct = [self customHolidayTextForNameKey:kWCCustomHolidayName dateKey:kWCCustomHolidayDate];
        self.customHolidayLabel.text = ct;
        self.customHolidayLabel.hidden = (ct.length == 0);
    } else {
        self.customHolidayLabel.hidden = YES;
    }

    BOOL showCustom2 = [WCPPrefs boolForKey:kWCShowCustomHoliday2 default:NO];
    if (showCustom2) {
        NSString *ct2 = [self customHolidayTextForNameKey:kWCCustomHolidayName2 dateKey:kWCCustomHolidayDate2];
        self.customHoliday2Label.text = ct2;
        self.customHoliday2Label.hidden = (ct2.length == 0);
    } else {
        self.customHoliday2Label.hidden = YES;
    }

    // 底部更新时间行：独立开关
    BOOL showUpdate = [WCPPrefs boolForKey:kWCShowUpdateTime default:YES];
    self.updateLabel.hidden = !showUpdate;

    self.uptimeLabel.text = [self uptimeText];

    BOOL showDevice = [WCPPrefs boolForKey:kWCShowDevice default:YES];
    NSString *deviceText = showDevice ? [self deviceInfoText] : @"";
    self.deviceInfoLabel.text = deviceText;
    self.deviceInfoLabel.hidden = (deviceText.length == 0);
    self.powerValue.text = [self powerValueText];
    self.currentValue.text = [self currentValueText];
    self.cycleValue.text = [self cycleValueText];
    self.batteryValue.text = [self batteryValueText];

    // 分隔线：总开关开启，且所属行未隐藏时才显示
    BOOL showDivider = [WCPPrefs boolForKey:kWCShowDivider default:NO];
    for (NSInteger i = 0; i < (NSInteger)self.dividers.count; i++) {
        UIView *owner = self.dividerOwners[i];
        self.dividers[i].hidden = !showDivider || owner.hidden;
    }

    [self refreshHUD];
    [self refreshChargeETA];
    [self applyCardScale];
    [self applyCompactMode];
    [self refreshStatusLine];
    [self refreshResourceLine];
    [self wc_startRotationIfNeeded];
    [self wc_refreshNowPlaying];
    [self applyBorderEffect];
    [self setNeedsLayout];

    // 降雨提醒：有天气且开了开关才查（内部有 24 小时坐标缓存，不会每次都打网络）
    if (weatherOn) {
        [self refreshRainAlertForCity:wCity];
    } else {
        self.rainLabel.hidden = YES;
        self.sunLabel.hidden = YES;
    }
}

#pragma mark - 时钟

/// 时间字体：系统粗体 / SF Rounded 圆体 / 等宽数字
- (UIFont *)wc_clockFont {
    NSString *mode = [WCPPrefs stringForKey:kWCTimeFont default:@"bold"];
    // 全局文字大小：80~130%，默认 100%
    CGFloat pct = [WCPPrefs doubleForKey:kWCTextScale default:100.0];
    if (pct < 60) pct = 100;
    CGFloat k = pct / 100.0;
    CGFloat big = 30.0 * k;
    if ([mode isEqualToString:@"rounded"]) {
        UIFont *base = [UIFont systemFontOfSize:big weight:UIFontWeightHeavy];
        UIFontDescriptor *d = [base.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
        UIFont *f = d ? [UIFont fontWithDescriptor:d size:big] : nil;
        return f ?: base;
    }
    if ([mode isEqualToString:@"mono"]) {
        return [UIFont monospacedSystemFontOfSize:27.0 * k weight:UIFontWeightHeavy];
    }
    return [UIFont monospacedDigitSystemFontOfSize:big weight:UIFontWeightHeavy];
}

/// 除时钟外所有文字按「文字大小」缩放（基准字号首次调用时记录，避免反复相乘）
- (void)wc_scaleFontsInView:(UIView *)v factor:(CGFloat)f {
    static char kWCBaseFontKey;
    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)v;
        if (l != self.clockLabel) {
            NSNumber *base = objc_getAssociatedObject(l, &kWCBaseFontKey);
            if (!base) {
                base = @((double)l.font.pointSize);
                objc_setAssociatedObject(l, &kWCBaseFontKey, base, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            CGFloat size = base.doubleValue * f;
            if (size < 8.0) size = 8.0;
            if (size > 120.0) size = 120.0;
            if (fabs(l.font.pointSize - size) > 0.05) l.font = [l.font fontWithSize:size];
        }
    }
    for (UIView *sub in v.subviews) [self wc_scaleFontsInView:sub factor:f];
}

/// 内容对齐：左 / 居中 / 右，作用于主栈里的每一行文字
- (void)applyContentAlign {
    NSString *a = [WCPPrefs stringForKey:kWCContentAlign default:@"center"];
    NSTextAlignment align = NSTextAlignmentCenter;
    if ([a isEqualToString:@"left"]) align = NSTextAlignmentLeft;
    else if ([a isEqualToString:@"right"]) align = NSTextAlignmentRight;
    for (UIView *row in self.mainStack.arrangedSubviews) {
        if ([row isKindOfClass:[UILabel class]]) {
            ((UILabel *)row).textAlignment = align;
        }
    }
}

/// 应用文字大小
- (void)applyTextScale {
    CGFloat pct = [WCPPrefs doubleForKey:kWCTextScale default:100.0];
    if (pct < 60) pct = 100;
    [self wc_scaleFontsInView:self.mainStack factor:pct / 100.0];
}

/// 充电时顶部呼吸渐变条：插电才显示，不插电整条隐藏并停动画
- (void)refreshChargeBreath {
    CAGradientLayer *glow = self.chargeGlow;
    if (!glow) return;
    BOOL on = [WCPPrefs boolForKey:kWCChargeBreath default:YES];
    BOOL charging = NO;
    @try { charging = [[BatteryInfo shared] isCharging]; } @catch (NSException *e) { charging = NO; }
    if (!on || !charging) {
        glow.hidden = YES;
        [glow removeAllAnimations];
        return;
    }
    glow.hidden = NO;
    if ([glow animationForKey:@"breath"]) return;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
    a.fromValue = @(0.28);
    a.toValue = @(0.9);
    a.duration = 1.4;
    a.autoreverses = YES;
    a.repeatCount = HUGE_VALF;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [glow addAnimation:a forKey:@"breath"];
}

- (void)refreshClockWithSeconds:(BOOL)showSeconds {
    // 时钟/更新时间用 en_US_POSIX  locale，强制 24 小时制、阿拉伯数字，不受系统 12/24 小时制与本地化影响
    NSLocale *posix = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];

    // 12 小时制：显示成「下午 3:04:56」；关掉则固定 24 小时，不受系统设置影响
    BOOL use12 = [WCPPrefs boolForKey:kWCUse12Hour default:NO];
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    if (use12) {
        f.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"zh_CN"];
        f.dateFormat = showSeconds ? @"a h:mm:ss" : @"a h:mm";
    } else {
        f.locale = posix;
        f.dateFormat = showSeconds ? @"HH:mm:ss" : @"HH:mm";
    }
    self.clockLabel.text = [f stringFromDate:[NSDate date]];

    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"zh_CN"];
    df.dateFormat = @"yyyy年M月d日 EEEE";
    self.dateLabel.text = [df stringFromDate:[NSDate date]];
    self.lunarLabel.text = [self lunarTextWithSolarTermForDate:[NSDate date]];

    NSDateFormatter *uf = [[NSDateFormatter alloc] init];
    uf.locale = posix;
    uf.dateFormat = @"HH:mm";
    self.updateLabel.text = [NSString stringWithFormat:@"%@ 更新", [uf stringFromDate:[NSDate date]]];
}

/// 硬件代号 → 市场名称（iPhone15,3 这种代号用户看不懂）
static NSString *wc_marketingName(NSString *machine) {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            // iPhone 6s ~ X
            @"iPhone8,1": @"iPhone 6s",        @"iPhone8,2": @"iPhone 6s Plus",
            @"iPhone9,1": @"iPhone 7",         @"iPhone9,3": @"iPhone 7",
            @"iPhone9,2": @"iPhone 7 Plus",    @"iPhone9,4": @"iPhone 7 Plus",
            @"iPhone10,1": @"iPhone 8",        @"iPhone10,4": @"iPhone 8",
            @"iPhone10,2": @"iPhone 8 Plus",   @"iPhone10,5": @"iPhone 8 Plus",
            @"iPhone10,3": @"iPhone X",        @"iPhone10,6": @"iPhone X",
            @"iPhone11,2": @"iPhone XS",       @"iPhone11,4": @"iPhone XS Max",
            @"iPhone11,6": @"iPhone XS Max",   @"iPhone11,8": @"iPhone XR",
            // iPhone 11 ~ 13
            @"iPhone12,1": @"iPhone 11",       @"iPhone12,3": @"iPhone 11 Pro",
            @"iPhone12,5": @"iPhone 11 Pro Max",
            @"iPhone12,8": @"iPhone SE (第 2 代)",
            @"iPhone13,1": @"iPhone 12 mini",  @"iPhone13,2": @"iPhone 12",
            @"iPhone13,3": @"iPhone 12 Pro",   @"iPhone13,4": @"iPhone 12 Pro Max",
            @"iPhone14,2": @"iPhone 13 Pro",   @"iPhone14,3": @"iPhone 13 Pro Max",
            @"iPhone14,4": @"iPhone 13 mini",  @"iPhone14,5": @"iPhone 13",
            @"iPhone14,6": @"iPhone SE (第 3 代)",
            // iPhone 14 / 15
            @"iPhone14,7": @"iPhone 14",       @"iPhone14,8": @"iPhone 14 Plus",
            @"iPhone15,2": @"iPhone 14 Pro",   @"iPhone15,3": @"iPhone 14 Pro Max",
            @"iPhone15,4": @"iPhone 15",       @"iPhone15,5": @"iPhone 15 Plus",
            @"iPhone16,1": @"iPhone 15 Pro",   @"iPhone16,2": @"iPhone 15 Pro Max",
            // iPhone 16 系列
            @"iPhone17,1": @"iPhone 16 Pro",   @"iPhone17,2": @"iPhone 16 Pro Max",
            @"iPhone17,3": @"iPhone 16",       @"iPhone17,4": @"iPhone 16 Plus",
            @"iPhone17,5": @"iPhone 16e",
            // iPad（常用的几代，认不出的回退原始代号）
            @"iPad13,1": @"iPad Air (第 4 代)", @"iPad13,2": @"iPad Air (第 4 代)",
            @"iPad13,4": @"iPad Pro 11 英寸 (M1)", @"iPad13,5": @"iPad Pro 11 英寸 (M1)",
            @"iPad13,6": @"iPad Pro 11 英寸 (M1)", @"iPad13,7": @"iPad Pro 11 英寸 (M1)",
            @"iPad13,8": @"iPad Pro 12.9 英寸 (第 5 代)", @"iPad13,9": @"iPad Pro 12.9 英寸 (第 5 代)",
            @"iPad13,10": @"iPad Pro 12.9 英寸 (第 5 代)", @"iPad13,11": @"iPad Pro 12.9 英寸 (第 5 代)",
            @"iPad14,3": @"iPad Pro 11 英寸 (第 4 代)", @"iPad14,4": @"iPad Pro 11 英寸 (第 4 代)",
            @"iPad14,5": @"iPad Pro 12.9 英寸 (第 6 代)", @"iPad14,6": @"iPad Pro 12.9 英寸 (第 6 代)",
        };
    });
    NSString *n = map[machine];
    return n.length ? n : machine;
}

/// 机型 · iOS 版本：设置里手填优先，留空自动读取（自动值显示市场名称）
- (NSString *)deviceInfoText {
    NSString *model = [[WCPPrefs stringForKey:kWCDeviceModel default:@""]
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *ios = [[WCPPrefs stringForKey:kWCDeviceiOS default:@""]
                     stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (model.length == 0) {
        char machine[64] = {0};
        size_t len = sizeof(machine) - 1;
        if (sysctlbyname("hw.machine", machine, &len, NULL, 0) == 0) {
            NSString *raw = [NSString stringWithUTF8String:machine];
            model = wc_marketingName(raw);
        }
    }
    if (ios.length == 0) {
        ios = [UIDevice currentDevice].systemVersion;
    }
    if (ios.length == 0) return model.length ? model : @"";
    if (model.length == 0) model = @"iPhone";
    return [NSString stringWithFormat:@"%@ · iOS %@", model, ios];
}

/// 1–30 转中文数字（一~三十）
static NSString *wc_cnNum(NSInteger n) {
    NSArray<NSString *> *d = @[@"一",@"二",@"三",@"四",@"五",@"六",@"七",@"八",@"九"];
    if (n < 1) return @"";
    if (n <= 9) return d[n - 1];
    if (n == 10) return @"十";
    if (n < 20) return [NSString stringWithFormat:@"十%@", d[n - 11]];
    if (n == 20) return @"二十";
    if (n < 30) return [NSString stringWithFormat:@"二十%@", d[n - 21]];
    return @"三十";
}

/// 农历年月日：月日取内置农历历法并转中文数字，干支年按公历年份推算（春节前后几天可能有一天偏差）
- (NSString *)lunarTextForDate:(NSDate *)date {
    NSCalendar *lunar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierChinese];
    NSDateComponents *c = [lunar components:NSCalendarUnitMonth | NSCalendarUnitDay fromDate:date];
    NSString *mo = [NSString stringWithFormat:@"%@月", wc_cnNum(c.month)];
    NSString *da = wc_cnNum(c.day);

    NSInteger gYear = [[NSCalendar currentCalendar] components:NSCalendarUnitYear fromDate:date].year;
    NSArray<NSString *> *tg = @[@"甲", @"乙", @"丙", @"丁", @"戊", @"己", @"庚", @"辛", @"壬", @"癸"];
    NSArray<NSString *> *dz = @[@"子", @"丑", @"寅", @"卯", @"辰", @"巳", @"午", @"未", @"申", @"酉", @"戌", @"亥"];
    NSString *gz = [NSString stringWithFormat:@"%@%@", tg[(gYear - 4) % 10], dz[(gYear - 4) % 12]];
    return [NSString stringWithFormat:@"%@年 %@%@", gz, mo, da];
}

/// 农历行：农历日期 + 当前节气（开关控制，如「丙午年 十月廿五 · 小雪」）
- (NSString *)lunarTextWithSolarTermForDate:(NSDate *)date {
    NSString *base = [self lunarTextForDate:date];
    BOOL showTerm = [WCPPrefs boolForKey:kWCShowSolarTerm default:YES];
    if (!showTerm) return base;
    NSString *term = wc_currentSolarTerm(date);
    if (term.length == 0) return base;
    return [NSString stringWithFormat:@"%@ · %@", base, term];
}

- (void)startTicker {
    [self stopTicker];
    __weak typeof(self) weakSelf = self;
    self.ticker = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES
                                                block:^(NSTimer * _Nonnull t) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s refreshClockWithSeconds:[WCPPrefs boolForKey:kWCShowSeconds default:YES]];
        s.uptimeLabel.text = [s uptimeText];
        if (!s.powerCell.hidden) s.powerValue.text = [s powerValueText];
        if (!s.batteryCell.hidden) s.batteryValue.text = [s batteryValueText];
        if (!s.currentCell.hidden) s.currentValue.text = [s currentValueText];
        if (!s.cycleCell.hidden) s.cycleValue.text = [s cycleValueText];
        [s refreshHUD];
        [s wc_sampleChargeChart];
    }];
    [self refreshClockWithSeconds:[WCPPrefs boolForKey:kWCShowSeconds default:YES]];
    self.npTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:YES block:^(NSTimer * _Nonnull t) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s wc_refreshNowPlaying];
        // 每 30 秒刷一次状态行（闹钟 / 低电量 / 热点 / 存储内存）
        s.statusTick = (s.statusTick + 1) % 15;
        if (s.statusTick == 0) {
            [s refreshStatusLine];
            [s refreshResourceLine];
        }
    }];
    [self wc_refreshNowPlaying];
    [self startSpeedMonitor];
    [self fetchWeather];
}

- (void)fetchWeather {
    BOOL showWeather = [WCPPrefs boolForKey:kWCShowWeather default:NO];
    NSString *wCity = self.activeWeatherCity.length ? self.activeWeatherCity : [self wc_cityForIndex:0];
    if (!showWeather || wCity.length == 0) {
        self.condition = nil;
        return;
    }

    // ★ 改动1：缓存统一交给 WeatherManager 管（内存 10 分钟 + 磁盘 6 小时），
    //   这里不再维护第二套 900 秒 TTL，避免「双击刷新但界面还是旧值」。
    //   同步取缓存，卡片呼出瞬间就有字，不再出现「天气获取中…」空窗。
    WCCurrentCondition *instant = [[WeatherManager shared] cachedConditionForCity:wCity];
    if (instant && instant.conditionText.length && ![instant.conditionText isEqualToString:@"--"]) {
        self.condition = instant;
        [self refreshPreferences];
        // 命中未过期的内存缓存 → 不用打网络
        if (!instant.stale) return;
    }

    // 网络回来后再覆盖（stale 时会自然刷新）
    __weak typeof(self) weakSelf = self;
    [[WeatherManager shared] requestWeatherForCity:wCity completion:^(WCCurrentCondition *c, NSError *e) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        // 回调可能来自上一次轮播（城市已切换）→ 只认当前城市
        NSString *nowCity = s.activeWeatherCity.length ? s.activeWeatherCity : [s wc_cityForIndex:0];
        if (![nowCity isEqualToString:wCity]) return;

        if (c) s.condition = c;
        [s refreshPreferences];

        // 拿到新数据后补一次降雨/日出（原本只在 refreshPreferences 里触发，这里确保刷新后也更新）
        if (c && c.conditionText.length && ![c.conditionText isEqualToString:@"--"]) {
            [s refreshRainAlertForCity:wCity];
        }
    }];
}

- (void)stopTicker {
    [self.ticker invalidate];
    self.ticker = nil;
    [self.npTimer invalidate];
    self.npTimer = nil;
    [self wc_stopRotation];
    [self wc_stopMusicAnim];
    [self stopSpeedMonitor];
}

#pragma mark - 网速监控

- (void)startSpeedMonitor {
    if (![WCPPrefs boolForKey:kWCShowSpeed default:YES]) return;
    if (!self.speedMonitor) {
        self.speedMonitor = [[SpeedMonitor alloc] init];
        __weak typeof(self) weakSelf = self;
        self.speedMonitor.onUpdate = ^(NSString *up, NSString *down) {
            weakSelf.speedLabel.text = [NSString stringWithFormat:@"↑%@ ↓%@", wc_compactSpeed(up), wc_compactSpeed(down)];
        };
    }
    [self.speedMonitor start];
}

- (void)stopSpeedMonitor {
    [self.speedMonitor stop];
}

#pragma mark - 节假日倒计时

/// 本地内置法定节日（公历日期；农历节日按当年公历日期写入），返回未来最近若干个节日及剩余天数
- (NSString *)holidayCountdownText {
    NSArray<NSDictionary *> *holidays = @[
        @{@"name": @"元旦",     @"y": @2027, @"m": @1,  @"d": @1},
        @{@"name": @"春节",     @"y": @2027, @"m": @2,  @"d": @6},
        @{@"name": @"清明",     @"y": @2027, @"m": @4,  @"d": @5},
        @{@"name": @"劳动节",   @"y": @2027, @"m": @5,  @"d": @1},
        @{@"name": @"端午",     @"y": @2027, @"m": @6,  @"d": @9},
        @{@"name": @"中秋",     @"y": @2027, @"m": @9,  @"d": @15},
        @{@"name": @"国庆",     @"y": @2027, @"m": @10, @"d": @1},
    ];

    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *todayComp = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate date]];
    NSDate *today = [cal dateFromComponents:todayComp];

    NSInteger maxCount = [[WCPPrefs stringForKey:kWCHolidayCount default:@"3"] integerValue];
    maxCount = MAX(1, MIN(4, maxCount));

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSDictionary *h in holidays) {
        NSDateComponents *comp = [[NSDateComponents alloc] init];
        comp.year = [h[@"y"] integerValue];
        comp.month = [h[@"m"] integerValue];
        comp.day = [h[@"d"] integerValue];
        NSDate *hd = [cal dateFromComponents:comp];
        if (!hd) continue;
        NSInteger days = [cal components:NSCalendarUnitDay fromDate:today toDate:hd options:0].day;
        if (days < 0) continue;
        if (days == 0) {
            [parts addObject:[NSString stringWithFormat:@"%@ 今天", h[@"name"]]];
        } else {
            [parts addObject:[NSString stringWithFormat:@"%@ %ld 天", h[@"name"], (long)days]];
        }
        if (parts.count >= maxCount) break;
    }
    return [parts componentsJoinedByString:@" · "];
}

/// 自定义节日/纪念日倒计时：名称 + 日期
/// 兼容 2027-01-01 / 2027/1/1 / 2027.1.1 / 2027年1月1日 / 1-1 / 1月1日 等写法
/// 只写月日、或年份已过（生日、纪念日）时自动顺延到下一次
- (NSString *)customHolidayTextForNameKey:(NSString *)nameKey dateKey:(NSString *)dateKey {
    NSString *name = [[WCPPrefs stringForKey:nameKey default:@""]
                      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *dateStr = [[WCPPrefs stringForKey:dateKey default:@""]
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name.length == 0 && dateStr.length == 0) return @"";
    if (dateStr.length == 0) {
        return name.length ? [NSString stringWithFormat:@"%@ · 未填日期", name] : @"";
    }

    NSInteger y = 0, m = 0, d = 0;
    NSInteger fields = [self parseHolidayFields:dateStr year:&y month:&m day:&d];
    if (fields < 0 || m < 1 || m > 12 || d < 1 || d > 31) {
        NSString *shown = name.length ? name : @"自定义节日";
        return [NSString stringWithFormat:@"%@ · 日期无效", shown];
    }

    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *nowComp = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay)
                                        fromDate:[NSDate date]];
    NSDate *today = [cal startOfDayForDate:[NSDate date]];

    NSInteger year = (fields >= 3 && y > 0) ? y : nowComp.year;
    NSDate *target = nil;
    // 最多往后顺延 3 年，覆盖“只填月日”和“年份已过”的生日/纪念日
    for (NSInteger i = 0; i < 4 && !target; i++) {
        NSDateComponents *c = [[NSDateComponents alloc] init];
        c.year = year + i;
        c.month = m;
        c.day = d;
        NSDate *dt = [cal dateFromComponents:c];
        if (!dt) break;
        dt = [cal startOfDayForDate:dt];
        // dateFromComponents 会把 2 月 30 日这类非法日期滚动到 3 月，这里校验回读的月日是否一致
        NSDateComponents *back = [cal components:(NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:dt];
        if (back.month != m || back.day != d) break;
        if ([cal compareDate:dt toDate:today toUnitGranularity:NSCalendarUnitDay] != NSOrderedAscending) {
            target = dt;
        }
    }
    if (!target) {
        NSString *shown = name.length ? name : @"自定义节日";
        return [NSString stringWithFormat:@"%@ · 日期无效", shown];
    }

    NSInteger days = [cal components:NSCalendarUnitDay fromDate:today toDate:target options:0].day;
    if (days <= 0) return [NSString stringWithFormat:@"%@ · 今天", name.length ? name : @"自定义节日"];
    return [NSString stringWithFormat:@"%@ · 还剩 %ld 天", name.length ? name : @"自定义节日", (long)days];
}

/// 从日期字符串里抽数字：3 段按年月日，2 段按月日，段数写进返回值（<0 表示无法识别）
- (NSInteger)parseHolidayFields:(NSString *)text year:(NSInteger *)year month:(NSInteger *)month day:(NSInteger *)day {
    if (year) *year = 0;
    if (month) *month = 0;
    if (day) *day = 0;

    NSMutableArray<NSNumber *> *nums = [NSMutableArray array];
    NSMutableString *digits = [NSMutableString string];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar ch = [text characterAtIndex:i];
        if (ch >= '0' && ch <= '9') {
            [digits appendFormat:@"%C", ch];
        } else if (digits.length) {
            [nums addObject:@([digits integerValue])];
            [digits setString:@""];
        }
    }
    if (digits.length) [nums addObject:@([digits integerValue])];

    if (nums.count >= 3) {
        NSInteger a = nums[0].integerValue, b = nums[1].integerValue, c = nums[2].integerValue;
        if (a >= 100) {          // 2027-1-1
            if (year) *year = a;
            if (month) *month = b;
            if (day) *day = c;
        } else {                  // 1-1-2027
            if (year) *year = c;
            if (month) *month = a;
            if (day) *day = b;
        }
        return 3;
    }
    if (nums.count == 2) {        // 1-1 / 1月1日
        if (month) *month = nums[0].integerValue;
        if (day) *day = nums[1].integerValue;
        return 2;
    }
    return -1;
}

#pragma mark - 开机时长

- (NSString *)uptimeText {
    struct timeval boottime;
    size_t len = sizeof(boottime);
    int mib[2] = {CTL_KERN, KERN_BOOTTIME};
    if (sysctl(mib, 2, &boottime, &len, NULL, 0) != 0) {
        return @"开机 --";
    }
    NSTimeInterval up = [[NSDate date] timeIntervalSince1970] - boottime.tv_sec;
    if (up < 0) up = 0;
    long days  = (long)(up / 86400);
    long hours = (long)(up / 3600) % 24;
    long mins  = (long)(up / 60) % 60;
    if (days > 0) {
        return [NSString stringWithFormat:@"开机 %ld天%ld时", days, hours];
    }
    return [NSString stringWithFormat:@"开机 %ld时%ld分", hours, mins];
}

#pragma mark - 充电功率 / 电池温度（IOKit）

- (NSString *)powerValueText {
    double w = [BatteryInfo shared].chargingPowerW;
    if (isnan(w)) return @"0.0W";
    return [NSString stringWithFormat:@"%.1fW", w];
}

- (NSString *)batteryValueText {
    double t = [BatteryInfo shared].temperatureCelsius;
    if (isnan(t)) return @"--℃";
    return [NSString stringWithFormat:@"%.1f℃", t];
}

- (NSString *)cycleValueText {
    NSInteger c = [BatteryInfo shared].cycleCount;
    if (c < 0) return @"--";
    return [NSString stringWithFormat:@"%ld", (long)c];
}

- (NSString *)currentValueText {
    double a = [BatteryInfo shared].chargingCurrentA;
    if (isnan(a)) return @"--A";
    return [NSString stringWithFormat:@"%.2fA", a];
}

/// 把 "1.2 MB/s" 压缩成 "1.2M"，适配窄列宽度
static NSString *wc_compactSpeed(NSString *s) {
    NSString *r = [s stringByReplacingOccurrencesOfString:@" B/s" withString:@"B"];
    r = [r stringByReplacingOccurrencesOfString:@" KB/s" withString:@"K"];
    r = [r stringByReplacingOccurrencesOfString:@" MB/s" withString:@"M"];
    return r;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stopTicker];
}

@end

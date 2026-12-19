#import "WCCardDragController.h"
#import <CoreFoundation/CoreFoundation.h>

/// 与主 dylib 同一套偏好 suite
static NSString *const kWCSuite = @"com.jiboteng.weatherclock";
static NSString *const kWCReloadNotifyName = @"com.jiboteng.weatherclock.reload";

static const CGFloat kWCScaleMin = 80.0, kWCScaleMax = 150.0;
static const CGFloat kWCOffsetMin = -80.0, kWCOffsetMax = 120.0;

static void WCPostReload(void) {
    CFNotificationCenterRef c = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kWCReloadNotifyName, NULL, NULL, true);
}

@interface WCCardDragController () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *phoneView;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UILabel *valueLabel;
@property (nonatomic, strong) UISlider *sizeSlider;
@property (nonatomic, strong) UISlider *offsetSlider;
@property (nonatomic, assign) CGFloat cardScale;
@property (nonatomic, assign) CGFloat cardOffset;
@property (nonatomic, assign) CGFloat panStartOffset;
@end

@implementation WCCardDragController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"拖动调整位置";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];

    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuite];
    NSNumber *s = [d objectForKey:@"WCScale"];
    NSNumber *o = [d objectForKey:@"WCCardX"];
    self.cardScale = s ? s.doubleValue : 100.0;
    self.cardOffset = o ? o.doubleValue : 0.0;

    // 说明
    UILabel *hint = [[UILabel alloc] init];
    hint.tag = 1001;
    hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = [UIColor secondaryLabelColor];
    hint.text = @"手指按住下面的卡片左右拖，就是卡片在状态栏下的横向位置；"
                 @"宽度用最下面的滑块调。松手立刻生效，退回桌面点一下状态栏时间就能看到。";
    [self.view addSubview:hint];

    // 手机轮廓
    self.phoneView = [[UIView alloc] init];
    self.phoneView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.phoneView.layer.cornerRadius = 26.0;
    self.phoneView.layer.borderWidth = 1.0;
    self.phoneView.layer.borderColor = [UIColor separatorColor].CGColor;
    self.phoneView.layer.masksToBounds = YES;
    [self.view addSubview:self.phoneView];

    // 顶部状态栏示意
    UILabel *bar = [[UILabel alloc] init];
    bar.tag = 1002;
    bar.text = @"9:41";
    bar.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    bar.textColor = [UIColor secondaryLabelColor];
    bar.textAlignment = NSTextAlignmentCenter;
    [self.phoneView addSubview:bar];

    // 卡片示意
    self.cardView = [[UIView alloc] init];
    self.cardView.backgroundColor = [UIColor colorWithRed:0.16 green:0.55 blue:0.95 alpha:0.85];
    self.cardView.layer.cornerRadius = 12.0;
    self.cardView.layer.masksToBounds = YES;
    [self.phoneView addSubview:self.cardView];

    UILabel *cardText = [[UILabel alloc] init];
    cardText.tag = 1003;
    cardText.text = @"时间卡片";
    cardText.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    cardText.textColor = [UIColor whiteColor];
    cardText.textAlignment = NSTextAlignmentCenter;
    cardText.frame = CGRectMake(0, 0, 200, 44);
    cardText.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.cardView addSubview:cardText];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.delegate = self;
    [self.cardView addGestureRecognizer:pan];
    self.cardView.userInteractionEnabled = YES;

    // 数值
    self.valueLabel = [[UILabel alloc] init];
    self.valueLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightMedium];
    self.valueLabel.textColor = [UIColor labelColor];
    self.valueLabel.textAlignment = NSTextAlignmentCenter;
    self.valueLabel.numberOfLines = 0;
    [self.view addSubview:self.valueLabel];

    // 宽度滑块
    self.sizeSlider = [[UISlider alloc] init];
    self.sizeSlider.minimumValue = kWCScaleMin;
    self.sizeSlider.maximumValue = kWCScaleMax;
    self.sizeSlider.value = self.cardScale;
    [self.sizeSlider addTarget:self action:@selector(sizeChanged:) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.sizeSlider];

    // 左右滑块
    self.offsetSlider = [[UISlider alloc] init];
    self.offsetSlider.minimumValue = kWCOffsetMin;
    self.offsetSlider.maximumValue = kWCOffsetMax;
    self.offsetSlider.value = self.cardOffset;
    [self.offsetSlider addTarget:self action:@selector(offsetChanged:) forControlEvents:UIControlEventValueChanged];
    [self.view addSubview:self.offsetSlider];

    [self refreshCardFrame];
    [self refreshValueLabel];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat safeTop = self.view.safeAreaInsets.top;
    CGFloat safeBottom = self.view.safeAreaInsets.bottom;
    CGFloat hintH = 56.0;
    CGFloat hintY = safeTop + 8.0;

    UILabel *hint = [self.view viewWithTag:1001];
    hint.frame = CGRectMake(20, hintY, w - 40, hintH);

    CGFloat sliderBlockH = 122.0;
    CGFloat availH = self.view.bounds.size.height - (hintY + hintH + 12) - sliderBlockH - safeBottom - 8;
    CGFloat pw = MIN(300.0, w - 72.0);
    CGFloat ph = MIN(pw * 1.85, MAX(availH, 220.0));
    CGFloat px = (w - pw) / 2.0;
    CGFloat py = hintY + hintH + 12;
    self.phoneView.frame = CGRectMake(px, py, pw, ph);
    self.phoneView.layer.cornerRadius = 26.0;

    UILabel *bar = [self.phoneView viewWithTag:1002];
    bar.frame = CGRectMake(0, 6, pw, 14);

    CGFloat sy = py + ph + 10;
    self.valueLabel.frame = CGRectMake(20, sy, w - 40, 34);
    self.sizeSlider.frame = CGRectMake(24, sy + 38, w - 48, 30);
    self.offsetSlider.frame = CGRectMake(24, sy + 78, w - 48, 30);

    [self refreshCardFrame];
}

/// 卡片示意宽高：宽度按百分比换算，位置按偏移量换算
- (void)refreshCardFrame {
    CGFloat pw = self.phoneView.bounds.size.width;
    CGFloat ph = self.phoneView.bounds.size.height;
    if (pw <= 0 || ph <= 0) return;
    CGFloat baseW = pw * 0.56;
    CGFloat cw = baseW * (self.cardScale / 100.0);
    if (cw > pw - 24) cw = pw - 24;
    if (cw < 60) cw = 60;
    CGFloat ch = MIN(96.0, ph * 0.2);
    CGFloat span = pw - cw - 20.0;
    if (span < 1) span = 1;
    CGFloat t = (self.cardOffset - kWCOffsetMin) / (kWCOffsetMax - kWCOffsetMin);
    if (t < 0) t = 0;
    if (t > 1) t = 1;
    CGFloat cx = 10.0 + t * span;
    self.cardView.frame = CGRectMake(cx, 30.0, cw, ch);
    self.cardView.layer.cornerRadius = MIN(12.0, cw / 6.0);
}

- (void)refreshValueLabel {
    self.valueLabel.text = [NSString stringWithFormat:@"宽度 %.0f%%     左右 %.0f pt",
                            self.cardScale, self.cardOffset];
}

- (void)saveAndNotify {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kWCSuite];
    [d setDouble:self.cardScale forKey:@"WCScale"];
    [d setDouble:self.cardOffset forKey:@"WCCardX"];
    [d synchronize];
    WCPostReload();
}

- (void)handlePan:(UIPanGestureRecognizer *)g {
    CGPoint p = [g translationInView:self.phoneView];
    if (g.state == UIGestureRecognizerStateBegan) {
        self.panStartOffset = self.cardOffset;
    }
    CGFloat pw = self.phoneView.bounds.size.width;
    CGFloat baseW = pw * 0.56;
    CGFloat cw = baseW * (self.cardScale / 100.0);
    CGFloat span = pw - cw - 20.0;
    if (span < 1) span = 1;
    CGFloat delta = (p.x / span) * (kWCOffsetMax - kWCOffsetMin);
    CGFloat v = self.panStartOffset + delta;
    if (v < kWCOffsetMin) v = kWCOffsetMin;
    if (v > kWCOffsetMax) v = kWCOffsetMax;
    self.cardOffset = v;
    self.offsetSlider.value = v;
    [self refreshCardFrame];
    [self refreshValueLabel];
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        [self saveAndNotify];
    }
}

- (void)sizeChanged:(UISlider *)s {
    self.cardScale = s.value;
    [self refreshCardFrame];
    [self refreshValueLabel];
    [self saveAndNotify];
}

- (void)offsetChanged:(UISlider *)s {
    self.cardOffset = s.value;
    [self refreshCardFrame];
    [self refreshValueLabel];
    [self saveAndNotify];
}

@end
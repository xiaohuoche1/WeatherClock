#import "WCMiniGauge.h"
#import <AVFoundation/AVFoundation.h>

@interface WCMiniGauge ()
@property (nonatomic, assign) WCMiniGaugeKind kind;
@property (nonatomic, strong) UIView *fill;
@property (nonatomic, strong) UILabel *pctLabel;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, assign) CGFloat ratio;
@end

/// 系统音量（0~1），读不到返回 -1
static double wc_gaugeVolume(void) {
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
    @try {
        return [AVAudioSession sharedInstance].outputVolume;
    } @catch (NSException *e) { }
    return -1;
}

@implementation WCMiniGauge

- (instancetype)initWithKind:(WCMiniGaugeKind)kind {
    self = [super initWithFrame:CGRectMake(0, 0, 26, 52)];
    if (!self) return nil;
    _kind = kind;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.layer.cornerRadius = 9.0;
    self.layer.masksToBounds = YES;
    self.userInteractionEnabled = NO;

    UIColor *accentA = kind == WCMiniGaugeKindBrightness
        ? [UIColor colorWithRed:1.00 green:0.72 blue:0.16 alpha:1]
        : [UIColor colorWithRed:0.22 green:0.60 blue:1.00 alpha:1];
    UIColor *accentB = kind == WCMiniGaugeKindBrightness
        ? [UIColor colorWithRed:1.00 green:0.47 blue:0.10 alpha:1]
        : [UIColor colorWithRed:0.10 green:0.42 blue:0.98 alpha:1];

    self.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:1.0 alpha:0.12]
            : [UIColor colorWithWhite:0.0 alpha:0.06];
    }];

    self.fill = [[UIView alloc] initWithFrame:CGRectZero];
    self.fill.userInteractionEnabled = NO;
    CAGradientLayer *g = [CAGradientLayer layer];
    g.colors = @[(id)accentB.CGColor, (id)accentA.CGColor];
    g.startPoint = CGPointMake(0.5, 1.0);
    g.endPoint = CGPointMake(0.5, 0.0);
    self.fill.layer.mask = g;
    [self addSubview:self.fill];

    self.pctLabel = [[UILabel alloc] init];
    self.pctLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightBold];
    self.pctLabel.textColor = [UIColor secondaryLabelColor];
    self.pctLabel.textAlignment = NSTextAlignmentCenter;
    self.pctLabel.adjustsFontSizeToFitWidth = YES;
    self.pctLabel.minimumScaleFactor = 0.7;
    self.pctLabel.userInteractionEnabled = NO;
    [self addSubview:self.pctLabel];

    self.iconView = [[UIImageView alloc] init];
    self.iconView.contentMode = UIViewContentModeScaleAspectFit;
    self.iconView.tintColor = accentA;
    NSString *sym = kind == WCMiniGaugeKindBrightness ? @"sun.max.fill" : @"speaker.wave.2.fill";
    if (@available(iOS 13.0, *)) {
        self.iconView.image = [UIImage systemImageNamed:sym];
    }
    [self addSubview:self.iconView];

    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:26],
        [self.heightAnchor constraintEqualToConstant:52],
    ]];
    [self refresh];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat fillH = h * self.ratio;
    self.fill.frame = CGRectMake(0, h - fillH, w, fillH);
    CAGradientLayer *g = (CAGradientLayer *)self.fill.layer.mask;
    g.frame = self.fill.bounds;
    self.pctLabel.frame = CGRectMake(0, 6, w, 13);
    self.iconView.frame = CGRectMake((w - 14) / 2.0, 22, 14, 14);
}

- (void)refresh {
    double value = -1;
    if (self.kind == WCMiniGaugeKindBrightness) {
        @try { value = [UIScreen mainScreen].brightness; } @catch (NSException *e) { value = -1; }
    } else {
        value = wc_gaugeVolume();
    }
    if (value < 0) value = 0;
    if (value > 1) value = 1;
    self.ratio = (CGFloat)value;
    self.pctLabel.text = [NSString stringWithFormat:@"%.0f%%", value * 100.0];
    [self setNeedsLayout];
}

@end
#import "WCWeatherFXView.h"
#import <QuartzCore/QuartzCore.h>

typedef NS_ENUM(NSInteger, WCFXKind) {
    WCFXKindNone = 0,
    WCFXKindSun,
    WCFXKindCloud,
    WCFXKindRain,
    WCFXKindSnow,
    WCFXKindStorm,
    WCFXKindFog,
};

/// 生成一枚纯色粒子图（雨丝是竖胶囊，雪点是圆），用位图上下文画，避免依赖 block
static CGImageRef wc_copyParticle(CGFloat w, CGFloat h, UIColor *color) {
    CGFloat scale = 2.0;
    size_t px = (size_t)MAX(1.0, w * scale);
    size_t py = (size_t)MAX(1.0, h * scale);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, px, py, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return NULL;
    CGContextSetShouldAntialias(ctx, true);
    CGContextClearRect(ctx, CGRectMake(0, 0, px, py));
    CGFloat r = 1, g = 1, b = 1, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        r = g = b = 1; a = 0.5;
    }
    CGContextSetRGBFillColor(ctx, r, g, b, a);
    CGRect rect = CGRectMake(0, 0, px, py);
    CGFloat rad = MAX(0.0, MIN(px, py) / 2.0);
    CGPathRef path = CGPathCreateWithRoundedRect(rect, rad, rad, NULL);
    CGContextAddPath(ctx, path);
    CGContextFillPath(ctx);
    CGPathRelease(path);
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return img;
}

@interface WCWeatherFXView ()
@property (nonatomic, assign) WCFXKind kind;
@property (nonatomic, assign) BOOL active;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) BOOL applied;
@property (nonatomic, strong) CAEmitterLayer *emitter;
@property (nonatomic, strong) CAGradientLayer *sunGlow;
@property (nonatomic, strong) CAGradientLayer *sweep;
@property (nonatomic, strong) NSMutableArray<CAGradientLayer *> *drifts;
@property (nonatomic, strong) CALayer *flash;
@end

@implementation WCWeatherFXView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        self.clipsToBounds = YES;
        self.opaque = NO;
        _kind = WCFXKindNone;
        _active = YES;
        _dark = NO;
        _drifts = [NSMutableArray array];
        [self wc_buildLayers];
    }
    return self;
}

#pragma mark - 图层搭建

- (void)wc_buildLayers {
    self.emitter = [CAEmitterLayer layer];
    self.emitter.emitterShape = kCAEmitterLayerLine;
    self.emitter.emitterMode = kCAEmitterLayerSurface;
    self.emitter.renderMode = kCAEmitterLayerUnordered;
    self.emitter.birthRate = 0;
    self.emitter.seed = 20261213;
    [self.layer addSublayer:self.emitter];

    CAGradientLayer *sun = [CAGradientLayer layer];
    sun.type = kCAGradientLayerRadial;
    sun.colors = @[(id)[UIColor colorWithRed:1.00 green:0.82 blue:0.42 alpha:0.42].CGColor,
                   (id)[UIColor colorWithRed:1.00 green:0.72 blue:0.30 alpha:0.16].CGColor,
                   (id)[UIColor clearColor].CGColor];
    sun.locations = @[@0.0, @0.45, @1.0];
    sun.startPoint = CGPointMake(0.5, 0.5);
    sun.endPoint = CGPointMake(1.0, 1.0);
    sun.hidden = YES;
    self.sunGlow = sun;
    [self.layer addSublayer:sun];

    CAGradientLayer *sweep = [CAGradientLayer layer];
    sweep.colors = @[(id)[UIColor clearColor].CGColor,
                     (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
                     (id)[UIColor colorWithWhite:1.0 alpha:0.13].CGColor,
                     (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
                     (id)[UIColor clearColor].CGColor];
    sweep.locations = @[@0.0, @0.38, @0.5, @0.62, @1.0];
    sweep.startPoint = CGPointMake(0.0, 0.0);
    sweep.endPoint = CGPointMake(1.0, 0.0);
    sweep.hidden = YES;
    self.sweep = sweep;
    [self.layer addSublayer:sweep];

    for (NSInteger i = 0; i < 4; i++) {
        CAGradientLayer *band = [CAGradientLayer layer];
        CGFloat a = (i == 2) ? 0.09 : 0.15;
        band.colors = @[(id)[UIColor clearColor].CGColor,
                        (id)[UIColor colorWithWhite:1.0 alpha:a].CGColor,
                        (id)[UIColor clearColor].CGColor];
        band.locations = @[@0.0, @0.5, @1.0];
        band.startPoint = CGPointMake(0.0, 0.5);
        band.endPoint = CGPointMake(1.0, 0.5);
        band.hidden = YES;
        [self.layer addSublayer:band];
        [self.drifts addObject:band];
    }

    CALayer *flash = [CALayer layer];
    flash.backgroundColor = [UIColor colorWithWhite:1.0 alpha:1.0].CGColor;
    flash.opacity = 0.0f;
    flash.hidden = YES;
    self.flash = flash;
    [self.layer addSublayer:flash];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    self.emitter.frame = b;
    self.emitter.emitterPosition = CGPointMake(b.size.width * 0.5, -14.0);
    self.emitter.emitterSize = CGSizeMake(b.size.width * 1.1, 1.0);

    CGFloat sunSide = MIN(MAX(b.size.width * 0.72, 150.0), 260.0);
    self.sunGlow.frame = CGRectMake(b.size.width - sunSide * 0.62,
                                    -sunSide * 0.34,
                                    sunSide, sunSide);

    self.sweep.frame = CGRectMake(-b.size.width * 0.6, -30.0,
                                  b.size.width * 0.45, b.size.height + 60.0);
    self.sweep.transform = CATransform3DMakeRotation(-0.38, 0, 0, 1);

    CGFloat ys[4] = {0.10, 0.34, 0.62, 0.84};
    for (NSInteger i = 0; i < (NSInteger)self.drifts.count; i++) {
        CAGradientLayer *band = self.drifts[i];
        CGFloat w = b.size.width * (i % 2 == 0 ? 0.82 : 0.66);
        CGFloat h = MAX(16.0, b.size.height * (i == 2 ? 0.12 : 0.10));
        band.frame = CGRectMake(-w, b.size.height * ys[i], w, h);
    }

    self.flash.frame = b;
    [CATransaction commit];

    // 首次上屏时尺寸还是 0，这里补一次装配
    if (!self.applied && self.window && b.size.width > 10 && b.size.height > 10) {
        [self wc_applyKind];
    }
}

#pragma mark - 对外接口

- (void)setConditionText:(NSString *)cond {
    WCFXKind k = WCFXKindCloud;
    if (cond.length == 0) {
        k = WCFXKindCloud;
    } else if ([cond containsString:@"雷"]) {
        k = WCFXKindStorm;
    } else if ([cond containsString:@"雪"]) {
        k = WCFXKindSnow;
    } else if ([cond containsString:@"雨"]) {
        k = WCFXKindRain;
    } else if ([cond containsString:@"雾"] || [cond containsString:@"霾"]) {
        k = WCFXKindFog;
    } else if ([cond containsString:@"晴"]) {
        k = WCFXKindSun;
    } else {
        k = WCFXKindCloud;
    }
    if (k == self.kind) {
        [self wc_applyKind];
        return;
    }
    self.kind = k;
    [self wc_applyKind];
}

- (void)setActive:(BOOL)active {
    if (_active == active) {
        [self wc_applyKind];
        return;
    }
    _active = active;
    [self wc_applyKind];
}

- (void)setDarkMode:(BOOL)dark {
    if (_dark == dark) return;
    _dark = dark;
    [self wc_applyKind];
}

- (BOOL)isRunning {
    return _active && self.kind != WCFXKindNone && self.emitter.birthRate > 0.01;
}

#pragma mark - 动效装配

- (void)wc_stopAll {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.emitter.birthRate = 0.0f;
    self.emitter.emitterCells = nil;
    self.sunGlow.hidden = YES;
    self.sweep.hidden = YES;
    self.flash.hidden = YES;
    for (CAGradientLayer *band in self.drifts) band.hidden = YES;
    [CATransaction commit];
    self.applied = NO;
    [self.sunGlow removeAllAnimations];
    [self.sweep removeAllAnimations];
    [self.flash removeAllAnimations];
    for (CAGradientLayer *band in self.drifts) [band removeAllAnimations];
}

- (CAEmitterCell *)wc_cellWithImage:(CGImageRef)img
                              birth:(float)birth
                           lifetime:(float)life
                           velocity:(float)velocity
                              scale:(CGFloat)scale
                         yAccel:(CGFloat)accel
                           spread:(CGFloat)spread {
    CAEmitterCell *cell = [CAEmitterCell emitterCell];
    cell.contents = (__bridge id)img;
    cell.birthRate = birth;
    cell.lifetime = life;
    cell.lifetimeRange = life * 0.28;
    cell.velocity = velocity;
    cell.velocityRange = velocity * 0.30;
    cell.emissionLongitude = -M_PI_2 + 0.10;
    cell.emissionRange = spread;
    cell.yAcceleration = accel;
    cell.scale = scale;
    cell.scaleRange = scale * 0.28;
    cell.alphaSpeed = -0.10;
    cell.spinRange = 0.0;
    return cell;
}

- (UIColor *)wc_particleColor {
    if (self.dark) return [UIColor colorWithWhite:1.0 alpha:0.55];
    return [UIColor colorWithWhite:0.38 alpha:0.42];
}

- (void)wc_applyKind {
    [self wc_stopAll];
    if (!self.active || !self.window) {
        return;
    }
    CGRect b = self.bounds;
    if (b.size.width < 10 || b.size.height < 10) return;

    BOOL showSun = (self.kind == WCFXKindSun);
    BOOL showCloud = (self.kind == WCFXKindCloud || self.kind == WCFXKindRain ||
                      self.kind == WCFXKindStorm || self.kind == WCFXKindFog);
    BOOL showFog = (self.kind == WCFXKindFog);

    if (showSun) {
        self.sunGlow.hidden = NO;
        self.sweep.hidden = NO;
        [self wc_addBreathTo:self.sunGlow from:0.55 to:1.0 duration:4.6 key:@"sunBreath"];
        [self wc_addSweepFrom:-b.size.width * 0.6 to:b.size.width * 1.05 duration:6.8];
    }
    if (showCloud) {
        NSInteger idx = 0;
        for (CAGradientLayer *band in self.drifts) {
            BOOL bandOn = (idx < 3) || showFog;
            if (!bandOn) { idx++; continue; }
            band.hidden = NO;
            CGFloat dur = showFog ? (26.0 + idx * 5.0) : (24.0 + idx * 7.0);
            BOOL forward = (idx % 2 == 0);
            [self wc_addDriftTo:band duration:dur forward:forward width:b.size.width];
            idx++;
        }
        if (showFog) {
            for (CAGradientLayer *band in self.drifts) band.hidden = NO;
        }
    }

    CGImageRef img = NULL;
    if (self.kind == WCFXKindRain || self.kind == WCFXKindStorm) {
        img = wc_copyParticle(1.6, 13.0, [self wc_particleColor]);
        if (img) {
            CAEmitterCell *cell = [self wc_cellWithImage:img
                                                   birth:(self.kind == WCFXKindStorm ? 20.0f : 13.0f)
                                                lifetime:1.35
                                                velocity:(self.kind == WCFXKindStorm ? 660.0 : 520.0)
                                                   scale:0.55
                                                  yAccel:260.0
                                                  spread:0.16];
            self.emitter.emitterCells = @[cell];
            self.emitter.birthRate = 1.0f;
            CFRelease(img);
        }
        if (self.kind == WCFXKindStorm) {
            self.flash.hidden = NO;
            [self wc_addLightningFlash];
        }
    } else if (self.kind == WCFXKindSnow) {
        img = wc_copyParticle(5.2, 5.2, [self wc_particleColor]);
        if (img) {
            CAEmitterCell *cell = [self wc_cellWithImage:img
                                                   birth:6.0f
                                                lifetime:5.4
                                                velocity:34.0
                                                   scale:0.75
                                                  yAccel:5.0
                                                  spread:0.55];
            self.emitter.emitterCells = @[cell];
            self.emitter.birthRate = 1.0f;
            CFRelease(img);
        }
    }
}

- (void)wc_addBreathTo:(CALayer *)layer from:(CGFloat)a to:(CGFloat)b duration:(CFTimeInterval)d key:(NSString *)key {
    if ([layer animationForKey:key]) return;
    CABasicAnimation *an = [CABasicAnimation animationWithKeyPath:@"opacity"];
    an.fromValue = @(a);
    an.toValue = @(b);
    an.duration = d;
    an.autoreverses = YES;
    an.repeatCount = HUGE_VALF;
    an.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [layer addAnimation:an forKey:key];
}

- (void)wc_addSweepFrom:(CGFloat)x0 to:(CGFloat)x1 duration:(CFTimeInterval)d {
    CABasicAnimation *an = [CABasicAnimation animationWithKeyPath:@"position.x"];
    an.fromValue = @(x0);
    an.toValue = @(x1);
    an.duration = d;
    an.repeatCount = HUGE_VALF;
    an.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [self.sweep addAnimation:an forKey:@"sweep"];
}

- (void)wc_addDriftTo:(CAGradientLayer *)band duration:(CFTimeInterval)d forward:(BOOL)forward width:(CGFloat)w {
    CABasicAnimation *an = [CABasicAnimation animationWithKeyPath:@"position.x"];
    CGFloat from = forward ? -w * 0.6 : w * 1.4;
    CGFloat to = forward ? w * 1.4 : -w * 0.6;
    an.fromValue = @(from);
    an.toValue = @(to);
    an.duration = d;
    an.repeatCount = HUGE_VALF;
    an.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
    [band addAnimation:an forKey:@"drift"];
}

- (void)wc_addLightningFlash {
    CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    k.values = @[@0.0, @0.0, @0.46, @0.04, @0.30, @0.0];
    k.keyTimes = @[@0.0, @0.88, @0.915, @0.935, @0.955, @1.0];
    k.duration = 8.5;
    k.repeatCount = HUGE_VALF;
    [self.flash addAnimation:k forKey:@"lightning"];
}

#pragma mark - 生命周期

- (void)didMoveToWindow {
    [super didMoveToWindow];
    // 卡片离屏（锁屏卡收起、面板关闭）时立刻停掉动画，不留后台耗电
    if (!self.window) {
        [self wc_stopAll];
    } else {
        [self setNeedsLayout];
        [self wc_applyKind];
    }
}

- (void)willMoveToSuperview:(UIView *)newSuperview {
    [super willMoveToSuperview:newSuperview];
    if (!newSuperview) [self wc_stopAll];
}

@end
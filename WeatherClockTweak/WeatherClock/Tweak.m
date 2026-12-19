#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "WeatherClockView.h"
#import "WeatherClockPrefs.h"
#import <signal.h>
#import <execinfo.h>
#import <fcntl.h>
#import <unistd.h>
#import <string.h>
#import <dlfcn.h>
#import <sys/stat.h>

#pragma mark - 崩溃采集（把异常/信号栈写入文件，便于离线定位）

// 候选可写路径，依次尝试
static const char *wc_log_paths[] = {
    "/var/mobile/Documents/WCCrash.log",
    "/tmp/WCCrash.log",
    "/var/mobile/WCCrash.log",
};

static void wc_crash_write(const char *msg, size_t len) {
    for (size_t i = 0; i < sizeof(wc_log_paths) / sizeof(wc_log_paths[0]); i++) {
        const char *path = wc_log_paths[i];
        // 确保所在目录存在
        char dir[256];
        snprintf(dir, sizeof(dir), "%s", path);
        char *slash = strrchr(dir, '/');
        if (slash) { *slash = '\0'; mkdir(dir, 0755); }
        int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) { write(fd, msg, len); close(fd); return; }
    }
}

static void wc_log_line(const char *line) {
    wc_crash_write(line, strlen(line));
    wc_crash_write("\n", 1);
}

static void wc_dump_backtrace(void) {
    void *callstack[40];
    int cnt = backtrace(callstack, 40);
    char buf[64];
    for (int i = 0; i < cnt; i++) {
        int n = snprintf(buf, sizeof(buf), "  #%02d  %p\n", i, callstack[i]);
        wc_crash_write(buf, n);
    }
}

static void wc_signal_handler(int sig) {
    char buf[128];
    int n = snprintf(buf, sizeof(buf), "\n==== signal %d (%s) ====\n", sig, strsignal(sig));
    wc_crash_write(buf, n);
    wc_dump_backtrace();
    signal(sig, SIG_DFL);
    raise(sig);
}

static void wc_ns_exception_handler(NSException *e) {
    const char *name = e.name.UTF8String ?: "?";
    const char *reason = e.reason.UTF8String ?: "?";
    char buf[1024];
    int n = snprintf(buf, sizeof(buf), "\n==== NSException ====\nname: %s\nreason: %s\n", name, reason);
    wc_crash_write(buf, n);
    wc_dump_backtrace();
}

static void wc_install_crash_guard(void) {
    NSSetUncaughtExceptionHandler(&wc_ns_exception_handler);
    int sigs[] = {SIGABRT, SIGSEGV, SIGBUS, SIGTRAP, SIGILL, SIGFPE};
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) {
        signal(sigs[i], wc_signal_handler);
    }
    wc_log_line("[guard] crash guard installed");
}

#pragma mark - 诊断日志（dump 状态栏层级，定位时间控件）

static const char *wc_debug_paths[] = {
    "/var/mobile/Documents/WCDebug.log",
    "/tmp/WCDebug.log",
};

static void wc_debug_write(NSString *msg) {
    const char *b = msg.UTF8String ?: "";
    for (size_t i = 0; i < sizeof(wc_debug_paths) / sizeof(wc_debug_paths[0]); i++) {
        const char *path = wc_debug_paths[i];
        int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) { write(fd, b, strlen(b)); write(fd, "\n", 1); close(fd); return; }
    }
}

#pragma mark - 层叠窗口

/// 状态栏之上的透明拦截窗口：只拦截时间区域与卡片区域的触摸，其余位置放行给系统
@interface WCCatcherWindow : UIWindow
@property (nonatomic, weak) UIView *tapRegion;
@property (nonatomic, weak) UIView *panelView;
@property (nonatomic, weak) UIView *timeRegion;
@property (nonatomic, assign) BOOL fallbackEnabled;
/// 有 App 在前台且卡片显示时：吞下这一下触摸，用来关闭卡片（App 内点空白关闭）
@property (nonatomic, assign) BOOL captureOutside;
@end

@implementation WCCatcherWindow

/// 不抢占键盘焦点
- (BOOL)canBecomeKeyWindow { return NO; }

- (BOOL)wc_pointInside:(UIView *)view point:(CGPoint)point {
    if (!view || view.hidden || view.alpha < 0.01 || !view.superview) return NO;
    CGPoint p = [view convertPoint:point fromView:nil];  // nil = 窗口坐标系
    return CGRectContainsPoint(view.bounds, p);
}

/// 落在真实时间视图内时放行给系统；卡片区域、热区拦截；其余位置放行系统（不吞触摸，保证桌面滑动）
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if ([self wc_pointInside:self.timeRegion point:point]) return nil;
    BOOL inPanel = [self wc_pointInside:self.panelView point:point];
    if (inPanel) {
        UIView *hit = [super hitTest:point withEvent:event];
        return (hit == self || !hit) ? nil : hit;
    }
    BOOL inTap = self.fallbackEnabled && [self wc_pointInside:self.tapRegion point:point];
    if (inTap) {
        UIView *hit = [super hitTest:point withEvent:event];
        return (hit == self || !hit) ? nil : hit;
    }
    // App 在前台时：空白处的这一下触摸由本窗口吞下（不再穿透给 App），
    // sendEvent 里观察到手指抬起就把卡片收起，等价于「App 内点空白关闭」
    if (self.captureOutside) return self;
    return nil;
}

@end

#pragma mark - 控制器

@interface WeatherClockController : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
+ (void)wc_installSendEventHook;
- (void)preferencesChanged;
- (void)startup;
- (void)wc_handleOutsideTouch:(UIEvent *)event;
- (CGRect)wc_zoneRect;
- (void)wc_refreshZonePreview;
- (void)wc_scheduleAutoDismiss;
@end

/// 设置页每次改动（或点右上角「生效」）都会发这个 Darwin 通知；
/// 跨进程的 NSUserDefaultsDidChangeNotification 在 SpringBoard 里不可靠，才走这条路
static void wc_prefs_darwin_cb(CFNotificationCenterRef center, void *observer,
                               CFNotificationName name, const void *object, CFDictionaryRef info) {
    [[WeatherClockController shared] preferencesChanged];
}


@implementation WeatherClockController {
    WCCatcherWindow *_win;
    UIView *_catcher;
    UITapGestureRecognizer *_tap;
    UILongPressGestureRecognizer *_longPress;
    __weak UIView *_timeView;
    NSArray<UIGestureRecognizer *> *_timeGestures;
    dispatch_source_t _reprobeTimer;
    WeatherClockView *_panel;
    NSTimeInterval _panelBornAt;
    BOOL _panelIsland;
    CGFloat _panelCardW;
    NSLayoutConstraint *_islandXCon;
    NSLayoutConstraint *_islandYCon;
    NSLayoutConstraint *_islandWCon;
    NSLayoutConstraint *_plainWCon;
    NSLayoutConstraint *_plainLeadCon;
    NSTimer *_autoDismissTimer;
    WeatherClockView *_lockCard;
    NSLayoutConstraint *_lockCardWCon;
    NSLayoutConstraint *_lockCardTopCon;
    NSLayoutConstraint *_lockCardHCon;
    NSTimer *_lockWatchTimer;
}

+ (instancetype)shared {
    static WeatherClockController *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        // 开启设备朝向上报，UIDevice.orientation 才会随横竖握更新
        [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        (__bridge const void *)(self),
                                        wc_prefs_darwin_cb,
                                        CFSTR("com.jiboteng.weatherclock.reload"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self
               selector:@selector(preferencesChanged)
                   name:NSUserDefaultsDidChangeNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(teardown)
                   name:UIApplicationDidEnterBackgroundNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(teardown)
                   name:UIApplicationWillResignActiveNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(teardown)
                   name:UISceneDidDisconnectNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(teardown)
                   name:UISceneWillDeactivateNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(ensureOverlay)
                   name:UIApplicationWillEnterForegroundNotification
                 object:nil];
        [nc addObserver:self
               selector:@selector(orientationChanged)
                   name:UIDeviceOrientationDidChangeNotification
                 object:nil];
        // 低频定时复查：系统时间视图可能在主屏/锁屏/切 App 时重建，重新挂载真视图手势
        __weak typeof(self) weakSelf = self;
        _reprobeTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(_reprobeTimer, dispatch_time(DISPATCH_TIME_NOW, 2.0 * NSEC_PER_SEC), 2.0 * NSEC_PER_SEC, 0);
        dispatch_source_set_event_handler(_reprobeTimer, ^{ [weakSelf wc_reprobeTimeTarget]; });
        dispatch_resume(_reprobeTimer);
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

/// 场景退出/断开/失活：隐藏并释放窗口与面板，避免层级切换后残留野指针
- (void)teardown {
    @try {
        if (_reprobeTimer) { dispatch_source_cancel(_reprobeTimer); _reprobeTimer = nil; }
        if (_lockWatchTimer) { [_lockWatchTimer invalidate]; _lockWatchTimer = nil; }
        if (_lockCard) {
            [_lockCard stopTicker];
            [_lockCard removeFromSuperview];
            _lockCard = nil;
            _lockCardWCon = nil;
            _lockCardTopCon = nil;
            _lockCardHCon = nil;
        }
        [self wc_detachTimeGestures];
        if (_panel) {
            [_panel stopTicker];
            [_panel removeFromSuperview];
            _panel = nil;
        }
        if (_win) {
            _win.panelView = nil;
            _win.tapRegion = nil;
            _win.timeRegion = nil;
            [_win.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
            _win.hidden = YES;
        }
        _win = nil;
        _catcher = nil;
        _tap = nil;
        _longPress = nil;
    } @catch (NSException *e) { }
}

- (void)ensureOverlay {
    if (_win) return;
    @try { [self setupOverlay]; } @catch (NSException *e) { }
}

#pragma mark 启动

- (void)startup {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        wc_log_line("[guard] overlay setup begin");
        @try {
            [[WeatherClockController class] wc_installSendEventHook];
            [self setupOverlay];
            [self wc_dumpHierarchy];
        } @catch (NSException *e) { }
    });
}

- (void)setupOverlay {
    if (_win) return;
    // 总开关关闭：不建拦截窗口，状态栏触摸完全放行给系统
    if (![WCPPrefs boolForKey:kWCEnabled default:YES]) return;

    @try {
        // 优先挂到当前活跃的 UIWindowScene，否则退回 initWithFrame
        UIWindowScene *scene = nil;
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            if (s.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)s; break; }
            if (!scene) scene = (UIWindowScene *)s;
        }

        if (scene) {
            _win = [[WCCatcherWindow alloc] initWithWindowScene:scene];
            _win.frame = scene.coordinateSpace.bounds;
        } else {
            _win = [[WCCatcherWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
        }

        _win.windowLevel = UIWindowLevelStatusBar + 2;
        _win.backgroundColor = [UIColor clearColor];

        // 触发热区矩形：固定状态栏时间块位置
        CGRect zone = [self wc_zoneRect];
        _catcher = [[UIView alloc] initWithFrame:zone];
        [self wc_refreshZonePreview];
        _catcher.userInteractionEnabled = YES;
        [_win addSubview:_catcher];

        _win.fallbackEnabled = YES;
        _win.tapRegion = _catcher;
        [self wc_rebuildGesture];
        [self wc_attachTimeView];
        [self wc_refreshCatchable];
        _win.hidden = NO;
        [self wc_startLockWatch];
    } @catch (NSException *e) {
        _win = nil;
        _catcher = nil;
    }
}

/// 按设置的呼出方式在指定视图上安装手势：单击 / 双击 / 长按，返回装好的手势
- (NSArray<UIGestureRecognizer *> *)wc_gesturesForView:(UIView *)v {
    NSMutableArray<UIGestureRecognizer *> *g = [NSMutableArray array];
    NSString *mode = [WCPPrefs stringForKey:kWCGestureMode default:@"single"];
    if ([mode isEqualToString:@"long"]) {
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        lp.minimumPressDuration = 0.35;
        [v addGestureRecognizer:lp];
        [g addObject:lp];
    } else {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
        tap.numberOfTapsRequired = [mode isEqualToString:@"double"] ? 2 : 1;
        [v addGestureRecognizer:tap];
        [g addObject:tap];
    }
    return g;
}

/// 兜底矩形热区上的手势（真视图缺失/重建期间仍可呼出）
- (void)wc_rebuildGesture {
    if (!_catcher) return;
    if (_tap) { [_catcher removeGestureRecognizer:_tap]; _tap = nil; }
    if (_longPress) { [_catcher removeGestureRecognizer:_longPress]; _longPress = nil; }
    if (!_win.fallbackEnabled) return;

    NSArray<UIGestureRecognizer *> *gs = [self wc_gesturesForView:_catcher];
    for (UIGestureRecognizer *g in gs) {
        if ([g isKindOfClass:[UITapGestureRecognizer class]]) _tap = (UITapGestureRecognizer *)g;
        else if ([g isKindOfClass:[UILongPressGestureRecognizer class]]) _longPress = (UILongPressGestureRecognizer *)g;
    }
}

#pragma mark 真实时间视图定位（优先）+ 热区兜底

/// 判断文本是否为状态栏时间（24h "14:05" / 12h "2:05 PM"）
- (BOOL)wc_textIsTime:(NSString *)text {
    if (text.length == 0) return NO;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\d{1,2}:\\d{2}" options:0 error:nil];
    return [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

/// 触发热区矩形（固定为状态栏时间块位置，pt）
- (CGRect)wc_zoneRect {
    // 灵动岛模式：触发区放在屏幕上方正中的岛体区域，不再用状态栏时间热区
    if ([WCPPrefs boolForKey:kWCDynamicIsland default:NO]) {
        CGRect sb = _win ? _win.bounds : [UIScreen mainScreen].bounds;
        // 岛体红区可调，只取居中一小块，避免铺满灵动岛影响系统功能
        CGFloat iw = (CGFloat)[WCPPrefs integerForKey:kWCIslandZoneW default:88];
        CGFloat ih = (CGFloat)[WCPPrefs integerForKey:kWCIslandZoneH default:32];
        iw = MAX(40, MIN(200, iw));
        ih = MAX(20, MIN(48, ih));
        return CGRectMake((sb.size.width - iw) / 2.0, 8 + (44 - ih) / 2.0, iw, ih);
    }
    CGFloat x = (CGFloat)[WCPPrefs integerForKey:kWCZoneX default:40];
    CGFloat y = (CGFloat)[WCPPrefs integerForKey:kWCZoneY default:18];
    CGFloat w = (CGFloat)[WCPPrefs integerForKey:kWCZoneW default:70];
    CGFloat h = (CGFloat)[WCPPrefs integerForKey:kWCZoneH default:25];
    if (w <= 0) w = 70;
    if (h <= 0) h = 25;
    return CGRectMake(x, y, w, h);
}

/// 热区预览：开关开启时红色半透明标出，否则保持近乎透明
- (void)wc_refreshZonePreview {
    if (!_catcher) return;
    BOOL on = [WCPPrefs boolForKey:kWCZonePreview default:NO];
    _catcher.backgroundColor = on
        ? [UIColor colorWithRed:1.0 green:0.0 blue:0.0 alpha:0.35]
        : [UIColor colorWithWhite:0.5 alpha:0.001];
}

/// 候选是否位于顶部状态栏条带内（排除桌面挂件 y=72 与锁屏大时钟 高129）
- (BOOL)wc_isStatusBarCandidate:(UIView *)v {
    if (!v) return NO;
    CGRect f = v.frame;
    if (f.origin.y > 54) return NO;
    if (f.size.height > 40) return NO;
    return YES;
}

/// 递归在视图树里找时间显示视图：优先类名含 Time/Clock，其次文本匹配时间的 label
- (UIView *)wc_searchTimeView:(UIView *)view {
    if (!view) return nil;
    NSString *cls = NSStringFromClass([view class]);
    BOOL selfWidget = [cls hasPrefix:@"UnduoClock"];
    if (!selfWidget && ([cls containsString:@"Time"] || [cls containsString:@"Clock"]) && [self wc_isStatusBarCandidate:view]) return view;
    if ([view isKindOfClass:[UILabel class]] && [self wc_textIsTime:[(UILabel *)view text]] && [self wc_isStatusBarCandidate:view]) return view;
    for (UIView *sub in view.subviews) {
        UIView *hit = [self wc_searchTimeView:sub];
        if (hit) return hit;
    }
    return nil;
}

/// 遍历所有窗口定位真实时间视图（状态栏层级可能随主屏/锁屏/App 切换重建）
- (UIView *)wc_locateTimeView {
    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;
    for (UIWindow *w in windows) {
        UIView *hit = [self wc_searchTimeView:w];
        if (hit) return hit;
    }
    return nil;
}

- (void)wc_detachTimeGestures {
    for (UIGestureRecognizer *g in _timeGestures) {
        [g.view removeGestureRecognizer:g];
    }
    _timeGestures = nil;
    _timeView = nil;
}

/// 给真实时间视图挂手势；挂不上则保留兜底矩形热区
- (void)wc_attachTimeView {
    // 灵动岛模式：不接管状态栏时间视图，只在岛体区域响应
    if ([WCPPrefs boolForKey:kWCDynamicIsland default:NO]) {
        [self wc_detachTimeGestures];
        _timeView = nil;
        if (_win) _win.timeRegion = nil;
        return;
    }
    UIView *tv = [self wc_locateTimeView];
    if (!tv) { [self wc_detachTimeGestures]; if (_win) _win.timeRegion = nil; return; }
    if (_timeView == tv) { if (_win) _win.timeRegion = tv; return; }
    [self wc_detachTimeGestures];
    _timeView = tv;
    _timeGestures = [self wc_gesturesForView:tv];
    tv.userInteractionEnabled = YES;
    if (_win) _win.timeRegion = tv;
}

/// 定时复查：真视图丢失/重建后重新挂载，并同步放行区域
- (void)wc_reprobeTimeTarget {
    @try {
        [self wc_attachTimeView];
    } @catch (NSException *e) { }
}

#pragma mark 诊断 dump

- (id)wc_kvcSafe:(id)obj key:(NSString *)key {
    if (!obj) return nil;
    @try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

- (void)wc_dumpLayer:(CALayer *)layer depth:(NSInteger)depth out:(NSMutableString *)out {
    if (!layer) return;
    NSString *cls = NSStringFromClass([layer class]);
    NSString *nm = layer.name ?: @"";
    NSString *txt = @"";
    if ([layer isKindOfClass:[CATextLayer class]]) {
        id s = [(CATextLayer *)layer string];
        if ([s isKindOfClass:[NSString class]]) txt = s;
    }
    if (!txt.length) {
        id sv = [self wc_kvcSafe:layer key:@"text"];
        if ([sv isKindOfClass:[NSString class]]) txt = sv;
    }
    if (!txt.length) {
        id av = [self wc_kvcSafe:layer key:@"attributedText"];
        if ([av isKindOfClass:[NSAttributedString class]]) txt = [(NSAttributedString *)av string];
    }
    NSMutableString *line = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [line appendString:@"  "];
    [line appendFormat:@"[L]%@%@%@", cls,
        nm.length ? [NSString stringWithFormat:@" name=%@", nm] : @"",
        txt.length ? [NSString stringWithFormat:@" text=%@", txt] : @""];
    [out appendFormat:@"%@\n", line];
    for (CALayer *sl in layer.sublayers) [self wc_dumpLayer:sl depth:depth + 1 out:out];
}

- (void)wc_dumpView:(UIView *)v depth:(NSInteger)depth out:(NSMutableString *)out {
    if (!v) return;
    NSString *cls = NSStringFromClass([v class]);
    NSString *txt = [v isKindOfClass:[UILabel class]] ? ((UILabel *)v).text : @"";
    NSMutableString *line = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [line appendString:@"  "];
    [line appendFormat:@"%@ frame=(%.0f,%.0f,%.0f,%.0f) hidden=%d a=%.2f",
        cls, v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height, v.hidden, v.alpha];
    if (txt.length) [line appendFormat:@" text=%@", txt];
    [out appendFormat:@"%@\n", line];
    [self wc_dumpLayer:v.layer depth:depth + 1 out:out];
    for (UIView *sub in v.subviews) [self wc_dumpView:sub depth:depth + 1 out:out];
}

- (NSString *)wc_objDesc:(id)obj {
    if (!obj) return @"nil";
    if ([obj isKindOfClass:[UIView class]]) {
        UIView *v = obj;
        NSString *t = [v isKindOfClass:[UILabel class]] ? [(UILabel *)v text] : @"";
        return [NSString stringWithFormat:@"%@ frame=(%.0f,%.0f,%.0f,%.0f) hidden=%d a=%.2f%@",
            NSStringFromClass([v class]), v.frame.origin.x, v.frame.origin.y, v.frame.size.width, v.frame.size.height, v.hidden, v.alpha,
            t.length ? [NSString stringWithFormat:@" text=%@", t] : @""];
    }
    if ([obj isKindOfClass:[CALayer class]]) {
        CALayer *l = obj;
        return [NSString stringWithFormat:@"[L]%@", NSStringFromClass([l class])];
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSMutableString *s = [NSMutableString stringWithFormat:@"array(%lu): ", (unsigned long)[(NSArray *)obj count]];
        for (id x in (NSArray *)obj) [s appendFormat:@"[%@] ", x ? NSStringFromClass([x class]) : @"nil"];
        return s;
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSMutableString *s = [NSMutableString stringWithFormat:@"dict(%lu): ", (unsigned long)[(NSDictionary *)obj count]];
        for (id k in [(NSDictionary *)obj allKeys]) { id x = [(NSDictionary *)obj objectForKey:k]; [s appendFormat:@"%@=%@ ", k, x ? NSStringFromClass([x class]) : @"nil"]; }
        return s;
    }
    return NSStringFromClass([obj class]);
}

- (void)wc_collectBarViews:(UIView *)v out:(NSMutableArray *)out seen:(NSMutableSet *)seen {
    if (!v) return;
    NSString *cls = NSStringFromClass([v class]);
    if ([cls containsString:@"StatusBar"]) {
        NSValue *key = [NSValue valueWithPointer:(__bridge const void *)v];
        if (![seen containsObject:key]) { [seen addObject:key]; [out addObject:v]; }
    }
    for (UIView *s in v.subviews) [self wc_collectBarViews:s out:out seen:seen];
}

- (void)wc_inspectStatusBarItems:(NSMutableString *)out {
    NSArray *containerKeys = @[@"items", @"itemControllers", @"statusBarItems", @"currentItems",
        @"itemsByIdentifier", @"itemControllersByIdentifier", @"timeItem", @"layoutStatusBar",
        @"foregroundView", @"_statusBarItems", @"statusBar"];
    NSArray *itemKeys = @[@"contentView", @"view", @"labelView", @"_contentView", @"_labelView",
        @"_label", @"_timeLabel", @"associatedView", @"subitemViews", @"titleView", @"textLabel",
        @"stringView", @"_stringView", @"_titleLabel"];
    NSMutableArray *bars = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in [(UIWindowScene *)scene windows]) [self wc_collectBarViews:w out:bars seen:seen];
    }
    [out appendFormat:@"\n===== status bar KVC inspect: %lu bar views =====\n", (unsigned long)bars.count];
    for (id bar in bars) {
        [out appendFormat:@"[BAR] %@\n", [self wc_objDesc:bar]];
        for (NSString *key in containerKeys) {
            id val = [self wc_kvcSafe:bar key:key];
            if (!val) continue;
            [out appendFormat:@"  kvc %@ -> %@\n", key, [self wc_objDesc:val]];
            NSArray *elems = nil;
            if ([val isKindOfClass:[NSArray class]]) elems = val;
            else if ([val isKindOfClass:[NSDictionary class]]) elems = [(NSDictionary *)val allValues];
            if (elems) {
                for (id it in elems) {
                    if (!it) continue;
                    [out appendFormat:@"    item %@\n", [self wc_objDesc:it]];
                    for (NSString *ik in itemKeys) {
                        id iv = [self wc_kvcSafe:it key:ik];
                        if (iv) [out appendFormat:@"      item.%@ -> %@\n", ik, [self wc_objDesc:iv]];
                    }
                }
            } else if (![val isKindOfClass:[UIView class]] && ![val isKindOfClass:[CALayer class]]) {
                for (NSString *ik in itemKeys) {
                    id iv = [self wc_kvcSafe:val key:ik];
                    if (iv) [out appendFormat:@"      val.%@ -> %@\n", ik, [self wc_objDesc:iv]];
                }
            }
        }
    }
}

- (void)wc_dumpHierarchy {
    NSMutableString *out = [NSMutableString string];
    [out appendString:@"\n===== WC hierarchy dump =====\n"];
    NSSet *scenes = [UIApplication sharedApplication].connectedScenes;
    for (UIScene *scene in scenes) {
        NSString *scls = NSStringFromClass([scene class]);
        [out appendFormat:@"scene %@ state=%ld\n", scls, (long)scene.activationState];
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                [out appendFormat:@"  window %@ frame=(%.0f,%.0f,%.0f,%.0f)\n",
                    NSStringFromClass([w class]), w.frame.origin.x, w.frame.origin.y, w.frame.size.width, w.frame.size.height];
                [self wc_dumpView:w depth:2 out:out];
            }
        }
    }
    UIView *hit = [self wc_locateTimeView];
    [out appendFormat:@"locateTimeView -> %@\n", hit ? NSStringFromClass([hit class]) : @"NOT FOUND"];

    // 探测状态栏私有类是否存在（静态类名探测）
    NSArray *cands = @[@"SBStatusBar", @"SBStatusBarTimeItemView", @"SBMainDisplaySceneLayoutStatusBarView",
        @"SBDigitalClockView", @"SBStatusBarTimeItem", @"_UIStatusBarTimeItem", @"UIStatusBar_Modern",
        @"SBStatusBarContainerView", @"SBStatusBarReusePoolWindow"];
    for (NSString *cn in cands) {
        Class c = NSClassFromString(cn);
        [out appendFormat:@"cand %@ -> %@\n", cn, c ? @"EXISTS" : @"no"];
    }
    [self wc_inspectStatusBarItems:out];
    wc_debug_write(out);
}

#pragma mark 方向判断

/// 当前是否处于横屏（横屏下状态栏布局不同，卡片定位会错乱，屏蔽呼出）
/// 注：插件注入 SpringBoard，connectedScenes 是 SB 自身场景，读不到前台 App 的界面方向，
/// 因此以设备物理朝向为主信号，再叠加窗口/场景/屏幕宽高比交叉印证。
- (BOOL)wc_isLandscape {
    @try {
        // 1) 设备物理朝向（横握手机即命中）
        UIDeviceOrientation od = [UIDevice currentDevice].orientation;
        if (od == UIDeviceOrientationLandscapeLeft || od == UIDeviceOrientationLandscapeRight) return YES;

        // 2) 窗口 / 场景 / 屏幕宽高比：横屏宽 > 高
        if (_win) {
            CGRect b = _win.bounds;
            if (b.size.width > b.size.height) return YES;
        }
        for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
            if (![s isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)s;
            CGRect b = ws.coordinateSpace.bounds;
            if (b.size.width > b.size.height) return YES;
            if (UIInterfaceOrientationIsLandscape(ws.interfaceOrientation)) return YES;
        }
        CGRect sb = [UIScreen mainScreen].bounds;
        if (sb.size.width > sb.size.height) return YES;

        // 3) 兜底：状态栏方向
        if (UIInterfaceOrientationIsLandscape([UIApplication sharedApplication].statusBarOrientation)) return YES;
        return NO;
    } @catch (NSException *e) { return NO; }
}

/// 按横屏状态禁用时间区触摸（横屏不呼出卡片）
- (void)wc_refreshCatchable {
    BOOL land = [self wc_isLandscape];
    if (_catcher) _catcher.userInteractionEnabled = !land;
}

/// 方向发生变化：转横屏时收起已展开卡片并屏蔽触摸
- (void)orientationChanged {
    [self wc_refreshCatchable];
    [self wc_reprobeTimeTarget];
}

#pragma mark 点击

- (void)handleTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (![WCPPrefs boolForKey:kWCEnabled default:YES]) return;
    if ([self wc_isLandscape]) return;   // 横屏屏蔽呼出
    [self ensureOverlay];
    [self togglePanel];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    if (![WCPPrefs boolForKey:kWCEnabled default:YES]) return;
    if ([self wc_isLandscape]) return;
    [self ensureOverlay];
    [self togglePanel];
}

#pragma mark 卡片

/// 当前是否停在主屏：拿不到前台 App（或就是 SpringBoard）即视为主屏
- (BOOL)wc_isHomeScreen {
    @try {
        Class c = NSClassFromString(@"SBApplicationController");
        SEL sel = NSSelectorFromString(@"sharedInstance");
        if (!c || ![c respondsToSelector:sel]) return YES;
        IMP imp = [c methodForSelector:sel];
        id ctrl = ((id (*)(id, SEL))imp)(c, sel);
        id app = [ctrl valueForKey:@"frontmostApplication"];
        if (!app) return YES;
        NSString *bid = [app valueForKey:@"bundleIdentifier"];
        if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return YES;
        return [bid isEqualToString:@"com.apple.springboard"];
    } @catch (NSException *e) { }
    return YES;
}

- (void)togglePanel {
    if (_panel && !_panel.hidden) [self hidePanel];
    else [self showPanel];
}

/// 点空白关闭：观察 sendEvent 触摸事件，不拦截事件，桌面滑动照常放行
- (void)wc_handleOutsideTouch:(UIEvent *)event {
    if (!_panel || _panel.hidden) return;
    if (![WCPPrefs boolForKey:kWCTapOutsideDismiss default:YES]) return;
    // 只在主屏（桌面）上生效；在 App 里点空白不再收起卡片
    if (![self wc_isHomeScreen]) return;
    // 呼出后短时间内不响应外部关闭，避免与呼出点击误冲突
    if (CACurrentMediaTime() - _panelBornAt < 0.25) return;
    UITouch *t = [event.allTouches anyObject];
    if (!t) return;
    // 仅在手指抬起（轻点结束）时判定关闭，避免按下/拖动误触发
    if (t.phase != UITouchPhaseEnded) return;
    CGPoint p = [t locationInView:_win];
    // 转到卡片本地坐标：命中卡片本体或其子视图则不关闭
    CGPoint local = [_panel convertPoint:p fromView:_win];
    UIView *hit = [_panel hitTest:local withEvent:event];
    if (!hit) [self hidePanel];
}

/// 交换 UIWindow sendEvent:，在事件正常分发后观察外部点击（不阻断事件传递）
static IMP _origSendEvent = NULL;
static void _wc_sendEvent(id self, SEL _cmd, UIEvent *event) {
    if (_origSendEvent) ((void (*)(id, SEL, UIEvent *))_origSendEvent)(self, _cmd, event);
    @try {
        [[WeatherClockController shared] wc_handleOutsideTouch:event];
    } @catch (NSException *e) { }
}

+ (void)wc_installSendEventHook {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method m = class_getInstanceMethod([UIWindow class], @selector(sendEvent:));
        _origSendEvent = method_getImplementation(m);
        method_setImplementation(m, (IMP)_wc_sendEvent);
    });
}

/// 卡片大小（%）→ 真实布局宽度；transform 缩放只放大像素，截断照样存在
- (CGFloat)wc_scaledCardWidth:(CGFloat)base {
    NSInteger p = [WCPPrefs integerForKey:kWCScale default:100];
    if (p < 80) p = 80;
    if (p > 150) p = 150;
    return base * (CGFloat)p / 100.0;
}

/// 时间呼出卡片的水平位置：slider 值(pt) + 夹取，保证整卡不出屏
- (CGFloat)wc_plainCardOffsetForWidth:(CGFloat)w inRoot:(UIView *)root {
    CGFloat x = (CGFloat)[WCPPrefs integerForKey:kWCCardX default:0];
    if (x < -80) x = -80;
    if (x > 120) x = 120;
    CGFloat screenW = root.bounds.size.width;
    CGFloat minX = -(w * 0.65);              // 允许左移一点，最多出屏 1/3
    CGFloat maxX = screenW - w - 24.0 - 12.0; // 右边留 12pt
    if (maxX < minX) maxX = minX;
    if (x < minX) x = minX;
    if (x > maxX) x = maxX;
    return x;
}

/// 是否处于锁屏（SBLockScreenManager 存在才判断，取不到就当作未锁屏）
- (BOOL)wc_isLocked {
    @try {
        Class cls = objc_getClass("SBLockScreenManager");
        if (!cls) return NO;
        SEL sharedSel = sel_registerName("sharedInstance");
        if (![cls respondsToSelector:sharedSel]) return NO;
        id mgr = ((id (*)(id, SEL))objc_msgSend)(cls, sharedSel);
        if (!mgr) return NO;
        SEL visSel = sel_registerName("isLockScreenVisible");
        if ([mgr respondsToSelector:visSel]) {
            return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, visSel);
        }
        SEL dSel = sel_registerName("isLockScreenShowing");
        if ([mgr respondsToSelector:dSel]) {
            return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, dSel);
        }
    } @catch (NSException *e) { }
    return NO;
}

/// "HH:mm" → 当天第几分钟；格式不对返回 -1
static NSInteger wc_minutesFromClockString(NSString *s) {
    if (s.length < 4) return -1;
    NSArray *parts = [s componentsSeparatedByString:@":"];
    if (parts.count < 2) return -1;
    NSInteger h = [parts[0] integerValue];
    NSInteger m = [parts[1] integerValue];
    if (h < 0 || h > 24 || m < 0 || m > 59) return -1;
    return h * 60 + m;
}

/// 定时显示：关着就永远允许；开着就只在设定时段内允许（支持跨夜，如 22:00–06:00）
- (BOOL)wc_scheduleAllowsNow {
    if (![WCPPrefs boolForKey:kWCScheduleEnable default:NO]) return YES;
    NSInteger sm = wc_minutesFromClockString([WCPPrefs stringForKey:kWCScheduleStart default:@"07:00"]);
    NSInteger em = wc_minutesFromClockString([WCPPrefs stringForKey:kWCScheduleEnd default:@"23:00"]);
    if (sm < 0 || em < 0 || sm == em) return YES;
    NSDateComponents *c = [[NSCalendar currentCalendar] components:(NSCalendarUnitHour | NSCalendarUnitMinute)
                                                         fromDate:[NSDate date]];
    NSInteger now = c.hour * 60 + c.minute;
    if (sm < em) return (now >= sm && now < em);
    return (now >= sm || now < em);
}

- (void)showPanel {
    @try {
        if ([self wc_isLandscape]) return;  // 横屏不弹出卡片
        if (![self wc_scheduleAllowsNow]) return;  // 不在「定时显示」时段内就不弹
        // 锁屏时不再响应点击呼出（锁屏只由「锁屏常驻」那张卡负责展示）
        UIView *root = _win;
        if (!root) return;

        BOOL island = [WCPPrefs boolForKey:kWCDynamicIsland default:NO];
        CGFloat cardW = (CGFloat)[WCPPrefs integerForKey:kWCIslandCardW default:230];
        if (cardW < 160) cardW = 160;
        CGFloat dx = (CGFloat)[WCPPrefs integerForKey:kWCIslandX default:0];
        CGFloat dy = (CGFloat)[WCPPrefs integerForKey:kWCIslandY default:0];

        if (!_panel) {
            _panel = [[WeatherClockView alloc] initWithFrame:CGRectZero];
            _panel.translatesAutoresizingMaskIntoConstraints = NO;
            _panel.islandMode = island;
            _panelIsland = island;
            _panelCardW = cardW;
            [root addSubview:_panel];
            if (island) {
                // 灵动岛模式：卡片水平居中挂在岛体下方，dot 位置由三个约束随时更新
                _islandXCon = [_panel.centerXAnchor constraintEqualToAnchor:root.centerXAnchor constant:dx];
                _islandYCon = [_panel.topAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.topAnchor constant:8 + dy];
                _islandWCon = [_panel.widthAnchor constraintEqualToConstant:[self wc_scaledCardWidth:cardW]];
                [NSLayoutConstraint activateConstraints:@[_islandXCon, _islandYCon, _islandWCon]];
            } else {
                CGFloat pw = [self wc_scaledCardWidth:190.0];
                CGFloat px = [self wc_plainCardOffsetForWidth:pw inRoot:root];
                _plainWCon = [_panel.widthAnchor constraintEqualToConstant:pw];
                // 左右位置：基准 12pt 左对齐 + 设置里的偏移
                _plainLeadCon = [_panel.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:12 + px];
                [NSLayoutConstraint activateConstraints:@[
                    _plainLeadCon,
                    [_panel.topAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.topAnchor constant:6],
                    _plainWCon,
                ]];
            }
            // 长按卡片：直接跳设置页
            UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
                                                initWithTarget:self action:@selector(handlePanelLongPress:)];
            lp.minimumPressDuration = 0.6;
            lp.cancelsTouchesInView = NO;
            // 轻点卡片本体直接收起
            UITapGestureRecognizer *tp = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handlePanelTap:)];
            tp.cancelsTouchesInView = NO;
            [tp requireGestureRecognizerToFail:lp];   // 长按优先（跳设置）
            tp.delegate = self;
            lp.delegate = self;
            [_panel addGestureRecognizer:tp];
            [_panel addGestureRecognizer:lp];
            _win.panelView = _panel;
        }
        if (_panel) {
            // 每次呼出都按当前设置重新摆位（滑块改了立刻生效）
            if (island) {
                _islandXCon.constant = dx;
                _islandYCon.constant = 8 + dy;
                _islandWCon.constant = [self wc_scaledCardWidth:cardW];
            } else if (_plainWCon) {
                CGFloat pw = [self wc_scaledCardWidth:190.0];
                _plainWCon.constant = pw;
                _plainLeadCon.constant = 12 + [self wc_plainCardOffsetForWidth:pw inRoot:root];
            }
            [root layoutIfNeeded];
        }
        _panel.hidden = NO;
        if (_lockCard) { _lockCard.hidden = YES; [_lockCard stopTicker]; }
        _panelBornAt = CACurrentMediaTime();
        // 主屏上卡片外的触摸由本窗口吞下，抬手即收起卡片；在 App 内不吞，让触摸照常传下去
        _win.captureOutside = [self wc_isHomeScreen];
        [_panel refreshPreferences];
        [_panel startTicker];
        if (island) [self wc_animateIslandAppear];
        else [self wc_animatePlainAppear];
        [self wc_scheduleAutoDismiss];
    } @catch (NSException *e) {
        if (_panel) { [_panel stopTicker]; [_panel removeFromSuperview]; _panel = nil; }
    }
}

/// 点亮/长按卡片的手势要让位给可交互子控件：亮度条、音量条（UIControl）、音乐条（tag 9901）
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    UIView *v = touch.view;
    while (v && v != _panel) {
        if ([v isKindOfClass:[UIControl class]]) return NO;
        if (v.tag == 9901 || v.tag == 9902) return NO;
        v = v.superview;
    }
    return YES;
}

/// 轻点卡片：收起卡片
- (void)handlePanelTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateRecognized) return;
    if (![WCPPrefs boolForKey:kWCTapCardDismiss default:YES]) return;
    [self hidePanel];
}

/// 长按卡片跳设置页：依次尝试几个候选深链，前一个打不开就换下一个
- (void)handlePanelLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    if (![WCPPrefs boolForKey:kWCLongPressSettings default:YES]) return;
    [self hidePanel];
    // 候选按「最可能命中」排序：新版 PreferenceLoader 用偏好 bundle 的 CFBundleIdentifier 作为设置项标识，
    // 老的写法用 plist 文件名；逐个尝试，前一个打不开才换下一个
    NSArray<NSString *> *cands = @[
        @"App-Prefs:root=com.jiboteng.weatherclock.prefs",
        @"App-Prefs:root=com.jiboteng.weatherclock",
        @"App-Prefs:root=WeatherClock",
        @"App-Prefs:root=WEATHERCLOCK",
    ];
    [self wc_openSettingsCandidates:cands index:0];
}

- (void)wc_openSettingsCandidates:(NSArray<NSString *> *)cands index:(NSInteger)i {
    if (i >= (NSInteger)cands.count) return;
    NSURL *url = [NSURL URLWithString:cands[i]];
    if (!url) { [self wc_openSettingsCandidates:cands index:i + 1]; return; }
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL ok) {
        if (ok) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self wc_openSettingsCandidates:cands index:i + 1];
        });
    }];
}

/// 当前是否有 App 在前台（SpringBoard 自己的桌面不算）
- (BOOL)wc_isAppForeground {
    @try {
        Class c = NSClassFromString(@"SBApplicationController");
        if (!c) return NO;
        id ctrl = [c performSelector:@selector(sharedInstance)];
        if (!ctrl) return NO;
        id app = [ctrl performSelector:@selector(frontmostApplication)];
        if (!app) return NO;
        NSString *bid = nil;
        if ([app respondsToSelector:@selector(bundleIdentifier)]) bid = [app performSelector:@selector(bundleIdentifier)];
        if ([bid length] == 0 && [app respondsToSelector:@selector(displayIdentifier)]) bid = [app performSelector:@selector(displayIdentifier)];
        if ([bid length] == 0) return NO;
        return ![bid isEqualToString:@"com.apple.springboard"];
    } @catch (NSException *e) { }
    return NO;
}

/// 普通模式呼出动画：自上滑下 / 淡入 / 放大 / 无
- (void)wc_animatePlainAppear {
    if (!_panel) return;
    NSString *style = [WCPPrefs stringForKey:kWCShowAnim default:@"slide"];
    [_panel layoutIfNeeded];

    if ([style isEqualToString:@"none"]) {
        _panel.alpha = 1.0;
        _panel.transform = CGAffineTransformIdentity;
        return;
    }

    __weak typeof(self) weakSelf = self;
    if ([style isEqualToString:@"fade"]) {
        _panel.alpha = 0.0;
        _panel.transform = CGAffineTransformIdentity;
        [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            WeatherClockController *strong = weakSelf;
            if (strong && strong->_panel) strong->_panel.alpha = 1.0;
        } completion:nil];
        return;
    }

    if ([style isEqualToString:@"zoom"]) {
        // 从时间块方向放大：起点缩到 0.68 并略微上移，像从状态栏位置展开
        _panel.alpha = 0.0;
        _panel.transform = CGAffineTransformConcat(CGAffineTransformMakeScale(0.68, 0.68),
                                                   CGAffineTransformMakeTranslation(0, -10));
        [UIView animateWithDuration:0.38 delay:0 usingSpringWithDamping:0.74 initialSpringVelocity:0.5
                              options:UIViewAnimationOptionAllowUserInteraction animations:^{
            WeatherClockController *strong = weakSelf;
            if (!strong || !strong->_panel) return;
            strong->_panel.transform = CGAffineTransformIdentity;
            strong->_panel.alpha = 1.0;
        } completion:nil];
        return;
    }

    // 默认：自上滑下
    _panel.alpha = 0.0;
    _panel.transform = CGAffineTransformMakeTranslation(0, -16);
    [UIView animateWithDuration:0.33 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.4
                          options:UIViewAnimationOptionAllowUserInteraction animations:^{
        WeatherClockController *strong = weakSelf;
        if (!strong || !strong->_panel) return;
        strong->_panel.transform = CGAffineTransformIdentity;
        strong->_panel.alpha = 1.0;
    } completion:nil];
}

/// 灵动岛弹出特效：从岛体位置弹簧展开，同时阴影向外散开一次
- (void)wc_animateIslandAppear {
    if (!_panel) return;
    [_panel layoutIfNeeded];
    CGFloat h = MAX(_panel.bounds.size.height, 80);
    CGAffineTransform start = CGAffineTransformConcat(CGAffineTransformMakeTranslation(0, -(h * 0.5 + 14)),
                                                     CGAffineTransformMakeScale(0.45, 0.10));
    _panel.transform = start;
    _panel.alpha = 0;
    _panel.layer.shadowColor = [UIColor blackColor].CGColor;
    _panel.layer.shadowOpacity = 0.30;
    _panel.layer.shadowRadius = 2;
    _panel.layer.shadowOffset = CGSizeZero;
    _panel.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_panel.bounds cornerRadius:16].CGPath;

    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.52 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0.7
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{
        WeatherClockController *strong = weakSelf;
        if (!strong) return;
        WeatherClockView *p = strong->_panel;
        if (!p) return;
        p.transform = CGAffineTransformIdentity;
        p.alpha = 1;
        p.layer.shadowRadius = 16;
    } completion:^(BOOL finished) {
        WeatherClockController *strong = weakSelf;
        if (!strong) return;
        WeatherClockView *p = strong->_panel;
        if (!p) return;
        [UIView animateWithDuration:0.45 animations:^{
            p.layer.shadowOpacity = 0;
        }];
    }];
}

- (void)wc_scheduleAutoDismiss {
    [_autoDismissTimer invalidate];
    _autoDismissTimer = nil;
    NSInteger sec = [WCPPrefs integerForKey:kWCAutoDismiss default:0];
    if (sec <= 0) return;
    __weak typeof(self) weakSelf = self;
    _autoDismissTimer = [NSTimer scheduledTimerWithTimeInterval:(NSTimeInterval)sec
                                                       repeats:NO
                                                         block:^(NSTimer *t) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s hidePanel];
    }];
}

#pragma mark - 锁屏常驻卡片

/// 每秒看一眼是不是在锁屏：锁屏就挂一张常驻卡片，解锁就撤掉
- (void)wc_startLockWatch {
    if (_lockWatchTimer) return;
    _lockWatchTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                      target:self
                                                    selector:@selector(wc_lockTick)
                                                    userInfo:nil
                                                     repeats:YES];
}

- (void)wc_lockTick {
    @try {
        BOOL on = [WCPPrefs boolForKey:kWCLockCard default:NO];
        BOOL locked = [self wc_isLocked];
        if (on && locked) [self wc_showLockCard];
        else [self wc_hideLockCard];
    } @catch (NSException *e) { }
}

/// 锁屏卡片宽度：按屏幕宽度百分比（默认 70%），夹在 150~380
- (CGFloat)wc_lockCardWidth {
    CGFloat pct = [WCPPrefs doubleForKey:kWCLockCardW default:70.0];
    if (pct < 30) pct = 70.0;
    CGFloat w = _win.bounds.size.width * pct / 100.0;
    if (w < 150) w = 150;
    if (w > 380) w = 380;
    return w;
}

/// 长宽比例：0 表示高度跟着内容走；否则高度 = 宽度 × 比例
- (void)wc_applyLockCardAspect {
    if (!_lockCard) return;
    CGFloat ratio = [WCPPrefs doubleForKey:kWCLockCardAspect default:0];
    if (ratio < 0) ratio = 0;
    if (ratio > 2.0) ratio = 2.0;
    if (_lockCardHCon) { _lockCardHCon.active = NO; _lockCardHCon = nil; }
    if (ratio > 0.01) {
        _lockCardHCon = [_lockCard.heightAnchor constraintEqualToAnchor:_lockCard.widthAnchor
                                                             multiplier:ratio];
        _lockCardHCon.active = YES;
    }
}

/// 卡片上边距：默认 70pt，加用户偏移并夹在 20~420
- (CGFloat)wc_lockCardTop {
    CGFloat y = 70.0 + [WCPPrefs doubleForKey:kWCLockCardY default:0];
    if (y < 20) y = 20;
    if (y > 420) y = 420;
    return y;
}

- (void)wc_showLockCard {
    if (!_win) [self ensureOverlay];
    if (!_win) return;
    if (_win.hidden) _win.hidden = NO;

    if (!_lockCard) {
        _lockCard = [[WeatherClockView alloc] initWithFrame:CGRectZero];
        _lockCard.translatesAutoresizingMaskIntoConstraints = NO;
        // 只做展示，不接触摸，锁屏手势照常可用
        _lockCard.userInteractionEnabled = NO;
        [_win addSubview:_lockCard];
        [_win sendSubviewToBack:_lockCard];
        CGFloat w = [self wc_lockCardWidth];
        _lockCardWCon = [_lockCard.widthAnchor constraintEqualToConstant:w];
        _lockCardTopCon = [_lockCard.topAnchor constraintEqualToAnchor:_win.topAnchor
                                                              constant:[self wc_lockCardTop]];
        [NSLayoutConstraint activateConstraints:@[
            [_lockCard.centerXAnchor constraintEqualToAnchor:_win.centerXAnchor],
            _lockCardTopCon,
            _lockCardWCon,
        ]];
        [_lockCard startTicker];
    }
    if (_lockCardWCon) _lockCardWCon.constant = [self wc_lockCardWidth];
    if (_lockCardTopCon) _lockCardTopCon.constant = [self wc_lockCardTop];
    [self wc_applyLockCardAspect];

    if (_lockCard.hidden) {
        [_lockCard startTicker];
        // 淡入，别硬跳出来
        _lockCard.alpha = 0.0;
        _lockCard.hidden = NO;
        [UIView beginAnimations:nil context:NULL];
        [UIView setAnimationDuration:0.28];
        [UIView setAnimationCurve:UIViewAnimationCurveEaseOut];
        _lockCard.alpha = 1.0;
        [UIView commitAnimations];
        return;
    }
    _lockCard.hidden = NO;
    _win.windowLevel = UIWindowLevelAlert + 100;
}

- (void)wc_hideLockCard {
    if (!_lockCard) {
        // 没有常驻卡时也要保证层级不被抬着
        if (_win && (!_panel || _panel.hidden)) _win.windowLevel = UIWindowLevelStatusBar + 2;
        return;
    }
    if (!_lockCard.hidden) {
        _lockCard.hidden = YES;
        [_lockCard stopTicker];
    }
    if (_win && (!_panel || _panel.hidden)) _win.windowLevel = UIWindowLevelStatusBar + 2;
}

- (void)hidePanel {
    if (!_panel) return;
    if (_lockCard && [self wc_isLocked]) {
        _lockCard.hidden = NO;
        [_lockCard startTicker];
    }
    [_autoDismissTimer invalidate];
    _autoDismissTimer = nil;
    _win.captureOutside = NO;
    if (!_win.hidden) _win.windowLevel = UIWindowLevelStatusBar + 2;
    @try {
        _panel.hidden = YES;
        [_panel stopTicker];
    } @catch (NSException *e) { }
}

- (void)preferencesChanged {
    static NSTimeInterval lastAt = 0;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - lastAt < 0.12) return;   // 拖滑块会连发，合并成一次
    lastAt = now;

    BOOL enabled = [WCPPrefs boolForKey:kWCEnabled default:YES];
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (!enabled) {
                [self teardown];   // 总开关关闭：释放拦截窗口与面板
                return;
            }
            [self ensureOverlay];
            if (self->_catcher) self->_catcher.frame = [self wc_zoneRect];
            [self wc_refreshZonePreview];
            if (self->_win) self->_win.fallbackEnabled = YES;
            [self wc_rebuildGesture];   // 呼出方式变更后重建手势
            [self wc_attachTimeView];
            BOOL islandNow = [WCPPrefs boolForKey:kWCDynamicIsland default:NO];
            if (self->_panel && islandNow != self->_panelIsland) {
                // 模式切换才重建面板；宽度/偏移直接改约束
                [self->_panel stopTicker];
                [self->_panel removeFromSuperview];
                self->_panel = nil;
                self->_islandXCon = nil;
                self->_islandYCon = nil;
                self->_islandWCon = nil;
                self->_plainWCon = nil;
                self->_plainLeadCon = nil;
            }
            if (self->_panel && islandNow) {
                CGFloat dx = (CGFloat)[WCPPrefs integerForKey:kWCIslandX default:0];
                CGFloat dy = (CGFloat)[WCPPrefs integerForKey:kWCIslandY default:0];
                CGFloat dw = (CGFloat)[WCPPrefs integerForKey:kWCIslandCardW default:230];
                self->_islandXCon.constant = dx;
                self->_islandYCon.constant = 8 + dy;
                self->_islandWCon.constant = [self wc_scaledCardWidth:dw];
                self->_panelCardW = dw;
                [self->_win layoutIfNeeded];
            }
            if (self->_panel && !islandNow && self->_plainWCon && self->_win) {
                CGFloat pw = [self wc_scaledCardWidth:190.0];
                self->_plainWCon.constant = pw;
                self->_plainLeadCon.constant = 12 + [self wc_plainCardOffsetForWidth:pw inRoot:self->_win];
                [self->_win layoutIfNeeded];
            }
            if (self->_panel) [self->_panel refreshPreferences];
        } @catch (NSException *e) { }
    });
}

@end

#pragma mark - 入口

__attribute__((constructor))
static void wc_tweak_enter(void) {
    wc_install_crash_guard();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[WeatherClockController shared] startup];
    });
}

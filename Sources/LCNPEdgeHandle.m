//
//  LCNPEdgeHandle.m
//  右边缘把手：上滑 / 点条子 切换「插件桌面 <-> LC 原生界面」
//

#import "LCNPEdgeHandle.h"
#import "LCNPDesktop.h"

// 条子
static const CGFloat kLCNPBarW = 6.0;
static const CGFloat kLCNPBarH = 56.0;
static const CGFloat kLCNPBarInset = 9.0;
// 热区（只挡最右这一条，超过它的触摸会穿透到下面的窗口）
static const CGFloat kLCNPHotW = 22.0;
static const CGFloat kLCNPOverShoot = 40.0;

static const NSTimeInterval kLCNPCooldown = 0.8;
static const NSTimeInterval kLCNPToastLife = 1.6;

@class LCNPEdgeHandle;

@interface LCNPEdgeWindow : UIWindow
@property (nonatomic, weak) UIView *lcnpHotView;
@end

@implementation LCNPEdgeWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hot = self.lcnpHotView;
    if (self.hidden || self.alpha <= 0.01) return nil;
    if (!hot || hot.hidden || !hot.window || !hot.userInteractionEnabled) return nil;
    CGPoint p = [self convertPoint:point toView:hot];
    if (!CGRectContainsPoint(hot.bounds, p)) return nil;
    return [super hitTest:point withEvent:event];
}

@end

@interface LCNPEdgeRootView : UIView
@property (nonatomic, weak) LCNPEdgeHandle *handle;
@end

@interface LCNPEdgeHandle (LCNPLayout)
- (void)lcnpLayout;
@end

@implementation LCNPEdgeRootView
- (void)layoutSubviews {
    [super layoutSubviews];
    [self.handle lcnpLayout];
}
@end

@interface LCNPEdgeHandle () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) LCNPEdgeWindow *edgeWindow;
@property (nonatomic, strong) LCNPEdgeRootView *rootView;
@property (nonatomic, strong) UIView *hotView;
@property (nonatomic, strong) UIView *barView;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, strong) UIScreenEdgePanGestureRecognizer *edgePan;
@property (nonatomic, strong) UIPanGestureRecognizer *pan;
@property (nonatomic, strong) UITapGestureRecognizer *tap;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) BOOL fired;
@property (nonatomic, assign) BOOL hintShown;
@property (nonatomic, assign) NSInteger retries;
+ (instancetype)shared;
+ (void)install;
- (void)lcnpLayout;
@end

@implementation LCNPEdgeHandle

+ (instancetype)shared {
    static LCNPEdgeHandle *g = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ g = [LCNPEdgeHandle new]; });
    return g;
}

+ (BOOL)isInstalled {
    return [LCNPEdgeHandle shared].edgeWindow != nil;
}

+ (void)install {
    dispatch_async(dispatch_get_main_queue(), ^{
        LCNPEdgeHandle *h = [LCNPEdgeHandle shared];
        [h lcnpSetupIfNeeded];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc removeObserver:h name:UIApplicationDidBecomeActiveNotification object:nil];
        [nc addObserver:h selector:@selector(lcnpOnActivate)
                   name:UIApplicationDidBecomeActiveNotification object:nil];
        [nc removeObserver:h name:UISceneDidActivateNotification object:nil];
        [nc addObserver:h selector:@selector(lcnpOnActivate)
                   name:UISceneDidActivateNotification object:nil];
    });
}

- (UIWindowScene *)lcnpScene {
    UIWindowScene *fallback = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        if (ws.activationState == UISceneActivationStateForegroundInactive && !fallback) fallback = ws;
    }
    return fallback;
}

- (void)lcnpOnActivate {
    if (self.edgeWindow) {
        self.edgeWindow.hidden = NO;
    } else {
        [self lcnpSetupIfNeeded];
    }
}

- (void)lcnpSetupIfNeeded {
    if (self.edgeWindow) { self.edgeWindow.hidden = NO; return; }

    UIWindowScene *scene = [self lcnpScene];
    if (!scene && self.retries < 40) {
        self.retries += 1;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [weakSelf lcnpSetupIfNeeded]; });
        return;
    }
    if (!scene) { NSLog(@"[LCNPEdge] no window scene, give up"); return; }

    CGRect bounds = scene.coordinateSpace.bounds;
    if (CGRectIsEmpty(bounds)) bounds = [UIScreen mainScreen].bounds;

    LCNPEdgeRootView *root = [[LCNPEdgeRootView alloc] initWithFrame:bounds];
    root.backgroundColor = [UIColor clearColor];
    root.handle = self;
    self.rootView = root;

    UIView *hot = [[UIView alloc] initWithFrame:CGRectZero];
    hot.backgroundColor = [UIColor clearColor];
    hot.userInteractionEnabled = YES;
    [root addSubview:hot];
    self.hotView = hot;

    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, kLCNPBarW, kLCNPBarH)];
    bar.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    bar.layer.cornerRadius = kLCNPBarW / 2.0;
    bar.userInteractionEnabled = NO;
    [hot addSubview:bar];
    self.barView = bar;

    UILabel *toast = [[UILabel alloc] initWithFrame:CGRectZero];
    toast.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.78];
    toast.textColor = [UIColor colorWithWhite:1.0 alpha:0.95];
    toast.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.layer.cornerRadius = 11.0;
    toast.layer.masksToBounds = YES;
    toast.adjustsFontSizeToFitWidth = YES;
    toast.minimumScaleFactor = 0.8;
    toast.hidden = YES;
    toast.alpha = 0.0;
    toast.userInteractionEnabled = NO;
    [root addSubview:toast];
    self.toastLabel = toast;

    UIViewController *vc = [UIViewController new];
    vc.view = root;

    LCNPEdgeWindow *win = [[LCNPEdgeWindow alloc] initWithWindowScene:scene];
    win.frame = bounds;
    win.windowLevel = UIWindowLevelAlert + 1.0;
    win.backgroundColor = [UIColor clearColor];
    win.opaque = NO;
    win.rootViewController = vc;
    win.lcnpHotView = hot;
    win.hidden = NO;
    self.edgeWindow = win;

    [self lcnpInstallGestures];
    [self lcnpLayout];
    NSLog(@"[LCNPEdge] installed, bounds=%@", NSStringFromCGRect(bounds));

    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        LCNPEdgeHandle *s = weakSelf;
        if (!s.hintShown && s.toastLabel.hidden) {
            s.hintShown = YES;
            [s lcnpShowToast:@"右边缘上滑可切换 LC 原生界面"];
        }
    });
}

- (void)lcnpLayout {
    if (!self.rootView || !self.hotView || !self.barView) return;
    CGRect b = self.rootView.bounds;
    CGFloat W = b.size.width, H = b.size.height;
    if (W < 1.0 || H < 1.0) return;

    self.hotView.frame = CGRectMake(W - kLCNPHotW, 0, kLCNPHotW + kLCNPOverShoot, H);
    self.barView.frame = CGRectMake(kLCNPHotW - kLCNPBarInset - kLCNPBarW / 2.0,
                                    (H - kLCNPBarH) / 2.0,
                                    kLCNPBarW, kLCNPBarH);
    CGFloat tw = MIN(320.0, W - 40.0);
    self.toastLabel.frame = CGRectMake((W - tw) / 2.0, H - 130.0, tw, 34.0);
}

- (void)lcnpInstallGestures {
    UIView *hot = self.hotView;
    if (!hot) return;

    self.edgePan = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self
                                                                    action:@selector(lcnpHandlePan:)];
    self.edgePan.edges = UIRectEdgeRight;
    self.edgePan.maximumNumberOfTouches = 1;
    self.edgePan.cancelsTouchesInView = NO;
    self.edgePan.delegate = self;
    [hot addGestureRecognizer:self.edgePan];

    self.pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(lcnpHandlePan:)];
    self.pan.maximumNumberOfTouches = 1;
    self.pan.cancelsTouchesInView = NO;
    self.pan.delegate = self;
    [hot addGestureRecognizer:self.pan];

    self.tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(lcnpHandleTap:)];
    self.tap.cancelsTouchesInView = NO;
    self.tap.delegate = self;
    [hot addGestureRecognizer:self.tap];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g == self.tap) {
        CGPoint p = [g locationInView:self.hotView];
        CGRect r = CGRectInset(self.barView.frame, -18.0, -36.0);
        return CGRectContainsPoint(r, p);
    }
    if (g == self.edgePan || g == self.pan) {
        CGPoint t = [(UIPanGestureRecognizer *)g translationInView:self.hotView];
        if (t.y > 2.0) return NO;      // 只认往上
        return YES;
    }
    return YES;
}

- (void)lcnpFlashBar {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(lcnpSettleBar) object:nil];
    [UIView animateWithDuration:0.1 animations:^{ self.barView.alpha = 1.0; }];
}

- (void)lcnpSettleBar {
    [UIView animateWithDuration:0.4 animations:^{ self.barView.alpha = 0.55; }];
}

- (void)lcnpHandlePan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self.hotView];
    CGPoint v = [g velocityInView:self.hotView];

    if (g.state == UIGestureRecognizerStateBegan) {
        self.fired = NO;
        [self lcnpFlashBar];
        return;
    }

    if (!self.fired && g.state == UIGestureRecognizerStateChanged) {
        BOOL up = (t.y <= -46.0) && (fabs(t.y) >= fabs(t.x) * 0.75);
        if (up) {
            self.fired = YES;
            [self lcnpToggleShell];
        }
        return;
    }

    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (!self.fired && t.y <= -30.0 && v.y <= -250.0) {
            self.fired = YES;
            [self lcnpToggleShell];
        }
        [self lcnpSettleBar];
    }
}

- (void)lcnpHandleTap:(UITapGestureRecognizer *)g {
    [self lcnpToggleShell];
}

- (void)lcnpToggleShell {
    if (self.busy) return;
    self.busy = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLCNPCooldown * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ weakSelf.busy = NO; });

    LCNPDesktopManager *m = [LCNPDesktopManager sharedManager];
    BOOL visible = NO;
    @try {
        visible = [m isDesktopVisible];
    } @catch (NSException *e) {
        NSLog(@"[LCNPEdge] isDesktopVisible threw: %@", e);
    }

    @try {
        if (visible) {
            [m hideDesktopToNativeInterface];
        } else {
            [m showDesktopFromFloatingBall];
        }
    } @catch (NSException *e) {
        NSLog(@"[LCNPEdge] toggle threw: %@", e);
    }

    NSLog(@"[LCNPEdge] toggle: desktopVisible=%d", (int)visible);
    [self lcnpShowToast:(visible ? @"已切到 LC 原生界面" : @"已回到插件桌面")];
    [self lcnpSettleBar];
}

- (void)lcnpShowToast:(NSString *)text {
    if (!self.toastLabel) return;
    self.toastLabel.text = text;
    [self.rootView bringSubviewToFront:self.toastLabel];
    self.toastLabel.hidden = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(lcnpHideToast) object:nil];
    [UIView animateWithDuration:0.15 animations:^{ self.toastLabel.alpha = 1.0; }];
    [self performSelector:@selector(lcnpHideToast) withObject:nil afterDelay:kLCNPToastLife];
}

- (void)lcnpHideToast {
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.3 animations:^{
        weakSelf.toastLabel.alpha = 0.0;
    } completion:^(BOOL finished) {
        if (weakSelf.toastLabel.alpha < 0.02) weakSelf.toastLabel.hidden = YES;
    }];
}

@end
// LCNPFloatingBall.m
// LC原生插件（LC-iOSNative）v1
// 三合一微珠悬浮球核心适配（参考 lcstrengthen-nogrid 的
// FloatingMenu/LCFloatingMenu.m 与三合一现行手势口径）：
// - 球径 72、玻璃球 + 白环 + 红色小圆点（球径 15%、0.5 秒闪烁）、常态透明度 0.72；
// - 闲置 3 秒淡化到 35%，闲置 5 秒贴边吸附露半颗；
// - 单击开悬浮坞（宽 80、图标 56、房子回桌面），双击回插件桌面，
//   三击切上一个应用，长按进插件设置（本插件无三合一的新/iPhone/iPad 布局，
//   双击/三击/长按按桌面/切换/设置映射）；淡化后长按或直接拖动移动，松手贴边。
// 只搬悬浮球/坞核心，不带三合一布局、主题、源、更新等无关功能。

#import "LCNPFloatingBall.h"
#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import "LCNPGuest.h"
#import "LCNPSettings.h"
#import <QuartzCore/QuartzCore.h>

static const CGFloat LCNPBallDiameter = 72.0;
static const CGFloat LCNPBallNormalAlpha = 0.72;
static const CGFloat LCNPBallFadedAlpha = 0.35;
static const NSTimeInterval LCNPBallFadeDelay = 3.0;
static const NSTimeInterval LCNPBallSnapDelay = 5.0;
static const CGFloat LCNPDockWidth = 80.0;
static const CGFloat LCNPDockIconSize = 56.0;

static CGFloat LCNPClamp(CGFloat value, CGFloat low, CGFloat high) {
    return MAX(low, MIN(value, high));
}

#pragma mark - 触摸穿透窗口

/// 全屏悬浮窗口只在球/坞面板处接触摸，其余穿透到客体，不挡应用操作。
@interface LCNPFloatingWindow : UIWindow
@property (nonatomic, weak) UIView *ballView;
@property (nonatomic, weak) UIView *panelView;
@end

@implementation LCNPFloatingWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) {
        return nil;
    }
    for (UIView *candidate in @[self.panelView ?: [NSNull null],
                                self.ballView ?: [NSNull null]]) {
        if (![candidate isKindOfClass:[UIView class]]) continue;
        UIView *view = (UIView *)candidate;
        if (view.hidden || view.alpha <= 0.01 || view.superview == nil) continue;
        CGPoint local = [view convertPoint:point fromView:self];
        // 球的热区外扩 6pt（吸附露半颗时露出部分照样可按）。
        CGRect hitRect = CGRectInset(view.bounds, -6.0, -6.0);
        if (CGRectContainsPoint(hitRect, local)) {
            return [super hitTest:point withEvent:event] ?: view;
        }
    }
    return nil;
}
@end

#pragma mark - 拖动门槛 pan（移动超 8pt 才开始，轻点不误拖）

@interface LCNPBallPanGestureRecognizer : UIPanGestureRecognizer
@end

@implementation LCNPBallPanGestureRecognizer {
    CGPoint _touchStart;
    BOOL _tracking;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    _touchStart = [touches.anyObject locationInView:self.view];
    _tracking = touches.count == 1;
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.state == UIGestureRecognizerStatePossible && _tracking) {
        CGPoint point = [touches.anyObject locationInView:self.view];
        if (hypot(point.x - _touchStart.x, point.y - _touchStart.y) <= 8.0) {
            return;
        }
    }
    [super touchesMoved:touches withEvent:event];
}
- (void)reset {
    [super reset];
    _tracking = NO;
}
@end

#pragma mark - 管理器

@interface LCNPFloatingBallManager () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) LCNPFloatingWindow *window;
@property (nonatomic, strong) UIViewController *rootViewController;
@property (nonatomic, strong) UIButton *ball;
@property (nonatomic, strong) UIVisualEffectView *panel;
@property (nonatomic, strong) UIScrollView *panelScrollView;
@property (nonatomic, strong) NSArray<LCNPAppModel *> *panelApps;
@property (nonatomic, assign) BOOL panelOpen;
@property (nonatomic, assign) BOOL classicMode;
@property (nonatomic, assign) BOOL hostGuestVisible;
@property (nonatomic, assign) BOOL classicInstallRequested;
@property (nonatomic, assign) BOOL observingActive;
@property (nonatomic, assign) BOOL faded;
@property (nonatomic, assign) BOOL snapped;
@property (nonatomic, assign) BOOL onLeft;
@property (nonatomic, assign) CGFloat centerYRatio;
@property (nonatomic, strong) NSTimer *fadeTimer;
@property (nonatomic, strong) NSTimer *snapTimer;
@property (nonatomic, assign) BOOL panning;
@property (nonatomic, assign) BOOL panWasSnapped;
@property (nonatomic, assign) BOOL panSnapRestored;
@property (nonatomic, assign) CGPoint panStartPoint;
@property (nonatomic, assign) CGPoint panOriginalCenter;
@property (nonatomic, assign) BOOL holdDragArmed;
@end

@implementation LCNPFloatingBallManager

+ (instancetype)sharedManager {
    static LCNPFloatingBallManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[LCNPFloatingBallManager alloc] init];
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        manager.onLeft = [defaults boolForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.onLeft"]];
        id ratio = [defaults objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.centerY"]];
        manager.centerYRatio = [ratio isKindOfClass:[NSNumber class]]
            ? LCNPClamp([ratio doubleValue], 0.12, 0.88) : 0.62;
    });
    return manager;
}

#pragma mark 安装与显隐

- (void)syncHostGuestVisible:(BOOL)guestVisible {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            self.hostGuestVisible = guestVisible;
            if (!guestVisible) {
                [self closePanelAnimated:NO];
            }
            [self refreshVisibility];
        } @catch (NSException *exception) {
            // 悬浮球异常不影响客体/桌面。
        }
    });
}

- (void)installClassicFloatingBall {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            self.classicMode = YES;
            self.classicInstallRequested = YES;
            if (!self.observingActive) {
                self.observingActive = YES;
                [[NSNotificationCenter defaultCenter]
                    addObserver:self
                       selector:@selector(handleDidBecomeActive)
                           name:UIApplicationDidBecomeActiveNotification
                         object:nil];
            }
            [self refreshVisibility];
        } @catch (NSException *exception) {
        }
    });
}

- (void)handleDidBecomeActive {
    if (self.classicMode && self.classicInstallRequested) {
        [self refreshVisibility];
    }
}

- (void)applyEnabledSetting {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (![LCNPSettings floatingBallEnabled]) {
                [self closePanelAnimated:NO];
            }
            [self refreshVisibility];
        } @catch (NSException *exception) {
        }
    });
}

- (BOOL)shouldShow {
    if (![LCNPSettings floatingBallEnabled]) return NO;
    if (self.classicMode) return YES;
    return self.hostGuestVisible;
}

- (void)refreshVisibility {
    if (![self shouldShow]) {
        [self.fadeTimer invalidate];
        [self.snapTimer invalidate];
        self.window.hidden = YES;
        return;
    }
    if (![self ensureWindow]) {
        return;
    }
    self.window.hidden = NO;
    [self layoutBallAnimated:NO];
    if (!self.panelOpen) {
        [self scheduleFadeAndSnap];
    }
}

- (BOOL)ensureWindow {
    if (self.window != nil) {
        // 旋转/场景变化后贴回当前场景尺寸。
        UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
        if (scene != nil && self.window.windowScene != scene) {
            self.window.windowScene = scene;
        }
        if (scene != nil) {
            self.window.frame = scene.coordinateSpace.bounds;
        }
        return YES;
    }
    UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
    if (scene == nil ||
        scene.activationState != UISceneActivationStateForegroundActive) {
        return NO;
    }
    LCNPFloatingWindow *window =
        [[LCNPFloatingWindow alloc] initWithWindowScene:scene];
    window.frame = scene.coordinateSpace.bounds;
    window.windowLevel = UIWindowLevelStatusBar + 2.0;
    window.backgroundColor = [UIColor clearColor];
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    root.view.userInteractionEnabled = YES;
    window.rootViewController = root;
    self.rootViewController = root;
    self.window = window;
    [self buildBall];
    window.ballView = self.ball;
    // 不 makeKey：不抢客体键盘/焦点，只显示。
    window.hidden = NO;
    return YES;
}

#pragma mark 球体

- (void)buildBall {
    UIButton *ball = [UIButton buttonWithType:UIButtonTypeCustom];
    ball.frame = CGRectMake(0, 0, LCNPBallDiameter, LCNPBallDiameter);
    ball.alpha = LCNPBallNormalAlpha;
    ball.accessibilityLabel = @"悬浮球";
    ball.accessibilityHint = @"单击开悬浮坞，双击回桌面，三击切上一个应用，长按进设置";
    ball.layer.shadowColor = [UIColor blackColor].CGColor;
    ball.layer.shadowOpacity = 0.22;
    ball.layer.shadowRadius = 10.0;
    ball.layer.shadowOffset = CGSizeMake(0, 3);
    ball.layer.shadowPath = [UIBezierPath
        bezierPathWithOvalInRect:ball.bounds].CGPath;

    UIBlurEffect *blur = [UIBlurEffect
        effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
    UIVisualEffectView *glass =
        [[UIVisualEffectView alloc] initWithEffect:blur];
    glass.frame = ball.bounds;
    glass.layer.cornerRadius = LCNPBallDiameter / 2.0;
    glass.clipsToBounds = YES;
    glass.layer.borderWidth = 0.5;
    glass.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
    glass.userInteractionEnabled = NO;
    [ball addSubview:glass];

    // 白环（球径约 40%）+ 红色小圆点（球径 15%、0.5 秒闪烁），同三合一微珠。
    CGFloat diameter = LCNPBallDiameter;
    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.frame = ball.bounds;
    CGFloat ringInset = diameter * 0.30;
    ring.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectInset(ball.bounds, ringInset, ringInset)].CGPath;
    ring.fillColor = [UIColor clearColor].CGColor;
    ring.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    ring.lineWidth = MAX(1.2, diameter * 0.03);
    [glass.contentView.layer addSublayer:ring];

    CAShapeLayer *core = [CAShapeLayer layer];
    core.frame = ball.bounds;
    CGFloat coreInset = diameter * 0.425;
    core.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectInset(ball.bounds, coreInset, coreInset)].CGPath;
    core.fillColor = [[UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:0.95]
        CGColor];
    core.shadowColor = [UIColor blackColor].CGColor;
    core.shadowOffset = CGSizeMake(0, 0.5);
    core.shadowOpacity = 0.20;
    core.shadowRadius = 1.5;
    [glass.contentView.layer addSublayer:core];
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        CABasicAnimation *pulse =
            [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @1.0;
        pulse.toValue = @0.18;
        pulse.duration = 0.25;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        pulse.timingFunction = [CAMediaTimingFunction
            functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [core addAnimation:pulse forKey:@"LCNPBallBlink"];
    }

    UITapGestureRecognizer *tripleTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleTripleTap:)];
    tripleTap.numberOfTapsRequired = 3;
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleDoubleTap:)];
    doubleTap.numberOfTapsRequired = 2;
    UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleSingleTap:)];
    singleTap.numberOfTapsRequired = 1;
    [doubleTap requireGestureRecognizerToFail:tripleTap];
    [singleTap requireGestureRecognizerToFail:doubleTap];
    [singleTap requireGestureRecognizerToFail:tripleTap];

    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleHold:)];
    hold.minimumPressDuration = 1.0;
    hold.allowableMovement = 10.0;
    hold.delegate = self;

    LCNPBallPanGestureRecognizer *pan = [[LCNPBallPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handlePan:)];
    pan.delegate = self;
    pan.delaysTouchesBegan = NO;
    pan.delaysTouchesEnded = NO;
    pan.cancelsTouchesInView = YES;

    for (UITapGestureRecognizer *tap in @[singleTap, doubleTap, tripleTap]) {
        [tap requireGestureRecognizerToFail:hold];
        [tap requireGestureRecognizerToFail:pan];
        [ball addGestureRecognizer:tap];
    }
    [ball addGestureRecognizer:hold];
    [ball addGestureRecognizer:pan];

    [self.rootViewController.view addSubview:ball];
    self.ball = ball;
}

- (CGRect)ballRestFrame {
    CGRect bounds = self.window.bounds;
    CGFloat x = self.onLeft ? 8.0
        : CGRectGetWidth(bounds) - LCNPBallDiameter - 8.0;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat top = MAX(25.0, safe.top + 6.0);
    CGFloat bottom = MAX(24.0, safe.bottom + 8.0);
    CGFloat latest = CGRectGetHeight(bounds) - LCNPBallDiameter - bottom;
    CGFloat y = latest < top
        ? MAX(0.0, (CGRectGetHeight(bounds) - LCNPBallDiameter) / 2.0)
        : LCNPClamp(CGRectGetHeight(bounds) * self.centerYRatio -
                        LCNPBallDiameter / 2.0, top, latest);
    return CGRectMake(x, y, LCNPBallDiameter, LCNPBallDiameter);
}

- (void)layoutBallAnimated:(BOOL)animated {
    if (self.ball == nil || self.window == nil || self.panning) return;
    CGRect frame = [self ballRestFrame];
    if (self.snapped) {
        frame.origin.x = self.onLeft
            ? -LCNPBallDiameter / 2.0
            : CGRectGetWidth(self.window.bounds) - LCNPBallDiameter / 2.0;
    }
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.34 delay:0
             usingSpringWithDamping:0.78 initialSpringVelocity:0.25
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionAllowUserInteraction
                         animations:^{ self.ball.frame = frame; }
                         completion:nil];
    } else {
        self.ball.frame = frame;
    }
}

- (void)saveBallPosition {
    NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
    [defaults setBool:self.onLeft forKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.onLeft"]];
    [defaults setObject:@(self.centerYRatio) forKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.centerY"]];
    [defaults synchronize];
}

#pragma mark 淡化与吸附

- (void)scheduleFadeAndSnap {
    [self.fadeTimer invalidate];
    [self.snapTimer invalidate];
    if (self.panelOpen || self.ball == nil || self.window.hidden) return;
    __weak typeof(self) weakSelf = self;
    if (!self.faded) {
        self.fadeTimer = [NSTimer
            scheduledTimerWithTimeInterval:LCNPBallFadeDelay repeats:NO
                                     block:^(NSTimer *timer) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf.panelOpen ||
                strongSelf.panning || strongSelf.window.hidden) return;
            strongSelf.faded = YES;
            [UIView animateWithDuration:0.45 animations:^{
                strongSelf.ball.alpha = LCNPBallFadedAlpha;
            }];
        }];
    }
    if (!self.snapped) {
        self.snapTimer = [NSTimer
            scheduledTimerWithTimeInterval:LCNPBallSnapDelay repeats:NO
                                     block:^(NSTimer *timer) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf.panelOpen ||
                strongSelf.panning || strongSelf.window.hidden) return;
            strongSelf.snapped = YES;
            [strongSelf layoutBallAnimated:YES];
        }];
    }
}

- (void)wakeBall {
    [self.fadeTimer invalidate];
    [self.snapTimer invalidate];
    BOOL wasSnapped = self.snapped;
    self.snapped = NO;
    self.faded = NO;
    if (wasSnapped) {
        [self layoutBallAnimated:NO];
    }
    [UIView animateWithDuration:0.20 animations:^{
        self.ball.alpha = LCNPBallNormalAlpha;
        self.ball.transform = CGAffineTransformIdentity;
    }];
}

#pragma mark 手势动作

- (void)handleSingleTap:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) return;
    [self wakeBall];
    if (self.panelOpen) {
        [self closePanelAnimated:YES];
    } else {
        [self openPanel];
    }
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) return;
    [self wakeBall];
    [self closePanelAnimated:NO];
    [self returnToDesktop];
}

- (void)handleTripleTap:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateEnded) return;
    [self wakeBall];
    [self closePanelAnimated:NO];
    if (self.classicMode) {
        // 经典模式只有一个客体，三击同样回桌面。
        [self returnToDesktop];
        return;
    }
    if (![[LCNPGuestManager sharedManager] switchToPreviousGuest]) {
        // 没有上一个客体就开坞选应用，不做无反应手势。
        [self openPanel];
    }
}

- (void)handleHold:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        if (@available(iOS 10.0, *)) {
            [[[UIImpactFeedbackGenerator alloc]
                initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
        }
        if (self.faded || self.snapped) {
            // 淡化/吸附后长按武装拖动，不进设置（同三合一）。
            self.holdDragArmed = YES;
            [self wakeBall];
            [UIView animateWithDuration:0.18 animations:^{
                self.ball.transform = CGAffineTransformMakeScale(1.07, 1.07);
            }];
            return;
        }
        [self wakeBall];
        [self closePanelAnimated:NO];
        [self openSettings];
    } else if (recognizer.state == UIGestureRecognizerStateEnded ||
               recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        if (self.holdDragArmed && !self.panning) {
            [UIView animateWithDuration:0.18 animations:^{
                self.ball.transform = CGAffineTransformIdentity;
            }];
            [self scheduleFadeAndSnap];
        }
        self.holdDragArmed = NO;
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)recognizer {
    CGPoint point = [recognizer locationInView:self.rootViewController.view];
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.panning = YES;
        self.panWasSnapped = self.snapped;
        self.panSnapRestored = NO;
        self.panStartPoint = point;
        self.panOriginalCenter = self.ball.center;
        [self.fadeTimer invalidate];
        [self.snapTimer invalidate];
        self.faded = NO;
        self.ball.alpha = 1.0;
        [self closePanelAnimated:NO];
        [UIView animateWithDuration:0.18 animations:^{
            self.ball.transform = CGAffineTransformMakeScale(1.07, 1.07);
        }];
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        if (!self.panning) return;
        CGPoint move = CGPointMake(point.x - self.panStartPoint.x,
                                   point.y - self.panStartPoint.y);
        CGRect bounds = self.window.bounds;
        UIEdgeInsets safe = self.window.safeAreaInsets;
        CGFloat half = LCNPBallDiameter / 2.0;
        CGFloat minY = MAX(60.0, safe.top + 6.0) + half;
        CGFloat maxY = MAX(minY,
            CGRectGetHeight(bounds) - MAX(36.0, safe.bottom + 8.0) - half);
        if (self.panWasSnapped && !self.panSnapRestored) {
            CGFloat inward = self.onLeft ? move.x : -move.x;
            if (inward > 14.0 && fabs(move.x) > fabs(move.y)) {
                self.panSnapRestored = YES;
                self.snapped = NO;
                [self layoutBallAnimated:NO];
                self.panStartPoint = point;
                self.panOriginalCenter = self.ball.center;
            } else {
                CGFloat centerX = self.onLeft ? 0.0 : CGRectGetWidth(bounds);
                self.ball.center = CGPointMake(centerX,
                    LCNPClamp(self.panOriginalCenter.y + move.y, minY, maxY));
            }
            return;
        }
        CGFloat minX = half + 2.0;
        CGFloat maxX = MAX(minX, CGRectGetWidth(bounds) - half - 2.0);
        self.ball.center = CGPointMake(
            LCNPClamp(self.panOriginalCenter.x + move.x, minX, maxX),
            LCNPClamp(self.panOriginalCenter.y + move.y, minY, maxY));
    } else if (recognizer.state == UIGestureRecognizerStateEnded ||
               recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        BOOL wasPanning = self.panning;
        self.panning = NO;
        self.holdDragArmed = NO;
        if (!wasPanning) return;
        if (recognizer.state == UIGestureRecognizerStateEnded) {
            if (!(self.panWasSnapped && !self.panSnapRestored)) {
                self.onLeft =
                    self.ball.center.x < CGRectGetWidth(self.window.bounds) / 2.0;
            }
            CGFloat height = CGRectGetHeight(self.window.bounds);
            if (height > 0) {
                self.centerYRatio =
                    LCNPClamp(self.ball.center.y / height, 0.12, 0.88);
            }
            [self saveBallPosition];
        }
        self.snapped = self.panWasSnapped && !self.panSnapRestored &&
            recognizer.state == UIGestureRecognizerStateEnded;
        [UIView animateWithDuration:0.18 animations:^{
            self.ball.transform = CGAffineTransformIdentity;
            self.ball.alpha = LCNPBallNormalAlpha;
        }];
        [self layoutBallAnimated:YES];
        [self scheduleFadeAndSnap];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:
    (UIGestureRecognizer *)otherGestureRecognizer {
    // 淡化后长按武装拖动时，长按与拖动要能同时识别。
    return ([gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]] &&
            [otherGestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) ||
           ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]] &&
            [otherGestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]);
}

#pragma mark 核心动作

- (void)returnToDesktop {
    if (self.classicMode) {
        [[LCNPGuestManager sharedManager] classicReturnHomeFromFloatingBall];
        return;
    }
    if (![[LCNPGuestManager sharedManager] returnVisibleGuestToDesktop]) {
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
    }
}

- (void)openSettings {
    if (self.classicMode) {
        // 先记待打开页再回宿主，桌面出现时切到设置页。
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setObject:@3 forKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"pendingTab"]];
        [defaults synchronize];
        [[LCNPGuestManager sharedManager] classicReturnHomeFromFloatingBall];
        return;
    }
    if (![[LCNPGuestManager sharedManager] returnVisibleGuestToDesktop]) {
        [[LCNPDesktopManager sharedManager] showSettingsFromFloatingBall];
    } else {
        // 客体收起动画后桌面恢复，延迟切设置页。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(0.55 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [[LCNPDesktopManager sharedManager] showSettingsFromFloatingBall];
        });
    }
}

#pragma mark 悬浮坞

- (void)openPanel {
    if (self.panelOpen || self.window == nil) return;
    [self.fadeTimer invalidate];
    [self.snapTimer invalidate];
    self.panelApps = self.classicMode
        ? @[] : [[LCNPDesktopManager sharedManager] floatingDockApps];
    [self buildPanel];
    if (self.panel == nil) {
        [self scheduleFadeAndSnap];
        return;
    }
    self.panelOpen = YES;
    self.ball.alpha = 0.0;
    self.ball.userInteractionEnabled = NO;
    self.window.panelView = self.panel;
    CGRect target = self.panel.frame;
    CGRect start = target;
    start.origin.x = self.onLeft
        ? target.origin.x - LCNPDockWidth
        : target.origin.x + LCNPDockWidth;
    self.panel.frame = start;
    self.panel.alpha = 0.0;
    [UIView animateWithDuration:0.38 delay:0
         usingSpringWithDamping:0.86 initialSpringVelocity:0.2
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.panel.frame = target;
        self.panel.alpha = 1.0;
    } completion:nil];
}

- (void)closePanelAnimated:(BOOL)animated {
    if (!self.panelOpen && self.panel == nil) return;
    self.panelOpen = NO;
    UIVisualEffectView *panel = self.panel;
    self.panel = nil;
    self.panelScrollView = nil;
    self.window.panelView = nil;
    self.ball.userInteractionEnabled = YES;
    void (^finish)(void) = ^{
        [panel removeFromSuperview];
    };
    if (animated && panel != nil &&
        !UIAccessibilityIsReduceMotionEnabled()) {
        CGRect frame = panel.frame;
        frame.origin.x += self.onLeft ? -LCNPDockWidth : LCNPDockWidth;
        [UIView animateWithDuration:0.30 animations:^{
            panel.frame = frame;
            panel.alpha = 0.0;
            self.ball.alpha = LCNPBallNormalAlpha;
        } completion:^(BOOL finished) { finish(); }];
    } else {
        self.ball.alpha = LCNPBallNormalAlpha;
        finish();
    }
    if ([self shouldShow]) {
        [self scheduleFadeAndSnap];
    }
}

- (void)buildPanel {
    [self.panel removeFromSuperview];
    self.panel = nil;
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    NSInteger appCount = (NSInteger)self.panelApps.count;
    // 房子 + 设置两个固定格 + 应用格；经典模式只有固定格。
    NSInteger itemCount = appCount + 2;
    CGFloat rowHeight = LCNPDockIconSize + 14.0;
    CGFloat maxHeight = CGRectGetHeight(bounds) - safe.top - safe.bottom - 48.0;
    CGFloat panelHeight = MIN(maxHeight, itemCount * rowHeight + 20.0);
    panelHeight = MAX(panelHeight, rowHeight + 20.0);
    CGFloat panelX = self.onLeft ? 8.0
        : CGRectGetWidth(bounds) - LCNPDockWidth - 8.0;
    CGFloat centerY = LCNPClamp(self.ball.center.y,
        safe.top + panelHeight / 2.0 + 12.0,
        CGRectGetHeight(bounds) - safe.bottom - panelHeight / 2.0 - 12.0);
    CGRect frame = CGRectMake(panelX, centerY - panelHeight / 2.0,
                              LCNPDockWidth, panelHeight);

    UIBlurEffect *blur = [UIBlurEffect
        effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    UIVisualEffectView *panel =
        [[UIVisualEffectView alloc] initWithEffect:blur];
    panel.frame = frame;
    panel.layer.cornerRadius = 26.0;
    panel.clipsToBounds = YES;
    panel.layer.borderWidth = 0.5;
    panel.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    panel.layer.shadowColor = [UIColor blackColor].CGColor;
    panel.layer.shadowOpacity = 0.28;
    panel.layer.shadowRadius = 18.0;
    panel.layer.shadowOffset = CGSizeMake(0, 8);

    UIScrollView *scroll = [[UIScrollView alloc]
        initWithFrame:CGRectMake(0, 10.0, LCNPDockWidth,
                                 panelHeight - 20.0)];
    scroll.showsVerticalScrollIndicator = NO;
    scroll.alwaysBounceVertical = itemCount * rowHeight >
        CGRectGetHeight(scroll.bounds);
    [panel.contentView addSubview:scroll];
    self.panelScrollView = scroll;

    CGFloat y = 0.0;
    for (NSInteger index = 0; index < appCount; index++) {
        LCNPAppModel *app = self.panelApps[index];
        UIButton *button = [self dockButtonWithImage:[app cachedIconImage] ?:
            [app placeholderIconImage] symbol:nil title:app.displayName];
        button.frame = CGRectMake((LCNPDockWidth - LCNPDockIconSize) / 2.0, y,
                                  LCNPDockIconSize, LCNPDockIconSize);
        button.tag = index;
        [button addTarget:self action:@selector(handleDockAppButton:)
         forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:button];
        y += rowHeight;
    }
    UIButton *home = [self dockButtonWithImage:nil symbol:@"house.fill"
                                         title:@"桌面"];
    home.frame = CGRectMake((LCNPDockWidth - LCNPDockIconSize) / 2.0, y,
                            LCNPDockIconSize, LCNPDockIconSize);
    [home addTarget:self action:@selector(handleDockHomeButton)
   forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:home];
    y += rowHeight;
    UIButton *settings = [self dockButtonWithImage:nil symbol:@"gearshape.fill"
                                             title:@"设置"];
    settings.frame = CGRectMake((LCNPDockWidth - LCNPDockIconSize) / 2.0, y,
                                LCNPDockIconSize, LCNPDockIconSize);
    [settings addTarget:self action:@selector(handleDockSettingsButton)
       forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:settings];
    y += rowHeight;

    scroll.contentSize = CGSizeMake(LCNPDockWidth, y);
    [self.rootViewController.view addSubview:panel];
    self.panel = panel;
}

- (UIButton *)dockButtonWithImage:(UIImage *)image
                           symbol:(NSString *)symbol
                            title:(NSString *)title {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    button.layer.cornerRadius = 14.0;
    button.clipsToBounds = YES;
    button.accessibilityLabel = title;
    if (image != nil) {
        [button setImage:image forState:UIControlStateNormal];
        button.imageView.contentMode = UIViewContentModeScaleAspectFill;
        button.contentHorizontalAlignment =
            UIControlContentHorizontalAlignmentFill;
        button.contentVerticalAlignment =
            UIControlContentVerticalAlignmentFill;
    } else if (symbol.length > 0 && @available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:26.0
                                                            weight:UIImageSymbolWeightMedium];
        [button setImage:[UIImage systemImageNamed:symbol
                                 withConfiguration:configuration]
                forState:UIControlStateNormal];
        button.tintColor = [UIColor whiteColor];
    }
    return button;
}

- (void)handleDockAppButton:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.panelApps.count) return;
    LCNPAppModel *app = self.panelApps[sender.tag];
    [self closePanelAnimated:NO];
    [[LCNPDesktopManager sharedManager] launchAppFromFloatingDock:app];
}

- (void)handleDockHomeButton {
    [self closePanelAnimated:NO];
    [self returnToDesktop];
}

- (void)handleDockSettingsButton {
    [self closePanelAnimated:NO];
    [self openSettings];
}

@end

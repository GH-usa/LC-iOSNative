// LCNPFloatingBall.m
// LC原生插件（LC-iOSNative）v1
// 三合一微珠悬浮球核心适配（参考 lcstrengthen-nogrid 的
// FloatingMenu/LCFloatingMenu.m 与三合一现行手势口径）：
// - 球径 72、玻璃球 + 白环 + 红色小圆点（球径 15%、0.5 秒闪烁）、常态透明度 0.72；
// - 闲置 3 秒淡化到 35%，闲置 5 秒贴边吸附露半颗；
// - 桌面与应用内都显示（设置开关控制）；单击回首页（桌面）、双击新布局、
//   三击 iPad 布局、长按 iPhone 布局（WU 2026-12-21 最新口径）；
//   设置靠桌面齿轮图标进入；桌面单击同样回首页并收起布局总览；
//   布局已打开时双击/三击/长按原地切布局；
//   直接拖动移动（淡化/吸附态也一样），松手贴边。手势用单一触摸状态机判定，
//   不再让单击/双击/三击/长按/拖动五个识别器互相 require-to-fail 吞手势。
// 只搬悬浮球/坞/多任务布局核心，不带主题、源、更新等无关功能。

#import "LCNPFloatingBall.h"
#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import "LCNPGuest.h"
#import "LCNPSettings.h"
#import <QuartzCore/QuartzCore.h>

// 默认值与三合一微珠一致：球径 72、常态透明度 0.72、闲置 3 秒淡化到
// 35%、5 秒贴边露半颗；实际取值走 LCNPSettings，设置页改完即时套用。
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
@property (nonatomic, copy) void (^onOutsidePanelTouch)(void);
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
    if (self.panelView != nil && self.onOutsidePanelTouch != nil) {
        // 点坞外收起坞，触摸本身仍穿透到桌面/应用。
        void (^handler)(void) = self.onOutsidePanelTouch;
        dispatch_async(dispatch_get_main_queue(), ^{ handler(); });
    }
    return nil;
}
@end

#pragma mark - 球体触摸视图（单一状态机入口）

/// 球的全部触摸只从这里进管理器：单击/双击/三击/长按/拖动由同一状态机
/// 按时间与位移判定，避免多个手势识别器互相等待失败导致只有单击可达。
@interface LCNPBallView : UIView
@property (nonatomic, copy) void (^onTouchesBegan)(NSSet<UITouch *> *touches, UIEvent *event);
@property (nonatomic, copy) void (^onTouchesMoved)(NSSet<UITouch *> *touches, UIEvent *event);
@property (nonatomic, copy) void (^onTouchesEnded)(NSSet<UITouch *> *touches, UIEvent *event);
@property (nonatomic, copy) void (^onTouchesCancelled)(NSSet<UITouch *> *touches, UIEvent *event);
@property (nonatomic, copy) void (^onAccessibilityActivate)(void);
@end

@implementation LCNPBallView
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchesBegan != nil) self.onTouchesBegan(touches, event);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchesMoved != nil) self.onTouchesMoved(touches, event);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchesEnded != nil) self.onTouchesEnded(touches, event);
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchesCancelled != nil) self.onTouchesCancelled(touches, event);
}
- (BOOL)accessibilityActivate {
    if (self.onAccessibilityActivate != nil) {
        self.onAccessibilityActivate();
        return YES;
    }
    return [super accessibilityActivate];
}
@end

#pragma mark - 管理器

@interface LCNPFloatingBallManager ()
@property (nonatomic, strong) LCNPFloatingWindow *window;
@property (nonatomic, strong) UIViewController *rootViewController;
@property (nonatomic, strong) LCNPBallView *ball;
@property (nonatomic, strong) UIVisualEffectView *ballGlass;
@property (nonatomic, strong) CAShapeLayer *ballRingLayer;
@property (nonatomic, strong) CAShapeLayer *ballCoreLayer;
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
@property (nonatomic, weak) UITouch *activeTouch;
@property (nonatomic, assign) CGPoint touchStartPoint;
@property (nonatomic, assign) BOOL touchMovedBeyondThreshold;
@property (nonatomic, assign) BOOL longPressFired;
@property (nonatomic, assign) NSInteger pendingTapCount;
@property (nonatomic, assign) NSTimeInterval lastTapEndedAt;
@property (nonatomic, assign) NSUInteger tapGeneration;
@property (nonatomic, assign) NSUInteger longPressGeneration;
- (void)ballTouchesBegan:(NSSet<UITouch *> *)touches;
- (void)ballTouchesMoved:(NSSet<UITouch *> *)touches;
- (void)ballTouchesEnded:(NSSet<UITouch *> *)touches;
- (void)ballTouchesCancelled:(NSSet<UITouch *> *)touches;
- (void)performSingleTap;
- (CGFloat)ballDiameter;
- (CGFloat)ballNormalAlpha;
- (void)updateBallAppearance;
- (void)noRunningGuestFeedback;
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

- (CGFloat)ballDiameter { return [LCNPSettings floatingBallDiameter]; }
- (CGFloat)ballNormalAlpha { return [LCNPSettings floatingBallOpacity]; }

#pragma mark 安装与显隐

- (void)syncHostGuestVisible:(BOOL)guestVisible {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            self.hostGuestVisible = guestVisible;
            // 桌面与应用内都显示：客体显隐只更新状态，不再隐藏球/关坞。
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
            // 大小/透明度/淡化/贴边/红点改完马上套到现有球上，
            // 不等重开 LC；经典客体进程下次进入时读同一份持久化设置。
            [self updateBallAppearance];
            [self refreshVisibility];
            if ([LCNPSettings floatingBallEnabled] && !self.panelOpen &&
                self.activeTouch == nil) {
                [self scheduleFadeAndSnap];
            }
        } @catch (NSException *exception) {
        }
    });
}

- (void)updateBallAppearance {
    if (self.ball == nil) return;
    CGFloat diameter = [self ballDiameter];
    CGPoint center = self.ball.center;
    self.ball.bounds = CGRectMake(0.0, 0.0, diameter, diameter);
    self.ball.center = center;
    self.ball.layer.shadowPath = [UIBezierPath
        bezierPathWithOvalInRect:self.ball.bounds].CGPath;
    self.ballGlass.frame = self.ball.bounds;
    self.ballGlass.layer.cornerRadius = diameter / 2.0;

    CGFloat ringInset = diameter * 0.30;
    self.ballRingLayer.frame = self.ball.bounds;
    self.ballRingLayer.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectInset(self.ball.bounds, ringInset, ringInset)].CGPath;
    self.ballRingLayer.lineWidth = MAX(1.2, diameter * 0.03);

    CGFloat coreInset = diameter * 0.425;
    self.ballCoreLayer.frame = self.ball.bounds;
    self.ballCoreLayer.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectInset(self.ball.bounds, coreInset, coreInset)].CGPath;
    [self.ballCoreLayer removeAnimationForKey:@"LCNPBallBlink"];
    self.ballCoreLayer.opacity = 1.0;
    if ([LCNPSettings floatingBallRedDotBlinkEnabled] &&
        !UIAccessibilityIsReduceMotionEnabled()) {
        CABasicAnimation *pulse =
            [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @1.0;
        pulse.toValue = @0.18;
        pulse.duration = 0.25;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        pulse.timingFunction = [CAMediaTimingFunction
            functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.ballCoreLayer addAnimation:pulse forKey:@"LCNPBallBlink"];
    }

    if (![LCNPSettings floatingBallIdleFadeEnabled]) self.faded = NO;
    if (![LCNPSettings floatingBallEdgeSnapEnabled] && self.snapped) {
        self.snapped = NO;
    }
    if (!self.panning && self.activeTouch == nil) {
        self.ball.alpha = self.faded
            ? [LCNPSettings floatingBallIdleFadeAlpha]
            : [self ballNormalAlpha];
        [self layoutBallAnimated:NO];
    }
}

- (BOOL)shouldShow {
    // 只受设置开关控制：宿主桌面、多任务客体、经典客体都显示。
    return [LCNPSettings floatingBallEnabled];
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
    // 客体轮询每 0.8 秒调到这里：触摸/连点确认期间不重排球位、
    // 不重置淡化吸附定时，否则连点间球跳位、淡化永远等不到。
    if (self.activeTouch != nil || self.pendingTapCount > 0) return;
    [self layoutBallAnimated:NO];
    if (!self.panelOpen && !self.fadeTimer.isValid &&
        !self.snapTimer.isValid) {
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
    __weak typeof(self) weakSelf = self;
    window.onOutsidePanelTouch = ^{
        [weakSelf closePanelAnimated:YES];
    };
    // 不 makeKey：不抢客体键盘/焦点，只显示。
    window.hidden = NO;
    return YES;
}

#pragma mark 球体

- (void)buildBall {
    LCNPBallView *ball = [[LCNPBallView alloc]
        initWithFrame:CGRectMake(0, 0, [self ballDiameter], [self ballDiameter])];
    ball.alpha = [self ballNormalAlpha];
    ball.isAccessibilityElement = YES;
    ball.accessibilityTraits = UIAccessibilityTraitButton;
    ball.accessibilityLabel = @"悬浮球";
    ball.accessibilityHint = @"单击回首页，双击新布局，三击 iPad 布局，长按 iPhone 布局";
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
    glass.layer.cornerRadius = [self ballDiameter] / 2.0;
    glass.clipsToBounds = YES;
    glass.layer.borderWidth = 0.5;
    glass.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
    glass.userInteractionEnabled = NO;
    [ball addSubview:glass];

    // 白环（球径约 40%）+ 红色小圆点（球径 15%、0.5 秒闪烁），同三合一微珠。
    CGFloat diameter = [self ballDiameter];
    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.frame = ball.bounds;
    CGFloat ringInset = diameter * 0.30;
    ring.path = [UIBezierPath bezierPathWithOvalInRect:
        CGRectInset(ball.bounds, ringInset, ringInset)].CGPath;
    ring.fillColor = [UIColor clearColor].CGColor;
    ring.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    ring.lineWidth = MAX(1.2, diameter * 0.03);
    [glass.contentView.layer addSublayer:ring];
    self.ballRingLayer = ring;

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
    self.ballCoreLayer = core;
    if ([LCNPSettings floatingBallRedDotBlinkEnabled] &&
        !UIAccessibilityIsReduceMotionEnabled()) {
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

    __weak typeof(self) weakSelf = self;
    ball.onTouchesBegan = ^(NSSet<UITouch *> *touches, UIEvent *event) {
        [weakSelf ballTouchesBegan:touches];
    };
    ball.onTouchesMoved = ^(NSSet<UITouch *> *touches, UIEvent *event) {
        [weakSelf ballTouchesMoved:touches];
    };
    ball.onTouchesEnded = ^(NSSet<UITouch *> *touches, UIEvent *event) {
        [weakSelf ballTouchesEnded:touches];
    };
    ball.onTouchesCancelled = ^(NSSet<UITouch *> *touches, UIEvent *event) {
        [weakSelf ballTouchesCancelled:touches];
    };
    ball.onAccessibilityActivate = ^{
        [weakSelf performSingleTap];
    };

    [self.rootViewController.view addSubview:ball];
    self.ball = ball;
    self.ballGlass = glass;
}

- (CGRect)ballRestFrame {
    CGRect bounds = self.window.bounds;
    CGFloat x = self.onLeft ? 8.0
        : CGRectGetWidth(bounds) - [self ballDiameter] - 8.0;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat top = MAX(25.0, safe.top + 6.0);
    CGFloat bottom = MAX(24.0, safe.bottom + 8.0);
    CGFloat latest = CGRectGetHeight(bounds) - [self ballDiameter] - bottom;
    CGFloat y = latest < top
        ? MAX(0.0, (CGRectGetHeight(bounds) - [self ballDiameter]) / 2.0)
        : LCNPClamp(CGRectGetHeight(bounds) * self.centerYRatio -
                        [self ballDiameter] / 2.0, top, latest);
    return CGRectMake(x, y, [self ballDiameter], [self ballDiameter]);
}

- (void)layoutBallAnimated:(BOOL)animated {
    if (self.ball == nil || self.window == nil || self.panning) return;
    CGRect frame = [self ballRestFrame];
    if (self.snapped) {
        frame.origin.x = self.onLeft
            ? -[self ballDiameter] / 2.0
            : CGRectGetWidth(self.window.bounds) - [self ballDiameter] / 2.0;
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
    if (!self.faded && [LCNPSettings floatingBallIdleFadeEnabled]) {
        self.fadeTimer = [NSTimer
            scheduledTimerWithTimeInterval:[LCNPSettings floatingBallIdleFadeDelay] repeats:NO
                                     block:^(NSTimer *timer) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf.panelOpen ||
                strongSelf.panning || strongSelf.window.hidden) return;
            strongSelf.faded = YES;
            [UIView animateWithDuration:0.45 animations:^{
                strongSelf.ball.alpha = [LCNPSettings floatingBallIdleFadeAlpha];
            }];
        }];
    }
    if (!self.snapped && [LCNPSettings floatingBallEdgeSnapEnabled]) {
        self.snapTimer = [NSTimer
            scheduledTimerWithTimeInterval:[LCNPSettings floatingBallEdgeSnapDelay] repeats:NO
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
        self.ball.alpha = [self ballNormalAlpha];
        self.ball.transform = CGAffineTransformIdentity;
    }];
}

#pragma mark 手势状态机（单击/双击/三击/长按/拖动）

// 旧实现五识别器互相 require-to-fail，且淡化/吸附后（闲置 3/5 秒即进入）
// 长按曾被改成“武装拖动”，真机只剩单击可达。现统一判定：
// - 位移超过阈值立即拖动（任何状态，含淡化/吸附）；
// - 静止满长按时长触发 iPhone 布局（任何状态，不再被淡化/吸附吞掉）；
// - 松手计数，连点窗口内累计，单/双延迟确认、三击立即触发。
static const CGFloat LCNPBallDragThreshold = 16.0;
static const NSTimeInterval LCNPBallTapWindow = 0.42;
static const NSTimeInterval LCNPBallLongPressDuration = 0.5;

- (void)ballTouchesBegan:(NSSet<UITouch *> *)touches {
    if (self.activeTouch != nil || touches.count == 0) return;
    UITouch *touch = touches.anyObject;
    self.activeTouch = touch;
    self.touchStartPoint = [touch locationInView:self.rootViewController.view];
    self.touchMovedBeyondThreshold = NO;
    self.longPressFired = NO;
    // 新一击到来先取消待确认的单/双击，避免先回首页再执行双击。
    self.tapGeneration += 1;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.lastTapEndedAt > LCNPBallTapWindow + 0.15) {
        self.pendingTapCount = 0;
    }
    [self.fadeTimer invalidate];
    [self.snapTimer invalidate];
    // 按下先亮起（淡化/吸附态也一样），但不解除吸附移位，
    // 免得连点第二下时球已跳离手指落点。
    self.faded = NO;
    self.ball.alpha = [self ballNormalAlpha];
    self.longPressGeneration += 1;
    NSUInteger generation = self.longPressGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(LCNPBallLongPressDuration * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil ||
            strongSelf.longPressGeneration != generation ||
            strongSelf.activeTouch == nil ||
            strongSelf.panning ||
            strongSelf.touchMovedBeyondThreshold) {
            return;
        }
        strongSelf.longPressFired = YES;
        strongSelf.pendingTapCount = 0;
        [strongSelf performLongPress];
    });
}

- (void)ballTouchesMoved:(NSSet<UITouch *> *)touches {
    UITouch *touch = self.activeTouch;
    if (touch == nil || ![touches containsObject:touch]) return;
    CGPoint point = [touch locationInView:self.rootViewController.view];
    if (self.longPressFired) return;
    if (!self.panning) {
        CGFloat distance = hypot(point.x - self.touchStartPoint.x,
                                 point.y - self.touchStartPoint.y);
        if (distance <= LCNPBallDragThreshold) return;
        self.touchMovedBeyondThreshold = YES;
        self.pendingTapCount = 0;
        self.longPressGeneration += 1;
        self.tapGeneration += 1;
        [self beginPanAtPoint:self.touchStartPoint];
    }
    [self movePanToPoint:point];
}

- (void)ballTouchesEnded:(NSSet<UITouch *> *)touches {
    UITouch *touch = self.activeTouch;
    if (touch == nil || ![touches containsObject:touch]) return;
    CGPoint point = [touch locationInView:self.rootViewController.view];
    self.activeTouch = nil;
    self.longPressGeneration += 1;
    if (self.panning) {
        [self movePanToPoint:point];
        [self endPanCancelled:NO];
        self.pendingTapCount = 0;
        return;
    }
    if (self.longPressFired) {
        self.longPressFired = NO;
        self.pendingTapCount = 0;
        [self scheduleFadeAndSnap];
        return;
    }
    CGFloat distance = hypot(point.x - self.touchStartPoint.x,
                             point.y - self.touchStartPoint.y);
    if (distance > LCNPBallDragThreshold) {
        self.pendingTapCount = 0;
        [self scheduleFadeAndSnap];
        return;
    }
    // 系统 tapCount 兜底：与自计数取大，连点不因窗口边缘漏计。
    self.pendingTapCount = MAX(self.pendingTapCount + 1,
                               MIN(touch.tapCount, 3));
    self.lastTapEndedAt = [NSDate timeIntervalSinceReferenceDate];
    if (self.pendingTapCount >= 3) {
        self.pendingTapCount = 0;
        self.tapGeneration += 1;
        [self performTripleTap];
        return;
    }
    self.tapGeneration += 1;
    NSUInteger generation = self.tapGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(LCNPBallTapWindow * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil ||
            strongSelf.tapGeneration != generation ||
            strongSelf.activeTouch != nil) {
            return;
        }
        NSInteger count = strongSelf.pendingTapCount;
        strongSelf.pendingTapCount = 0;
        if (count >= 2) {
            [strongSelf performDoubleTap];
        } else if (count == 1) {
            [strongSelf performSingleTap];
        }
    });
}

- (void)ballTouchesCancelled:(NSSet<UITouch *> *)touches {
    if (self.activeTouch == nil ||
        ![touches containsObject:self.activeTouch]) return;
    self.activeTouch = nil;
    self.longPressGeneration += 1;
    self.tapGeneration += 1;
    self.pendingTapCount = 0;
    self.longPressFired = NO;
    if (self.panning) {
        [self endPanCancelled:YES];
    } else {
        [self scheduleFadeAndSnap];
    }
}

- (void)ballActionFeedback {
    if (@available(iOS 10.0, *)) {
        [[[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    }
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.12 animations:^{
            self.ball.transform = CGAffineTransformMakeScale(1.12, 1.12);
        } completion:^(BOOL finished) {
            [UIView animateWithDuration:0.16 animations:^{
                self.ball.transform = CGAffineTransformIdentity;
            }];
        }];
    }
}

- (void)noRunningGuestFeedback {
    // 没有保活应用时布局打不开，但不能装死：中震动 + 球明显缩放一下，
    // 让用户知道手势收到了、只是没有可切换的应用。
    if (@available(iOS 10.0, *)) {
        [[[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    }
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    [UIView animateWithDuration:0.13 animations:^{
        self.ball.transform = CGAffineTransformMakeScale(0.78, 0.78);
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.24 delay:0
             usingSpringWithDamping:0.55 initialSpringVelocity:0.4
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.ball.transform = CGAffineTransformIdentity;
        } completion:nil];
    }];
}

- (BOOL)presentLayoutFromBall:(LCNPLayoutPresentation)presentation {
    if (self.classicMode) return NO;
    [self closePanelAnimated:NO];
    return [[LCNPGuestManager sharedManager] presentLayout:presentation];
}

- (void)performSingleTap {
    [self ballActionFeedback];
    [self wakeBall];
    [self closePanelAnimated:NO];
    // 单击回首页：应用内收客体回桌面；桌面上收起布局总览并露桌面。
    [self returnToDesktop];
}

- (void)performDoubleTap {
    [self ballActionFeedback];
    [self wakeBall];
    // 双击新布局：桌面上有保活应用也直接打开；没有运行应用只给反馈，
    // 不再假装回首页（已经在桌面时会像没反应）。
    if ([self presentLayoutFromBall:LCNPLayoutPresentationNew]) return;
    [self closePanelAnimated:NO];
    [self noRunningGuestFeedback];
    [self scheduleFadeAndSnap];
}

- (void)performTripleTap {
    [self ballActionFeedback];
    [self wakeBall];
    // 三击 iPad 布局：桌面上有保活应用也直接打开；没有运行应用只给反馈。
    if ([self presentLayoutFromBall:LCNPLayoutPresentationIPad]) return;
    [self closePanelAnimated:NO];
    [self noRunningGuestFeedback];
    [self scheduleFadeAndSnap];
}

- (void)performLongPress {
    if (@available(iOS 10.0, *)) {
        [[[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    }
    // 长按 iPhone 布局（淡化/吸附态也一样）；拖动改由位移触发。
    // 设置靠桌面齿轮图标进入，长按不再进设置。
    [self wakeBall];
    // 长按 iPhone 布局：桌面上有保活应用也直接打开；没有运行应用只给反馈。
    if ([self presentLayoutFromBall:LCNPLayoutPresentationIPhone]) return;
    [self closePanelAnimated:NO];
    [self noRunningGuestFeedback];
    [self scheduleFadeAndSnap];
}

- (void)beginPanAtPoint:(CGPoint)point {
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
}

- (void)movePanToPoint:(CGPoint)point {
    if (!self.panning) return;
    CGPoint move = CGPointMake(point.x - self.panStartPoint.x,
                               point.y - self.panStartPoint.y);
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat half = [self ballDiameter] / 2.0;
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
}

- (void)endPanCancelled:(BOOL)cancelled {
    BOOL wasPanning = self.panning;
    self.panning = NO;
    if (!wasPanning) return;
    if (!cancelled) {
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
    self.snapped = self.panWasSnapped && !self.panSnapRestored && !cancelled;
    [UIView animateWithDuration:0.18 animations:^{
        self.ball.transform = CGAffineTransformIdentity;
        self.ball.alpha = [self ballNormalAlpha];
    }];
    [self layoutBallAnimated:YES];
    [self scheduleFadeAndSnap];
}

#pragma mark 核心动作

- (void)returnToDesktop {
    [[LCNPGuestManager sharedManager] dismissLayout];
    if (self.classicMode) {
        [[LCNPGuestManager sharedManager] classicReturnHomeFromFloatingBall];
        return;
    }
    BOOL returned =
        [[LCNPGuestManager sharedManager] returnVisibleGuestToDesktop];
    if (!returned) {
        // 已在桌面/只有保活客体：收总览后直接露插件桌面。
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
    }
    // 有前台客体时，returnVisibleGuestToDesktop 只 minimize 保活，
    // 全部收起完成后由它强制露插件桌面；不再盲等 0.55 秒抢先露桌面，
    // 免得轮询把桌面藏掉只剩 LC 原生列表。
}

- (void)openSettings {
    [[LCNPGuestManager sharedManager] dismissLayout];
    if (self.classicMode) {
        // 先记待打开页再回宿主，桌面出现时切到设置页。
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setObject:@3 forKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"pendingTab"]];
        [defaults synchronize];
        [[LCNPGuestManager sharedManager] classicReturnHomeFromFloatingBall];
        return;
    }
    BOOL returned = [[LCNPGuestManager sharedManager]
        returnVisibleGuestToDesktopWithCompletion:^{
            [[LCNPDesktopManager sharedManager] showSettingsFromFloatingBall];
        }];
    if (!returned) {
        [[LCNPDesktopManager sharedManager] showSettingsFromFloatingBall];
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
            self.ball.alpha = [self ballNormalAlpha];
        } completion:^(BOOL finished) { finish(); }];
    } else {
        self.ball.alpha = [self ballNormalAlpha];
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

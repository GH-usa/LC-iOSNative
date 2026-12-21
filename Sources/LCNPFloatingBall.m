// LCNPFloatingBall.m
// LC原生插件（LC-iOSNative）v1
// zContainer 式悬浮按钮（照视频效果原创实现，不抄其代码）：
// - 52pt 深色玻璃圆，内 40/32/24 三层白色同心圆，按下缩到 0.9；
// - 单击展开/收起竖列（运行应用圆图标+小白点+深灰加号+深灰首页），
//   点图标切换应用、加号开切换卡、首页回插件桌面保活；
// - 双击开应用切换卡且竖列同屏；长按 0.5 秒关闭全部应用回桌面（中等震动）；
// - 拖动松手按速度投影吸附左/右/上/下四边；
// - 闲置 5 秒完全隐藏，摸屏幕任意处重新出现。
// 旧液态玻璃红点球及大小/不透明度/闲置淡化/贴边等设置已删除，只留开关。

#import "LCNPFloatingBall.h"
#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import "LCNPGuest.h"
#import "LCNPSettings.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static const CGFloat LCNPFloatingButtonDiameter = 52.0;
static const CGFloat LCNPFloatingButtonEdgeMargin = 8.0;
static const NSTimeInterval LCNPFloatingButtonIdleHideDelay = 5.0;
static const NSTimeInterval LCNPFloatingButtonLongPressDelay = 0.5;

typedef NS_ENUM(NSInteger, LCNPFloatingButtonEdge) {
    LCNPFloatingButtonEdgeLeft = 0,
    LCNPFloatingButtonEdgeRight = 1,
    LCNPFloatingButtonEdgeTop = 2,
    LCNPFloatingButtonEdgeBottom = 3,
};

#pragma mark - 触摸穿透窗口

/// 全屏悬浮窗口只在按钮/竖列处接触摸，其余穿透到客体，不挡应用操作。
@interface LCNPFloatingWindow : UIWindow
@property (nonatomic, weak) UIView *ballView;
@property (nonatomic, weak) UIView *dockView;
@end

@implementation LCNPFloatingWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) {
        return nil;
    }
    for (UIView *candidate in @[self.dockView ?: [NSNull null],
                                 self.ballView ?: [NSNull null]]) {
        if (![candidate isKindOfClass:[UIView class]]) continue;
        UIView *view = (UIView *)candidate;
        if (view.hidden || view.alpha <= 0.01 || view.superview == nil) continue;
        CGPoint local = [view convertPoint:point fromView:self];
        CGRect hitRect = CGRectInset(view.bounds, -6.0, -6.0);
        if (CGRectContainsPoint(hitRect, local)) {
            return [super hitTest:point withEvent:event] ?: view;
        }
    }
    return nil;
}
@end

#pragma mark - 按钮触摸视图（单一状态机入口）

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

/// 闲置隐藏后摸屏幕任意处唤回：悬浮窗口本身穿透、收不到别处触摸，
/// 在 UIApplication 事件入口旁听 touchesBegan（不拦截、不改事件），
/// 仅开关打开时唤回/重置闲置计时。
@interface UIApplication (LCNPFloatingButtonTouch)
- (void)lcnp_floatingButtonSendEvent:(UIEvent *)event;
@end

#pragma mark - 管理器

@interface LCNPFloatingBallManager ()
@property (nonatomic, strong) LCNPFloatingWindow *window;
@property (nonatomic, strong) UIViewController *rootViewController;
@property (nonatomic, strong) LCNPBallView *ball;
@property (nonatomic, assign) BOOL classicMode;
@property (nonatomic, assign) BOOL classicInstallRequested;
@property (nonatomic, assign) BOOL observingActive;
@property (nonatomic, assign) BOOL enabledCached;
@property (nonatomic, assign) BOOL idleHidden;
@property (nonatomic, assign) LCNPFloatingButtonEdge edge;
/// 沿吸附边的中心位置比例（左/右边为 y/高，上/下边为 x/宽）。
@property (nonatomic, assign) CGFloat edgeRatio;
@property (nonatomic, strong) NSTimer *idleTimer;
@property (nonatomic, strong) NSTimer *longPressTimer;
@property (nonatomic, assign) BOOL longPressTriggered;
@property (nonatomic, assign) BOOL panning;
@property (nonatomic, assign) CGPoint panStartPoint;
@property (nonatomic, assign) CGPoint panOriginalCenter;
@property (nonatomic, assign) CGPoint panVelocity;
@property (nonatomic, assign) CGPoint lastMovePoint;
@property (nonatomic, assign) NSTimeInterval lastMoveTime;
@property (nonatomic, weak) UITouch *activeTouch;
@property (nonatomic, assign) CGPoint touchStartPoint;
@property (nonatomic, assign) BOOL touchMovedBeyondThreshold;
@property (nonatomic, assign) NSTimeInterval touchStartTime;
@property (nonatomic, strong) UIView *dockView;
@property (nonatomic, assign) BOOL dockExpanded;
@property (nonatomic, strong) NSArray<LCNPAppModel *> *dockApps;
@property (nonatomic, copy) NSString *dockSignature;
@property (nonatomic, strong) NSTimer *pendingSingleTapTimer;
@property (nonatomic, assign) NSTimeInterval lastDoubleTapTime;
- (void)ballTouchesBegan:(NSSet<UITouch *> *)touches;
- (void)ballTouchesMoved:(NSSet<UITouch *> *)touches;
- (void)ballTouchesEnded:(NSSet<UITouch *> *)touches;
- (void)ballTouchesCancelled:(NSSet<UITouch *> *)touches;
- (void)performSingleTap;
- (void)performDoubleTap;
- (void)handleTap;
- (void)expandDock;
- (void)collapseDockAnimated:(BOOL)animated;
- (void)rebuildDockIfNeeded;
- (void)returnToDesktop;
- (void)noteScreenTouchBegan;
- (void)scheduleIdleHide;
- (void)wakeFromIdleHidden;
- (BOOL)ensureWindow;
- (void)installScreenTouchHook;
- (void)layoutBallAnimated:(BOOL)animated;
- (void)hideForIdle;
- (void)performLongPress;
@end

@implementation LCNPFloatingBallManager

+ (instancetype)sharedManager {
    static LCNPFloatingBallManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[LCNPFloatingBallManager alloc] init];
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        id edge = [defaults objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"floatingButton.edge"]];
        id ratio = [defaults objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"floatingButton.ratio"]];
        if ([edge isKindOfClass:[NSNumber class]]) {
            NSInteger value = [(NSNumber *)edge integerValue];
            manager.edge = (value >= LCNPFloatingButtonEdgeLeft &&
                            value <= LCNPFloatingButtonEdgeBottom)
                ? (LCNPFloatingButtonEdge)value
                : LCNPFloatingButtonEdgeRight;
            manager.edgeRatio = [ratio isKindOfClass:[NSNumber class]]
                ? LCNPClamp([ratio doubleValue], 0.08, 0.92) : 0.62;
        } else {
            // 旧球位置迁移：onLeft/centerY 换成新四边位置，旧键保存时清掉。
            BOOL onLeft = [defaults boolForKey:
                [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.onLeft"]];
            id oldRatio = [defaults objectForKey:
                [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.centerY"]];
            manager.edge = onLeft ? LCNPFloatingButtonEdgeLeft
                                  : LCNPFloatingButtonEdgeRight;
            manager.edgeRatio = [oldRatio isKindOfClass:[NSNumber class]]
                ? LCNPClamp([oldRatio doubleValue], 0.08, 0.92) : 0.62;
        }
    });
    return manager;
}

#pragma mark 安装与显隐

- (void)syncHostGuestVisible:(BOOL)guestVisible {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            (void)guestVisible;
            [self refreshVisibility];
        } @catch (NSException *exception) {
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
            if ([LCNPSettings floatingBallEnabled]) {
                // 刚打开开关就露出来，不停留在闲置隐藏态。
                self.idleHidden = NO;
            }
            [self refreshVisibility];
        } @catch (NSException *exception) {
        }
    });
}

- (BOOL)shouldShow {
    return [LCNPSettings floatingBallEnabled];
}

- (void)refreshVisibility {
    self.enabledCached = [self shouldShow];
    if (!self.enabledCached) {
        [self.idleTimer invalidate];
        [self.longPressTimer invalidate];
        [self.pendingSingleTapTimer invalidate];
        self.pendingSingleTapTimer = nil;
        [self collapseDockAnimated:NO];
        self.idleHidden = NO;
        self.window.hidden = YES;
        return;
    }
    if (![self ensureWindow]) {
        return;
    }
    [self installScreenTouchHook];
    if (self.idleHidden) {
        // 客体轮询不能把闲置隐藏的按钮顶回来，只有摸屏才唤回。
        self.window.hidden = YES;
        return;
    }
    self.window.hidden = NO;
    self.ball.hidden = NO;
    if (self.activeTouch != nil) return;
    if (self.dockExpanded) [self rebuildDockIfNeeded];
    [self layoutBallAnimated:NO];
    if (!self.idleTimer.isValid) {
        [self scheduleIdleHide];
    }
}

- (BOOL)ensureWindow {
    if (self.window != nil) {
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

#pragma mark 闲置隐藏与摸屏唤回

- (void)installScreenTouchHook {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method original = class_getInstanceMethod(
            [UIApplication class], @selector(sendEvent:));
        Method hooked = class_getInstanceMethod(
            [UIApplication class], @selector(lcnp_floatingButtonSendEvent:));
        if (original != NULL && hooked != NULL) {
            method_exchangeImplementations(original, hooked);
        }
    });
}

- (void)noteScreenTouchBegan {
    if (!self.enabledCached) return;
    if (self.idleHidden) {
        [self wakeFromIdleHidden];
    } else {
        // 摸屏即重新计闲置 5 秒。
        [self scheduleIdleHide];
    }
}

- (void)scheduleIdleHide {
    [self.idleTimer invalidate];
    self.idleTimer = nil;
    if (!self.enabledCached || self.window == nil || self.idleHidden) return;
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer
        timerWithTimeInterval:LCNPFloatingButtonIdleHideDelay
                      repeats:NO
                        block:^(NSTimer *firedTimer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || !strongSelf.enabledCached ||
            strongSelf.window.hidden) return;
        if (strongSelf.activeTouch != nil || strongSelf.panning) {
            [strongSelf scheduleIdleHide];
            return;
        }
        [strongSelf hideForIdle];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.idleTimer = timer;
}

- (void)hideForIdle {
    self.idleHidden = YES;
    [self.pendingSingleTapTimer invalidate];
    self.pendingSingleTapTimer = nil;
    UIView *dock = self.dockView;
    self.dockExpanded = NO;
    self.dockView = nil;
    self.window.dockView = nil;
    self.dockSignature = nil;
    void (^finish)(void) = ^{
        [dock removeFromSuperview];
        if (self.idleHidden) self.window.hidden = YES;
    };
    if (UIAccessibilityIsReduceMotionEnabled()) {
        self.ball.alpha = 0.0;
        dock.alpha = 0.0;
        finish();
        return;
    }
    [UIView animateWithDuration:0.25 animations:^{
        self.ball.alpha = 0.0;
        dock.alpha = 0.0;
    } completion:^(BOOL finished) {
        finish();
    }];
}

- (void)wakeFromIdleHidden {
    if (!self.enabledCached) return;
    self.idleHidden = NO;
    if (![self ensureWindow]) return;
    self.window.hidden = NO;
    self.ball.hidden = NO;
    [self layoutBallAnimated:NO];
    if (UIAccessibilityIsReduceMotionEnabled()) {
        self.ball.alpha = 1.0;
    } else {
        self.ball.alpha = 0.0;
        [UIView animateWithDuration:0.20 animations:^{
            self.ball.alpha = 1.0;
        }];
    }
    [self scheduleIdleHide];
}

#pragma mark 按钮本体（52pt 深色玻璃三层同心圆）

- (void)buildBall {
    CGFloat diameter = LCNPFloatingButtonDiameter;
    LCNPBallView *ball = [[LCNPBallView alloc]
        initWithFrame:CGRectMake(0, 0, diameter, diameter)];
    ball.isAccessibilityElement = YES;
    ball.accessibilityTraits = UIAccessibilityTraitButton;
    ball.accessibilityLabel = @"悬浮按钮";
    ball.accessibilityHint =
        @"单击展开竖列，双击应用切换卡，长按关闭全部应用，拖动移动";
    ball.layer.shadowColor = [UIColor blackColor].CGColor;
    ball.layer.shadowOpacity = 0.30;
    ball.layer.shadowRadius = 10.0;
    ball.layer.shadowOffset = CGSizeMake(0, 3);
    ball.layer.shadowPath = [UIBezierPath
        bezierPathWithOvalInRect:ball.bounds].CGPath;

    // 深色玻璃底：深色超薄材质模糊 + 深色压暗 + 细亮边。
    UIVisualEffectView *glass = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect
            effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    glass.frame = ball.bounds;
    glass.userInteractionEnabled = NO;
    glass.layer.cornerRadius = diameter / 2.0;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.clipsToBounds = YES;
    glass.layer.borderWidth = 0.5;
    glass.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    [ball addSubview:glass];

    UIView *tint = [[UIView alloc] initWithFrame:glass.bounds];
    tint.backgroundColor =
        [UIColor colorWithRed:0.05 green:0.06 blue:0.08 alpha:0.42];
    tint.userInteractionEnabled = NO;
    [glass.contentView addSubview:tint];

    // 40/32/24 三层白色同心圆，自外向内渐实。
    NSArray<NSNumber *> *circleDiameters = @[@40.0, @32.0, @24.0];
    NSArray<NSNumber *> *circleAlphas = @[@0.20, @0.36, @0.95];
    for (NSUInteger index = 0; index < circleDiameters.count; index++) {
        CGFloat circleDiameter = circleDiameters[index].doubleValue;
        CGFloat inset = (diameter - circleDiameter) / 2.0;
        CAShapeLayer *circle = [CAShapeLayer layer];
        circle.frame = ball.bounds;
        circle.path = [UIBezierPath bezierPathWithOvalInRect:
            CGRectInset(ball.bounds, inset, inset)].CGPath;
        circle.fillColor = [UIColor colorWithWhite:1.0
            alpha:circleAlphas[index].doubleValue].CGColor;
        [glass.contentView.layer addSublayer:circle];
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
}

- (CGPoint)restCenterForEdge:(LCNPFloatingButtonEdge)edge
                       ratio:(CGFloat)ratio {
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat half = LCNPFloatingButtonDiameter / 2.0;
    CGFloat margin = LCNPFloatingButtonEdgeMargin;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat minX = safe.left + margin + half;
    CGFloat maxX = MAX(minX, width - safe.right - margin - half);
    CGFloat minY = safe.top + margin + half;
    CGFloat maxY = MAX(minY, height - safe.bottom - margin - half);
    switch (edge) {
        case LCNPFloatingButtonEdgeLeft:
            return CGPointMake(minX, LCNPClamp(height * ratio, minY, maxY));
        case LCNPFloatingButtonEdgeTop:
            return CGPointMake(LCNPClamp(width * ratio, minX, maxX), minY);
        case LCNPFloatingButtonEdgeBottom:
            return CGPointMake(LCNPClamp(width * ratio, minX, maxX), maxY);
        case LCNPFloatingButtonEdgeRight:
        default:
            return CGPointMake(maxX, LCNPClamp(height * ratio, minY, maxY));
    }
}

- (CGRect)ballRestFrame {
    CGPoint center = [self restCenterForEdge:self.edge ratio:self.edgeRatio];
    CGFloat diameter = LCNPFloatingButtonDiameter;
    return CGRectMake(center.x - diameter / 2.0,
                      center.y - diameter / 2.0, diameter, diameter);
}

- (void)layoutBallAnimated:(BOOL)animated {
    if (self.ball == nil || self.window == nil || self.panning) return;
    CGRect frame = [self ballRestFrame];
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.42 delay:0
             usingSpringWithDamping:0.82 initialSpringVelocity:0.25
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.ball.frame = frame;
            self.ball.transform = CGAffineTransformIdentity;
        } completion:nil];
    } else {
        self.ball.frame = frame;
        if (self.activeTouch == nil) {
            self.ball.transform = CGAffineTransformIdentity;
        }
    }
}

- (void)saveBallPosition {
    NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
    [defaults setObject:@(self.edge) forKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingButton.edge"]];
    [defaults setObject:@(self.edgeRatio) forKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingButton.ratio"]];
    // 旧球位置键一并清掉，不留旧功能残留。
    [defaults removeObjectForKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.onLeft"]];
    [defaults removeObjectForKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.centerY"]];
    [defaults synchronize];
}

#pragma mark 手势状态机（单击/双击/长按/拖动）

static const CGFloat LCNPBallDragThreshold = 10.0;
static const NSTimeInterval LCNPBallMaximumTapDuration = 0.55;
static const NSTimeInterval LCNPBallDoubleTapWindow = 0.32;

- (void)setBallPressed:(BOOL)pressed {
    CGAffineTransform transform = pressed
        ? CGAffineTransformMakeScale(0.9, 0.9)
        : CGAffineTransformIdentity;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        self.ball.transform = transform;
        return;
    }
    [UIView animateWithDuration:0.14 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.ball.transform = transform;
    } completion:nil];
}

- (void)ballTouchesBegan:(NSSet<UITouch *> *)touches {
    if (self.activeTouch != nil || touches.count == 0) return;
    UITouch *touch = touches.anyObject;
    self.activeTouch = touch;
    self.touchStartPoint = [touch locationInView:self.rootViewController.view];
    self.touchStartTime = [NSDate timeIntervalSinceReferenceDate];
    self.touchMovedBeyondThreshold = NO;
    self.longPressTriggered = NO;
    self.panVelocity = CGPointZero;
    self.lastMovePoint = self.touchStartPoint;
    self.lastMoveTime = self.touchStartTime;
    [self.idleTimer invalidate];
    self.idleTimer = nil;
    [self setBallPressed:YES];

    [self.longPressTimer invalidate];
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer
        timerWithTimeInterval:LCNPFloatingButtonLongPressDelay
                      repeats:NO
                        block:^(NSTimer *firedTimer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.activeTouch == nil ||
            strongSelf.panning ||
            strongSelf.touchMovedBeyondThreshold) return;
        [strongSelf performLongPress];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.longPressTimer = timer;
}

- (void)ballTouchesMoved:(NSSet<UITouch *> *)touches {
    UITouch *touch = self.activeTouch;
    if (touch == nil || ![touches containsObject:touch]) return;
    if (self.longPressTriggered) return;
    CGPoint point = [touch locationInView:self.rootViewController.view];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval delta = now - self.lastMoveTime;
    if (delta > 0.001) {
        CGPoint instant = CGPointMake(
            (point.x - self.lastMovePoint.x) / delta,
            (point.y - self.lastMovePoint.y) / delta);
        // 指数平滑，松手投影不被最后一帧抖动带偏。
        self.panVelocity = CGPointMake(
            self.panVelocity.x * 0.65 + instant.x * 0.35,
            self.panVelocity.y * 0.65 + instant.y * 0.35);
    }
    self.lastMovePoint = point;
    self.lastMoveTime = now;
    if (!self.panning) {
        CGFloat distance = hypot(point.x - self.touchStartPoint.x,
                                 point.y - self.touchStartPoint.y);
        if (distance <= LCNPBallDragThreshold) return;
        self.touchMovedBeyondThreshold = YES;
        [self beginPanAtPoint:self.touchStartPoint];
    }
    [self movePanToPoint:point];
}

- (void)ballTouchesEnded:(NSSet<UITouch *> *)touches {
    UITouch *touch = self.activeTouch;
    if (touch == nil || ![touches containsObject:touch]) return;
    CGPoint point = [touch locationInView:self.rootViewController.view];
    self.activeTouch = nil;
    [self.longPressTimer invalidate];
    self.longPressTimer = nil;
    if (self.longPressTriggered) {
        self.longPressTriggered = NO;
        [self setBallPressed:NO];
        [self scheduleIdleHide];
        return;
    }
    if (self.panning) {
        [self movePanToPoint:point];
        [self endPanCancelled:NO];
        return;
    }
    [self setBallPressed:NO];
    CGFloat distance = hypot(point.x - self.touchStartPoint.x,
                             point.y - self.touchStartPoint.y);
    NSTimeInterval duration =
        [NSDate timeIntervalSinceReferenceDate] - self.touchStartTime;
    if (self.touchMovedBeyondThreshold ||
        distance > LCNPBallDragThreshold ||
        duration > LCNPBallMaximumTapDuration) {
        [self scheduleIdleHide];
        return;
    }
    [self handleTap];
}

- (void)ballTouchesCancelled:(NSSet<UITouch *> *)touches {
    if (self.activeTouch == nil ||
        ![touches containsObject:self.activeTouch]) return;
    self.activeTouch = nil;
    [self.longPressTimer invalidate];
    self.longPressTimer = nil;
    self.longPressTriggered = NO;
    if (self.panning) {
        self.panVelocity = CGPointZero;
        [self endPanCancelled:YES];
    } else {
        [self setBallPressed:NO];
        [self scheduleIdleHide];
    }
}

- (void)ballActionFeedback {
    [[[UIImpactFeedbackGenerator alloc]
        initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)performSingleTap {
    [self ballActionFeedback];
    if (self.dockExpanded) {
        [self collapseDockAnimated:YES];
    } else {
        [self expandDock];
    }
    [self scheduleIdleHide];
}

- (void)handleTap {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // 双击后的第三下（三击）忽略，不误触单击或再次双击。
    if (now - self.lastDoubleTapTime < LCNPBallDoubleTapWindow) {
        [self scheduleIdleHide];
        return;
    }
    if (self.pendingSingleTapTimer != nil) {
        [self.pendingSingleTapTimer invalidate];
        self.pendingSingleTapTimer = nil;
        self.lastDoubleTapTime = now;
        [self performDoubleTap];
        return;
    }
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer
        timerWithTimeInterval:LCNPBallDoubleTapWindow
                      repeats:NO
                        block:^(NSTimer *firedTimer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        strongSelf.pendingSingleTapTimer = nil;
        [strongSelf performSingleTap];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.pendingSingleTapTimer = timer;
}

- (void)performDoubleTap {
    [self ballActionFeedback];
    // 双击开切换卡，竖列同时展开留在卡片右侧（照 zContainer 视频）。
    [self expandDock];
    if (self.classicMode ||
        ![[LCNPGuestManager sharedManager] presentAppSwitcher]) {
        // 没有运行应用时只留竖列，不回桌面抢用户当前画面。
    }
    [self scheduleIdleHide];
}

- (void)performLongPress {
    self.longPressTriggered = YES;
    [self.pendingSingleTapTimer invalidate];
    self.pendingSingleTapTimer = nil;
    [self collapseDockAnimated:YES];
    [[[UIImpactFeedbackGenerator alloc]
        initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    if (self.classicMode) {
        // 经典客体进程只能回宿主首页，关全部由宿主侧长按完成。
        [self returnToDesktop];
        return;
    }
    if (![[LCNPGuestManager sharedManager] closeAllGuestsAndReturnDesktop]) {
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
    }
}

- (void)beginPanAtPoint:(CGPoint)point {
    [self collapseDockAnimated:YES];
    [self.pendingSingleTapTimer invalidate];
    self.pendingSingleTapTimer = nil;
    [self.longPressTimer invalidate];
    self.longPressTimer = nil;
    self.panning = YES;
    self.panStartPoint = point;
    self.panOriginalCenter = self.ball.center;
    [self.idleTimer invalidate];
    self.idleTimer = nil;
}

- (void)movePanToPoint:(CGPoint)point {
    if (!self.panning) return;
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat half = LCNPFloatingButtonDiameter / 2.0;
    CGFloat minX = safe.left + half + 2.0;
    CGFloat maxX = MAX(minX,
        CGRectGetWidth(bounds) - safe.right - half - 2.0);
    CGFloat minY = safe.top + half + 2.0;
    CGFloat maxY = MAX(minY,
        CGRectGetHeight(bounds) - safe.bottom - half - 2.0);
    self.ball.center = CGPointMake(
        LCNPClamp(self.panOriginalCenter.x + point.x - self.panStartPoint.x,
                  minX, maxX),
        LCNPClamp(self.panOriginalCenter.y + point.y - self.panStartPoint.y,
                  minY, maxY));
}

- (void)endPanCancelled:(BOOL)cancelled {
    BOOL wasPanning = self.panning;
    self.panning = NO;
    if (!wasPanning) return;
    if (!cancelled) {
        // 速度投影：落点加速度外推后，吸到离投影点最近的一边，
        // 沿边位置同样取投影坐标（甩向哪边就贴哪边）。
        CGPoint center = self.ball.center;
        CGPoint projected = CGPointMake(
            center.x + self.panVelocity.x * 0.22,
            center.y + self.panVelocity.y * 0.22);
        CGRect bounds = self.window.bounds;
        CGFloat width = CGRectGetWidth(bounds);
        CGFloat height = CGRectGetHeight(bounds);
        CGFloat distances[4] = {
            projected.x,
            width - projected.x,
            projected.y,
            height - projected.y,
        };
        LCNPFloatingButtonEdge nearest = LCNPFloatingButtonEdgeRight;
        CGFloat nearestDistance = CGFLOAT_MAX;
        for (NSInteger index = 0; index < 4; index++) {
            if (distances[index] < nearestDistance) {
                nearestDistance = distances[index];
                nearest = (LCNPFloatingButtonEdge)index;
            }
        }
        self.edge = nearest;
        if (nearest == LCNPFloatingButtonEdgeLeft ||
            nearest == LCNPFloatingButtonEdgeRight) {
            self.edgeRatio = height > 0
                ? LCNPClamp(projected.y / height, 0.08, 0.92) : 0.62;
        } else {
            self.edgeRatio = width > 0
                ? LCNPClamp(projected.x / width, 0.08, 0.92) : 0.5;
        }
        [self saveBallPosition];
    }
    [self layoutBallAnimated:YES];
    [self scheduleIdleHide];
}

#pragma mark 竖列（zContainer 式）

// 竖列：运行中应用圆图标自上而下、小白圆点分隔、深灰加号、深灰首页，
// 贴按钮所在一侧（按钮在右半屏时为右侧竖列）。点图标进应用，
// 加号开切换卡，首页回插件桌面。
static const CGFloat LCNPdockItemDiameter = 58.0;
static const CGFloat LCNPdockItemSpacing = 14.0;

- (BOOL)dockOnLeft {
    return self.ball != nil &&
        self.ball.center.x < CGRectGetWidth(self.window.bounds) / 2.0;
}

- (NSArray<LCNPAppModel *> *)currentDockApps {
    if (self.classicMode) return @[];
    NSArray<LCNPAppModel *> *apps =
        [[LCNPGuestManager sharedManager] floatingDockRunningApps];
    CGFloat height = CGRectGetHeight(self.window.bounds);
    CGFloat available = MAX(0.0, height - 120.0);
    NSInteger maxItems = (NSInteger)floor(
        (available + LCNPdockItemSpacing) /
        (LCNPdockItemDiameter + LCNPdockItemSpacing));
    NSInteger maxApps = MAX(0, maxItems - 2); // 加号 + 首页
    if ((NSInteger)apps.count > maxApps) {
        apps = [apps subarrayWithRange:NSMakeRange(0, (NSUInteger)maxApps)];
    }
    return apps;
}

- (NSString *)signatureForDockApps:(NSArray<LCNPAppModel *> *)apps {
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (LCNPAppModel *app in apps) {
        [keys addObject:app.folderName ?: app.bundleId ?: @""];
    }
    return [keys componentsJoinedByString:@"|"];
}

- (UIButton *)dockCircleButtonWithSymbol:(NSString *)symbol
                                   label:(NSString *)label
                                  action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.accessibilityLabel = label;
    button.layer.shadowColor = [UIColor blackColor].CGColor;
    button.layer.shadowOpacity = 0.28;
    button.layer.shadowRadius = 10.0;
    button.layer.shadowOffset = CGSizeMake(0, 4);
    UIVisualEffectView *glass =
        LCNPCreateLiquidGlassView(LCNPdockItemDiameter / 2.0);
    glass.frame = CGRectMake(0, 0, LCNPdockItemDiameter,
                             LCNPdockItemDiameter);
    glass.userInteractionEnabled = NO;
    // 视频里加号/首页是深灰玻璃圆、白符号。
    UIView *tint = [[UIView alloc] initWithFrame:glass.bounds];
    tint.backgroundColor =
        [UIColor colorWithRed:0.10 green:0.11 blue:0.14 alpha:0.55];
    tint.userInteractionEnabled = NO;
    [glass.contentView addSubview:tint];
    [button addSubview:glass];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration
        configurationWithPointSize:24.0 weight:UIImageSymbolWeightSemibold];
    UIImageView *symbolView = [[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:symbol withConfiguration:config]];
    symbolView.tintColor = [UIColor whiteColor];
    symbolView.contentMode = UIViewContentModeCenter;
    symbolView.frame = glass.bounds;
    symbolView.userInteractionEnabled = NO;
    [button addSubview:symbolView];
    [button addTarget:self action:action
     forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)rebuildDock {
    [self.dockView removeFromSuperview];
    self.dockView = nil;
    self.window.dockView = nil;
    if (self.window == nil || self.rootViewController == nil) return;
    NSArray<LCNPAppModel *> *apps = [self currentDockApps];
    self.dockApps = apps;
    self.dockSignature = [self signatureForDockApps:apps];
    NSUInteger itemCount = apps.count + 2;
    CGFloat totalHeight = itemCount * LCNPdockItemDiameter +
        (itemCount - 1) * LCNPdockItemSpacing;
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat x = [self dockOnLeft] ? 10.0
        : CGRectGetWidth(bounds) - LCNPdockItemDiameter - 10.0;
    CGFloat centerY = self.ball != nil ? self.ball.center.y
                                       : CGRectGetHeight(bounds) * 0.62;
    CGFloat top = MAX(safe.top + 8.0, 24.0);
    CGFloat bottom = CGRectGetHeight(bounds) - MAX(safe.bottom + 8.0, 24.0);
    CGFloat y = LCNPClamp(centerY - totalHeight / 2.0, top,
                          MAX(top, bottom - totalHeight));
    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(
        x, y, LCNPdockItemDiameter, totalHeight)];
    dock.backgroundColor = [UIColor clearColor];
    CGFloat itemY = 0.0;
    for (NSUInteger index = 0; index < itemCount; index++) {
        UIButton *button = nil;
        if (index < apps.count) {
            LCNPAppModel *app = apps[index];
            button = [UIButton buttonWithType:UIButtonTypeCustom];
            button.tag = (NSInteger)index;
            button.accessibilityLabel = app.displayName ?: @"应用";
            button.layer.shadowColor = [UIColor blackColor].CGColor;
            button.layer.shadowOpacity = 0.28;
            button.layer.shadowRadius = 10.0;
            button.layer.shadowOffset = CGSizeMake(0, 4);
            UIImage *icon = [app cachedIconImage] ?: [app iconImage]
                ?: [app placeholderIconImage];
            UIImageView *iconView =
                [[UIImageView alloc] initWithImage:icon];
            iconView.frame = CGRectMake(0, 0, LCNPdockItemDiameter,
                                        LCNPdockItemDiameter);
            iconView.contentMode = UIViewContentModeScaleAspectFill;
            iconView.layer.cornerRadius = LCNPdockItemDiameter / 2.0;
            iconView.layer.cornerCurve = kCACornerCurveContinuous;
            iconView.layer.borderWidth = 1.0;
            iconView.layer.borderColor =
                [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
            iconView.clipsToBounds = YES;
            iconView.userInteractionEnabled = NO;
            [button addSubview:iconView];
            [button addTarget:self action:@selector(handleDockAppTap:)
             forControlEvents:UIControlEventTouchUpInside];
        } else if (index == apps.count) {
            button = [self dockCircleButtonWithSymbol:@"plus"
                                                label:@"应用切换卡"
                                               action:@selector(handleDockPlusTap)];
        } else {
            button = [self dockCircleButtonWithSymbol:@"house.fill"
                                                label:@"回桌面"
                                               action:@selector(handleDockHomeTap)];
        }
        button.frame = CGRectMake(0, itemY, LCNPdockItemDiameter,
                                  LCNPdockItemDiameter);
        [dock addSubview:button];
        if (index + 1 < itemCount) {
            UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(
                LCNPdockItemDiameter / 2.0 - 2.0,
                itemY + LCNPdockItemDiameter +
                    LCNPdockItemSpacing / 2.0 - 2.0, 4.0, 4.0)];
            dot.backgroundColor =
                [UIColor colorWithWhite:1.0 alpha:0.75];
            dot.layer.cornerRadius = 2.0;
            dot.userInteractionEnabled = NO;
            [dock addSubview:dot];
        }
        itemY += LCNPdockItemDiameter + LCNPdockItemSpacing;
    }
    [self.rootViewController.view addSubview:dock];
    self.dockView = dock;
    self.window.dockView = dock;
    // 竖列在按钮之下，按钮始终可见可按收起。
    [self.rootViewController.view bringSubviewToFront:self.ball];
}

- (void)rebuildDockIfNeeded {
    if (!self.dockExpanded) return;
    NSArray<LCNPAppModel *> *apps = [self currentDockApps];
    if (![[self signatureForDockApps:apps]
            isEqualToString:self.dockSignature ?: @""]) {
        [self rebuildDock];
    }
}

- (void)expandDock {
    if (![self ensureWindow]) return;
    self.dockExpanded = YES;
    [self rebuildDock];
    if (self.dockView == nil) return;
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    CGFloat shift = [self dockOnLeft] ? -18.0 : 18.0;
    NSUInteger order = 0;
    for (UIView *subview in self.dockView.subviews) {
        if (![subview isKindOfClass:[UIButton class]]) continue;
        subview.alpha = 0.0;
        subview.transform = CGAffineTransformConcat(
            CGAffineTransformMakeScale(0.6, 0.6),
            CGAffineTransformMakeTranslation(shift, 0));
        [UIView animateWithDuration:0.34
                              delay:order * 0.045
             usingSpringWithDamping:0.72
              initialSpringVelocity:0.4
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            subview.alpha = 1.0;
            subview.transform = CGAffineTransformIdentity;
        } completion:nil];
        order++;
    }
}

- (void)collapseDockAnimated:(BOOL)animated {
    if (!self.dockExpanded && self.dockView == nil) return;
    self.dockExpanded = NO;
    UIView *dock = self.dockView;
    self.dockView = nil;
    self.window.dockView = nil;
    self.dockSignature = nil;
    if (dock == nil) return;
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.20 animations:^{
            dock.alpha = 0.0;
            dock.transform = CGAffineTransformMakeScale(0.92, 0.92);
        } completion:^(BOOL finished) {
            [dock removeFromSuperview];
        }];
    } else {
        [dock removeFromSuperview];
    }
}

- (void)handleDockAppTap:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.dockApps.count) {
        return;
    }
    LCNPAppModel *app = self.dockApps[sender.tag];
    [self ballActionFeedback];
    [self collapseDockAnimated:YES];
    [[LCNPGuestManager sharedManager] activateFloatingDockApp:app];
    [self scheduleIdleHide];
}

- (void)handleDockPlusTap {
    [self ballActionFeedback];
    // 加号开应用切换卡，竖列留在卡片右侧；没有运行应用回桌面选应用。
    if (self.classicMode ||
        ![[LCNPGuestManager sharedManager] presentAppSwitcher]) {
        [self collapseDockAnimated:YES];
        [self returnToDesktop];
    }
    [self scheduleIdleHide];
}

- (void)handleDockHomeTap {
    [self ballActionFeedback];
    [self collapseDockAnimated:YES];
    [self returnToDesktop];
    [self scheduleIdleHide];
}

#pragma mark 核心动作

- (void)returnToDesktop {
    [[LCNPGuestManager sharedManager] dismissAppSwitcher];
    if (self.classicMode) {
        [[LCNPGuestManager sharedManager] classicReturnHomeFromFloatingBall];
        return;
    }
    BOOL returned =
        [[LCNPGuestManager sharedManager] returnVisibleGuestToDesktop];
    if (!returned) {
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
    }
}

@end

#pragma mark - 摸屏任意处唤回（事件旁听）

@implementation UIApplication (LCNPFloatingButtonTouch)

- (void)lcnp_floatingButtonSendEvent:(UIEvent *)event {
    @try {
        if (event.type == UIEventTypeTouches) {
            for (UITouch *touch in event.allTouches) {
                if (touch.phase == UITouchPhaseBegan) {
                    [[LCNPFloatingBallManager sharedManager]
                        noteScreenTouchBegan];
                    break;
                }
            }
        }
    } @catch (NSException *exception) {
    }
    // 方法已与 sendEvent: 交换，这里调的是原实现。
    [self lcnp_floatingButtonSendEvent:event];
}

@end

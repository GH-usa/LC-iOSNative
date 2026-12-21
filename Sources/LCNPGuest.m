// LCNPGuest.m
// LC原生插件（LC-iOSNative）v1
// 关闭/回桌面：多任务客体底部上滑手势 + home 指示条、经典客体 home 条。
// 私有类与方法全部运行时防御调用，失败降级，绝不崩宿主/客体。

#import "LCNPGuest.h"
#import "LCNPDesktop.h"
#import "LCNPSettings.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

static const void *LCNPGuestStateKey = &LCNPGuestStateKey;

// 上滑触发带：距屏幕/客体底边 12~56pt。最底边 12pt 是 iOS 系统 home 手势区，
// 不接管、留给系统（从最底边快速上滑仍是系统手势，会把 LC 滑走）；
// 从 home 条上方一点（带区内）开始上滑才回插件桌面。
static const CGFloat LCNPHomeGestureBandMinDistance = 0.0;
static const CGFloat LCNPHomeGestureBandMaxDistance = 72.0;

#pragma mark - 客体状态

@interface LCNPGuestState : NSObject
@property (nonatomic, weak) UIView *guestView;
@property (nonatomic, weak) UIViewController *guestViewController;
@property (nonatomic, strong) UIView *homeIndicator;
@property (nonatomic, strong) UIPanGestureRecognizer *panGesture;
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *dataUUID;
@property (nonatomic, assign) BOOL panning;
@property (nonatomic, assign) BOOL hiddenFallback;
@property (nonatomic, assign) CGAffineTransform originalTransform;
@property (nonatomic, assign) CGFloat originalCornerRadius;
@property (nonatomic, assign) BOOL originalClipsToBounds;
@property (nonatomic, assign) CGFloat originalAlpha;
@end

@implementation LCNPGuestState
@end

#pragma mark - 经典客体 home 条窗口（触摸穿透）

/// 全宽底部 home 条窗口：只有横向中央约 200pt（home 指示条附近）接触摸，
/// 其余区域 hitTest 返回 nil，触摸穿透到客体，不挡客体底部按钮点击。
/// 中央区域仍返回根视图，上滑手势照常收到。
@interface LCNPClassicHomeWindow : UIWindow
@end

@implementation LCNPClassicHomeWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) {
        return nil;
    }
    CGFloat width = CGRectGetWidth(self.bounds);
    CGFloat centerHalfWidth = MIN(100.0, width / 2.0);
    CGFloat centerX = width / 2.0;
    // 窗口高 56pt 贴底边：距底边 12~56pt 的带区才接触摸，
    // 最底边 12pt 穿透给系统 home 手势，不抢。
    CGFloat distanceFromBottom = CGRectGetHeight(self.bounds) - point.y;
    if (point.x < centerX - centerHalfWidth ||
        point.x > centerX + centerHalfWidth ||
        distanceFromBottom < LCNPHomeGestureBandMinDistance ||
        distanceFromBottom > LCNPHomeGestureBandMaxDistance) {
        return nil;
    }
    return [super hitTest:point withEvent:event];
}

@end

#pragma mark - 经典客体 home 条视图控制器

@interface LCNPClassicHomeViewController : UIViewController
    <UIGestureRecognizerDelegate>
@property (nonatomic, copy) void (^onSwipeUp)(void);
@property (nonatomic, strong) UIView *homeIndicator;
@end

@implementation LCNPClassicHomeViewController

// 延后 iOS 系统底部手势：第一次上滑先给插件回桌面，第二次才回 iOS 桌面。
// 注意本窗口不是 key window（不抢客体键盘），系统是否查询到取决于客体根 VC，
// 故触发带避开最底边仍是主要防线，这里是能生效则生效的加固。
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return [LCNPSettings closeGestureEnabled] ? UIRectEdgeBottom : UIRectEdgeNone;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    self.homeIndicator = [[UIView alloc] initWithFrame:CGRectZero];
    self.homeIndicator.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.92];
    self.homeIndicator.layer.cornerRadius = 2.5;
    self.homeIndicator.layer.shadowColor = [UIColor blackColor].CGColor;
    self.homeIndicator.layer.shadowOpacity = 0.35;
    self.homeIndicator.layer.shadowRadius = 3.0;
    self.homeIndicator.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    self.homeIndicator.layer.borderWidth = 0.5;
    self.homeIndicator.layer.borderColor =
        [UIColor colorWithWhite:0.0 alpha:0.45].CGColor;
    self.homeIndicator.layer.zPosition = 9999.0;
    self.homeIndicator.userInteractionEnabled = NO;
    [self.view addSubview:self.homeIndicator];

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handlePan:)];
    pan.delegate = self;
    pan.cancelsTouchesInView = NO;
    pan.delaysTouchesBegan = NO;
    [self.view addGestureRecognizer:pan];
    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleDoubleTap)];
    doubleTap.numberOfTapsRequired = 2;
    [self.view addGestureRecognizer:doubleTap];
}
- (void)handleDoubleTap {
    if (self.onSwipeUp != nil) self.onSwipeUp();
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // 旋转时把 home 条窗口重新贴到底部。
    UIWindow *window = self.view.window;
    UIWindowScene *scene = window.windowScene;
    if (scene != nil) {
        CGRect screenBounds = scene.coordinateSpace.bounds;
        // 触摸窗口高 56pt 覆盖触发带；home 条视觉位置仍在距底边 13pt 处不变。
        CGRect desired = CGRectMake(0.0,
                                    CGRectGetHeight(screenBounds) -
                                        LCNPHomeGestureBandMaxDistance,
                                    CGRectGetWidth(screenBounds),
                                    LCNPHomeGestureBandMaxDistance);
        if (!CGRectEqualToRect(window.frame, desired)) {
            window.frame = desired;
        }
    }
    CGFloat width = 134.0;
    self.homeIndicator.frame = CGRectMake(
        (CGRectGetWidth(self.view.bounds) - width) / 2.0,
        CGRectGetHeight(self.view.bounds) - 13.0, width, 5.0);
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint translation =
            [(UIPanGestureRecognizer *)gestureRecognizer translationInView:self.view];
        // 只在明显上滑时接管，不挡客体底部按钮点击。
        return translation.y < -4.0 &&
               fabs(translation.y) > fabs(translation.x);
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:
    (UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)handlePan:(UIPanGestureRecognizer *)recognizer {
    CGPoint translation = [recognizer translationInView:self.view];
    if (recognizer.state == UIGestureRecognizerStateChanged) {
        CGFloat offset = MAX(-18.0, MIN(0.0, translation.y * 0.35));
        self.homeIndicator.transform = CGAffineTransformMakeTranslation(0.0, offset);
    } else if (recognizer.state == UIGestureRecognizerStateEnded) {
        CGPoint velocity = [recognizer velocityInView:self.view];
        BOOL shouldReturn = translation.y < -50.0 || velocity.y < -700.0;
        [UIView animateWithDuration:0.25 animations:^{
            self.homeIndicator.transform = CGAffineTransformIdentity;
        }];
        if (shouldReturn && self.onSwipeUp != nil) {
            self.onSwipeUp();
        }
    } else if (recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        [UIView animateWithDuration:0.25 animations:^{
            self.homeIndicator.transform = CGAffineTransformIdentity;
        }];
    }
}

@end

#pragma mark - 客体管理器

@interface LCNPGuestManager () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSMutableArray<LCNPGuestState *> *states;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) BOOL monitoring;
@property (nonatomic, strong) UIWindow *classicHomeWindow;
@property (nonatomic, strong) UIWindow *classicOverlayWindow;
@property (nonatomic, assign) BOOL classicInstallRequested;
@property (nonatomic, assign) BOOL classicObservingActive;
@property (nonatomic, assign) BOOL classicReturning;
@property (nonatomic, assign) NSUInteger classicReturnToken;
@property (nonatomic, strong) NSMutableSet<NSString *> *deferralInstalledClasses;
@property (nonatomic, assign) BOOL lastDeferralGate;
- (void)dismissStateToDesktop:(LCNPGuestState *)state;
- (void)springBackState:(LCNPGuestState *)state;
- (void)syncDesktopAfterGuestRemoval;
- (void)classicReturnHome;
- (void)handleClassicDidBecomeActive;
- (BOOL)deferralGateActive;
- (void)installHostGestureDeferralIfNeeded;
@end

// 给 LC 宿主根 VC 注入的 preferredScreenEdgesDeferringSystemGestures 实现。
// 只在桌面/客体前台且桌面与关闭手势模块都开时延后底部系统手势
// （第一次上滑先给插件回桌面，第二次才回 iOS 桌面）；其余情况返回 None，
// 与 UIViewController 默认行为一致，不改变 LC 原生界面手感。
static NSMutableDictionary<NSString *, NSValue *> *LCNPDeferralOriginalIMPs = nil;
static UIRectEdge LCNPHostDeferredScreenEdges(id self, SEL _cmd) {
    @try {
        if ([[LCNPGuestManager sharedManager] deferralGateActive]) {
            return UIRectEdgeBottom;
        }
        // 门控关时调用该类原实现（LC/SwiftUI 自己重写的也原样保留），
        // 沿类链找存下的原 IMP，避免递归调用包装器本身。
        Class cls = [self class];
        while (cls != Nil) {
            NSValue *value = LCNPDeferralOriginalIMPs[NSStringFromClass(cls)];
            if (value != nil) {
                IMP original = (IMP)[value pointerValue];
                if (original != NULL &&
                    original != (IMP)LCNPHostDeferredScreenEdges) {
                    return ((UIRectEdge (*)(id, SEL))original)(self, _cmd);
                }
                break;
            }
            cls = class_getSuperclass(cls);
        }
    } @catch (NSException *exception) {
        // 查询异常按不延后处理。
    }
    return UIRectEdgeNone;
}

@implementation LCNPGuestManager

+ (instancetype)sharedManager {
    static LCNPGuestManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[LCNPGuestManager alloc] init];
        manager.states = [NSMutableArray array];
    });
    return manager;
}

#pragma mark 多任务客体发现

- (Class)decoratedViewControllerClass {
    return NSClassFromString(@"DecoratedAppSceneViewController");
}

- (void)collectFromView:(UIView *)view
                  depth:(NSInteger)depth
                   into:(NSMutableArray<UIViewController *> *)bucket {
    if (view == nil || depth > 12) {
        return;
    }
    Class decoratedClass = [self decoratedViewControllerClass];
    if (decoratedClass == Nil) {
        return;
    }
    @try {
        UIResponder *responder = view.nextResponder;
        if ([responder isKindOfClass:decoratedClass]) {
            UIViewController *viewController = (UIViewController *)responder;
            if (![bucket containsObject:viewController]) {
                [bucket addObject:viewController];
            }
        }
        for (UIView *subview in view.subviews) {
            [self collectFromView:subview depth:depth + 1 into:bucket];
        }
    } @catch (NSException *exception) {
        // 视图树异常时跳过这一支。
    }
}

- (void)collectFromViewController:(UIViewController *)viewController
                             into:(NSMutableArray<UIViewController *> *)bucket {
    [self collectFromViewController:viewController into:bucket depth:0];
}

- (void)collectFromViewController:(UIViewController *)viewController
                             into:(NSMutableArray<UIViewController *> *)bucket
                            depth:(NSInteger)depth {
    // presented 链理论上可能成环，无深度上限会栈溢出硬崩（@try 救不了）。
    if (viewController == nil || depth > 16) {
        return;
    }
    Class decoratedClass = [self decoratedViewControllerClass];
    if (decoratedClass == Nil) {
        return;
    }
    @try {
        if ([viewController isKindOfClass:decoratedClass] &&
            ![bucket containsObject:viewController]) {
            [bucket addObject:viewController];
        }
        for (UIViewController *child in viewController.childViewControllers) {
            [self collectFromViewController:child into:bucket depth:depth + 1];
        }
        if (viewController.presentedViewController != nil) {
            [self collectFromViewController:viewController.presentedViewController
                                       into:bucket
                                      depth:depth + 1];
        }
    } @catch (NSException *exception) {
        // 跳过异常分支。
    }
}

- (NSArray<UIViewController *> *)discoverGuestViewControllers {
    NSMutableArray<UIViewController *> *bucket = [NSMutableArray array];
    if ([self decoratedViewControllerClass] == Nil) {
        return bucket;
    }
    @try {
        for (UIWindow *window in [LCNPEnv allWindows]) {
            [self collectFromViewController:window.rootViewController into:bucket];
            [self collectFromView:window depth:0 into:bucket];
        }
    } @catch (NSException *exception) {
        // 返回已发现部分。
    }
    return bucket;
}

- (BOOL)isGuestViewVisible:(UIView *)view {
    @try {
        if (view == nil || view.hidden || view.alpha <= 0.01 || view.window == nil) {
            return NO;
        }
        UIWindow *window = view.window;
        if (window.hidden || window.alpha <= 0.01) {
            return NO;
        }
        CGRect frameInWindow = [view convertRect:view.bounds toView:nil];
        return CGRectIntersectsRect(frameInWindow, window.bounds) &&
               !CGRectIsEmpty(frameInWindow);
    } @catch (NSException *exception) {
        return NO;
    }
}

- (BOOL)hasVisibleGuestWindow {
    for (LCNPGuestState *state in self.states) {
        if (!state.hiddenFallback && [self isGuestViewVisible:state.guestView]) {
            return YES;
        }
    }
    // 状态还没建好时直接发现一遍。
    if (self.states.count == 0) {
        for (UIViewController *viewController in [self discoverGuestViewControllers]) {
            if ([self isGuestViewVisible:viewController.view]) {
                return YES;
            }
        }
    }
    return NO;
}

#pragma mark 状态与标识

- (void)updateIdentifiersForState:(LCNPGuestState *)state {
    UIViewController *viewController = state.guestViewController;
    if (viewController == nil) {
        return;
    }
    @try {
        NSString *title = LCNPStringFromObject(viewController.title);
        if (title.length > 0) {
            state.title = title;
        }
        NSString *dataUUID = LCNPStringFromObject(
            LCNPValueForKeySafe(viewController, @"dataUUID"));
        id appSceneViewController =
            LCNPCallObjectInstanceMethod(viewController, @"appSceneVC");
        if (appSceneViewController == nil) {
            appSceneViewController = LCNPValueForKeySafe(viewController, @"appSceneVC");
        }
        if (appSceneViewController != nil) {
            NSString *bundleId = LCNPStringFromObject(
                LCNPCallObjectInstanceMethod(appSceneViewController, @"bundleId"));
            if (bundleId.length == 0) {
                bundleId = LCNPStringFromObject(
                    LCNPValueForKeySafe(appSceneViewController, @"bundleId"));
            }
            if (bundleId.length > 0) {
                state.bundleId = bundleId;
            }
            if (dataUUID.length == 0) {
                dataUUID = LCNPStringFromObject(
                    LCNPValueForKeySafe(appSceneViewController, @"dataUUID"));
            }
        }
        if (dataUUID.length > 0) {
            state.dataUUID = dataUUID;
        }
    } @catch (NSException *exception) {
        // 标识取不到不影响手势本身。
    }
}

- (LCNPGuestState *)stateForViewController:(UIViewController *)viewController {
    for (LCNPGuestState *state in self.states) {
        if (state.guestViewController == viewController) {
            return state;
        }
    }
    return nil;
}

- (LCNPGuestState *)stateForGuestView:(UIView *)view {
    if (view == nil) {
        return nil;
    }
    id associated = objc_getAssociatedObject(view, LCNPGuestStateKey);
    if ([associated isKindOfClass:[LCNPGuestState class]]) {
        return (LCNPGuestState *)associated;
    }
    for (LCNPGuestState *state in self.states) {
        if (state.guestView == view) {
            return state;
        }
    }
    return nil;
}

- (void)installStateForViewController:(UIViewController *)viewController {
    UIView *guestView = viewController.view;
    if (guestView == nil) {
        return;
    }
    LCNPGuestState *state = [self stateForViewController:viewController];
    if (state == nil) {
        state = [self stateForGuestView:guestView];
    }
    if (state == nil) {
        state = [[LCNPGuestState alloc] init];
        state.guestView = guestView;
        state.guestViewController = viewController;
        state.originalTransform = CGAffineTransformIdentity;
        state.originalAlpha = 1.0;
        [self.states addObject:state];
        objc_setAssociatedObject(guestView, LCNPGuestStateKey, state,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        state.guestView = guestView;
        state.guestViewController = viewController;
        if (![self.states containsObject:state]) {
            [self.states addObject:state];
        }
    }
    [self updateIdentifiersForState:state];

    if (state.homeIndicator == nil) {
        UIView *indicator = [[UIView alloc] initWithFrame:CGRectZero];
        indicator.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.92];
        indicator.layer.cornerRadius = 2.5;
        indicator.layer.shadowColor = [UIColor blackColor].CGColor;
        indicator.layer.shadowOpacity = 0.35;
        indicator.layer.shadowRadius = 3.0;
        indicator.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        indicator.layer.borderWidth = 0.5;
        indicator.layer.borderColor = [UIColor colorWithWhite:0.0 alpha:0.45].CGColor;
        indicator.layer.zPosition = 9999.0;
        indicator.userInteractionEnabled = NO;
        indicator.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                     UIViewAutoresizingFlexibleRightMargin |
                                     UIViewAutoresizingFlexibleTopMargin;
        state.homeIndicator = indicator;
    }
    // DecoratedAppSceneViewController.view 是 UIStackView：直接 addSubview 会被
    // 当成 arranged subview 参与 LC 自己的布局（挤压内容/约束冲突可致闪退）。
    // home 条改挂到客体视图的父视图上，位置按客体 frame 换算；轮询每轮会重设 frame。
    UIView *indicatorHost = guestView;
    if ([guestView isKindOfClass:[UIStackView class]] &&
        guestView.superview != nil) {
        indicatorHost = guestView.superview;
    }
    if (state.homeIndicator.superview != indicatorHost) {
        [state.homeIndicator removeFromSuperview];
        [indicatorHost addSubview:state.homeIndicator];
    }
    CGFloat indicatorWidth = 134.0;
    CGRect guestFrameInHost = [guestView convertRect:guestView.bounds
                                              toView:indicatorHost];
    state.homeIndicator.frame = CGRectMake(
        CGRectGetMidX(guestFrameInHost) - indicatorWidth / 2.0,
        CGRectGetMaxY(guestFrameInHost) - 13.0, indicatorWidth, 5.0);
    state.homeIndicator.hidden = state.hiddenFallback ||
        ![self isGuestViewVisible:guestView];
    if (!state.hiddenFallback) {
        [indicatorHost bringSubviewToFront:state.homeIndicator];
    }

    if (state.panGesture == nil) {
        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                    action:@selector(handleGuestPan:)];
        pan.delegate = self;
        pan.cancelsTouchesInView = NO;
        pan.delaysTouchesBegan = NO;
        state.panGesture = pan;
    }
    if (state.panGesture.view != guestView) {
        [state.panGesture.view removeGestureRecognizer:state.panGesture];
        [guestView addGestureRecognizer:state.panGesture];
    }
}

- (void)cleanupDeadStates {
    NSMutableArray<LCNPGuestState *> *alive = [NSMutableArray array];
    for (LCNPGuestState *state in self.states) {
        if (state.guestView != nil && state.guestViewController != nil) {
            [alive addObject:state];
        }
    }
    self.states = alive;
}

#pragma mark 轮询

- (void)startHostMonitoring {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.monitoring) {
            return;
        }
        self.monitoring = YES;
        [self pollTick];
        self.pollTimer = [NSTimer scheduledTimerWithTimeInterval:0.8
                                                          target:self
                                                        selector:@selector(pollTick)
                                                        userInfo:nil
                                                         repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:self.pollTimer
                                  forMode:NSRunLoopCommonModes];
    });
}

- (void)pollTick {
    @try {
        [self installHostGestureDeferralIfNeeded];
        BOOL closeGestureEnabled = [LCNPSettings closeGestureEnabled];
        NSArray<UIViewController *> *guests = [self discoverGuestViewControllers];
        for (UIViewController *viewController in guests) {
            if (closeGestureEnabled) {
                [self installStateForViewController:viewController];
            }
        }
        if (!closeGestureEnabled) {
            // 开关关掉即时生效：撤掉已装的 home 条与上滑手势（桌面显隐照常同步）。
            for (LCNPGuestState *state in self.states) {
                [state.homeIndicator removeFromSuperview];
                if (state.panGesture.view != nil) {
                    [state.panGesture.view removeGestureRecognizer:state.panGesture];
                }
            }
        }
        [self cleanupDeadStates];

        BOOL anyVisible = NO;
        BOOL anyPanning = NO;
        for (LCNPGuestState *state in self.states) {
            if (state.panning) {
                anyPanning = YES;
            }
            if (!state.hiddenFallback && [self isGuestViewVisible:state.guestView]) {
                anyVisible = YES;
            }
        }
        if (!anyPanning) {
            [[LCNPDesktopManager sharedManager] guestVisibilityChanged:anyVisible];
        }
    } @catch (NSException *exception) {
        // 轮询失败等下一轮。
    }
}

#pragma mark 系统手势延后（多任务宿主）

- (BOOL)deferralGateActive {
    if (![LCNPSettings closeGestureEnabled]) {
        return NO;
    }
    // 经典客体进程里 home 条窗口不是 key window，系统查的是客体应用根 VC；
    // 必须在客体进程内也延后，否则最底边上滑直接被 iOS 系统手势拿走。
    if ([LCNPEnv isClassicGuestProcess]) {
        return YES;
    }
    if (![LCNPEnv isHostProcess] || ![LCNPSettings desktopEnabled]) {
        return NO;
    }
    // 桌面本身不延后（无可见客体时下面自然返回 NO，上滑直回 iOS）；
    // 上滑过程中桌面在客体下露出（UnderGuest）时仍要延后，不能因桌面可见关门。
    for (LCNPGuestState *state in self.states) {
        if (!state.hiddenFallback && [self isGuestViewVisible:state.guestView]) {
            return YES;
        }
    }
    return NO;
}

/// 系统查的是 key window 里最上层 VC（经 childForScreenEdges... 链），
/// 只注入根 VC 查不到（SwiftUI hosting / 多任务客体 VC 都在子层）。
/// 故遍历全部窗口的 VC 层级（子 VC + presented，深度封顶防环），
/// 给每个非插件 VC 类装门控包装：类自己重写过也包装并存原 IMP，
/// 门控关时原样调用原实现，不改变 LC/客体原生手感。
- (void)installDeferralOnViewController:(UIViewController *)viewController
                                  depth:(NSInteger)depth
                             gateChanged:(BOOL)gateChanged {
    if (viewController == nil || depth > 16) {
        return;
    }
    @try {
        Class cls = [viewController class];
        NSString *className = NSStringFromClass(cls);
        if (![className hasPrefix:@"LCNP"]) {
            if (![self.deferralInstalledClasses containsObject:className]) {
                [self.deferralInstalledClasses addObject:className];
                SEL selector =
                    @selector(preferredScreenEdgesDeferringSystemGestures);
                Method method = class_getInstanceMethod(cls, selector);
                IMP original = method != NULL
                    ? method_getImplementation(method) : NULL;
                if (original != NULL &&
                    original != (IMP)LCNPHostDeferredScreenEdges) {
                    if (LCNPDeferralOriginalIMPs == nil) {
                        LCNPDeferralOriginalIMPs =
                            [NSMutableDictionary dictionary];
                    }
                    LCNPDeferralOriginalIMPs[className] =
                        [NSValue valueWithPointer:(void *)original];
                    // 类直接实现该方法才 method_setImplementation；
                    // 继承来的用 class_addMethod 只改本类，不动父类。
                    BOOL direct = NO;
                    unsigned int count = 0;
                    Method *methods = class_copyMethodList(cls, &count);
                    for (unsigned int i = 0; i < count; i++) {
                        if (method_getName(methods[i]) == selector) {
                            direct = YES;
                            break;
                        }
                    }
                    if (methods != NULL) {
                        free(methods);
                    }
                    if (direct) {
                        method_setImplementation(
                            method, (IMP)LCNPHostDeferredScreenEdges);
                    } else {
                        NSString *types = [NSString stringWithFormat:
                            @"%s@:", @encode(UIRectEdge)];
                        class_addMethod(cls, selector,
                                        (IMP)LCNPHostDeferredScreenEdges,
                                        types.UTF8String);
                    }
                }
                [viewController
                    setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
            } else if (gateChanged) {
                [viewController
                    setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
            }
        }
        for (UIViewController *child in viewController.childViewControllers) {
            [self installDeferralOnViewController:child
                                            depth:depth + 1
                                      gateChanged:gateChanged];
        }
        if (viewController.presentedViewController != nil) {
            [self installDeferralOnViewController:
                      viewController.presentedViewController
                                            depth:depth + 1
                                      gateChanged:gateChanged];
        }
    } @catch (NSException *exception) {
        // 单个 VC 注入失败跳过，不影响其余。
    }
}

- (void)installHostGestureDeferralIfNeeded {
    if (![LCNPEnv isHostProcess] && ![LCNPEnv isClassicGuestProcess]) {
        return;
    }
    if (self.deferralInstalledClasses == nil) {
        self.deferralInstalledClasses = [NSMutableSet set];
    }
    BOOL gate = [self deferralGateActive];
    BOOL gateChanged = (gate != self.lastDeferralGate);
    self.lastDeferralGate = gate;
    for (UIWindow *window in [LCNPEnv allWindows]) {
        [self installDeferralOnViewController:window.rootViewController
                                        depth:0
                                  gateChanged:gateChanged];
    }
}

#pragma mark 上滑手势

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (![gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        return YES;
    }
    UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gestureRecognizer;
    UIView *guestView = pan.view;
    if (guestView == nil) {
        return NO;
    }
    LCNPGuestState *state = [self stateForGuestView:guestView];
    if (state == nil || state.hiddenFallback) {
        return NO;
    }
    CGPoint location = [pan locationInView:guestView];
    CGPoint translation = [pan translationInView:guestView];
    // recognizer 开始时手指已移动，用位移反推触摸起点。
    // 起点须落在距客体底边 12~56pt 带区：太贴底边（<12pt）是系统 home 手势区，
    // 不接管留给系统；太靠上（>56pt）是客体自己的滚动，也不接管。
    CGFloat estimatedStartY = location.y - translation.y;
    CGFloat distanceFromBottom =
        CGRectGetHeight(guestView.bounds) - estimatedStartY;
    if (distanceFromBottom < LCNPHomeGestureBandMinDistance ||
        distanceFromBottom > LCNPHomeGestureBandMaxDistance) {
        return NO;
    }
    return translation.y < -3.0 &&
           fabs(translation.y) > fabs(translation.x);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:
    (UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)handleGuestPan:(UIPanGestureRecognizer *)recognizer {
    UIView *guestView = recognizer.view;
    LCNPGuestState *state = [self stateForGuestView:guestView];
    if (state == nil || guestView == nil) {
        return;
    }
    CGPoint translation = [recognizer translationInView:guestView];

    if (recognizer.state == UIGestureRecognizerStateBegan) {
        state.panning = YES;
        state.originalTransform = guestView.transform;
        state.originalCornerRadius = guestView.layer.cornerRadius;
        state.originalClipsToBounds = guestView.clipsToBounds;
        state.originalAlpha = guestView.alpha;
        [[LCNPDesktopManager sharedManager]
            showDesktopUnderGuestWindow:guestView.window];
        [state.homeIndicator.superview bringSubviewToFront:state.homeIndicator];
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        if (!state.panning) {
            return;
        }
        CGFloat distance = MAX(0.0, -translation.y);
        CGFloat progress = MIN(1.0, distance / 300.0);
        CGFloat scale = 1.0 - 0.18 * progress;
        CGAffineTransform scaleTransform = CGAffineTransformMakeScale(scale, scale);
        CGAffineTransform moveTransform =
            CGAffineTransformMakeTranslation(0.0, translation.y * 0.6);
        guestView.transform = CGAffineTransformConcat(scaleTransform, moveTransform);
        guestView.clipsToBounds = YES;
        guestView.layer.cornerRadius =
            state.originalCornerRadius +
            (36.0 - state.originalCornerRadius) * progress;
        guestView.alpha = state.originalAlpha * (1.0 - 0.12 * progress);
    } else if (recognizer.state == UIGestureRecognizerStateEnded) {
        if (!state.panning) {
            return;
        }
        CGPoint velocity = [recognizer velocityInView:guestView];
        CGFloat distance = MAX(0.0, -translation.y);
        if (distance > 120.0 || velocity.y < -800.0) {
            [self dismissStateToDesktop:state];
        } else {
            [self springBackState:state];
        }
    } else if (recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        if (state.panning) {
            [self springBackState:state];
        }
    }
}

- (void)restoreGuestViewAppearance:(LCNPGuestState *)state {
    UIView *guestView = state.guestView;
    if (guestView == nil) {
        return;
    }
    guestView.transform = state.originalTransform;
    guestView.alpha = state.originalAlpha;
    guestView.layer.cornerRadius = state.originalCornerRadius;
    guestView.clipsToBounds = state.originalClipsToBounds;
}

- (void)springBackState:(LCNPGuestState *)state {
    UIView *guestView = state.guestView;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.38
                          delay:0.0
         usingSpringWithDamping:0.86
          initialSpringVelocity:0.2
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        guestView.transform = state.originalTransform;
        guestView.alpha = state.originalAlpha;
        guestView.layer.cornerRadius = state.originalCornerRadius;
    } completion:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        guestView.clipsToBounds = state.originalClipsToBounds;
        state.panning = NO;
        [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
    }];
}

- (CGRect)targetFrameForState:(LCNPGuestState *)state {
    CGRect frame = [[LCNPDesktopManager sharedManager]
        iconFrameForGuestBundleId:state.bundleId
                            title:state.title
                         dataUUID:state.dataUUID];
    if (!CGRectIsEmpty(frame)) {
        return frame;
    }
    CGRect dockFrame = [[LCNPDesktopManager sharedManager] dockFrame];
    if (!CGRectIsEmpty(dockFrame)) {
        return CGRectMake(CGRectGetMidX(dockFrame) - 30.0,
                          CGRectGetMidY(dockFrame) - 30.0, 60.0, 60.0);
    }
    CGRect screenBounds = [UIScreen mainScreen].bounds;
    return CGRectMake(CGRectGetMidX(screenBounds) - 30.0,
                      CGRectGetHeight(screenBounds) - 90.0, 60.0, 60.0);
}

- (CGAffineTransform)transformForGuestView:(UIView *)guestView
                             toTargetFrame:(CGRect)targetFrame {
    CGRect currentFrame = [guestView convertRect:guestView.bounds toView:nil];
    // 当前可能已有 transform，用 bounds 尺寸与中心近似原始几何。
    CGFloat width = CGRectGetWidth(guestView.bounds);
    CGFloat height = CGRectGetHeight(guestView.bounds);
    if (width <= 0 || height <= 0) {
        return CGAffineTransformMakeScale(0.1, 0.1);
    }
    CGFloat scale = MAX(0.05, CGRectGetWidth(targetFrame) / width);
    CGPoint currentCenter = CGPointMake(CGRectGetMidX(currentFrame),
                                        CGRectGetMidY(currentFrame));
    // center 不受自身 transform 影响，用它换算原始中心最稳。
    if (guestView.superview != nil) {
        currentCenter = [guestView.superview convertPoint:guestView.center
                                                   toView:nil];
    } else if (guestView.window != nil) {
        currentCenter = CGPointMake(CGRectGetMidX(guestView.window.bounds),
                                    CGRectGetMidY(guestView.window.bounds));
    }
    CGFloat deltaX = CGRectGetMidX(targetFrame) - currentCenter.x;
    CGFloat deltaY = CGRectGetMidY(targetFrame) - currentCenter.y;
    CGAffineTransform scaleTransform = CGAffineTransformMakeScale(scale, scale);
    CGAffineTransform moveTransform =
        CGAffineTransformMakeTranslation(deltaX, deltaY);
    return CGAffineTransformConcat(scaleTransform, moveTransform);
}

- (void)animateState:(LCNPGuestState *)state
       toTargetFrame:(CGRect)targetFrame
          completion:(void (^)(void))completion {
    UIView *guestView = state.guestView;
    if (guestView == nil) {
        if (completion != nil) {
            completion();
        }
        return;
    }
    CGAffineTransform targetTransform =
        [self transformForGuestView:guestView toTargetFrame:targetFrame];
    // 回桌面反向同款：圆角矩形弹簧缩回图标位置，圆角渐变回图标圆角，
    // 末段淡出（alpha 动画延迟一点，不一开始就糊掉）。
    [UIView animateWithDuration:0.42
                          delay:0.0
         usingSpringWithDamping:0.86
          initialSpringVelocity:0.1
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        guestView.transform = targetTransform;
        guestView.clipsToBounds = YES;
        guestView.layer.cornerRadius = 13.2;
    } completion:^(BOOL finished) {
        if (completion != nil) {
            completion();
        }
    }];
}

- (void)dismissStateToDesktop:(LCNPGuestState *)state {
    UIView *guestView = state.guestView;
    [[LCNPDesktopManager sharedManager]
        showDesktopUnderGuestWindow:guestView.window];
    CGRect targetFrame = [self targetFrameForState:state];
    __weak typeof(self) weakSelf = self;
    [self animateState:state toTargetFrame:targetFrame completion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        BOOL minimized = LCNPCallVoidInstanceMethod(state.guestViewController,
                                                    @"minimizeWindow");
        if (!minimized) {
            // 降级：直接隐藏保活，点桌面图标时放大恢复。
            guestView.hidden = YES;
            state.hiddenFallback = YES;
        } else {
            state.hiddenFallback = NO;
        }
        [strongSelf restoreGuestViewAppearance:state];
        state.panning = NO;
        // 还有其他可见客体就不露桌面，与关闭客体走同一套判断。
        [strongSelf syncDesktopAfterGuestRemoval];
    }];
}

#pragma mark 匹配、关闭与恢复

- (BOOL)state:(LCNPGuestState *)state matchesApp:(LCNPAppModel *)app {
    if (state == nil || app == nil) {
        return NO;
    }
    [self updateIdentifiersForState:state];
    BOOL hasBundlePair = state.bundleId.length > 0 && app.bundleId.length > 0;
    BOOL hasUUIDPair = state.dataUUID.length > 0 && app.dataUUID.length > 0;
    // 双方都有 bundleId/dataUUID 且不一致，直接判不匹配，标题不能翻案（防同名关错应用）。
    if ((hasBundlePair && ![state.bundleId isEqualToString:app.bundleId]) ||
        (hasUUIDPair && ![state.dataUUID isEqualToString:app.dataUUID])) {
        return NO;
    }
    if (hasBundlePair || hasUUIDPair) {
        // 可比的强标识都一致（不一致已在上面排除）。
        return YES;
    }
    // 强标识缺失时才用标题兜底。
    if (state.title.length > 0 &&
        ([state.title isEqualToString:app.displayName] ||
         [state.title isEqualToString:app.folderName])) {
        return YES;
    }
    return NO;
}

- (LCNPGuestState *)stateForApp:(LCNPAppModel *)app {
    // 点图标/长按路径会直接调到这里（不在轮询的 @try 里），异常必须在此吞掉，
    // 否则一次发现/安装异常就带崩宿主，看起来像「点应用闪退」。
    @try {
        [self cleanupDeadStates];
        for (LCNPGuestState *state in self.states) {
            if ([self state:state matchesApp:app]) {
                return state;
            }
        }
        // 状态可能还没轮询到，现发现一遍再找。
        for (UIViewController *viewController in [self discoverGuestViewControllers]) {
            [self installStateForViewController:viewController];
        }
        for (LCNPGuestState *state in self.states) {
            if ([self state:state matchesApp:app]) {
                return state;
            }
        }
    } @catch (NSException *exception) {
        return nil;
    }
    return nil;
}

- (BOOL)isGuestRunningForApp:(LCNPAppModel *)app {
    @try {
        LCNPGuestState *state = [self stateForApp:app];
        return state != nil && state.guestView != nil;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (void)syncDesktopAfterGuestRemoval {
    BOOL anyVisible = NO;
    for (LCNPGuestState *state in self.states) {
        if (!state.hiddenFallback && [self isGuestViewVisible:state.guestView]) {
            anyVisible = YES;
            break;
        }
    }
    if (anyVisible) {
        [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
    } else {
        [[LCNPDesktopManager sharedManager] showDesktopAfterGuestDismissed];
    }
}

- (BOOL)closeGuestForApp:(LCNPAppModel *)app
               iconFrame:(CGRect)iconFrame
              completion:(void (^ _Nullable)(void))completion {
    LCNPGuestState *state = [self stateForApp:app];
    if (state == nil || state.guestViewController == nil) {
        return NO;
    }
    UIView *guestView = state.guestView;
    state.panning = YES;
    state.originalTransform = guestView.transform;
    state.originalCornerRadius = guestView.layer.cornerRadius;
    state.originalClipsToBounds = guestView.clipsToBounds;
    state.originalAlpha = guestView.alpha;

    void (^finishClose)(void) = ^{
        BOOL closed = LCNPCallVoidInstanceMethod(state.guestViewController,
                                                 @"closeWindow");
        if (!closed) {
            // closeWindow 不存在时降级隐藏，避免死胡同。
            guestView.hidden = YES;
            state.hiddenFallback = YES;
            [self restoreGuestViewAppearance:state];
            state.panning = NO;
        } else {
            [self restoreGuestViewAppearance:state];
            state.panning = NO;
            [self.states removeObject:state];
        }
        [self syncDesktopAfterGuestRemoval];
        if (completion != nil) {
            completion();
        }
    };

    if (state.hiddenFallback || guestView.hidden ||
        ![self isGuestViewVisible:guestView]) {
        finishClose();
        return YES;
    }
    [[LCNPDesktopManager sharedManager]
        showDesktopUnderGuestWindow:guestView.window];
    CGRect targetFrame = CGRectIsEmpty(iconFrame)
        ? [self targetFrameForState:state] : iconFrame;
    [self animateState:state toTargetFrame:targetFrame completion:finishClose];
    return YES;
}

- (BOOL)restoreHiddenGuestForApp:(LCNPAppModel *)app iconFrame:(CGRect)iconFrame {
    LCNPGuestState *state = [self stateForApp:app];
    if (state == nil || !state.hiddenFallback || state.guestView == nil) {
        return NO;
    }
    UIView *guestView = state.guestView;
    state.panning = YES;
    [[LCNPDesktopManager sharedManager]
        showDesktopUnderGuestWindow:guestView.window];
    guestView.hidden = NO;
    CGRect targetFrame = CGRectIsEmpty(iconFrame)
        ? [self targetFrameForState:state] : iconFrame;
    guestView.transform = [self transformForGuestView:guestView
                                        toTargetFrame:targetFrame];
    guestView.alpha = 0.15;
    guestView.clipsToBounds = YES;
    guestView.layer.cornerRadius = 20.0;
    [guestView.window bringSubviewToFront:guestView];

    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.42
                          delay:0.0
         usingSpringWithDamping:0.86
          initialSpringVelocity:0.2
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        guestView.transform = state.originalTransform;
        guestView.alpha = state.originalAlpha;
        guestView.layer.cornerRadius = state.originalCornerRadius;
    } completion:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        guestView.clipsToBounds = state.originalClipsToBounds;
        state.hiddenFallback = NO;
        state.panning = NO;
        [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
    }];
    return YES;
}

#pragma mark 经典客体 home 条

- (void)installClassicHomeBar {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            // 先登记重试通知再判定：首次 canReturnToHostHome 为 NO（私有类还没就绪）
            // 时靠 DidBecomeActive 重试，不能直接 return 后永不重试。
            self.classicInstallRequested = YES;
            if (!self.classicObservingActive) {
                self.classicObservingActive = YES;
                [[NSNotificationCenter defaultCenter]
                    addObserver:self
                       selector:@selector(handleClassicDidBecomeActive)
                           name:UIApplicationDidBecomeActiveNotification
                         object:nil];
            }
            if (self.classicHomeWindow != nil) {
                // 已装成功不重复装，只恢复显示（关闭手势关掉时保持隐藏）。
                self.classicHomeWindow.hidden = ![LCNPSettings closeGestureEnabled];
                return;
            }
            if (![LCNPSettings closeGestureEnabled] ||
                ![LCNPEnv canReturnToHostHome]) {
                return;
            }
            UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
            if (scene == nil ||
                scene.activationState != UISceneActivationStateForegroundActive) {
                // 客体刚启动场景还没激活时先不建窗口，等 DidBecomeActive 重试，
                // 避免在客体启动早期插窗口干扰其场景建立。
                return;
            }
            CGRect screenBounds = scene.coordinateSpace.bounds;
            UIWindow *window = [[LCNPClassicHomeWindow alloc] initWithWindowScene:scene];
            window.frame = CGRectMake(0.0,
                                      CGRectGetHeight(screenBounds) -
                                          LCNPHomeGestureBandMaxDistance,
                                      CGRectGetWidth(screenBounds),
                                      LCNPHomeGestureBandMaxDistance);
            window.windowLevel = UIWindowLevelStatusBar + 1.0;
            window.backgroundColor = [UIColor clearColor];
            LCNPClassicHomeViewController *viewController =
                [[LCNPClassicHomeViewController alloc] init];
            __weak typeof(self) weakSelf = self;
            viewController.onSwipeUp = ^{
                [weakSelf classicReturnHome];
            };
            window.rootViewController = viewController;
            self.classicHomeWindow = window;
            window.hidden = NO;
            [viewController setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
            // 给客体应用全部 VC 装门控延后（系统查 key window 的客体 VC，
            // 不是本 home 条窗口），第一次最底边上滑先给插件。
            [self installHostGestureDeferralIfNeeded];
        } @catch (NSException *exception) {
            // home 条装不上不影响客体本身。
        }
    });
}

- (void)handleClassicDidBecomeActive {
    if (!self.classicInstallRequested) {
        return;
    }
    if (self.classicHomeWindow != nil) {
        self.classicHomeWindow.hidden = ![LCNPSettings closeGestureEnabled];
        // 客体每次回前台都补装延后（新 presented/子 VC 类可能还没装）。
        [self installHostGestureDeferralIfNeeded];
        return;
    }
    [self installClassicHomeBar];
}

- (void)classicReturnHome {
    if (self.classicReturning) {
        return;
    }
    self.classicReturning = YES;
    self.classicReturnToken += 1;
    NSUInteger returnToken = self.classicReturnToken;
    // 超时兜底：回首页成功但进程没被接管、或中途卡住时，3 秒后复位标志并撤覆盖层，
    // 不能让 classicReturning 永久卡死导致 home 条再也滑不动。用 token 防旧计时误伤新一次。
    __weak typeof(self) weakSelfForTimeout = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelfForTimeout) timeoutSelf = weakSelfForTimeout;
        if (timeoutSelf == nil ||
            timeoutSelf.classicReturnToken != returnToken ||
            !timeoutSelf.classicReturning) {
            return;
        }
        timeoutSelf.classicOverlayWindow.hidden = YES;
        timeoutSelf.classicOverlayWindow = nil;
        timeoutSelf.classicReturning = NO;
    });
    @try {
        UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
        UIWindow *keyWindow = [LCNPEnv currentKeyWindow];
        if (scene == nil) {
            scene = keyWindow.windowScene;
        }
        UIView *snapshot = nil;
        if (keyWindow != nil && keyWindow != self.classicHomeWindow) {
            snapshot = [keyWindow snapshotViewAfterScreenUpdates:NO];
        }
        if (scene == nil || snapshot == nil) {
            BOOL success = [LCNPEnv returnToHostHome];
            if (!success) {
                self.classicReturning = NO;
            }
            return;
        }

        CGRect screenBounds = scene.coordinateSpace.bounds;
        UIWindow *overlay = [[UIWindow alloc] initWithWindowScene:scene];
        overlay.frame = screenBounds;
        overlay.windowLevel = UIWindowLevelStatusBar;
        overlay.backgroundColor = [UIColor blackColor];
        UIViewController *overlayController = [[UIViewController alloc] init];
        overlayController.view.backgroundColor = [UIColor blackColor];
        overlay.rootViewController = overlayController;
        self.classicOverlayWindow = overlay;

        CAGradientLayer *gradient = [CAGradientLayer layer];
        gradient.frame = screenBounds;
        gradient.colors = @[
            (id)[UIColor colorWithRed:0.08 green:0.10 blue:0.34 alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.24 green:0.16 blue:0.52 alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.04 green:0.42 blue:0.54 alpha:1.0].CGColor,
        ];
        gradient.locations = @[@0.0, @0.55, @1.0];
        gradient.startPoint = CGPointMake(0.0, 0.0);
        gradient.endPoint = CGPointMake(1.0, 1.0);
        [overlayController.view.layer addSublayer:gradient];

        snapshot.frame = screenBounds;
        snapshot.clipsToBounds = YES;
        [overlayController.view addSubview:snapshot];
        overlay.hidden = NO;

        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.42
                              delay:0.0
             usingSpringWithDamping:0.88
              initialSpringVelocity:0.1
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            CGAffineTransform scale = CGAffineTransformMakeScale(0.2, 0.2);
            CGAffineTransform move = CGAffineTransformMakeTranslation(
                0.0, CGRectGetHeight(screenBounds) * 0.38);
            snapshot.transform = CGAffineTransformConcat(scale, move);
            snapshot.alpha = 0.0;
            snapshot.layer.cornerRadius = 13.2;
        } completion:^(BOOL finished) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) {
                return;
            }
            BOOL success = [LCNPEnv returnToHostHome];
            if (!success) {
                overlay.hidden = YES;
                strongSelf.classicOverlayWindow = nil;
                strongSelf.classicReturning = NO;
                return;
            }
            // 成功后进程通常被宿主接管；若仍停留，兜底撤掉覆盖层。
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(2.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (strongSelf.classicOverlayWindow == overlay) {
                    overlay.hidden = YES;
                    strongSelf.classicOverlayWindow = nil;
                    strongSelf.classicReturning = NO;
                }
            });
        }];
    } @catch (NSException *exception) {
        self.classicOverlayWindow.hidden = YES;
        self.classicOverlayWindow = nil;
        BOOL success = [LCNPEnv returnToHostHome];
        if (!success) {
            self.classicReturning = NO;
        }
    }
}

@end

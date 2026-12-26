// LCNPMultitaskGesture.m
// 右边缘左滑手势：松手 → 回主页；滑出去后按住停顿 → 打开多任务（像 iOS 上滑回主屏 / 停顿进多任务）。
//
// 设计要点：
// 1. 只建一条贴右边的透明热区（26pt），窗口 hitTest 之外一律穿透，
//    所以除最右这一条以外，桌面/客体的触摸完全不受影响。
// 2. 双识别器：UIScreenEdgePanGestureRecognizer(Right) 负责标准边缘起手，
//    UIPanGestureRecognizer 兜底（部分场景系统边缘手势会先吃掉）。
//    只认“向左”：起手往右或竖向优先时不接管。
// 3. 越过阈值只“武装”不动作：继续按住 0.5s → presentAppSwitcher（多任务）；
//    这期间松手 → 收起当前客体回插件主页。没有运行中客体时多任务弹提示。
// 4. 手势窗口无任何可见控件，只有提示文案需要显示。

#import "LCNPMultitaskGesture.h"
#import "LCNPGuest.h"
#import "LCNPDesktop.h"
#import "LCNPCommon.h"

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

// 热区：只挡最右这一条，其余触摸原样穿透给下面的窗口。
static const CGFloat kLCNPHotWidth = 34.0;
static const CGFloat kLCNPEdgeBleed = 10.0;  // 往屏幕外多留一点，贴边起手更稳
// 判定阈值（向左为负）
static const CGFloat kLCNPTriggerDistance = 52.0;  // 直接够这个距离就算
static const CGFloat kLCNPQuickDistance = 24.0;    // 距离够一点 + 快甩也算
static const CGFloat kLCNPQuickVelocity = 430.0;
static const CGFloat kLCNPReleaseDistance = 34.0;  // 松手时的兜底判定
static const CGFloat kLCNPReleaseVelocity = 320.0;
static const NSTimeInterval kLCNPHoldDelay = 0.5;  // 越过阈值后按住这么久 → 多任务（松手 → 回主页）
static const NSTimeInterval kLCNPCooldown = 0.7;
static const NSTimeInterval kLCNPToastLife = 1.7;
static NSString *const kLCNPPendingSwitcherKey = @"LCNPPendingSwitcher";

#pragma mark - 窗口

@class LCNPMultitaskGesture;

@interface LCNPMultitaskWindow : UIWindow
@property (nonatomic, weak) UIView *lcnpHotView;
@end

@implementation LCNPMultitaskWindow

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hot = self.lcnpHotView;
    if (self.hidden || self.alpha <= 0.01) return nil;
    if (!hot || hot.hidden || !hot.window || !hot.userInteractionEnabled) {
        return nil;
    }
    CGPoint local = [self convertPoint:point toView:hot];
    if (!CGRectContainsPoint(hot.bounds, local)) return nil;
    return [super hitTest:point withEvent:event];
}

@end

@interface LCNPMultitaskRootView : UIView
@property (nonatomic, weak) LCNPMultitaskGesture *owner;
@end

@interface LCNPMultitaskGesture (LCNPLayout)
- (void)lcnpLayout;
@end

@implementation LCNPMultitaskRootView

- (void)layoutSubviews {
    [super layoutSubviews];
    [self.owner lcnpLayout];
}

@end

#pragma mark - 主类

@interface LCNPMultitaskGesture () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) LCNPMultitaskWindow *gestureWindow;
@property (nonatomic, strong) LCNPMultitaskRootView *rootView;
@property (nonatomic, strong) UIView *hotView;
@property (nonatomic, strong) UILabel *toastLabel;
@property (nonatomic, strong) UIScreenEdgePanGestureRecognizer *edgePan;
@property (nonatomic, strong) UIPanGestureRecognizer *pan;
@property (nonatomic, assign) BOOL fired;
@property (nonatomic, assign) BOOL armed;
@property (nonatomic, assign) NSInteger holdToken;
@property (nonatomic, weak) UIGestureRecognizer *activeRecognizer;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) BOOL hintShown;
@property (nonatomic, assign) NSInteger retries;
@property (nonatomic, strong) NSTimer *watchdogTimer;
+ (instancetype)shared;
- (void)lcnpLayout;
- (void)lcnpSetupIfNeeded;
- (void)lcnpInstallGestures;
- (void)lcnpAttachRecognizersToView:(UIView *)view;
- (UIWindowScene *)lcnpScene;
- (void)lcnpOnActivate;
- (void)lcnpHandleSwipe:(UIPanGestureRecognizer *)g;
- (void)lcnpFire;
- (void)lcnpScheduleSwitcherHold;
- (void)lcnpGoHome;
- (BOOL)lcnpIsGuestProcess;
- (void)lcnpConsumePendingSwitcher;
- (void)lcnpAttachToForegroundWindows;
- (void)lcnpGuestReturnHomeRequestingSwitcher:(BOOL)switcher;
- (void)lcnpStartWatchdog;
- (void)lcnpWatchdogTick:(NSTimer *)timer;
- (void)lcnpShowToast:(NSString *)text;
- (void)lcnpHideToast;
@end

@implementation LCNPMultitaskGesture

+ (instancetype)shared {
    static LCNPMultitaskGesture *g = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ g = [LCNPMultitaskGesture new]; });
    return g;
}

+ (BOOL)isInstalled {
    return [LCNPMultitaskGesture shared].gestureWindow != nil;
}

+ (void)install {
    dispatch_async(dispatch_get_main_queue(), ^{
        LCNPMultitaskGesture *g = [LCNPMultitaskGesture shared];
        [g lcnpSetupIfNeeded];
        [g lcnpStartWatchdog];
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc removeObserver:g name:UIApplicationDidBecomeActiveNotification object:nil];
        [nc addObserver:g selector:@selector(lcnpOnActivate)
                   name:UIApplicationDidBecomeActiveNotification object:nil];
        [nc removeObserver:g name:UISceneDidActivateNotification object:nil];
        [nc addObserver:g selector:@selector(lcnpOnActivate)
                   name:UISceneDidActivateNotification object:nil];
    });
}

/// 在已有视图（桌面/客体窗口的 rootView）上再挂一份识别器。
/// 独立热区窗口万一没上屏或被别家窗口挡住，这里还能兜住右侧那条触摸。
+ (void)installOnView:(UIView *)view {
    if (view == nil) return;
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self installOnView:view]; });
        return;
    }
    static NSMutableSet *attached = nil;
    if (attached == nil) attached = [NSMutableSet set];
    NSValue *key = [NSValue valueWithNonretainedObject:view];
    if ([attached containsObject:key]) return;
    [attached addObject:key];
    [[LCNPMultitaskGesture shared] lcnpAttachRecognizersToView:view];
}

- (UIWindowScene *)lcnpScene {
    UIWindowScene *fallback = nil;
    for (UIScene *s in [UIApplication sharedApplication].connectedScenes) {
        if (![s isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)s;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
        if (ws.activationState == UISceneActivationStateForegroundInactive && !fallback) {
            fallback = ws;
        }
    }
    return fallback;
}

- (void)lcnpOnActivate {
    if (self.gestureWindow) {
        // 激活回来时重新压一遍层级：别家插件的边缘窗、LC 自己的切换器窗口
        // 都可能在我们之后上屏，把右侧那条触摸抢走。
        self.gestureWindow.windowLevel = UIWindowLevelAlert + 10000.0;
        self.gestureWindow.hidden = NO;
        [self lcnpLayout];
    } else {
        [self lcnpSetupIfNeeded];
    }
    if (![self lcnpIsGuestProcess]) {
        [self lcnpConsumePendingSwitcher];
    }
    // 应用/客体可能新建窗口把右侧那条触摸接走，激活时补挂一遍。
    [self lcnpAttachToForegroundWindows];
}

/// LC 切到客体界面时可能把我们的窗口隐藏或重建窗口/场景，
/// 每秒兜一次：窗口被藏了就恢复，新窗口出现就补挂识别器。
- (void)lcnpStartWatchdog {
    if (self.watchdogTimer != nil) return;
    self.watchdogTimer = [NSTimer timerWithTimeInterval:1.0
                                                 target:self
                                               selector:@selector(lcnpWatchdogTick:)
                                               userInfo:nil
                                                repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.watchdogTimer forMode:NSRunLoopCommonModes];
}

- (void)lcnpWatchdogTick:(NSTimer *)timer {
    if (self.gestureWindow == nil) {
        [self lcnpSetupIfNeeded];
        return;
    }
    if (self.gestureWindow.hidden) {
        self.gestureWindow.hidden = NO;
        NSLog(@"[LCNPSwipe] watchdog revived gesture window");
    }
    if (self.gestureWindow.windowLevel != UIWindowLevelAlert + 10000.0) {
        self.gestureWindow.windowLevel = UIWindowLevelAlert + 10000.0;
    }
    [self lcnpAttachToForegroundWindows];
    // 客体重手势按住 0.5s 只会先回桌面并留个标记；回桌面是同一进程里的
    // 界面切换，UIApplicationDidBecomeActive 不一定来，这里每秒兜一次。
    if (![self lcnpIsGuestProcess]) {
        [self lcnpConsumePendingSwitcher];
    }
}

/// 现在是不是「客体界面在前台」（而不是插件桌面）。
///
/// 别再用 isLiveProcess / isClassicGuestProcess / isHostProcess 判：LC 在
/// 宿主里打开客体时，这几个进程内全局量（isLiveProcess、lcGuestAppId…）
/// 同样会被置成客体的值，于是宿主也会被误判成客体 —— 表现就是按住 0.5s
/// 只回桌面，回到桌面后（同一进程、收不到激活通知）还永远不消费待开多
/// 任务的标记，多任务等于永远打不开。
///
/// 真实状态看界面：插件桌面可见 = 宿主模式；桌面被客体盖住 = 客体模式。
- (BOOL)lcnpIsGuestProcess {
    @try {
        return ![LCNPDesktopManager sharedManager].isDesktopVisible;
    } @catch (NSException *e) {
        return ![LCNPEnv isHostProcess];
    }
}

/// 客体里按住 0.5s 时会写这个标记，宿主回前台读到就打开多任务。
- (void)lcnpConsumePendingSwitcher {
    NSUserDefaults *defaults = nil;
    @try { defaults = [LCNPEnv pluginDefaults]; } @catch (NSException *e) { return; }
    if (![defaults boolForKey:kLCNPPendingSwitcherKey]) return;
    [defaults setBool:NO forKey:kLCNPPendingSwitcherKey];
    [defaults synchronize];
    NSLog(@"[LCNPSwipe] host consume pending switcher");
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @try {
            [[LCNPGuestManager sharedManager] presentAppSwitcher];
        } @catch (NSException *e) {
            NSLog(@"[LCNPSwipe] presentAppSwitcher failed: %@", e);
        }
        (void)weakSelf;
    });
}

/// 把识别器挂到当前前台的所有非插件窗口上（客体界面也靠这条收触摸）。
- (void)lcnpAttachToForegroundWindows {
    for (id scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *win in [(UIWindowScene *)scene windows]) {
            UIViewController *vc = win.rootViewController;
            if (vc == nil) continue;
            NSString *cls = NSStringFromClass([vc class]);
            if ([cls rangeOfString:@"LCNP"].location != NSNotFound) continue;
            UIView *view = vc.view;
            if (view == nil) continue;
            if ([view isKindOfClass:[LCNPMultitaskRootView class]]) continue;
            [LCNPMultitaskGesture installOnView:view];
        }
    }
}

- (void)lcnpSetupIfNeeded {
    if (self.gestureWindow) { self.gestureWindow.hidden = NO; return; }

    UIWindowScene *scene = [self lcnpScene];
    if (!scene && self.retries < 240) {
        self.retries += 1;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [weakSelf lcnpSetupIfNeeded]; });
        return;
    }
    if (!scene) { NSLog(@"[LCNPSwipe] no window scene, give up"); return; }

    CGRect bounds = scene.coordinateSpace.bounds;
    if (CGRectIsEmpty(bounds)) bounds = [UIScreen mainScreen].bounds;

    LCNPMultitaskRootView *root = [[LCNPMultitaskRootView alloc] initWithFrame:bounds];
    root.backgroundColor = [UIColor clearColor];
    root.owner = self;
    self.rootView = root;

    UIView *hot = [[UIView alloc] initWithFrame:CGRectZero];
    hot.backgroundColor = [UIColor clearColor];
    hot.userInteractionEnabled = YES;
    [root addSubview:hot];
    self.hotView = hot;

    UILabel *toast = [[UILabel alloc] initWithFrame:CGRectZero];
    toast.backgroundColor = [UIColor colorWithWhite:0.06 alpha:0.82];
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

    LCNPMultitaskWindow *win = [[LCNPMultitaskWindow alloc] initWithWindowScene:scene];
    win.frame = bounds;
    // 层级要高过插件自带桌面（Normal+1）、悬浮球（StatusBar+2）以及同装的其他插件边缘窗，
    // 否则右侧那条触摸会先被别人的窗口吃掉。
    win.windowLevel = UIWindowLevelAlert + 10000.0;
    win.backgroundColor = [UIColor clearColor];
    win.opaque = NO;
    win.rootViewController = vc;
    win.lcnpHotView = hot;
    win.hidden = NO;
    self.gestureWindow = win;

    [self lcnpInstallGestures];
    [self lcnpLayout];
    NSLog(@"[LCNPSwipe] installed, bounds=%@", NSStringFromCGRect(bounds));

    NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
    // 宿主与客体各提示一次：客体里能看到这条提示，就说明插件确实进了客体进程。
    NSString *hintScope = [self lcnpIsGuestProcess] ? @"guest" : @"host";
    NSString *hintKey =
        [NSString stringWithFormat:@"%@homeSwipeHintShown.%@", LCNPDefaultsPrefix, hintScope];
    if (defaults != nil && ![defaults boolForKey:hintKey]) {
        [defaults setBool:YES forKey:hintKey];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            LCNPMultitaskGesture *s = weakSelf;
            if (s == nil || s.hintShown || !s.toastLabel.hidden) return;
            s.hintShown = YES;
            [s lcnpShowToast:@"右边缘左滑回桌面 · 按住停顿打开多任务"];
        });
    }
}

- (void)lcnpLayout {
    if (!self.rootView || !self.hotView || !self.toastLabel) return;
    CGRect b = self.rootView.bounds;
    CGFloat W = b.size.width, H = b.size.height;
    if (W < 1.0 || H < 1.0) return;

    // 热区只占最右一条；右侧多给一点，贴边起手不丢触摸。
    self.hotView.frame = CGRectMake(W - kLCNPHotWidth, 0,
                                    kLCNPHotWidth + kLCNPEdgeBleed, H);
    CGFloat tw = MIN(320.0, W - 40.0);
    self.toastLabel.frame = CGRectMake((W - tw) / 2.0, H - 130.0, tw, 34.0);
}

- (void)lcnpInstallGestures {
    UIView *hot = self.hotView;
    if (!hot) return;

    UIScreenEdgePanGestureRecognizer *edgePan =
        [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(lcnpHandleSwipe:)];
    edgePan.edges = UIRectEdgeRight;
    edgePan.maximumNumberOfTouches = 1;
    edgePan.cancelsTouchesInView = NO;
    edgePan.delegate = self;
    [hot addGestureRecognizer:edgePan];
    self.edgePan = edgePan;

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(lcnpHandleSwipe:)];
    pan.maximumNumberOfTouches = 1;
    pan.cancelsTouchesInView = NO;
    pan.delegate = self;
    [hot addGestureRecognizer:pan];
    self.pan = pan;
}

- (void)lcnpAttachRecognizersToView:(UIView *)view {
    if (view == nil) return;
    UIScreenEdgePanGestureRecognizer *edgePan =
        [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self
                                                          action:@selector(lcnpHandleSwipe:)];
    edgePan.edges = UIRectEdgeRight;
    edgePan.maximumNumberOfTouches = 1;
    edgePan.cancelsTouchesInView = NO;
    edgePan.delegate = self;
    [view addGestureRecognizer:edgePan];
    // 只加屏幕边缘识别器：挂在业务视图上时冲突面最小，
    // 普通 pan 留在独立热区窗口里，不影响桌面翻页/滚动。
    NSLog(@"[LCNPSwipe] attached to %@", NSStringFromClass([view class]));
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (![g isKindOfClass:[UIPanGestureRecognizer class]]) return YES;
    UIView *view = g.view;
    if (view == nil) return NO;
    if (g.numberOfTouches > 1) return NO;
    // 独立热区窗口：整个 hot 视图就是接收区。
    // 挂在桌面/客体 rootView 上的备份识别器：只认最右 kLCNPHotWidth 起手。
    if (view != self.hotView) {
        CGPoint p = [g locationInView:view];
        if (view.bounds.size.width < 80.0) return NO;
        if (p.x < view.bounds.size.width - kLCNPHotWidth) return NO;
    }
    return YES;
}

#pragma mark - 触发

- (void)lcnpHandleSwipe:(UIPanGestureRecognizer *)g {
    UIView *coord = g.view ?: self.hotView;
    CGPoint t = [g translationInView:coord];
    CGPoint v = [g velocityInView:coord];

    if (g.state == UIGestureRecognizerStateBegan) {
        if (self.activeRecognizer != nil && self.activeRecognizer != g) return;
        self.activeRecognizer = g;
        self.fired = NO;
        self.armed = NO;
        self.holdToken += 1;                        // 取消上一次残留的停顿计时
        return;
    }
    if (self.activeRecognizer != g) return;         // 另一个识别器接管了，忽略

    if (g.state == UIGestureRecognizerStateChanged) {
        if (self.fired) return;
        if (fabs(t.x) < fabs(t.y) * 1.15) return;   // 跑偏成竖向，不认

        if (!self.armed) {
            BOOL crossed = (t.x <= -kLCNPTriggerDistance) ||
                           (t.x <= -kLCNPQuickDistance && v.x <= -kLCNPQuickVelocity);
            if (!crossed) return;
            self.armed = YES;
            NSLog(@"[LCNPSwipe] armed dx=%.1f vx=%.1f", t.x, v.x);
            // 越过阈值后不立即动作：按住 → 多任务；松手 → 回主页。
            [self lcnpScheduleSwitcherHold];
        }
        return;
    }

    if (g.state == UIGestureRecognizerStateEnded ||
        g.state == UIGestureRecognizerStateCancelled ||
        g.state == UIGestureRecognizerStateFailed) {
        self.activeRecognizer = nil;
        self.holdToken += 1;                        // 松手即取消停顿计时
        BOOL wasArmed = self.armed;
        self.armed = NO;
        if (self.fired) return;                     // 多任务已在按住时打开
        if (g.state == UIGestureRecognizerStateEnded &&
            (wasArmed ||
             (t.x <= -kLCNPReleaseDistance &&
              v.x <= -kLCNPReleaseVelocity &&
              fabs(t.x) >= fabs(t.y) * 1.15))) {
            self.fired = YES;
            NSLog(@"[LCNPSwipe] go home dx=%.1f vx=%.1f", t.x, v.x);
            [self lcnpGoHome];
        }
    }
}

/// 越过阈值后继续按住 kLCNPHoldDelay 秒 → 打开多任务（像 iOS 上滑后停顿）。
- (void)lcnpScheduleSwitcherHold {
    self.holdToken += 1;
    NSInteger token = self.holdToken;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLCNPHoldDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (self == nil || self.holdToken != token || self.fired) return;
        self.fired = YES;
        NSLog(@"[LCNPSwipe] hold fired -> switcher");
        [self lcnpFire];
    });
}

/// 右边缘左滑松手：回到插件主页。
- (void)lcnpGoHome {
    if (self.busy) return;
    // 客体（运行中的应用）里：宿主窗口已经被盖住，走客体的返回链路。
    if ([self lcnpIsGuestProcess]) {
        [self lcnpGuestReturnHomeRequestingSwitcher:NO];
        return;
    }
    self.busy = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLCNPCooldown * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ weakSelf.busy = NO; });

    @try {
        UIImpactFeedbackGenerator *gen =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [gen prepare];
        [gen impactOccurred];
    } @catch (NSException *exception) {
    }

    BOOL handled = NO;
    @try {
        LCNPGuestManager *manager = [LCNPGuestManager sharedManager];
        if ([manager isAppSwitcherPresented]) {
            [manager dismissAppSwitcher];
            handled = YES;
        } else {
            // 手势要跟手：用去掉 0.42s 弹簧缩放的快路径，失败再退完整版。
            handled = [manager returnVisibleGuestToDesktopFastForSwipe];
            if (!handled) {
                handled = [manager returnVisibleGuestToDesktop];
            }
        }
    } @catch (NSException *exception) {
        NSLog(@"[LCNPSwipe] go home failed: %@", exception);
    }
    if (!handled) {
        @try {
            [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
        } @catch (NSException *exception) {
            NSLog(@"[LCNPSwipe] show desktop failed: %@", exception);
        }
    }
}

/// 客体进程里：回宿主桌面；需要多任务就留个标记，宿主回前台时自己打开。
- (void)lcnpGuestReturnHomeRequestingSwitcher:(BOOL)switcher {
    self.busy = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLCNPCooldown * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ weakSelf.busy = NO; });

    @try {
        UIImpactFeedbackGenerator *gen =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [gen prepare];
        [gen impactOccurred];
    } @catch (NSException *exception) {}

    if (switcher) {
        // 原地开：客体跑在宿主窗口里时，切换器窗口（StatusBar+1）本来就盖
        // 得住客体界面，直接开即可 —— 先回桌面再开要多走一次窗口切换，画
        // 面会闪一下桌面，用户看到的"手势卡"有一部分就来自这段绕路。
        // 卡片里也还是活着的客体，更接近 iOS 的手感。
        @try {
            LCNPGuestManager *manager = [LCNPGuestManager sharedManager];
            if ([manager presentAppSwitcher]) {
                NSLog(@"[LCNPSwipe] guest return: switcher opened in place");
                return;
            }
        } @catch (NSException *exception) {
            NSLog(@"[LCNPSwipe] in-place switcher failed: %@", exception);
        }
        @try {
            NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
            [defaults setBool:YES forKey:kLCNPPendingSwitcherKey];
            [defaults synchronize];
        } @catch (NSException *exception) {}
    }
    NSLog(@"[LCNPSwipe] guest return home, ask switcher=%d", switcher);

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BOOL handled = NO;
        @try {
            // 同一进程里（LC 把客体跑在宿主窗口里）优先走插件自己的收客体
            // 快路径：桌面瞬显 + 立即最小化，不经 LC 原生切回，手势最跟手。
            handled = [[LCNPGuestManager sharedManager] returnVisibleGuestToDesktopFastForSwipe];
        } @catch (NSException *exception) {}
        if (!handled) {
            @try { handled = [[LCNPGuestManager sharedManager] classicReturnHomeFastForSwipe]; } @catch (NSException *exception) {}
        }
        if (!handled) {
            @try { [LCNPEnv returnToHostHome]; } @catch (NSException *exception) {}
        }
        NSLog(@"[LCNPSwipe] guest return handled=%d", handled);
    });
}

- (void)lcnpFire {
    if (self.busy) return;
    // 切换器已经开着时，再按住等于"收起切换器"，别去回桌面再开一遍。
    @try {
        LCNPGuestManager *manager = [LCNPGuestManager sharedManager];
        if ([manager isAppSwitcherPresented]) {
            [manager dismissAppSwitcher];
            return;
        }
    } @catch (NSException *exception) {}
    // 客体里：先回宿主桌面，并让宿主回前台后打开多任务。
    if ([self lcnpIsGuestProcess]) {
        [self lcnpGuestReturnHomeRequestingSwitcher:YES];
        return;
    }
    self.busy = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLCNPCooldown * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ weakSelf.busy = NO; });

    @try {
        UIImpactFeedbackGenerator *gen =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [gen prepare];
        [gen impactOccurred];
    } @catch (NSException *exception) {
    }

    BOOL opened = NO;
    @try {
        LCNPGuestManager *manager = [LCNPGuestManager sharedManager];
        if ([manager isAppSwitcherPresented]) {
            NSLog(@"[LCNPSwipe] switcher already presented, ignore");
            return;
        }
        opened = [manager presentAppSwitcher];
    } @catch (NSException *exception) {
        NSLog(@"[LCNPSwipe] present failed: %@", exception);
        opened = NO;
    }
    if (!opened) {
        // 没卡片可给（桌面刚好在切换/无客体）：至少把人送回桌面，
        // 别让手势看起来"按了没反应"。
        @try { [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall]; } @catch (NSException *exception) {}
    }
}

#pragma mark - 提示

- (void)lcnpShowToast:(NSString *)text {
    if (text.length == 0 || self.toastLabel == nil) return;
    UILabel *label = self.toastLabel;
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(lcnpHideToast)
                                               object:nil];
    label.text = text;
    label.hidden = NO;
    [self.rootView bringSubviewToFront:label];
    [UIView animateWithDuration:0.16 animations:^{ label.alpha = 1.0; }];
    [self performSelector:@selector(lcnpHideToast)
               withObject:nil
               afterDelay:kLCNPToastLife];
}

- (void)lcnpHideToast {
    UILabel *label = self.toastLabel;
    if (label == nil) return;
    [UIView animateWithDuration:0.24
                     animations:^{ label.alpha = 0.0; }
                     completion:^(BOOL finished) {
        if (label.alpha <= 0.01) label.hidden = YES;
    }];
}

@end
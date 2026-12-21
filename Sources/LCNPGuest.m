// LCNPGuest.m
// LC原生插件（LC-iOSNative）v1
// 关闭/回桌面：多任务客体底部上滑手势 + home 指示条、经典客体 home 条。
// 私有类与方法全部运行时防御调用，失败降级，绝不崩宿主/客体。

#import "LCNPGuest.h"
#import "LCNPDesktop.h"
#import "LCNPSettings.h"
#import <objc/runtime.h>
#include <pthread.h>
#include <stdlib.h>
#import <QuartzCore/QuartzCore.h>

static const void *LCNPGuestStateKey = &LCNPGuestStateKey;

// 上滑触发带：距屏幕/客体底边 0~72pt，含最底边。靠根 VC 类包裹
// preferredScreenEdgesDeferringSystemGestures 让系统把第一次底部上滑
// 延后给插件（见下方包裹逻辑），触发带因此从最底边起算；
// 第二次上滑仍是系统手势回 iOS 桌面，这是延后机制本身的语义。
static const CGFloat LCNPHomeGestureBandMinDistance = 0.0;
static const CGFloat LCNPHomeGestureBandMaxDistance = 72.0;

#pragma mark - 延后门控缓存与包裹重入守卫（启动闪退修复）

// 门控只在轮询（pollTick / classicPollTick -> installGestureDeferralIfNeeded）
// 里算好写进缓存：算门控要读 defaults、遍历客体、查视图可见性，这些绝不能
// 发生在系统查询 preferredScreenEdges... 的当口——系统可能在启动早期、
// 视图还没 load 完时就查，查询里再遍历客体/loadView/读 defaults 容易
// 触发重入或踩到未就绪状态导致启动闪退。wrapper 与经典 home 条 VC
// 只读这个缓存，不做任何遍历与 defaults 读取。
// 缓存初值 NO：首轮轮询算好之前系统查到的是不延后，安全降级。
// 普通静态 BOOL：只在主线程轮询里写、UIKit 系统查询（主线程）里读。
// 不用 _Atomic/_Thread_local，彻底排除 dylib 里 TLS 原子变量的装载疑点。
static BOOL LCNPDeferralGateCache = NO;

static BOOL LCNPDeferralGateCached(void) {
    return LCNPDeferralGateCache;
}

static void LCNPSetDeferralGateCache(BOOL gate) {
    LCNPDeferralGateCache = gate;
}

// 同对象同 selector 重入守卫：用 pthread_key 存每线程守卫栈，不用
// _Thread_local。原 IMP 内部若再调回同一 selector（例如调 super 时
// super 已被包裹、或框架内部转发成环），第二次进入直接返回默认值
// 断环，防栈溢出硬崩（@try 救不了栈溢出）。只比指针不持有对象；
// 不同对象/不同 selector 的正常嵌套查询不受影响。栈满同样回默认值。
// pthread_key 建不出来/内存分配失败时守卫降级为直接放行（根 VC 单类
// 包裹本身已无 super 成环路径，守卫只是第二道保险）。
#define LCNPWrapperGuardMaxDepth 32
typedef struct {
    const void *object;
    SEL selector;
} LCNPWrapperGuardEntry;
typedef struct {
    LCNPWrapperGuardEntry entries[LCNPWrapperGuardMaxDepth];
    NSUInteger depth;
} LCNPWrapperGuardState;

static pthread_key_t LCNPWrapperGuardKey;
static pthread_once_t LCNPWrapperGuardOnce = PTHREAD_ONCE_INIT;
static BOOL LCNPWrapperGuardKeyReady = NO;

static void LCNPWrapperGuardMakeKey(void) {
    LCNPWrapperGuardKeyReady =
        pthread_key_create(&LCNPWrapperGuardKey, free) == 0;
}

static LCNPWrapperGuardState *LCNPWrapperGuardStateForThread(void) {
    pthread_once(&LCNPWrapperGuardOnce, LCNPWrapperGuardMakeKey);
    if (!LCNPWrapperGuardKeyReady) {
        return NULL;
    }
    LCNPWrapperGuardState *state =
        (LCNPWrapperGuardState *)pthread_getspecific(LCNPWrapperGuardKey);
    if (state == NULL) {
        state = (LCNPWrapperGuardState *)calloc(1, sizeof(*state));
        if (state == NULL ||
            pthread_setspecific(LCNPWrapperGuardKey, state) != 0) {
            free(state);
            return NULL;
        }
    }
    return state;
}

static BOOL LCNPWrapperGuardEnter(id object, SEL selector) {
    LCNPWrapperGuardState *state = LCNPWrapperGuardStateForThread();
    if (state == NULL) {
        return YES; // 守卫不可用时放行，靠根 VC 单类包裹防环。
    }
    for (NSUInteger i = 0; i < state->depth; i++) {
        if (state->entries[i].object == (__bridge const void *)object &&
            state->entries[i].selector == selector) {
            return NO; // 重入：调用方直接返回默认值断环。
        }
    }
    if (state->depth >= LCNPWrapperGuardMaxDepth) {
        return NO;
    }
    state->entries[state->depth].object = (__bridge const void *)object;
    state->entries[state->depth].selector = selector;
    state->depth++;
    return YES;
}

static void LCNPWrapperGuardExit(void) {
    LCNPWrapperGuardState *state = LCNPWrapperGuardStateForThread();
    if (state != NULL && state->depth > 0) {
        state->depth--;
    }
}

// home 条双色样式：白填充在深色底可见，粗深色描边+阴影在浅色底
// （多数应用白色底栏）也可见。旧版白条+0.5pt 浅描边在浅底几乎看不见。
static void LCNPStyleHomeIndicator(UIView *indicator) {
    indicator.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.95];
    indicator.layer.cornerRadius = 3.0;
    indicator.layer.borderWidth = 1.5;
    indicator.layer.borderColor =
        [UIColor colorWithWhite:0.0 alpha:0.65].CGColor;
    indicator.layer.shadowColor = [UIColor blackColor].CGColor;
    indicator.layer.shadowOpacity = 0.45;
    indicator.layer.shadowRadius = 4.0;
    indicator.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    indicator.layer.zPosition = 10000.0;
    indicator.alpha = 1.0;
    indicator.hidden = NO;
    indicator.userInteractionEnabled = NO;
}

#pragma mark - 客体状态

@interface LCNPGuestState : NSObject
@property (nonatomic, weak) UIView *guestView;
@property (nonatomic, weak) UIViewController *guestViewController;
@property (nonatomic, strong) UIView *homeIndicator;
@property (nonatomic, strong) UIPanGestureRecognizer *panGesture;
@property (nonatomic, strong) UITapGestureRecognizer *doubleTapGesture;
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
    // 窗口高 72pt 贴底边：距底边 0~72pt 的带区才接触摸（含最底边，
    // 靠系统手势延后把第一次上滑给插件），带外穿透给客体。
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
// 注意本窗口不是 key window（不抢客体键盘），系统查的是客体 key window
// 根 VC 链——那条链由 LCNPGuestManager 包裹根 VC 类，这里只是本窗口自己的声明。
// 系统查询只读轮询算好的门控缓存，不读 defaults（见上方缓存说明）。
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return LCNPDeferralGateCached() ? UIRectEdgeBottom : UIRectEdgeNone;
}

- (UIViewController *)childForScreenEdgesDeferringSystemGestures {
    // 不转给子 VC，避免延后被子 VC 的默认 None 稀释。
    return nil;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    return LCNPDeferralGateCached();
}

- (UIViewController *)childForHomeIndicatorAutoHidden {
    return nil;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
    [self setNeedsUpdateOfHomeIndicatorAutoHidden];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    self.homeIndicator = [[UIView alloc] initWithFrame:CGRectZero];
    LCNPStyleHomeIndicator(self.homeIndicator);
    [self.view addSubview:self.homeIndicator];

    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handlePan:)];
    pan.delegate = self;
    pan.cancelsTouchesInView = NO;
    pan.delaysTouchesBegan = NO;
    [self.view addGestureRecognizer:pan];

    // 兜底：双击 home 条回桌面。窗口 hitTest 已把触摸限定在底部中央
    // 带区，不挡客体其他区域点击；系统不采纳延后时靠它回桌面。
    UITapGestureRecognizer *doubleTap =
        [[UITapGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handleDoubleTap:)];
    doubleTap.numberOfTapsRequired = 2;
    doubleTap.delegate = self;
    doubleTap.cancelsTouchesInView = NO;
    doubleTap.delaysTouchesBegan = NO;
    [self.view addGestureRecognizer:doubleTap];
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateRecognized &&
        self.onSwipeUp != nil) {
        self.onSwipeUp();
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    // 旋转时把 home 条窗口重新贴到底部。
    UIWindow *window = self.view.window;
    UIWindowScene *scene = window.windowScene;
    if (scene != nil) {
        CGRect screenBounds = scene.coordinateSpace.bounds;
        // 触摸窗口高 72pt 覆盖触发带；home 条视觉位置仍在距底边 13pt 处不变。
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
    LCNPStyleHomeIndicator(self.homeIndicator);
    self.homeIndicator.frame = CGRectMake(
        (CGRectGetWidth(self.view.bounds) - width) / 2.0,
        CGRectGetHeight(self.view.bounds) - 13.0, width, 6.0);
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

#pragma mark - 悬浮球（玻璃圆球，点按回桌面）

// 只做一件事：进应用后点按回插件桌面（多任务 minimize / 经典回桌面），
// 没有悬浮菜单。桌面上不显示（已经在桌面），逃生回 LC 原生界面时也不显示。
// 默认关（设置里主动开才出现，不打扰）；位置贴边持久化，宿主与经典客体
// 读同一份插件 defaults。
static const CGFloat LCNPFloatingBallSize = 56.0;
static const CGFloat LCNPFloatingBallMargin = 8.0;

static CGRect LCNPFloatingBallFrameForBounds(CGRect bounds) {
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    NSInteger side = 1; // 0 左 / 1 右，默认右
    CGFloat yRatio = 0.62;
    @try {
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        id storedSide = [defaults objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.side"]];
        if ([storedSide isKindOfClass:[NSNumber class]]) {
            side = [(NSNumber *)storedSide integerValue] == 0 ? 0 : 1;
        }
        id storedRatio = [defaults objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.yRatio"]];
        if ([storedRatio isKindOfClass:[NSNumber class]]) {
            yRatio = [(NSNumber *)storedRatio doubleValue];
        }
    } @catch (NSException *exception) {
    }
    yRatio = MAX(0.12, MIN(yRatio, 0.88));
    CGFloat x = side == 0
        ? LCNPFloatingBallMargin
        : width - LCNPFloatingBallSize - LCNPFloatingBallMargin;
    CGFloat centerY = height * yRatio;
    CGFloat y = MAX(54.0, MIN(centerY - LCNPFloatingBallSize / 2.0,
                              MAX(54.0, height - LCNPFloatingBallSize - 54.0)));
    return CGRectMake(x, y, LCNPFloatingBallSize, LCNPFloatingBallSize);
}

static void LCNPSaveFloatingBallPosition(NSInteger side, CGFloat yRatio) {
    @try {
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setInteger:side
                      forKey:[LCNPDefaultsPrefix
                          stringByAppendingString:@"floatingBall.side"]];
        [defaults setDouble:MAX(0.12, MIN(yRatio, 0.88))
                     forKey:[LCNPDefaultsPrefix
                         stringByAppendingString:@"floatingBall.yRatio"]];
        [defaults synchronize];
    } @catch (NSException *exception) {
        // 位置存不下不崩，下次回默认右侧。
    }
}

@interface LCNPFloatingBallViewController : UIViewController
@property (nonatomic, copy) void (^onTap)(void);
- (void)resetIdleFade;
@end

@interface LCNPFloatingBallViewController ()
@property (nonatomic, strong) UIVisualEffectView *glassView;
@property (nonatomic, assign) CGPoint touchStartPoint;
@property (nonatomic, assign) CGPoint lastTouchPoint;
@property (nonatomic, assign) NSTimeInterval touchStartTime;
@property (nonatomic, assign) BOOL draggingBall;
@end

@implementation LCNPFloatingBallViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.view.isAccessibilityElement = YES;
    self.view.accessibilityTraits = UIAccessibilityTraitButton;
    self.view.accessibilityLabel = @"回桌面";

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:
        UIBlurEffectStyleSystemUltraThinMaterial];
    self.glassView = [[UIVisualEffectView alloc] initWithEffect:blur];
    self.glassView.userInteractionEnabled = NO;
    self.glassView.clipsToBounds = YES;
    self.glassView.layer.borderWidth = 0.5;
    self.glassView.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
    self.glassView.layer.shadowColor = [UIColor blackColor].CGColor;
    self.glassView.layer.shadowOpacity = 0.28;
    self.glassView.layer.shadowRadius = 10.0;
    self.glassView.layer.shadowOffset = CGSizeMake(0.0, 4.0);
    [self.view addSubview:self.glassView];

    UIImageView *iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    iconView.userInteractionEnabled = NO;
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:22.0
                                                            weight:UIImageSymbolWeightSemibold];
        iconView.image = [UIImage systemImageNamed:@"house.fill"
                                 withConfiguration:configuration];
    }
    iconView.tintColor = [UIColor labelColor];
    iconView.tag = 1001;
    [self.glassView.contentView addSubview:iconView];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect ballFrame = CGRectInset(self.view.bounds, 2.0, 2.0);
    self.glassView.frame = ballFrame;
    self.glassView.layer.cornerRadius = CGRectGetWidth(ballFrame) / 2.0;
    UIView *iconView = [self.glassView.contentView viewWithTag:1001];
    CGFloat iconSide = 26.0;
    iconView.frame = CGRectMake(
        (CGRectGetWidth(ballFrame) - iconSide) / 2.0,
        (CGRectGetHeight(ballFrame) - iconSide) / 2.0, iconSide, iconSide);
}

/// 闲置弱化：停一会儿半透明，不挡客体内容；一碰恢复。
- (void)resetIdleFade {
    [NSObject cancelPreviousPerformRequestsWithTarget:self
                                             selector:@selector(idleFade)
                                               object:nil];
    self.view.alpha = 0.95;
    [self performSelector:@selector(idleFade)
               withObject:nil
               afterDelay:2.5];
}

- (void)idleFade {
    [UIView animateWithDuration:0.35 animations:^{
        self.view.alpha = 0.45;
    }];
}

- (CGPoint)screenPointForTouch:(UITouch *)touch {
    CGPoint point = [touch locationInView:nil];
    UIWindow *window = self.view.window;
    if (window != nil) {
        point.x += CGRectGetMinX(window.frame);
        point.y += CGRectGetMinY(window.frame);
    }
    return point;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    if (touch == nil) {
        return;
    }
    [self resetIdleFade];
    self.touchStartPoint = [self screenPointForTouch:touch];
    self.lastTouchPoint = self.touchStartPoint;
    self.touchStartTime = [NSDate timeIntervalSinceReferenceDate];
    self.draggingBall = NO;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    UIWindow *window = self.view.window;
    if (touch == nil || window == nil) {
        return;
    }
    CGPoint point = [self screenPointForTouch:touch];
    if (hypot(point.x - self.touchStartPoint.x,
              point.y - self.touchStartPoint.y) > 8.0) {
        self.draggingBall = YES;
    }
    if (self.draggingBall) {
        CGRect frame = window.frame;
        frame.origin.x += point.x - self.lastTouchPoint.x;
        frame.origin.y += point.y - self.lastTouchPoint.y;
        CGRect bounds = window.windowScene.coordinateSpace.bounds;
        frame.origin.x = MAX(0.0, MIN(frame.origin.x,
            MAX(0.0, CGRectGetWidth(bounds) - CGRectGetWidth(frame))));
        frame.origin.y = MAX(44.0, MIN(frame.origin.y,
            MAX(44.0, CGRectGetHeight(bounds) - CGRectGetHeight(frame) - 44.0)));
        window.frame = frame;
    }
    self.lastTouchPoint = point;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    UIWindow *window = self.view.window;
    if (self.draggingBall && window != nil) {
        // 松手贴最近的边，位置持久化（宿主/经典客体共用）。
        CGRect bounds = window.windowScene.coordinateSpace.bounds;
        CGFloat width = CGRectGetWidth(bounds);
        CGFloat height = CGRectGetHeight(bounds);
        NSInteger side = CGRectGetMidX(window.frame) < width / 2.0 ? 0 : 1;
        CGRect frame = window.frame;
        frame.origin.x = side == 0
            ? LCNPFloatingBallMargin
            : width - CGRectGetWidth(frame) - LCNPFloatingBallMargin;
        CGFloat yRatio = height > 0 ? CGRectGetMidY(frame) / height : 0.62;
        [UIView animateWithDuration:0.32
                              delay:0.0
             usingSpringWithDamping:0.82
              initialSpringVelocity:0.2
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            window.frame = frame;
        } completion:nil];
        LCNPSaveFloatingBallPosition(side, yRatio);
    } else if (!self.draggingBall &&
               [NSDate timeIntervalSinceReferenceDate] - self.touchStartTime < 0.5 &&
               self.onTap != nil) {
        if (@available(iOS 10.0, *)) {
            UIImpactFeedbackGenerator *feedback =
                [[UIImpactFeedbackGenerator alloc]
                    initWithStyle:UIImpactFeedbackStyleLight];
            [feedback impactOccurred];
        }
        self.onTap();
    }
    self.draggingBall = NO;
    [self resetIdleFade];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    self.draggingBall = NO;
    [self resetIdleFade];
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
@property (nonatomic, strong) NSTimer *classicPollTimer;
@property (nonatomic, strong) UIWindow *floatingBallWindow;
@property (nonatomic, strong) NSHashTable<UIViewController *> *notifiedViewControllers;
@property (nonatomic, assign) BOOL lastDeferralGate;
@property (nonatomic, assign) BOOL hasLastDeferralGate;
- (void)dismissStateToDesktop:(LCNPGuestState *)state;
- (void)springBackState:(LCNPGuestState *)state;
- (void)syncDesktopAfterGuestRemoval;
- (void)classicReturnHome;
- (void)handleClassicDidBecomeActive;
// 只在轮询里调用：算门控并写缓存，wrapper 不许直接调。
- (BOOL)computeDeferralGateActive;
- (void)installGestureDeferralIfNeeded;
- (void)classicPollTick;
- (void)syncFloatingBallVisibility;
- (void)handleFloatingBallTap;
@end

#pragma mark - 系统手势延后根 VC 类包裹

// v1 没被系统采纳的根因（按可能性排序）：
// 1) 旧实现只注入各窗口根 VC 类、且该类已重写时直接跳过——LC 根 VC 是
//    SwiftUI UIHostingController，框架类很可能已重写，注入根本没发生；
// 2) childForScreenEdgesDeferringSystemGestures 转给子 VC，子 VC 默认
//    返回 None，根 VC 的延后被稀释；
// 3) 门控靠 isGuestViewVisible 判定，客体在前台但判定失败时门控为关；
// 4) setNeedsUpdate 只发给根 VC、且仅注入当轮/门控变化时，系统缓存旧值；
// 5) 桌面窗口非 key（进客体后 key 在 LC 原生窗口），桌面 VC 的延后查不到，
//    经典 home 条窗口非 key 同理。
// 修法（最稳版）：只包裹各窗口 root VC 的具体类（key window 优先），
// 绝不包 UIViewController 基类、绝不下钻 child/presented 全链——
// 运行 #7 仍打开就闪退，全链包裹嫌疑最大，先收窄到根类隔离。
// 门控开时 preferred 返回 Bottom、childFor 返回 nil（不转发稀释）、
// home 指示条自动隐藏；门控关时调用保存的原 IMP，行为与未包裹
// 一致。每类原 IMP 只存一份（LCNPOriginalIMPs 按类+selector 记录），
// 已包类不重复包；子类继承到包裹实现时不重复包，防递归。

static NSMutableDictionary<NSString *, NSValue *> *LCNPOriginalIMPs(void) {
    static NSMutableDictionary<NSString *, NSValue *> *imps = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        imps = [NSMutableDictionary dictionary];
    });
    return imps;
}

static NSString *LCNPWrapKey(Class cls, SEL selector) {
    return [NSString stringWithFormat:@"%p|%@",
                                      (void *)cls,
                                      NSStringFromSelector(selector)];
}

// 沿父类链找保存的原 IMP：子类继承包裹实现时，条目存在父类名下。
static IMP LCNPOriginalIMPFor(id object, SEL selector, IMP wrapper) {
    @try {
        NSMutableDictionary<NSString *, NSValue *> *imps = LCNPOriginalIMPs();
        Class cls = [object class];
        while (cls != Nil) {
            NSValue *value = nil;
            @synchronized (imps) {
                value = imps[LCNPWrapKey(cls, selector)];
            }
            if (value != nil) {
                IMP original = (IMP)[value pointerValue];
                if (original != NULL && original != wrapper) {
                    return original;
                }
            }
            cls = class_getSuperclass(cls);
        }
    } @catch (NSException *exception) {
        // 查找异常按无原实现处理，调用方回退到 UIViewController 默认值。
    }
    return NULL;
}

// 四个 wrapper 统一纪律：先过重入守卫（重入/栈满直接回默认值断环），
// 再只读门控缓存；门控关才调保存的原 IMP，原 IMP 抛异常也回默认值，
// 守卫在 @finally 里退出。系统查询当口不遍历客体、不 loadView、
// 不读 defaults——那些只发生在轮询算门控时。
static UIRectEdge LCNPWrappedPreferredScreenEdges(id self, SEL _cmd) {
    if (!LCNPWrapperGuardEnter(self, _cmd)) {
        return UIRectEdgeNone;
    }
    @try {
        if (LCNPDeferralGateCached()) {
            return UIRectEdgeBottom;
        }
        IMP original = LCNPOriginalIMPFor(
            self, _cmd, (IMP)LCNPWrappedPreferredScreenEdges);
        if (original != NULL) {
            return ((UIRectEdge (*)(id, SEL))original)(self, _cmd);
        }
        return UIRectEdgeNone;
    } @catch (NSException *exception) {
        return UIRectEdgeNone;
    } @finally {
        LCNPWrapperGuardExit();
    }
}

static UIViewController *LCNPWrappedChildForScreenEdges(id self, SEL _cmd) {
    if (!LCNPWrapperGuardEnter(self, _cmd)) {
        return nil;
    }
    @try {
        if (LCNPDeferralGateCached()) {
            return nil; // 不转给子 VC，系统直接采纳本 VC 的 Bottom。
        }
        IMP original = LCNPOriginalIMPFor(
            self, _cmd, (IMP)LCNPWrappedChildForScreenEdges);
        if (original != NULL) {
            return ((UIViewController * (*)(id, SEL))original)(self, _cmd);
        }
        return nil;
    } @catch (NSException *exception) {
        return nil;
    } @finally {
        LCNPWrapperGuardExit();
    }
}

static BOOL LCNPWrappedPrefersHomeIndicatorAutoHidden(id self, SEL _cmd) {
    if (!LCNPWrapperGuardEnter(self, _cmd)) {
        return NO;
    }
    @try {
        if (LCNPDeferralGateCached()) {
            return YES; // 隐藏系统 home 条，只留插件自己的双色 home 条。
        }
        IMP original = LCNPOriginalIMPFor(
            self, _cmd, (IMP)LCNPWrappedPrefersHomeIndicatorAutoHidden);
        if (original != NULL) {
            return ((BOOL (*)(id, SEL))original)(self, _cmd);
        }
        return NO;
    } @catch (NSException *exception) {
        return NO;
    } @finally {
        LCNPWrapperGuardExit();
    }
}

static UIViewController *LCNPWrappedChildForHomeIndicator(id self, SEL _cmd) {
    if (!LCNPWrapperGuardEnter(self, _cmd)) {
        return nil;
    }
    @try {
        if (LCNPDeferralGateCached()) {
            return nil; // 同理不转发，避免 home 条隐藏被子 VC 稀释。
        }
        IMP original = LCNPOriginalIMPFor(
            self, _cmd, (IMP)LCNPWrappedChildForHomeIndicator);
        if (original != NULL) {
            return ((UIViewController * (*)(id, SEL))original)(self, _cmd);
        }
        return nil;
    } @catch (NSException *exception) {
        return nil;
    } @finally {
        LCNPWrapperGuardExit();
    }
}

// 包裹单类单方法，返回是否新包裹。已重写的类也包（保存其原 IMP，
// 门控关时原样调用），不再像 v1 那样跳过；LCNP 自己的类不包
// （已在类内直接实现同样语义）。
static BOOL LCNPWrapSelector(Class cls, SEL selector, IMP wrapper) {
    @try {
        // 绝不包 UIViewController 基类本身（包了等于全进程每个 VC 都
        // 中招，super 调用还会成环）；只包各窗口 root VC 的具体类。
        // 非 VC 类、LCNP 自己的类同样不包。
        if (cls == Nil || cls == [UIViewController class] ||
            ![cls isSubclassOfClass:[UIViewController class]] ||
            [NSStringFromClass(cls) hasPrefix:@"LCNP"]) {
            return NO;
        }
        NSMutableDictionary<NSString *, NSValue *> *imps = LCNPOriginalIMPs();
        NSString *key = LCNPWrapKey(cls, selector);
        @synchronized (imps) {
            if (imps[key] != nil) {
                return NO; // 已包裹，幂等。
            }
        }
        Method method = class_getInstanceMethod(cls, selector);
        if (method == NULL) {
            return NO;
        }
        IMP current = method_getImplementation(method);
        if (current == wrapper) {
            // 继承自已包裹的父类，不重复包（否则原 IMP 会指回包裹实现递归）。
            return NO;
        }
        BOOL definesMethod = NO;
        unsigned int methodCount = 0;
        Method *methods = class_copyMethodList(cls, &methodCount);
        for (unsigned int i = 0; i < methodCount; i++) {
            if (method_getName(methods[i]) == selector) {
                definesMethod = YES;
                break;
            }
        }
        if (methods != NULL) {
            free(methods);
        }
        // 先存原 IMP 再换实现，系统在中间查询也不会找不到原实现。
        @synchronized (imps) {
            if (imps[key] != nil) {
                return NO;
            }
            imps[key] = [NSValue valueWithPointer:(void *)current];
        }
        if (definesMethod) {
            method_setImplementation(method, wrapper);
        } else if (!class_addMethod(cls, selector, wrapper,
                                     method_getTypeEncoding(method) ?: "@@:")) {
            @synchronized (imps) {
                [imps removeObjectForKey:key];
            }
            return NO;
        }
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

static BOOL LCNPWrapViewControllerClass(Class cls) {
    BOOL wrapped = NO;
    wrapped = LCNPWrapSelector(
        cls, @selector(preferredScreenEdgesDeferringSystemGestures),
        (IMP)LCNPWrappedPreferredScreenEdges) || wrapped;
    wrapped = LCNPWrapSelector(
        cls, @selector(childForScreenEdgesDeferringSystemGestures),
        (IMP)LCNPWrappedChildForScreenEdges) || wrapped;
    wrapped = LCNPWrapSelector(
        cls, @selector(prefersHomeIndicatorAutoHidden),
        (IMP)LCNPWrappedPrefersHomeIndicatorAutoHidden) || wrapped;
    wrapped = LCNPWrapSelector(
        cls, @selector(childForHomeIndicatorAutoHidden),
        (IMP)LCNPWrappedChildForHomeIndicator) || wrapped;
    return wrapped;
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
        if (state.hiddenFallback) {
            continue;
        }
        // 上滑进行中客体仍算前台（门控不能中途关）；其余认客体视图
        // 或客体 VC 视图任一可见，避免单点判定偶发失败误关门控。
        // 只查已 load 的视图，未 load 不为查门控去 loadView。
        UIView *guestVCView = state.guestViewController.isViewLoaded
            ? state.guestViewController.view : nil;
        if (state.panning ||
            [self isGuestViewVisible:state.guestView] ||
            [self isGuestViewVisible:guestVCView]) {
            return YES;
        }
    }
    // 状态还没建好时直接发现一遍。
    if (self.states.count == 0) {
        for (UIViewController *viewController in [self discoverGuestViewControllers]) {
            UIView *loadedView = viewController.isViewLoaded
                ? viewController.view : nil;
            if ([self isGuestViewVisible:loadedView]) {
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

    if (![LCNPSettings closeGestureEnabled]) {
        // 关闭手势关着：只建状态（悬浮球点按回桌面要用），不装 home 条/手势。
        [state.homeIndicator removeFromSuperview];
        if (state.panGesture.view != nil) {
            [state.panGesture.view removeGestureRecognizer:state.panGesture];
        }
        if (state.doubleTapGesture.view != nil) {
            [state.doubleTapGesture.view
                removeGestureRecognizer:state.doubleTapGesture];
        }
        return;
    }
    if (state.homeIndicator == nil) {
        UIView *indicator = [[UIView alloc] initWithFrame:CGRectZero];
        indicator.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                                     UIViewAutoresizingFlexibleRightMargin |
                                     UIViewAutoresizingFlexibleTopMargin;
        state.homeIndicator = indicator;
    }
    // 每轮重申双色样式/alpha/zPosition：白条在浅色底栏上看不见是
    // 「进应用没有 home 条」的主因之一，zPosition 保证不被客体内容
    // 或 LC 后 bringSubviewToFront 的客体视图盖住。
    LCNPStyleHomeIndicator(state.homeIndicator);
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
    if (CGRectIsEmpty(guestFrameInHost)) {
        guestFrameInHost = indicatorHost.bounds;
    }
    // 贴客体底边居中，并钳制在宿主视图内，换算异常时也不飘出屏幕外。
    CGFloat hostWidth = CGRectGetWidth(indicatorHost.bounds);
    CGFloat hostHeight = CGRectGetHeight(indicatorHost.bounds);
    CGFloat indicatorX = CGRectGetMidX(guestFrameInHost) - indicatorWidth / 2.0;
    indicatorX = MAX(8.0, MIN(indicatorX,
                              MAX(8.0, hostWidth - indicatorWidth - 8.0)));
    CGFloat indicatorY = CGRectGetMaxY(guestFrameInHost) - 13.0;
    indicatorY = MAX(0.0, MIN(indicatorY, MAX(0.0, hostHeight - 6.0)));
    state.homeIndicator.frame = CGRectMake(indicatorX, indicatorY,
                                           indicatorWidth, 6.0);
    // 客体被最小化/降级隐藏时 home 条不能单独留在桌面上；
    // 客体在前台时每轮 bring 到最前 + zPosition 双保险。
    state.homeIndicator.hidden = state.hiddenFallback || guestView.hidden;
    if (!state.homeIndicator.hidden) {
        // zPosition 随客体在宿主中的层级排序，多窗口重叠时
        // 后面的客体 home 条不会盖住前面客体的内容。
        NSUInteger guestIndex = [indicatorHost.subviews indexOfObject:guestView];
        state.homeIndicator.layer.zPosition =
            10000.0 + (guestIndex == NSNotFound ? 0.0 : (CGFloat)guestIndex);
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
    if (state.doubleTapGesture == nil) {
        // 兜底：双击 home 条附近回桌面（系统不采纳延后时用）。
        // delegate 把生效区限定在客体底部中央带区，不挡客体其他点击；
        // cancelsTouchesInView=NO，客体自己仍收到触摸。
        UITapGestureRecognizer *doubleTap =
            [[UITapGestureRecognizer alloc] initWithTarget:self
                                                    action:@selector(handleGuestDoubleTap:)];
        doubleTap.numberOfTapsRequired = 2;
        doubleTap.delegate = self;
        doubleTap.cancelsTouchesInView = NO;
        doubleTap.delaysTouchesBegan = NO;
        state.doubleTapGesture = doubleTap;
    }
    if (state.doubleTapGesture.view != guestView) {
        [state.doubleTapGesture.view
            removeGestureRecognizer:state.doubleTapGesture];
        [guestView addGestureRecognizer:state.doubleTapGesture];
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
        @try {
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
        } @catch (NSException *exception) {
            // 轮询装不上不崩宿主，桌面仍可用。
            self.monitoring = NO;
        }
    });
}

- (void)pollTick {
    // 每步独立 @try：任一步抛异常不跳过其余步、不崩宿主，下一轮重试。
    @try {
        NSArray<UIViewController *> *guests = [self discoverGuestViewControllers];
        for (UIViewController *viewController in guests) {
            // 状态常建：关闭手势关着时 installState 只建状态不装 home 条，
            // 悬浮球点按回桌面仍能找到客体。
            @try {
                [self installStateForViewController:viewController];
            } @catch (NSException *exception) {
                // 单个客体状态装失败跳过。
            }
        }
    } @catch (NSException *exception) {
    }
    @try {
        [self cleanupDeadStates];
    } @catch (NSException *exception) {
    }
    @try {
        // 状态先建好再装延后：门控看「有客体状态存在」，顺序反了
        // 首轮门控为关、系统缓存 None，要等门控变化才重查。
        [self installGestureDeferralIfNeeded];
    } @catch (NSException *exception) {
    }
    @try {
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
    }
    @try {
        [self syncFloatingBallVisibility];
    } @catch (NSException *exception) {
    }
}

#pragma mark 系统手势延后（宿主多任务 + 经典客体根 VC 类包裹）

// 只在轮询（installGestureDeferralIfNeeded）里调用：这里读 defaults、
// 遍历客体查可见性，算完写进 LCNPDeferralGateCache 供 wrapper 只读。
- (BOOL)computeDeferralGateActive {
    @try {
        if (![LCNPSettings closeGestureEnabled]) {
            return NO;
        }
        if ([LCNPEnv isClassicGuestProcess]) {
            // 经典客体进程：门控只看关闭手势开关（回桌面路径已确认可用
            // 才建 home 条并调用包裹，见 classicPollTick）。
            return YES;
        }
        if (![LCNPEnv isHostProcess] || ![LCNPSettings desktopEnabled]) {
            return NO;
        }
        // 延后只在客体应用前台可见时开：桌面（含源/模块/设置页）、
        // 逃生回 LC 原生界面、客体已最小化/关闭时一律关，上滑走
        // iOS 系统手势直接回 iOS 桌面，不延后、不拦截。
        // 回到桌面后轮询当轮门控翻转，installGestureDeferralIfNeeded
        // 检测到 gateChanged 会通知各根 VC setNeedsUpdate 让系统重查。
        return [self hasVisibleGuestWindow];
    } @catch (NSException *exception) {
        return NO;
    }
}

- (void)installGestureDeferralIfNeeded {
#if LCNP_VARIANT == 3
    // C 完整关延后变体：彻底不包裹任何根 VC 类、不遍历窗口、
    // 不 setNeedsUpdate；门控缓存恒 NO，桌面/经典 home 条 VC
    // 自己的延后声明也随之返回 None/NO。其余完整功能照常。
    LCNPSetDeferralGateCache(NO);
    return;
#else
    @try {
        if ([LCNPEnv isLiveProcess] ||
            (![LCNPEnv isHostProcess] && ![LCNPEnv isClassicGuestProcess])) {
            LCNPSetDeferralGateCache(NO);
            return;
        }
        // 轮询当口先算门控写缓存：之后的包裹/setNeedsUpdate
        // 触发系统查询时，wrapper 读到的已是本轮新值。
        BOOL gate = [self computeDeferralGateActive];
        LCNPSetDeferralGateCache(gate);
        if (self.notifiedViewControllers == nil) {
            self.notifiedViewControllers =
                [NSHashTable weakObjectsHashTable];
        }
        NSMutableArray<UIWindow *> *windows =
            [[LCNPEnv allWindows] mutableCopy];
        UIWindow *keyWindow = [LCNPEnv currentKeyWindow];
        if (keyWindow != nil && [windows containsObject:keyWindow]) {
            [windows removeObject:keyWindow];
            [windows insertObject:keyWindow atIndex:0];
        }
        // 只收各窗口 root VC 本人（按指针去重），绝不下钻
        // child/presented 全链：全链包裹会包到 UIViewController
        // 基类与框架内部类，super 调用成环/稀释都出在那里。
        // 系统从根 VC 开始查，门控开时根 VC 的 childFor 返回 nil、
        // preferred 返回 Bottom，结果即由根 VC 决定，不需要全链。
        NSMutableArray<UIViewController *> *roots = [NSMutableArray array];
        NSMutableSet<NSValue *> *seen = [NSMutableSet set];
        for (UIWindow *window in windows) {
            @try {
                UIViewController *root = window.rootViewController;
                if (root == nil) {
                    continue;
                }
                NSValue *identity =
                    [NSValue valueWithPointer:(void *)root];
                if ([seen containsObject:identity]) {
                    continue;
                }
                [seen addObject:identity];
                [roots addObject:root];
            } @catch (NSException *exception) {
                // 单个窗口取根 VC 失败跳过，不影响其他窗口。
            }
        }
        // 门控关（桌面/回 LC 原生）时根本不改任何类：启动与桌面
        // 阶段零类改动，把闪退嫌疑与包裹彻底隔离。进客体门控开的
        // 当轮才包根类并 setNeedsUpdate，系统随即重查采纳 Bottom。
        BOOL newlyWrapped = NO;
        if (gate) {
            for (UIViewController *root in roots) {
                @try {
                    if (LCNPWrapViewControllerClass([root class])) {
                        newlyWrapped = YES;
                    }
                } @catch (NSException *exception) {
                    // 单个根类包裹失败跳过，下一轮再试。
                }
            }
        }
        BOOL gateChanged = !self.hasLastDeferralGate ||
                           gate != self.lastDeferralGate;
        self.hasLastDeferralGate = YES;
        self.lastDeferralGate = gate;
        for (UIViewController *root in roots) {
            BOOL isNewViewController =
                ![self.notifiedViewControllers containsObject:root];
            if (isNewViewController) {
                [self.notifiedViewControllers addObject:root];
            }
            BOOL isKeyRoot = keyWindow != nil &&
                root == keyWindow.rootViewController;
            if (!newlyWrapped && !gateChanged && !isNewViewController &&
                !isKeyRoot) {
                continue;
            }
            @try {
                [root setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
                [root setNeedsUpdateOfHomeIndicatorAutoHidden];
            } @catch (NSException *exception) {
                // 单个根 VC 通知失败不影响其他窗口。
            }
        }
    } @catch (NSException *exception) {
        // 包裹失败等下一轮轮询重试，绝不崩宿主/客体。
    }
#endif
}

#pragma mark 上滑手势

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UITapGestureRecognizer class]]) {
        // 双击兜底只在客体底部中央 home 条附近生效，不挡客体其他点击。
        UIView *guestView = gestureRecognizer.view;
        LCNPGuestState *state = [self stateForGuestView:guestView];
        if (guestView == nil || state == nil || state.hiddenFallback ||
            ![LCNPSettings closeGestureEnabled]) {
            return NO;
        }
        CGPoint location = [gestureRecognizer locationInView:guestView];
        CGFloat distanceFromBottom =
            CGRectGetHeight(guestView.bounds) - location.y;
        CGFloat centerX = CGRectGetWidth(guestView.bounds) / 2.0;
        return distanceFromBottom >= LCNPHomeGestureBandMinDistance &&
               distanceFromBottom <= LCNPHomeGestureBandMaxDistance &&
               fabs(location.x - centerX) <= 100.0;
    }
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
    // 起点须落在距客体底边 0~72pt 带区（含最底边，靠系统手势延后
    // 把第一次上滑给插件）；太靠上（>72pt）是客体自己的滚动，不接管。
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

- (void)handleGuestDoubleTap:(UITapGestureRecognizer *)recognizer {
    @try {
        if (recognizer.state != UIGestureRecognizerStateRecognized) {
            return;
        }
        UIView *guestView = recognizer.view;
        LCNPGuestState *state = [self stateForGuestView:guestView];
        if (state == nil || guestView == nil || state.hiddenFallback ||
            state.panning || ![LCNPSettings closeGestureEnabled]) {
            return;
        }
        state.panning = YES;
        state.originalTransform = guestView.transform;
        state.originalCornerRadius = guestView.layer.cornerRadius;
        state.originalClipsToBounds = guestView.clipsToBounds;
        state.originalAlpha = guestView.alpha;
        [self dismissStateToDesktop:state];
    } @catch (NSException *exception) {
        // 双击兜底失败不影响客体。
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
        [weakSelf syncFloatingBallVisibility];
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
        [strongSelf syncFloatingBallVisibility];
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

#pragma mark 悬浮球显隐与点按

- (void)refreshFloatingBall {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [self syncFloatingBallVisibility];
        } @catch (NSException *exception) {
        }
    });
}

- (BOOL)isFloatingBallWindow:(UIWindow *)window {
    return window != nil && window == self.floatingBallWindow;
}

/// 悬浮球该不该显示：开关开 + 桌面模块开 + 正在应用里。
/// 桌面上不显示；逃生回 LC 原生界面不显示；上滑/回桌面动画中不显示。
- (BOOL)shouldShowFloatingBall {
    @try {
        if (![LCNPSettings floatingBallEnabled] ||
            ![LCNPSettings desktopEnabled] ||
            [LCNPEnv isLiveProcess]) {
            return NO;
        }
        if ([LCNPEnv isClassicGuestProcess]) {
            return self.classicInstallRequested && !self.classicReturning &&
                   [LCNPEnv canReturnToHostHome];
        }
        if (![LCNPEnv isHostProcess] ||
            [[LCNPDesktopManager sharedManager] isHiddenToNativeInterface]) {
            return NO;
        }
        for (LCNPGuestState *state in self.states) {
            if (state.panning) {
                return NO;
            }
            if (!state.hiddenFallback &&
                [self isGuestViewVisible:state.guestView]) {
                return YES;
            }
        }
        return NO;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (void)syncFloatingBallVisibility {
    @try {
        if (![self shouldShowFloatingBall]) {
            self.floatingBallWindow.hidden = YES;
            return;
        }
        UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
        if (scene == nil ||
            scene.activationState != UISceneActivationStateForegroundActive) {
            self.floatingBallWindow.hidden = YES;
            return;
        }
        if (self.floatingBallWindow != nil &&
            self.floatingBallWindow.windowScene != scene) {
            self.floatingBallWindow.hidden = YES;
            self.floatingBallWindow = nil;
        }
        if (self.floatingBallWindow == nil) {
            UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
            window.frame = LCNPFloatingBallFrameForBounds(
                scene.coordinateSpace.bounds);
            // 高于经典 home 条（Alert+1），不抢 key（不挡客体键盘）。
            window.windowLevel = UIWindowLevelAlert + 2.0;
            window.backgroundColor = [UIColor clearColor];
            LCNPFloatingBallViewController *viewController =
                [[LCNPFloatingBallViewController alloc] init];
            __weak typeof(self) weakSelf = self;
            viewController.onTap = ^{
                [weakSelf handleFloatingBallTap];
            };
            window.rootViewController = viewController;
            self.floatingBallWindow = window;
        } else {
            // 旋转/尺寸变化后把球钳回贴边位置（按存的边与高度比例）。
            CGRect bounds = scene.coordinateSpace.bounds;
            CGRect desired = LCNPFloatingBallFrameForBounds(bounds);
            CGRect frame = self.floatingBallWindow.frame;
            frame.origin.x = desired.origin.x;
            frame.origin.y = MAX(44.0, MIN(frame.origin.y,
                MAX(44.0, CGRectGetHeight(bounds) -
                              CGRectGetHeight(frame) - 44.0)));
            self.floatingBallWindow.frame = frame;
        }
        BOOL wasHidden = self.floatingBallWindow.hidden;
        self.floatingBallWindow.hidden = NO;
        if (wasHidden &&
            [self.floatingBallWindow.rootViewController
                isKindOfClass:[LCNPFloatingBallViewController class]]) {
            [(LCNPFloatingBallViewController *)
                self.floatingBallWindow.rootViewController resetIdleFade];
        }
    } @catch (NSException *exception) {
        // 悬浮球显隐失败不影响客体/桌面。
    }
}

/// 点按悬浮球回桌面：多任务走 minimize 缩回图标，经典走回桌面路径，
/// 与上滑/双击 home 条同一套逻辑，只做回桌面这一件事。
- (void)handleFloatingBallTap {
    @try {
        if ([LCNPEnv isClassicGuestProcess]) {
            self.floatingBallWindow.hidden = YES;
            [self classicReturnHome];
            return;
        }
        LCNPGuestState *target = nil;
        for (LCNPGuestState *state in self.states) {
            if (!state.hiddenFallback && !state.panning &&
                [self isGuestViewVisible:state.guestView]) {
                target = state; // 取最后发现的可见客体（最上层近似）
            }
        }
        if (target == nil || target.guestView == nil) {
            [self syncFloatingBallVisibility];
            return;
        }
        self.floatingBallWindow.hidden = YES;
        target.panning = YES;
        target.originalTransform = target.guestView.transform;
        target.originalCornerRadius = target.guestView.layer.cornerRadius;
        target.originalClipsToBounds = target.guestView.clipsToBounds;
        target.originalAlpha = target.guestView.alpha;
        [self dismissStateToDesktop:target];
    } @catch (NSException *exception) {
        [self syncFloatingBallVisibility];
    }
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
            // 轮询重试（与宿主同为 0.8 秒）：v1 只靠 DidBecomeActive，
            // 但入口延迟 0.5 秒时客体可能已 active、或场景当时还不是
            // ForegroundActive，通知不会再来，home 条窗口永远建不起来
            // ——这是经典模式看不到 home 条的主因。轮询同时负责
            // 同步开关显隐、窗口层级/位置与根 VC 类包裹补注入。
            if (self.classicPollTimer == nil) {
                self.classicPollTimer =
                    [NSTimer scheduledTimerWithTimeInterval:0.8
                                                     target:self
                                                   selector:@selector(classicPollTick)
                                                   userInfo:nil
                                                    repeats:YES];
                [[NSRunLoop mainRunLoop] addTimer:self.classicPollTimer
                                          forMode:NSRunLoopCommonModes];
            }
            [self classicPollTick];
        } @catch (NSException *exception) {
            // home 条装不上不影响客体本身。
        }
    });
}

- (void)classicPollTick {
    @try {
        if (!self.classicInstallRequested) {
            return;
        }
        // 悬浮球与 home 条独立：关闭手势关着、球开着也要显隐跟上开关。
        [self syncFloatingBallVisibility];
        BOOL closeGestureEnabled = [LCNPSettings closeGestureEnabled];
        if (self.classicHomeWindow != nil) {
            // 已装：同步开关显隐（宿主里改开关后客体靠轮询跟上），
            // 层级与贴底位置每轮重申，防客体新窗口盖住 home 条。
            UIWindow *window = self.classicHomeWindow;
            window.hidden = !closeGestureEnabled;
            window.windowLevel = UIWindowLevelAlert + 1.0;
            UIWindowScene *scene = window.windowScene;
            if (scene != nil) {
                CGRect screenBounds = scene.coordinateSpace.bounds;
                CGRect desired = CGRectMake(
                    0.0,
                    CGRectGetHeight(screenBounds) -
                        LCNPHomeGestureBandMaxDistance,
                    CGRectGetWidth(screenBounds),
                    LCNPHomeGestureBandMaxDistance);
                if (!CGRectEqualToRect(window.frame, desired)) {
                    window.frame = desired;
                }
            }
            [self installGestureDeferralIfNeeded];
            return;
        }
        if (!closeGestureEnabled || ![LCNPEnv canReturnToHostHome]) {
            // 回桌面 API 不可用时不建条也不包裹：没有回桌面路径时
            // 延后系统手势只会让第一次上滑无反应。下一轮继续重试，
            // 私有类就绪后自动建。
            return;
        }
        // 先包裹客体各窗口根 VC 类，场景激活建条后延后已就位；
        // 系统查的是客体 key window 根 VC 链，不是 home 条窗口。
        [self installGestureDeferralIfNeeded];
        UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
        if (scene == nil ||
            scene.activationState != UISceneActivationStateForegroundActive) {
            // 场景还没激活先不建窗口，下一轮轮询重试，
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
        // Alert+1：旧版 StatusBar+1 会被客体自己的高层级窗口盖住。
        // hitTest 只接底部中央带区，不挡客体弹窗/按钮点击。
        window.windowLevel = UIWindowLevelAlert + 1.0;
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
        [self installGestureDeferralIfNeeded];
    } @catch (NSException *exception) {
        // 本轮失败等下一轮轮询。
    }
}

- (void)handleClassicDidBecomeActive {
    @try {
        if (!self.classicInstallRequested) {
            return;
        }
        [self classicPollTick];
    } @catch (NSException *exception) {
    }
}

- (void)classicReturnHome {
    if (self.classicReturning) {
        return;
    }
    self.classicReturning = YES;
    self.floatingBallWindow.hidden = YES;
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
        [timeoutSelf syncFloatingBallVisibility];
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
                [self syncFloatingBallVisibility];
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
                [strongSelf syncFloatingBallVisibility];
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
                    [strongSelf syncFloatingBallVisibility];
                }
            });
        }];
    } @catch (NSException *exception) {
        self.classicOverlayWindow.hidden = YES;
        self.classicOverlayWindow = nil;
        BOOL success = [LCNPEnv returnToHostHome];
        if (!success) {
            self.classicReturning = NO;
            [self syncFloatingBallVisibility];
        }
    }
}

@end

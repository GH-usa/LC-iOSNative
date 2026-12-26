#import "LCNPEdgeHandle.h"
#import "LCNPDesktop.h"

// 右边缘把手：从 LCOS 的 edge bar 移植过来的「切壳」手势。
// - 窗口自带最右一条 5×40pt 的玻璃条，触摸区 12%（≤46pt）+ 20pt 越界；
// - 贴边上滑（vy < -10、竖向为主、行程 > 60pt）→ 插件桌面 ↔ LC 原生界面；
// - 轻点 → 只闪一下把手；
// - 把手平时 0.18 alpha，触碰/切换时亮到 1.0 再落回 0.55。

#define LCNPEdgeLog(fmt, ...) NSLog(@"[LCNPEdge] " fmt, ##__VA_ARGS__)

static const CGFloat kLCNPEdgeBarWidth  = 5.0;
static const CGFloat kLCNPEdgeBarHeight = 40.0;
static const CGFloat kLCNPEdgeZoneMax   = 34.0;   // 触摸区最大宽度
static const CGFloat kLCNPEdgeArmDepth  = 12.0;   // 必须从最右侧 12pt 内起手，避免抢列表滚动
static const CGFloat kLCNPEdgeOvershoot = 20.0;   // 右侧越界一段，方便贴边起手
static const NSTimeInterval kLCNPEdgeToggleCooldown = 0.8;

@interface LCNPEdgeWindow : UIWindow
@property (nonatomic, weak) UIView *lcnpInteractiveView;
@end

@implementation LCNPEdgeWindow

// 只有触摸区内的点才吃事件，其余一律穿透（根视图铺满全屏但返回 nil）。
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) return nil;
    UIView *interactive = self.lcnpInteractiveView;
    if (!interactive || !interactive.window) return nil;
    CGPoint p = [self convertPoint:point toView:interactive];
    if (!CGRectContainsPoint(interactive.bounds, p)) return nil;
    return [super hitTest:point withEvent:event];
}

@end

@interface LCNPEdgeHandle () <UIGestureRecognizerDelegate>
@property (nonatomic, strong, nullable) LCNPEdgeWindow *edgeWindow;
@property (nonatomic, strong, nullable) UIView *zoneView;
@property (nonatomic, strong, nullable) UIView *barView;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) NSInteger retries;
@end

static LCNPEdgeHandle *gLCNPEdgeHandle = nil;

@implementation LCNPEdgeHandle

+ (void)install {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gLCNPEdgeHandle = [LCNPEdgeHandle new];
        dispatch_async(dispatch_get_main_queue(), ^{
            [gLCNPEdgeHandle lcnpInstallEdgeWindow];
        });
    });
}

+ (BOOL)isInstalled {
    return gLCNPEdgeHandle.edgeWindow != nil;
}

#pragma mark - 窗口

- (UIWindowScene *)lcnpActiveWindowScene {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (!fallback) fallback = ws;
        if (ws.activationState == UISceneActivationStateForegroundActive) return ws;
    }
    return fallback;
}

- (void)lcnpInstallEdgeWindow {
    if (self.edgeWindow) return;

    UIWindowScene *scene = [self lcnpActiveWindowScene];
    if (!scene) {
        if (self.retries < 30) {
            self.retries += 1;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self lcnpInstallEdgeWindow];
            });
        }
        return;
    }

    LCNPEdgeWindow *window = [[LCNPEdgeWindow alloc] initWithWindowScene:scene];
    window.frame = scene.coordinateSpace.bounds;
    // 压在所有 App 窗口之上，但让开切换器（StatusBar+1）、悬浮球（StatusBar+2）和系统弹窗。
    window.windowLevel = UIWindowLevelStatusBar - 1.0;
    window.backgroundColor = UIColor.clearColor;
    window.opaque = NO;
    window.hidden = NO;
    window.userInteractionEnabled = YES;

    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    window.rootViewController = root;

    CGSize size = window.bounds.size;
    CGFloat zoneWidth = MIN(size.width * 0.12, kLCNPEdgeZoneMax);
    UIView *zone = [[UIView alloc] initWithFrame:CGRectMake(size.width - zoneWidth, 0,
                                                            zoneWidth + kLCNPEdgeOvershoot, size.height)];
    zone.backgroundColor = UIColor.clearColor;
    zone.autoresizingMask = UIViewAutoresizingFlexibleHeight | UIViewAutoresizingFlexibleLeftMargin;
    [root.view addSubview:zone];
    self.zoneView = zone;
    window.lcnpInteractiveView = zone;

    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(zoneWidth - kLCNPEdgeBarWidth / 2.0,
                                                           size.height / 2.0 - kLCNPEdgeBarHeight / 2.0,
                                                           kLCNPEdgeBarWidth, kLCNPEdgeBarHeight)];
    bar.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    bar.layer.cornerRadius = kLCNPEdgeBarWidth / 2.0;
    bar.layer.shadowColor = UIColor.blackColor.CGColor;
    bar.layer.shadowOpacity = 0.35;
    bar.layer.shadowRadius = 3.0;
    bar.layer.shadowOffset = CGSizeZero;
    bar.userInteractionEnabled = NO;
    bar.alpha = 0.18;
    bar.autoresizingMask = UIViewAutoresizingFlexibleTopMargin
        | UIViewAutoresizingFlexibleBottomMargin;
    [zone addSubview:bar];
    self.barView = bar;

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                         action:@selector(lcnpHandleEdgePan:)];
    pan.delegate = self;
    pan.cancelsTouchesInView = NO;
    [zone addGestureRecognizer:pan];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(lcnpHandleEdgeTap:)];
    tap.delegate = self;
    [zone addGestureRecognizer:tap];

    self.edgeWindow = window;
    LCNPEdgeLog(@"edge handle installed zone=%.0fpt level=%.0f",
                zoneWidth, window.windowLevel);

    // 首次出现：把把手亮一下再淡下去，告诉用户这里有条。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self lcnpFlashBarThenSettle];
    });
}

#pragma mark - 手势

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint v = [(UIPanGestureRecognizer *)gestureRecognizer velocityInView:self.zoneView];
        // 贴边的上滑才算；普通竖向滚动（下滑 / 横向）不抢。
        if (!(v.y < -10.0 && fabs(v.y) > fabs(v.x) * 1.15)) return NO;
        // 必须从屏幕最右侧 12pt 内起手，避免抢 LC 原生列表的边缘滚动。
        CGPoint p = [gestureRecognizer locationInView:self.zoneView];
        CGFloat screenEdge = CGRectGetWidth(self.zoneView.bounds) - kLCNPEdgeOvershoot;
        return p.x >= screenEdge - kLCNPEdgeArmDepth;
    }
    return YES;
}

- (void)lcnpHandleEdgePan:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self lcnpFlashBarThenSettle];
        return;
    }
    if (pan.state != UIGestureRecognizerStateEnded) return;

    CGPoint translation = [pan translationInView:self.zoneView];
    CGPoint velocity = [pan velocityInView:self.zoneView];
    if (translation.y < -60.0 && velocity.y < -200.0) {
        [self lcnpToggleShell];
    }
}

- (void)lcnpHandleEdgeTap:(UITapGestureRecognizer *)tap {
    [self lcnpFlashBarThenSettle];
}

#pragma mark - 行为

- (void)lcnpFlashBarThenSettle {
    UIView *bar = self.barView;
    if (!bar) return;
    [bar.layer removeAllAnimations];
    [UIView animateWithDuration:0.12 animations:^{
        bar.alpha = 1.0;
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.45 delay:0.25 options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            bar.alpha = 0.55;
        } completion:nil];
    }];
}

- (void)lcnpToggleShell {
    if (self.busy) return;
    self.busy = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLCNPEdgeToggleCooldown * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        self.busy = NO;
    });

    UIImpactFeedbackGenerator *feedback =
        [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback impactOccurred];

    LCNPDesktopManager *manager = [LCNPDesktopManager sharedManager];
    if (!manager) {
        LCNPEdgeLog(@"toggle skipped: no desktop manager");
        return;
    }

    BOOL desktopVisible = [manager isDesktopVisible];

    if (desktopVisible) {
        LCNPEdgeLog(@"toggle -> native");
        [manager hideDesktopToNativeInterface];
    } else {
        LCNPEdgeLog(@"toggle -> desktop");
        if ([manager respondsToSelector:@selector(showDesktopFromFloatingBall)]) {
            [manager showDesktopFromFloatingBall];
        } else {
            [manager installDesktop];
        }
    }
}

@end
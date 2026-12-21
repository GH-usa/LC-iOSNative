// LCNPGuest.m
// LC原生插件（LC-iOSNative）v1
// 关闭/回桌面：多任务客体发现、缩小回桌面/关闭/恢复，经典客体回首页。
// 回桌面由悬浮球触发；不再安装上滑手势、home 条或系统手势延后。
// 私有类与方法全部运行时防御调用，失败降级，绝不崩宿主/客体。

#import "LCNPGuest.h"
#import "LCNPDesktop.h"
#import "LCNPSettings.h"
#import "LCNPFloatingBall.h"
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

static const void *LCNPGuestStateKey = &LCNPGuestStateKey;

#pragma mark - 客体状态

@interface LCNPGuestState : NSObject
@property (nonatomic, weak) UIView *guestView;
@property (nonatomic, weak) UIViewController *guestViewController;
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *dataUUID;
@property (nonatomic, assign) BOOL transitioning;
@property (nonatomic, assign) BOOL hiddenFallback;
/// 已由插件 minimizeWindow 收回桌面。LC 的最小化是异步隐藏，隐藏完成前
/// 客体视图仍可能几何可见；轮询必须排除它，否则会误判客体还在前台，
/// 把刚露出的插件桌面藏掉，只剩 LC 原生列表页。
@property (nonatomic, assign) BOOL minimizedByPlugin;
@property (nonatomic, assign) NSUInteger dismissGeneration;
@property (nonatomic, assign) CGAffineTransform originalTransform;
@property (nonatomic, assign) CGFloat originalCornerRadius;
@property (nonatomic, assign) BOOL originalClipsToBounds;
@property (nonatomic, assign) CGFloat originalAlpha;
/// 最近一次前台快照：最小化后新布局顶部小卡/中间大窗口仍能显示原画面。
@property (nonatomic, strong) UIImage *snapshotImage;
@end

@implementation LCNPGuestState
@end

#pragma mark - 客体管理器

@interface LCNPGuestManager () <UIScrollViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSMutableArray<LCNPGuestState *> *states;
@property (nonatomic, strong) UIWindow *layoutWindow;
@property (nonatomic, strong) UIViewController *layoutRootViewController;
@property (nonatomic, strong) UIScrollView *layoutScrollView;
@property (nonatomic, assign) NSInteger layoutSelectedIndex;
@property (nonatomic, weak) UIView *layoutCenterView;
@property (nonatomic, weak) UIScrollView *layoutDockScrollView;
@property (nonatomic, weak) UIPageControl *layoutPageControl;
@property (nonatomic, strong) NSArray<LCNPGuestState *> *layoutStates;
@property (nonatomic, assign) LCNPLayoutPresentation layoutPresentation;
@property (nonatomic, assign) BOOL layoutPresented;
@property (nonatomic, assign) CGSize layoutBuiltSize;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) BOOL monitoring;
@property (nonatomic, strong) UIWindow *classicOverlayWindow;
@property (nonatomic, assign) BOOL classicReturning;
@property (nonatomic, assign) NSUInteger classicReturnToken;
@property (nonatomic, weak) LCNPGuestState *lastVisibleState;
@property (nonatomic, weak) LCNPGuestState *previousState;
- (void)dismissStateToDesktop:(LCNPGuestState *)state;
- (void)dismissStateToDesktop:(LCNPGuestState *)state
                   completion:(nullable void (^)(void))completion;
- (BOOL)isStateForegroundVisible:(LCNPGuestState *)state;
- (void)markStateForeground:(LCNPGuestState *)state;
- (LCNPGuestState *)stateForApp:(LCNPAppModel *)app;
- (void)syncDesktopAfterGuestRemoval;
- (void)noteVisibleState:(LCNPGuestState *)state;
- (void)captureSnapshotForState:(LCNPGuestState *)state;
- (void)activateStateDirectly:(LCNPGuestState *)state;
- (NSArray<LCNPGuestState *> *)orderedLayoutStates;
- (void)buildLayoutAnimated:(BOOL)animated;
- (void)selectLayoutIndex:(NSInteger)index animated:(BOOL)animated;
- (void)buildNewLayoutInRoot:(UIView *)rootView
                      bounds:(CGRect)bounds
                        safe:(UIEdgeInsets)safe;
- (void)refreshNewLayoutSelectionAnimated:(BOOL)animated
                                scrollTop:(BOOL)scrollTop
                               scrollDock:(BOOL)scrollDock;
- (void)activateLayoutStateAtIndex:(NSInteger)index;
@end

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

- (BOOL)isStateForegroundVisible:(LCNPGuestState *)state {
    return state != nil && !state.hiddenFallback &&
           !state.minimizedByPlugin &&
           [self isGuestViewVisible:state.guestView];
}

- (void)markStateForeground:(LCNPGuestState *)state {
    if (state == nil) return;
    state.minimizedByPlugin = NO;
    state.dismissGeneration += 1;
    state.transitioning = NO;
}

- (BOOL)hasVisibleGuestWindow {
    for (LCNPGuestState *state in self.states) {
        if ([self isStateForegroundVisible:state]) {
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
}

- (void)cleanupDeadStates {
    NSMutableArray<LCNPGuestState *> *alive = [NSMutableArray array];
    for (LCNPGuestState *state in self.states) {
        if (state.guestView != nil || state.guestViewController != nil) {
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
        NSArray<UIViewController *> *guests = [self discoverGuestViewControllers];
        for (UIViewController *viewController in guests) {
            [self installStateForViewController:viewController];
        }
        [self cleanupDeadStates];

        BOOL anyVisible = NO;
        BOOL anyTransitioning = NO;
        for (LCNPGuestState *state in self.states) {
            if (state.transitioning) {
                anyTransitioning = YES;
            }
            if ([self isStateForegroundVisible:state]) {
                anyVisible = YES;
                [self noteVisibleState:state];
            }
        }
        [[LCNPFloatingBallManager sharedManager]
            syncHostGuestVisible:anyVisible];
        if (self.layoutPresented && self.states.count == 0 &&
            !anyTransitioning) {
            [self dismissLayout];
        } else if (self.layoutPresented && self.layoutWindow != nil &&
                   !CGSizeEqualToSize(self.layoutWindow.bounds.size,
                                      self.layoutBuiltSize)) {
            // 旋转/分屏尺寸变化后按新尺寸重排布局。
            self.layoutWindow.frame =
                self.layoutWindow.windowScene.coordinateSpace.bounds;
            [self buildLayoutAnimated:NO];
        }
        if (!anyTransitioning) {
            [[LCNPDesktopManager sharedManager] guestVisibilityChanged:anyVisible];
        }
    } @catch (NSException *exception) {
        // 轮询失败等下一轮。
    }
}

- (void)noteVisibleState:(LCNPGuestState *)state {
    if (state == nil || state == self.lastVisibleState) return;
    if (self.lastVisibleState != nil &&
        self.lastVisibleState.guestViewController != nil) {
        self.previousState = self.lastVisibleState;
    }
    self.lastVisibleState = state;
}

- (void)captureSnapshotForState:(LCNPGuestState *)state {
    UIView *guestView = state.guestView;
    if (guestView == nil || guestView.hidden ||
        CGRectIsEmpty(guestView.bounds)) {
        return;
    }
    @try {
        UIGraphicsImageRendererFormat *format =
            [UIGraphicsImageRendererFormat defaultFormat];
        CGFloat width = CGRectGetWidth(guestView.bounds);
        format.scale = width > 0 ? MIN(1.0, 480.0 / width) : 1.0;
        format.opaque = YES;
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
            initWithSize:guestView.bounds.size format:format];
        UIImage *image = [renderer imageWithActions:
            ^(UIGraphicsImageRendererContext *context) {
            [guestView drawViewHierarchyInRect:guestView.bounds
                            afterScreenUpdates:NO];
        }];
        if (image.size.width > 0 && image.size.height > 0) {
            state.snapshotImage = image;
        }
    } @catch (NSException *exception) {
        // 快照失败不影响保活/恢复，布局退回图标海报。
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
    [self dismissStateToDesktop:state completion:nil];
}

- (void)dismissStateToDesktop:(LCNPGuestState *)state
                   completion:(void (^)(void))completion {
    UIView *guestView = state.guestView;
    [self captureSnapshotForState:state];
    state.dismissGeneration += 1;
    NSUInteger generation = state.dismissGeneration;
    [[LCNPDesktopManager sharedManager]
        showDesktopUnderGuestWindow:guestView.window];
    CGRect targetFrame = [self targetFrameForState:state];
    __weak typeof(self) weakSelf = self;
    [self animateState:state toTargetFrame:targetFrame completion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            if (completion != nil) completion();
            return;
        }
        if (state.dismissGeneration != generation) {
            // 收起途中又被插件启动/唤回，旧收起作废，不能再把客体藏掉。
            if (completion != nil) completion();
            return;
        }
        BOOL minimizeAvailable = LCNPCallVoidInstanceMethod(
            state.guestViewController, @"minimizeWindow");
        if (!minimizeAvailable) {
            // 降级：直接隐藏保活，点桌面图标时放大恢复。
            guestView.hidden = YES;
            state.hiddenFallback = YES;
            state.minimizedByPlugin = NO;
            [strongSelf restoreGuestViewAppearance:state];
            state.transitioning = NO;
            [strongSelf syncDesktopAfterGuestRemoval];
            if (completion != nil) completion();
            return;
        }

        // LC 的 minimizeWindow 是异步的：先动画 alpha/transform，
        // 完成回调里才 hidden=YES。旧代码调用后立刻 restoreGuestViewAppearance
        // 把 alpha/transform 改回去，会打断这次隐藏；客体仍被轮询判为可见，
        // 轮询随即藏掉插件桌面，最终只露 LC 原生列表页。
        // 这里先标记“已最小化回桌面”让轮询排除它，并等隐藏真正落地后
        // 才在 hidden 状态下恢复外观。
        state.hiddenFallback = NO;
        state.minimizedByPlugin = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(0.45 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (state.dismissGeneration != generation) {
                if (completion != nil) completion();
                return;
            }
            if (!guestView.hidden) {
                // 最小化动画被打断/未落地：强制隐藏保活，后续点图标走
                // restoreHiddenGuestForApp 放大恢复，不能让它继续冒充前台。
                guestView.hidden = YES;
                state.hiddenFallback = YES;
                state.minimizedByPlugin = NO;
            }
            [strongSelf restoreGuestViewAppearance:state];
            state.transitioning = NO;
            [strongSelf syncDesktopAfterGuestRemoval];
            if (completion != nil) completion();
        });
    }];
}

- (BOOL)returnVisibleGuestToDesktop {
    return [self returnVisibleGuestToDesktopWithCompletion:nil];
}

- (BOOL)returnVisibleGuestToDesktopWithCompletion:
    (void (^)(void))completion {
    @try {
        for (UIViewController *viewController in
             [self discoverGuestViewControllers]) {
            [self installStateForViewController:viewController];
        }
        [self cleanupDeadStates];
        NSMutableArray<LCNPGuestState *> *visibleStates =
            [NSMutableArray array];
        for (LCNPGuestState *state in self.states) {
            if ([self isStateForegroundVisible:state]) {
                [visibleStates addObject:state];
            }
        }
        if (visibleStates.count == 0) return NO;
        [self noteVisibleState:visibleStates.firstObject];

        // 单击回首页要收全部前台客体。只收第一个时，另一个客体仍在前台，
        // 强制露桌面后轮询又会藏桌面，回首页结果不确定。
        __block NSUInteger remaining = visibleStates.count;
        __weak typeof(self) weakSelf = self;
        void (^oneFinished)(void) = ^{
            remaining -= 1;
            if (remaining > 0) return;
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return;
            // 收起期间若又有新客体到前台，继续收；否则明确露插件桌面，
            // 不走 showDesktopAfterGuestDismissed 的逃生/开关分支，
            // 避免回首页落到 LC 原生列表页。
            if ([strongSelf hasVisibleGuestWindow]) {
                if ([strongSelf
                        returnVisibleGuestToDesktopWithCompletion:completion]) {
                    return;
                }
            }
            [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
            if (completion != nil) completion();
        };
        for (LCNPGuestState *state in visibleStates) {
            state.transitioning = YES;
            state.originalTransform = state.guestView.transform;
            state.originalCornerRadius = state.guestView.layer.cornerRadius;
            state.originalClipsToBounds = state.guestView.clipsToBounds;
            state.originalAlpha = state.guestView.alpha;
            [self dismissStateToDesktop:state completion:oneFinished];
        }
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (void)noteGuestLaunchForApp:(LCNPAppModel *)app {
    @try {
        LCNPGuestState *state = [self stateForApp:app];
        [self markStateForeground:state];
    } @catch (NSException *exception) {
    }
}

- (void)clearMinimizedMarks {
    for (LCNPGuestState *state in self.states) {
        state.minimizedByPlugin = NO;
    }
}

- (BOOL)switchToPreviousGuest {
    @try {
        for (UIViewController *viewController in
             [self discoverGuestViewControllers]) {
            [self installStateForViewController:viewController];
        }
        [self cleanupDeadStates];
        LCNPGuestState *current = nil;
        for (LCNPGuestState *state in self.states) {
            if ([self isStateForegroundVisible:state]) {
                current = state;
                break;
            }
        }
        LCNPGuestState *previous = self.previousState;
        if (previous == nil || previous == current ||
            previous.guestViewController == nil) {
            // 没有记录就找任意另一个还活着的客体。
            previous = nil;
            for (LCNPGuestState *state in self.states) {
                if (state != current &&
                    state.guestViewController != nil) {
                    previous = state;
                    break;
                }
            }
        }
        if (previous == nil) return NO;
        // 先收当前客体，再恢复上一个；恢复走桌面启动入口，
        // LC 自己决定是唤回窗口还是重新 launch。
        LCNPAppModel *target = nil;
        for (LCNPAppModel *app in
             [[LCNPDesktopManager sharedManager] floatingDockApps]) {
            if ([self state:previous matchesApp:app]) {
                target = app;
                break;
            }
        }
        if (current != nil) {
            current.transitioning = YES;
            current.originalTransform = current.guestView.transform;
            current.originalCornerRadius =
                current.guestView.layer.cornerRadius;
            current.originalClipsToBounds = current.guestView.clipsToBounds;
            current.originalAlpha = current.guestView.alpha;
            [self dismissStateToDesktop:current];
        }
        self.previousState = current;
        self.lastVisibleState = previous;
        if (target != nil) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.45 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [[LCNPDesktopManager sharedManager]
                    launchAppFromFloatingDock:target];
            });
            return YES;
        }
        // 找不到应用模型时直接把上一个原客体带回前台，不重启。
        [self activateStateDirectly:previous];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}


#pragma mark 多任务布局总览（新 / iPhone / iPad）

// 三合一正式 3.3 的布局是多任务切换器呈现，不是客体窗口本身变形：
// iPhone = 横向叠卡（旧源码 presentation 0，卡宽 72%、步距 77%）；
// iPad = 网格总览（presentation 1，竖屏 2x2 / 横屏 3x2 分页）；
// 新布局按三合一正式 3.3 当前源码规格：顶部横排小卡（每页 4 张、
// 白底、图标+预览、选中蓝框）+ 中间大窗口 + 底部深色胶囊坞，
// 无大标题、无房子按钮。预览用客体快照（含最小化前保存的快照），
// 不搬动/缩放真实客体视图，避免与 LC 窗口管理打架；点卡片走桌面
// 启动入口唤回，上滑/点关闭真关闭客体，点空白收起总览。

- (NSArray<LCNPGuestState *> *)orderedLayoutStates {
    for (UIViewController *viewController in [self discoverGuestViewControllers]) {
        [self installStateForViewController:viewController];
    }
    [self cleanupDeadStates];
    NSMutableArray<LCNPGuestState *> *ordered = [NSMutableArray array];
    // 当前可见在前，上一个其次，其余按发现顺序；隐藏保活的也算运行中。
    for (LCNPGuestState *candidate in @[self.lastVisibleState ?: [NSNull null],
                                        self.previousState ?: [NSNull null]]) {
        if ([candidate isKindOfClass:[LCNPGuestState class]] &&
            (candidate.guestViewController != nil ||
             candidate.guestView != nil) &&
            ![ordered containsObject:candidate]) {
            [ordered addObject:candidate];
        }
    }
    for (LCNPGuestState *state in self.states) {
        if ((state.guestViewController != nil || state.guestView != nil) &&
            ![ordered containsObject:state]) {
            [ordered addObject:state];
        }
    }
    return ordered;
}

- (LCNPAppModel *)appForLayoutState:(LCNPGuestState *)state {
    for (LCNPAppModel *app in
         [[LCNPDesktopManager sharedManager] allAppsForFloatingLayout]) {
        if ([self state:state matchesApp:app]) return app;
    }
    return nil;
}

- (BOOL)hasRunningGuest {
    @try {
        return [self orderedLayoutStates].count > 0;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (BOOL)presentLayout:(LCNPLayoutPresentation)presentation {
    @try {
        // 桌面上也要能打开：只要有保活客体就列全部运行应用，
        // 不再要求当前有前台可见客体（旧判定让回桌面后手势像没反应）。
        NSArray<LCNPGuestState *> *states = [self orderedLayoutStates];
        if (states.count == 0) return NO;
        BOOL wasPresented = self.layoutPresented;
        LCNPGuestState *previouslySelected = nil;
        if (wasPresented && self.layoutSelectedIndex >= 0 &&
            self.layoutSelectedIndex < (NSInteger)self.layoutStates.count) {
            previouslySelected = self.layoutStates[self.layoutSelectedIndex];
        }
        self.layoutStates = states;
        NSInteger selected = previouslySelected != nil
            ? (NSInteger)[states indexOfObject:previouslySelected]
            : NSNotFound;
        if (selected == NSNotFound) {
            selected = 0;
            for (NSInteger index = 0; index < (NSInteger)states.count; index++) {
                if ([self isStateForegroundVisible:states[index]]) {
                    selected = index;
                    break;
                }
            }
        }
        self.layoutSelectedIndex = MAX(0, MIN(selected,
                                              (NSInteger)states.count - 1));
        self.layoutPresentation = presentation;
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setInteger:presentation forKey:
            [LCNPDefaultsPrefix stringByAppendingString:
                @"floatingBall.layoutPresentation"]];
        [defaults synchronize];
        if (![self ensureLayoutWindow]) return NO;
        self.layoutPresented = YES;
        self.layoutWindow.hidden = NO;
        [self buildLayoutAnimated:YES];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (void)dismissLayout {
    if (!self.layoutPresented && self.layoutWindow == nil) return;
    self.layoutPresented = NO;
    UIWindow *window = self.layoutWindow;
    self.layoutWindow = nil;
    self.layoutRootViewController = nil;
    self.layoutScrollView = nil;
    self.layoutCenterView = nil;
    self.layoutDockScrollView = nil;
    self.layoutPageControl = nil;
    self.layoutStates = nil;
    if (window != nil && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.22 animations:^{
            window.alpha = 0.0;
        } completion:^(BOOL finished) {
            window.hidden = YES;
        }];
    } else {
        window.hidden = YES;
    }
}

- (BOOL)ensureLayoutWindow {
    UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
    if (scene == nil) return NO;
    if (self.layoutWindow != nil) {
        if (self.layoutWindow.windowScene != scene) {
            self.layoutWindow.windowScene = scene;
        }
        self.layoutWindow.frame = scene.coordinateSpace.bounds;
        self.layoutWindow.alpha = 1.0;
        return YES;
    }
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.frame = scene.coordinateSpace.bounds;
    // 盖住客体与桌面，但在悬浮球（StatusBar+2）之下，球手势可原地切布局。
    window.windowLevel = UIWindowLevelStatusBar + 1.0;
    window.backgroundColor = [UIColor clearColor];
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = root;
    self.layoutWindow = window;
    self.layoutRootViewController = root;
    // 不 makeKey，不抢客体键盘焦点。
    window.hidden = NO;
    return YES;
}

- (UIImage *)iconForLayoutState:(LCNPGuestState *)state
                            app:(LCNPAppModel *)app {
    UIImage *icon = [app cachedIconImage] ?: [app iconImage];
    if (icon != nil) return icon;
    // 应用模型没匹配上也不能空白/只剩房子：用共享占位图标兜底，
    // 标题仍用客体标题，点按仍可直接恢复原客体。
    LCNPAppModel *placeholder = [[LCNPAppModel alloc] init];
    return [placeholder placeholderIconImage];
}

- (UIImage *)snapshotForLayoutState:(LCNPGuestState *)state {
    if ([self isStateForegroundVisible:state]) {
        [self captureSnapshotForState:state];
    }
    return state.snapshotImage;
}

- (UIView *)layoutPreviewForState:(LCNPGuestState *)state
                              app:(LCNPAppModel *)app
                            frame:(CGRect)frame
                     cornerRadius:(CGFloat)cornerRadius
                     showIconPoster:(BOOL)showIconPoster {
    UIView *preview = [[UIView alloc] initWithFrame:frame];
    preview.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    preview.layer.cornerRadius = cornerRadius;
    preview.layer.cornerCurve = kCACornerCurveContinuous;
    preview.clipsToBounds = YES;
    preview.userInteractionEnabled = NO;
    UIImage *snapshot = [self snapshotForLayoutState:state];
    if (snapshot != nil) {
        UIImageView *imageView = [[UIImageView alloc] initWithImage:snapshot];
        imageView.frame = preview.bounds;
        imageView.autoresizingMask =
            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        imageView.contentMode = UIViewContentModeScaleAspectFill;
        imageView.userInteractionEnabled = NO;
        [preview addSubview:imageView];
    } else if (showIconPoster) {
        UIImageView *icon = [[UIImageView alloc]
            initWithImage:[self iconForLayoutState:state app:app]];
        CGFloat iconSize = MIN(96.0, MIN(CGRectGetWidth(frame),
                                         CGRectGetHeight(frame)) * 0.34);
        icon.frame = CGRectMake((CGRectGetWidth(frame) - iconSize) / 2.0,
                                (CGRectGetHeight(frame) - iconSize) / 2.0,
                                iconSize, iconSize);
        icon.layer.cornerRadius = iconSize * 0.225;
        icon.clipsToBounds = YES;
        icon.contentMode = UIViewContentModeScaleAspectFill;
        [preview addSubview:icon];
    }
    return preview;
}

- (void)buildLayoutAnimated:(BOOL)animated {
    UIView *rootView = self.layoutRootViewController.view;
    if (rootView == nil || self.layoutWindow == nil) return;
    for (UIView *subview in [rootView.subviews copy]) {
        [subview removeFromSuperview];
    }
    for (UIGestureRecognizer *gesture in [rootView.gestureRecognizers copy]) {
        if ([gesture.name isEqualToString:@"LCNPLayoutBackdropTap"]) {
            [rootView removeGestureRecognizer:gesture];
        }
    }
    self.layoutCenterView = nil;
    self.layoutDockScrollView = nil;
    self.layoutPageControl = nil;
    CGRect bounds = self.layoutWindow.bounds;
    rootView.frame = bounds;
    self.layoutBuiltSize = bounds.size;
    UIEdgeInsets safe = self.layoutWindow.safeAreaInsets;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    BOOL landscape = width > height;
    if (self.layoutStates.count > 0) {
        self.layoutSelectedIndex = MAX(0, MIN(self.layoutSelectedIndex,
            (NSInteger)self.layoutStates.count - 1));
    }

    UIVisualEffectView *backdrop = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect
            effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    backdrop.frame = bounds;
    backdrop.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [rootView addSubview:backdrop];
    UITapGestureRecognizer *backdropTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleLayoutBackdropTap)];
    backdropTap.delegate = self;
    backdropTap.name = @"LCNPLayoutBackdropTap";
    [rootView addGestureRecognizer:backdropTap];

    // 不放“新布局/iPhone布局/iPad布局”大标题：三合一正式版没有，
    // 也不符合 iOS 原生任务切换观感。
    if (self.layoutPresentation == LCNPLayoutPresentationNew) {
        [self buildNewLayoutInRoot:rootView bounds:bounds safe:safe];
    } else {
        BOOL grid = self.layoutPresentation == LCNPLayoutPresentationIPad;
        CGFloat top = safe.top + 18.0;
        CGFloat bottom = height - safe.bottom - 18.0;
        CGFloat availableHeight = MAX(160.0, bottom - top);
        UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:bounds];
        scroll.delegate = self;
        scroll.showsHorizontalScrollIndicator = NO;
        scroll.showsVerticalScrollIndicator = NO;
        scroll.decelerationRate = UIScrollViewDecelerationRateFast;
        scroll.backgroundColor = [UIColor clearColor];
        [rootView addSubview:scroll];
        self.layoutScrollView = scroll;

        NSUInteger count = self.layoutStates.count;
        NSUInteger columns = grid ? (landscape ? 3 : 2) : 1;
        NSUInteger rows = grid ? 2 : 1;
        NSUInteger perPage = columns * rows;
        NSUInteger pages = MAX((NSUInteger)1, (count + perPage - 1) / perPage);
        if (grid) {
            CGFloat inset = 18.0;
            CGFloat cellWidth = (width - inset * 2.0) / columns;
            CGFloat cellHeight = availableHeight / rows;
            CGFloat cardWidth = cellWidth - 14.0;
            CGFloat cardHeight = cellHeight - 14.0;
            scroll.pagingEnabled = YES;
            scroll.contentSize = CGSizeMake(width * pages, height);
            for (NSUInteger index = 0; index < count; index++) {
                NSUInteger slot = index % perPage;
                CGFloat centerX = (index / perPage) * width + inset +
                    (slot % columns + 0.5) * cellWidth;
                CGFloat centerY = top + (slot / columns + 0.5) * cellHeight;
                [self addLayoutCardAtIndex:index
                                    center:CGPointMake(centerX, centerY)
                                      size:CGSizeMake(cardWidth, cardHeight)
                                    scroll:scroll];
            }
        } else {
            // iPhone 布局：横向叠卡，卡宽 72%、步距 77% 卡宽。
            CGFloat cardWidth = width * 0.72;
            CGFloat cardHeight = MIN(availableHeight - 44.0,
                                     MAX(220.0, height * 0.70));
            CGFloat stride = cardWidth * 0.77;
            scroll.pagingEnabled = NO;
            scroll.contentSize = CGSizeMake(
                width + stride * MAX((NSInteger)0, (NSInteger)count - 1),
                height);
            for (NSUInteger index = 0; index < count; index++) {
                CGFloat centerX = width / 2.0 +
                    (count > 1 ? cardWidth * 0.125 : 0.0) + index * stride;
                CGFloat centerY = top + availableHeight / 2.0;
                UIView *card = [self addLayoutCardAtIndex:index
                                                   center:CGPointMake(centerX, centerY)
                                                     size:CGSizeMake(cardWidth,
                                                                     cardHeight + 44.0)
                                                   scroll:scroll];
                if (index > 0) {
                    card.transform = CGAffineTransformMakeScale(0.985, 0.985);
                }
            }
        }
    }
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        rootView.alpha = 0.0;
        self.layoutScrollView.transform =
            CGAffineTransformMakeScale(0.96, 0.96);
        [UIView animateWithDuration:0.32 delay:0
             usingSpringWithDamping:0.86 initialSpringVelocity:0.2
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            rootView.alpha = 1.0;
            self.layoutScrollView.transform = CGAffineTransformIdentity;
        } completion:nil];
    } else {
        rootView.alpha = 1.0;
    }
}

- (void)buildNewLayoutInRoot:(UIView *)rootView
                      bounds:(CGRect)bounds
                        safe:(UIEdgeInsets)safe {
    // 三合一正式 3.3 新布局：顶部横排小卡（每页 4 张、只图标+预览）+
    // 中间大窗口（选中任务大预览）+ 底部坞（全部运行应用图标）。
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    BOOL portrait = height >= width;
    NSUInteger count = self.layoutStates.count;
    NSUInteger perPage = 4;
    NSUInteger pages = MAX((NSUInteger)1, (count + perPage - 1) / perPage);
    CGFloat availableHeight = MAX(160.0, height - safe.top - safe.bottom);
    CGFloat cellWidth = (width - 28.0) / 4.0;
    CGFloat topCardWidth = MIN(120.0, cellWidth - 8.0);
    CGFloat topCardHeight = MIN(availableHeight * (portrait ? 0.24 : 0.34),
                                MAX(84.0, topCardWidth * 1.48));

    UIScrollView *topScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(
        0.0, safe.top, width, 10.0 + topCardHeight + 20.0)];
    topScroll.delegate = self;
    topScroll.pagingEnabled = YES;
    topScroll.showsHorizontalScrollIndicator = NO;
    topScroll.showsVerticalScrollIndicator = NO;
    topScroll.decelerationRate = UIScrollViewDecelerationRateFast;
    topScroll.backgroundColor = [UIColor clearColor];
    topScroll.contentSize = CGSizeMake(width * pages,
                                       CGRectGetHeight(topScroll.bounds));
    [rootView addSubview:topScroll];
    self.layoutScrollView = topScroll;

    for (NSUInteger index = 0; index < count; index++) {
        LCNPGuestState *state = self.layoutStates[index];
        LCNPAppModel *app = [self appForLayoutState:state];
        NSUInteger page = index / perPage;
        NSUInteger slot = index % perPage;
        CGFloat cardX = page * width + 14.0 + slot * cellWidth +
            (cellWidth - topCardWidth) / 2.0;
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(
            cardX, 10.0, topCardWidth, topCardHeight)];
        card.tag = (NSInteger)index;
        card.layer.name = @"LCNPLayoutTopCard";
        card.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];
        card.layer.cornerRadius = 16.0;
        card.layer.cornerCurve = kCACornerCurveContinuous;
        card.layer.borderWidth = 0.5;
        card.layer.borderColor =
            [UIColor colorWithWhite:0.0 alpha:0.12].CGColor;
        card.clipsToBounds = YES;
        NSString *name = app.displayName.length > 0 ? app.displayName
            : (state.title.length > 0 ? state.title : @"应用");
        card.isAccessibilityElement = YES;
        card.accessibilityTraits = UIAccessibilityTraitButton;
        card.accessibilityLabel = name;
        card.accessibilityHint = @"点按选中，再点进入；上滑关闭";

        CGFloat iconSize = MIN(30.0, MAX(22.0, topCardWidth * 0.34));
        UIImageView *icon = [[UIImageView alloc]
            initWithImage:[self iconForLayoutState:state app:app]];
        icon.frame = CGRectMake(9.0, 9.0, iconSize, iconSize);
        icon.layer.cornerRadius = iconSize * 0.24;
        icon.clipsToBounds = YES;
        icon.contentMode = UIViewContentModeScaleAspectFill;
        icon.userInteractionEnabled = NO;
        [card addSubview:icon];

        CGRect previewFrame = CGRectMake(
            7.0, 9.0 + iconSize + 6.0, topCardWidth - 14.0,
            MAX(24.0, topCardHeight - (9.0 + iconSize + 6.0) - 7.0));
        UIView *preview = [self layoutPreviewForState:state app:app
                                                frame:previewFrame
                                         cornerRadius:10.0
                                       showIconPoster:YES];
        preview.backgroundColor = [UIColor colorWithWhite:0.92 alpha:1.0];
        [card addSubview:preview];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleNewLayoutCardTap:)];
        tap.delegate = self;
        tap.name = @"LCNPLayoutCardTap";
        [card addGestureRecognizer:tap];
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleLayoutCardPan:)];
        pan.delegate = self;
        [card addGestureRecognizer:pan];
        [topScroll addSubview:card];
    }

    UIPageControl *pageControl = [[UIPageControl alloc] initWithFrame:CGRectMake(
        0.0, safe.top + 10.0 + topCardHeight + 2.0, width, 18.0)];
    pageControl.numberOfPages = (NSInteger)pages;
    pageControl.currentPage = self.layoutSelectedIndex / (NSInteger)perPage;
    pageControl.hidesForSinglePage = YES;
    pageControl.pageIndicatorTintColor =
        [UIColor colorWithWhite:1.0 alpha:0.35];
    pageControl.currentPageIndicatorTintColor = [UIColor whiteColor];
    pageControl.userInteractionEnabled = NO;
    [rootView addSubview:pageControl];
    self.layoutPageControl = pageControl;

    CGFloat dockIconSize = 48.0;
    CGFloat dockHeight = ceil(dockIconSize) + 26.0;
    CGFloat dockTop = MAX(safe.top + 12.0,
        height - safe.bottom - dockHeight - 10.0);
    CGFloat centerTop = safe.top + 10.0 + topCardHeight + 22.0;
    CGFloat centerBottom = dockTop - 28.0;
    CGRect centerFrame = CGRectMake(14.0, centerTop, width - 28.0,
                                    MAX(120.0, centerBottom - centerTop));
    UIView *center = [[UIView alloc] initWithFrame:centerFrame];
    center.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    center.layer.cornerRadius = 24.0;
    center.layer.cornerCurve = kCACornerCurveContinuous;
    center.clipsToBounds = YES;
    center.isAccessibilityElement = YES;
    center.accessibilityTraits = UIAccessibilityTraitButton;
    center.accessibilityHint = @"点按进入选中应用";
    UIImageView *centerImage = [[UIImageView alloc] initWithFrame:center.bounds];
    centerImage.tag = 9101;
    centerImage.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    centerImage.contentMode = UIViewContentModeScaleAspectFill;
    centerImage.userInteractionEnabled = NO;
    [center addSubview:centerImage];
    UITapGestureRecognizer *centerTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleNewLayoutCenterTap)];
    centerTap.delegate = self;
    centerTap.name = @"LCNPLayoutCardTap";
    [center addGestureRecognizer:centerTap];
    [rootView addSubview:center];
    self.layoutCenterView = center;

    CGFloat dockWidth = width - safe.left - safe.right - 28.0;
    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(
        safe.left + 14.0, dockTop, dockWidth, dockHeight)];
    dock.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.94];
    dock.layer.cornerRadius = 28.0;
    dock.layer.cornerCurve = kCACornerCurveContinuous;
    dock.layer.borderWidth = 0.5;
    dock.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    dock.clipsToBounds = YES;
    [rootView addSubview:dock];

    UIScrollView *dockScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(
        14.0, 0.0, MAX(0.0, dockWidth - 28.0), dockHeight)];
    dockScroll.showsHorizontalScrollIndicator = NO;
    dockScroll.showsVerticalScrollIndicator = NO;
    dockScroll.backgroundColor = [UIColor clearColor];
    [dock addSubview:dockScroll];
    self.layoutDockScrollView = dockScroll;

    CGFloat viewportWidth = CGRectGetWidth(dockScroll.bounds);
    CGFloat fixedSlotWidth = MAX(52.0, ceil(dockIconSize * 1.12) + 10.0);
    BOOL fits = count * fixedSlotWidth <= viewportWidth;
    CGFloat slotWidth = fits && count > 0
        ? viewportWidth / count : fixedSlotWidth;
    dockScroll.contentSize = CGSizeMake(MAX(viewportWidth, count * slotWidth),
                                        dockHeight);
    for (NSUInteger index = 0; index < count; index++) {
        LCNPGuestState *state = self.layoutStates[index];
        LCNPAppModel *app = [self appForLayoutState:state];
        UIView *item = [[UIView alloc] initWithFrame:CGRectMake(
            index * slotWidth, 0.0, slotWidth, dockHeight)];
        item.tag = (NSInteger)index;
        item.layer.name = @"LCNPLayoutDockItem";
        item.backgroundColor = [UIColor clearColor];
        NSString *name = app.displayName.length > 0 ? app.displayName
            : (state.title.length > 0 ? state.title : @"应用");
        item.isAccessibilityElement = YES;
        item.accessibilityTraits = UIAccessibilityTraitButton;
        item.accessibilityLabel = name;
        item.accessibilityHint = @"点按选中，再点进入";

        UIImageView *icon = [[UIImageView alloc]
            initWithImage:[self iconForLayoutState:state app:app]];
        icon.tag = 9102;
        icon.frame = CGRectMake((slotWidth - dockIconSize) / 2.0, 8.0,
                                dockIconSize, dockIconSize);
        icon.layer.cornerRadius = dockIconSize * 0.24;
        icon.clipsToBounds = YES;
        icon.contentMode = UIViewContentModeScaleAspectFill;
        icon.userInteractionEnabled = NO;
        [item addSubview:icon];

        UIView *ring = [[UIView alloc] initWithFrame:CGRectInset(icon.frame,
                                                                  -3.0, -3.0)];
        ring.tag = 9103;
        ring.backgroundColor = [UIColor clearColor];
        ring.layer.cornerRadius = (dockIconSize + 6.0) * 0.24;
        ring.layer.cornerCurve = kCACornerCurveContinuous;
        ring.layer.borderWidth = 2.0;
        ring.layer.borderColor = [UIColor clearColor].CGColor;
        ring.userInteractionEnabled = NO;
        [item addSubview:ring];

        UIView *indicator = [[UIView alloc] initWithFrame:CGRectMake(
            (slotWidth - 5.0) / 2.0, dockHeight - 10.0, 5.0, 5.0)];
        indicator.tag = 9104;
        indicator.backgroundColor = [UIColor whiteColor];
        indicator.layer.cornerRadius = 2.5;
        indicator.alpha = 0.45;
        indicator.userInteractionEnabled = NO;
        [item addSubview:indicator];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleNewLayoutDockTap:)];
        tap.delegate = self;
        tap.name = @"LCNPLayoutCardTap";
        [item addGestureRecognizer:tap];
        [dockScroll addSubview:item];
    }

    [self refreshNewLayoutSelectionAnimated:NO scrollTop:YES scrollDock:YES];
}

- (void)refreshNewLayoutSelectionAnimated:(BOOL)animated
                                scrollTop:(BOOL)scrollTop
                               scrollDock:(BOOL)scrollDock {
    if (self.layoutPresentation != LCNPLayoutPresentationNew ||
        self.layoutStates.count == 0) {
        return;
    }
    NSInteger selected = MAX(0, MIN(self.layoutSelectedIndex,
        (NSInteger)self.layoutStates.count - 1));
    self.layoutSelectedIndex = selected;
    for (UIView *card in self.layoutScrollView.subviews) {
        if (![card.layer.name isEqualToString:@"LCNPLayoutTopCard"]) continue;
        BOOL isSelected = card.tag == selected;
        card.layer.borderWidth = isSelected ? 2.0 : 0.5;
        card.layer.borderColor = isSelected
            ? [UIColor systemBlueColor].CGColor
            : [UIColor colorWithWhite:0.0 alpha:0.12].CGColor;
    }
    LCNPGuestState *state = self.layoutStates[selected];
    LCNPAppModel *app = [self appForLayoutState:state];
    self.layoutCenterView.accessibilityLabel =
        app.displayName.length > 0 ? app.displayName
            : (state.title.length > 0 ? state.title : @"应用");
    UIImageView *centerImage =
        (UIImageView *)[self.layoutCenterView viewWithTag:9101];
    UIImage *snapshot = [self snapshotForLayoutState:state];
    if (animated && centerImage.image != snapshot &&
        !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView transitionWithView:centerImage duration:0.22
                           options:UIViewAnimationOptionTransitionCrossDissolve
                        animations:^{ centerImage.image = snapshot; }
                        completion:nil];
    } else {
        centerImage.image = snapshot;
    }
    self.layoutPageControl.currentPage = selected / 4;

    for (UIView *item in self.layoutDockScrollView.subviews) {
        if (![item.layer.name isEqualToString:@"LCNPLayoutDockItem"]) continue;
        BOOL isSelected = item.tag == selected;
        UIImageView *icon = (UIImageView *)[item viewWithTag:9102];
        UIView *ring = [item viewWithTag:9103];
        UIView *indicator = [item viewWithTag:9104];
        void (^changes)(void) = ^{
            icon.transform = isSelected
                ? CGAffineTransformMakeScale(1.12, 1.12)
                : CGAffineTransformIdentity;
            ring.layer.borderColor = isSelected
                ? [UIColor systemBlueColor].CGColor
                : [UIColor clearColor].CGColor;
            CGFloat indicatorWidth = isSelected ? 18.0 : 5.0;
            indicator.frame = CGRectMake(
                (CGRectGetWidth(item.bounds) - indicatorWidth) / 2.0,
                CGRectGetHeight(item.bounds) - 10.0, indicatorWidth, 5.0);
            indicator.alpha = isSelected ? 1.0 : 0.45;
        };
        if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
            [UIView animateWithDuration:0.22 animations:changes];
        } else {
            changes();
        }
    }
    if (scrollTop && self.layoutScrollView != nil &&
        !self.layoutScrollView.isDragging &&
        !self.layoutScrollView.isDecelerating) {
        CGFloat pageWidth = CGRectGetWidth(self.layoutScrollView.bounds);
        CGPoint offset = CGPointMake((selected / 4) * pageWidth, 0.0);
        [self.layoutScrollView setContentOffset:offset animated:animated];
    }
    if (scrollDock && self.layoutDockScrollView != nil &&
        !self.layoutDockScrollView.isDragging &&
        !self.layoutDockScrollView.isDecelerating &&
        YES) {
        UIView *item = nil;
        for (UIView *candidate in self.layoutDockScrollView.subviews) {
            if ([candidate.layer.name isEqualToString:@"LCNPLayoutDockItem"] &&
                candidate.tag == selected) {
                item = candidate;
                break;
            }
        }
        if (item == nil) return;
        CGRect visible = CGRectMake(
            self.layoutDockScrollView.contentOffset.x, 0.0,
            CGRectGetWidth(self.layoutDockScrollView.bounds),
            CGRectGetHeight(self.layoutDockScrollView.bounds));
        if (!CGRectContainsRect(visible, item.frame)) {
            [self.layoutDockScrollView scrollRectToVisible:item.frame
                                                  animated:animated];
        }
    }
}

- (void)selectLayoutIndex:(NSInteger)index animated:(BOOL)animated {
    if (index < 0 || index >= (NSInteger)self.layoutStates.count) return;
    self.layoutSelectedIndex = index;
    [self refreshNewLayoutSelectionAnimated:animated
                                  scrollTop:YES scrollDock:YES];
}

- (void)handleNewLayoutCardTap:(UITapGestureRecognizer *)gesture {
    NSInteger index = gesture.view.tag;
    if (index != self.layoutSelectedIndex) {
        [self selectLayoutIndex:index animated:YES];
    } else {
        [self activateLayoutStateAtIndex:index];
    }
}

- (void)handleNewLayoutDockTap:(UITapGestureRecognizer *)gesture {
    NSInteger index = gesture.view.tag;
    if (index != self.layoutSelectedIndex) {
        [self selectLayoutIndex:index animated:YES];
    } else {
        [self activateLayoutStateAtIndex:index];
    }
}

- (void)handleNewLayoutCenterTap {
    [self activateLayoutStateAtIndex:self.layoutSelectedIndex];
}

- (UIView *)addLayoutCardAtIndex:(NSUInteger)index
                          center:(CGPoint)center
                            size:(CGSize)size
                          scroll:(UIScrollView *)scroll {
    LCNPGuestState *state = self.layoutStates[index];
    LCNPAppModel *app = [self appForLayoutState:state];
    UIView *card = [[UIView alloc]
        initWithFrame:CGRectMake(center.x - size.width / 2.0,
                                 center.y - size.height / 2.0,
                                 size.width, size.height)];
    card.tag = (NSInteger)index;
    card.backgroundColor = [UIColor clearColor];
    card.isAccessibilityElement = YES;
    card.accessibilityTraits = UIAccessibilityTraitButton;
    NSString *name = app.displayName.length > 0 ? app.displayName
        : (state.title.length > 0 ? state.title : @"应用");
    card.accessibilityLabel = name;
    card.accessibilityHint = @"点按切换到此应用，上滑关闭";

    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[self iconForLayoutState:state app:app]];
    icon.frame = CGRectMake(2.0, 4.0, 26.0, 26.0);
    icon.layer.cornerRadius = 6.0;
    icon.clipsToBounds = YES;
    icon.contentMode = UIViewContentModeScaleAspectFill;
    icon.userInteractionEnabled = NO;
    [card addSubview:icon];

    UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(
        34.0, 2.0, MAX(40.0, size.width - 76.0), 30.0)];
    nameLabel.text = name;
    nameLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    nameLabel.textColor = [UIColor whiteColor];
    nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    nameLabel.userInteractionEnabled = NO;
    [card addSubview:nameLabel];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    close.frame = CGRectMake(size.width - 36.0, 0.0, 34.0, 34.0);
    close.tag = (NSInteger)index;
    close.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.38];
    close.layer.cornerRadius = 17.0;
    close.accessibilityLabel = [NSString stringWithFormat:@"关闭%@", name];
    if (@available(iOS 13.0, *)) {
        [close setImage:[UIImage systemImageNamed:@"xmark"]
               forState:UIControlStateNormal];
        close.tintColor = [UIColor whiteColor];
    }
    [close addTarget:self action:@selector(handleLayoutCloseButton:)
        forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:close];

    UIView *preview = [self layoutPreviewForState:state app:app
        frame:CGRectMake(0.0, 40.0, size.width, MAX(80.0, size.height - 40.0))
        cornerRadius:24.0 showIconPoster:YES];
    preview.layer.borderWidth = 0.5;
    preview.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    preview.layer.shadowColor = [UIColor blackColor].CGColor;
    preview.layer.shadowOpacity = 0.30;
    preview.layer.shadowRadius = 16.0;
    preview.layer.shadowOffset = CGSizeMake(0.0, 8.0);
    [card addSubview:preview];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleLayoutCardTap:)];
    tap.delegate = self;
    tap.name = @"LCNPLayoutCardTap";
    [card addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleLayoutCardPan:)];
    pan.delegate = self;
    [card addGestureRecognizer:pan];
    [scroll addSubview:card];
    return card;
}

- (void)handleLayoutBackdropTap {
    [self dismissLayout];
}

- (void)activateLayoutStateAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.layoutStates.count) return;
    LCNPGuestState *state = self.layoutStates[index];
    LCNPAppModel *app = [self appForLayoutState:state];
    BOOL alreadyVisible = [self isStateForegroundVisible:state];
    [self dismissLayout];
    if (alreadyVisible) {
        // 点当前应用只收总览，不走 launch URL 免得重复启动。
        [self activateStateDirectly:state];
        return;
    }
    if (app != nil) {
        // 走桌面启动入口：LC 自己决定唤回已有窗口还是重新 launch。
        [[LCNPDesktopManager sharedManager] launchAppFromFloatingDock:app];
        return;
    }
    [self activateStateDirectly:state];
}

- (void)handleLayoutCardTap:(UITapGestureRecognizer *)gesture {
    [self activateLayoutStateAtIndex:gesture.view.tag];
}

- (void)closeLayoutStateAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.layoutStates.count) return;
    LCNPGuestState *state = self.layoutStates[index];
    LCNPAppModel *app = [self appForLayoutState:state];
    __weak typeof(self) weakSelf = self;
    void (^refresh)(void) = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || !strongSelf.layoutPresented) return;
        NSArray<LCNPGuestState *> *states = [strongSelf orderedLayoutStates];
        // 关掉最后一个才收总览回桌面；还有隐藏保活客体就留总览选。
        if (states.count == 0) {
            [strongSelf dismissLayout];
            [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
            return;
        }
        strongSelf.layoutStates = states;
        strongSelf.layoutSelectedIndex = MAX(0, MIN(
            strongSelf.layoutSelectedIndex, (NSInteger)states.count - 1));
        [strongSelf buildLayoutAnimated:YES];
    };
    if (app != nil &&
        [self closeGuestForApp:app iconFrame:CGRectZero completion:refresh]) {
        return;
    }
    BOOL closed = LCNPCallVoidInstanceMethod(state.guestViewController,
                                             @"closeWindow");
    if (!closed) {
        state.guestView.hidden = YES;
        state.hiddenFallback = YES;
        state.minimizedByPlugin = NO;
    } else {
        [self.states removeObject:state];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), refresh);
}

- (void)handleLayoutCloseButton:(UIButton *)sender {
    [self closeLayoutStateAtIndex:sender.tag];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if ([gestureRecognizer.name isEqualToString:@"LCNPLayoutBackdropTap"]) {
        // 只接空白处：顶部小卡、中间大窗口、底部坞、页码点上的点按
        // 不收总览；其余空白点按收起。
        UIView *rootView = self.layoutRootViewController.view;
        CGPoint rootPoint = [touch locationInView:rootView];
        for (UIView *candidate in @[self.layoutCenterView ?: [NSNull null],
                                    self.layoutPageControl ?: [NSNull null]]) {
            if ([candidate isKindOfClass:[UIView class]] &&
                CGRectContainsPoint(((UIView *)candidate).frame, rootPoint)) {
                return NO;
            }
        }
        if (self.layoutDockScrollView != nil) {
            UIView *dock = self.layoutDockScrollView.superview;
            if (dock != nil && CGRectContainsPoint(dock.frame, rootPoint)) {
                return NO;
            }
        }
        CGPoint point = [touch locationInView:self.layoutScrollView];
        for (UIView *card in self.layoutScrollView.subviews) {
            if (self.layoutPresentation == LCNPLayoutPresentationNew &&
                ![card.layer.name isEqualToString:@"LCNPLayoutTopCard"]) {
                continue;
            }
            if (CGRectContainsPoint(card.frame, point)) return NO;
        }
        return YES;
    }
    if ([gestureRecognizer.name isEqualToString:@"LCNPLayoutCardTap"]) {
        return ![touch.view isKindOfClass:[UIButton class]];
    }
    return YES;
}

- (void)layoutTopPageChanged {
    if (self.layoutPresentation != LCNPLayoutPresentationNew ||
        self.layoutScrollView == nil) {
        return;
    }
    CGFloat pageWidth = CGRectGetWidth(self.layoutScrollView.bounds);
    if (pageWidth <= 0) return;
    NSInteger page = (NSInteger)llround(
        self.layoutScrollView.contentOffset.x / pageWidth);
    NSInteger firstIndex = page * 4;
    if (firstIndex >= 0 &&
        firstIndex < (NSInteger)self.layoutStates.count &&
        firstIndex != self.layoutSelectedIndex) {
        // 横滑换页后选中新页第一张，中间大窗口与底部坞同步。
        self.layoutSelectedIndex = firstIndex;
        [self refreshNewLayoutSelectionAnimated:YES
                                      scrollTop:NO scrollDock:YES];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView == self.layoutScrollView) [self layoutTopPageChanged];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView
                  willDecelerate:(BOOL)decelerate {
    if (scrollView == self.layoutScrollView && !decelerate) {
        [self layoutTopPageChanged];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint velocity = [(UIPanGestureRecognizer *)gestureRecognizer
            velocityInView:gestureRecognizer.view];
        // 只接竖直上滑关卡，横滑留给布局滚动。
        return velocity.y < -40.0 && fabs(velocity.y) > fabs(velocity.x);
    }
    return YES;
}

- (void)handleLayoutCardPan:(UIPanGestureRecognizer *)gesture {
    UIView *card = gesture.view;
    CGPoint translation = [gesture translationInView:card.superview];
    if (gesture.state == UIGestureRecognizerStateChanged) {
        CGFloat y = MIN(0.0, translation.y);
        card.transform = CGAffineTransformMakeTranslation(0.0, y);
        card.alpha = MAX(0.25, 1.0 + y / 260.0);
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        CGPoint velocity = [gesture velocityInView:card.superview];
        CGFloat projected = translation.y + velocity.y * 0.18;
        BOOL shouldClose = self.layoutPresentation ==
                LCNPLayoutPresentationNew
            ? (translation.y < -8.0 &&
               fabs(translation.y) > fabs(translation.x) * 1.12 &&
               projected < -CGRectGetHeight(card.bounds) * 0.23)
            : translation.y < -90.0;
        if (shouldClose &&
            gesture.state == UIGestureRecognizerStateEnded) {
            NSInteger index = card.tag;
            [UIView animateWithDuration:(self.layoutPresentation == LCNPLayoutPresentationNew ? 0.30 : 0.24) animations:^{
                card.transform = CGAffineTransformMakeTranslation(
                    0.0, -CGRectGetHeight(card.bounds));
                card.alpha = 0.0;
            } completion:^(BOOL finished) {
                [self closeLayoutStateAtIndex:index];
            }];
        } else {
            [UIView animateWithDuration:0.28 delay:0
                 usingSpringWithDamping:0.82 initialSpringVelocity:0.2
                                options:UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                card.transform = CGAffineTransformIdentity;
                card.alpha = 1.0;
            } completion:nil];
        }
    }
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
    BOOL anyTransitioning = NO;
    for (LCNPGuestState *state in self.states) {
        if (state.transitioning) {
            anyTransitioning = YES;
            continue;
        }
        if ([self isStateForegroundVisible:state]) {
            anyVisible = YES;
            break;
        }
    }
    if (anyTransitioning) {
        // 还有客体在缩小/最小化动画中：桌面已在客体之下露出，
        // 这时不能按“客体仍可见”把桌面藏掉，否则动画结束只剩原生列表。
        return;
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
    state.transitioning = YES;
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
            state.minimizedByPlugin = NO;
            [self restoreGuestViewAppearance:state];
            state.transitioning = NO;
        } else {
            [self restoreGuestViewAppearance:state];
            state.transitioning = NO;
            [self.states removeObject:state];
        }
        [self syncDesktopAfterGuestRemoval];
        if (completion != nil) {
            completion();
        }
    };

    if (![self isStateForegroundVisible:state]) {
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

- (void)activateStateDirectly:(LCNPGuestState *)state {
    if (state == nil || state.guestView == nil) return;
    [self markStateForeground:state];
    state.hiddenFallback = NO;
    UIView *guestView = state.guestView;
    guestView.hidden = NO;
    [self restoreGuestViewAppearance:state];
    if (guestView.alpha <= 0.01) guestView.alpha = 1.0;
    [guestView.window bringSubviewToFront:guestView];
    [self noteVisibleState:state];
    [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
}

- (void)minimizeVisibleGuestsExceptApp:(LCNPAppModel *)app {
    @try {
        for (UIViewController *viewController in
             [self discoverGuestViewControllers]) {
            [self installStateForViewController:viewController];
        }
        [self cleanupDeadStates];
        for (LCNPGuestState *state in [self.states copy]) {
            if (![self isStateForegroundVisible:state] ||
                (app != nil && [self state:state matchesApp:app])) {
                continue;
            }
            state.transitioning = YES;
            state.originalTransform = state.guestView.transform;
            state.originalCornerRadius = state.guestView.layer.cornerRadius;
            state.originalClipsToBounds = state.guestView.clipsToBounds;
            state.originalAlpha = state.guestView.alpha;
            [self dismissStateToDesktop:state completion:nil];
        }
    } @catch (NSException *exception) {
    }
}

- (BOOL)activateRunningGuestForApp:(LCNPAppModel *)app {
    LCNPGuestState *state = [self stateForApp:app];
    if (state == nil || ![self isStateForegroundVisible:state]) {
        return NO;
    }
    [self activateStateDirectly:state];
    return YES;
}

- (BOOL)restoreHiddenGuestForApp:(LCNPAppModel *)app iconFrame:(CGRect)iconFrame {
    LCNPGuestState *state = [self stateForApp:app];
    // 单击回首页是 minimize 保活：再点图标必须恢复原客体，
    // 不能因为 hiddenFallback=NO 就走 launch URL 重启/新建窗口。
    BOOL keptAliveHidden = state != nil &&
        (state.hiddenFallback || state.minimizedByPlugin ||
         (state.guestView != nil && state.guestView.hidden));
    if (state == nil || !keptAliveHidden || state.guestView == nil ||
        state.guestView.window == nil ||
        [self isStateForegroundVisible:state]) {
        return NO;
    }
    UIView *guestView = state.guestView;
    state.minimizedByPlugin = NO;
    state.dismissGeneration += 1;
    state.transitioning = YES;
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
        guestView.alpha = state.originalAlpha > 0.01 ? state.originalAlpha : 1.0;
        guestView.layer.cornerRadius = state.originalCornerRadius;
    } completion:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        guestView.clipsToBounds = state.originalClipsToBounds;
        state.hiddenFallback = NO;
        state.minimizedByPlugin = NO;
        state.transitioning = NO;
        [strongSelf noteVisibleState:state];
        [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
    }];
    return YES;
}

#pragma mark 经典客体回首页（悬浮球触发）

- (BOOL)classicReturnHomeFromFloatingBall {
    if (self.classicReturning) {
        return YES;
    }
    self.classicReturning = YES;
    // selected=ui 回宿主后 LC 原生列表必然在底下；先在共享 defaults
    // 记“待露插件桌面”，宿主桌面安装/回前台时消费并锁定显示，
    // 单击回首页最终只露插件桌面，不露原生列表。
    @try {
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setBool:YES forKey:[LCNPDefaultsPrefix
            stringByAppendingString:@"pendingHomeDesktop"]];
        [defaults synchronize];
    } @catch (NSException *exception) {
    }
    self.classicReturnToken += 1;
    NSUInteger returnToken = self.classicReturnToken;
    // 超时兜底：回首页成功但进程没被接管、或中途卡住时，3 秒后复位标志并撤覆盖层，
    // 不能让 classicReturning 永久卡死导致悬浮球回桌面失效。用 token 防旧计时误伤新一次。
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
        if (keyWindow != nil) {
            snapshot = [keyWindow snapshotViewAfterScreenUpdates:NO];
        }
        if (scene == nil || snapshot == nil) {
            BOOL success = [LCNPEnv returnToHostHome];
            if (!success) {
                self.classicReturning = NO;
            }
            return success;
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
    return YES;
}

@end

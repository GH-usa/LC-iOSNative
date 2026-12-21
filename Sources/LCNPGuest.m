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
@property (nonatomic, assign) CGAffineTransform originalTransform;
@property (nonatomic, assign) CGFloat originalCornerRadius;
@property (nonatomic, assign) BOOL originalClipsToBounds;
@property (nonatomic, assign) CGFloat originalAlpha;
@end

@implementation LCNPGuestState
@end

#pragma mark - 客体管理器

@interface LCNPGuestManager ()
@property (nonatomic, strong) NSMutableArray<LCNPGuestState *> *states;
@property (nonatomic, strong) NSTimer *pollTimer;
@property (nonatomic, assign) BOOL monitoring;
@property (nonatomic, strong) UIWindow *classicOverlayWindow;
@property (nonatomic, assign) BOOL classicReturning;
@property (nonatomic, assign) NSUInteger classicReturnToken;
@property (nonatomic, weak) LCNPGuestState *lastVisibleState;
@property (nonatomic, weak) LCNPGuestState *previousState;
- (void)dismissStateToDesktop:(LCNPGuestState *)state;
- (void)syncDesktopAfterGuestRemoval;
- (void)noteVisibleState:(LCNPGuestState *)state;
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
            if (!state.hiddenFallback && [self isGuestViewVisible:state.guestView]) {
                anyVisible = YES;
                [self noteVisibleState:state];
            }
        }
        [[LCNPFloatingBallManager sharedManager]
            syncHostGuestVisible:anyVisible];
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
        state.transitioning = NO;
        // 还有其他可见客体就不露桌面，与关闭客体走同一套判断。
        [strongSelf syncDesktopAfterGuestRemoval];
    }];
}

- (BOOL)returnVisibleGuestToDesktop {
    @try {
        for (UIViewController *viewController in
             [self discoverGuestViewControllers]) {
            [self installStateForViewController:viewController];
        }
        [self cleanupDeadStates];
        LCNPGuestState *visible = nil;
        for (LCNPGuestState *state in self.states) {
            if (!state.hiddenFallback &&
                [self isGuestViewVisible:state.guestView]) {
                visible = state;
                break;
            }
        }
        if (visible == nil) return NO;
        [self noteVisibleState:visible];
        visible.transitioning = YES;
        visible.originalTransform = visible.guestView.transform;
        visible.originalCornerRadius = visible.guestView.layer.cornerRadius;
        visible.originalClipsToBounds = visible.guestView.clipsToBounds;
        visible.originalAlpha = visible.guestView.alpha;
        [self dismissStateToDesktop:visible];
        return YES;
    } @catch (NSException *exception) {
        return NO;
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
            if (!state.hiddenFallback &&
                [self isGuestViewVisible:state.guestView]) {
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
        // 找不到应用模型时直接把上一个客体视图带回前台。
        previous.guestView.hidden = NO;
        previous.hiddenFallback = NO;
        [previous.guestView.window bringSubviewToFront:previous.guestView];
        [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
        return YES;
    } @catch (NSException *exception) {
        return NO;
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
        guestView.alpha = state.originalAlpha;
        guestView.layer.cornerRadius = state.originalCornerRadius;
    } completion:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        guestView.clipsToBounds = state.originalClipsToBounds;
        state.hiddenFallback = NO;
        state.transitioning = NO;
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

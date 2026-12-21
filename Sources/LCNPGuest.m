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

@interface LCNPGuestManager () <UIScrollViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSMutableArray<LCNPGuestState *> *states;
@property (nonatomic, strong) UIWindow *layoutWindow;
@property (nonatomic, strong) UIViewController *layoutRootViewController;
@property (nonatomic, strong) UIScrollView *layoutScrollView;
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


#pragma mark 多任务布局总览（新 / iPhone / iPad）

// 三合一正式 3.3 的布局是多任务切换器呈现，不是客体窗口本身变形：
// iPhone = 横向叠卡（旧源码 presentation 0，卡宽 72%、步距 77%）；
// iPad = 网格总览（presentation 1，竖屏 2x2 / 横屏 3x2 分页）；
// 新布局为 3.3 新增呈现，本地旧源码没有其规格，这里按大卡片横滑 +
// 底部应用栏实现，不冒充与三合一逐像素一致。预览用客体快照，
// 不搬动/缩放真实客体视图，避免与 LC 窗口管理打架；点卡片走桌面
// 启动入口唤回，上滑/点关闭真关闭客体，点空白收起总览。

- (NSString *)layoutTitleForPresentation:(LCNPLayoutPresentation)presentation {
    switch (presentation) {
        case LCNPLayoutPresentationIPhone: return @"iPhone 布局";
        case LCNPLayoutPresentationIPad: return @"iPad 布局";
        default: return @"新布局";
    }
}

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
            candidate.guestViewController != nil &&
            ![ordered containsObject:candidate]) {
            [ordered addObject:candidate];
        }
    }
    for (LCNPGuestState *state in self.states) {
        if (state.guestViewController != nil &&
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

- (BOOL)presentLayout:(LCNPLayoutPresentation)presentation {
    @try {
        if (![self hasVisibleGuestWindow] && !self.layoutPresented) {
            return NO;
        }
        NSArray<LCNPGuestState *> *states = [self orderedLayoutStates];
        if (states.count == 0) return NO;
        self.layoutStates = states;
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

- (UIView *)layoutPreviewForState:(LCNPGuestState *)state
                              app:(LCNPAppModel *)app
                            frame:(CGRect)frame {
    UIView *preview = [[UIView alloc] initWithFrame:frame];
    preview.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1.0];
    preview.layer.cornerRadius = 24.0;
    preview.layer.cornerCurve = kCACornerCurveContinuous;
    preview.clipsToBounds = YES;
    preview.userInteractionEnabled = NO;
    BOOL visible = !state.hiddenFallback &&
        [self isGuestViewVisible:state.guestView];
    UIView *snapshot = nil;
    if (visible) {
        @try {
            snapshot = [state.guestView snapshotViewAfterScreenUpdates:NO];
        } @catch (NSException *exception) {
            snapshot = nil;
        }
    }
    if (snapshot != nil) {
        snapshot.frame = preview.bounds;
        snapshot.autoresizingMask =
            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        snapshot.contentMode = UIViewContentModeScaleAspectFill;
        snapshot.userInteractionEnabled = NO;
        [preview addSubview:snapshot];
    } else {
        // 隐藏保活/快照失败：图标海报，不强行 unhide 真客体闪一帧。
        UIImageView *icon = [[UIImageView alloc]
            initWithImage:[app cachedIconImage] ?: [app placeholderIconImage]];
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
    preview.layer.borderWidth = 0.5;
    preview.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    return preview;
}

- (void)buildLayoutAnimated:(BOOL)animated {
    UIView *rootView = self.layoutRootViewController.view;
    if (rootView == nil || self.layoutWindow == nil) return;
    for (UIView *subview in [rootView.subviews copy]) {
        [subview removeFromSuperview];
    }
    CGRect bounds = self.layoutWindow.bounds;
    rootView.frame = bounds;
    self.layoutBuiltSize = bounds.size;
    UIEdgeInsets safe = self.layoutWindow.safeAreaInsets;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    BOOL landscape = width > height;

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

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(
        20.0, safe.top + 10.0, width - 40.0, 30.0)];
    title.text = [self layoutTitleForPresentation:self.layoutPresentation];
    title.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightSemibold];
    title.textColor = [UIColor whiteColor];
    title.textAlignment = NSTextAlignmentCenter;
    title.userInteractionEnabled = NO;
    [rootView addSubview:title];

    BOOL newLayout = self.layoutPresentation == LCNPLayoutPresentationNew;
    BOOL grid = self.layoutPresentation == LCNPLayoutPresentationIPad;
    CGFloat appBarHeight = newLayout ? 76.0 : 0.0;
    CGFloat top = safe.top + 52.0;
    CGFloat bottom = height - safe.bottom - 18.0 - appBarHeight;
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
    CGFloat cardWidth = 0.0;
    CGFloat cardHeight = 0.0;
    CGFloat stride = width;
    if (grid) {
        CGFloat inset = 18.0;
        CGFloat cellWidth = (width - inset * 2.0) / columns;
        CGFloat cellHeight = availableHeight / rows;
        cardWidth = cellWidth - 14.0;
        cardHeight = cellHeight - 14.0;
        stride = width;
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
        // 新布局大卡片 78% 宽；iPhone 叠卡 72% 宽、步距 77%（旧源码口径）。
        cardWidth = width * (newLayout ? 0.78 : 0.72);
        cardHeight = MIN(availableHeight - 44.0,
                         MAX(220.0, height * (newLayout ? 0.68 : 0.70)));
        stride = newLayout ? width : cardWidth * 0.77;
        scroll.pagingEnabled = newLayout;
        CGFloat contentWidth = newLayout
            ? width * MAX((NSUInteger)1, count)
            : width + stride * MAX((NSInteger)0, (NSInteger)count - 1);
        scroll.contentSize = CGSizeMake(contentWidth, height);
        for (NSUInteger index = 0; index < count; index++) {
            CGFloat centerX = newLayout
                ? width * (index + 0.5)
                : width / 2.0 + (count > 1 ? cardWidth * 0.125 : 0.0) +
                      index * stride;
            CGFloat centerY = top + availableHeight / 2.0;
            UIView *card = [self addLayoutCardAtIndex:index
                                               center:CGPointMake(centerX, centerY)
                                                 size:CGSizeMake(cardWidth,
                                                                 cardHeight + 44.0)
                                               scroll:scroll];
            if (!newLayout && index > 0) {
                // 叠卡：后卡略缩并压在前卡之后，横滑逐张露出。
                card.transform = CGAffineTransformMakeScale(0.985, 0.985);
            }
        }
    }
    if (newLayout) {
        [self buildLayoutAppBarInRoot:rootView bounds:bounds safe:safe];
    }
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        rootView.alpha = 0.0;
        scroll.transform = CGAffineTransformMakeScale(0.96, 0.96);
        [UIView animateWithDuration:0.32 delay:0
             usingSpringWithDamping:0.86 initialSpringVelocity:0.2
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            rootView.alpha = 1.0;
            scroll.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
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
        initWithImage:[app cachedIconImage] ?: [app placeholderIconImage]];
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
        frame:CGRectMake(0.0, 40.0, size.width, MAX(80.0, size.height - 40.0))];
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

- (void)buildLayoutAppBarInRoot:(UIView *)rootView
                         bounds:(CGRect)bounds
                           safe:(UIEdgeInsets)safe {
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat barHeight = 64.0;
    CGFloat barY = CGRectGetHeight(bounds) - safe.bottom - barHeight - 10.0;
    UIVisualEffectView *bar = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect
            effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    NSUInteger count = self.layoutStates.count + 1; // 运行应用 + 房子
    CGFloat itemWidth = 58.0;
    CGFloat barWidth = MIN(width - 28.0, count * itemWidth + 16.0);
    bar.frame = CGRectMake((width - barWidth) / 2.0, barY, barWidth, barHeight);
    bar.layer.cornerRadius = 24.0;
    bar.layer.cornerCurve = kCACornerCurveContinuous;
    bar.clipsToBounds = YES;
    bar.layer.borderWidth = 0.5;
    bar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    [rootView addSubview:bar];

    UIScrollView *barScroll = [[UIScrollView alloc] initWithFrame:bar.bounds];
    barScroll.showsHorizontalScrollIndicator = NO;
    barScroll.contentSize = CGSizeMake(count * itemWidth + 16.0, barHeight);
    [bar.contentView addSubview:barScroll];
    CGFloat x = 8.0;
    for (NSUInteger index = 0; index < self.layoutStates.count; index++) {
        LCNPAppModel *app = [self appForLayoutState:self.layoutStates[index]];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.frame = CGRectMake(x, 6.0, 52.0, 52.0);
        button.tag = (NSInteger)index;
        [button setImage:[app cachedIconImage] ?: [app placeholderIconImage]
                forState:UIControlStateNormal];
        button.imageView.contentMode = UIViewContentModeScaleAspectFill;
        button.layer.cornerRadius = 13.0;
        button.clipsToBounds = YES;
        button.accessibilityLabel = app.displayName;
        [button addTarget:self action:@selector(handleLayoutAppBarButton:)
            forControlEvents:UIControlEventTouchUpInside];
        [barScroll addSubview:button];
        x += itemWidth;
    }
    UIButton *home = [UIButton buttonWithType:UIButtonTypeCustom];
    home.frame = CGRectMake(x, 6.0, 52.0, 52.0);
    home.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    home.layer.cornerRadius = 13.0;
    home.accessibilityLabel = @"桌面";
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:24.0
                                                            weight:UIImageSymbolWeightMedium];
        [home setImage:[UIImage systemImageNamed:@"house.fill"
                               withConfiguration:configuration]
              forState:UIControlStateNormal];
        home.tintColor = [UIColor whiteColor];
    }
    [home addTarget:self action:@selector(handleLayoutHomeButton)
        forControlEvents:UIControlEventTouchUpInside];
    [barScroll addSubview:home];
}

- (void)handleLayoutBackdropTap {
    [self dismissLayout];
}

- (void)activateLayoutStateAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.layoutStates.count) return;
    LCNPGuestState *state = self.layoutStates[index];
    LCNPAppModel *app = [self appForLayoutState:state];
    BOOL alreadyVisible = !state.hiddenFallback &&
        [self isGuestViewVisible:state.guestView];
    [self dismissLayout];
    if (alreadyVisible) {
        // 点当前应用只收总览，不走 launch URL 免得重复启动。
        [state.guestView.window bringSubviewToFront:state.guestView];
        [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
        return;
    }
    if (app != nil) {
        // 走桌面启动入口：LC 自己决定唤回已有窗口还是重新 launch。
        [[LCNPDesktopManager sharedManager] launchAppFromFloatingDock:app];
        return;
    }
    state.guestView.hidden = NO;
    state.hiddenFallback = NO;
    [state.guestView.window bringSubviewToFront:state.guestView];
    [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
}

- (void)handleLayoutCardTap:(UITapGestureRecognizer *)gesture {
    [self activateLayoutStateAtIndex:gesture.view.tag];
}

- (void)handleLayoutAppBarButton:(UIButton *)sender {
    [self activateLayoutStateAtIndex:sender.tag];
}

- (void)handleLayoutHomeButton {
    [self dismissLayout];
    if (![self returnVisibleGuestToDesktop]) {
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
    }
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
        // 只接空白处：落在卡片上的点按不收总览（应用栏按钮自带点按，
        // 其区域在滚动区之外，同样排除）。
        CGPoint point = [touch locationInView:self.layoutScrollView];
        for (UIView *card in self.layoutScrollView.subviews) {
            if (CGRectContainsPoint(card.frame, point)) return NO;
        }
        CGPoint rootPoint = [touch locationInView:
            self.layoutRootViewController.view];
        return rootPoint.y <
            CGRectGetHeight(self.layoutWindow.bounds) -
                self.layoutWindow.safeAreaInsets.bottom - 84.0 ||
            self.layoutPresentation != LCNPLayoutPresentationNew;
    }
    if ([gestureRecognizer.name isEqualToString:@"LCNPLayoutCardTap"]) {
        return ![touch.view isKindOfClass:[UIButton class]];
    }
    return YES;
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
        if (translation.y < -90.0 &&
            gesture.state == UIGestureRecognizerStateEnded) {
            NSInteger index = card.tag;
            [UIView animateWithDuration:0.24 animations:^{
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

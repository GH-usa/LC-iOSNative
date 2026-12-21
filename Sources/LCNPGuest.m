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
/// 最近一次前台快照：最小化保活后切换器卡片仍显示原画面；
/// 单击回应用页也用它在插件桌面上播放收回图标动画。
@property (nonatomic, strong) UIImage *snapshotImage;
@property (nonatomic, assign) NSTimeInterval lastSnapshotAt;
@end

@implementation LCNPGuestState
@end

#pragma mark - 客体管理器

@interface LCNPGuestManager () <UIScrollViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSMutableArray<LCNPGuestState *> *states;
@property (nonatomic, strong) UIWindow *switcherWindow;
@property (nonatomic, strong) UIViewController *switcherRootViewController;
@property (nonatomic, weak) UIScrollView *switcherScrollView;
@property (nonatomic, weak) UIScrollView *switcherDockScrollView;
@property (nonatomic, strong) NSArray<LCNPGuestState *> *switcherStates;
@property (nonatomic, assign) NSInteger switcherSelectedIndex;
@property (nonatomic, assign) BOOL switcherPresented;
@property (nonatomic, assign) CGSize switcherBuiltSize;
@property (nonatomic, assign) CGFloat switcherCardStride;
@property (nonatomic, strong) NSMutableSet<UIWindow *> *transitionWindows;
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
- (void)dismissStateToDesktop:(LCNPGuestState *)state
                     animated:(BOOL)animated
                   completion:(nullable void (^)(void))completion;
- (BOOL)isStateForegroundVisible:(LCNPGuestState *)state;
- (void)markStateForeground:(LCNPGuestState *)state;
- (LCNPGuestState *)stateForApp:(LCNPAppModel *)app;
- (void)syncDesktopAfterGuestRemoval;
- (void)noteVisibleState:(LCNPGuestState *)state;
- (NSArray<UIViewController *> *)discoverGuestViewControllers;
- (void)installStateForViewController:(UIViewController *)viewController;
- (void)cleanupDeadStates;
- (void)updateIdentifiersForState:(LCNPGuestState *)state;
- (void)pollTick;
- (void)captureSnapshotForState:(LCNPGuestState *)state;
- (void)activateStateDirectly:(LCNPGuestState *)state;
@end

@implementation LCNPGuestManager

+ (instancetype)sharedManager {
    static LCNPGuestManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[LCNPGuestManager alloc] init];
        manager.states = [NSMutableArray array];
        manager.transitionWindows = [NSMutableSet set];
    });
    return manager;
}

#pragma mark 多任务客体发现与轮询

- (Class)decoratedViewControllerClass {
    return NSClassFromString(@"DecoratedAppSceneViewController");
}

- (void)collectFromView:(UIView *)view
                  depth:(NSInteger)depth
                   into:(NSMutableArray<UIViewController *> *)bucket {
    if (view == nil || depth > 12) return;
    Class decoratedClass = [self decoratedViewControllerClass];
    if (decoratedClass == Nil) return;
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
    }
}

- (void)collectFromViewController:(UIViewController *)viewController
                             into:(NSMutableArray<UIViewController *> *)bucket
                            depth:(NSInteger)depth {
    if (viewController == nil || depth > 16) return;
    Class decoratedClass = [self decoratedViewControllerClass];
    if (decoratedClass == Nil) return;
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
    }
}

- (NSArray<UIViewController *> *)discoverGuestViewControllers {
    NSMutableArray<UIViewController *> *bucket = [NSMutableArray array];
    if ([self decoratedViewControllerClass] == Nil) return bucket;
    @try {
        for (UIWindow *window in [LCNPEnv allWindows]) {
            [self collectFromViewController:window.rootViewController
                                       into:bucket depth:0];
            [self collectFromView:window depth:0 into:bucket];
        }
    } @catch (NSException *exception) {
    }
    return bucket;
}

- (BOOL)isGuestViewVisible:(UIView *)view {
    @try {
        if (view == nil || view.hidden || view.alpha <= 0.01 ||
            view.window == nil) {
            return NO;
        }
        UIWindow *window = view.window;
        if (window.hidden || window.alpha <= 0.01) return NO;
        CGRect frameInWindow = [view convertRect:view.bounds toView:nil];
        return !CGRectIsEmpty(frameInWindow) &&
               CGRectIntersectsRect(frameInWindow, window.bounds);
    } @catch (NSException *exception) {
        return NO;
    }
}

- (BOOL)isStateForegroundVisible:(LCNPGuestState *)state {
    if (state == nil || state.minimizedByPlugin || state.hiddenFallback) {
        return NO;
    }
    if ([self isGuestViewVisible:state.guestView]) return YES;
    UIView *loadedView = state.guestViewController.isViewLoaded
        ? state.guestViewController.view : nil;
    return loadedView != state.guestView &&
           [self isGuestViewVisible:loadedView];
}

- (void)noteVisibleState:(LCNPGuestState *)state {
    if (state == nil || state == self.lastVisibleState) return;
    self.previousState = self.lastVisibleState;
    self.lastVisibleState = state;
}

- (void)markStateForeground:(LCNPGuestState *)state {
    if (state == nil) return;
    state.minimizedByPlugin = NO;
    state.hiddenFallback = NO;
    [self noteVisibleState:state];
}

- (BOOL)hasVisibleGuestWindow {
    @try {
        for (LCNPGuestState *state in self.states) {
            if ([self isStateForegroundVisible:state]) return YES;
        }
        if (self.states.count == 0) {
            for (UIViewController *viewController in
                 [self discoverGuestViewControllers]) {
                UIView *loadedView = viewController.isViewLoaded
                    ? viewController.view : nil;
                if ([self isGuestViewVisible:loadedView]) return YES;
            }
        }
    } @catch (NSException *exception) {
    }
    return NO;
}

- (BOOL)hasRunningGuest {
    @try {
        for (UIViewController *viewController in
             [self discoverGuestViewControllers]) {
            [self installStateForViewController:viewController];
        }
        [self cleanupDeadStates];
        for (LCNPGuestState *state in self.states) {
            if (state.guestViewController != nil || state.guestView != nil) {
                return YES;
            }
        }
    } @catch (NSException *exception) {
    }
    return NO;
}

- (BOOL)switchToPreviousGuest {
    @try {
        [self cleanupDeadStates];
        LCNPGuestState *target = self.previousState;
        if (target == nil || target.guestView == nil) {
            for (LCNPGuestState *state in self.states) {
                if (state != self.lastVisibleState &&
                    state.guestView != nil) {
                    target = state;
                    break;
                }
            }
        }
        if (target == nil || target.guestView == nil) return NO;
        [self activateStateDirectly:target];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (void)updateIdentifiersForState:(LCNPGuestState *)state {
    UIViewController *viewController = state.guestViewController;
    if (viewController == nil) return;
    @try {
        NSString *title = LCNPStringFromObject(viewController.title);
        if (title.length > 0) state.title = title;
        NSString *dataUUID = LCNPStringFromObject(
            LCNPValueForKeySafe(viewController, @"dataUUID"));
        id appSceneViewController =
            LCNPCallObjectInstanceMethod(viewController, @"appSceneVC");
        if (appSceneViewController == nil) {
            appSceneViewController =
                LCNPValueForKeySafe(viewController, @"appSceneVC");
        }
        if (appSceneViewController != nil) {
            NSString *bundleId = LCNPStringFromObject(
                LCNPCallObjectInstanceMethod(appSceneViewController,
                                             @"bundleId"));
            if (bundleId.length == 0) {
                bundleId = LCNPStringFromObject(
                    LCNPValueForKeySafe(appSceneViewController, @"bundleId"));
            }
            if (bundleId.length > 0) state.bundleId = bundleId;
            if (dataUUID.length == 0) {
                dataUUID = LCNPStringFromObject(
                    LCNPValueForKeySafe(appSceneViewController, @"dataUUID"));
            }
        }
        if (dataUUID.length > 0) state.dataUUID = dataUUID;
    } @catch (NSException *exception) {
    }
}

- (void)installStateForViewController:(UIViewController *)viewController {
    if (viewController == nil || !viewController.isViewLoaded) return;
    UIView *guestView = viewController.view;
    if (guestView == nil) return;
    if (self.states == nil) self.states = [NSMutableArray array];
    LCNPGuestState *state = nil;
    for (LCNPGuestState *candidate in self.states) {
        if (candidate.guestViewController == viewController ||
            candidate.guestView == guestView) {
            state = candidate;
            break;
        }
    }
    if (state == nil) {
        id associated = objc_getAssociatedObject(guestView, LCNPGuestStateKey);
        if ([associated isKindOfClass:[LCNPGuestState class]]) {
            state = (LCNPGuestState *)associated;
        }
    }
    if (state == nil) {
        state = [[LCNPGuestState alloc] init];
        state.originalTransform = CGAffineTransformIdentity;
        state.originalAlpha = 1.0;
        objc_setAssociatedObject(guestView, LCNPGuestStateKey, state,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state.guestView = guestView;
    state.guestViewController = viewController;
    if (![self.states containsObject:state]) {
        [self.states addObject:state];
    }
    [self updateIdentifiersForState:state];
}

- (void)cleanupDeadStates {
    NSMutableArray<LCNPGuestState *> *alive = [NSMutableArray array];
    for (LCNPGuestState *state in self.states ?: @[]) {
        if (state.guestView != nil && state.guestViewController != nil) {
            [alive addObject:state];
        }
    }
    self.states = alive;
    if (self.lastVisibleState != nil &&
        ![alive containsObject:self.lastVisibleState]) {
        self.lastVisibleState = nil;
    }
    if (self.previousState != nil &&
        ![alive containsObject:self.previousState]) {
        self.previousState = nil;
    }
}

- (void)startHostMonitoring {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (self.monitoring) return;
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
            self.monitoring = NO;
        }
    });
}

- (void)pollTick {
    @try {
        for (UIViewController *viewController in
             [self discoverGuestViewControllers]) {
            @try {
                [self installStateForViewController:viewController];
            } @catch (NSException *exception) {
            }
        }
        [self cleanupDeadStates];
    } @catch (NSException *exception) {
    }
    @try {
        BOOL anyVisible = NO;
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        for (LCNPGuestState *state in self.states) {
            if (![self isStateForegroundVisible:state]) continue;
            anyVisible = YES;
            [self noteVisibleState:state];
            if (!state.transitioning &&
                now - state.lastSnapshotAt > 5.0) {
                [self captureSnapshotForState:state];
            }
        }
        [[LCNPDesktopManager sharedManager]
            guestVisibilityChanged:anyVisible];
        [[LCNPFloatingBallManager sharedManager]
            syncHostGuestVisible:anyVisible];
    } @catch (NSException *exception) {
    }
}

- (UIImage *)renderedImageFromView:(UIView *)view {
    if (view == nil || CGRectIsEmpty(view.bounds)) return nil;
    // 客体是远程场景视图：drawViewHierarchy 经常只得到空白/纯色。
    // snapshotViewAfterScreenUpdates 走系统合成，快照视图再渲染成图。
    UIView *snapshotView = [view snapshotViewAfterScreenUpdates:YES];
    if (snapshotView == nil) return nil;
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat defaultFormat];
    CGFloat width = CGRectGetWidth(view.bounds);
    format.scale = width > 0 ? MIN(1.0, 540.0 / width) : 1.0;
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
        initWithSize:view.bounds.size format:format];
    UIImage *image = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        [snapshotView drawViewHierarchyInRect:view.bounds
                           afterScreenUpdates:NO];
    }];
    return image.size.width > 0 && image.size.height > 0 ? image : nil;
}

- (BOOL)snapshotImageLooksBlank:(UIImage *)image {
    if (image == nil || image.CGImage == NULL) return YES;
    // 抽样 16x16：几乎全同色视为截到了空白/纯色底，不能覆盖旧真快照，
    // 切换器宁可用图标海报也不放空白蓝块/白块。
    const NSInteger side = 16;
    unsigned char pixels[16 * 16 * 4] = {0};
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        pixels, side, side, 8, side * 4, colorSpace,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colorSpace);
    if (context == NULL) return NO;
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), image.CGImage);
    CGContextRelease(context);
    NSInteger different = 0;
    for (NSInteger index = 1; index < side * side; index++) {
        NSInteger delta = 0;
        for (NSInteger channel = 0; channel < 3; channel++) {
            delta += labs((NSInteger)pixels[index * 4 + channel] -
                          (NSInteger)pixels[channel]);
        }
        if (delta > 36) different += 1;
    }
    return different < 4;
}

- (void)captureSnapshotForState:(LCNPGuestState *)state {
    UIView *guestView = state.guestView;
    if (guestView == nil || guestView.hidden ||
        CGRectIsEmpty(guestView.bounds)) {
        return;
    }
    @try {
        UIImage *image = [self renderedImageFromView:guestView];
        if ([self snapshotImageLooksBlank:image] &&
            guestView.window != nil) {
            // 客体视图本身截不到远程画面时截整个窗口再裁客体区域。
            UIImage *windowImage =
                [self renderedImageFromView:guestView.window];
            CGRect frame = [guestView convertRect:guestView.bounds toView:nil];
            CGFloat scale = windowImage.scale;
            CGRect crop = CGRectMake(frame.origin.x * scale,
                                     frame.origin.y * scale,
                                     frame.size.width * scale,
                                     frame.size.height * scale);
            CGImageRef cropped = windowImage.CGImage != NULL
                ? CGImageCreateWithImageInRect(windowImage.CGImage, crop)
                : NULL;
            if (cropped != NULL) {
                UIImage *croppedImage = [UIImage imageWithCGImage:cropped
                                                             scale:scale
                                                       orientation:UIImageOrientationUp];
                CGImageRelease(cropped);
                if (![self snapshotImageLooksBlank:croppedImage]) {
                    image = croppedImage;
                }
            }
        }
        if (image != nil && ![self snapshotImageLooksBlank:image]) {
            state.snapshotImage = image;
            state.lastSnapshotAt = [NSDate timeIntervalSinceReferenceDate];
        }
    } @catch (NSException *exception) {
        // 快照失败保留旧快照；都没有时切换器用图标海报。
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

- (UIView *)transitionCloneForState:(LCNPGuestState *)state
                              frame:(CGRect)frame {
    UIView *clone = [[UIView alloc] initWithFrame:frame];
    clone.clipsToBounds = YES;
    clone.layer.cornerCurve = kCACornerCurveContinuous;
    clone.userInteractionEnabled = NO;
    UIImage *snapshot = state.snapshotImage;
    if (snapshot != nil) {
        UIImageView *imageView = [[UIImageView alloc] initWithImage:snapshot];
        imageView.frame = clone.bounds;
        imageView.autoresizingMask =
            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        imageView.contentMode = UIViewContentModeScaleAspectFill;
        [clone addSubview:imageView];
        return clone;
    }
    // 没截到真画面也不许空白纯色：液态玻璃海报 + 桌面同源图标 + 名称。
    UIVisualEffectView *glass = LCNPCreateLiquidGlassView(28.0);
    glass.frame = clone.bounds;
    glass.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [clone addSubview:glass];
    LCNPAppModel *app = [self appForSwitcherState:state];
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[self iconForSwitcherState:state app:app]];
    CGFloat iconSize = MIN(112.0, MIN(CGRectGetWidth(frame),
                                      CGRectGetHeight(frame)) * 0.30);
    icon.frame = CGRectMake((CGRectGetWidth(frame) - iconSize) / 2.0,
                            (CGRectGetHeight(frame) - iconSize) / 2.0 - 18.0,
                            iconSize, iconSize);
    icon.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
        UIViewAutoresizingFlexibleRightMargin |
        UIViewAutoresizingFlexibleTopMargin |
        UIViewAutoresizingFlexibleBottomMargin;
    icon.layer.cornerRadius = iconSize * 0.225;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    icon.contentMode = UIViewContentModeScaleAspectFill;
    [clone addSubview:icon];
    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(
        24.0, CGRectGetMidY(frame) + iconSize / 2.0 - 6.0,
        MAX(0.0, CGRectGetWidth(frame) - 48.0), 28.0)];
    name.autoresizingMask = UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleTopMargin |
        UIViewAutoresizingFlexibleBottomMargin;
    name.text = app.displayName.length > 0 ? app.displayName
        : (state.title.length > 0 ? state.title : @"应用");
    name.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold];
    name.textColor = [UIColor whiteColor];
    name.textAlignment = NSTextAlignmentCenter;
    name.layer.shadowColor = [UIColor blackColor].CGColor;
    name.layer.shadowOpacity = 0.35;
    name.layer.shadowRadius = 6.0;
    name.layer.shadowOffset = CGSizeZero;
    [clone addSubview:name];
    return clone;
}

/// 在插件桌面之上播放客体快照圆角收回/展开。真实客体与 LC 原生列表
/// 同在 LC 主窗口，绝不直接缩放真实客体视图（会露原生列表）；
/// 桌面先同步露出，快照克隆在桌面上动画，客体在底下保活最小化/恢复。
- (void)animateTransitionCloneForState:(LCNPGuestState *)state
                             fromFrame:(CGRect)fromFrame
                               toFrame:(CGRect)toFrame
                          cornerRadius:(CGFloat)cornerRadius
                            completion:(void (^)(void))completion {
    UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
    if (scene == nil || CGRectIsEmpty(fromFrame) || CGRectIsEmpty(toFrame) ||
        UIAccessibilityIsReduceMotionEnabled()) {
        if (completion != nil) completion();
        return;
    }
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.frame = scene.coordinateSpace.bounds;
    // 桌面 Normal+1 之上、切换器 StatusBar+1 与悬浮球 StatusBar+2 之下。
    window.windowLevel = UIWindowLevelNormal + 2.0;
    window.backgroundColor = [UIColor clearColor];
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    root.view.userInteractionEnabled = NO;
    window.rootViewController = root;
    UIView *clone = [self transitionCloneForState:state frame:fromFrame];
    clone.layer.cornerRadius = cornerRadius;
    clone.layer.shadowColor = [UIColor blackColor].CGColor;
    clone.layer.shadowOpacity = 0.28;
    clone.layer.shadowRadius = 24.0;
    clone.layer.shadowOffset = CGSizeMake(0.0, 10.0);
    [root.view addSubview:clone];
    [self.transitionWindows addObject:window];
    window.hidden = NO;
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.44 delay:0.0
         usingSpringWithDamping:0.86 initialSpringVelocity:0.08
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        clone.frame = toFrame;
        clone.layer.cornerRadius =
            CGRectGetWidth(toFrame) < 120.0 ? 13.2 : 28.0;
        if (CGRectGetWidth(toFrame) < 120.0) {
            clone.alpha = 0.0;
        }
    } completion:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        window.hidden = YES;
        [strongSelf.transitionWindows removeObject:window];
        if (completion != nil) completion();
    }];
}

- (void)minimizeStateKeepingAlive:(LCNPGuestState *)state
                       generation:(NSUInteger)generation
                       completion:(void (^)(void))completion {
    UIView *guestView = state.guestView;
    BOOL minimizeAvailable = LCNPCallVoidInstanceMethod(
        state.guestViewController, @"minimizeWindow");
    if (!minimizeAvailable) {
        guestView.hidden = YES;
        state.hiddenFallback = YES;
        state.minimizedByPlugin = NO;
        [self restoreGuestViewAppearance:state];
        state.transitioning = NO;
        if (completion != nil) completion();
        return;
    }
    // LC minimizeWindow 自己还会缩放/淡出 0.3 秒，但此时插件桌面已同步
    // 盖在 LC 主窗口之上、快照克隆在桌面上收回，底下动画与原生列表
    // 全程看不见。先标记保活，轮询不误判前台。
    state.hiddenFallback = NO;
    state.minimizedByPlugin = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.42 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || state.dismissGeneration != generation) {
            if (completion != nil) completion();
            return;
        }
        if (!guestView.hidden) {
            guestView.hidden = YES;
            state.hiddenFallback = YES;
            state.minimizedByPlugin = NO;
        }
        [strongSelf restoreGuestViewAppearance:state];
        state.transitioning = NO;
        if (completion != nil) completion();
    });
}

- (void)dismissStateToDesktop:(LCNPGuestState *)state {
    [self dismissStateToDesktop:state animated:NO completion:nil];
}

- (void)dismissStateToDesktop:(LCNPGuestState *)state
                   completion:(void (^)(void))completion {
    [self dismissStateToDesktop:state animated:YES completion:completion];
}

/// animated=YES：单击回应用页，快照在插件桌面上收回图标；
/// animated=NO：切换应用时只保活最小化，切换器/目标客体盖住过程。
- (void)dismissStateToDesktop:(LCNPGuestState *)state
                     animated:(BOOL)animated
                   completion:(void (^)(void))completion {
    UIView *guestView = state.guestView;
    [self captureSnapshotForState:state];
    state.dismissGeneration += 1;
    NSUInteger generation = state.dismissGeneration;
    CGRect fromFrame = guestView != nil
        ? [guestView convertRect:guestView.bounds toView:nil]
        : [UIScreen mainScreen].bounds;
    if (CGRectIsEmpty(fromFrame)) {
        fromFrame = [UIScreen mainScreen].bounds;
    }
    CGRect targetFrame = [self targetFrameForState:state];
    if (!animated) {
        [self minimizeStateKeepingAlive:state
                             generation:generation
                             completion:completion];
        return;
    }
    // 顺序不能反：先同步露插件桌面并锁定，再最小化客体、播快照动画。
    // 旧顺序把桌面压到 LC 主窗口之下，客体一缩先露 LC 原生 App 列表，
    // 缩到中间才切插件桌面（视频 8.6 秒问题）。
    [[LCNPDesktopManager sharedManager] prepareDesktopForGuestReturn];
    __block BOOL minimizeFinished = NO;
    __block BOOL animationFinished = NO;
    void (^finishIfReady)(void) = ^{
        if (!minimizeFinished || !animationFinished) return;
        [self syncDesktopAfterGuestRemoval];
        if (completion != nil) completion();
    };
    [self minimizeStateKeepingAlive:state generation:generation completion:^{
        minimizeFinished = YES;
        finishIfReady();
    }];
    [self animateTransitionCloneForState:state
                               fromFrame:fromFrame
                                 toFrame:targetFrame
                            cornerRadius:28.0
                              completion:^{
        animationFinished = YES;
        finishIfReady();
    }];
}

- (BOOL)returnVisibleGuestToDesktop {
    return [self returnVisibleGuestToDesktopWithCompletion:nil];
}

- (BOOL)returnVisibleGuestToDesktopWithCompletion:
    (void (^)(void))completion {
    @try {
        [self dismissAppSwitcher];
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
        LCNPGuestState *topState = self.lastVisibleState != nil &&
            [visibleStates containsObject:self.lastVisibleState]
            ? self.lastVisibleState : visibleStates.firstObject;
        [self noteVisibleState:topState];
        // 动画开始前同步露插件桌面，全程只露桌面 + 快照收回图标。
        [[LCNPDesktopManager sharedManager] prepareDesktopForGuestReturn];

        __block NSUInteger remaining = visibleStates.count;
        __weak typeof(self) weakSelf = self;
        void (^oneFinished)(void) = ^{
            remaining -= 1;
            if (remaining > 0) return;
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return;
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
            // 只动画最上层客体，其余在桌面之下直接保活最小化。
            [self dismissStateToDesktop:state
                               animated:state == topState
                             completion:oneFinished];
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

#pragma mark 原生堆叠应用切换器

// 原生 iOS 上滑停留式切换器：壁纸强模糊背景，近全高大圆角卡左右
// 重叠堆叠，当前卡居中、邻卡露边，每卡上方小图标 + 应用名，底部只留
// 模糊 Dock 图标影。横滑吸附切换、点卡进入、上滑卡关闭、点空白回
// 应用页。只列已打开/运行中的客体（含最小化保活），未打开的已安装
// 应用绝不进卡片；已安装列表仅用于给运行客体匹配图标/名称。
// 预览用客体快照（前台定期保存、最小化前再截），没有快照用桌面
// 同源图标海报，绝不空白蓝块。

- (BOOL)isStateOpenedForSwitcher:(LCNPGuestState *)state {
    @try {
        UIView *guestView = state.guestView;
        UIViewController *guestViewController = state.guestViewController;
        // DecoratedAppSceneViewController 只在应用启动时创建并挂进
        // LC 的窗口宿主视图；未打开应用没有客体视图。关闭/退出后
        // 视图会从宿主摘除，这类残留状态也不能再进切换器。
        if (guestView == nil || guestViewController == nil ||
            guestView.superview == nil) {
            return NO;
        }
        id appSceneViewController =
            LCNPCallObjectInstanceMethod(guestViewController, @"appSceneVC");
        if (appSceneViewController == nil) {
            appSceneViewController =
                LCNPValueForKeySafe(guestViewController, @"appSceneVC");
        }
        if (appSceneViewController != nil &&
            [appSceneViewController respondsToSelector:
                NSSelectorFromString(@"isAppRunning")]) {
            id running = LCNPValueForKeySafe(appSceneViewController,
                                             @"isAppRunning");
            if ([running isKindOfClass:[NSNumber class]] &&
                ![running boolValue] &&
                ![self isStateForegroundVisible:state]) {
                // 刚启动、进程号还没回填时客体在前台，上面已放行；
                // 非前台且进程已不在，就是已退出/已关闭，不留卡。
                return NO;
            }
        }
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (NSArray<LCNPGuestState *> *)orderedSwitcherStates {
    for (UIViewController *viewController in [self discoverGuestViewControllers]) {
        [self installStateForViewController:viewController];
    }
    [self cleanupDeadStates];
    NSMutableArray<LCNPGuestState *> *ordered = [NSMutableArray array];
    // 当前可见在前，上一个其次，其余按发现顺序；隐藏保活的也算运行中。
    // 数据源只有已打开客体状态，绝不拿全部已安装应用补卡。
    for (LCNPGuestState *candidate in @[self.lastVisibleState ?: [NSNull null],
                                        self.previousState ?: [NSNull null]]) {
        if ([candidate isKindOfClass:[LCNPGuestState class]] &&
            [self isStateOpenedForSwitcher:candidate] &&
            ![ordered containsObject:candidate]) {
            [ordered addObject:candidate];
        }
    }
    for (LCNPGuestState *state in self.states) {
        if ([self isStateOpenedForSwitcher:state] &&
            ![ordered containsObject:state]) {
            [ordered addObject:state];
        }
    }
    return ordered;
}

- (LCNPAppModel *)appForSwitcherState:(LCNPGuestState *)state {
    NSArray<LCNPAppModel *> *apps =
        [[LCNPDesktopManager sharedManager] installedAppsForSwitcherIconLookup];
    for (LCNPAppModel *app in apps) {
        if ([self state:state matchesApp:app]) return app;
    }
    // 强标识对不上时再按标题兜底找图标（只用于显示/启动入口，
    // 关闭仍按原客体对象，不会关错应用）。
    if (state.title.length > 0) {
        for (LCNPAppModel *app in apps) {
            if ([app.displayName isEqualToString:state.title] ||
                [app.folderName isEqualToString:state.title]) {
                return app;
            }
        }
    }
    return nil;
}

- (BOOL)presentAppSwitcher {
    @try {
        NSArray<LCNPGuestState *> *states = [self orderedSwitcherStates];
        if (states.count == 0) return NO;
        // 打开前给前台客体补一张最新快照，卡片预览是真画面。
        for (LCNPGuestState *state in states) {
            if ([self isStateForegroundVisible:state]) {
                [self captureSnapshotForState:state];
            }
        }
        LCNPGuestState *previouslySelected = nil;
        if (self.switcherPresented && self.switcherSelectedIndex >= 0 &&
            self.switcherSelectedIndex < (NSInteger)self.switcherStates.count) {
            previouslySelected =
                self.switcherStates[self.switcherSelectedIndex];
        }
        self.switcherStates = states;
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
        self.switcherSelectedIndex = MAX(0, MIN(selected,
                                                (NSInteger)states.count - 1));
        if (![self ensureSwitcherWindow]) return NO;
        self.switcherPresented = YES;
        self.switcherWindow.hidden = NO;
        [self buildAppSwitcherAnimated:YES];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

- (void)dismissAppSwitcher {
    if (!self.switcherPresented && self.switcherWindow == nil) return;
    self.switcherPresented = NO;
    UIWindow *window = self.switcherWindow;
    self.switcherWindow = nil;
    self.switcherRootViewController = nil;
    self.switcherScrollView = nil;
    self.switcherDockScrollView = nil;
    self.switcherStates = nil;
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

- (BOOL)ensureSwitcherWindow {
    UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
    if (scene == nil) return NO;
    if (self.switcherWindow != nil) {
        if (self.switcherWindow.windowScene != scene) {
            self.switcherWindow.windowScene = scene;
        }
        self.switcherWindow.frame = scene.coordinateSpace.bounds;
        self.switcherWindow.alpha = 1.0;
        return YES;
    }
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
    window.frame = scene.coordinateSpace.bounds;
    // 盖住客体与桌面，但在悬浮球（StatusBar+2）之下，球手势仍可达。
    window.windowLevel = UIWindowLevelStatusBar + 1.0;
    window.backgroundColor = [UIColor clearColor];
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    window.rootViewController = root;
    self.switcherWindow = window;
    self.switcherRootViewController = root;
    window.hidden = NO;
    return YES;
}

- (UIImage *)iconForSwitcherState:(LCNPGuestState *)state
                              app:(LCNPAppModel *)app {
    // 与桌面同源：同一模型、同一缓存、同一加载路径。
    UIImage *icon = [app cachedIconImage] ?: [app iconImage];
    if (icon != nil) return icon;
    LCNPAppModel *placeholder = [[LCNPAppModel alloc] init];
    return [placeholder placeholderIconImage];
}

- (UIImage *)switcherWallpaperImage {
    static UIImage *cachedImage = nil;
    static NSUInteger cachedLength = 0;
    static NSUInteger cachedHash = 0;
    @try {
        NSData *data = [LCNPSettings customWallpaperData];
        if (data.length == 0 || data.length > 16 * 1024 * 1024) {
            cachedImage = nil;
            cachedLength = 0;
            cachedHash = 0;
            return nil;
        }
        NSUInteger hash = data.hash;
        if (cachedImage != nil && cachedLength == data.length &&
            cachedHash == hash) {
            return cachedImage;
        }
        UIImage *image = [UIImage imageWithData:data];
        if (image == nil || image.size.width <= 0 ||
            image.size.height <= 0) {
            return nil;
        }
        cachedImage = image;
        cachedLength = data.length;
        cachedHash = hash;
        return image;
    } @catch (NSException *exception) {
        return nil;
    }
}

- (UIView *)switcherPreviewForState:(LCNPGuestState *)state
                                app:(LCNPAppModel *)app
                              frame:(CGRect)frame {
    UIView *preview = [[UIView alloc] initWithFrame:frame];
    preview.layer.cornerRadius =
        MIN(38.0, MAX(28.0, CGRectGetWidth(frame) * 0.13));
    preview.layer.cornerCurve = kCACornerCurveContinuous;
    // 预览本体不裁剪，卡片阴影才能露出来；快照/玻璃子层各自圆角裁剪。
    preview.clipsToBounds = NO;
    preview.userInteractionEnabled = NO;
    preview.layer.borderWidth = 0.5;
    preview.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
    UIImage *snapshot = state.snapshotImage;
    if (snapshot != nil && ![self snapshotImageLooksBlank:snapshot]) {
        UIImageView *imageView = [[UIImageView alloc] initWithImage:snapshot];
        imageView.frame = preview.bounds;
        imageView.autoresizingMask =
            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        imageView.contentMode = UIViewContentModeScaleAspectFill;
        imageView.layer.cornerRadius = preview.layer.cornerRadius;
        imageView.layer.cornerCurve = kCACornerCurveContinuous;
        imageView.clipsToBounds = YES;
        [preview addSubview:imageView];
        return preview;
    }
    // 保活客体没快照：液态玻璃海报 + 大图标 + 名称，不许空白。
    UIVisualEffectView *glass =
        LCNPCreateLiquidGlassView(preview.layer.cornerRadius);
    glass.frame = preview.bounds;
    glass.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [preview addSubview:glass];
    CGFloat iconSize = MIN(104.0, CGRectGetWidth(frame) * 0.36);
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[self iconForSwitcherState:state app:app]];
    icon.frame = CGRectMake((CGRectGetWidth(frame) - iconSize) / 2.0,
                            (CGRectGetHeight(frame) - iconSize) / 2.0 - 20.0,
                            iconSize, iconSize);
    icon.layer.cornerRadius = iconSize * 0.225;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    icon.contentMode = UIViewContentModeScaleAspectFill;
    [preview addSubview:icon];
    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(
        20.0, CGRectGetMidY(frame) + iconSize / 2.0 - 8.0,
        MAX(0.0, CGRectGetWidth(frame) - 40.0), 28.0)];
    name.text = app.displayName.length > 0 ? app.displayName
        : (state.title.length > 0 ? state.title : @"应用");
    name.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold];
    name.textColor = [UIColor whiteColor];
    name.textAlignment = NSTextAlignmentCenter;
    name.layer.shadowColor = [UIColor blackColor].CGColor;
    name.layer.shadowOpacity = 0.35;
    name.layer.shadowRadius = 6.0;
    name.layer.shadowOffset = CGSizeZero;
    [preview addSubview:name];
    return preview;
}

- (void)buildAppSwitcherAnimated:(BOOL)animated {
    UIView *rootView = self.switcherRootViewController.view;
    if (rootView == nil || self.switcherWindow == nil) return;
    for (UIView *subview in [rootView.subviews copy]) {
        [subview removeFromSuperview];
    }
    for (UIGestureRecognizer *gesture in [rootView.gestureRecognizers copy]) {
        if ([gesture.name isEqualToString:@"LCNPSwitcherBackdropTap"]) {
            [rootView removeGestureRecognizer:gesture];
        }
    }
    self.switcherScrollView = nil;
    self.switcherDockScrollView = nil;
    CGRect bounds = self.switcherWindow.bounds;
    rootView.frame = bounds;
    self.switcherBuiltSize = bounds.size;
    UIEdgeInsets safe = self.switcherWindow.safeAreaInsets;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    BOOL landscape = width > height;
    NSUInteger count = self.switcherStates.count;
    if (count > 0) {
        self.switcherSelectedIndex = MAX(0, MIN(self.switcherSelectedIndex,
                                                (NSInteger)count - 1));
    }

    // 背景：插件桌面壁纸本身强模糊（自定义壁纸优先，没有就用桌面
    // 同款渐变），色彩透出来；底部压一层暗渐变托住模糊 Dock 图标影，
    // 照原生上滑停留时壁纸虚化、Dock 只剩影子的样子。
    UIImage *wallpaper = [self switcherWallpaperImage];
    if (wallpaper != nil) {
        UIImageView *wallpaperView =
            [[UIImageView alloc] initWithImage:wallpaper];
        wallpaperView.frame = CGRectInset(bounds, -24.0, -24.0);
        wallpaperView.contentMode = UIViewContentModeScaleAspectFill;
        wallpaperView.clipsToBounds = YES;
        wallpaperView.userInteractionEnabled = NO;
        [rootView addSubview:wallpaperView];
    } else {
        UIView *gradientView = [[UIView alloc] initWithFrame:bounds];
        gradientView.userInteractionEnabled = NO;
        CAGradientLayer *gradient = [CAGradientLayer layer];
        gradient.frame = bounds;
        gradient.colors = @[
            (id)[UIColor colorWithRed:0.08 green:0.10 blue:0.34
                                alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.24 green:0.16 blue:0.52
                                alpha:1.0].CGColor,
            (id)[UIColor colorWithRed:0.04 green:0.42 blue:0.54
                                alpha:1.0].CGColor,
        ];
        gradient.locations = @[@0.0, @0.55, @1.0];
        gradient.startPoint = CGPointMake(0.0, 0.0);
        gradient.endPoint = CGPointMake(1.0, 1.0);
        [gradientView.layer addSublayer:gradient];
        [rootView addSubview:gradientView];
    }
    UIVisualEffectView *backdrop = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect
            effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    backdrop.frame = bounds;
    backdrop.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.userInteractionEnabled = NO;
    [rootView addSubview:backdrop];
    UIView *shade = [[UIView alloc] initWithFrame:bounds];
    shade.userInteractionEnabled = NO;
    shade.backgroundColor =
        [UIColor colorWithWhite:0.0 alpha:0.16];
    [rootView addSubview:shade];
    UIView *bottomShadeView = [[UIView alloc] initWithFrame:CGRectMake(
        0.0, height * 0.62, width, height * 0.38)];
    bottomShadeView.userInteractionEnabled = NO;
    CAGradientLayer *bottomShade = [CAGradientLayer layer];
    bottomShade.frame = bottomShadeView.bounds;
    bottomShade.colors = @[
        (id)[UIColor colorWithWhite:0.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:0.0 alpha:0.42].CGColor,
    ];
    bottomShade.locations = @[@0.0, @1.0];
    [bottomShadeView.layer addSublayer:bottomShade];
    [rootView addSubview:bottomShadeView];
    UITapGestureRecognizer *backdropTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleSwitcherBackdropTap)];
    backdropTap.delegate = self;
    backdropTap.name = @"LCNPSwitcherBackdropTap";
    [rootView addGestureRecognizer:backdropTap];

    // 照参考图比例：图标+名称在卡上方，预览近全高；底部只留一排
    // 模糊 Dock 图标影，不再放搜索胶囊和玻璃 Dock 容器。
    CGFloat dockHeight = 76.0;
    CGFloat dockTop = height - safe.bottom - dockHeight - 12.0;
    CGFloat cardTop = safe.top + (landscape ? 18.0 : 30.0);
    CGFloat cardBottom = dockTop - (landscape ? 14.0 : 26.0);
    CGFloat cardWidth = landscape
        ? MIN(width * 0.42, height * 0.62)
        : MIN(width * 0.60, 300.0);
    CGFloat cardHeight = MAX(240.0, cardBottom - cardTop);
    // 步距明显小于卡宽形成左右重叠堆叠，邻卡只露边和上方标题。
    CGFloat stride = cardWidth * 0.88;
    self.switcherCardStride = stride;

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:bounds];
    scroll.delegate = self;
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.showsVerticalScrollIndicator = NO;
    scroll.decelerationRate = UIScrollViewDecelerationRateFast;
    scroll.backgroundColor = [UIColor clearColor];
    scroll.contentSize = CGSizeMake(
        width + stride * MAX((NSInteger)0, (NSInteger)count - 1), height);
    [rootView addSubview:scroll];
    self.switcherScrollView = scroll;

    for (NSUInteger index = 0; index < count; index++) {
        CGFloat centerX = width / 2.0 + index * stride;
        UIView *card = [self addSwitcherCardAtIndex:index
                                             center:CGPointMake(
                                                 centerX,
                                                 cardTop + cardHeight / 2.0)
                                               size:CGSizeMake(cardWidth,
                                                               cardHeight)
                                             scroll:scroll];
        // 当前卡最前，越远的邻卡越靠后，左右都形成堆叠。
        card.layer.zPosition =
            100.0 - fabs((CGFloat)index -
                         (CGFloat)self.switcherSelectedIndex) * 10.0;
    }
    [scroll setContentOffset:CGPointMake(
        self.switcherSelectedIndex * stride, 0.0) animated:NO];

    // 底部 Dock 只剩模糊图标影：无玻璃容器、无搜索胶囊，图标仍可点
    // 选/进入，但视觉上像原生切换器底下虚化的 Dock。
    CGFloat dockWidth = MIN(width - safe.left - safe.right - 20.0,
                            MAX(120.0, count * 72.0 + 16.0));
    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(
        (width - dockWidth) / 2.0, dockTop, dockWidth, dockHeight)];
    dock.backgroundColor = [UIColor clearColor];
    [rootView addSubview:dock];

    UIScrollView *dockScroll = [[UIScrollView alloc]
        initWithFrame:CGRectMake(8.0, 0.0, MAX(0.0, dockWidth - 16.0),
                                 dockHeight)];
    dockScroll.showsHorizontalScrollIndicator = NO;
    dockScroll.showsVerticalScrollIndicator = NO;
    dockScroll.backgroundColor = [UIColor clearColor];
    [dock addSubview:dockScroll];
    self.switcherDockScrollView = dockScroll;

    CGFloat viewportWidth = CGRectGetWidth(dockScroll.bounds);
    CGFloat fixedSlotWidth = 72.0;
    BOOL fits = count * fixedSlotWidth <= viewportWidth;
    CGFloat slotWidth = fits && count > 0
        ? viewportWidth / count : fixedSlotWidth;
    dockScroll.contentSize = CGSizeMake(MAX(viewportWidth, count * slotWidth),
                                        dockHeight);
    for (NSUInteger index = 0; index < count; index++) {
        LCNPGuestState *state = self.switcherStates[index];
        LCNPAppModel *app = [self appForSwitcherState:state];
        UIView *item = [[UIView alloc] initWithFrame:CGRectMake(
            index * slotWidth, 0.0, slotWidth, dockHeight)];
        item.tag = (NSInteger)index;
        item.layer.name = @"LCNPSwitcherDockItem";
        NSString *name = app.displayName.length > 0 ? app.displayName
            : (state.title.length > 0 ? state.title : @"应用");
        item.isAccessibilityElement = YES;
        item.accessibilityTraits = UIAccessibilityTraitButton;
        item.accessibilityLabel = name;
        item.accessibilityHint = @"点按切换到此应用";
        CGFloat iconSize = 56.0;
        UIImageView *icon = [[UIImageView alloc]
            initWithImage:[self iconForSwitcherState:state app:app]];
        icon.tag = 9202;
        icon.frame = CGRectMake((slotWidth - iconSize) / 2.0, 10.0,
                                iconSize, iconSize);
        icon.alpha = 0.58;
        icon.layer.cornerRadius = iconSize * 0.24;
        icon.layer.cornerCurve = kCACornerCurveContinuous;
        icon.clipsToBounds = YES;
        icon.contentMode = UIViewContentModeScaleAspectFill;
        icon.userInteractionEnabled = NO;
        [item addSubview:icon];
        UIView *ring = [[UIView alloc]
            initWithFrame:CGRectInset(icon.frame, -3.0, -3.0)];
        ring.tag = 9203;
        ring.backgroundColor = [UIColor clearColor];
        ring.layer.cornerRadius = (iconSize + 6.0) * 0.24;
        ring.layer.cornerCurve = kCACornerCurveContinuous;
        ring.layer.borderWidth = 2.0;
        ring.layer.borderColor = [UIColor clearColor].CGColor;
        ring.userInteractionEnabled = NO;
        [item addSubview:ring];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
            initWithTarget:self action:@selector(handleSwitcherDockTap:)];
        tap.delegate = self;
        tap.name = @"LCNPSwitcherCardTap";
        [item addGestureRecognizer:tap];
        [dockScroll addSubview:item];
    }

    UIVisualEffectView *dockBlur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect
            effectWithStyle:UIBlurEffectStyleRegular]];
    dockBlur.frame = dock.bounds;
    dockBlur.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dockBlur.userInteractionEnabled = NO;
    dockBlur.alpha = 0.62;
    // 上下边缘渐隐，避免模糊层露出矩形容器边。
    CAGradientLayer *dockBlurMask = [CAGradientLayer layer];
    dockBlurMask.frame = dockBlur.bounds;
    dockBlurMask.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:1.0].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
    ];
    dockBlurMask.locations = @[@0.0, @0.22, @0.78, @1.0];
    dockBlur.layer.mask = dockBlurMask;
    [dock addSubview:dockBlur];

    [self refreshSwitcherSelectionAnimated:NO];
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
    } else {
        rootView.alpha = 1.0;
    }
}

- (UIView *)addSwitcherCardAtIndex:(NSUInteger)index
                            center:(CGPoint)center
                              size:(CGSize)size
                            scroll:(UIScrollView *)scroll {
    LCNPGuestState *state = self.switcherStates[index];
    LCNPAppModel *app = [self appForSwitcherState:state];
    UIView *card = [[UIView alloc]
        initWithFrame:CGRectMake(center.x - size.width / 2.0,
                                 center.y - size.height / 2.0,
                                 size.width, size.height)];
    card.tag = (NSInteger)index;
    card.layer.name = @"LCNPSwitcherCard";
    card.backgroundColor = [UIColor clearColor];
    NSString *name = app.displayName.length > 0 ? app.displayName
        : (state.title.length > 0 ? state.title : @"应用");
    card.isAccessibilityElement = YES;
    card.accessibilityTraits = UIAccessibilityTraitButton;
    card.accessibilityLabel = name;
    card.accessibilityHint = @"点按进入，上滑关闭";

    // 顶部图标 + 名称（原生切换器式）。
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[self iconForSwitcherState:state app:app]];
    icon.frame = CGRectMake(2.0, 0.0, 34.0, 34.0);
    icon.layer.cornerRadius = 8.0;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    icon.contentMode = UIViewContentModeScaleAspectFill;
    icon.userInteractionEnabled = NO;
    [card addSubview:icon];

    UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(
        44.0, 0.0, MAX(40.0, size.width - 52.0), 34.0)];
    nameLabel.text = name;
    nameLabel.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold];
    nameLabel.textColor = [UIColor whiteColor];
    nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    nameLabel.layer.shadowColor = [UIColor blackColor].CGColor;
    nameLabel.layer.shadowOpacity = 0.35;
    nameLabel.layer.shadowRadius = 6.0;
    nameLabel.layer.shadowOffset = CGSizeZero;
    nameLabel.userInteractionEnabled = NO;
    [card addSubview:nameLabel];

    UIView *preview = [self switcherPreviewForState:state app:app
        frame:CGRectMake(0.0, 46.0, size.width,
                         MAX(120.0, size.height - 46.0))];
    preview.layer.shadowColor = [UIColor blackColor].CGColor;
    preview.layer.shadowOpacity = 0.34;
    preview.layer.shadowRadius = 26.0;
    preview.layer.shadowOffset = CGSizeMake(0.0, 12.0);
    [card addSubview:preview];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleSwitcherCardTap:)];
    tap.delegate = self;
    tap.name = @"LCNPSwitcherCardTap";
    [card addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleSwitcherCardPan:)];
    pan.delegate = self;
    [card addGestureRecognizer:pan];
    [scroll addSubview:card];
    return card;
}

- (void)refreshSwitcherSelectionAnimated:(BOOL)animated {
    if (!self.switcherPresented || self.switcherStates.count == 0) return;
    NSInteger selected = MAX(0, MIN(self.switcherSelectedIndex,
                                    (NSInteger)self.switcherStates.count - 1));
    self.switcherSelectedIndex = selected;
    for (UIView *card in self.switcherScrollView.subviews) {
        if (![card.layer.name isEqualToString:@"LCNPSwitcherCard"]) continue;
        BOOL isSelected = card.tag == selected;
        card.layer.zPosition =
            100.0 - fabs((CGFloat)card.tag - (CGFloat)selected) * 10.0;
        CGFloat scale = isSelected ? 1.0 : 0.965;
        CGFloat alpha = isSelected ? 1.0 : 0.88;
        void (^changes)(void) = ^{
            card.transform = CGAffineTransformMakeScale(scale, scale);
            card.alpha = alpha;
        };
        if (animated && !UIAccessibilityIsReduceMotionEnabled() &&
            !self.switcherScrollView.isDragging) {
            [UIView animateWithDuration:0.22 animations:changes];
        } else {
            changes();
        }
    }
    for (UIView *item in self.switcherDockScrollView.subviews) {
        if (![item.layer.name isEqualToString:@"LCNPSwitcherDockItem"]) {
            continue;
        }
        BOOL isSelected = item.tag == selected;
        UIImageView *icon = (UIImageView *)[item viewWithTag:9202];
        UIView *ring = [item viewWithTag:9203];
        void (^changes)(void) = ^{
            icon.transform = isSelected
                ? CGAffineTransformMakeScale(1.06, 1.06)
                : CGAffineTransformIdentity;
            icon.alpha = isSelected ? 0.72 : 0.52;
            ring.layer.borderColor = [UIColor clearColor].CGColor;
        };
        if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
            [UIView animateWithDuration:0.22 animations:changes];
        } else {
            changes();
        }
        if (isSelected && self.switcherDockScrollView != nil &&
            !self.switcherDockScrollView.isDragging) {
            [self.switcherDockScrollView scrollRectToVisible:item.frame
                                                     animated:animated];
        }
    }
}

- (void)scrollSwitcherToIndex:(NSInteger)index animated:(BOOL)animated {
    if (index < 0 || index >= (NSInteger)self.switcherStates.count) return;
    self.switcherSelectedIndex = index;
    [self.switcherScrollView
        setContentOffset:CGPointMake(index * self.switcherCardStride, 0.0)
                animated:animated];
    [self refreshSwitcherSelectionAnimated:animated];
}

- (void)handleSwitcherBackdropTap {
    // 点空白回应用页：有前台客体就收起保活回桌面，已在桌面直接露桌面。
    [self dismissAppSwitcher];
    if (![self returnVisibleGuestToDesktop]) {
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
    }
}

- (void)activateSwitcherStateAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.switcherStates.count) return;
    LCNPGuestState *state = self.switcherStates[index];
    LCNPAppModel *app = [self appForSwitcherState:state];
    BOOL alreadyVisible = [self isStateForegroundVisible:state];
    [self dismissAppSwitcher];
    if (alreadyVisible) {
        [self activateStateDirectly:state];
        return;
    }
    if (app != nil) {
        [[LCNPDesktopManager sharedManager] launchAppFromFloatingDock:app];
        return;
    }
    [self activateStateDirectly:state];
}

- (void)handleSwitcherCardTap:(UITapGestureRecognizer *)gesture {
    [self activateSwitcherStateAtIndex:gesture.view.tag];
}

- (void)handleSwitcherDockTap:(UITapGestureRecognizer *)gesture {
    NSInteger index = gesture.view.tag;
    if (index != self.switcherSelectedIndex) {
        [self scrollSwitcherToIndex:index animated:YES];
    } else {
        [self activateSwitcherStateAtIndex:index];
    }
}

- (void)closeSwitcherStateAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.switcherStates.count) return;
    LCNPGuestState *state = self.switcherStates[index];
    LCNPAppModel *app = [self appForSwitcherState:state];
    __weak typeof(self) weakSelf = self;
    void (^refresh)(void) = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || !strongSelf.switcherPresented) return;
        NSArray<LCNPGuestState *> *states =
            [strongSelf orderedSwitcherStates];
        if (states.count == 0) {
            [strongSelf dismissAppSwitcher];
            [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
            return;
        }
        strongSelf.switcherStates = states;
        strongSelf.switcherSelectedIndex = MAX(0, MIN(
            strongSelf.switcherSelectedIndex, (NSInteger)states.count - 1));
        [strongSelf buildAppSwitcherAnimated:YES];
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
                                 (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), refresh);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if ([gestureRecognizer.name isEqualToString:@"LCNPSwitcherBackdropTap"]) {
        UIView *rootView = self.switcherRootViewController.view;
        CGPoint rootPoint = [touch locationInView:rootView];
        // 底部模糊 Dock 图标在根视图上层，点它们不算点空白。
        if (self.switcherDockScrollView != nil) {
            UIView *dock = self.switcherDockScrollView.superview;
            if (dock != nil && CGRectContainsPoint(dock.frame, rootPoint)) {
                return NO;
            }
        }
        CGPoint point = [touch locationInView:self.switcherScrollView];
        for (UIView *card in self.switcherScrollView.subviews) {
            if (![card.layer.name isEqualToString:@"LCNPSwitcherCard"]) {
                continue;
            }
            if (CGRectContainsPoint(card.frame, point)) return NO;
        }
        return YES;
    }
    if ([gestureRecognizer.name isEqualToString:@"LCNPSwitcherCardTap"]) {
        return ![touch.view isKindOfClass:[UIButton class]];
    }
    return YES;
}

- (NSInteger)nearestSwitcherIndexForOffset:(CGFloat)offsetX {
    if (self.switcherCardStride <= 0 || self.switcherStates.count == 0) {
        return 0;
    }
    NSInteger index = (NSInteger)llround(offsetX / self.switcherCardStride);
    return MAX(0, MIN(index, (NSInteger)self.switcherStates.count - 1));
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.switcherScrollView ||
        !scrollView.isDragging) {
        return;
    }
    NSInteger index = [self nearestSwitcherIndexForOffset:
        scrollView.contentOffset.x];
    if (index != self.switcherSelectedIndex) {
        self.switcherSelectedIndex = index;
        [self refreshSwitcherSelectionAnimated:NO];
    }
}

- (void)scrollViewWillEndDragging:(UIScrollView *)scrollView
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)targetContentOffset {
    if (scrollView != self.switcherScrollView) return;
    // 横滑吸附到最近卡片居中（步距吸附，不是整页 paging）。
    CGFloat projected = targetContentOffset->x + velocity.x * 120.0;
    NSInteger index = [self nearestSwitcherIndexForOffset:projected];
    targetContentOffset->x = index * self.switcherCardStride;
    self.switcherSelectedIndex = index;
    [self refreshSwitcherSelectionAnimated:YES];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint velocity = [(UIPanGestureRecognizer *)gestureRecognizer
            velocityInView:gestureRecognizer.view];
        // 只接竖直上滑关卡，横滑留给切换器滚动。
        return velocity.y < -40.0 && fabs(velocity.y) > fabs(velocity.x);
    }
    return YES;
}

- (void)handleSwitcherCardPan:(UIPanGestureRecognizer *)gesture {
    UIView *card = gesture.view;
    CGPoint translation = [gesture translationInView:card.superview];
    if (gesture.state == UIGestureRecognizerStateChanged) {
        CGFloat y = MIN(0.0, translation.y);
        card.transform = CGAffineTransformMakeTranslation(0.0, y);
        card.alpha = MAX(0.25, 1.0 + y / 320.0);
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        CGPoint velocity = [gesture velocityInView:card.superview];
        CGFloat projected = translation.y + velocity.y * 0.18;
        BOOL shouldClose = translation.y < -90.0 || projected < -180.0;
        if (shouldClose &&
            gesture.state == UIGestureRecognizerStateEnded) {
            NSInteger index = card.tag;
            [UIView animateWithDuration:0.26 animations:^{
                card.transform = CGAffineTransformMakeTranslation(
                    0.0, -CGRectGetHeight(card.bounds));
                card.alpha = 0.0;
            } completion:^(BOOL finished) {
                [self closeSwitcherStateAtIndex:index];
            }];
        } else {
            [UIView animateWithDuration:0.28 delay:0
                 usingSpringWithDamping:0.82 initialSpringVelocity:0.2
                                options:UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                card.transform = CGAffineTransformIdentity;
                card.alpha = 1.0;
            } completion:^(BOOL finished) {
                [self refreshSwitcherSelectionAnimated:NO];
            }];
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
        // 还有客体在收起/最小化中：插件桌面已同步盖在 LC 主窗口之上，
        // 这时不能按“客体仍可见”把桌面藏掉，否则只剩原生列表。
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
    BOOL wasVisible = [self isStateForegroundVisible:state];
    if (wasVisible) [self captureSnapshotForState:state];
    state.transitioning = YES;
    state.originalTransform = guestView.transform;
    state.originalCornerRadius = guestView.layer.cornerRadius;
    state.originalClipsToBounds = guestView.clipsToBounds;
    state.originalAlpha = guestView.alpha;

    void (^finishClose)(void) = ^{
        BOOL closed = LCNPCallVoidInstanceMethod(state.guestViewController,
                                                 @"closeWindow");
        if (!closed) {
            guestView.hidden = YES;
            state.hiddenFallback = YES;
            state.minimizedByPlugin = NO;
        } else {
            [self.states removeObject:state];
        }
        [self restoreGuestViewAppearance:state];
        state.transitioning = NO;
        [self syncDesktopAfterGuestRemoval];
        if (completion != nil) completion();
    };

    if (!wasVisible || self.switcherPresented) {
        // 切换器里上滑关闭：卡片已飞走，直接真关闭并刷新切换器。
        finishClose();
        return YES;
    }
    // 前台真关闭：先同步露插件桌面，快照收回图标，客体在底下关闭，
    // 全程不露 LC 原生列表。
    [[LCNPDesktopManager sharedManager] prepareDesktopForGuestReturn];
    CGRect fromFrame = [guestView convertRect:guestView.bounds toView:nil];
    if (CGRectIsEmpty(fromFrame)) fromFrame = [UIScreen mainScreen].bounds;
    CGRect targetFrame = CGRectIsEmpty(iconFrame)
        ? [self targetFrameForState:state] : iconFrame;
    [self animateTransitionCloneForState:state
                               fromFrame:fromFrame
                                 toFrame:targetFrame
                            cornerRadius:28.0
                              completion:finishClose];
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
            [self dismissStateToDesktop:state animated:NO completion:nil];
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
    // 单击回应用页是 minimize 保活：再点图标必须恢复原客体，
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
    state.hiddenFallback = NO;
    state.dismissGeneration += 1;
    state.transitioning = YES;
    // 桌面同步盖在 LC 主窗口之上，快照克隆从图标展开到全屏；
    // 真实客体在底下恢复全屏，动画完才藏桌面露客体，不闪原生列表。
    [[LCNPDesktopManager sharedManager]
        showDesktopUnderGuestWindow:guestView.window];
    guestView.hidden = NO;
    [self restoreGuestViewAppearance:state];
    if (guestView.alpha <= 0.01) guestView.alpha = 1.0;
    [guestView.window bringSubviewToFront:guestView];
    CGRect fromFrame = CGRectIsEmpty(iconFrame)
        ? [self targetFrameForState:state] : iconFrame;
    CGRect toFrame = [guestView convertRect:guestView.bounds toView:nil];
    if (CGRectIsEmpty(toFrame)) toFrame = [UIScreen mainScreen].bounds;
    __weak typeof(self) weakSelf = self;
    [self animateTransitionCloneForState:state
                               fromFrame:fromFrame
                                 toFrame:toFrame
                            cornerRadius:13.2
                              completion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;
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
        overlay.backgroundColor = [UIColor clearColor];
        UIViewController *overlayController = [[UIViewController alloc] init];
        overlayController.view.backgroundColor = [UIColor clearColor];
        overlay.rootViewController = overlayController;
        self.classicOverlayWindow = overlay;

        UIVisualEffectView *backdrop = LCNPCreateLiquidGlassBackdropView();
        backdrop.frame = screenBounds;
        backdrop.autoresizingMask =
            UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [overlayController.view addSubview:backdrop];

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

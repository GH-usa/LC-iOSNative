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
@end

@implementation LCNPGuestManager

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

#pragma mark 原生堆叠应用切换器（双击）

// 原生 iOS 上滑停留式切换器：横向堆叠卡，当前卡居中、左右露出相邻卡，
// 顶部图标 + 名称，底部搜索胶囊 + 应用坞。横滑吸附切换、点卡进入、
// 上滑卡关闭、点空白回应用页。预览用客体快照（前台定期保存、
// 最小化前再截），没有快照用桌面同源图标海报，绝不空白蓝块。

- (NSArray<LCNPGuestState *> *)orderedSwitcherStates {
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

- (LCNPAppModel *)appForSwitcherState:(LCNPGuestState *)state {
    NSArray<LCNPAppModel *> *apps =
        [[LCNPDesktopManager sharedManager] allAppsForAppSwitcher];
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

- (UIView *)switcherPreviewForState:(LCNPGuestState *)state
                                app:(LCNPAppModel *)app
                              frame:(CGRect)frame {
    UIView *preview = [[UIView alloc] initWithFrame:frame];
    preview.layer.cornerRadius = 28.0;
    preview.layer.cornerCurve = kCACornerCurveContinuous;
    preview.clipsToBounds = YES;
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
        [preview addSubview:imageView];
        return preview;
    }
    // 保活客体没快照：液态玻璃海报 + 大图标 + 名称，不许空白。
    UIVisualEffectView *glass = LCNPCreateLiquidGlassView(28.0);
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

    // 背景：液态玻璃强模糊透色，壁纸/应用色彩透出来，不压深色块。
    UIVisualEffectView *backdrop = LCNPCreateLiquidGlassBackdropView();
    backdrop.frame = bounds;
    backdrop.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [rootView addSubview:backdrop];
    UITapGestureRecognizer *backdropTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleSwitcherBackdropTap)];
    backdropTap.delegate = self;
    backdropTap.name = @"LCNPSwitcherBackdropTap";
    [rootView addGestureRecognizer:backdropTap];

    CGFloat dockHeight = 74.0;
    CGFloat dockTop = height - safe.bottom - dockHeight - 10.0;
    CGFloat searchHeight = 36.0;
    CGFloat searchTop = dockTop - searchHeight - 12.0;
    CGFloat cardTop = safe.top + 54.0;
    CGFloat cardBottom = searchTop - 18.0;
    CGFloat cardWidth = landscape ? MIN(width * 0.52, 520.0) : width * 0.74;
    CGFloat cardHeight = MAX(240.0, cardBottom - cardTop);
    // 步距小于卡宽形成堆叠，左右相邻卡各露出一截。
    CGFloat stride = cardWidth * 0.82;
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
        // 后面的卡压在前面之下，堆叠感；选中卡在 refresh 里抬到最前。
        card.layer.zPosition = -(CGFloat)index;
    }
    [scroll setContentOffset:CGPointMake(
        self.switcherSelectedIndex * stride, 0.0) animated:NO];

    // 底部搜索胶囊（液态玻璃）：点按回应用页并打开搜索。
    UIButton *search = [UIButton buttonWithType:UIButtonTypeCustom];
    CGFloat searchWidth = MIN(180.0, width - 80.0);
    search.frame = CGRectMake((width - searchWidth) / 2.0, searchTop,
                              searchWidth, searchHeight);
    UIVisualEffectView *searchGlass =
        LCNPCreateLiquidGlassView(searchHeight / 2.0);
    searchGlass.frame = search.bounds;
    searchGlass.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    searchGlass.userInteractionEnabled = NO;
    [search addSubview:searchGlass];
    if (@available(iOS 13.0, *)) {
        [search setImage:[UIImage systemImageNamed:@"magnifyingglass"]
                forState:UIControlStateNormal];
        search.tintColor = [UIColor whiteColor];
        search.imageEdgeInsets = UIEdgeInsetsMake(0, -6, 0, 6);
    }
    [search setTitle:@"搜索" forState:UIControlStateNormal];
    [search setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    search.titleLabel.font =
        [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    search.layer.shadowColor = [UIColor blackColor].CGColor;
    search.layer.shadowOpacity = 0.18;
    search.layer.shadowRadius = 12.0;
    search.layer.shadowOffset = CGSizeMake(0, 4);
    search.accessibilityLabel = @"搜索应用";
    [search addTarget:self action:@selector(handleSwitcherSearchTap)
        forControlEvents:UIControlEventTouchUpInside];
    [rootView addSubview:search];

    // 底部应用坞（液态玻璃）：全部运行应用图标，选中放大 + 亮环。
    CGFloat dockWidth = MIN(width - safe.left - safe.right - 28.0,
                            MAX(120.0, count * 62.0 + 24.0));
    UIVisualEffectView *dock = LCNPCreateLiquidGlassView(28.0);
    dock.frame = CGRectMake((width - dockWidth) / 2.0, dockTop,
                            dockWidth, dockHeight);
    dock.layer.shadowColor = [UIColor blackColor].CGColor;
    dock.layer.shadowOpacity = 0.20;
    dock.layer.shadowRadius = 18.0;
    dock.layer.shadowOffset = CGSizeMake(0, 6);
    [rootView addSubview:dock];

    UIScrollView *dockScroll = [[UIScrollView alloc]
        initWithFrame:CGRectMake(12.0, 0.0, MAX(0.0, dockWidth - 24.0),
                                 dockHeight)];
    dockScroll.showsHorizontalScrollIndicator = NO;
    dockScroll.showsVerticalScrollIndicator = NO;
    dockScroll.backgroundColor = [UIColor clearColor];
    [dock.contentView addSubview:dockScroll];
    self.switcherDockScrollView = dockScroll;

    CGFloat viewportWidth = CGRectGetWidth(dockScroll.bounds);
    CGFloat fixedSlotWidth = 62.0;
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
        CGFloat iconSize = 50.0;
        UIImageView *icon = [[UIImageView alloc]
            initWithImage:[self iconForSwitcherState:state app:app]];
        icon.tag = 9202;
        icon.frame = CGRectMake((slotWidth - iconSize) / 2.0, 8.0,
                                iconSize, iconSize);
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
    icon.frame = CGRectMake(2.0, 0.0, 30.0, 30.0);
    icon.layer.cornerRadius = 7.0;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    icon.contentMode = UIViewContentModeScaleAspectFill;
    icon.userInteractionEnabled = NO;
    [card addSubview:icon];

    UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(
        40.0, 0.0, MAX(40.0, size.width - 48.0), 30.0)];
    nameLabel.text = name;
    nameLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    nameLabel.textColor = [UIColor whiteColor];
    nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    nameLabel.layer.shadowColor = [UIColor blackColor].CGColor;
    nameLabel.layer.shadowOpacity = 0.35;
    nameLabel.layer.shadowRadius = 6.0;
    nameLabel.layer.shadowOffset = CGSizeZero;
    nameLabel.userInteractionEnabled = NO;
    [card addSubview:nameLabel];

    UIView *preview = [self switcherPreviewForState:state app:app
        frame:CGRectMake(0.0, 42.0, size.width,
                         MAX(120.0, size.height - 42.0))];
    preview.layer.shadowColor = [UIColor blackColor].CGColor;
    preview.layer.shadowOpacity = 0.30;
    preview.layer.shadowRadius = 22.0;
    preview.layer.shadowOffset = CGSizeMake(0.0, 10.0);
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
        card.layer.zPosition = isSelected ? 10.0 : -(CGFloat)card.tag;
        CGFloat scale = isSelected ? 1.0 : 0.94;
        CGFloat alpha = isSelected ? 1.0 : 0.82;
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
                ? CGAffineTransformMakeScale(1.10, 1.10)
                : CGAffineTransformIdentity;
            ring.layer.borderColor = isSelected
                ? [UIColor colorWithWhite:1.0 alpha:0.85].CGColor
                : [UIColor clearColor].CGColor;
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

- (void)handleSwitcherSearchTap {
    [self dismissAppSwitcher];
    if ([self returnVisibleGuestToDesktopWithCompletion:^{
            [[LCNPDesktopManager sharedManager]
                showDesktopSearchFromAppSwitcher];
        }]) {
        return;
    }
    [[LCNPDesktopManager sharedManager] showDesktopSearchFromAppSwitcher];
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
        // 搜索胶囊/应用坞在根视图上层，点它们不算点空白。
        for (UIView *subview in rootView.subviews) {
            if ([subview isKindOfClass:[UIButton class]] &&
                CGRectContainsPoint(subview.frame, rootPoint)) {
                return NO;
            }
        }
        if (self.switcherDockScrollView != nil) {
            UIView *dock = self.switcherDockScrollView.superview.superview;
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

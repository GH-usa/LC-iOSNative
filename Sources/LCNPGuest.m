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
#import <objc/message.h>
#import <QuartzCore/QuartzCore.h>

static const void *LCNPGuestStateKey = &LCNPGuestStateKey;
/// 插件自己调 minimizeWindow/closeWindow 的嵌套深度。原生标题栏/灰坞
/// 触发的收起要先同步露插件桌面，插件切换应用时的收起不能误锁桌面。
static NSInteger LCNPPluginGuestDismissalDepth = 0;
static BOOL LCNPNativeChromeHooksInstalled[3] = {NO, NO, NO};
static BOOL LCNPNativeDockHookInstalled = NO;
static BOOL LCNPNativeUpdateConstraintsHookInstalled = NO;
static BOOL LCNPNativeDecoratedInitHookInstalled = NO;
/// 原生方法原始 IMP（钩子内直调，绝不与超类分类方法交换实现：
/// 与 UIViewController/NSObject 分类交换会把原始 IMP 塞进超类，
/// 污染全部 VC/NSObject，且重装载时易递归）。
typedef void (*LCNPVoidIMP)(id, SEL);
typedef void (*LCNPVoidObjectIMP)(id, SEL, id);
typedef id (*LCNPDecoratedInitIMP)(id, SEL, id, id, id, id);
static LCNPVoidIMP LCNPNativeMinimizeIMP = NULL;
static LCNPVoidIMP LCNPNativeCloseIMP = NULL;
static LCNPVoidObjectIMP LCNPNativeExitIMP = NULL;
static LCNPVoidIMP LCNPNativeUpdateConstraintsIMP = NULL;
static LCNPDecoratedInitIMP LCNPNativeDecoratedInitIMP = NULL;
static BOOL LCNPSuppressingNativeChrome = NO;

#pragma mark - 客体状态

@interface LCNPGuestState : NSObject
@property (nonatomic, weak) UIView *guestView;
@property (nonatomic, weak) UIViewController *guestViewController;
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *dataUUID;
@property (nonatomic, copy) NSString *folderName;
@property (nonatomic, assign) BOOL videoWasVisible;
@property (nonatomic, assign) BOOL transitioning;
@property (nonatomic, assign) BOOL hiddenFallback;
/// 已由插件 minimizeWindow 收回桌面。LC 的最小化是异步隐藏，隐藏完成前
/// 客体视图仍可能几何可见；轮询必须排除它，否则会误判客体还在前台，
/// 把刚露出的插件桌面藏掉，只剩 LC 原生列表页。
@property (nonatomic, assign) BOOL minimizedByPlugin;
/// 已尝试补最大化（maximizeWindow 是开关式切换，绝不能每轮轮询重复调）。
@property (nonatomic, assign) BOOL maximizeAttempted;
@property (nonatomic, assign) NSUInteger dismissGeneration;
@property (nonatomic, assign) CGAffineTransform originalTransform;
@property (nonatomic, assign) CGFloat originalCornerRadius;
@property (nonatomic, assign) BOOL originalClipsToBounds;
@property (nonatomic, assign) CGFloat originalAlpha;
/// 最近一次前台快照：最小化保活后切换器卡片仍显示原画面；
/// 单击回应用页也用它在插件桌面上播放收回图标动画。
@property (nonatomic, strong) UIImage *snapshotImage;
@property (nonatomic, strong) UIView *snapshotView;
@property (nonatomic, assign) NSTimeInterval lastSnapshotAt;
@end

@implementation LCNPGuestState
@end

#pragma mark - 客体视频自动暂停/恢复

// 照三合一口径：回桌面/切换器/后台时，只暂停真正在播的视频
// （含声音），完全进入应用页面后才按原速率恢复；桌面/任务卡
// 盖着时应用自己自动续播也要拦下。纯音乐（无视频轨）、画中画、
// AirPlay 外部播放、用户手动暂停一律不动。播放器在客体进程里，
// 宿主只按应用+容器发 Darwin 信号，客体暂停/恢复自己的播放器；
// 宿主进程不装钩子，宿主自己的播放器永不碰。经典客体没有宿主
// 客体状态，另靠自身前后台通知；LiveProcess 不靠自身后台通知
// （旋转也可能触发，会误停正在看的视频），只认宿主信号。

#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <CoreFoundation/CoreFoundation.h>
#import <stdlib.h>

@interface LCNPGuestVideoAutoPause : NSObject
+ (void)startClassic:(BOOL)classic;
+ (void)pauseNow;
@end

static NSHashTable<AVPlayer *> *LCNPTrackedPlayers;
static NSMapTable<AVPlayer *, NSDictionary *> *LCNPAutoPausedPlayers;
static NSHashTable<AVPictureInPictureController *> *LCNPTrackedPiPControllers;
static BOOL LCNPVideoHomePaused = NO;
static BOOL LCNPVideoAutoPauseStarted = NO;

static BOOL LCNPPlayerIsVideo(AVPlayer *player) {
    @try {
        AVPlayerItem *item = player.currentItem;
        if (item == nil) return NO;
        if (!CGSizeEqualToSize(item.presentationSize, CGSizeZero)) {
            return YES;
        }
        for (AVPlayerItemTrack *track in item.tracks) {
            if (track.enabled &&
                [track.assetTrack.mediaType isEqualToString:AVMediaTypeVideo]) {
                return YES;
            }
        }
    } @catch (NSException *exception) {
    }
    return NO;
}

static void LCNPTrackPlayer(AVPlayer *player) {
    if (player == nil) return;
    @synchronized (LCNPGuestVideoAutoPause.class) {
        if (LCNPTrackedPlayers == nil) {
            LCNPTrackedPlayers = [NSHashTable weakObjectsHashTable];
        }
        [LCNPTrackedPlayers addObject:player];
    }
}

static void LCNPForgetAutoPaused(AVPlayer *player) {
    if (player == nil) return;
    @synchronized (LCNPGuestVideoAutoPause.class) {
        [LCNPAutoPausedPlayers removeObjectForKey:player];
    }
}

static AVPlayer *LCNPPiPControllerPlayer(AVPictureInPictureController *controller) {
    @try {
        AVPlayer *player = controller.playerLayer.player;
        if (player != nil) return player;
        id source = nil;
        if ([controller respondsToSelector:@selector(contentSource)]) {
            source = [controller valueForKey:@"contentSource"];
        }
        id layer = [source valueForKey:@"playerLayer"];
        if ([layer isKindOfClass:[AVPlayerLayer class]]) {
            return ((AVPlayerLayer *)layer).player;
        }
    } @catch (NSException *exception) {
    }
    return nil;
}

// 画中画是用户主动浮窗播放：关联播放器绝不暂停；关联查不到时
// 只要有画中画在播就整批不碰，宁可漏停不误停。
static BOOL LCNPPlayerInActivePiP(AVPlayer *player) {
    NSArray<AVPictureInPictureController *> *controllers = nil;
    @synchronized (LCNPGuestVideoAutoPause.class) {
        controllers = LCNPTrackedPiPControllers.allObjects ?: @[];
    }
    for (AVPictureInPictureController *controller in controllers) {
        if (!controller.isPictureInPictureActive) continue;
        AVPlayer *pipPlayer = LCNPPiPControllerPlayer(controller);
        if (pipPlayer == nil || pipPlayer == player) return YES;
    }
    return NO;
}

static void (*LCNPOriginalSetRate)(id, SEL, float);

static void LCNPPausePlayingVideo(void) {
    NSArray<AVPlayer *> *players = nil;
    @synchronized (LCNPGuestVideoAutoPause.class) {
        players = LCNPTrackedPlayers.allObjects ?: @[];
        if (LCNPAutoPausedPlayers == nil) {
            LCNPAutoPausedPlayers =
                [NSMapTable weakToStrongObjectsMapTable];
        }
    }
    for (AVPlayer *player in players) {
        @try {
            float rate = player.rate;
            if (rate <= 0 || player.isExternalPlaybackActive ||
                !LCNPPlayerIsVideo(player) ||
                LCNPPlayerInActivePiP(player)) {
                continue;
            }
            @synchronized (LCNPGuestVideoAutoPause.class) {
                // 重复暂停信号保留第一次的原速率。
                if ([LCNPAutoPausedPlayers objectForKey:player] == nil) {
                    [LCNPAutoPausedPlayers setObject:@{
                        @"rate": @(rate),
                        @"item": player.currentItem ?: (id)[NSNull null],
                    } forKey:player];
                }
            }
            // 直调原 IMP，不走钩子，避免被当成手动暂停清掉恢复记录。
            if (LCNPOriginalSetRate != NULL) {
                LCNPOriginalSetRate(player, @selector(setRate:), 0);
            } else {
                [player setRate:0];
            }
        } @catch (NSException *exception) {
        }
    }
}

static void LCNPResumeAutoPausedVideo(void) {
    if (LCNPVideoHomePaused) return;
    NSMutableArray<NSArray *> *paused = [NSMutableArray array];
    @synchronized (LCNPGuestVideoAutoPause.class) {
        for (AVPlayer *player in LCNPAutoPausedPlayers) {
            NSDictionary *state =
                [LCNPAutoPausedPlayers objectForKey:player];
            if (state != nil) [paused addObject:@[player, state]];
        }
        [LCNPAutoPausedPlayers removeAllObjects];
    }
    for (NSArray *entry in paused) {
        AVPlayer *player = entry[0];
        NSDictionary *state = entry[1];
        @try {
            // 应用已换条目、已自己恢复、转 AirPlay/画中画：都不碰，
            // 按应用当前状态走，不替用户恢复。
            if (player.currentItem != state[@"item"] ||
                player.rate != 0 || player.isExternalPlaybackActive ||
                LCNPPlayerInActivePiP(player)) {
                continue;
            }
            float rate = [state[@"rate"] floatValue];
            if (rate > 0 && LCNPOriginalSetRate != NULL) {
                LCNPOriginalSetRate(player, @selector(setRate:), rate);
            } else if (rate > 0) {
                [player setRate:rate];
            }
        } @catch (NSException *exception) {
        }
    }
}

// 桌面/任务卡盖着（homePaused）时用户根本点不到客体页面，这时
// 应用调 play/setRate>0 必是它自己自动续播（如 lilite 回桌面、
// 切任务卡就续播），必须拦下并保留待恢复记录，完全进入应用
// 页面收到 playing 信号才真恢复。只拦自动暂停过的播放器，以及
// 盖着期间新起播的真视频；纯音乐、画中画、AirPlay 不拦。
static BOOL LCNPBlockAutoResumeWhileCovered(AVPlayer *player, float rate) {
    if (!LCNPVideoHomePaused || player == nil || rate <= 0) return NO;
    @try {
        BOOL recorded = NO;
        @synchronized (LCNPGuestVideoAutoPause.class) {
            recorded = [LCNPAutoPausedPlayers objectForKey:player] != nil;
        }
        if (!recorded &&
            (player.isExternalPlaybackActive ||
             !LCNPPlayerIsVideo(player) ||
             LCNPPlayerInActivePiP(player))) {
            return NO;
        }
        LCNPTrackPlayer(player);
        @synchronized (LCNPGuestVideoAutoPause.class) {
            if (LCNPAutoPausedPlayers == nil) {
                LCNPAutoPausedPlayers =
                    [NSMapTable weakToStrongObjectsMapTable];
            }
            NSDictionary *old =
                [LCNPAutoPausedPlayers objectForKey:player];
            // 同条目保留第一次的原速率；盖着期间换了条目（自动
            // 下一集）则按新条目记，进页面恢复新条目不恢复旧的。
            if (old == nil || old[@"item"] != player.currentItem) {
                [LCNPAutoPausedPlayers setObject:@{
                    @"rate": @(rate),
                    @"item": player.currentItem ?: (id)[NSNull null],
                } forKey:player];
            }
        }
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

static BOOL LCNPIsAutoPausedPlayer(AVPlayer *player) {
    @synchronized (LCNPGuestVideoAutoPause.class) {
        return [LCNPAutoPausedPlayers objectForKey:player] != nil;
    }
}

static void (*LCNPOriginalPlay)(id, SEL);
static void LCNPPlayHook(AVPlayer *self, SEL selector) {
    LCNPTrackPlayer(self);
    float rate = 1.0;
    @synchronized (LCNPGuestVideoAutoPause.class) {
        NSDictionary *old = [LCNPAutoPausedPlayers objectForKey:self];
        if (old != nil) rate = [old[@"rate"] floatValue];
    }
    if (LCNPBlockAutoResumeWhileCovered(self, rate > 0 ? rate : 1.0)) {
        return;
    }
    // 应用自己再播，盖过待恢复记录。
    LCNPForgetAutoPaused(self);
    if (LCNPOriginalPlay != NULL) LCNPOriginalPlay(self, selector);
}
static void (*LCNPOriginalPause)(id, SEL);
static void LCNPPauseHook(AVPlayer *self, SEL selector) {
    // 手动暂停绝不在切回时被恢复；但盖着期间用户点不到页面，
    // 应用自己 pause 不能清掉待恢复记录。
    if (!LCNPVideoHomePaused || !LCNPIsAutoPausedPlayer(self)) {
        LCNPForgetAutoPaused(self);
    }
    if (LCNPOriginalPause != NULL) LCNPOriginalPause(self, selector);
}
static void LCNPSetRateHook(AVPlayer *self, SEL selector, float rate) {
    if (rate > 0) {
        LCNPTrackPlayer(self);
        if (LCNPBlockAutoResumeWhileCovered(self, rate)) return;
        LCNPForgetAutoPaused(self);
    } else if (!LCNPVideoHomePaused || !LCNPIsAutoPausedPlayer(self)) {
        // 应用自己 setRate:0 也是手动暂停；我们暂停走原 IMP 不进这里。
        LCNPForgetAutoPaused(self);
    }
    if (LCNPOriginalSetRate != NULL) {
        LCNPOriginalSetRate(self, selector, rate);
    }
}
static void (*LCNPOriginalPlayImmediately)(id, SEL, float);
static void LCNPPlayImmediatelyHook(AVPlayer *self, SEL selector, float rate) {
    if (rate > 0) {
        LCNPTrackPlayer(self);
        if (LCNPBlockAutoResumeWhileCovered(self, rate)) return;
        LCNPForgetAutoPaused(self);
    } else if (!LCNPVideoHomePaused || !LCNPIsAutoPausedPlayer(self)) {
        LCNPForgetAutoPaused(self);
    }
    if (LCNPOriginalPlayImmediately != NULL) {
        LCNPOriginalPlayImmediately(self, selector, rate);
    }
}
static id (*LCNPOriginalPlayerInitItem)(id, SEL, id);
static id LCNPPlayerInitItemHook(AVPlayer *self, SEL selector, id item) {
    id result = LCNPOriginalPlayerInitItem != NULL
        ? LCNPOriginalPlayerInitItem(self, selector, item) : self;
    LCNPTrackPlayer(result);
    return result;
}
static id (*LCNPOriginalPlayerInitURL)(id, SEL, id);
static id LCNPPlayerInitURLHook(AVPlayer *self, SEL selector, id url) {
    id result = LCNPOriginalPlayerInitURL != NULL
        ? LCNPOriginalPlayerInitURL(self, selector, url) : self;
    LCNPTrackPlayer(result);
    return result;
}
static id (*LCNPOriginalPiPInitLayer)(id, SEL, id);
static id LCNPPiPInitLayerHook(AVPictureInPictureController *self,
                               SEL selector, id layer) {
    id result = LCNPOriginalPiPInitLayer != NULL
        ? LCNPOriginalPiPInitLayer(self, selector, layer) : self;
    if (result != nil) {
        @synchronized (LCNPGuestVideoAutoPause.class) {
            if (LCNPTrackedPiPControllers == nil) {
                LCNPTrackedPiPControllers =
                    [NSHashTable weakObjectsHashTable];
            }
            [LCNPTrackedPiPControllers addObject:result];
        }
    }
    return result;
}
static id (*LCNPOriginalPiPInitSource)(id, SEL, id);
static id LCNPPiPInitSourceHook(AVPictureInPictureController *self,
                                SEL selector, id source) {
    id result = LCNPOriginalPiPInitSource != NULL
        ? LCNPOriginalPiPInitSource(self, selector, source) : self;
    if (result != nil) {
        @synchronized (LCNPGuestVideoAutoPause.class) {
            if (LCNPTrackedPiPControllers == nil) {
                LCNPTrackedPiPControllers =
                    [NSHashTable weakObjectsHashTable];
            }
            [LCNPTrackedPiPControllers addObject:result];
        }
    }
    return result;
}

// 只换目标类自己的实现并保存原 IMP 直调，不与超类交换。
static void LCNPInstallVideoHook(Class cls, SEL selector, IMP hook,
                                 IMP *original) {
    if (cls == Nil || hook == NULL || original == NULL) return;
    // 只换目标类自己直接实现的方法：继承来的方法改了等于改超类
    // （如 AVPlayer 的 init 实为 NSObject 的，绝不能碰）。
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method method = NULL;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == selector) {
            method = methods[i];
            break;
        }
    }
    if (methods != NULL) free(methods);
    if (method == NULL) return;
    *original = method_getImplementation(method);
    method_setImplementation(method, hook);
}

static BOOL LCNPVideoSignalComponentOK(NSString *component) {
    return [component isKindOfClass:[NSString class]] &&
        component.length > 0 && component.length < 200 &&
        [component rangeOfString:@"/"].location == NSNotFound &&
        ![component isEqualToString:@"."] &&
        ![component isEqualToString:@".."];
}

static NSString *LCNPGuestVideoContainer(void) {
    @try {
        const char *raw = getenv("HOME");
        NSString *home = raw != NULL
            ? [NSString stringWithUTF8String:raw] : nil;
        if ([home.stringByDeletingLastPathComponent.lastPathComponent
                isEqualToString:@"Application"]) {
            return home.lastPathComponent;
        }
        id guest = LCNPCallObjectClassMethod(@"NSUserDefaults",
                                             @"guestAppInfo");
        if ([guest isKindOfClass:[NSDictionary class]]) {
            id container = guest[@"LCDataUUID"] ?: guest[@"dataUUID"];
            if ([container isKindOfClass:[NSString class]]) {
                return container;
            }
        }
    } @catch (NSException *exception) {
    }
    return nil;
}

static void LCNPVideoSignalCallback(CFNotificationCenterRef center,
                                    void *observer,
                                    CFNotificationName name,
                                    const void *object,
                                    CFDictionaryRef userInfo) {
    NSString *signal = (__bridge NSString *)name;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([signal containsString:@".guest-video-background."]) {
            LCNPVideoHomePaused = YES;
            LCNPPausePlayingVideo();
        } else if ([signal containsString:@".guest-video-playing."]) {
            LCNPVideoHomePaused = NO;
            LCNPResumeAutoPausedVideo();
        }
    });
}

@implementation LCNPGuestVideoAutoPause

+ (void)pauseNow {
    LCNPVideoHomePaused = YES;
    LCNPPausePlayingVideo();
}

+ (void)startClassic:(BOOL)classic {
    if (LCNPVideoAutoPauseStarted) return;
    LCNPVideoAutoPauseStarted = YES;
    @try {
        LCNPInstallVideoHook(AVPlayer.class, @selector(play),
                             (IMP)LCNPPlayHook,
                             (IMP *)&LCNPOriginalPlay);
        LCNPInstallVideoHook(AVPlayer.class, @selector(pause),
                             (IMP)LCNPPauseHook,
                             (IMP *)&LCNPOriginalPause);
        LCNPInstallVideoHook(AVPlayer.class, @selector(setRate:),
                             (IMP)LCNPSetRateHook,
                             (IMP *)&LCNPOriginalSetRate);
        LCNPInstallVideoHook(AVPlayer.class,
                             @selector(playImmediatelyAtRate:),
                             (IMP)LCNPPlayImmediatelyHook,
                             (IMP *)&LCNPOriginalPlayImmediately);
        LCNPInstallVideoHook(AVPlayer.class,
                             @selector(initWithPlayerItem:),
                             (IMP)LCNPPlayerInitItemHook,
                             (IMP *)&LCNPOriginalPlayerInitItem);
        LCNPInstallVideoHook(AVPlayer.class, @selector(initWithURL:),
                             (IMP)LCNPPlayerInitURLHook,
                             (IMP *)&LCNPOriginalPlayerInitURL);
        Class pipClass = NSClassFromString(
            @"AVPictureInPictureController");
        LCNPInstallVideoHook(pipClass,
                             @selector(initWithPlayerLayer:),
                             (IMP)LCNPPiPInitLayerHook,
                             (IMP *)&LCNPOriginalPiPInitLayer);
        LCNPInstallVideoHook(pipClass,
                             @selector(initWithContentSource:),
                             (IMP)LCNPPiPInitSourceHook,
                             (IMP *)&LCNPOriginalPiPInitSource);
    } @catch (NSException *exception) {
    }
    if (classic) {
        // 经典客体回首页/切后台时自身会 resign active，切回 active
        // 再恢复；画中画/AirPlay/手动暂停仍由暂停判定挡住。
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationWillResignActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            LCNPVideoHomePaused = YES;
            LCNPPausePlayingVideo();
        }];
        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
            LCNPVideoHomePaused = NO;
            LCNPResumeAutoPausedVideo();
        }];
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            NSString *container = LCNPGuestVideoContainer();
            if (!LCNPVideoSignalComponentOK(container)) return;
            NSMutableSet<NSString *> *bundles = [NSMutableSet set];
            NSString *install =
                NSBundle.mainBundle.bundlePath.lastPathComponent;
            if (install.length > 0) {
                [bundles addObject:install];
                if ([install hasSuffix:@".app"]) {
                    [bundles addObject:
                        [install stringByDeletingPathExtension]];
                }
            }
            id identifier = LCNPCallObjectClassMethod(
                @"NSUserDefaults", @"lcGuestAppId");
            if ([identifier isKindOfClass:[NSString class]] &&
                [identifier length] > 0) {
                [bundles addObject:identifier];
            }
            if (NSBundle.mainBundle.bundleIdentifier.length > 0) {
                [bundles addObject:NSBundle.mainBundle.bundleIdentifier];
            }
            for (NSString *bundle in bundles) {
                if (!LCNPVideoSignalComponentOK(bundle)) continue;
                for (NSString *action in @[@"background", @"playing"]) {
                    NSString *name = [NSString stringWithFormat:
                        @"com.boshao1996.lc-iosnative.guest-video-%@.%@.%@",
                        action, bundle, container];
                    CFNotificationCenterAddObserver(
                        CFNotificationCenterGetDarwinNotifyCenter(),
                        NULL, LCNPVideoSignalCallback,
                        (__bridge CFStringRef)name, NULL,
                        CFNotificationSuspensionBehaviorDeliverImmediately);
                }
            }
        } @catch (NSException *exception) {
        }
    });
}

@end

#pragma mark - 客体管理器

@interface LCNPGuestManager () <UIScrollViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSMutableArray<LCNPGuestState *> *states;
@property (nonatomic, strong) UIWindow *switcherWindow;
@property (nonatomic, strong) UIViewController *switcherRootViewController;
@property (nonatomic, weak) UIScrollView *switcherScrollView;
@property (nonatomic, strong) NSArray<LCNPGuestState *> *switcherStates;
@property (nonatomic, assign) NSInteger switcherSelectedIndex;
@property (nonatomic, assign) BOOL switcherPresented;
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
- (BOOL)closeGuestState:(LCNPGuestState *)state
              iconFrame:(CGRect)iconFrame
             completion:(nullable void (^)(void))completion;
- (void)syncDesktopAfterGuestRemoval;
- (void)noteVisibleState:(LCNPGuestState *)state;
- (NSArray<UIViewController *> *)discoverGuestViewControllers;
- (void)installStateForViewController:(UIViewController *)viewController;
- (void)cleanupDeadStates;
- (void)updateIdentifiersForState:(LCNPGuestState *)state;
- (void)pollTick;
- (void)captureSnapshotForState:(LCNPGuestState *)state;
- (void)installNativeChromeHooksIfNeeded;
- (void)suppressNativeMultitaskChrome;
- (void)setNativeDockCollapsed:(id)dockManager;
- (void)forceNativeDockCollapsed;
- (void)hideNativeChromeViewsForViewController:(UIViewController *)viewController;
- (void)noteDecoratedViewControllerCreated:(UIViewController *)viewController;
- (void)noteNativeGuestDismissalForViewController:(UIViewController *)viewController
                                         minimize:(BOOL)minimize;
- (BOOL)callPluginGuestDismissalSelector:(NSString *)selectorName
                      onViewController:(UIViewController *)viewController;
- (void)activateStateDirectly:(LCNPGuestState *)state;
- (BOOL)isGuestViewVisible:(UIView *)view;
- (LCNPAppModel *)appForSwitcherState:(LCNPGuestState *)state;
- (BOOL)isHostPiPActive;
- (void)signalVideoAction:(NSString *)action
                 forState:(LCNPGuestState *)state;
- (void)pauseVideoForState:(LCNPGuestState *)state;
- (BOOL)isStateFullyEnteredForVideoResume:(LCNPGuestState *)state;
- (void)resumeVideoForState:(LCNPGuestState *)state;
- (void)handleHostDidEnterBackground;
- (void)handleHostDidBecomeActive;
@end


#pragma mark 原生多任务装饰抑制（灰坞/标题栏由悬浮竖列替代）

// 官方 DecoratedAppSceneViewController.updateVerticalConstraints:
// hideWindowBar = MultitaskDockManager.isCollapsed && isMaximized，
// 成立时标题栏高度归 0 并重算客体安全区。只靠轮询置 isCollapsed 太晚：
// 客体创建时 setupDecoratedView 已按未折叠算出 44 高标题栏，且官方
// updateVerticalConstraints 带 0.3 秒动画，进应用原生窗口栏要露约一秒
// 才消失。改首帧拦截：钩 Decorated 创建（init 返回前同步藏，还没回
// runloop 渲染）与 updateVerticalConstraints（原方法前先置折叠、预藏
// 标题栏/缩放手柄，原方法无动画执行，约束首帧即归 0）。不直接拆视图、
// 不影响 closeWindow/minimizeWindow 保活。灰坞是 MultitaskDockManager
// 的独立 SwiftUI hosting view，showDock 钩子直接不展示（apps 列表照常
// 维护，切换/保活不受影响），轮询只兜底藏已挂上的 hosting view，
// 防旧版类名/钩子没装上时露出。
@interface UIViewController (LCNPGuestChromeHooks)
- (void)lcnp_minimizeWindow;
- (void)lcnp_closeWindow;
- (void)lcnp_appSceneVCAppDidExit:(id)viewController;
- (void)lcnp_updateVerticalConstraints;
- (id)lcnp_initWindowName:(id)windowName
                bundleId:(id)bundleId
                dataUUID:(id)dataUUID
                  rootVC:(id)rootVC;
@end

@implementation UIViewController (LCNPGuestChromeHooks)
- (void)lcnp_minimizeWindow {
    [[LCNPGuestManager sharedManager]
        noteNativeGuestDismissalForViewController:self minimize:YES];
    if (LCNPNativeMinimizeIMP != NULL) {
        LCNPNativeMinimizeIMP(self, NSSelectorFromString(@"minimizeWindow"));
    }
}
- (void)lcnp_closeWindow {
    [[LCNPGuestManager sharedManager]
        noteNativeGuestDismissalForViewController:self minimize:NO];
    if (LCNPNativeCloseIMP != NULL) {
        LCNPNativeCloseIMP(self, NSSelectorFromString(@"closeWindow"));
    }
}
- (void)lcnp_appSceneVCAppDidExit:(id)viewController {
    [[LCNPGuestManager sharedManager]
        noteNativeGuestDismissalForViewController:self minimize:NO];
    if (LCNPNativeExitIMP != NULL) {
        LCNPNativeExitIMP(self,
                          NSSelectorFromString(@"appSceneVCAppDidExit:"),
                          viewController);
    }
}
- (void)lcnp_updateVerticalConstraints {
    LCNPGuestManager *manager = [LCNPGuestManager sharedManager];
    // self 已存在且 view 已挂上 superview，说明官方 init 已访问过
    // MultitaskDockManager.shared.windowHostingView（init 第二句，
    // setupDecoratedView 在其后），shared 必已创建，此时取它不触发
    // 强解包 init。view 无 superview 时不碰 shared，只藏视图本身。
    if (self.isViewLoaded && self.view.superview != nil) {
        [manager forceNativeDockCollapsed];
    }
    [manager hideNativeChromeViewsForViewController:self];
    if (LCNPNativeUpdateConstraintsIMP != NULL) {
        // 官方原方法把标题栏 alpha/高度放进 0.3 秒动画，首帧会露着
        // 淡出；无动画执行让约束与安全区当帧归位。
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [UIView performWithoutAnimation:^{
            LCNPNativeUpdateConstraintsIMP(
                self, NSSelectorFromString(@"updateVerticalConstraints"));
        }];
        [CATransaction commit];
    }
    [manager hideNativeChromeViewsForViewController:self];
}
- (id)lcnp_initWindowName:(id)windowName
                bundleId:(id)bundleId
                dataUUID:(id)dataUUID
                  rootVC:(id)rootVC {
    id result = self;
    if (LCNPNativeDecoratedInitIMP != NULL) {
        result = LCNPNativeDecoratedInitIMP(
            self,
            NSSelectorFromString(@"initWindowName:bundleId:dataUUID:rootVC:"),
            windowName, bundleId, dataUUID, rootVC);
    }
    // 还在 init 调用栈内、未回 runloop 渲染：同步置折叠并藏标题栏/
    // 缩放手柄、重算约束，首帧就不露原生窗口栏。addRunningApp 异步
    // 触发的 showDock 随后被钩子拦下，灰坞同样不露。
    if ([result isKindOfClass:[UIViewController class]]) {
        [[LCNPGuestManager sharedManager]
            noteDecoratedViewControllerCreated:(UIViewController *)result];
    }
    return result;
}
@end

@interface NSObject (LCNPNativeDockHooks)
- (void)lcnp_showDock;
@end

@implementation NSObject (LCNPNativeDockHooks)
- (void)lcnp_showDock {
    // 不调用原 showDock：灰坞不出现、不抢边缘手势。self 就是坞管理器
    // 实例，直接置折叠不经 shared；再重申抑制状态兜底。
    [[LCNPGuestManager sharedManager] setNativeDockCollapsed:self];
    [[LCNPGuestManager sharedManager] suppressNativeMultitaskChrome];
}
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

+ (void)startGuestVideoAutoPauseClassic:(BOOL)classic {
    [LCNPGuestVideoAutoPause startClassic:classic];
}

#pragma mark 视频自动暂停/恢复（宿主信号）

// LC 自己的画中画在播时不发暂停信号（客体侧另有画中画判定兜底）。
- (BOOL)isHostPiPActive {
    @try {
        id manager = LCNPCallObjectClassMethod(@"PiPManager", @"shared");
        SEL active = NSSelectorFromString(@"isPiP");
        if (manager != nil && [manager respondsToSelector:active]) {
            return ((BOOL (*)(id, SEL))objc_msgSend)(manager, active);
        }
    } @catch (NSException *exception) {
    }
    return NO;
}

- (void)signalVideoAction:(NSString *)action
                 forState:(LCNPGuestState *)state {
    if (state == nil) return;
    @try {
        [self updateIdentifiersForState:state];
        if (state.folderName.length == 0) {
            LCNPAppModel *app = [self appForSwitcherState:state];
            if (app.folderName.length > 0) {
                state.folderName = app.folderName;
            }
            if (state.dataUUID.length == 0 &&
                app.dataUUID.length > 0) {
                state.dataUUID = app.dataUUID;
            }
        }
        NSString *container = state.dataUUID;
        if (!LCNPVideoSignalComponentOK(container)) return;
        NSMutableSet<NSString *> *bundles = [NSMutableSet set];
        if (state.folderName.length > 0) {
            [bundles addObject:state.folderName];
            if ([state.folderName hasSuffix:@".app"]) {
                [bundles addObject:
                    [state.folderName stringByDeletingPathExtension]];
            }
        }
        if (state.bundleId.length > 0) {
            [bundles addObject:state.bundleId];
        }
        for (NSString *bundle in bundles) {
            if (!LCNPVideoSignalComponentOK(bundle)) continue;
            NSString *name = [NSString stringWithFormat:
                @"com.boshao1996.lc-iosnative.guest-video-%@.%@.%@",
                action, bundle, container];
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                (__bridge CFStringRef)name, NULL, NULL, YES);
        }
    } @catch (NSException *exception) {
    }
}

- (void)pauseVideoForState:(LCNPGuestState *)state {
    if (state == nil || [self isHostPiPActive]) return;
    // 暂停后必须重新完全进入应用页面才许续播，轮询据此判边沿。
    state.videoWasVisible = NO;
    [self signalVideoAction:@"background" forState:state];
}

// 完全进入应用页面才算数：客体几何可见还不够，桌面/任务卡盖着、
// 进出动画没走完时都不许续播（回桌面、切任务卡续播就是这么来的：
// 客体在覆盖层底下仍几何可见，轮询/回前台误发了 playing）。
- (BOOL)isStateFullyEnteredForVideoResume:(LCNPGuestState *)state {
    return state != nil && !state.transitioning &&
        !self.switcherPresented &&
        ![[LCNPDesktopManager sharedManager] isDesktopVisible] &&
        [self isStateForegroundVisible:state];
}

- (void)resumeVideoForState:(LCNPGuestState *)state {
    if (![self isStateFullyEnteredForVideoResume:state]) return;
    state.videoWasVisible = YES;
    [self signalVideoAction:@"playing" forState:state];
}

- (void)handleHostDidEnterBackground {
    // LC 切后台：全部运行客体暂停视频（画中画/AirPlay/纯音乐
    // 由客体侧判定挡住）。切回只恢复仍在前台的那个，保活在
    // 桌面底下的不恢复。
    if ([self isHostPiPActive]) return;
    for (LCNPGuestState *state in [self.states copy]) {
        [self pauseVideoForState:state];
    }
}

- (void)handleHostDidBecomeActive {
    // 只恢复已完全进入应用页面的客体；桌面/任务卡盖着的不恢复，
    // 保活在桌面底下的更不恢复（resumeVideoForState 内统一把关）。
    for (LCNPGuestState *state in [self.states copy]) {
        [self resumeVideoForState:state];
    }
}

#pragma mark 多任务客体发现与轮询

- (Class)decoratedViewControllerClass {
    return NSClassFromString(@"DecoratedAppSceneViewController");
}


// 只钩目标类自己直接实现的方法：继承来的方法绝不碰（改它等于改超类）。
static Method LCNPDirectInstanceMethod(Class cls, SEL selector) {
    if (cls == Nil || selector == NULL) return NULL;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    Method found = NULL;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == selector) {
            found = methods[i];
            break;
        }
    }
    if (methods != NULL) free(methods);
    return found;
}

static BOOL LCNPInstallNativeHook(Class cls, SEL selector, IMP hookIMP,
                                  IMP *originalIMPOut) {
    if (cls == Nil || selector == NULL || hookIMP == NULL) return NO;
    Method method = LCNPDirectInstanceMethod(cls, selector);
    if (method == NULL) return NO;
    IMP current = method_getImplementation(method);
    if (current == hookIMP) return YES; // 已装，绝不重复装/存钩子当原始
    if (originalIMPOut != NULL) {
        if (*originalIMPOut == NULL) {
            *originalIMPOut = current;
        } else if (*originalIMPOut == hookIMP) {
            return NO;
        }
    }
    method_setImplementation(method, hookIMP);
    return YES;
}

- (void)setNativeDockCollapsed:(id)dockManager {
    if (dockManager == nil) return;
    // isCollapsed 是 @objc 属性才设；isDockHidden 非 @objc，
    // KVC 必抛未知键，绝不碰。
    SEL setCollapsed = NSSelectorFromString(@"setIsCollapsed:");
    if (![dockManager respondsToSelector:setCollapsed]) return;
    @try {
        void (*setter)(id, SEL, BOOL) =
            (void (*)(id, SEL, BOOL))objc_msgSend;
        setter(dockManager, setCollapsed, YES);
    } @catch (NSException *exception) {
    }
}

- (void)forceNativeDockCollapsed {
    // 只在 Decorated 客体已创建后调用（创建/updateVerticalConstraints
    // 钩子、已有客体状态的轮询）：官方 init 已先访问 shared 并把客体
    // view 挂到 windowHostingView，shared 必已存在，取它不触发 init。
    // 没客体时绝不调用——抢先碰 shared 会踩官方 init 的强解包崩溃。
    @try {
        id dockManager = LCNPCallObjectClassMethod(
            @"MultitaskDockManager", @"shared");
        if (dockManager == nil) {
            dockManager = LCNPCallObjectClassMethod(
                @"LiveContainerSwiftUI.MultitaskDockManager", @"shared");
        }
        [self setNativeDockCollapsed:dockManager];
    } @catch (NSException *exception) {
    }
}

- (void)hideNativeChromeViewsForViewController:(UIViewController *)viewController {
    @try {
        if (viewController == nil || !viewController.isViewLoaded) return;
        id maximizedValue =
            LCNPValueForKeySafe(viewController, @"isMaximized");
        BOOL isMaximized =
            [maximizedValue isKindOfClass:[NSNumber class]] &&
            [maximizedValue boolValue];
        if (!isMaximized) return;
        id navigationBarObject =
            LCNPValueForKeySafe(viewController, @"navigationBar");
        if ([navigationBarObject isKindOfClass:[UIView class]]) {
            UIView *navigationBar = (UIView *)navigationBarObject;
            navigationBar.hidden = YES;
            navigationBar.alpha = 0.0;
        }
        id resizeHandleObject =
            LCNPValueForKeySafe(viewController, @"resizeHandle");
        if ([resizeHandleObject isKindOfClass:[UIView class]]) {
            UIView *resizeHandle = (UIView *)resizeHandleObject;
            resizeHandle.hidden = YES;
            resizeHandle.alpha = 0.0;
        }
        viewController.view.layer.borderWidth = 0.0;
    } @catch (NSException *exception) {
    }
}

- (void)noteDecoratedViewControllerCreated:(UIViewController *)viewController {
    @try {
        if (viewController == nil) return;
        [self forceNativeDockCollapsed];
        [self hideNativeChromeViewsForViewController:viewController];
        // 提前登记客体状态：addRunningApp 异步 showDock 被拦时轮询
        // 兜底已有客体可依，不等 0.8 秒轮询发现。
        [self installStateForViewController:viewController];
        // setupDecoratedView 里那次 updateVerticalConstraints 是在
        // 未折叠状态下算的（标题栏 44 高）；现已置折叠，同步无动画
        // 重算，首帧标题栏高度与安全区即归位。钩子内不递归。
        LCNPCallVoidInstanceMethod(viewController,
                                   @"updateVerticalConstraints");
        [self hideNativeChromeViewsForViewController:viewController];
    } @catch (NSException *exception) {
    }
}

- (void)installNativeChromeHooksIfNeeded {
    @try {
        Class decoratedClass = [self decoratedViewControllerClass];
        if (decoratedClass != Nil) {
            struct { SEL original; SEL hooked; IMP *originalIMP; } pairs[] = {
                { NSSelectorFromString(@"minimizeWindow"),
                  @selector(lcnp_minimizeWindow),
                  (IMP *)&LCNPNativeMinimizeIMP },
                { NSSelectorFromString(@"closeWindow"),
                  @selector(lcnp_closeWindow),
                  (IMP *)&LCNPNativeCloseIMP },
                { NSSelectorFromString(@"appSceneVCAppDidExit:"),
                  @selector(lcnp_appSceneVCAppDidExit:),
                  (IMP *)&LCNPNativeExitIMP },
            };
            for (NSUInteger i = 0; i < 3; i++) {
                if (LCNPNativeChromeHooksInstalled[i]) continue;
                Method hooked = class_getInstanceMethod(
                    [UIViewController class], pairs[i].hooked);
                if (hooked == NULL) continue;
                LCNPNativeChromeHooksInstalled[i] = LCNPInstallNativeHook(
                    decoratedClass, pairs[i].original,
                    method_getImplementation(hooked), pairs[i].originalIMP);
            }
            // 首帧拦截：创建与约束更新。只钩 Decorated 直接实现的方法，
            // 旧版缺任一方法时该钩子跳过，轮询兜底照常。
            if (!LCNPNativeUpdateConstraintsHookInstalled) {
                Method hooked = class_getInstanceMethod(
                    [UIViewController class],
                    @selector(lcnp_updateVerticalConstraints));
                if (hooked != NULL) {
                    LCNPNativeUpdateConstraintsHookInstalled =
                        LCNPInstallNativeHook(
                            decoratedClass,
                            NSSelectorFromString(@"updateVerticalConstraints"),
                            method_getImplementation(hooked),
                            (IMP *)&LCNPNativeUpdateConstraintsIMP);
                }
            }
            if (!LCNPNativeDecoratedInitHookInstalled) {
                Method hooked = class_getInstanceMethod(
                    [UIViewController class],
                    @selector(lcnp_initWindowName:bundleId:dataUUID:rootVC:));
                if (hooked != NULL) {
                    LCNPNativeDecoratedInitHookInstalled =
                        LCNPInstallNativeHook(
                            decoratedClass,
                            NSSelectorFromString(
                                @"initWindowName:bundleId:dataUUID:rootVC:"),
                            method_getImplementation(hooked),
                            (IMP *)&LCNPNativeDecoratedInitIMP);
                }
            }
        }
        if (!LCNPNativeDockHookInstalled) {
            Class dockClass = NSClassFromString(@"MultitaskDockManager");
            if (dockClass == Nil) {
                dockClass = NSClassFromString(
                    @"LiveContainerSwiftUI.MultitaskDockManager");
            }
            Method hooked = class_getInstanceMethod(
                [NSObject class], @selector(lcnp_showDock));
            if (dockClass != Nil && hooked != NULL) {
                // showDock 钩子不调原始实现，无需保存原始 IMP。
                LCNPNativeDockHookInstalled = LCNPInstallNativeHook(
                    dockClass, NSSelectorFromString(@"showDock"),
                    method_getImplementation(hooked), NULL);
            }
        }
    } @catch (NSException *exception) {
    }
}

- (BOOL)callPluginGuestDismissalSelector:(NSString *)selectorName
                      onViewController:(UIViewController *)viewController {
    LCNPPluginGuestDismissalDepth += 1;
    BOOL called = LCNPCallVoidInstanceMethod(viewController, selectorName);
    LCNPPluginGuestDismissalDepth -= 1;
    return called;
}

- (void)noteNativeGuestDismissalForViewController:(UIViewController *)viewController
                                         minimize:(BOOL)minimize {
    // 原生最小化/关闭/客体退出：动作前同步露并锁定插件桌面，
    // 不等 0.8 秒轮询，客体一缩/一关只露插件桌面不闪 LC 原生列表。
    // 插件自己切换/关闭时深度 >0 跳过；逃生回原生界面时桌面模块
    // 自己拒绝抢回（prepareDesktopForNativeGuestDismissal 返回 NO）。
    @try {
        if (LCNPPluginGuestDismissalDepth > 0 || viewController == nil) {
            return;
        }
        UIView *guestView = viewController.isViewLoaded
            ? viewController.view : nil;
        if (![self isGuestViewVisible:guestView]) return;
        if (![[LCNPDesktopManager sharedManager]
                prepareDesktopForNativeGuestDismissal]) {
            return;
        }
        for (LCNPGuestState *state in self.states) {
            if (state.guestViewController == viewController) {
                if (minimize) {
                    [self pauseVideoForState:state];
                    state.minimizedByPlugin = YES;
                    state.hiddenFallback = NO;
                }
                break;
            }
        }
    } @catch (NSException *exception) {
    }
}

- (void)suppressNativeMultitaskChrome {
    if (LCNPSuppressingNativeChrome) return;
    LCNPSuppressingNativeChrome = YES;
    @try {
        [self installNativeChromeHooksIfNeeded];
        // 绝不抢先碰 MultitaskDockManager.shared：官方 init 里
        // keyWindow!.rootViewController!.view.subviews.first! 全是强解包，
        // Swift trap 抓不住；且首个窗口可能是插件桌面窗，windowHostingView
        // 会挂错窗口。已有客体状态说明官方已在 Decorated init 里创建过
        // shared，此时取它只是拿现成单例，不触发 init。没客体时只装钩子：
        // 创建/updateVerticalConstraints 钩子首帧藏标题栏，showDock
        // 钩子拦灰坞；本轮询只兜底（旧版钩子没装上、状态被外部改回）。
        BOOL hasGuest = self.states.count > 0;
        id dockManager = nil;
        BOOL dockCollapsed = NO;
        if (hasGuest) {
            dockManager = LCNPCallObjectClassMethod(
                @"MultitaskDockManager", @"shared");
            if (dockManager == nil) {
                dockManager = LCNPCallObjectClassMethod(
                    @"LiveContainerSwiftUI.MultitaskDockManager", @"shared");
            }
        }
        if (dockManager != nil) {
            [self setNativeDockCollapsed:dockManager];
            id collapsed = LCNPValueForKeySafe(dockManager, @"isCollapsed");
            dockCollapsed = [collapsed isKindOfClass:[NSNumber class]] &&
                            [collapsed boolValue];
        }
        // 灰坞 hosting view 兜底隐藏：它直接挂在 LC 主窗口上
        // （showDock 里 keyWindow.addSubview），贴左右边、窄宽；
        // 桌面/悬浮球/过渡层都在各自窗口，不会误伤。
        for (UIWindow *window in hasGuest
                 ? [LCNPEnv allWindows] : (NSArray<UIWindow *> *)@[]) {
            if (window.windowLevel != UIWindowLevelNormal) continue;
            for (UIView *subview in [window.subviews copy]) {
                if (subview == window.rootViewController.view) continue;
                NSString *className = NSStringFromClass([subview class]);
                if ([className rangeOfString:@"Hosting"].location ==
                        NSNotFound) {
                    continue;
                }
                CGRect frame = subview.frame;
                BOOL nearEdge = CGRectGetMinX(frame) < 24.0 ||
                    CGRectGetMaxX(frame) >
                        CGRectGetWidth(window.bounds) - 24.0;
                if (nearEdge && CGRectGetWidth(frame) <= 160.0 &&
                    CGRectGetHeight(frame) >= 40.0) {
                    subview.hidden = YES;
                    subview.alpha = 0.0;
                    subview.userInteractionEnabled = NO;
                }
            }
        }
        // 每个客体：最大化 + 收标题栏。已收好就跳过，不反复触发
        // 官方 0.3 秒约束动画/安全区重算。
        for (LCNPGuestState *state in self.states) {
            UIViewController *viewController = state.guestViewController;
            if (viewController == nil || !viewController.isViewLoaded) {
                continue;
            }
            id maximizedValue =
                LCNPValueForKeySafe(viewController, @"isMaximized");
            BOOL isMaximized =
                [maximizedValue isKindOfClass:[NSNumber class]] &&
                [maximizedValue boolValue];
            if (!isMaximized) {
                // maximizeWindow 是开关式切换且内部按 window 尺寸算 frame：
                // 无窗口/空尺寸时调会算出 inf/nan frame；每轮重复调会
                // 最大化/还原反复横跳。每客体只补一次，窗口就绪才调。
                UIView *guestView = viewController.view;
                if (!state.maximizeAttempted &&
                    [self isStateForegroundVisible:state] &&
                    !state.transitioning && guestView.window != nil &&
                    CGRectGetWidth(guestView.window.bounds) > 0 &&
                    CGRectGetHeight(guestView.window.bounds) > 0) {
                    state.maximizeAttempted = YES;
                    LCNPCallVoidInstanceMethod(viewController,
                                               @"maximizeWindow");
                }
                continue;
            }
            state.maximizeAttempted = NO;
            id navigationBarObject =
                LCNPValueForKeySafe(viewController, @"navigationBar");
            UIView *navigationBar =
                [navigationBarObject isKindOfClass:[UIView class]]
                    ? (UIView *)navigationBarObject : nil;
            if (navigationBar != nil &&
                (!navigationBar.hidden || navigationBar.alpha > 0.01)) {
                if (dockCollapsed &&
                    viewController.view.window != nil) {
                    // 官方路径：高度归 0 + 安全区重算，客体铺满。
                    LCNPCallVoidInstanceMethod(viewController,
                                               @"updateVerticalConstraints");
                } else {
                    // 坞类取不到的旧版兜底：至少标题栏本身不露。
                    navigationBar.hidden = YES;
                    navigationBar.alpha = 0.0;
                }
            }
            id resizeHandleObject =
                LCNPValueForKeySafe(viewController, @"resizeHandle");
            if ([resizeHandleObject isKindOfClass:[UIView class]]) {
                UIView *resizeHandle = (UIView *)resizeHandleObject;
                resizeHandle.hidden = YES;
                resizeHandle.alpha = 0.0;
            }
        }
    } @catch (NSException *exception) {
    } @finally {
        LCNPSuppressingNativeChrome = NO;
    }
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
    // 同步先装钩子：客体可能在 LC 启动恢复/点图标时立刻创建，
    // 等 dispatch_async 的 pollTick 再装就晚一帧露原生窗口栏/灰坞。
    if ([NSThread isMainThread]) {
        [self installNativeChromeHooksIfNeeded];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (self.monitoring) return;
            self.monitoring = YES;
            [[NSNotificationCenter defaultCenter]
                addObserver:self
                   selector:@selector(handleHostDidEnterBackground)
                       name:UIApplicationDidEnterBackgroundNotification
                     object:nil];
            [[NSNotificationCenter defaultCenter]
                addObserver:self
                   selector:@selector(handleHostDidBecomeActive)
                       name:UIApplicationDidBecomeActiveNotification
                     object:nil];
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

- (void)pollNow {
    [self pollTick];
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
        [self suppressNativeMultitaskChrome];
    } @catch (NSException *exception) {
    }
    @try {
        BOOL anyVisible = NO;
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        for (LCNPGuestState *state in self.states) {
            // 标记自愈：非过渡中且真实视图已可见，旧最小化标记
            // 必是 launch URL 官方带回后残留，清掉免得桌面盖客体。
            if (!state.transitioning &&
                (state.minimizedByPlugin || state.hiddenFallback) &&
                [self isGuestViewVisible:state.guestView]) {
                state.minimizedByPlugin = NO;
                state.hiddenFallback = NO;
            }
            if (![self isStateForegroundVisible:state]) {
                state.videoWasVisible = NO;
                continue;
            }
            anyVisible = YES;
            if ([self isStateFullyEnteredForVideoResume:state]) {
                if (!state.videoWasVisible) {
                    // 客体已完全进入应用页面（启动链接带回等路径）：
                    // 恢复被自动暂停的视频。
                    [self resumeVideoForState:state];
                }
                state.videoWasVisible = YES;
            } else {
                // 桌面/任务卡盖着或进出动画中：几何可见也不算进入
                // 应用页面，不续播、不记已可见，覆盖层收起后的
                // 下一轮轮询再续播。
                state.videoWasVisible = NO;
            }
            [self noteVisibleState:state];
            if (state.lastSnapshotAt <= 0.0) {
                // 客体刚出现先不截快照：全屏渲染+空白检测是主线程
                // 重活，压在启动动画上就是白雾卡顿。延后 5 秒再截，
                // 最小化/切换器路径仍会即时截。
                state.lastSnapshotAt = now;
            } else if (!state.transitioning &&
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
    // 空白图不覆盖旧真快照。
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
        // 远程场景渲染成图常空白，但 snapshotView 本体带真画面，
        // 留住它给切换器卡片直接缩放显示。
        UIView *liveSnapshot = [guestView snapshotViewAfterScreenUpdates:NO];
        if (liveSnapshot != nil &&
            !CGRectIsEmpty(liveSnapshot.bounds)) {
            [liveSnapshot removeFromSuperview];
            state.snapshotView = liveSnapshot;
        }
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
        // 快照失败保留旧快照。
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
    // 无快照海报玻璃压低透明度，展开到全屏也不整屏白雾。
    glass.alpha = 0.45;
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
    __block BOOL completed = NO;
    void (^finish)(void) = ^{
        if (completed) return;
        completed = YES;
        __strong typeof(weakSelf) strongSelf = weakSelf;
        window.hidden = YES;
        [strongSelf.transitionWindows removeObject:window];
        if (completion != nil) completion();
    };
    // 硬兜底：动画 completion 被打断/暂停时也必须撤过渡窗并回调，
    // 否则恢复保活客体时桌面永远不藏，第二次点应用像没进去。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), finish);
    [UIView animateWithDuration:0.34 delay:0.0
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
        finish();
    }];
}

- (void)minimizeStateKeepingAlive:(LCNPGuestState *)state
                       generation:(NSUInteger)generation
                       completion:(void (^)(void))completion {
    UIView *guestView = state.guestView;
    BOOL minimizeAvailable = [self
        callPluginGuestDismissalSelector:@"minimizeWindow"
                      onViewController:state.guestViewController];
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
        for (LCNPGuestState *state in visibleStates) {
            [self pauseVideoForState:state];
        }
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
        // 主动点开即清旧保活标记：恢复判定看真实 hidden/alpha/
        // superview，不靠标记；若恢复被拒走 launch URL，官方会把
        // 已最小化客体带回 LC 窗口，标记不清轮询会误判客体仍
        // 不可见，插件桌面一直盖住，第二次点开像根本没进去。
        if (state != nil) {
            state.minimizedByPlugin = NO;
            state.hiddenFallback = NO;
            if (app.folderName.length > 0) {
                state.folderName = app.folderName;
            }
        }
        [self noteVisibleState:state];
    } @catch (NSException *exception) {
    }
}

- (void)clearMinimizedMarks {
    for (LCNPGuestState *state in self.states) {
        state.minimizedByPlugin = NO;
    }
}

#pragma mark 原生堆叠应用切换器

// 原生 iOS 上滑停留式切换器：桌面壁纸模糊变亮背景，约屏宽/屏高
// 72% 的大圆角卡居中左右重叠堆叠，邻卡露边，每卡上方小图标 +
// 应用名左对齐，底部不放图标排。横滑吸附切换、点卡进入、上滑卡关闭、点空白回
// 应用页。只列已打开/运行中的客体（含最小化保活），未打开的已安装
// 应用绝不进卡片；已安装列表仅用于给运行客体匹配图标/名称。
// 预览用客体快照（前台定期保存、最小化前再截），没有快照用桌面
// 绝不放图标海报。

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
        if ([self state:state matchesApp:app]) {
            if (app.folderName.length > 0) {
                state.folderName = app.folderName;
            }
            return app;
        }
    }
    // 强标识对不上时再按标题兜底找图标（只用于显示/启动入口，
    // 关闭仍按原客体对象，不会关错应用）。
    if (state.title.length > 0) {
        for (LCNPAppModel *app in apps) {
            if ([app.displayName isEqualToString:state.title] ||
                [app.folderName isEqualToString:state.title]) {
                if (app.folderName.length > 0) {
                    state.folderName = app.folderName;
                }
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
        if (!self.switcherPresented) {
            // 切换器盖住当前应用：暂停它真正在播的视频，点卡
            // 切回才恢复；取消回桌面保持暂停。
            for (LCNPGuestState *state in states) {
                if ([self isStateForegroundVisible:state]) {
                    [self pauseVideoForState:state];
                }
            }
        }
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

- (NSArray<LCNPAppModel *> *)floatingDockRunningApps {
    @try {
        NSMutableArray<LCNPAppModel *> *apps = [NSMutableArray array];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        for (LCNPGuestState *state in [self orderedSwitcherStates]) {
            LCNPAppModel *app = [self appForSwitcherState:state];
            if (app == nil) continue;
            NSString *key = app.folderName.length > 0 ? app.folderName
                : (app.bundleId ?: app.displayName ?: @"");
            if (key.length == 0 || [seen containsObject:key]) continue;
            [seen addObject:key];
            [apps addObject:app];
        }
        return apps;
    } @catch (NSException *exception) {
        return @[];
    }
}

- (void)activateFloatingDockApp:(LCNPAppModel *)app {
    if (app == nil) return;
    @try {
        [self dismissAppSwitcher];
        // 点当前已打开软件：留在该软件，只收竖列（竖列在悬浮球
        // 侧已收起），绝不走启动/最小化回桌面。判定看真实视图
        // 是否在前台，不看 minimizedByPlugin 等标记——标记残留时
        // isStateForegroundVisible 为假，旧逻辑会误走 launch，
        // 把当前客体最小化、桌面盖上来，看着像点它就回桌面。
        // 身份除强标识外再认标题/bundleId 宽松匹配：竖列模型是
        // 按标题兜底配出来的，容器 UUID 对不上时强标识会判不
        // 匹配，同样会误把当前客体当别人最小化掉。
        for (LCNPGuestState *state in [self orderedSwitcherStates]) {
            UIView *loadedView = state.guestViewController.isViewLoaded
                ? state.guestViewController.view : nil;
            BOOL reallyVisible =
                [self isGuestViewVisible:state.guestView] ||
                (loadedView != state.guestView &&
                 [self isGuestViewVisible:loadedView]);
            if (!reallyVisible) continue;
            [self updateIdentifiersForState:state];
            BOOL sameApp = [self state:state matchesApp:app] ||
                (state.title.length > 0 &&
                 ([state.title isEqualToString:app.displayName] ||
                  [state.title isEqualToString:app.folderName])) ||
                (state.bundleId.length > 0 &&
                 ([state.bundleId isEqualToString:app.bundleId] ||
                  [state.bundleId isEqualToString:app.folderName]));
            if (sameApp) {
                if (app.folderName.length > 0) {
                    state.folderName = app.folderName;
                }
                [self activateStateDirectly:state];
                return;
            }
        }
        // 点其他软件才切换；首页回桌面走 handleDockHomeTap。
        [[LCNPDesktopManager sharedManager] launchAppFromFloatingDock:app];
    } @catch (NSException *exception) {
    }
}

- (BOOL)closeFloatingDockApp:(LCNPAppModel *)app
                  completion:(void (^ _Nullable)(void))completion {
    if (app == nil) return NO;
    @try {
        NSArray<LCNPGuestState *> *states = [self orderedSwitcherStates];
        // 先强标识精确认，再宽松认：竖列模型按标题兜底配出时
        // bundleId/dataUUID 可能与客体对不上，matchesApp 会判不
        // 匹配，旧路 closeGuestForApp 找不到客体直接返回 NO，
        // 红叉/长按看着就没反应。宽松口径与点竖列切换一致，
        // 且只在已打开客体里认，不会关到未打开的应用。
        LCNPGuestState *target = nil;
        for (LCNPGuestState *state in states) {
            if ([self state:state matchesApp:app] ||
                (state.folderName.length > 0 &&
                 [state.folderName isEqualToString:app.folderName])) {
                target = state;
                break;
            }
        }
        if (target == nil) {
            for (LCNPGuestState *state in states) {
                [self updateIdentifiersForState:state];
                BOOL sameApp =
                    (state.title.length > 0 &&
                     ([state.title isEqualToString:app.displayName] ||
                      [state.title isEqualToString:app.folderName])) ||
                    (state.bundleId.length > 0 &&
                     ([state.bundleId isEqualToString:app.bundleId] ||
                      [state.bundleId isEqualToString:app.folderName]));
                if (sameApp) {
                    target = state;
                    break;
                }
            }
        }
        if (target == nil) return NO;
        return [self closeGuestState:target
                           iconFrame:CGRectZero
                          completion:completion];
    } @catch (NSException *exception) {
        return NO;
    }
}

- (BOOL)closeAllGuestsAndReturnDesktop {
    @try {
        for (UIViewController *viewController in
             [self discoverGuestViewControllers]) {
            [self installStateForViewController:viewController];
        }
        [self cleanupDeadStates];
        NSArray<LCNPGuestState *> *states = [self.states copy];
        [self dismissAppSwitcher];
        if (states.count == 0) return NO;
        // 桌面先同步盖住 LC 主窗口，客体在底下逐个真关闭，
        // 全程不露 LC 原生列表。
        [[LCNPDesktopManager sharedManager] prepareDesktopForGuestReturn];
        for (LCNPGuestState *state in states) {
            state.transitioning = NO;
            state.dismissGeneration += 1;
            BOOL closed = [self
                callPluginGuestDismissalSelector:@"closeWindow"
                              onViewController:state.guestViewController];
            if (!closed) {
                // closeWindow 不可用时藏掉兜底，不假装已真关闭进程。
                state.guestView.hidden = YES;
                state.hiddenFallback = YES;
                state.minimizedByPlugin = NO;
            } else {
                [self.states removeObject:state];
            }
            [self restoreGuestViewAppearance:state];
        }
        self.lastVisibleState = nil;
        self.previousState = nil;
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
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
        MIN(36.0, MAX(26.0, CGRectGetWidth(frame) * 0.115));
    preview.layer.cornerCurve = kCACornerCurveContinuous;
    preview.clipsToBounds = NO;
    preview.userInteractionEnabled = NO;
    preview.layer.borderWidth = 0.5;
    preview.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.45].CGColor;
    UIView *clip = [[UIView alloc] initWithFrame:preview.bounds];
    clip.layer.cornerRadius = preview.layer.cornerRadius;
    clip.layer.cornerCurve = kCACornerCurveContinuous;
    clip.clipsToBounds = YES;
    clip.userInteractionEnabled = NO;
    clip.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1.0];
    [preview addSubview:clip];
    // 真实预览：优先活快照视图（前台现截/最小化前留存），
    // 其次真快照图。绝不放图标海报。
    UIView *live = nil;
    if ([self isStateForegroundVisible:state] &&
        state.guestView != nil) {
        live = [state.guestView snapshotViewAfterScreenUpdates:NO];
        if (live != nil) state.snapshotView = live;
    }
    if (live == nil) live = state.snapshotView;
    if (live != nil && !CGRectIsEmpty(live.bounds)) {
        [live removeFromSuperview];
        // 整屏等比缩放（fit）不裁边：旧版 fill 会把左侧内容裁掉。
        CGFloat scale = MIN(CGRectGetWidth(frame) / CGRectGetWidth(live.bounds),
                            CGRectGetHeight(frame) / CGRectGetHeight(live.bounds));
        live.transform = CGAffineTransformMakeScale(scale, scale);
        live.center = CGPointMake(CGRectGetWidth(frame) / 2.0,
                                  CGRectGetHeight(frame) / 2.0);
        live.userInteractionEnabled = NO;
        [clip addSubview:live];
        return preview;
    }
    UIImage *snapshot = state.snapshotImage;
    if (snapshot != nil && ![self snapshotImageLooksBlank:snapshot]) {
        UIImageView *imageView = [[UIImageView alloc] initWithImage:snapshot];
        imageView.frame = clip.bounds;
        imageView.contentMode = UIViewContentModeScaleAspectFit;
        [clip addSubview:imageView];
    }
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
    CGRect bounds = self.switcherWindow.bounds;
    rootView.frame = bounds;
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
    // 同款渐变），色彩透出来；照原生上滑停留时壁纸虚化的样子。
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
        // 无相册图时跟桌面同款：已选主题用主题色，未选默认渐变。
        NSArray<UIColor *> *themeColors =
            [LCNPSettings selectedWallpaperThemeColors];
        if (themeColors.count > 0) {
            NSMutableArray *cgColors = [NSMutableArray array];
            for (UIColor *color in themeColors) {
                [cgColors addObject:(id)color.CGColor];
            }
            gradient.colors = cgColors;
        } else {
            gradient.colors = @[
                (id)[UIColor colorWithRed:0.08 green:0.10 blue:0.34
                                    alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.24 green:0.16 blue:0.52
                                    alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.04 green:0.42 blue:0.54
                                    alpha:1.0].CGColor,
            ];
        }
        gradient.locations = @[@0.0, @0.55, @1.0];
        gradient.startPoint = CGPointMake(0.0, 0.0);
        gradient.endPoint = CGPointMake(1.0, 1.0);
        [gradientView.layer addSublayer:gradient];
        [rootView addSubview:gradientView];
    }
    // 切换卡背景：壁纸强模糊后压暗成深蓝灰，卡片更突出。
    UIVisualEffectView *backdrop = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect
            effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    backdrop.frame = bounds;
    backdrop.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.userInteractionEnabled = NO;
    [rootView addSubview:backdrop];
    UIView *brighten = [[UIView alloc] initWithFrame:bounds];
    brighten.userInteractionEnabled = NO;
    brighten.backgroundColor =
        [UIColor colorWithRed:0.03 green:0.05 blue:0.10 alpha:0.38];
    [rootView addSubview:brighten];
    UITapGestureRecognizer *backdropTap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleSwitcherBackdropTap)];
    backdropTap.delegate = self;
    backdropTap.name = @"LCNPSwitcherBackdropTap";
    [rootView addGestureRecognizer:backdropTap];

    // 原生比例：卡约屏宽 72%、屏高 72%，整卡屏幕居中（旧版近全高
    // 太大）；图标+名称在卡上方，底部不放图标排。
    CGFloat cardWidth = landscape
        ? MIN(width * 0.52, height * 1.05)
        : width * 0.76;
    // 预览本体正好屏宽/屏高 72%（整屏等比、无黑边不裁），
    // 上方 36pt 是图标+名称行，整组居中。
    CGFloat cardHeight = landscape ? height * 0.82
                                   : 36.0 + height * 0.76;
    CGFloat cardTop = (height - cardHeight) / 2.0;
    (void)safe;
    // 步距小于卡宽形成左右重叠堆叠，邻卡只露边和上方标题。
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
        // 当前卡最前，越远的邻卡越靠后，左右都形成堆叠。
        card.layer.zPosition =
            100.0 - fabs((CGFloat)index -
                         (CGFloat)self.switcherSelectedIndex) * 10.0;
    }
    [scroll setContentOffset:CGPointMake(
        self.switcherSelectedIndex * stride, 0.0) animated:NO];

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
    icon.frame = CGRectMake(2.0, 0.0, 26.0, 26.0);
    icon.layer.cornerRadius = 6.0;
    icon.layer.cornerCurve = kCACornerCurveContinuous;
    icon.clipsToBounds = YES;
    icon.contentMode = UIViewContentModeScaleAspectFill;
    icon.userInteractionEnabled = NO;
    [card addSubview:icon];

    UILabel *nameLabel = [[UILabel alloc] initWithFrame:CGRectMake(
        36.0, 0.0, MAX(40.0, size.width - 44.0), 26.0)];
    nameLabel.text = name;
    nameLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    nameLabel.textColor = [UIColor whiteColor];
    nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    nameLabel.layer.shadowColor = [UIColor blackColor].CGColor;
    nameLabel.layer.shadowOpacity = 0.35;
    nameLabel.layer.shadowRadius = 6.0;
    nameLabel.layer.shadowOffset = CGSizeZero;
    nameLabel.userInteractionEnabled = NO;
    [card addSubview:nameLabel];

    UIView *preview = [self switcherPreviewForState:state app:app
        frame:CGRectMake(0.0, 36.0, size.width,
                         MAX(120.0, size.height - 36.0))];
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
    BOOL closed = [self
        callPluginGuestDismissalSelector:@"closeWindow"
                      onViewController:state.guestViewController];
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
        (void)rootPoint;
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
    // 内置 SideStore 客体的 bundleId 是 SideStore 本体/框架标识，
    // 与合成模型的 folderName 对不上强标识；按 builtinSideStore +
    // 标题/bundleId 含 sidestore 认作同一客体，否则已开 SS 会被
    // minimizeVisibleGuestsExceptApp 当别人最小化、标记清不掉，
    // 轮询把桌面顶回来（黑屏→原生列表→桌面，进不了 SS 页）。
    if ([app.folderName isEqualToString:@"builtinSideStore"] &&
        ([state.title isEqualToString:@"SideStore"] ||
         [state.bundleId.lowercaseString containsString:@"sidestore"] ||
         [state.bundleId isEqualToString:@"builtinSideStore"])) {
        return YES;
    }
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
    return [self closeGuestState:[self stateForApp:app]
                       iconFrame:iconFrame
                      completion:completion];
}

/// 按原客体对象真关闭（身份已在调用方认准，不再按模型强标识查找）。
- (BOOL)closeGuestState:(LCNPGuestState *)state
              iconFrame:(CGRect)iconFrame
             completion:(void (^ _Nullable)(void))completion {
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
        BOOL closed = [self
            callPluginGuestDismissalSelector:@"closeWindow"
                          onViewController:state.guestViewController];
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
    [guestView.layer removeAllAnimations];
    guestView.hidden = NO;
    guestView.alpha = 1.0;
    guestView.transform = CGAffineTransformIdentity;
    // guestView 的父视图是 LC 窗口宿主视图，不是 window 本身；
    // 对 window 调 bringSubviewToFront 无效，客体会被别的客体/
    // 原生列表盖住，看着像恢复失败。按官方恢复路径提父视图层级。
    [guestView.superview bringSubviewToFront:guestView];
    [self noteVisibleState:state];
    state.videoWasVisible = YES;
    [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
    [self resumeVideoForState:state];
}

- (void)minimizeVisibleGuestsExceptApp:(LCNPAppModel *)app {
    @try {
        for (UIViewController *viewController in
             [self discoverGuestViewControllers]) {
            [self installStateForViewController:viewController];
        }
        [self cleanupDeadStates];
        for (LCNPGuestState *state in [self.states copy]) {
            if (![self isStateForegroundVisible:state]) continue;
            if (app != nil) {
                // 目标客体绝不最小化：强标识对不上时再认标题/
                // bundleId 宽松匹配（竖列模型标题兜底配出时
                // 容器 UUID 可能对不上），否则点当前软件会被
                // 当别人收回桌面。
                [self updateIdentifiersForState:state];
                BOOL isTarget = [self state:state matchesApp:app] ||
                    (state.title.length > 0 &&
                     ([state.title isEqualToString:app.displayName] ||
                      [state.title isEqualToString:app.folderName])) ||
                    (state.bundleId.length > 0 &&
                     ([state.bundleId isEqualToString:app.bundleId] ||
                      [state.bundleId isEqualToString:app.folderName]));
                if (isTarget) continue;
            }
            [self pauseVideoForState:state];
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
    // 不能走 launch URL 重启/新建窗口。保活判定不能只看标记/
    // hidden：最小化动画被打断时官方 completion 直接 return，
    // guestView 留在 alpha=0、scale=0.1 未 hidden；标记也可能
    // 已被清。只要客体还挂在宿主、进程还在、当前不在前台，
    // 就按保活恢复。进程已死/视图已摘除则返回 NO，桌面走
    // 正常启动重新拉起，不恢复一具白屏空壳等几秒退回。
    if (state == nil || state.guestView == nil ||
        state.guestView.superview == nil ||
        state.guestView.window == nil ||
        [self isStateForegroundVisible:state]) {
        return NO;
    }
    // 不拿 isAppRunning 当恢复门槛：pid 回填/进程组判定偶发
    // 为假时，客体明明还挂在宿主却被拒恢复，随后 launch URL
    // 把它带回底下、桌面又盖住。先按真实视图恢复，动画完
    // 再验真实可见性，失败才走正常启动。
    UIView *guestView = state.guestView;
    state.minimizedByPlugin = NO;
    state.hiddenFallback = NO;
    state.dismissGeneration += 1;
    NSUInteger generation = state.dismissGeneration;
    state.transitioning = YES;
    // 桌面同步盖在 LC 主窗口之上，快照克隆从图标展开到全屏；
    // 真实客体在底下恢复全屏，动画完才藏桌面露客体，不闪原生列表。
    [[LCNPDesktopManager sharedManager]
        showDesktopUnderGuestWindow:guestView.window];
    // 按官方 animateViewAppearance 恢复：先摘残留动画，再
    // hidden=NO、alpha=1、transform 归位、提父视图层级。
    // originalAlpha/originalTransform 可能是在最小化途中采的
    // alpha=0/scale=0.1，照它恢复就是整屏白雾/看不见客体。
    [guestView.layer removeAllAnimations];
    guestView.hidden = NO;
    guestView.alpha = 1.0;
    guestView.transform = CGAffineTransformIdentity;
    [guestView.superview bringSubviewToFront:guestView];
    [guestView setNeedsLayout];
    [guestView layoutIfNeeded];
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
        if (state.dismissGeneration != generation) return;
        if ([strongSelf isGuestViewVisible:guestView]) {
            [strongSelf noteVisibleState:state];
            state.videoWasVisible = YES;
            [[LCNPDesktopManager sharedManager] guestReturnedToForeground];
            [strongSelf resumeVideoForState:state];
            return;
        }
        // 恢复后客体仍不可见/进程已死：不藏桌面露白屏，标记
        // 藏起并走正常启动重新拉起（此时死客体判定会让
        // restore 返回 NO，不会循环恢复空壳）。
        guestView.hidden = YES;
        state.hiddenFallback = YES;
        state.minimizedByPlugin = NO;
        [[LCNPDesktopManager sharedManager] showDesktopAfterGuestDismissed];
        [[LCNPDesktopManager sharedManager] launchAppFromFloatingDock:app];
    }];
    return YES;
}

#pragma mark 经典客体回首页（悬浮球触发）

- (BOOL)classicReturnHomeFromFloatingBall {
    if (self.classicReturning) {
        return YES;
    }
    [LCNPGuestVideoAutoPause pauseNow];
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

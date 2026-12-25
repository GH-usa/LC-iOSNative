// LCNPLaunchShield.m
// 1) 冷启动：LC 原生界面一出现就用高一层的黑幕盖住，插件桌面画好再淡出 —— 不再“先进原桌面”
// 2) 安装弹窗：UIAlertController 要被原生窗口呈现时，改由插件桌面呈现 —— 不再被桌面挡住
#import "LCNPLaunchShield.h"
#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import <objc/runtime.h>

@interface LCNPShieldRootViewController : UIViewController
@end

@implementation LCNPShieldRootViewController
@end

static UIWindow *LCNPCoverWindow = nil;
static BOOL LCNPShieldRevealed = NO;
static BOOL LCNPHostConfirmed = NO;

static void (*LCNPOriginalMakeKeyAndVisible)(id, SEL) = NULL;
static IMP LCNPOriginalPresentIMP = NULL;

static BOOL LCNPShieldIsHost(void) {
    if (LCNPHostConfirmed) {
        return YES;
    }
    @try {
        if ([LCNPEnv isHostProcess]) {
            LCNPHostConfirmed = YES;
        }
    } @catch (NSException *exception) {
    }
    return LCNPHostConfirmed;
}

static BOOL LCNPWindowIsOurs(UIWindow *window) {
    if (![window isKindOfClass:[UIWindow class]]) {
        return YES;
    }
    NSString *name = NSStringFromClass(window.rootViewController.class) ?: @"";
    return [name hasPrefix:@"LCNP"];
}

static void LCNPShowCover(UIWindowScene *scene) {
    if (LCNPCoverWindow != nil || LCNPShieldRevealed || scene == nil || !LCNPShieldIsHost()) {
        return;
    }
    @try {
        UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
        window.windowLevel = UIWindowLevelAlert + 100.0;
        window.backgroundColor = [UIColor blackColor];

        LCNPShieldRootViewController *root = [[LCNPShieldRootViewController alloc] init];
        root.view.backgroundColor = [UIColor blackColor];

        UIActivityIndicatorView *spinner =
            [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        spinner.color = [UIColor colorWithWhite:1.0 alpha:0.45];
        spinner.translatesAutoresizingMaskIntoConstraints = NO;
        [root.view addSubview:spinner];
        [NSLayoutConstraint activateConstraints:@[
            [spinner.centerXAnchor constraintEqualToAnchor:root.view.centerXAnchor],
            [spinner.centerYAnchor constraintEqualToAnchor:root.view.centerYAnchor],
        ]];
        [spinner startAnimating];

        window.rootViewController = root;
        window.hidden = NO;   // 不要 makeKeyAndVisible，避免抢 key window
        LCNPCoverWindow = window;

        // 兜底：桌面没建起来也不能一直黑着
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            LCNPLaunchShieldReveal();
        });
    } @catch (NSException *exception) {
    }
}

void LCNPLaunchShieldEnsure(void) {
    if (LCNPCoverWindow != nil || LCNPShieldRevealed || !LCNPShieldIsHost()) {
        return;
    }
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            LCNPLaunchShieldEnsure();
        });
        return;
    }
    @try {
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            if (window.windowLevel != UIWindowLevelNormal || window.isHidden) {
                continue;
            }
            if (LCNPWindowIsOurs(window)) {
                continue;
            }
            LCNPShowCover(window.windowScene);
            if (LCNPCoverWindow != nil) {
                return;
            }
        }
    } @catch (NSException *exception) {
    }
}

void LCNPLaunchShieldReveal(void) {
    if (LCNPShieldRevealed) {
        return;
    }
    LCNPShieldRevealed = YES;
    UIWindow *window = LCNPCoverWindow;
    LCNPCoverWindow = nil;
    if (window == nil) {
        return;
    }
    void (^fade)(void) = ^{
        [UIView animateWithDuration:0.28
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            window.alpha = 0.0;
        } completion:^(BOOL finished) {
            window.hidden = YES;
            window.rootViewController = nil;
        }];
    };
    if ([NSThread isMainThread]) {
        fade();
    } else {
        dispatch_async(dispatch_get_main_queue(), fade);
    }
}

static void LCNPMakeKeyAndVisible(id self, SEL _cmd) {
    if (LCNPOriginalMakeKeyAndVisible) {
        LCNPOriginalMakeKeyAndVisible(self, _cmd);
    }
    @try {
        if (![self isKindOfClass:[UIWindow class]]) {
            return;
        }
        UIWindow *window = (UIWindow *)self;
        if (window.windowLevel != UIWindowLevelNormal || window.isHidden) {
            return;
        }
        if (LCNPWindowIsOurs(window)) {
            return;
        }
        LCNPShowCover(window.windowScene);
    } @catch (NSException *exception) {
    }
}

static void LCNPPresentViewController(id self, SEL _cmd, UIViewController *viewController,
                                      BOOL animated, void (^completion)(void)) {
    if (!LCNPOriginalPresentIMP) {
        return;
    }
    @try {
        if ([viewController isKindOfClass:[UIAlertController class]] && LCNPShieldIsHost()) {
            UIViewController *presenter = [[LCNPDesktopManager sharedManager] lcnpAlertPresenterIfVisible];
            if (presenter != nil && presenter != (UIViewController *)self && presenter.view.window != nil) {
                UIWindow *sourceWindow = [(UIViewController *)self isViewLoaded] ? [(UIViewController *)self view].window : nil;
                if (sourceWindow != presenter.view.window) {
                    static char kLCNPRedirectedKey;
                    if (objc_getAssociatedObject(viewController, &kLCNPRedirectedKey) == nil) {
                        objc_setAssociatedObject(viewController, &kLCNPRedirectedKey, @YES,
                                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        [presenter.view.window makeKeyWindow];
                        [presenter presentViewController:viewController animated:animated completion:completion];
                        return;
                    }
                }
            }
        }
    } @catch (NSException *exception) {
    }
    ((void (*)(id, SEL, UIViewController *, BOOL, void (^)(void)))LCNPOriginalPresentIMP)(self, _cmd, viewController,
                                                                                          animated, completion);
}

void LCNPLaunchShieldInstall(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @try {
            Method makeKey = class_getInstanceMethod([UIWindow class], @selector(makeKeyAndVisible));
            if (makeKey != NULL) {
                LCNPOriginalMakeKeyAndVisible = (void (*)(id, SEL))method_getImplementation(makeKey);
                method_setImplementation(makeKey, (IMP)LCNPMakeKeyAndVisible);
            }
            Method present = class_getInstanceMethod([UIViewController class],
                                                     @selector(presentViewController:animated:completion:));
            if (present != NULL) {
                LCNPOriginalPresentIMP = method_getImplementation(present);
                method_setImplementation(present, (IMP)LCNPPresentViewController);
            }
            NSLog(@"[LCMod] launch shield installed, host=%d", (int)[LCNPEnv isHostProcess]);
        } @catch (NSException *exception) {
            NSLog(@"[LCMod] launch shield install failed: %@", exception);
        }
    });
}
// LCNPReturnGesture.m
// 悬浮球移除后的“回桌面”手势：双指向上滑。
//
// 设计要点：
// 1. 用自定义 UIGestureRecognizer，永远停在 Possible、不识别、不取消触摸，
//    所以不会和 App 自己的手势仲裁，也不会吞触摸；它只是“旁听”多指轨迹。
// 2. 判定：两指平均位移向上 ≥ 110pt、横向偏移 ≤ 60pt、1.4s 内完成。
// 3. 命中后走和悬浮球“回桌面”相同的老路：
//    -[LCNPGuestManager classicReturnHomeFromFloatingBall]。
// 4. 只挂 Normal 层窗口，跳过插件自己的窗口与键盘类窗口。

#import "LCNPReturnGesture.h"
#import "LCNPGuest.h"
#import "LCNPCommon.h"

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static char kLCNPReturnGestureKey;

// 老方法可能没在头文件里声明，补一条私有声明，避免 ARC 下的可见性告警。
@interface LCNPGuestManager (LCNPReturnPrivate)
- (BOOL)classicReturnHomeFromFloatingBall;
@end

static const CGFloat LCNPReturnUpDistance = 110.0;   // 两指平均上滑距离（pt）
static const CGFloat LCNPReturnMaxDrift = 60.0;      // 允许的左右漂移（pt）
/// 每根手指至少要往上走的距离，防止「双指缩放时中心被带着上移」误触发。
static const CGFloat LCNPReturnFingerUpDistance = 30.0;
static const NSTimeInterval LCNPReturnMaxDuration = 1.4; // 最长用时（秒）
static const NSTimeInterval LCNPReturnCooldown = 1.5;    // 两次触发最小间隔

#pragma mark - 触发

static void LCNPTriggerReturnHome(void) {
    static NSTimeInterval sLastFire = 0;
    NSTimeInterval now = CACurrentMediaTime();
    if (now - sLastFire < LCNPReturnCooldown) {
        return;
    }
    sLastFire = now;

    @try {
        UIImpactFeedbackGenerator *gen =
            [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [gen prepare];
        [gen impactOccurred];
    } @catch (NSException *exception) {
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [[LCNPGuestManager sharedManager] classicReturnHomeFromFloatingBall];
        } @catch (NSException *exception) {
            // 返回失败绝不崩客体 App。
        }
    });
}

#pragma mark - 旁听型手势识别器

@interface LCNPReturnGestureRecognizer : UIGestureRecognizer
@property (nonatomic, copy) void (^handler)(void);
@property (nonatomic, assign) BOOL tracking;
@property (nonatomic, assign) CGPoint startPoint;
@property (nonatomic, assign) NSTimeInterval startTime;
@property (nonatomic, strong) NSMutableDictionary<NSValue *, NSValue *> *fingerStarts;
@end

@implementation LCNPReturnGestureRecognizer

- (instancetype)initWithTarget:(id)target action:(SEL)action {
    self = [super initWithTarget:target action:action];
    if (self) {
        // 只旁听：不取消触摸、不延迟。
        self.cancelsTouchesInView = NO;
        self.delaysTouchesBegan = NO;
        self.delaysTouchesEnded = NO;
    }
    return self;
}

/// 两指平均点（窗口坐标）。
static CGPoint LCNPAveragePoint(NSSet<UITouch *> *touches, UIView *view) {
    if (touches.count == 0 || view == nil) {
        return CGPointZero;
    }
    CGFloat x = 0, y = 0;
    NSInteger n = 0;
    for (UITouch *touch in touches) {
        CGPoint p = [touch locationInView:view];
        x += p.x;
        y += p.y;
        n += 1;
    }
    return n > 0 ? CGPointMake(x / n, y / n) : CGPointZero;
}

static NSInteger LCNPActiveTouchCount(NSSet<UITouch *> *touches) {
    NSInteger active = 0;
    for (UITouch *touch in touches) {
        switch (touch.phase) {
            case UITouchPhaseBegan:
            case UITouchPhaseMoved:
            case UITouchPhaseStationary:
                active += 1;
                break;
            default:
                break;
        }
    }
    return active;
}

- (void)resetTracking {
    self.tracking = NO;
    self.startTime = 0;
    [self.fingerStarts removeAllObjects];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    [self resetTracking];
    UIView *host = self.view;
    if (host == nil) {
        return;
    }
    NSSet<UITouch *> *all = event.allTouches;
    if (LCNPActiveTouchCount(all) != 2) {
        return;
    }
    self.tracking = YES;
    self.startTime = CACurrentMediaTime();
    self.startPoint = LCNPAveragePoint(all, host);
    if (self.fingerStarts == nil) {
        self.fingerStarts = [NSMutableDictionary dictionary];
    }
    [self.fingerStarts removeAllObjects];
    for (UITouch *touch in all) {
        UITouchPhase phase = touch.phase;
        if (phase != UITouchPhaseBegan && phase != UITouchPhaseMoved && phase != UITouchPhaseStationary) {
            continue;
        }
        NSValue *key = [NSValue valueWithPointer:(__bridge void *)touch];
        self.fingerStarts[key] = [NSValue valueWithCGPoint:[touch locationInView:host]];
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    if (!self.tracking) {
        return;
    }
    UIView *host = self.view;
    if (host == nil) {
        [self resetTracking];
        return;
    }
    NSSet<UITouch *> *all = event.allTouches;
    if (LCNPActiveTouchCount(all) != 2) {
        [self resetTracking];
        return;
    }
    CGPoint nowPoint = LCNPAveragePoint(all, host);
    CGFloat dx = nowPoint.x - self.startPoint.x;
    CGFloat dy = nowPoint.y - self.startPoint.y;
    NSTimeInterval elapsed = CACurrentMediaTime() - self.startTime;

    if (elapsed > LCNPReturnMaxDuration) {
        [self resetTracking];
        return;
    }
    BOOL everyFingerUp = (self.fingerStarts.count == 2);
    if (everyFingerUp) {
        for (NSValue *key in self.fingerStarts) {
            UITouch *touch = (__bridge UITouch *)key.pointerValue;
            UITouchPhase phase = touch.phase;
            if (phase == UITouchPhaseEnded || phase == UITouchPhaseCancelled) {
                everyFingerUp = NO;
                break;
            }
            CGPoint now = [touch locationInView:host];
            CGPoint start = self.fingerStarts[key].CGPointValue;
            if (now.y - start.y > -LCNPReturnFingerUpDistance) {
                everyFingerUp = NO;
                break;
            }
        }
    }
    if (everyFingerUp && dy <= -LCNPReturnUpDistance && fabs(dx) <= LCNPReturnMaxDrift) {
        [self resetTracking];
        if (self.handler) {
            self.handler();
        }
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    [self resetTracking];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    [self resetTracking];
}

@end

#pragma mark - 窗口挂载

static BOOL LCNPReturnWindowEligible(UIWindow *window) {
    if (window == nil) {
        return NO;
    }
    // 客体内容窗口可能是 Normal、也可能被播放器抬到 1~10 层；
    // 系统窗口（状态栏 1000、弹窗 2000、键盘 1e7）一律跳过。
    if (window.windowLevel > 100) {
        return NO;
    }
    NSString *cls = NSStringFromClass([window class]);
    if ([cls hasPrefix:@"LCNP"] || [cls containsString:@"Keyboard"] ||
        [cls containsString:@"Remote"] || [cls containsString:@"TextEffects"] ||
        [cls containsString:@"StatusBar"] || [cls containsString:@"Alert"]) {
        return NO;
    }
    UIViewController *root = window.rootViewController;
    if (root != nil && [NSStringFromClass([root class]) hasPrefix:@"LCNP"]) {
        return NO;
    }
    return YES;
}

static void LCNPReturnAttachToWindow(UIWindow *window) {
    if (!LCNPReturnWindowEligible(window)) {
        return;
    }
    if (objc_getAssociatedObject(window, &kLCNPReturnGestureKey) != nil) {
        return;
    }
    LCNPReturnGestureRecognizer *recognizer =
        [[LCNPReturnGestureRecognizer alloc] initWithTarget:[NSNull null]
                                                     action:@selector(description)];
    recognizer.handler = ^{
        LCNPTriggerReturnHome();
    };
    [window addGestureRecognizer:recognizer];
    objc_setAssociatedObject(window, &kLCNPReturnGestureKey, recognizer,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LCNPReturnScanWindows(void) {
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        for (UIWindow *window in app.windows) {
            LCNPReturnAttachToWindow(window);
        }
    } @catch (NSException *exception) {
    }
}

static void LCNPReturnWindowNotification(NSNotification *note) {
    id object = note.object;
    if ([object isKindOfClass:[UIWindow class]]) {
        LCNPReturnAttachToWindow((UIWindow *)object);
    }
}

void LCNPReturnGestureInstall(void) {
    static BOOL installed = NO;
    if (installed) {
        return;
    }
    installed = YES;

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserverForName:UIWindowDidBecomeKeyNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        LCNPReturnWindowNotification(note);
    }];
    [center addObserverForName:UIWindowDidBecomeVisibleNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
        LCNPReturnWindowNotification(note);
    }];

    NSArray<NSNumber *> *delays = @[@0.3, @1.0, @2.5, @5.0];
    for (NSNumber *delay in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(delay.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            LCNPReturnScanWindows();
        });
    }
    if ([NSThread isMainThread]) {
        LCNPReturnScanWindows();
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            LCNPReturnScanWindows();
        });
    }
}
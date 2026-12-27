// LCNPFloatingBall.m
// LC原生插件（LC-iOSNative）v1.2
// 悬浮球：原液态玻璃白环红点外观（照三合一原球：内圈白环+中心红点，
// 默认 60pt，竖列图标跟随设置大小与球同大，大小/不透明度/贴边露半/
// 闲置隐藏/红点闪烁设置恢复，旧键名尊重旧存值）+ 新功能：
// - 单击展开/收起竖列（圆图标与球同大、同轴居中，默认排在球上方），
//   点当前软件留在该软件、点其他切换、首页回桌面、首页下方设置进设置页，点后收起；
//   竖列应用图标右上角红叉、长按竖列应用图标都真关闭该应用
//   （长按只限竖列列表里的应用图标，别处长按不变）；
// - 双击只开应用切换卡、不展开竖列；长按 0.5 秒关闭全部应用回桌面（中等震动）；
// - 拖动松手按速度投影吸附左/右/上/下四边；
// - 闲置先贴边露半、再直接完全隐藏（无淡化），摸屏幕任意处恢复。

#import "LCNPFloatingBall.h"
#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import "LCNPGuest.h"
#import "LCNPSettings.h"
#import "LCNPMultitaskGesture.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static const CGFloat LCNPFloatingButtonEdgeMargin = 8.0;
static const NSTimeInterval LCNPFloatingButtonLongPressDelay = 0.5;

/// 三合一原球的玻璃壳：原生 UIGlassEffect（Regular）无额外高光/描边/
/// 白底装饰；旧系统退薄材质。通用液态玻璃助手带的高光渐变+边缘描边
/// 不是原球样式，球本体不用。
static UIVisualEffectView *LCNPCreateOriginalBallGlassView(CGFloat diameter) {
    UIVisualEffect *effect = nil;
    @try {
        Class glassClass = NSClassFromString(@"UIGlassEffect");
        SEL factory = NSSelectorFromString(@"effectWithStyle:");
        if (glassClass != Nil && [glassClass respondsToSelector:factory]) {
            // UIGlassEffectStyleRegular = 0
            id glassEffect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(
                glassClass, factory, 0);
            if ([glassEffect isKindOfClass:[UIVisualEffect class]]) {
                @try {
                    [glassEffect setValue:@NO forKey:@"interactive"];
                } @catch (NSException *exception) {
                }
                effect = (UIVisualEffect *)glassEffect;
            }
        }
    } @catch (NSException *exception) {
    }
    if (effect == nil) {
        effect = [UIBlurEffect
            effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    }
    UIVisualEffectView *view =
        [[UIVisualEffectView alloc] initWithEffect:effect];
    view.backgroundColor = [UIColor clearColor];
    view.layer.cornerRadius = diameter / 2.0;
    view.clipsToBounds = YES;
    return view;
}

typedef NS_ENUM(NSInteger, LCNPFloatingBallIdleStage) {
    LCNPFloatingBallIdleStageNormal = 0,
    LCNPFloatingBallIdleStageEdgePeek = 1,
    LCNPFloatingBallIdleStageHidden = 2,
};

typedef NS_ENUM(NSInteger, LCNPFloatingButtonEdge) {
    LCNPFloatingButtonEdgeLeft = 0,
    LCNPFloatingButtonEdgeRight = 1,
    LCNPFloatingButtonEdgeTop = 2,
    LCNPFloatingButtonEdgeBottom = 3,
};

#pragma mark - 触摸穿透窗口

/// 全屏悬浮窗口只在按钮/竖列处接触摸，其余穿透到客体，不挡应用操作。
@interface LCNPFloatingWindow : UIWindow
@property (nonatomic, weak) UIView *ballView;
@property (nonatomic, weak) UIView *dockView;
/// 边缘手势模式下的边缘条：热区靠它接手势，必须参与命中测试，否则划不到。
@property (nonatomic, weak) UIView *edgeStripView;
@end

@implementation LCNPFloatingWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha <= 0.01 || !self.userInteractionEnabled) {
        return nil;
    }
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    if (self.dockView != nil) [candidates addObject:self.dockView];
    if (self.ballView != nil) [candidates addObject:self.ballView];
    if (self.edgeStripView != nil) [candidates addObject:self.edgeStripView];
    for (UIView *view in candidates) {
        if (view.hidden || view.alpha <= 0.01 || view.superview == nil) continue;
        CGPoint local = [view convertPoint:point fromView:self];
        CGRect hitRect = CGRectInset(view.bounds, -6.0, -6.0);
        if (CGRectContainsPoint(hitRect, local)) {
            return [super hitTest:point withEvent:event] ?: view;
        }
    }
    return nil;
}
@end

/// 竖列红叉：视觉 18pt 不变，命中区四周放大 10pt，
/// 手指点角上不落空（下方应用按钮不抢这一圈）。
@interface LCNPCloseButton : UIButton
@end

@implementation LCNPCloseButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -10.0, -10.0),
                               point);
}
@end

#pragma mark - 按钮触摸视图（单一状态机入口）

@interface LCNPBallView : UIView
@property (nonatomic, copy) void (^onTouchesBegan)(NSSet<UITouch *> *touches, UIEvent *event);
@property (nonatomic, copy) void (^onTouchesMoved)(NSSet<UITouch *> *touches, UIEvent *event);
@property (nonatomic, copy) void (^onTouchesEnded)(NSSet<UITouch *> *touches, UIEvent *event);
@property (nonatomic, copy) void (^onTouchesCancelled)(NSSet<UITouch *> *touches, UIEvent *event);
@property (nonatomic, copy) void (^onAccessibilityActivate)(void);
@end

@implementation LCNPBallView
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchesBegan != nil) self.onTouchesBegan(touches, event);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchesMoved != nil) self.onTouchesMoved(touches, event);
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchesEnded != nil) self.onTouchesEnded(touches, event);
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.onTouchesCancelled != nil) self.onTouchesCancelled(touches, event);
}
- (BOOL)accessibilityActivate {
    if (self.onAccessibilityActivate != nil) {
        self.onAccessibilityActivate();
        return YES;
    }
    return [super accessibilityActivate];
}
@end

#pragma mark - 微珠（学 LCSwitcher 的「折叠微珠」）

enum { LCNPBeadStyleMinimalLine = 0, LCNPBeadStyleGlassCapsule,
       LCNPBeadStyleNeonGlow, LCNPBeadStyleObsidianDot,
       LCNPBeadStyleAuroraPill };

/// 贴边微珠：LCSwitcher 的「折叠微珠」观感 ——
/// 一条加压渐变（亮 → 半透明暗）、上下各一道细高光、边缘一条白色细描边，
/// 整颗只有 5~8pt 宽，贴屏边露出一道发光的细条，向内滑出即拉出切换器。
/// 形状随「微珠尺寸」在「细条 ↔ 圆珠」之间连续变化，圆珠时额外加一圈光晕。
@interface LCNPBeadView : LCNPBallView
@property (nonatomic, assign) NSInteger beadStyle;
@property (nonatomic, assign) CGFloat beadOpacity;
@property (nonatomic, assign) BOOL pinnedRight;
/// 向内滑（离开边）超过这个距离就直接拉开切换器，对应 LCSwitcher 的 edgeSwipe。
@property (nonatomic, assign) BOOL beadSwipeEnabled;
@property (nonatomic, strong) CAGradientLayer *beadBodyLayer;
@property (nonatomic, strong) CAGradientLayer *glowLayer;
@property (nonatomic, strong) CAShapeLayer *beadRimLayer;
@property (nonatomic, strong) CAGradientLayer *beadHighlightLayer;
@property (nonatomic, assign) BOOL beadSwipeFired;
- (void)refreshAppearance;
@end

@implementation LCNPBeadView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = UIColor.clearColor;
        self.layer.masksToBounds = NO;
        // 由外到内：柔光 → 珠体 → 描边 → 高光（体系独立于台球那套 layer）。
        _glowLayer = [CAGradientLayer layer];
        _glowLayer.type = kCAGradientLayerRadial;
        _glowLayer.startPoint = CGPointMake(0.5, 0.5);
        _glowLayer.endPoint = CGPointMake(1.0, 1.0);
        [self.layer addSublayer:_glowLayer];
        _beadBodyLayer = [CAGradientLayer layer];
        _beadBodyLayer.startPoint = CGPointMake(0.5, 0.0);
        _beadBodyLayer.endPoint = CGPointMake(0.5, 1.0);
        [self.layer addSublayer:_beadBodyLayer];
        _beadRimLayer = [CAShapeLayer layer];
        _beadRimLayer.fillColor = UIColor.clearColor.CGColor;
        [self.layer addSublayer:_beadRimLayer];
        _beadHighlightLayer = [CAGradientLayer layer];
        _beadHighlightLayer.startPoint = CGPointMake(0.5, 0.0);
        _beadHighlightLayer.endPoint = CGPointMake(0.5, 1.0);
        [self.layer addSublayer:_beadHighlightLayer];
        _beadStyle = LCNPBeadStyleMinimalLine;
        _beadOpacity = 0.90;
        _pinnedRight = YES;
        _beadMoved = CGPointZero;
        _beadSwipeFired = NO;
    }
    return self;
}

- (void)setBeadSwipeEnabled:(BOOL)enabled {
    _beadSwipeEnabled = enabled;
}

// 命中区放大：珠子很小，手指摸边就得能抓住（比可见尺寸四周各外扩），
// 但外扩区是全局窗口上的死区，所以控制在 ~16pt 内。
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -16.0, -18.0), point);
}

- (void)setHighlighted:(BOOL)highlighted {
    if (_highlighted == highlighted) return;
    _highlighted = highlighted;
    [UIView animateWithDuration:0.16 delay:0.0
                        options:(UIViewAnimationOptionBeginFromCurrentState |
                                 UIViewAnimationOptionAllowUserInteraction)
                     animations:^{ [self refreshAppearance]; }
                     completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self refreshAppearance];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    _beadMoved = CGPointZero;
    _beadSwipeFired = NO;
    [super touchesBegan:touches withEvent:event];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_beadSwipeEnabled && !_beadSwipeFired) {
        UITouch *t = touches.anyObject;
        if (t) {
            CGPoint p = [t locationInView:self];
            CGPoint s = [t previousLocationInView:self];
            CGFloat dx = p.x - s.x;
            // 只有「离开贴的那条边」才算向内划（右贴边 → dx<0；左贴边 → dx>0）。
            BOOL inward = _pinnedRight ? (dx < 0) : (dx > 0);
            if (inward) {
                _beadMoved.x += dx;
                CGFloat need = 24.0;
                if (fabs(_beadMoved.x) >= need) {
                    _beadSwipeFired = YES;
                    [self endTrackingWithFiredSwipe];
                    return;
                }
            }
        }
    }
    [super touchesMoved:touches withEvent:event];
}

- (void)refreshAppearance {
    CGRect b = self.bounds;
    CGFloat w = b.size.width, h = b.size.height;
    if (w < 1.0 || h < 1.0) return;

    // LCSwitcher 观感：一颗带柔和光晕的圆珠，不是胶囊也不是细线。
    // 光晕 / 珠体 / 高光三层叠在同一圆心，内缩由 gl 控制。
    CGFloat unit = MIN(w, h);
    UIColor *top = nil, *bottom = nil, *glow = nil, *rim = nil;
    CGFloat gl = 0.0, rimWidth = 0.5;

    switch (_beadStyle) {
        case LCNPBeadStyleGlassCapsule:
            // 玻璃珠：冷白半透，外圈一圈细光圈。
            top = [UIColor colorWithWhite:0.97 alpha:0.92];
            bottom = [UIColor colorWithWhite:0.80 alpha:0.55];
            rim = [UIColor colorWithWhite:1.0 alpha:0.55];
            glow = [UIColor colorWithWhite:1.0 alpha:0.30];
            gl = unit * 0.10;
            break;
        case LCNPBeadStyleNeonGlow:
            top = [UIColor colorWithRed:0.60 green:0.97 blue:1.00 alpha:1.0];
            bottom = [UIColor colorWithRed:0.30 green:0.40 blue:1.00 alpha:0.95];
            rim = [UIColor colorWithRed:0.80 green:0.99 blue:1.00 alpha:0.75];
            glow = [UIColor colorWithRed:0.32 green:0.84 blue:1.00 alpha:0.85];
            gl = unit * 0.16;
            break;
        case LCNPBeadStyleObsidianDot:
            // 曜石：近乎黑的实体珠，只留一道白边。
            top = [UIColor colorWithRed:0.28 green:0.28 blue:0.32 alpha:1.0];
            bottom = [UIColor colorWithRed:0.03 green:0.03 blue:0.05 alpha:1.0];
            rim = [UIColor colorWithWhite:1.0 alpha:0.34];
            glow = [UIColor colorWithWhite:0.0 alpha:0.42];
            gl = unit * 0.05;
            break;
        case LCNPBeadStyleAuroraPill:
            // 极光：青→紫粉渐变，偏亮，适合配合深色壁纸。
            top = [UIColor colorWithRed:0.38 green:0.98 blue:0.85 alpha:1.0];
            bottom = [UIColor colorWithRed:0.95 green:0.44 blue:0.86 alpha:0.96];
            rim = [UIColor colorWithWhite:1.0 alpha:0.40];
            glow = [UIColor colorWithRed:0.62 green:0.44 blue:1.00 alpha:0.80];
            gl = unit * 0.14;
            break;
        default: {
            // 极细亮线（默认）：LCSwitcher 的原味珠 —— 白亮小圆点 + 一层淡淡柔光，
            // 在浅色/深色壁纸上都只留一个「点」的存在感。
            top = [UIColor colorWithWhite:1.0 alpha:0.96];
            bottom = [UIColor colorWithWhite:0.82 alpha:0.72];
            rim = [UIColor colorWithWhite:1.0 alpha:0.42];
            glow = [UIColor colorWithWhite:1.0 alpha:0.55];
            gl = unit * 0.08;
            break;
        }
    }

    _beadBodyLayer.colors = (_beadStyle == LCNPBeadStyleAuroraPill)
        ? @[(id)top.CGColor,
            (id)[UIColor colorWithRed:0.48 green:0.44 blue:1.00 alpha:0.92].CGColor,
            (id)bottom.CGColor]
        : @[(id)top.CGColor, (id)bottom.CGColor];
    _beadBodyLayer.locations = (_beadStyle == LCNPBeadStyleAuroraPill)
        ? @[@0.0, @0.45, @1.0] : nil;
    CGRect bodyRect = CGRectInset(b, gl, gl);
    _beadBodyLayer.frame = bodyRect;
    _beadBodyLayer.cornerRadius = MIN(bodyRect.size.width, bodyRect.size.height) * 0.5;
    _beadBodyLayer.cornerCurve = kCACornerCurveContinuous;

    // 外圈柔光：圆环径向淡出，撑出「发光的一颗」而不是硬边圆。
    _glowLayer.hidden = (glow == nil);
    _glowLayer.frame = b;
    _glowLayer.cornerRadius = unit * 0.5;
    _glowLayer.colors = @[(id)[glow colorWithAlphaComponent:0.0].CGColor,
                          (id)[glow colorWithAlphaComponent:0.85].CGColor,
                          (id)[glow colorWithAlphaComponent:0.0].CGColor];
    _glowLayer.locations = @[@0.0, @0.72, @1.0];

    _beadRimLayer.hidden = (rim == nil);
    _beadRimLayer.path = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(bodyRect, 0.35, 0.35)].CGPath;
    // 描边强度可调：0 = 完全去掉白边，1 = 满白（同时跟随珠径略加粗）。
    CGFloat stroke = [LCNPSettings beadStroke];
    if (rim == nil || stroke <= 0.001) {
        _beadRimLayer.hidden = YES;
    } else {
        _beadRimLayer.hidden = NO;
        CGFloat a = rim.CGColor ? CGColorGetAlpha(rim.CGColor) : 1.0;
        _beadRimLayer.strokeColor =
            [UIColor colorWithWhite:(_beadStyle == LCNPBeadStyleNeonGlow ? 0.9 : 1.0)
                              alpha:a * stroke * 1.4].CGColor;
        _beadRimLayer.lineWidth = rimWidth * (0.6 + stroke * 1.4);
    }

    // 高光：珠体上部一小片椭圆反光，按下时整颗略放大、反光变亮。
    CGFloat hiA = (self.highlighted ? 0.95 : 0.62);
    CGFloat hiW = bodyRect.size.width * 0.46;
    CGFloat hiH = bodyRect.size.height * 0.30;
    _beadHighlightLayer.hidden = NO;
    _beadHighlightLayer.frame = CGRectMake(CGRectGetMidX(bodyRect) - hiW * 0.5,
                                       CGRectGetMinY(bodyRect) + bodyRect.size.height * 0.16,
                                       hiW, hiH);
    _beadHighlightLayer.cornerRadius = hiH * 0.5;
    _beadHighlightLayer.colors = @[(id)[UIColor colorWithWhite:1.0 alpha:hiA].CGColor,
                               (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor];
    _beadHighlightLayer.locations = @[@0.0, @1.0];

    CGFloat alpha = MAX(0.18, MIN(1.0, _beadOpacity));
    if (self.highlighted) alpha = MIN(1.0, alpha + 0.25);
    self.alpha = alpha;

    // 按下微放大 + 抬起回弹，构成“抓得住”的手感。
    CGFloat scale = self.highlighted ? 1.16 : 1.0;
    self.transform = CGAffineTransformMakeScale(scale, scale);
}
@end

#pragma mark - 闲置唤回

/// 闲置隐藏后摸屏幕任意处唤回：悬浮窗口本身穿透、收不到别处触摸，
/// 在 UIApplication 事件入口旁听 touchesBegan（不拦截、不改事件），
/// 仅开关打开时唤回/重置闲置计时。
/// 多任务客体是 LiveProcess 独立进程、远程场景呈现：客体里的触摸
/// 直接进客体进程，宿主 sendEvent: 根本收不到，只钩宿主摸客体任意处
/// 不唤回。客体进程里插件同样被加载，只装旁听钩子发 Darwin 通知，
/// 宿主收到再唤回；不建界面、不改事件，不挡客体触摸。
@interface UIApplication (LCNPFloatingButtonTouch)
- (void)lcnp_floatingButtonSendEvent:(UIEvent *)event;
@end

static NSString *const LCNPFloatingBallGuestTouchNotification =
    @"com.boshao1996.LC-iOSNative.floatingBallGuestTouch";
/// 本进程是多任务客体：触摸只发跨进程通知，不在本进程找悬浮球。
static BOOL LCNPFloatingBallIsLiveProcessListener = NO;
/// sendEvent: 原实现（保存后直调，不用交换：重复装载交换会把钩子
/// 换回去失效，保存直调最多链式旁听两次，唤回幂等无害）。
static IMP LCNPFloatingBallOriginalSendEventIMP = NULL;

#pragma mark - 管理器

@interface LCNPFloatingBallManager ()
@property (nonatomic, strong) LCNPFloatingWindow *window;
@property (nonatomic, strong) UIViewController *rootViewController;
@property (nonatomic, strong) LCNPBallView *ball;
@property (nonatomic, assign) BOOL classicMode;
@property (nonatomic, assign) BOOL classicInstallRequested;
@property (nonatomic, assign) BOOL observingActive;
@property (nonatomic, assign) BOOL enabledCached;
@property (nonatomic, assign) BOOL idleHidden;
@property (nonatomic, assign) LCNPFloatingBallIdleStage idleStage;
@property (nonatomic, strong) UIVisualEffectView *ballGlassView;
@property (nonatomic, strong) CAShapeLayer *ballRingLayer;
@property (nonatomic, strong) UIView *ballRedDotView;
@property (nonatomic, assign) CGFloat appliedBallDiameter;
@property (nonatomic, assign) NSInteger appliedRedDotBlink;
@property (nonatomic, strong) NSMutableArray<NSTimer *> *idleStageTimers;
@property (nonatomic, assign) LCNPFloatingButtonEdge edge;
/// 沿吸附边的中心位置比例（左/右边为 y/高，上/下边为 x/宽）。
@property (nonatomic, assign) CGFloat edgeRatio;
@property (nonatomic, strong) NSTimer *idleTimer;
@property (nonatomic, strong) NSTimer *longPressTimer;
@property (nonatomic, assign) BOOL longPressTriggered;
@property (nonatomic, assign) BOOL beadDragArmed;
@property (nonatomic, assign) BOOL edgeGestureFired;
@property (nonatomic, strong) UIView *edgeStripView;
@property (nonatomic, assign) BOOL panning;
@property (nonatomic, assign) CGPoint panStartPoint;
@property (nonatomic, assign) CGPoint panOriginalCenter;
@property (nonatomic, assign) CGPoint panVelocity;
@property (nonatomic, assign) CGPoint lastMovePoint;
@property (nonatomic, assign) NSTimeInterval lastMoveTime;
@property (nonatomic, weak) UITouch *activeTouch;
@property (nonatomic, assign) CGPoint touchStartPoint;
@property (nonatomic, assign) BOOL touchMovedBeyondThreshold;
@property (nonatomic, assign) NSTimeInterval touchStartTime;
@property (nonatomic, strong) UIView *dockView;
@property (nonatomic, assign) BOOL dockExpanded;
@property (nonatomic, strong) NSArray<LCNPAppModel *> *dockApps;
@property (nonatomic, copy) NSString *dockSignature;
@property (nonatomic, strong) NSTimer *pendingSingleTapTimer;
@property (nonatomic, assign) NSTimeInterval lastDoubleTapTime;
- (void)ballTouchesBegan:(NSSet<UITouch *> *)touches;
- (void)ballTouchesMoved:(NSSet<UITouch *> *)touches;
- (void)ballTouchesEnded:(NSSet<UITouch *> *)touches;
- (void)ballTouchesCancelled:(NSSet<UITouch *> *)touches;
- (void)performSingleTap;
- (void)performDoubleTap;
- (void)handleTap;
- (void)expandDock;
- (void)collapseDockAnimated:(BOOL)animated;
- (void)rebuildDockIfNeeded;
- (void)returnToDesktop;
- (void)noteScreenTouchBegan;
- (void)scheduleIdleHide;
- (void)cancelIdleTimers;
- (void)wakeFromIdleHidden;
- (CGFloat)ballDiameter;
- (void)applyBallAppearance;
- (void)applyBallAlphaAnimated:(BOOL)animated;
- (void)startRedDotBlinkIfNeeded;
- (BOOL)ensureWindow;
- (void)installScreenTouchHook;
- (void)layoutBallAnimated:(BOOL)animated;
- (void)hideForIdle;
- (void)performLongPress;
- (void)fireBeadPrimaryAction;
- (void)installEdgeGesture;
- (void)updateEdgeStripVisibility;
- (void)handleEdgePan:(UIPanGestureRecognizer *)pan;
@end

@implementation LCNPFloatingBallManager

+ (instancetype)sharedManager {
    static LCNPFloatingBallManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[LCNPFloatingBallManager alloc] init];
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        id edge = [defaults objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"floatingButton.edge"]];
        id ratio = [defaults objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"floatingButton.ratio"]];
        if ([edge isKindOfClass:[NSNumber class]]) {
            NSInteger value = [(NSNumber *)edge integerValue];
            manager.edge = (value >= LCNPFloatingButtonEdgeLeft &&
                            value <= LCNPFloatingButtonEdgeBottom)
                ? (LCNPFloatingButtonEdge)value
                : LCNPFloatingButtonEdgeRight;
            manager.edgeRatio = [ratio isKindOfClass:[NSNumber class]]
                ? LCNPClamp([ratio doubleValue], 0.08, 0.92) : 0.62;
        } else {
            // 旧球位置迁移：onLeft/centerY 换成新四边位置，旧键保存时清掉。
            BOOL onLeft = [defaults boolForKey:
                [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.onLeft"]];
            id oldRatio = [defaults objectForKey:
                [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.centerY"]];
            manager.edge = onLeft ? LCNPFloatingButtonEdgeLeft
                                  : LCNPFloatingButtonEdgeRight;
            manager.edgeRatio = [oldRatio isKindOfClass:[NSNumber class]]
                ? LCNPClamp([oldRatio doubleValue], 0.08, 0.92) : 0.62;
        }
    });
    return manager;
}

#pragma mark 安装与显隐

- (void)syncHostGuestVisible:(BOOL)guestVisible {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            (void)guestVisible;
            [self refreshVisibility];
        } @catch (NSException *exception) {
        }
    });
}

- (void)installClassicFloatingBall {
    // 两种唤出方式都要建窗：微珠模式建珠，边缘手势模式只挂右边缘条（珠隐藏）。
    // 客体进程里同样需要边缘条，否则客人里划不出来。
    if (![self beadMode] && ![self edgeGestureMode]) return;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunreachable-code"
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            self.classicMode = YES;
            self.classicInstallRequested = YES;
            if (!self.observingActive) {
                self.observingActive = YES;
                [[NSNotificationCenter defaultCenter]
                    addObserver:self
                       selector:@selector(handleDidBecomeActive)
                           name:UIApplicationDidBecomeActiveNotification
                         object:nil];
            }
            [self refreshVisibility];
        } @catch (NSException *exception) {
        }
    });
}

- (void)handleDidBecomeActive {
    if (self.classicMode && self.classicInstallRequested) {
        [self refreshVisibility];
    }
}

- (void)applyEnabledSetting {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            // 改任何悬浮设置先停旧闲置计时：不然旧计时器带着旧开关/旧等待
            // 时间继续跑，关了闲置/贴边、改了等待秒数都像没反应。
            // refreshVisibility 会按新设置重新排（闲置关则不排）。
            [self cancelIdleTimers];
            if ([self beadMode]) {
                // 刚打开开关/改设置就露出来，不停留在闲置隐藏/露半态：
                // 立即恢复不透明度与正常贴边位置。
                self.idleHidden = NO;
                self.idleStage = LCNPFloatingBallIdleStageNormal;
            }
            [self refreshVisibility];
        } @catch (NSException *exception) {
        }
    });
}

- (BOOL)shouldShow {
    // 唤出方式：0 = 折叠微珠（贴边细珠常显），1 = 边缘手势（只留右边缘条，珠隐藏）。
    // 两种模式都要窗口：微珠靠窗口承载珠，手势模式靠窗口承载边缘条（条是手势热区）。
    return [self beadMode] || [self edgeGestureMode];
}

- (void)refreshVisibility {
    self.enabledCached = [self shouldShow];
    if (!self.enabledCached) {
        [self cancelIdleTimers];
        [self.longPressTimer invalidate];
        [self.pendingSingleTapTimer invalidate];
        self.pendingSingleTapTimer = nil;
        [self collapseDockAnimated:NO];
        [self cancelIdleTimers]; // 收竖列可能刚排了闲置计时，关球后一并停
        self.idleHidden = NO;
        self.idleStage = LCNPFloatingBallIdleStageNormal;
        self.window.hidden = YES;
        return;
    }
    if (![self ensureWindow]) {
        return;
    }
    [self installScreenTouchHook];
    if (![LCNPSettings floatingBallIdleHideEnabled]) {
        // 闲置总开关关：任何路径（改设置/客体轮询/经典客体进程读到新值）
        // 都立即退出贴边露半/完全隐藏，计时停，不再排。
        [self cancelIdleTimers];
        self.idleHidden = NO;
        self.idleStage = LCNPFloatingBallIdleStageNormal;
    }
    // 先应用大小/不透明度/红点再判隐藏：闲置隐藏期间改这些设置也要生效，
    // 不能被下面的隐藏早退挡掉（alpha 仍按 idleHidden 为 0）。
    [self installEdgeGesture];
    [self applyBallAppearance];
    if (self.idleHidden) {
        // 客体轮询不能把闲置隐藏的按钮顶回来，只有摸屏才唤回。
        self.window.hidden = YES;
        return;
    }
    self.window.hidden = NO;
    // 边缘手势模式只留边缘条，珠必须藏住（否则手势模式下还挂着一颗珠）。
    self.ball.hidden = [self edgeGestureMode];
    if (self.activeTouch != nil) return;
    if (self.dockExpanded) {
        [self cancelIdleTimers];
        [self rebuildDockIfNeeded];
    }
    [self layoutBallAnimated:NO];
    if (!self.dockExpanded && self.idleStageTimers.count == 0) {
        [self scheduleIdleHide];
    }
}

- (BOOL)ensureWindow {
    if (self.window != nil) {
        UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
        if (scene != nil && self.window.windowScene != scene) {
            self.window.windowScene = scene;
        }
        if (scene != nil) {
            self.window.frame = scene.coordinateSpace.bounds;
        }
        return YES;
    }
    UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
    if (scene == nil ||
        scene.activationState != UISceneActivationStateForegroundActive) {
        return NO;
    }
    LCNPFloatingWindow *window =
        [[LCNPFloatingWindow alloc] initWithWindowScene:scene];
    LCNPApplyAppearanceModeToWindow(window);
    window.frame = scene.coordinateSpace.bounds;
    window.windowLevel = UIWindowLevelStatusBar + 2.0;
    window.backgroundColor = [UIColor clearColor];
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    root.view.userInteractionEnabled = YES;
    window.rootViewController = root;
    self.rootViewController = root;
    self.window = window;
    [self buildBall];
    window.ballView = self.ball;
    // 不 makeKey：不抢客体键盘/焦点，只显示。
    window.hidden = NO;
    return YES;
}

#pragma mark 闲置隐藏与摸屏唤回

static void LCNPFloatingBallGuestTouchCallback(
    CFNotificationCenterRef center, void *observer, CFStringRef name,
    const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [[LCNPFloatingBallManager sharedManager] noteScreenTouchBegan];
        } @catch (NSException *exception) {
        }
    });
}

/// 装触摸旁听钩子（每进程一次）。observeGuestTouch=YES 时另收多任务
/// 客体进程发来的摸屏通知（宿主用；经典客体球在本进程不收免串扰）。
static void LCNPInstallScreenTouchHook(BOOL observeGuestTouch) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method original = class_getInstanceMethod(
            [UIApplication class], @selector(sendEvent:));
        Method hooked = class_getInstanceMethod(
            [UIApplication class], @selector(lcnp_floatingButtonSendEvent:));
        if (original != NULL && hooked != NULL &&
            LCNPMethodSignaturesMatch(original, hooked) &&
            method_getImplementation(original) !=
                method_getImplementation(hooked)) {
            LCNPFloatingBallOriginalSendEventIMP =
                method_setImplementation(
                    original, method_getImplementation(hooked));
        }
        if (observeGuestTouch) {
            CFNotificationCenterAddObserver(
                CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                LCNPFloatingBallGuestTouchCallback,
                (__bridge CFStringRef)LCNPFloatingBallGuestTouchNotification,
                NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        }
    });
}

+ (void)installLiveProcessTouchListener {
    // 悬浮球已取消：多任务客体里不用再旁听触摸唤回球体。
    return;
}

- (void)installScreenTouchHook {
    LCNPInstallScreenTouchHook(!self.classicMode);
}

- (void)cancelIdleTimers {
    [self.idleTimer invalidate];
    self.idleTimer = nil;
    for (NSTimer *timer in self.idleStageTimers ?: @[]) [timer invalidate];
    self.idleStageTimers = nil;
}

- (void)noteScreenTouchBegan {
    if (!self.enabledCached &&
        (self.idleHidden ||
         self.idleStage != LCNPFloatingBallIdleStageNormal)) {
        // 缓存可能过期（设置在别处改过）：闲置态摸屏时复查真开关，
        // 别因缓存为关把唤回挡掉。
        self.enabledCached = [LCNPSettings floatingBallEnabled];
    }
    if (!self.enabledCached) return;
    if (self.idleHidden || self.idleStage != LCNPFloatingBallIdleStageNormal) {
        [self wakeFromIdleHidden];
    } else if (!self.dockExpanded) {
        // 摸屏即重新计闲置时间线；竖列展开期间暂停，不把球顶走。
        [self scheduleIdleHide];
    }
}

- (void)scheduleIdleHide {
    [self cancelIdleTimers];
    // 闲置隐藏是闲置总开关：关掉后贴边露半/完全隐藏整条时间线
    // 都不排、计时停。
    if (!self.enabledCached || self.window == nil || self.idleHidden ||
        self.dockExpanded || [self edgeGestureMode] ||
        ![LCNPSettings floatingBallIdleHideEnabled]) return;
    // 闲置时间线：贴边露半（贴边开关开时，设置秒）→ 直接完全隐藏
    // （设置秒，默认露半 5 秒、隐藏 10 秒），无淡化阶段。隐藏等待比
    // 贴边短时至少排在贴边后 1 秒，不跳过露半；贴边关时按设置秒。
    NSTimeInterval edgeDelay = [LCNPSettings floatingBallEdgeSnapEnabled]
        ? [LCNPSettings floatingBallEdgeSnapDelay]
        : 0;
    NSTimeInterval hideDelay = [LCNPSettings floatingBallIdleHideDelay];
    if (edgeDelay > 0) hideDelay = MAX(hideDelay, edgeDelay + 1.0);
    self.idleStageTimers = [NSMutableArray array];
    __weak typeof(self) weakSelf = self;
    void (^addStageTimer)(NSTimeInterval, LCNPFloatingBallIdleStage) =
        ^(NSTimeInterval delay, LCNPFloatingBallIdleStage stage) {
        if (delay <= 0) return;
        NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO
            block:^(NSTimer *firedTimer) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil || !strongSelf.enabledCached ||
                strongSelf.window.hidden || strongSelf.dockExpanded) return;
            // 触发时再核开关：排队期间关了闲置/贴边，旧计时器不许再推进。
            if (![LCNPSettings floatingBallIdleHideEnabled] ||
                (stage == LCNPFloatingBallIdleStageEdgePeek &&
                 ![LCNPSettings floatingBallEdgeSnapEnabled])) {
                return;
            }
            if (strongSelf.activeTouch != nil || strongSelf.panning) {
                [strongSelf scheduleIdleHide];
                return;
            }
            if (stage == LCNPFloatingBallIdleStageHidden) {
                [strongSelf hideForIdle];
                return;
            }
            if (stage > strongSelf.idleStage) {
                strongSelf.idleStage = stage;
                [strongSelf applyBallAlphaAnimated:YES];
                [strongSelf layoutBallAnimated:YES];
            }
        }];
        [[NSRunLoop mainRunLoop] addTimer:timer
                                  forMode:NSRunLoopCommonModes];
        [weakSelf.idleStageTimers addObject:timer];
        if (stage == LCNPFloatingBallIdleStageHidden) {
            weakSelf.idleTimer = timer;
        }
    };
    addStageTimer(edgeDelay, LCNPFloatingBallIdleStageEdgePeek);
    addStageTimer(hideDelay, LCNPFloatingBallIdleStageHidden);
}

- (void)hideForIdle {
    if ([self beadMode]) return; // 微珠常显，不做闲置隐藏
    if (![LCNPSettings floatingBallIdleHideEnabled]) return;
    self.idleHidden = YES;
    self.idleStage = LCNPFloatingBallIdleStageHidden;
    [self cancelIdleTimers];
    [self.pendingSingleTapTimer invalidate];
    self.pendingSingleTapTimer = nil;
    UIView *dock = self.dockView;
    self.dockExpanded = NO;
    self.dockView = nil;
    self.window.dockView = nil;
    self.dockSignature = nil;
    void (^finish)(void) = ^{
        [dock removeFromSuperview];
        if (self.idleHidden) self.window.hidden = YES;
    };
    if (UIAccessibilityIsReduceMotionEnabled()) {
        self.ball.alpha = 0.0;
        dock.alpha = 0.0;
        finish();
        return;
    }
    [UIView animateWithDuration:0.25 animations:^{
        self.ball.alpha = 0.0;
        dock.alpha = 0.0;
    } completion:^(BOOL finished) {
        finish();
    }];
}

- (void)wakeFromIdleHidden {
    if (!self.enabledCached) return;
    BOOL wasHidden = self.idleHidden;
    self.idleHidden = NO;
    self.idleStage = LCNPFloatingBallIdleStageNormal;
    if (![self ensureWindow]) return;
    self.window.hidden = NO;
    self.ball.hidden = [self edgeGestureMode];
    [self applyBallAppearance];
    [self layoutBallAnimated:NO];
    if (wasHidden) self.ball.alpha = 0.0;
    [self applyBallAlphaAnimated:YES];
    [self startRedDotBlinkIfNeeded];
    if (!self.dockExpanded) [self scheduleIdleHide];
}

#pragma mark 按钮本体（原液态玻璃白环红点）

- (BOOL)beadMode {
    // 唤出方式 0 = 折叠微珠（贴边细珠）。默认值即此，开箱就有珠。
    return [LCNPSettings beadTriggerMode] == 0;
}

- (BOOL)edgeGestureMode {
    // 唤出方式 1 = 只靠边缘手势，不显示珠。
    return [LCNPSettings beadTriggerMode] == 1;
}

- (CGFloat)ballDiameter {
    if ([self beadMode]) {
        // 微珠尺寸走设置（屏短边比例），默认等价原来的 7pt（393pt 宽屏 → 0.0178）。
        CGFloat side = MIN(UIScreen.mainScreen.bounds.size.width,
                           UIScreen.mainScreen.bounds.size.height);
        CGFloat d = side * [LCNPSettings beadSize] * 1.55;
        return MAX(4.0, MIN(64.0, d));
    }
    return [LCNPSettings floatingBallDiameter];
}

// 微珠是 7 x 60 的贴边细条（LCSwitcher 折叠微珠的尺寸），经典球是正方形。
- (CGSize)ballSize {
    if ([self beadMode]) {
        // 1.4.7.56：beadSize 存的是「点」(设置页 28/34/40/46/54/64)，以前被当比例系数
        // 再乘屏宽 1.55 → 28pt 渲染成 53pt、64 封顶 64，六档看起来几乎一样粗。
        // 现在按点数直接用，老比例值（<1）折回点数保持兼容。
        CGFloat unit = MIN(CGRectGetWidth(self.window.bounds),
                           CGRectGetHeight(self.window.bounds));
        CGFloat raw = [LCNPSettings beadSize];
        CGFloat diameter = (raw < 1.0) ? (unit * raw * 1.55) : raw;
        diameter = LCNPClamp(diameter, 12.0, 80.0);
        NSInteger style = [LCNPSettings beadStyle];
        CGFloat mul = (style == LCNPBeadStyleNeonGlow ||
                       style == LCNPBeadStyleAuroraPill) ? 1.30 : 1.0;
        return CGSizeMake(diameter * mul, diameter * mul);
    }
    CGFloat diameter = [LCNPSettings floatingBallDiameter];
    return CGSizeMake(diameter, diameter);
}

// 贴边留白：微珠只用 2pt（贴住屏幕边缘），经典球用默认留白。
- (CGFloat)ballEdgeMargin {
    // 圆珠整颗都贴边露出（不是半潜进边缘），所以在边距外再退半颗球。
    return [self beadMode] ? 0.0 : LCNPFloatingButtonEdgeMargin;
}

- (LCNPFloatingButtonEdge)effectiveEdge {
    if (![self beadMode]) return self.edge;
    return [LCNPSettings beadPinnedRight] ? LCNPFloatingButtonEdgeRight
                                          : LCNPFloatingButtonEdgeLeft;
}

- (void)buildBall {
    BOOL bead = [self beadMode];
    CGSize size = [self ballSize];
    CGFloat diameter = size.width;
    LCNPBallView *ball;
    if (bead) {
        // 折叠微珠：学 LCSwitcher 的贴边圆珠（大小/位置/珠型都在「微珠设置」里调）。
        LCNPBeadView *beadView = [[LCNPBeadView alloc]
            initWithFrame:CGRectMake(0, 0, size.width, size.height)];
        beadView.beadStyle = [LCNPSettings beadStyle];
        beadView.beadOpacity = [LCNPSettings beadOpacity];
        beadView.pinnedRight = [LCNPSettings beadPinnedRight];
        beadView.beadSwipeEnabled = [LCNPSettings beadSwipeOpen];
        ball = beadView;
        ball.isAccessibilityElement = YES;
        ball.accessibilityTraits = UIAccessibilityTraitButton;
        ball.accessibilityLabel = @"微珠";
        ball.accessibilityHint = @"单击打开应用切换，长按 0.5 秒后拖动可移动";
        ball.layer.shadowColor = [UIColor blackColor].CGColor;
        ball.layer.shadowOpacity = 0.22;
        ball.layer.shadowRadius = 8.0;
        ball.layer.shadowOffset = CGSizeZero;
    } else {
        ball = [[LCNPBallView alloc]
            initWithFrame:CGRectMake(0, 0, diameter, diameter)];
        ball.isAccessibilityElement = YES;
        ball.accessibilityTraits = UIAccessibilityTraitButton;
        ball.accessibilityLabel = @"悬浮球";
        ball.accessibilityHint =
            @"单击展开竖列，双击应用切换卡，长按关闭全部应用，拖动移动";
        ball.layer.shadowColor = [UIColor blackColor].CGColor;
        ball.layer.shadowOpacity =
            ball.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark
                ? 0.30 : 0.18;
        ball.layer.shadowRadius = 10.0;
        ball.layer.shadowOffset = CGSizeMake(0, 3);

        // 原球（照三合一）：玻璃壳 + 内圈白环 + 中心红点。
        UIVisualEffectView *glass = LCNPCreateOriginalBallGlassView(diameter);
        glass.frame = ball.bounds;
        glass.userInteractionEnabled = NO;
        [ball addSubview:glass];
        self.ballGlassView = glass;

        CAShapeLayer *ring = [CAShapeLayer layer];
        ring.fillColor = [UIColor clearColor].CGColor;
        // 白环在球内圈（直径 40%），不是贴外缘；半透明白、细线。
        ring.strokeColor = [UIColor colorWithWhite:1.0 alpha:0.5].CGColor;
        ring.lineWidth = MAX(1.2, diameter * 0.03);
        [ball.layer addSublayer:ring];
        self.ballRingLayer = ring;

        UIView *redDot = [[UIView alloc] initWithFrame:CGRectZero];
        redDot.backgroundColor = [[UIColor colorWithRed:1.0
                                                   green:0.23
                                                    blue:0.19
                                                   alpha:1.0]
            colorWithAlphaComponent:0.95];
        redDot.userInteractionEnabled = NO;
        redDot.layer.shadowColor = [UIColor blackColor].CGColor;
        redDot.layer.shadowOpacity =
            ball.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark
                ? 0.25 : 0.18;
        redDot.layer.shadowRadius = 1.5;
        redDot.layer.shadowOffset = CGSizeMake(0, 0.5);
        [ball addSubview:redDot];
        self.ballRedDotView = redDot;
    }

    __weak typeof(self) weakSelf = self;
    ball.onTouchesBegan = ^(NSSet<UITouch *> *touches, UIEvent *event) {
        [weakSelf ballTouchesBegan:touches];
    };
    ball.onTouchesMoved = ^(NSSet<UITouch *> *touches, UIEvent *event) {
        [weakSelf ballTouchesMoved:touches];
    };
    ball.onTouchesEnded = ^(NSSet<UITouch *> *touches, UIEvent *event) {
        [weakSelf ballTouchesEnded:touches];
    };
    ball.onTouchesCancelled = ^(NSSet<UITouch *> *touches, UIEvent *event) {
        [weakSelf ballTouchesCancelled:touches];
    };
    ball.onAccessibilityActivate = ^{
        [weakSelf performSingleTap];
    };

    [self.rootViewController.view addSubview:ball];
    self.ball = ball;
    self.appliedBallDiameter = 0;
    [self applyBallAppearance];
}

- (void)fireBeadPrimaryAction {
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium]
        impactOccurred];
    [self performDoubleTap];
}

#pragma mark - 边缘手势（照 LCSwitcher：24pt 热区，位移 16pt / 速度 140pt/s 触发）

// LCSwitcher 用「边缘容器 + 普通 pan」而不是 UIScreenEdgePanGestureRecognizer，
// 但热区同样是 24pt、松手阈值同样是 16pt / 140pt/s，这里照抄这套参数。
- (void)installEdgeGesture {
    [self.edgeStripView removeFromSuperview];
    self.edgeStripView = nil;
    if (![self edgeGestureMode]) return;
    UIView *host = self.rootViewController.view;
    if (host == nil) return;
    BOOL leftEdge = [LCNPSettings beadEdge] == 1;
    CGRect frame = host.bounds;
    frame.size.width = 24.0;
    frame.origin.x = leftEdge ? 0.0 : CGRectGetWidth(host.bounds) - 24.0;
    UIView *strip = [[UIView alloc] initWithFrame:frame];
    strip.backgroundColor = [UIColor clearColor];
    strip.autoresizingMask = UIViewAutoresizingFlexibleHeight |
        UIViewAutoresizingFlexibleWidth |
        (leftEdge ? UIViewAutoresizingFlexibleRightMargin
                  : UIViewAutoresizingFlexibleLeftMargin);
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleEdgePan:)];
    [strip addGestureRecognizer:pan];
    [host addSubview:strip];
    self.edgeStripView = strip;
    if ([self.window isKindOfClass:[LCNPFloatingWindow class]]) {
        ((LCNPFloatingWindow *)self.window).edgeStripView = strip;
    }
    [self updateEdgeStripVisibility];
}

- (void)updateEdgeStripVisibility {
    if (self.edgeStripView == nil) return;
    // 插件桌面自己在用这块屏幕时让出边缘，免得吃掉右侧图标/dock 的点击。
    BOOL desktopVisible =
        [[LCNPDesktopManager sharedManager] isDesktopVisible];
    self.edgeStripView.hidden = desktopVisible;
}

- (void)handleEdgePan:(UIPanGestureRecognizer *)pan {
    if (![self edgeGestureMode]) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        self.edgeGestureFired = NO;
        return;
    }
    if (self.edgeGestureFired) return;
    if (pan.state != UIGestureRecognizerStateChanged &&
        pan.state != UIGestureRecognizerStateEnded) {
        return;
    }
    UIView *view = pan.view;
    CGPoint translation = [pan translationInView:view];
    CGPoint velocity = [pan velocityInView:view];
    BOOL leftEdge = [LCNPSettings beadEdge] == 1;
    BOOL triggered = leftEdge
        ? (translation.x >= 16.0 || velocity.x >= 140.0)
        : (translation.x <= -16.0 || velocity.x <= -140.0);
    if (!triggered) return;
    self.edgeGestureFired = YES;
    pan.enabled = NO;
    pan.enabled = YES;
    [self fireBeadPrimaryAction];
}

- (void)applyBallAppearance {
    if (self.ball == nil) return;
    if ([self beadMode] && [self.ball isKindOfClass:[LCNPBeadView class]]) {
        CGSize size = [self ballSize];
        CGPoint center = self.ball.center;
        LCNPBeadView *bead = (LCNPBeadView *)self.ball;
        bead.beadStyle = [LCNPSettings beadStyle];
        bead.beadOpacity = [LCNPSettings beadOpacity];
        bead.pinnedRight = [LCNPSettings beadPinnedRight];
        bead.beadSwipeEnabled = [LCNPSettings beadSwipeOpen];
        if (fabs(size.width - self.appliedBallDiameter) > 0.5) {
            self.ball.bounds = CGRectMake(0, 0, size.width, size.height);
            if (!CGPointEqualToPoint(center, CGPointZero)) {
                self.ball.center = center;
            }
            self.appliedBallDiameter = size.width;
        }
        [bead refreshAppearance];
        self.ball.layer.shadowPath = [UIBezierPath
            bezierPathWithRoundedRect:self.ball.bounds
                         cornerRadius:MIN(size.width, size.height) / 2.0].CGPath;
        if (self.window != nil && self.activeTouch == nil && !self.panning) {
            [self layoutBallAnimated:NO];
        }
        [self applyBallAlphaAnimated:NO];
        [self updateEdgeStripVisibility];
        return;
    }
    CGFloat diameter = [self ballDiameter];
    if (fabs(diameter - self.appliedBallDiameter) > 0.5) {
        CGPoint center = self.ball.center;
        self.ball.bounds = CGRectMake(0, 0, diameter, diameter);
        if (!CGPointEqualToPoint(center, CGPointZero)) {
            self.ball.center = center;
        }
        self.ballGlassView.frame = self.ball.bounds;
        self.ballGlassView.layer.cornerRadius = diameter / 2.0;
        CGFloat ringInset = diameter * 0.30; // 内圈白环直径 = 球的 40%
        self.ballRingLayer.frame = self.ball.bounds;
        self.ballRingLayer.path = [UIBezierPath bezierPathWithOvalInRect:
            CGRectInset(self.ball.bounds, ringInset, ringInset)].CGPath;
        self.ballRingLayer.lineWidth = MAX(1.2, diameter * 0.03);
        CGFloat dotDiameter = diameter * 0.15; // 中心红点 = 球的 15%
        self.ballRedDotView.frame = CGRectMake(
            (diameter - dotDiameter) / 2.0,
            (diameter - dotDiameter) / 2.0, dotDiameter, dotDiameter);
        self.ballRedDotView.layer.cornerRadius = dotDiameter / 2.0;
        self.ball.layer.shadowPath = [UIBezierPath
            bezierPathWithOvalInRect:self.ball.bounds].CGPath;
        self.appliedBallDiameter = diameter;
        if (self.window != nil && self.activeTouch == nil && !self.panning) {
            [self layoutBallAnimated:NO];
        }
        // 竖列图标与球同大：展开中改大小即按新直径重建（签名含直径）。
        [self rebuildDockIfNeeded];
    }
    [self applyBallAlphaAnimated:NO];
    [self startRedDotBlinkIfNeeded];
}

- (void)applyBallAlphaAnimated:(BOOL)animated {
    if (self.ball == nil) return;
    CGFloat alpha = [self beadMode] ? [LCNPSettings beadOpacity]
                                    : [LCNPSettings floatingBallOpacity];
    if (self.idleHidden) alpha = 0.0;
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.30 animations:^{
            self.ball.alpha = alpha;
        }];
    } else {
        self.ball.alpha = alpha;
    }
}

- (void)startRedDotBlinkIfNeeded {
    UIView *dot = self.ballRedDotView;
    if (dot == nil) return;
    BOOL blinkEnabled = [LCNPSettings floatingBallRedDotBlinkEnabled] &&
        !UIAccessibilityIsReduceMotionEnabled();
    // 客体轮询会反复刷新外观：闪烁状态没变且动画还在就不重启动画。
    if (self.appliedRedDotBlink == (blinkEnabled ? 1 : 0) &&
        (!blinkEnabled ||
         [dot.layer animationForKey:@"LCNPBallRedDotBlink"] != nil)) {
        return;
    }
    self.appliedRedDotBlink = blinkEnabled ? 1 : 0;
    [dot.layer removeAnimationForKey:@"LCNPBallRedDotBlink"];
    dot.alpha = 1.0;
    if (!blinkEnabled) return;
    CABasicAnimation *blink =
        [CABasicAnimation animationWithKeyPath:@"opacity"];
    blink.fromValue = @1.0;
    blink.toValue = @0.18;
    blink.duration = 0.75;
    blink.autoreverses = YES;
    blink.repeatCount = HUGE_VALF;
    blink.timingFunction = [CAMediaTimingFunction
        functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [dot.layer addAnimation:blink forKey:@"LCNPBallRedDotBlink"];
}

- (CGPoint)restCenterForEdge:(LCNPFloatingButtonEdge)edge
                       ratio:(CGFloat)ratio {
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGSize size = [self ballSize];
    CGFloat halfW = size.width / 2.0;
    CGFloat halfH = size.height / 2.0;
    CGFloat margin = [self ballEdgeMargin];
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat minX = safe.left + margin + halfW;
    CGFloat maxX = MAX(minX, width - safe.right - margin - halfW);
    CGFloat minY = safe.top + margin + halfH;
    CGFloat maxY = MAX(minY, height - safe.bottom - margin - halfH);
    if ([self beadMode]) {
        CGFloat beadRatio = [LCNPSettings beadCenterY];
        CGFloat cy = LCNPClamp(height * beadRatio, minY, maxY);
        return (edge == LCNPFloatingButtonEdgeLeft)
            ? CGPointMake(minX, cy) : CGPointMake(maxX, cy);
    }
    switch (edge) {
        case LCNPFloatingButtonEdgeLeft:
            return CGPointMake(minX, LCNPClamp(height * ratio, minY, maxY));
        case LCNPFloatingButtonEdgeTop:
            return CGPointMake(LCNPClamp(width * ratio, minX, maxX), minY);
        case LCNPFloatingButtonEdgeBottom:
            return CGPointMake(LCNPClamp(width * ratio, minX, maxX), maxY);
        case LCNPFloatingButtonEdgeRight:
        default:
            return CGPointMake(maxX, LCNPClamp(height * ratio, minY, maxY));
    }
}

- (CGRect)ballRestFrame {
    CGPoint center = [self restCenterForEdge:[self effectiveEdge] ratio:self.edgeRatio];
    CGSize size = [self ballSize];
    if (self.idleStage == LCNPFloatingBallIdleStageEdgePeek &&
        [LCNPSettings floatingBallIdleHideEnabled] &&
        [LCNPSettings floatingBallEdgeSnapEnabled] &&
        !self.dockExpanded && self.activeTouch == nil && !self.panning) {
        // 贴边露半：球心移到所在边上，只露半颗；摸屏/点球恢复。
        CGRect bounds = self.window.bounds;
        switch (self.edge) {
            case LCNPFloatingButtonEdgeLeft: center.x = 0; break;
            case LCNPFloatingButtonEdgeTop: center.y = 0; break;
            case LCNPFloatingButtonEdgeBottom:
                center.y = CGRectGetHeight(bounds); break;
            case LCNPFloatingButtonEdgeRight:
            default: center.x = CGRectGetWidth(bounds); break;
        }
    }
    return CGRectMake(center.x - size.width / 2.0,
                      center.y - size.height / 2.0,
                      size.width, size.height);
}

- (void)layoutBallAnimated:(BOOL)animated {
    if (self.ball == nil || self.window == nil || self.panning) return;
    CGRect frame = [self ballRestFrame];
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.42 delay:0
             usingSpringWithDamping:0.82 initialSpringVelocity:0.25
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            self.ball.frame = frame;
            self.ball.transform = CGAffineTransformIdentity;
        } completion:nil];
    } else {
        self.ball.frame = frame;
        if (self.activeTouch == nil) {
            self.ball.transform = CGAffineTransformIdentity;
        }
    }
}

- (void)saveBallPosition {
    NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
    [defaults setObject:@(self.edge) forKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingButton.edge"]];
    [defaults setObject:@(self.edgeRatio) forKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingButton.ratio"]];
    // 旧球位置键一并清掉，不留旧功能残留。
    [defaults removeObjectForKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.onLeft"]];
    [defaults removeObjectForKey:
        [LCNPDefaultsPrefix stringByAppendingString:@"floatingBall.centerY"]];
    [defaults synchronize];
}

#pragma mark 手势状态机（单击/双击/长按/拖动）

static const CGFloat LCNPBallDragThreshold = 10.0;
static const NSTimeInterval LCNPBallMaximumTapDuration = 0.55;
static const NSTimeInterval LCNPBallDoubleTapWindow = 0.32;

- (void)setBallPressed:(BOOL)pressed {
    CGAffineTransform transform = pressed
        ? CGAffineTransformMakeScale(0.9, 0.9)
        : CGAffineTransformIdentity;
    if (UIAccessibilityIsReduceMotionEnabled()) {
        self.ball.transform = transform;
        return;
    }
    [UIView animateWithDuration:0.14 delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.ball.transform = transform;
    } completion:nil];
}

- (void)ballTouchesBegan:(NSSet<UITouch *> *)touches {
    if (self.activeTouch != nil || touches.count == 0) return;
    UITouch *touch = touches.anyObject;
    self.activeTouch = touch;
    self.touchStartPoint = [touch locationInView:self.rootViewController.view];
    self.touchStartTime = [NSDate timeIntervalSinceReferenceDate];
    self.touchMovedBeyondThreshold = NO;
    self.longPressTriggered = NO;
    self.beadDragArmed = NO;
    self.panVelocity = CGPointZero;
    self.lastMovePoint = self.touchStartPoint;
    self.lastMoveTime = self.touchStartTime;
    [self cancelIdleTimers];
    if (self.idleStage != LCNPFloatingBallIdleStageNormal) {
        self.idleStage = LCNPFloatingBallIdleStageNormal;
        [self layoutBallAnimated:YES];
        [self applyBallAlphaAnimated:YES];
    }
    [self setBallPressed:YES];

    [self.longPressTimer invalidate];
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer
        timerWithTimeInterval:LCNPFloatingButtonLongPressDelay
                      repeats:NO
                        block:^(NSTimer *firedTimer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.activeTouch == nil ||
            strongSelf.panning ||
            strongSelf.touchMovedBeyondThreshold) return;
        [strongSelf performLongPress];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.longPressTimer = timer;
}

- (void)ballTouchesMoved:(NSSet<UITouch *> *)touches {
    UITouch *touch = self.activeTouch;
    if (touch == nil || ![touches containsObject:touch]) return;
    if (self.longPressTriggered) return;
    if ([self beadMode] && !self.beadDragArmed) return;
    CGPoint point = [touch locationInView:self.rootViewController.view];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval delta = now - self.lastMoveTime;
    if (delta > 0.001) {
        CGPoint instant = CGPointMake(
            (point.x - self.lastMovePoint.x) / delta,
            (point.y - self.lastMovePoint.y) / delta);
        // 指数平滑，松手投影不被最后一帧抖动带偏。
        self.panVelocity = CGPointMake(
            self.panVelocity.x * 0.65 + instant.x * 0.35,
            self.panVelocity.y * 0.65 + instant.y * 0.35);
    }
    self.lastMovePoint = point;
    self.lastMoveTime = now;
    if (!self.panning) {
        CGFloat distance = hypot(point.x - self.touchStartPoint.x,
                                 point.y - self.touchStartPoint.y);
        if (distance <= LCNPBallDragThreshold) return;
        self.touchMovedBeyondThreshold = YES;
        [self beginPanAtPoint:self.touchStartPoint];
    }
    [self movePanToPoint:point];
}

- (void)ballTouchesEnded:(NSSet<UITouch *> *)touches {
    UITouch *touch = self.activeTouch;
    if (touch == nil || ![touches containsObject:touch]) return;
    CGPoint point = [touch locationInView:self.rootViewController.view];
    self.activeTouch = nil;
    [self.longPressTimer invalidate];
    self.longPressTimer = nil;
    if (self.longPressTriggered) {
        self.longPressTriggered = NO;
        [self setBallPressed:NO];
        [self scheduleIdleHide];
        return;
    }
    if (self.panning) {
        [self movePanToPoint:point];
        [self endPanCancelled:NO];
        return;
    }
    [self setBallPressed:NO];
    CGFloat distance = hypot(point.x - self.touchStartPoint.x,
                             point.y - self.touchStartPoint.y);
    NSTimeInterval duration =
        [NSDate timeIntervalSinceReferenceDate] - self.touchStartTime;
    if (self.touchMovedBeyondThreshold ||
        distance > LCNPBallDragThreshold ||
        duration > LCNPBallMaximumTapDuration) {
        [self scheduleIdleHide];
        return;
    }
    [self handleTap];
}

- (void)ballTouchesCancelled:(NSSet<UITouch *> *)touches {
    if (self.activeTouch == nil ||
        ![touches containsObject:self.activeTouch]) return;
    self.activeTouch = nil;
    [self.longPressTimer invalidate];
    self.longPressTimer = nil;
    self.longPressTriggered = NO;
    if (self.panning) {
        self.panVelocity = CGPointZero;
        [self endPanCancelled:YES];
    } else {
        [self setBallPressed:NO];
        [self scheduleIdleHide];
    }
}

- (void)ballActionFeedback {
    [[[UIImpactFeedbackGenerator alloc]
        initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
}

- (void)performSingleTap {
    if ([self beadMode]) {
        [self fireBeadPrimaryAction];
        return;
    }
    [self ballActionFeedback];
    if (self.dockExpanded) {
        [self collapseDockAnimated:YES];
    } else {
        [self expandDock];
    }
    [self scheduleIdleHide];
}

- (void)handleTap {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // 双击后的第三下（三击）忽略，不误触单击或再次双击。
    if (now - self.lastDoubleTapTime < LCNPBallDoubleTapWindow) {
        [self scheduleIdleHide];
        return;
    }
    if (self.pendingSingleTapTimer != nil) {
        [self.pendingSingleTapTimer invalidate];
        self.pendingSingleTapTimer = nil;
        self.lastDoubleTapTime = now;
        [self performDoubleTap];
        return;
    }
    __weak typeof(self) weakSelf = self;
    NSTimer *timer = [NSTimer
        timerWithTimeInterval:LCNPBallDoubleTapWindow
                      repeats:NO
                        block:^(NSTimer *firedTimer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        strongSelf.pendingSingleTapTimer = nil;
        [strongSelf performSingleTap];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.pendingSingleTapTimer = timer;
}

- (void)performDoubleTap {
    [self ballActionFeedback];
    // 双击只开切换卡，不展开竖列；竖列已展开时一并收起。
    [self collapseDockAnimated:YES];
    if (self.classicMode ||
        ![[LCNPGuestManager sharedManager] presentAppSwitcher]) {
        // 没有运行应用时不展开竖列，也不回桌面抢用户当前画面。
    }
    [self scheduleIdleHide];
}

- (void)performLongPress {
    if ([self beadMode]) {
        // 照 LCSwitcher：长按 0.5 秒解锁拖动，松手吸附到左右边缘。
        self.beadDragArmed = YES;
        self.touchMovedBeyondThreshold = YES;
        [[[UIImpactFeedbackGenerator alloc]
            initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        return;
    }
    self.longPressTriggered = YES;
    [self.pendingSingleTapTimer invalidate];
    self.pendingSingleTapTimer = nil;
    [self collapseDockAnimated:YES];
    [[[UIImpactFeedbackGenerator alloc]
        initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    if (self.classicMode) {
        // 经典客体进程只能回宿主首页，关全部由宿主侧长按完成。
        [self returnToDesktop];
        return;
    }
    if (![[LCNPGuestManager sharedManager] closeAllGuestsAndReturnDesktop]) {
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
    }
}

/// 珠子上向内划达标：停掉拖动，落边，并直接拉开切换器（LCSwitcher edgeSwipe 观感）。
- (void)endTrackingWithFiredSwipe {
    self.panning = NO;
    self.highlighted = NO;
    [self layoutBallAnimated:YES];
    [self collapseDockAnimated:NO];
    self.interactionCount++;
    [self scheduleIdleHide];
    [[NSNotificationCenter defaultCenter] postNotificationName:LCNPGuestSwitcherSwipeNotification
                                                        object:nil];
    // 本进程立即处理（跨进程场景由手势管理器登记的同名 Darwin 通知兜住）。
    if ([LCNPMultitaskGesture respondsToSelector:@selector(lcnpHandleSwitcherSwipeRequest)]) {
        [LCNPMultitaskGesture lcnpHandleSwitcherSwipeRequest];
    }
}

- (void)beginPanAtPoint:(CGPoint)point {
    [self collapseDockAnimated:YES];
    [self.pendingSingleTapTimer invalidate];
    self.pendingSingleTapTimer = nil;
    [self.longPressTimer invalidate];
    self.longPressTimer = nil;
    self.panning = YES;
    self.panStartPoint = point;
    self.panOriginalCenter = self.ball.center;
    [self cancelIdleTimers];
}

- (void)movePanToPoint:(CGPoint)point {
    if (!self.panning) return;
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGSize size = [self ballSize];
    CGFloat halfW = size.width / 2.0;
    CGFloat halfH = size.height / 2.0;
    CGFloat minX = safe.left + halfW + 2.0;
    CGFloat maxX = MAX(minX,
        CGRectGetWidth(bounds) - safe.right - halfW - 2.0);
    CGFloat minY = safe.top + halfH + 2.0;
    CGFloat maxY = MAX(minY,
        CGRectGetHeight(bounds) - safe.bottom - halfH - 2.0);
    self.ball.center = CGPointMake(
        LCNPClamp(self.panOriginalCenter.x + point.x - self.panStartPoint.x,
                  minX, maxX),
        LCNPClamp(self.panOriginalCenter.y + point.y - self.panStartPoint.y,
                  minY, maxY));
}

- (void)endPanCancelled:(BOOL)cancelled {
    BOOL wasPanning = self.panning;
    self.panning = NO;
    if (!wasPanning) return;
    if (!cancelled) {
        // 速度投影：落点加速度外推后，吸到离投影点最近的一边，
        // 沿边位置同样取投影坐标（甩向哪边就贴哪边）。
        CGPoint center = self.ball.center;
        CGPoint projected = CGPointMake(
            center.x + self.panVelocity.x * 0.22,
            center.y + self.panVelocity.y * 0.22);
        CGRect bounds = self.window.bounds;
        CGFloat width = CGRectGetWidth(bounds);
        CGFloat height = CGRectGetHeight(bounds);
        CGFloat distances[4] = {
            projected.x,
            width - projected.x,
            projected.y,
            height - projected.y,
        };
        LCNPFloatingButtonEdge nearest = LCNPFloatingButtonEdgeRight;
        CGFloat nearestDistance = CGFLOAT_MAX;
        for (NSInteger index = 0; index < 4; index++) {
            if (distances[index] < nearestDistance) {
                nearestDistance = distances[index];
                nearest = (LCNPFloatingButtonEdge)index;
            }
        }
        self.edge = nearest;
        if (nearest == LCNPFloatingButtonEdgeLeft ||
            nearest == LCNPFloatingButtonEdgeRight) {
            self.edgeRatio = height > 0
                ? LCNPClamp(projected.y / height, 0.08, 0.92) : 0.62;
        } else {
            self.edgeRatio = width > 0
                ? LCNPClamp(projected.x / width, 0.08, 0.92) : 0.5;
        }
        [self saveBallPosition];
    }
    [self layoutBallAnimated:YES];
    [self scheduleIdleHide];
}

#pragma mark 竖列

// 竖列：圆图标大小跟随悬浮球设置（球多大图标多大），中心与悬浮球中心
// 同轴，默认排在球上方（上方连首页都放不下才排下方），不与球重叠；
// 球展开时保持原大小不放大。点当前软件留在该软件、点其他切换、
// 首页回插件桌面，首页下方同尺寸齿轮设置进插件设置页，点后立即收起。
// 应用图标右上角红叉、长按应用图标
// 真关闭该应用（长按只挂竖列应用图标，别处长按不变），关完竖列刷新。
static const CGFloat LCNPdockItemSpacing = 10.0;

- (CGFloat)dockItemDiameter {
    return [self ballDiameter];
}

- (BOOL)dockOnLeft {
    return self.ball != nil &&
        self.ball.center.x < CGRectGetWidth(self.window.bounds) / 2.0;
}

- (NSArray<LCNPAppModel *> *)currentDockApps {
    if (self.classicMode) return @[];
    NSArray<LCNPAppModel *> *apps =
        [[LCNPGuestManager sharedManager] floatingDockRunningApps];
    // 可显示数默认按球上方空间算，竖列不因下方更长就改排下方；
    // 上方连首页+设置都放不下时才按下方算。竖列绝不压到球上。
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat top = MAX(safe.top + 8.0, 24.0);
    CGFloat bottom = CGRectGetHeight(bounds) - MAX(safe.bottom + 8.0, 24.0);
    CGRect ballFrame = self.ball != nil ? self.ball.frame
                                        : [self ballRestFrame];
    CGFloat below = bottom - (CGRectGetMaxY(ballFrame) + 10.0);
    CGFloat above = (CGRectGetMinY(ballFrame) - 10.0) - top;
    CGFloat itemDiameter = [self dockItemDiameter];
    CGFloat directionSpace = above >= itemDiameter * 2.0 +
            LCNPdockItemSpacing + 12.0 ? above : below;
    CGFloat available = MAX(0.0, directionSpace - 12.0);
    NSInteger maxItems = (NSInteger)floor(
        (available + LCNPdockItemSpacing) /
        (itemDiameter + LCNPdockItemSpacing));
    NSInteger maxApps = MAX(0, maxItems - 2); // 首页 + 设置
    if ((NSInteger)apps.count > maxApps) {
        apps = [apps subarrayWithRange:NSMakeRange(0, (NSUInteger)maxApps)];
    }
    return apps;
}

- (NSString *)signatureForDockApps:(NSArray<LCNPAppModel *> *)apps {
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    for (LCNPAppModel *app in apps) {
        [keys addObject:app.folderName ?: app.bundleId ?: @""];
    }
    // 直径入签名：球大小改了，展开中的竖列也要按新大小重建。
    [keys addObject:[NSString stringWithFormat:@"d%.0f",
                     [self dockItemDiameter]]];
    return [keys componentsJoinedByString:@"|"];
}

- (UIButton *)dockCircleButtonWithSymbol:(NSString *)symbol
                                   label:(NSString *)label
                                  action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.accessibilityLabel = label;
    button.layer.shadowColor = [UIColor blackColor].CGColor;
    button.layer.shadowOpacity = 0.16;
    button.layer.shadowRadius = 10.0;
    button.layer.shadowOffset = CGSizeMake(0, 4);
    CGFloat itemDiameter = [self dockItemDiameter];
    UIVisualEffectView *glass =
        LCNPCreateLiquidGlassView(itemDiameter / 2.0);
    glass.frame = CGRectMake(0, 0, itemDiameter, itemDiameter);
    glass.userInteractionEnabled = NO;
    // 清透液态玻璃：不加深灰/黑 tint，背景色彩透出来。
    [button addSubview:glass];
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration
        configurationWithPointSize:itemDiameter * 18.0 / 44.0
                           weight:UIImageSymbolWeightSemibold];
    UIImageView *symbolView = [[UIImageView alloc] initWithImage:
        [UIImage systemImageNamed:symbol withConfiguration:config]];
    symbolView.tintColor = [UIColor labelColor];
    symbolView.contentMode = UIViewContentModeCenter;
    symbolView.frame = glass.bounds;
    symbolView.userInteractionEnabled = NO;
    [button addSubview:symbolView];
    [button addTarget:self action:action
     forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)rebuildDock {
    [self.dockView removeFromSuperview];
    self.dockView = nil;
    self.window.dockView = nil;
    if (self.window == nil || self.rootViewController == nil) return;
    NSArray<LCNPAppModel *> *apps = [self currentDockApps];
    self.dockApps = apps;
    self.dockSignature = [self signatureForDockApps:apps];
    NSUInteger itemCount = apps.count + 2; // 应用 + 首页 + 设置
    CGFloat itemDiameter = [self dockItemDiameter];
    // 四周留 6pt 给右上角红叉跨角显示、不被竖列边界裁掉。
    CGFloat dockPadding = 6.0;
    CGFloat totalHeight = itemCount * itemDiameter +
        (itemCount - 1) * LCNPdockItemSpacing + dockPadding * 2.0;
    CGRect bounds = self.window.bounds;
    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat top = MAX(safe.top + 8.0, 24.0);
    CGFloat bottom = CGRectGetHeight(bounds) - MAX(safe.bottom + 8.0, 24.0);
    CGRect ballFrame = self.ball != nil ? self.ball.frame
                                        : [self ballRestFrame];
    // 竖列图标与悬浮球同轴：按球心定位，不再固定贴边，
    // 图标与球同大（36–72），球大小或吸附边变化时中心都对齐。
    CGFloat ballCenterX = self.ball != nil ? self.ball.center.x
                                           : CGRectGetMidX(ballFrame);
    CGFloat x = ballCenterX - itemDiameter / 2.0 - dockPadding;
    // 默认排球上方；上方连首页+设置都放不下才排下方。应用数已按上方
    // 空间截断，正常不会走到 clamp 与球重叠。
    CGFloat yBelow = CGRectGetMaxY(ballFrame) + 10.0;
    CGFloat yAbove = CGRectGetMinY(ballFrame) - 10.0 - totalHeight;
    CGFloat y;
    if (yAbove >= top) {
        y = yAbove;
    } else if (yBelow + totalHeight <= bottom) {
        y = yBelow;
    } else {
        y = LCNPClamp(yAbove, top, MAX(top, bottom - totalHeight));
    }
    UIView *dock = [[UIView alloc] initWithFrame:CGRectMake(
        x, y, itemDiameter + dockPadding * 2.0, totalHeight)];
    dock.backgroundColor = [UIColor clearColor];
    CGFloat itemY = dockPadding;
    for (NSUInteger index = 0; index < itemCount; index++) {
        UIButton *button = nil;
        if (index < apps.count) {
            LCNPAppModel *app = apps[index];
            button = [UIButton buttonWithType:UIButtonTypeCustom];
            button.tag = (NSInteger)index;
            button.accessibilityLabel = app.effectiveDisplayName ?: @"应用";
            button.layer.shadowColor = [UIColor blackColor].CGColor;
            button.layer.shadowOpacity = 0.16;
            button.layer.shadowRadius = 10.0;
            button.layer.shadowOffset = CGSizeMake(0, 4);
            UIVisualEffectView *glass =
                LCNPCreateLiquidGlassView(itemDiameter / 2.0);
            glass.frame = CGRectMake(0, 0, itemDiameter, itemDiameter);
            glass.userInteractionEnabled = NO;
            [button addSubview:glass];
            UIImage *icon = [app cachedIconImage] ?: [app iconImage]
                ?: [app placeholderIconImage];
            UIImageView *iconView =
                [[UIImageView alloc] initWithImage:icon];
            iconView.frame = CGRectMake(0, 0, itemDiameter,
                                        itemDiameter);
            iconView.contentMode = UIViewContentModeScaleAspectFill;
            iconView.layer.cornerRadius = itemDiameter / 2.0;
            iconView.layer.cornerCurve = kCACornerCurveContinuous;
            iconView.layer.borderWidth = 1.0;
            iconView.layer.borderColor =
                [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
            iconView.clipsToBounds = YES;
            iconView.userInteractionEnabled = NO;
            [button addSubview:iconView];
            [button addTarget:self action:@selector(handleDockAppTap:)
             forControlEvents:UIControlEventTouchUpInside];
            // 长按关闭只挂竖列列表里的应用图标，别处长按不变。
            UILongPressGestureRecognizer *longPress =
                [[UILongPressGestureRecognizer alloc]
                    initWithTarget:self
                            action:@selector(handleDockAppLongPress:)];
            longPress.minimumPressDuration = 0.45;
            longPress.allowableMovement = 20.0;
            // 认出长按就取消按钮点按，松手不误进应用。
            longPress.cancelsTouchesInView = YES;
            [button addGestureRecognizer:longPress];
        } else if (index == apps.count) {
            button = [self dockCircleButtonWithSymbol:@"house.fill"
                                                label:@"回桌面"
                                               action:@selector(handleDockHomeTap)];
        } else {
            // 设置在首页正下方：同圆按钮、同尺寸、同玻璃样式，齿轮图标。
            button = [self dockCircleButtonWithSymbol:@"gearshape.fill"
                                                label:@"设置"
                                               action:@selector(handleDockSettingsTap)];
        }
        button.frame = CGRectMake(dockPadding, itemY, itemDiameter,
                                  itemDiameter);
        [dock addSubview:button];
        if (index < apps.count) {
            // 右上角红色 x：跨在图标角上，点它真关闭该应用。
            UIButton *closeButton =
                [LCNPCloseButton buttonWithType:UIButtonTypeCustom];
            closeButton.tag = 1000 + (NSInteger)index;
            closeButton.accessibilityLabel = [NSString stringWithFormat:
                @"关闭%@", apps[index].effectiveDisplayName ?: @"应用"];
            closeButton.backgroundColor = [UIColor systemRedColor];
            closeButton.layer.cornerRadius = 9.0;
            closeButton.layer.cornerCurve = kCACornerCurveContinuous;
            closeButton.layer.borderWidth = 1.5;
            closeButton.layer.borderColor = [UIColor whiteColor].CGColor;
            closeButton.layer.shadowColor = [UIColor blackColor].CGColor;
            closeButton.layer.shadowOpacity = 0.25;
            closeButton.layer.shadowRadius = 3.0;
            closeButton.layer.shadowOffset = CGSizeMake(0, 1);
            UIImageSymbolConfiguration *closeConfig =
                [UIImageSymbolConfiguration
                    configurationWithPointSize:8.0
                                        weight:UIImageSymbolWeightBold];
            [closeButton setImage:
                [UIImage systemImageNamed:@"xmark"
                        withConfiguration:closeConfig]
                         forState:UIControlStateNormal];
            closeButton.tintColor = [UIColor whiteColor];
            closeButton.frame = CGRectMake(
                dockPadding + itemDiameter - 13.0, itemY - 5.0, 18.0, 18.0);
            [closeButton addTarget:self
                            action:@selector(handleDockCloseTap:)
                  forControlEvents:UIControlEventTouchUpInside];
            [dock addSubview:closeButton];
        }
        if (index + 1 < itemCount) {
            UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(
                dockPadding + itemDiameter / 2.0 - 2.0,
                itemY + itemDiameter +
                    LCNPdockItemSpacing / 2.0 - 2.0, 4.0, 4.0)];
            dot.backgroundColor =
                [UIColor colorWithWhite:1.0 alpha:0.75];
            dot.layer.cornerRadius = 2.0;
            dot.userInteractionEnabled = NO;
            [dock addSubview:dot];
        }
        itemY += itemDiameter + LCNPdockItemSpacing;
    }
    [self.rootViewController.view addSubview:dock];
    self.dockView = dock;
    self.window.dockView = dock;
    // 竖列在按钮之下，按钮始终可见可按收起。
    [self.rootViewController.view bringSubviewToFront:self.ball];
}

- (void)rebuildDockIfNeeded {
    if (!self.dockExpanded) return;
    NSArray<LCNPAppModel *> *apps = [self currentDockApps];
    if (![[self signatureForDockApps:apps]
            isEqualToString:self.dockSignature ?: @""]) {
        [self rebuildDock];
    }
}

- (void)expandDock {
    if (![self ensureWindow]) return;
    self.dockExpanded = YES;
    [self cancelIdleTimers];
    if (self.idleStage != LCNPFloatingBallIdleStageNormal) {
        self.idleStage = LCNPFloatingBallIdleStageNormal;
        [self layoutBallAnimated:NO];
        [self applyBallAlphaAnimated:NO];
    }
    [self rebuildDock];
    if (self.dockView == nil) return;
    if (UIAccessibilityIsReduceMotionEnabled()) return;
    CGFloat shift = [self dockOnLeft] ? -10.0 : 10.0;
    NSUInteger order = 0;
    for (UIView *subview in self.dockView.subviews) {
        if (![subview isKindOfClass:[UIButton class]] ||
            subview.tag >= 1000) continue;
        subview.alpha = 0.0;
        subview.transform = CGAffineTransformConcat(
            CGAffineTransformMakeScale(0.7, 0.7),
            CGAffineTransformMakeTranslation(shift, 0));
        [UIView animateWithDuration:0.34
                              delay:order * 0.045
             usingSpringWithDamping:0.72
              initialSpringVelocity:0.4
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            subview.alpha = 1.0;
            subview.transform = CGAffineTransformIdentity;
        } completion:nil];
        order++;
    }
}

- (void)collapseDockAnimated:(BOOL)animated {
    if (!self.dockExpanded && self.dockView == nil) return;
    self.dockExpanded = NO;
    if (self.enabledCached && !self.idleHidden &&
        self.activeTouch == nil && !self.panning) {
        [self scheduleIdleHide];
    }
    UIView *dock = self.dockView;
    self.dockView = nil;
    self.window.dockView = nil;
    self.dockSignature = nil;
    if (dock == nil) return;
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:0.20 animations:^{
            dock.alpha = 0.0;
            dock.transform = CGAffineTransformMakeScale(0.92, 0.92);
        } completion:^(BOOL finished) {
            [dock removeFromSuperview];
        }];
    } else {
        [dock removeFromSuperview];
    }
}

- (void)handleDockAppTap:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.dockApps.count) {
        return;
    }
    LCNPAppModel *app = self.dockApps[sender.tag];
    [self ballActionFeedback];
    // 立即移除，不留淡出残影盖在应用/桌面上。
    [self collapseDockAnimated:NO];
    [[LCNPGuestManager sharedManager] activateFloatingDockApp:app];
    [self scheduleIdleHide];
}

/// 红叉/长按竖列应用图标：真关闭该应用（closeWindow），
/// 关完竖列原地刷新去掉它；其他应用与首页不受影响。
- (void)closeDockAppAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.dockApps.count) return;
    LCNPAppModel *app = self.dockApps[index];
    [self ballActionFeedback];
    __weak typeof(self) weakSelf = self;
    BOOL closed = [[LCNPGuestManager sharedManager]
        closeFloatingDockApp:app
                  completion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf != nil && strongSelf.dockExpanded) {
            [strongSelf rebuildDock];
        }
    }];
    if (!closed && self.dockExpanded) {
        // 没找到客体（列表已过期）：刷新竖列，不假装已关闭。
        [self rebuildDock];
    }
}

- (void)handleDockCloseTap:(UIButton *)sender {
    [self closeDockAppAtIndex:sender.tag - 1000];
}

- (void)handleDockAppLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [self closeDockAppAtIndex:gesture.view.tag];
}

- (void)handleDockHomeTap {
    [self ballActionFeedback];
    [self collapseDockAnimated:NO];
    [self returnToDesktop];
    [self scheduleIdleHide];
}

- (void)handleDockSettingsTap {
    [self ballActionFeedback];
    [self collapseDockAnimated:NO];
    [self openPluginSettings];
    [self scheduleIdleHide];
}

#pragma mark 核心动作

- (void)returnToDesktop {
    [[LCNPGuestManager sharedManager] dismissAppSwitcher];
    if (self.classicMode) {
        [[LCNPGuestManager sharedManager] classicReturnHomeFromFloatingBall];
        return;
    }
    BOOL returned =
        [[LCNPGuestManager sharedManager] returnVisibleGuestToDesktop];
    if (!returned) {
        [[LCNPDesktopManager sharedManager] showDesktopFromFloatingBall];
    }
}

/// 竖列设置：进插件设置页。先记 pendingTab=3，客体收起/经典回宿主
/// 完成时桌面消费它切到设置页；无客体时直接露设置页。
- (void)openPluginSettings {
    [[LCNPGuestManager sharedManager] dismissAppSwitcher];
    @try {
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setInteger:3 forKey:[LCNPDefaultsPrefix
            stringByAppendingString:@"pendingTab"]];
        [defaults synchronize];
    } @catch (NSException *exception) {
    }
    if (self.classicMode) {
        [[LCNPGuestManager sharedManager] classicReturnHomeFromFloatingBall];
        return;
    }
    BOOL returned =
        [[LCNPGuestManager sharedManager] returnVisibleGuestToDesktop];
    if (!returned) {
        [[LCNPDesktopManager sharedManager] showSettingsFromFloatingBall];
    }
    // 有客体时 returnVisibleGuest... 完成会 showDesktopFromFloatingBall
    // 并消费 pendingTab 切设置页，不在此抢先露桌面盖住收起动画。
}

@end

#pragma mark - 摸屏任意处唤回（事件旁听）

@implementation UIApplication (LCNPFloatingButtonTouch)

- (void)lcnp_floatingButtonSendEvent:(UIEvent *)event {
    @try {
        if (event.type == UIEventTypeTouches) {
            for (UITouch *touch in event.allTouches) {
                if (touch.phase == UITouchPhaseBegan) {
                    if (LCNPFloatingBallIsLiveProcessListener) {
                        // 多任务客体进程：节流发跨进程通知给宿主唤回，
                        // 本进程不建球、不读设置、不改事件。
                        static NSTimeInterval lastPostTime = 0;
                        NSTimeInterval now =
                            [NSDate timeIntervalSinceReferenceDate];
                        if (now - lastPostTime >= 0.25) {
                            lastPostTime = now;
                            CFNotificationCenterPostNotification(
                                CFNotificationCenterGetDarwinNotifyCenter(),
                                (__bridge CFStringRef)
                                    LCNPFloatingBallGuestTouchNotification,
                                NULL, NULL, YES);
                        }
                    } else {
                        [[LCNPFloatingBallManager sharedManager]
                            noteScreenTouchBegan];
                    }
                    break;
                }
            }
        }
    } @catch (NSException *exception) {
    }
    // 原实现已保存，直调不拦截、不改事件，客体触摸照常走。
    if (LCNPFloatingBallOriginalSendEventIMP != NULL) {
        ((void (*)(id, SEL, UIEvent *))
            LCNPFloatingBallOriginalSendEventIMP)(
                self, @selector(sendEvent:), event);
    }
}

@end

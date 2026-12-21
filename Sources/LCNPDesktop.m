// LCNPDesktop.m
// LC原生插件（LC-iOSNative）v1
// 桌面：分页图标、Dock、搜索、进应用放大动画、回原生界面逃生口。

#import "LCNPDesktop.h"
#import "LCNPGuest.h"
#import "LCNPSettings.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - 最近打开记录

static NSArray<NSString *> *LCNPRecentFolderNames(void) {
    id stored = [[NSUserDefaults standardUserDefaults]
        objectForKey:[LCNPDefaultsPrefix stringByAppendingString:@"recentApps"]];
    if (![stored isKindOfClass:[NSArray class]]) {
        return @[];
    }
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (id item in (NSArray *)stored) {
        if ([item isKindOfClass:[NSString class]]) {
            [names addObject:(NSString *)item];
        }
    }
    return names;
}

static void LCNPRecordRecentFolderName(NSString *folderName) {
    if (folderName.length == 0) {
        return;
    }
    NSMutableArray<NSString *> *names =
        [NSMutableArray arrayWithArray:LCNPRecentFolderNames()];
    [names removeObject:folderName];
    [names insertObject:folderName atIndex:0];
    while (names.count > 12) {
        [names removeLastObject];
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:names
                 forKey:[LCNPDefaultsPrefix stringByAppendingString:@"recentApps"]];
    [defaults synchronize];
}

#pragma mark - 自定义排序（编辑桌面拖动换位持久化）

static NSString *LCNPCustomOrderKey(void) {
    return [LCNPDefaultsPrefix stringByAppendingString:@"customOrder"];
}

static NSArray<NSString *> *LCNPCustomOrderFolderNames(void) {
    @try {
        id stored = [[LCNPEnv pluginDefaults] objectForKey:LCNPCustomOrderKey()];
        if (![stored isKindOfClass:[NSArray class]]) {
            return @[];
        }
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (id item in (NSArray *)stored) {
            if ([item isKindOfClass:[NSString class]] &&
                ![(NSString *)item isEqualToString:@""] &&
                ![names containsObject:(NSString *)item]) {
                [names addObject:(NSString *)item];
            }
        }
        return names;
    } @catch (NSException *exception) {
        return @[];
    }
}

static void LCNPSaveCustomOrder(NSArray<LCNPAppModel *> *apps) {
    @try {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (LCNPAppModel *app in apps) {
            if (app.folderName.length > 0 &&
                ![names containsObject:app.folderName]) {
                [names addObject:app.folderName];
            }
        }
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setObject:names forKey:LCNPCustomOrderKey()];
        [defaults synchronize];
    } @catch (NSException *exception) {
        // 排序保存失败不崩，下次仍按扫描顺序。
    }
}

/// 按自定义排序重排：存过的按存的顺序（已隐藏/已卸载的跳过但保留记录），
/// 没存过的新应用按扫描顺序追加末尾。没存过任何排序时原样返回。
static NSArray<LCNPAppModel *> *LCNPAppsInCustomOrder(
    NSArray<LCNPAppModel *> *apps) {
    NSArray<NSString *> *order = LCNPCustomOrderFolderNames();
    if (order.count == 0 || apps.count == 0) {
        return apps ?: @[];
    }
    NSMutableDictionary<NSString *, LCNPAppModel *> *byFolder =
        [NSMutableDictionary dictionary];
    for (LCNPAppModel *app in apps) {
        if (app.folderName.length > 0 && byFolder[app.folderName] == nil) {
            byFolder[app.folderName] = app;
        }
    }
    NSMutableArray<LCNPAppModel *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *used = [NSMutableSet set];
    for (NSString *folderName in order) {
        LCNPAppModel *app = byFolder[folderName];
        if (app != nil && ![used containsObject:folderName]) {
            [result addObject:app];
            [used addObject:folderName];
        }
    }
    for (LCNPAppModel *app in apps) {
        if (app.folderName.length == 0 ||
            ![used containsObject:app.folderName]) {
            [result addObject:app];
            if (app.folderName.length > 0) {
                [used addObject:app.folderName];
            }
        }
    }
    return result;
}

#if LCNP_IS_FULL
static BOOL LCNPVersionIsNewerForBadge(NSString *candidate, NSString *current) {
    if (candidate.length == 0 || current.length == 0) return NO;
    NSArray *l = [candidate componentsSeparatedByString:@"."];
    NSArray *r = [current componentsSeparatedByString:@"."];
    NSUInteger n = MAX(l.count, r.count);
    for (NSUInteger i = 0; i < n; i++) {
        NSInteger lv = i < l.count ? [l[i] integerValue] : 0;
        NSInteger rv = i < r.count ? [r[i] integerValue] : 0;
        if (lv != rv) return lv > rv;
    }
    return NO;
}
#endif
/// 打开动画的底色：取图标平均色（无启动快照时的兜底），取不到用深色。
static UIColor *LCNPLaunchBackgroundColor(UIImage *icon) {
    @try {
        if (icon == nil || icon.size.width <= 0 || icon.size.height <= 0) {
            return [UIColor blackColor];
        }
        unsigned char pixel[4] = {0, 0, 0, 0};
        CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(
            pixel, 1, 1, 8, 4, colorSpace,
            kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(colorSpace);
        if (context == NULL) {
            return [UIColor blackColor];
        }
        CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), icon.CGImage);
        CGContextRelease(context);
        // 压暗一点，接近系统打开时启动图的沉稳感。
        return [UIColor colorWithRed:pixel[0] / 255.0 * 0.55
                               green:pixel[1] / 255.0 * 0.55
                                blue:pixel[2] / 255.0 * 0.55
                               alpha:1.0];
    } @catch (NSException *exception) {
        return [UIColor blackColor];
    }
}

#pragma mark - 图标格

@class LCNPAppIconView;
typedef void (^LCNPAppIconViewHandler)(LCNPAppIconView *iconView);
typedef void (^LCNPAppIconGestureHandler)(LCNPAppIconView *iconView,
                                          UIGestureRecognizer *recognizer);

@interface LCNPAppIconView : UIView
@property (nonatomic, strong) LCNPAppModel *app;
@property (nonatomic, assign) BOOL showsLabel;
/// 是否 Dock 里的图标（长按菜单同款，但不进抖动拖动、没有减号徽标）。
@property (nonatomic, assign) BOOL isDockIcon;
/// 编辑桌面模式（抖动 + 减号徽标 + 可拖动；Dock 图标只抖动）。
@property (nonatomic, assign, getter=isEditing) BOOL editing;
@property (nonatomic, copy) LCNPAppIconViewHandler onTap;
/// 编辑模式长按拖动全程回调（非编辑时长按走 LC 原生上下文菜单）。
@property (nonatomic, copy) LCNPAppIconGestureHandler onLongPressGesture;
/// LC 原生长按菜单（UIContextMenuInteraction，系统样式）；返回 nil 不弹。
@property (nonatomic, copy) UIMenu * (^onContextMenu)(LCNPAppIconView *iconView);
/// 编辑模式拖动（pan）全程回调。
@property (nonatomic, copy) LCNPAppIconGestureHandler onDragGesture;
/// 编辑模式点左上角减号徽标。
@property (nonatomic, copy) LCNPAppIconViewHandler onMinusTap;
- (void)configureWithApp:(LCNPAppModel *)app showsLabel:(BOOL)showsLabel;
/// 缓存里已有真图标就换上（占位图阶段用）。返回是否已是真图标。
- (BOOL)refreshIconFromCache;
- (CGRect)iconImageFrameInBounds;
/// 当前显示的图标图（上下文菜单预览克隆用）。
- (UIImage *)currentIconImage;
@end

@interface LCNPAppIconView () <UIGestureRecognizerDelegate,
                                UIContextMenuInteractionDelegate>
@property (nonatomic, strong) UIImageView *iconImageView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIButton *minusButton;
@property (nonatomic, strong) UILabel *badgeLabel;
@property (nonatomic, strong) UIPanGestureRecognizer *dragPan;
@property (nonatomic, strong) UILongPressGestureRecognizer *editLongPress;
@property (nonatomic, assign) BOOL longPressFired;
@property (nonatomic, assign) BOOL didSetup;
@end

@implementation LCNPAppIconView

- (void)setupIfNeeded {
    if (self.didSetup) {
        return;
    }
    self.didSetup = YES;
    self.backgroundColor = [UIColor clearColor];

    self.iconImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.iconImageView.contentMode = UIViewContentModeScaleAspectFill;
    self.iconImageView.clipsToBounds = YES;
    self.iconImageView.layer.cornerRadius = 13.2;
    self.iconImageView.backgroundColor = [UIColor colorWithRed:0.30 green:0.36 blue:0.72 alpha:1.0];
    self.iconImageView.userInteractionEnabled = NO;
    [self addSubview:self.iconImageView];

    self.nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.nameLabel.font = [UIFont systemFontOfSize:12.0];
    self.nameLabel.textColor = [UIColor whiteColor];
    self.nameLabel.textAlignment = NSTextAlignmentCenter;
    self.nameLabel.numberOfLines = 2;
    self.nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.nameLabel.userInteractionEnabled = NO;
    [self addSubview:self.nameLabel];

    // 编辑模式左上角减号徽标（iOS 原生：浅色圆底 + 深色减号 + 轻阴影）。
    self.minusButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.minusButton.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    self.minusButton.layer.cornerRadius = 11.0;
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:11.0
                                                            weight:UIImageSymbolWeightBold];
        [self.minusButton setImage:[UIImage systemImageNamed:@"minus"
                                           withConfiguration:configuration]
                          forState:UIControlStateNormal];
    }
    self.minusButton.tintColor = [UIColor colorWithWhite:0.15 alpha:1.0];
    self.minusButton.hidden = YES;
    [self.minusButton addTarget:self
                         action:@selector(handleMinusTap)
               forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:self.minusButton];
#if LCNP_IS_FULL
    self.badgeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.badgeLabel.backgroundColor = [UIColor systemRedColor];
    self.badgeLabel.textColor = [UIColor whiteColor];
    self.badgeLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    self.badgeLabel.textAlignment = NSTextAlignmentCenter;
    self.badgeLabel.layer.cornerRadius = 9.5;
    self.badgeLabel.clipsToBounds = YES;
    self.badgeLabel.hidden = YES;
    self.badgeLabel.userInteractionEnabled = NO;
    [self addSubview:self.badgeLabel];
#endif

    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.45;
    // 长按后继续拖动要进编辑拖动，不能因为移动超限被系统判失败。
    longPress.allowableMovement = 1000.0;
    longPress.cancelsTouchesInView = NO;
    // 长按图标直接进 iOS 抖动拖动（不用 LC 菜单）。
    longPress.enabled = YES;
    self.editLongPress = longPress;
    [self addGestureRecognizer:longPress];

    // 编辑模式拖动换位；非编辑时禁用，不挡桌面翻页滚动。
    self.dragPan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                           action:@selector(handleDragPan:)];
    self.dragPan.enabled = NO;
    self.dragPan.cancelsTouchesInView = NO;
    [self addGestureRecognizer:self.dragPan];
}

#pragma mark LC 原生长按菜单（系统上下文菜单）

- (UIContextMenuConfiguration *)contextMenuInteraction:
        (UIContextMenuInteraction *)interaction
    configurationForMenuAtLocation:(CGPoint)location {
    if (self.editing || self.onContextMenu == nil) {
        return nil;
    }
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration
        configurationWithIdentifier:nil
                    previewProvider:nil
                     actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        LCNPAppIconView *strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.onContextMenu == nil) {
            return nil;
        }
        return strongSelf.onContextMenu(strongSelf);
    }];
}

- (void)handleMinusTap {
    if (self.onMinusTap != nil) {
        self.onMinusTap(self);
    }
}

- (void)handleDragPan:(UIPanGestureRecognizer *)recognizer {
    if (self.onDragGesture != nil) {
        self.onDragGesture(self, recognizer);
    }
}

- (UIImage *)currentIconImage {
    [self setupIfNeeded];
    return self.iconImageView.image;
}

- (void)setEditing:(BOOL)editing {
    [self setupIfNeeded];
    _editing = editing;
    self.minusButton.hidden = !(editing && !self.isDockIcon);
    self.dragPan.enabled = editing && !self.isDockIcon;
    self.editLongPress.enabled = YES;
    if (editing) {
        [self startJiggle];
    } else {
        [self stopJiggle];
    }
    [self setNeedsLayout];
}

/// iOS 原生抖动：约 ±1.4° 旋转、0.16 秒往返，每格相位随机错开。
- (void)startJiggle {
    if ([self.layer animationForKey:@"LCNPJiggle"] != nil) {
        return;
    }
    CAKeyframeAnimation *jiggle =
        [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.z"];
    CGFloat angle = 0.025;
    jiggle.values = @[@(-angle), @(angle), @(-angle)];
    jiggle.keyTimes = @[@0.0, @0.5, @1.0];
    jiggle.duration = 0.32;
    jiggle.repeatCount = HUGE_VALF;
    jiggle.beginTime = CACurrentMediaTime() +
        (CGFloat)arc4random_uniform(1000) / 1000.0 * 0.32;
    jiggle.timingFunction =
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [self.layer addAnimation:jiggle forKey:@"LCNPJiggle"];
}

- (void)stopJiggle {
    [self.layer removeAnimationForKey:@"LCNPJiggle"];
}

- (void)configureWithApp:(LCNPAppModel *)app showsLabel:(BOOL)showsLabel {
    [self setupIfNeeded];
    self.app = app;
    self.showsLabel = showsLabel;
    // 只查缓存：没加载完先占位，真图标由主线程分片加载后 refreshIconFromCache 换上，
    // 避免批量建格时逐个同步生成图标卡住桌面刷新。
    self.iconImageView.image = [app cachedIconImage] ?: [app placeholderIconImage];
    self.nameLabel.text = app.folderMemberNames.count > 1 ? @"文件夹" : app.displayName;
    self.nameLabel.hidden = !showsLabel;
#if LCNP_IS_FULL
    NSInteger badge = app.badgeCount;
    self.badgeLabel.hidden = badge <= 0;
    self.badgeLabel.text = badge > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)badge];
#endif
    [self setNeedsLayout];
}

- (BOOL)refreshIconFromCache {
    [self setupIfNeeded];
    UIImage *cached = [self.app cachedIconImage];
    if (cached == nil) {
        return NO;
    }
    if (self.iconImageView.image != cached) {
        self.iconImageView.image = cached;
    }
    return YES;
}

- (CGRect)iconImageFrameInBounds {
    [self setupIfNeeded];
    CGFloat side = 60.0;
    CGFloat x = (CGRectGetWidth(self.bounds) - side) / 2.0;
    CGFloat y = self.showsLabel ? 4.0 : (CGRectGetHeight(self.bounds) - side) / 2.0;
    return CGRectMake(x, y, side, side);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self setupIfNeeded];
    self.iconImageView.frame = [self iconImageFrameInBounds];
    CGFloat labelY = CGRectGetMaxY(self.iconImageView.frame) + 3.0;
    CGFloat labelHeight = MAX(0.0, CGRectGetHeight(self.bounds) - labelY);
    self.nameLabel.frame = CGRectMake(2.0, labelY,
                                      CGRectGetWidth(self.bounds) - 4.0, labelHeight);
    CGRect iconFrame = self.iconImageView.frame;
    self.minusButton.frame = CGRectMake(CGRectGetMinX(iconFrame) - 8.0,
                                        CGRectGetMinY(iconFrame) - 8.0,
                                        22.0, 22.0);
#if LCNP_IS_FULL
    CGFloat badgeWidth = self.badgeLabel.text.length > 1 ? 28.0 : 19.0;
    self.badgeLabel.frame = CGRectMake(CGRectGetMaxX(iconFrame) - badgeWidth + 6.0,
                                       CGRectGetMinY(iconFrame) - 6.0,
                                       badgeWidth, 19.0);
#endif
}

- (void)setPressedVisual:(BOOL)pressed {
    self.alpha = pressed ? 0.7 : 1.0;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    self.longPressFired = NO;
    if (!self.editing) {
        [self setPressedVisual:YES];
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    UITouch *touch = touches.anyObject;
    if (touch != nil && !CGRectContainsPoint(self.bounds, [touch locationInView:self])) {
        [self setPressedVisual:NO];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    BOOL wasLongPress = self.longPressFired;
    self.longPressFired = NO;
    [self setPressedVisual:NO];
    if (wasLongPress) {
        return;
    }
    if (self.editing) {
        // 编辑模式点图标不打开应用（拖动换位 / 点减号隐藏 / 点空白退出）。
        return;
    }
    UITouch *touch = touches.anyObject;
    if (touch != nil && CGRectContainsPoint(self.bounds, [touch locationInView:self])) {
        if (self.onTap != nil) {
            self.onTap(self);
        }
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    self.longPressFired = NO;
    [self setPressedVisual:NO];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.longPressFired = YES;
        [self setPressedVisual:NO];
    }
    // 全程转发：Began 弹菜单，Changed 拖远了进编辑拖动，Ended 收尾。
    if (self.onLongPressGesture != nil) {
        self.onLongPressGesture(self, recognizer);
    }
}

@end

#pragma mark - 桌面视图控制器

@interface LCNPDesktopViewController : UIViewController
    <UIScrollViewDelegate, UITableViewDataSource, UITableViewDelegate,
     UITextFieldDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSArray<LCNPAppModel *> *apps;
- (void)applyApps:(NSArray<LCNPAppModel *> *)apps;
- (void)rebuildDock;
- (CGRect)iconFrameForApp:(LCNPAppModel *)app;
- (CGRect)dockFrameInWindow;
- (void)resetLaunchVisualsAnimated:(BOOL)animated;
@end

@interface LCNPDesktopViewController ()
@property (nonatomic, strong) UIView *wallpaperView;
@property (nonatomic, strong) CAGradientLayer *wallpaperGradient;
@property (nonatomic, strong) NSMutableArray<CAGradientLayer *> *blobLayers;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIPageControl *pageControl;
@property (nonatomic, strong) UIView *searchPillView;
@property (nonatomic, strong) UIVisualEffectView *dockView;
@property (nonatomic, strong) UILabel *hintLabel;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) NSMutableArray<LCNPAppIconView *> *pageIconViews;
@property (nonatomic, strong) NSMutableArray<LCNPAppIconView *> *dockIconViews;
@property (nonatomic, strong) UIView *searchOverlayView;
@property (nonatomic, strong) UITextField *searchTextField;
@property (nonatomic, strong) UIButton *searchCancelButton;
@property (nonatomic, strong) UITableView *searchTableView;
@property (nonatomic, strong) NSArray<LCNPAppModel *> *searchResults;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *thumbnailCache;
@property (nonatomic, strong) UIView *launchCloneView;
@property (nonatomic, assign) BOOL launching;
@property (nonatomic, assign) NSUInteger launchToken;
@property (nonatomic, assign) NSInteger currentPage;
@property (nonatomic, assign) BOOL didRestorePage;
@property (nonatomic, assign) CGSize lastLayoutSize;
@property (nonatomic, assign) BOOL needsRebuild;
@property (nonatomic, assign) NSUInteger iconLoadToken;
@property (nonatomic, strong) UIView *tabBarView;
@property (nonatomic, strong) UIImageView *wallpaperImageView;
@property (nonatomic, strong) NSMutableArray<UIButton *> *tabButtons;
@property (nonatomic, assign) NSInteger selectedTab;
@property (nonatomic, strong) LCNPSourcesViewController *sourcesViewController;
@property (nonatomic, strong) LCNPModulesViewController *modulesViewController;
@property (nonatomic, strong) LCNPSettingsViewController *settingsViewController;
#pragma mark 长按菜单 / 编辑桌面状态
@property (nonatomic, assign, getter=isEditingDesktop) BOOL editingDesktop;
@property (nonatomic, strong) UIButton *editDoneButton;
/// 编辑模式顶部逃生入口（原长按空白菜单挪到这里，不丢回 LC / 插件设置）。
@property (nonatomic, strong) UIButton *editSettingsButton;
@property (nonatomic, strong) UIButton *editNativeButton;
@property (nonatomic, strong) UIView *dragCloneView;
@property (nonatomic, weak) LCNPAppIconView *dragSourceIconView;
@property (nonatomic, strong) LCNPAppModel *draggingApp;
@property (nonatomic, assign) CGPoint dragTouchOffset;
@property (nonatomic, assign) NSTimeInterval lastEdgeFlipTime;
/// 网格几何（rebuild 时记录，拖动换位/落点计算用）。
@property (nonatomic, assign) NSInteger gridColumns;
@property (nonatomic, assign) NSInteger gridRows;
@property (nonatomic, assign) CGFloat gridCellWidth;
@property (nonatomic, assign) CGFloat gridCellHeight;
@property (nonatomic, strong) UILongPressGestureRecognizer *blankLongPressGesture;
#if LCNP_IS_FULL
@property (nonatomic, strong) NSArray<LCNPAppModel *> *allApps;
@property (nonatomic, weak) LCNPAppIconView *folderCandidateView;
@property (nonatomic, assign) NSTimeInterval folderCandidateSince;
@property (nonatomic, assign) BOOL folderArmed;
@property (nonatomic, assign) CGPoint lastDragPoint;
@property (nonatomic, assign) BOOL sourcesPrefetchStarted;
#endif
@property (nonatomic, strong) UITapGestureRecognizer *editBlankTapGesture;
- (void)selectTab:(NSInteger)tab;
- (void)reloadCustomWallpaper;
#if LCNP_IS_FULL
- (void)refreshBadges;
- (void)openFolderForIconView:(LCNPAppIconView *)iconView;
#endif
- (void)applyModuleSettings;
/// 长按图标全程处理（菜单 / 拖进编辑）。
- (void)handleIconLongPress:(LCNPAppIconView *)iconView
                 recognizer:(UIGestureRecognizer *)recognizer;
/// 编辑模式拖动全程处理。
- (void)handleIconDrag:(LCNPAppIconView *)iconView
            recognizer:(UIGestureRecognizer *)recognizer;
- (void)handleMinusTapForIconView:(LCNPAppIconView *)iconView;
- (void)enterEditMode;
- (void)exitEditMode;
/// 长按图标的 LC 原生菜单（桌面与 Dock 共用，系统上下文菜单样式）。
- (UIMenu *)lcNativeMenuForIconView:(LCNPAppIconView *)iconView;
- (BOOL)shouldLaunchInMultitaskForApp:(LCNPAppModel *)app;
- (void)closeRunningApp:(LCNPAppModel *)app;
- (void)openDataFolderForApp:(LCNPAppModel *)app
                   container:(NSString *)containerFolder;
- (void)launchApp:(LCNPAppModel *)app
         iconView:(LCNPAppIconView *)iconView
oppositeMultitask:(BOOL)currentlyMultitask;
- (void)copyLaunchURLForApp:(LCNPAppModel *)app
                  container:(NSString *)containerFolder;
- (void)saveIconForApp:(LCNPAppModel *)app
              iconView:(LCNPAppIconView *)iconView;
- (void)confirmUninstallApp:(LCNPAppModel *)app;
- (void)presentAppSettingsForApp:(LCNPAppModel *)app;
- (UIButton *)makeEditPillButtonWithTitle:(NSString *)title
                                   action:(SEL)action;
- (void)handleEditSettingsTap;
- (void)handleEditNativeTap;
- (void)scheduleIconLoading;
- (void)loadNextIconBatchWithToken:(NSUInteger)token
                             queue:(NSMutableArray<LCNPAppModel *> *)queue;
- (void)refreshIconViewsFromCache;
- (void)showMessage:(NSString *)message attempt:(NSInteger)attempt;
- (void)showMessage:(NSString *)message;
- (void)launchApp:(LCNPAppModel *)app fromRect:(CGRect)iconFrame;
- (void)reverseLaunchAnimationToRect:(CGRect)iconFrame;
@end

@implementation LCNPDesktopViewController

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    return NO;
}

// 延后 iOS 系统底部手势：桌面在前台时第一次上滑先给插件，第二次才回 iOS 桌面，
// 避免在应用/桌面里上滑把 LC 本身滑走。关闭手势模块关掉时不延后。
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    // 桌面上滑直回 iOS，只在打开的应用内延后。
    return UIRectEdgeNone;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.apps = self.apps ?: @[];
    self.pageIconViews = [NSMutableArray array];
    self.dockIconViews = [NSMutableArray array];
    self.blobLayers = [NSMutableArray array];
    self.searchResults = @[];
    self.thumbnailCache = [NSMutableDictionary dictionary];
    self.lastLayoutSize = CGSizeZero;
    self.needsRebuild = YES;

    [self setupWallpaper];
    [self setupContent];
    [self setupSearchOverlay];
    [self setupTabBar];

    UILongPressGestureRecognizer *blankLongPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(handleBlankLongPress:)];
    blankLongPress.minimumPressDuration = 0.55;
    blankLongPress.delegate = self;
    self.blankLongPressGesture = blankLongPress;
    [self.view addGestureRecognizer:blankLongPress];

    // 编辑模式点空白退出（delegate 只在编辑中且点到空白时才接收）。
    UITapGestureRecognizer *editBlankTap =
        [[UITapGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handleEditBlankTap)];
    editBlankTap.delegate = self;
    editBlankTap.cancelsTouchesInView = NO;
    self.editBlankTapGesture = editBlankTap;
    [self.view addGestureRecognizer:editBlankTap];
}

- (void)handleEditBlankTap {
    if (self.editingDesktop) {
        [self exitEditMode];
    }
}

- (void)setupWallpaper {
    self.wallpaperView = [[UIView alloc] initWithFrame:self.view.bounds];
    self.wallpaperView.userInteractionEnabled = NO;
    [self.view addSubview:self.wallpaperView];

    self.wallpaperGradient = [CAGradientLayer layer];
    self.wallpaperGradient.colors = @[
        (id)[UIColor colorWithRed:0.08 green:0.10 blue:0.34 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.24 green:0.16 blue:0.52 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.04 green:0.42 blue:0.54 alpha:1.0].CGColor,
    ];
    self.wallpaperGradient.locations = @[@0.0, @0.55, @1.0];
    self.wallpaperGradient.startPoint = CGPointMake(0.0, 0.0);
    self.wallpaperGradient.endPoint = CGPointMake(1.0, 1.0);
    [self.wallpaperView.layer addSublayer:self.wallpaperGradient];

    NSArray<UIColor *> *blobColors = @[
        [UIColor colorWithRed:0.45 green:0.35 blue:1.0 alpha:0.42],
        [UIColor colorWithRed:0.10 green:0.75 blue:0.85 alpha:0.36],
        [UIColor colorWithRed:0.95 green:0.40 blue:0.65 alpha:0.26],
    ];
    for (UIColor *color in blobColors) {
        CAGradientLayer *blob = [CAGradientLayer layer];
        blob.type = kCAGradientLayerRadial;
        blob.colors = @[(id)color.CGColor,
                        (id)[color colorWithAlphaComponent:0.0].CGColor];
        blob.locations = @[@0.0, @1.0];
        blob.startPoint = CGPointMake(0.5, 0.5);
        blob.endPoint = CGPointMake(1.0, 1.0);
        [self.wallpaperView.layer addSublayer:blob];
        [self.blobLayers addObject:blob];
    }
    self.wallpaperImageView = [[UIImageView alloc] initWithFrame:self.view.bounds];
    self.wallpaperImageView.contentMode = UIViewContentModeScaleAspectFill;
    self.wallpaperImageView.clipsToBounds = YES;
    self.wallpaperImageView.userInteractionEnabled = NO;
    [self.wallpaperView addSubview:self.wallpaperImageView];
    [self reloadCustomWallpaper];
}

- (void)reloadCustomWallpaper {
    @try {
        NSData *data = [LCNPSettings customWallpaperData];
        UIImage *image = data.length > 0 && data.length <= 16 * 1024 * 1024
            ? [UIImage imageWithData:data] : nil;
        // 上限按像素算：旧包选图渲染 scale 没设 1，存下的是 6144px 图，
        // 4096 上限会把已存背景判没；放宽到 8192 兼容已存图，新图已按 scale=1 存。
        if (image != nil && (image.size.width > 8192 || image.size.height > 8192)) image = nil;
        self.wallpaperImageView.image = image;
        self.wallpaperImageView.hidden = image == nil;
    } @catch (NSException *exception) {
        self.wallpaperImageView.hidden = YES;
    }
}

- (void)setupContent {
    self.contentView = [[UIView alloc] initWithFrame:self.view.bounds];
    self.contentView.backgroundColor = [UIColor clearColor];
    [self.view addSubview:self.contentView];

    self.hintLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.hintLabel.text = @"检测到三合一，建议先关它再测本插件";
    self.hintLabel.font = [UIFont systemFontOfSize:12.0];
    self.hintLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.88];
    self.hintLabel.textAlignment = NSTextAlignmentCenter;
    self.hintLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    self.hintLabel.shadowOffset = CGSizeMake(0.0, 1.0);
    self.hintLabel.hidden = ![LCNPEnv isSanHeYiPresent];
    [self.contentView addSubview:self.hintLabel];

    self.scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.scrollView.pagingEnabled = YES;
    self.scrollView.showsHorizontalScrollIndicator = NO;
    self.scrollView.showsVerticalScrollIndicator = NO;
    self.scrollView.backgroundColor = [UIColor clearColor];
    self.scrollView.delegate = self;
    self.scrollView.alwaysBounceHorizontal = YES;
    [self.contentView addSubview:self.scrollView];

    self.emptyLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.emptyLabel.text = @"没有找到应用，先在 LC 里导入应用";
    self.emptyLabel.font = [UIFont systemFontOfSize:16.0];
    self.emptyLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.numberOfLines = 0;
    self.emptyLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    self.emptyLabel.shadowOffset = CGSizeMake(0.0, 1.0);
    self.emptyLabel.hidden = YES;
    [self.contentView addSubview:self.emptyLabel];

    self.pageControl = [[UIPageControl alloc] initWithFrame:CGRectZero];
    self.pageControl.currentPageIndicatorTintColor = [UIColor whiteColor];
    self.pageControl.pageIndicatorTintColor =
        [UIColor colorWithWhite:1.0 alpha:0.38];
    self.pageControl.hidesForSinglePage = YES;
#if LCNP_IS_FULL
    // B包：圆点与搜索同槽，平时藏起，翻页时搜索变圆点。
    self.pageControl.alpha = 0.0;
#endif
    [self.pageControl addTarget:self
                         action:@selector(handlePageControlChanged:)
               forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:self.pageControl];

    self.searchPillView = [self makeSearchPillView];
    [self.contentView addSubview:self.searchPillView];

    UIBlurEffect *dockBlur =
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    self.dockView = [[UIVisualEffectView alloc] initWithEffect:dockBlur];
    self.dockView.layer.cornerRadius = 28.0;
    self.dockView.clipsToBounds = YES;
    self.dockView.layer.borderWidth = 0.5;
    self.dockView.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
    [self.contentView addSubview:self.dockView];
}

- (UIView *)makeSearchPillView {
    UIBlurEffect *blur =
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:blur];
    pill.layer.cornerRadius = 15.0;
    pill.clipsToBounds = YES;
    pill.layer.borderWidth = 0.5;
    pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
    pill.isAccessibilityElement = YES;
    pill.accessibilityLabel = @"搜索";
    pill.accessibilityTraits = UIAccessibilityTraitButton;

    UIImageView *iconView = [[UIImageView alloc] initWithFrame:CGRectZero];
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:12.0
                                                            weight:UIImageSymbolWeightSemibold];
        iconView.image = [UIImage systemImageNamed:@"magnifyingglass"
                                 withConfiguration:configuration];
    }
    iconView.tintColor = [UIColor colorWithWhite:1.0 alpha:0.92];
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.tag = 1001;
    [pill.contentView addSubview:iconView];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = @"搜索";
    label.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    label.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
    label.tag = 1002;
    [pill.contentView addSubview:label];

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handleSearchPillTap)];
    [pill addGestureRecognizer:tap];
    return pill;
}

- (void)layoutSearchPillSubviews {
    UIView *pill = self.searchPillView;
    UIView *container = pill;
    if ([pill isKindOfClass:[UIVisualEffectView class]]) {
        container = ((UIVisualEffectView *)pill).contentView;
    }
    UIView *iconView = [container viewWithTag:1001];
    UIView *label = [container viewWithTag:1002];
    CGFloat height = CGRectGetHeight(pill.bounds);
    iconView.frame = CGRectMake(14.0, (height - 14.0) / 2.0, 14.0, 14.0);
    label.frame = CGRectMake(32.0, 0.0, CGRectGetWidth(pill.bounds) - 36.0, height);
}

#pragma mark 底部玻璃标签栏（桌面 / 源 / 模块 / 设置）

// iOS 原生风：悬浮液态玻璃胶囊标签栏，SF Symbols + 系统字体。
// Dock 放在标签栏上方，两者不重叠；进应用后整个桌面窗口藏起，标签栏不挡客体。
- (void)setupTabBar {
    self.tabBarView = [[UIView alloc] initWithFrame:CGRectZero];
    self.tabBarView.backgroundColor = [UIColor clearColor];
    [self.view addSubview:self.tabBarView];

    NSArray<NSDictionary *> *tabs = @[
        @{@"title": @"桌面", @"symbol": @"square.grid.2x2.fill"},
        @{@"title": @"源", @"symbol": @"tray.full.fill"},
        @{@"title": @"模块", @"symbol": @"puzzlepiece.extension.fill"},
        @{@"title": @"设置", @"symbol": @"gearshape.fill"},
    ];
    self.tabButtons = [NSMutableArray array];
    for (NSUInteger index = 0; index < tabs.count; index++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.tag = (NSInteger)index;
        [button setTitle:tabs[index][@"title"] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:11.0
                                                   weight:UIFontWeightMedium];
        if (@available(iOS 13.0, *)) {
            UIImageSymbolConfiguration *configuration =
                [UIImageSymbolConfiguration configurationWithPointSize:20.0
                                                                weight:UIImageSymbolWeightRegular];
            [button setImage:[UIImage systemImageNamed:tabs[index][@"symbol"]
                                     withConfiguration:configuration]
                    forState:UIControlStateNormal];
        }
        button.imageView.contentMode = UIViewContentModeScaleAspectFit;
        [button addTarget:self
                   action:@selector(handleTabButton:)
         forControlEvents:UIControlEventTouchUpInside];
        [self.tabBarView addSubview:button];
        [self.tabButtons addObject:button];
    }
    self.selectedTab = 0;
    [self updateTabButtonColors];
}

- (void)layoutTabBarInBounds:(CGRect)bounds safeArea:(UIEdgeInsets)safe {
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat tabBarHeight = 58.0;
    CGFloat tabBarWidth = MIN(width - 32.0, 380.0);
    CGFloat tabBarY = height - safe.bottom - 8.0 - tabBarHeight;
    self.tabBarView.frame = CGRectMake((width - tabBarWidth) / 2.0, tabBarY,
                                       tabBarWidth, tabBarHeight);
    CGFloat slotWidth = tabBarWidth / 4.0;
    for (NSUInteger index = 0; index < self.tabButtons.count; index++) {
        UIButton *button = self.tabButtons[index];
        button.frame = CGRectMake(index * slotWidth + 4.0, 4.0,
                                  slotWidth - 8.0, tabBarHeight - 8.0);
        // 图标在上、文字在下（原生标签栏排布）。
        CGFloat imageHeight = 24.0;
        button.imageEdgeInsets = UIEdgeInsetsMake(-14.0, 0.0, 0.0, -button.titleLabel.intrinsicContentSize.width);
        button.titleEdgeInsets = UIEdgeInsetsMake(imageHeight + 2.0,
                                                  -button.imageView.intrinsicContentSize.width,
                                                  0.0, 0.0);
    }
    [self.view bringSubviewToFront:self.tabBarView];
}

- (CGFloat)tabBarTopInBounds:(CGRect)bounds safeArea:(UIEdgeInsets)safe {
    return CGRectGetHeight(bounds) - safe.bottom - 8.0 - 58.0;
}

- (void)updateTabButtonColors {
    for (UIButton *button in self.tabButtons) {
        BOOL selected = button.tag == self.selectedTab;
        button.tintColor = selected
            ? [UIColor whiteColor]
            : [UIColor colorWithWhite:1.0 alpha:0.55];
        [button setTitleColor:button.tintColor forState:UIControlStateNormal];
        button.backgroundColor = [UIColor clearColor];
        button.titleLabel.font = [UIFont systemFontOfSize:11.0
            weight:selected ? UIFontWeightSemibold : UIFontWeightMedium];
    }
}

- (void)handleTabButton:(UIButton *)sender {
    [self selectTab:sender.tag];
}

- (UIViewController *)pageViewControllerForTab:(NSInteger)tab {
    if (tab == 1) {
        if (self.sourcesViewController == nil) {
            self.sourcesViewController = [[LCNPSourcesViewController alloc] init];
        }
        return self.sourcesViewController;
    }
    if (tab == 2) {
        if (self.modulesViewController == nil) {
            self.modulesViewController = [[LCNPModulesViewController alloc] init];
        }
        return self.modulesViewController;
    }
    if (tab == 3) {
        if (self.settingsViewController == nil) {
            self.settingsViewController = [[LCNPSettingsViewController alloc] init];
        }
        return self.settingsViewController;
    }
    return nil;
}

- (void)selectTab:(NSInteger)tab {
    @try {
        if (tab < 0 || tab > 3) {
            return;
        }
        if (self.launching) {
            [self resetLaunchVisualsAnimated:NO];
        }
        if (tab != 0) {
            [self exitEditMode];
        }
        self.selectedTab = tab;
        [self updateTabButtonColors];
        BOOL isDesktopPage = tab == 0;
        self.contentView.hidden = !isDesktopPage;
        if (!isDesktopPage) {
            [self hideSearchOverlay];
        }
        for (NSInteger index = 1; index <= 3; index++) {
            UIViewController *page = [self pageViewControllerForTab:index];
            if (index == tab) {
                if (page.parentViewController != self) {
                    [self addChildViewController:page];
                    [self.view addSubview:page.view];
                    [page didMoveToParentViewController:self];
                }
                page.view.hidden = NO;
                page.view.alpha = 0.0;
                // 子 VC 切页只改 hidden，viewWillAppear 不会再来：
                // 每次切到源/模块/设置都主动刷新，免得源列表是旧的/空白。
                if ([page respondsToSelector:@selector(lcnp_refreshPage)]) {
                    [(id)page lcnp_refreshPage];
                }
                [self.view bringSubviewToFront:page.view];
                [self.view bringSubviewToFront:self.tabBarView];
                [self.view setNeedsLayout];
                [UIView animateWithDuration:0.22 animations:^{
                    page.view.alpha = 1.0;
                }];
            } else if (page.parentViewController == self) {
                page.view.hidden = YES;
            }
        }
        if (isDesktopPage) {
            // 切回桌面时重读自定义背景，设置页选图后不靠通知也能生效。
            [self reloadCustomWallpaper];
            [self.view setNeedsLayout];
        }
    } @catch (NSException *exception) {
        // 切页异常不崩，留在当前页。
    }
}

- (void)applyModuleSettings {
    @try {
        [self reloadCustomWallpaper];
#if LCNP_IS_FULL
        [self refreshBadges];
#endif
        self.dockView.hidden = ![LCNPSettings dockEnabled];
        self.searchPillView.hidden = ![LCNPSettings searchEnabled];
        if (![LCNPSettings searchEnabled]) {
            [self hideSearchOverlay];
        }
        [self rebuildDock];
        [self.view setNeedsLayout];
        // 关闭手势开关变化后让系统重查底部手势延后。
        [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
    } @catch (NSException *exception) {
        // 开关生效异常不崩。
    }
}

#pragma mark 布局

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    if (CGRectIsEmpty(bounds)) {
        return;
    }
    self.wallpaperView.frame = bounds;
    self.wallpaperGradient.frame = bounds;
    self.wallpaperImageView.frame = bounds;
    [self layoutBlobsInBounds:bounds];
    self.contentView.frame = bounds;
    self.searchOverlayView.frame = bounds;
    [self layoutSearchOverlay];

    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);

    CGFloat hintHeight = self.hintLabel.hidden ? 0.0 : 22.0;
    self.hintLabel.frame = CGRectMake(16.0, safe.top + 2.0, width - 32.0, hintHeight);

    [self layoutTabBarInBounds:bounds safeArea:safe];
    CGFloat tabBarTop = [self tabBarTopInBounds:bounds safeArea:safe];
    // 源/模块/设置页占满标签栏上方区域（原生列表自己处理安全区）。
    CGRect pageFrame = CGRectMake(0.0, 0.0, width, tabBarTop - 6.0);
    for (UIViewController *page in @[self.sourcesViewController ?: [NSNull null],
                                     self.modulesViewController ?: [NSNull null],
                                     self.settingsViewController ?: [NSNull null]]) {
        if ([page isKindOfClass:[UIViewController class]] &&
            page.parentViewController == self) {
            page.view.frame = pageFrame;
        }
    }

    // Dock 在标签栏上方，两者不打架；Dock 关掉时不占高度。
    BOOL dockEnabled = [LCNPSettings dockEnabled];
    self.dockView.hidden = !dockEnabled;
    CGFloat dockHeight = dockEnabled ? 84.0 : 0.0;
    CGFloat dockWidth = MIN(width - 24.0, 360.0);
    CGFloat dockY = tabBarTop - 10.0 - dockHeight;
    self.dockView.frame = CGRectMake((width - dockWidth) / 2.0, dockY,
                                     dockWidth, dockHeight);

    BOOL searchEnabled = [LCNPSettings searchEnabled];
    self.searchPillView.hidden = !searchEnabled;
    CGFloat pillWidth = 76.0;
    CGFloat pillHeight = searchEnabled ? 30.0 : 0.0;
    CGFloat pillY = dockY - 8.0 - pillHeight;
    self.searchPillView.frame = CGRectMake((width - pillWidth) / 2.0, pillY,
                                           pillWidth, pillHeight);
    [self layoutSearchPillSubviews];

    CGFloat pageControlHeight = 18.0;
    CGFloat pageControlY = pillY - 2.0 - pageControlHeight;
#if LCNP_IS_FULL
    // B包圆点占搜索胶囊同一槽位（同 Y 居中），翻页时原地变圆点；
    // 网格高度按胶囊顶算，不再给圆点单独留一行。
    pageControlY = pillY + (pillHeight - pageControlHeight) / 2.0;
#endif
    self.pageControl.frame = CGRectMake(0.0, pageControlY, width, pageControlHeight);
    [self.contentView bringSubviewToFront:self.pageControl];
    [self.contentView bringSubviewToFront:self.searchPillView];

    CGFloat scrollTop = safe.top + hintHeight + 10.0;
#if LCNP_IS_FULL
    CGFloat scrollHeight = MAX(120.0, pillY - 8.0 - scrollTop);
#else
    CGFloat scrollHeight = MAX(120.0, pageControlY - scrollTop);
#endif
    self.scrollView.frame = CGRectMake(0.0, scrollTop, width, scrollHeight);
    self.emptyLabel.frame = CGRectMake(32.0, scrollTop + scrollHeight / 2.0 - 30.0,
                                       width - 64.0, 60.0);

    if (self.editDoneButton != nil && self.editDoneButton.superview != nil) {
        self.editDoneButton.frame = CGRectMake(
            width - 16.0 - 64.0, safe.top + 8.0, 64.0, 32.0);
    }
    if (self.editSettingsButton != nil &&
        self.editSettingsButton.superview != nil) {
        self.editSettingsButton.frame = CGRectMake(
            16.0, safe.top + 8.0, 84.0, 32.0);
        self.editNativeButton.frame = CGRectMake(
            108.0, safe.top + 8.0, 64.0, 32.0);
    }
    BOOL sizeChanged = fabs(self.lastLayoutSize.width - width) > 1.0 ||
                       fabs(self.lastLayoutSize.height - height) > 1.0;
    self.lastLayoutSize = bounds.size;
    if (sizeChanged || self.needsRebuild) {
        self.needsRebuild = NO;
        [self rebuildGridAndDock];
    }
}

- (void)layoutBlobsInBounds:(CGRect)bounds {
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    NSArray<NSValue *> *frames = @[
        [NSValue valueWithCGRect:CGRectMake(-width * 0.35, -height * 0.12,
                                            width * 1.05, width * 1.05)],
        [NSValue valueWithCGRect:CGRectMake(width * 0.35, height * 0.42,
                                            width * 1.10, width * 1.10)],
        [NSValue valueWithCGRect:CGRectMake(-width * 0.45, height * 0.68,
                                            width * 0.95, width * 0.95)],
    ];
    for (NSUInteger index = 0; index < self.blobLayers.count && index < frames.count; index++) {
        self.blobLayers[index].frame = [frames[index] CGRectValue];
    }
}

#pragma mark 网格与 Dock

- (void)applyApps:(NSArray<LCNPAppModel *> *)apps {
    // 自定义排序优先（编辑桌面拖出来的顺序），新应用追加末尾。
    NSArray<LCNPAppModel *> *ordered = LCNPAppsInCustomOrder(apps ?: @[]);
#if LCNP_IS_FULL
    self.allApps = ordered;
    self.apps = [self displayAppsFromAllApps:ordered];
    [self computeBadges];
    [self startSourcesPrefetchIfNeeded];
#else
    self.apps = ordered;
#endif
    if (self.dragCloneView != nil) {
        // 拖动进行中不重建网格打断手势，收尾时再重建。
        self.needsRebuild = YES;
        return;
    }
    BOOL hintHidden = ![LCNPEnv isSanHeYiPresent];
    if (self.hintLabel.hidden != hintHidden) {
        self.hintLabel.hidden = hintHidden;
        // 提示显隐会改变网格顶部位置，布局后按新高度重建网格。
        self.needsRebuild = YES;
    }
    if (self.isViewLoaded) {
        [self.view setNeedsLayout];
    }
    if (self.isViewLoaded && !CGRectIsEmpty(self.view.bounds)) {
        [self rebuildGridAndDock];
        if (!self.searchOverlayView.hidden) {
            [self refreshSearchResults];
        }
    } else {
        self.needsRebuild = YES;
    }
}

#if LCNP_IS_FULL
- (NSDictionary<NSString *, NSArray<NSString *> *> *)folderMap {
    @try {
        id stored = [[LCNPEnv pluginDefaults] objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"folders"]];
        if (![stored isKindOfClass:[NSDictionary class]]) return @{};
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        for (id key in (NSDictionary *)stored) {
            id value = stored[key];
            if ([key isKindOfClass:[NSString class]] &&
                [value isKindOfClass:[NSArray class]]) {
                NSMutableArray *names = [NSMutableArray array];
                for (id item in (NSArray *)value) {
                    if ([item isKindOfClass:[NSString class]] &&
                        ![names containsObject:item]) [names addObject:item];
                }
                if (names.count > 1) result[key] = names;
            }
        }
        return result;
    } @catch (NSException *exception) { return @{}; }
}
- (void)saveFolderMap:(NSDictionary *)map {
    @try {
        NSUserDefaults *d = [LCNPEnv pluginDefaults];
        [d setObject:map ?: @{} forKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"folders"]];
        [d synchronize];
    } @catch (NSException *exception) {}
}
- (NSArray<LCNPAppModel *> *)displayAppsFromAllApps:(NSArray<LCNPAppModel *> *)all {
    NSDictionary *map = [self folderMap];
    if (map.count == 0) {
        for (LCNPAppModel *app in all) app.folderMemberNames = @[];
        return all;
    }
    NSMutableSet *hidden = [NSMutableSet set];
    for (NSString *key in map) {
        for (NSString *name in map[key]) {
            if (![name isEqualToString:key]) [hidden addObject:name];
        }
    }
    NSMutableArray *result = [NSMutableArray array];
    for (LCNPAppModel *app in all) {
        if ([hidden containsObject:app.folderName]) continue;
        app.folderMemberNames = map[app.folderName] ?: @[];
        [result addObject:app];
    }
    return result;
}
- (void)computeBadges {
    @try {
        id stored = [[LCNPEnv pluginDefaults] objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"sourceVersions"]];
        NSDictionary *versions = [stored isKindOfClass:[NSDictionary class]]
            ? stored : @{};
        NSMutableDictionary *byFolder = [NSMutableDictionary dictionary];
        for (LCNPAppModel *app in self.allApps ?: self.apps) {
            NSString *latest = versions[app.bundleId];
            app.badgeCount = ([latest isKindOfClass:[NSString class]] &&
                LCNPVersionIsNewerForBadge(latest, app.versionString)) ? 1 : 0;
            if (app.folderName.length > 0) byFolder[app.folderName] = app;
        }
        for (LCNPAppModel *app in self.apps) {
            if (app.folderMemberNames.count > 1) {
                NSInteger total = 0;
                for (NSString *name in app.folderMemberNames) {
                    total += [(LCNPAppModel *)byFolder[name] badgeCount];
                }
                app.badgeCount = total;
            }
        }
    } @catch (NSException *exception) {}
}
- (void)refreshBadges {
    [self computeBadges];
    for (LCNPAppIconView *v in self.pageIconViews) {
        [v configureWithApp:v.app showsLabel:YES];
    }
    for (LCNPAppIconView *v in self.dockIconViews) {
        [v configureWithApp:v.app showsLabel:NO];
    }
}
- (void)startSourcesPrefetchIfNeeded {
    if (self.sourcesPrefetchStarted) return;
    self.sourcesPrefetchStarted = YES;
    // 建源页并触发 viewDidLoad 预取（含内置 Jonny 源），角标数据由源页写入 defaults。
    UIViewController *page = [self pageViewControllerForTab:1];
    (void)page.view;
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(refreshBadges)
            name:@"LCNPSourceVersionsUpdated" object:nil];
}
- (void)openFolderForIconView:(LCNPAppIconView *)iconView {
    LCNPAppModel *folder = iconView.app;
    if (folder == nil || self.presentedViewController != nil) return;
    NSMutableDictionary *byFolder = [NSMutableDictionary dictionary];
    for (LCNPAppModel *app in self.allApps ?: self.apps) {
        if (app.folderName.length > 0) byFolder[app.folderName] = app;
    }
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:@"文件夹" message:nil
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (NSString *name in folder.folderMemberNames) {
        LCNPAppModel *member = byFolder[name];
        if (member == nil) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:member.displayName
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [weakSelf launchApp:member fromRect:CGRectZero];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"解散文件夹"
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        NSMutableDictionary *map = [NSMutableDictionary
            dictionaryWithDictionary:[weakSelf folderMap]];
        [map removeObjectForKey:folder.folderName];
        [weakSelf saveFolderMap:map];
        [weakSelf applyApps:weakSelf.allApps ?: weakSelf.apps];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
        style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:sheet sourceView:iconView
                  sourceRect:iconView.bounds];
}
#endif
- (NSInteger)rowCountForScrollHeight:(CGFloat)scrollHeight {
    NSInteger rows = (NSInteger)floor(scrollHeight / 96.0);
    if (rows < 3) {
        rows = 3;
    }
    NSInteger maximum = scrollHeight > 760.0 ? 8 : 6;
    if (rows > maximum) {
        rows = maximum;
    }
    return rows;
}

- (void)rebuildGridAndDock {
    if (!self.isViewLoaded || CGRectIsEmpty(self.scrollView.frame)) {
        self.needsRebuild = YES;
        return;
    }
    for (LCNPAppIconView *iconView in self.pageIconViews) {
        [iconView removeFromSuperview];
    }
    [self.pageIconViews removeAllObjects];

    CGFloat pageWidth = CGRectGetWidth(self.scrollView.bounds);
    CGFloat pageHeight = CGRectGetHeight(self.scrollView.bounds);
    NSInteger columns = 4;
    NSInteger rows = [self rowCountForScrollHeight:pageHeight];
    NSInteger perPage = columns * rows;
    self.gridColumns = columns;
    self.gridRows = rows;
    self.gridCellWidth = pageWidth / (CGFloat)columns;
    self.gridCellHeight = pageHeight / (CGFloat)rows;
    NSInteger pageCount = self.apps.count == 0
        ? 1 : (NSInteger)ceil((double)self.apps.count / (double)perPage);
    CGFloat cellWidth = pageWidth / (CGFloat)columns;
    CGFloat cellHeight = pageHeight / (CGFloat)rows;

    __weak typeof(self) weakSelf = self;
    for (NSInteger index = 0; index < (NSInteger)self.apps.count; index++) {
        LCNPAppModel *app = self.apps[index];
        NSInteger page = index / perPage;
        NSInteger position = index % perPage;
        NSInteger row = position / columns;
        NSInteger column = position % columns;
        LCNPAppIconView *iconView = [[LCNPAppIconView alloc] initWithFrame:
            CGRectMake(page * pageWidth + column * cellWidth, row * cellHeight,
                       cellWidth, cellHeight)];
        [iconView configureWithApp:app showsLabel:YES];
        iconView.isDockIcon = NO;
        iconView.onTap = ^(LCNPAppIconView *tapped) {
            [weakSelf handleIconTap:tapped];
        };
        iconView.onLongPressGesture = ^(LCNPAppIconView *pressed,
                                        UIGestureRecognizer *recognizer) {
            [weakSelf handleIconLongPress:pressed recognizer:recognizer];
        };
        iconView.onDragGesture = ^(LCNPAppIconView *dragged,
                                   UIGestureRecognizer *recognizer) {
            [weakSelf handleIconDrag:dragged recognizer:recognizer];
        };
        iconView.onMinusTap = ^(LCNPAppIconView *pressed) {
            [weakSelf handleMinusTapForIconView:pressed];
        };
        iconView.editing = self.editingDesktop;
        [self.scrollView addSubview:iconView];
        [self.pageIconViews addObject:iconView];
    }

    self.scrollView.contentSize = CGSizeMake(pageWidth * pageCount, pageHeight);
    self.pageControl.numberOfPages = pageCount;
    self.emptyLabel.hidden = self.apps.count > 0;

    if (!self.didRestorePage) {
        self.didRestorePage = YES;
        NSInteger stored = [[NSUserDefaults standardUserDefaults]
            integerForKey:[LCNPDefaultsPrefix stringByAppendingString:@"currentPage"]];
        self.currentPage = stored;
    }
    if (self.currentPage < 0) {
        self.currentPage = 0;
    }
    if (self.currentPage > pageCount - 1) {
        self.currentPage = pageCount - 1;
    }
    self.pageControl.currentPage = self.currentPage;
    [self.scrollView setContentOffset:CGPointMake(self.currentPage * pageWidth, 0.0)
                             animated:NO];

    @try { [self rebuildDock]; } @catch (NSException *exception) {}
    [self scheduleIconLoading];
}

#pragma mark 图标分片加载（主线程）

/// 图标在主线程分片加载：Dock 与当前页优先，其余随后；每批少量、批间让出主线程，
/// 桌面先用占位图显示，图标到了再刷新对应格子，不卡死刷新、图标最终能显示。
- (void)scheduleIconLoading {
    self.iconLoadToken += 1;
    NSUInteger token = self.iconLoadToken;

    NSMutableArray<LCNPAppModel *> *queue = [NSMutableArray array];
    NSMutableSet<NSString *> *queued = [NSMutableSet set];
    void (^enqueue)(LCNPAppModel *) = ^(LCNPAppModel *app) {
        if (app == nil || [app cachedIconImage] != nil) {
            return;
        }
        if (app.folderName.length > 0) {
            if ([queued containsObject:app.folderName]) {
                return;
            }
            [queued addObject:app.folderName];
        }
        [queue addObject:app];
    };

    for (LCNPAppModel *app in [self dockApps]) {
        enqueue(app);
    }
    NSInteger perPage = 4 * [self rowCountForScrollHeight:
        CGRectGetHeight(self.scrollView.bounds)];
    if (perPage > 0 && self.apps.count > 0) {
        NSInteger start = self.currentPage * perPage;
        if (start < 0) {
            start = 0;
        }
        if (start < (NSInteger)self.apps.count) {
            NSInteger end = MIN(start + perPage, (NSInteger)self.apps.count);
            for (NSInteger index = start; index < end; index++) {
                enqueue(self.apps[index]);
            }
        }
    }
    for (LCNPAppModel *app in self.apps) {
        enqueue(app);
    }

    if (queue.count == 0) {
        [self refreshIconViewsFromCache];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf loadNextIconBatchWithToken:token queue:queue];
    });
}

- (void)loadNextIconBatchWithToken:(NSUInteger)token
                             queue:(NSMutableArray<LCNPAppModel *> *)queue {
    if (token != self.iconLoadToken) {
        return;
    }
    NSInteger loaded = 0;
    while (queue.count > 0 && loaded < 4) {
        LCNPAppModel *app = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([app cachedIconImage] != nil) {
            continue;
        }
        @try {
            (void)[app iconImage];
        } @catch (NSException *exception) {
            // 单个图标失败不挡其余图标，占位图继续显示。
        }
        loaded += 1;
    }
    [self refreshIconViewsFromCache];
    if (queue.count == 0) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.01 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf loadNextIconBatchWithToken:token queue:queue];
    });
}

- (void)refreshIconViewsFromCache {
    for (LCNPAppIconView *iconView in self.pageIconViews) {
        [iconView refreshIconFromCache];
    }
    for (LCNPAppIconView *iconView in self.dockIconViews) {
        [iconView refreshIconFromCache];
    }
}

- (NSArray<LCNPAppModel *> *)dockApps {
    NSMutableArray<LCNPAppModel *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *used = [NSMutableSet set];
    for (NSString *folderName in LCNPRecentFolderNames()) {
        if (result.count >= 4) {
            break;
        }
        for (LCNPAppModel *app in self.apps) {
            if ([app.folderName isEqualToString:folderName] &&
                ![used containsObject:folderName]) {
                [result addObject:app];
                [used addObject:folderName];
                break;
            }
        }
    }
    for (LCNPAppModel *app in self.apps) {
        if (result.count >= 4) {
            break;
        }
        if (app.folderName.length == 0) {
            continue;
        }
        if (![used containsObject:app.folderName]) {
            [result addObject:app];
            [used addObject:app.folderName];
        }
    }
    return result;
}

- (void)rebuildDock {
    if (!self.isViewLoaded) {
        return;
    }
    for (LCNPAppIconView *iconView in self.dockIconViews) {
        [iconView removeFromSuperview];
    }
    [self.dockIconViews removeAllObjects];

    NSArray<LCNPAppModel *> *dockApps = [self dockApps];
    CGFloat dockWidth = CGRectGetWidth(self.dockView.bounds);
    CGFloat dockHeight = CGRectGetHeight(self.dockView.bounds);
    if (dockWidth <= 0 || dockApps.count == 0) {
        return;
    }
    CGFloat slotWidth = dockWidth / 4.0;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger index = 0; index < dockApps.count; index++) {
        LCNPAppIconView *iconView = [[LCNPAppIconView alloc] initWithFrame:
            CGRectMake(index * slotWidth, 0.0, slotWidth, dockHeight)];
        [iconView configureWithApp:dockApps[index] showsLabel:NO];
        iconView.isDockIcon = YES;
        iconView.onTap = ^(LCNPAppIconView *tapped) {
            [weakSelf handleIconTap:tapped];
        };
        iconView.onLongPressGesture = ^(LCNPAppIconView *pressed,
                                        UIGestureRecognizer *recognizer) {
            [weakSelf handleIconLongPress:pressed recognizer:recognizer];
        };
        // Dock 图标长按同 LC 原生菜单。
        // Dock 图标编辑模式只抖动：不拖动、没减号（同 iOS 原生 Dock）。
        iconView.editing = self.editingDesktop;
        [self.dockView.contentView addSubview:iconView];
        [self.dockIconViews addObject:iconView];
    }
}

- (void)saveCurrentPage {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setInteger:self.currentPage
                  forKey:[LCNPDefaultsPrefix stringByAppendingString:@"currentPage"]];
    [defaults synchronize];
}

- (void)updateCurrentPageFromScroll {
    CGFloat pageWidth = CGRectGetWidth(self.scrollView.bounds);
    if (pageWidth <= 0) {
        return;
    }
    NSInteger page = (NSInteger)lround(self.scrollView.contentOffset.x / pageWidth);
    NSInteger maximum = MAX(0, self.pageControl.numberOfPages - 1);
    page = MAX(0, MIN(page, maximum));
    self.currentPage = page;
    self.pageControl.currentPage = page;
}

#if LCNP_IS_FULL
- (void)showPageDotsForPaging {
    if (self.pageControl.numberOfPages <= 1) return;
    [self.contentView bringSubviewToFront:self.pageControl];
    [UIView animateWithDuration:0.25 animations:^{
        self.searchPillView.alpha = 0.0;
        self.searchPillView.transform = CGAffineTransformMakeScale(0.8, 0.8);
        self.pageControl.alpha = 1.0;
    }];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView != self.scrollView) return;
    [self showPageDotsForPaging];
}
- (void)restoreSearchPillSoon {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self.scrollView.isDragging || self.scrollView.isDecelerating) return;
        [UIView animateWithDuration:0.25 animations:^{
            self.searchPillView.alpha = 1.0;
            self.searchPillView.transform = CGAffineTransformIdentity;
            self.pageControl.alpha = 0.0;
        }];
    });
}
#endif
- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == self.scrollView) {
        [self updateCurrentPageFromScroll];
#if LCNP_IS_FULL
        // willBeginDragging 偶尔不来（图标手势接管后滚动等）时，
        // 只要正在拖/减速就把搜索变圆点，不靠单一回调。
        if ((scrollView.isDragging || scrollView.isDecelerating) &&
            self.pageControl.alpha < 1.0) {
            [self showPageDotsForPaging];
        }
#endif
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView == self.scrollView) {
        [self updateCurrentPageFromScroll];
        [self saveCurrentPage];
#if LCNP_IS_FULL
        [self restoreSearchPillSoon];
#endif
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView
                  willDecelerate:(BOOL)decelerate {
    if (scrollView == self.scrollView && !decelerate) {
        [self updateCurrentPageFromScroll];
        [self saveCurrentPage];
#if LCNP_IS_FULL
        [self restoreSearchPillSoon];
#endif
    }
}

- (void)handlePageControlChanged:(UIPageControl *)sender {
    CGFloat pageWidth = CGRectGetWidth(self.scrollView.bounds);
    self.currentPage = sender.currentPage;
    [self.scrollView setContentOffset:CGPointMake(sender.currentPage * pageWidth, 0.0)
                             animated:YES];
    [self saveCurrentPage];
}

- (CGRect)frameInWindowForIconView:(LCNPAppIconView *)iconView {
    if (iconView == nil || self.view.window == nil) {
        return CGRectZero;
    }
    CGRect frame = [iconView convertRect:[iconView iconImageFrameInBounds] toView:nil];
    CGRect windowBounds = self.view.window.bounds;
    if (CGRectIsEmpty(frame) || !CGRectIntersectsRect(frame, windowBounds)) {
        return CGRectZero;
    }
    return frame;
}

- (CGRect)iconFrameForApp:(LCNPAppModel *)app {
    if (app == nil) {
        return CGRectZero;
    }
    for (LCNPAppIconView *iconView in self.pageIconViews) {
        if ([iconView.app.folderName isEqualToString:app.folderName]) {
            CGRect frame = [self frameInWindowForIconView:iconView];
            if (!CGRectIsEmpty(frame)) {
                return frame;
            }
            break;
        }
    }
    for (LCNPAppIconView *iconView in self.dockIconViews) {
        if ([iconView.app.folderName isEqualToString:app.folderName]) {
            return [self frameInWindowForIconView:iconView];
        }
    }
    return CGRectZero;
}

- (CGRect)dockFrameInWindow {
    if (self.view.window == nil || self.dockView == nil) {
        return CGRectZero;
    }
    return [self.dockView convertRect:self.dockView.bounds toView:nil];
}

#pragma mark 长按菜单

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if (!self.searchOverlayView.hidden || self.selectedTab != 0) {
        return NO;
    }
    if (gestureRecognizer == self.editBlankTapGesture) {
        // 点空白退出编辑：只在编辑中、且没在拖动时接收。
        if (!self.editingDesktop || self.dragCloneView != nil) {
            return NO;
        }
    }
    if (gestureRecognizer == self.blankLongPressGesture &&
        self.editingDesktop) {
        return NO;
    }
    UIView *view = touch.view;
    while (view != nil && view != self.view) {
        if ([view isKindOfClass:[LCNPAppIconView class]] ||
            [view isKindOfClass:[UIControl class]] ||
            view == self.searchPillView || view == self.dockView ||
            view == self.tabBarView) {
            return NO;
        }
        view = view.superview;
    }
    return YES;
}

- (void)presentActionSheet:(UIAlertController *)sheet
               sourceView:(UIView *)sourceView
               sourceRect:(CGRect)sourceRect {
    if (self.presentedViewController != nil) {
        return;
    }
    UIPopoverPresentationController *popover = sheet.popoverPresentationController;
    if (popover != nil) {
        popover.sourceView = sourceView ?: self.view;
        popover.sourceRect = CGRectIsEmpty(sourceRect)
            ? CGRectMake(CGRectGetMidX(self.view.bounds),
                         CGRectGetMidY(self.view.bounds), 1.0, 1.0)
            : sourceRect;
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark 长按应用：LC 原生菜单 / 编辑拖动

/// 编辑模式长按图标直接拖（同原生抖动模式）；非编辑长按走 LC 原生菜单。
- (void)handleIconLongPress:(LCNPAppIconView *)iconView
                 recognizer:(UIGestureRecognizer *)recognizer {
    @try {
        if (iconView == nil || iconView.app == nil || self.launching) {
            return;
        }
        CGPoint point = [recognizer locationInView:self.view];
        if (recognizer.state == UIGestureRecognizerStateBegan) {
            if (!self.editingDesktop) {
                [self enterEditMode];
            }
            if (!iconView.isDockIcon) {
                [self beginDragForIconView:iconView atPoint:point];
            }
            return;
        }
        if (!self.editingDesktop || iconView.isDockIcon) {
            return;
        }
        if (recognizer.state == UIGestureRecognizerStateBegan) {
            [self beginDragForIconView:iconView atPoint:point];
        } else if (recognizer.state == UIGestureRecognizerStateChanged) {
            [self updateDragAtPoint:point];
        } else if (recognizer.state == UIGestureRecognizerStateEnded ||
                   recognizer.state == UIGestureRecognizerStateCancelled ||
                   recognizer.state == UIGestureRecognizerStateFailed) {
            [self endDragAtPoint:point
                       cancelled:recognizer.state !=
                                   UIGestureRecognizerStateEnded];
        }
    } @catch (NSException *exception) {
        [self cancelDrag];
    }
}

/// LC 原生长按菜单复刻（对照 lc-src LCAppBannerViewController.makeContextMenu）：
/// 容器（多容器时内嵌单选）/ 打开数据文件夹 / 多任务⇄启动 /
/// 添加到主屏幕（复制启动链接、保存App图标、创建AppClip）/ 设置 / 卸载。
/// 系统 UIContextMenu 样式与 LC 本体一致；功能走 LC 数据与入口，防御性。
- (UIMenu *)lcNativeMenuForIconView:(LCNPAppIconView *)iconView {
    LCNPAppModel *app = iconView.app;
    if (app == nil || self.launching || self.editingDesktop) {
        return nil;
    }
    @try {
        __weak typeof(self) weakSelf = self;
        BOOL isShared = !app.isFromPrivateDirectory;
        NSString *selectedContainer =
            [LCNPEnv selectedContainerFolderNameForApp:app];
        NSMutableArray<UIMenuElement *> *children = [NSMutableArray array];

        // 运行中额外给关闭应用（LC 菜单没有，但桌面需要；放最前面单独一组）。
        if ([[LCNPGuestManager sharedManager] isGuestRunningForApp:app]) {
            UIAction *close = [UIAction
                actionWithTitle:@"关闭应用"
                          image:[UIImage systemImageNamed:@"xmark.circle"]
                     identifier:nil
                        handler:^(UIAction *action) {
                [weakSelf closeRunningApp:app];
            }];
            close.attributes = UIMenuElementAttributesDestructive;
            [children addObject:[UIMenu menuWithTitle:@""
                                                image:nil
                                           identifier:nil
                                              options:UIMenuOptionsDisplayInline
                                             children:@[close]]];
        }

        // 1. 容器单选（多容器时）。
        NSArray<NSDictionary *> *containers = [LCNPEnv containersForApp:app];
        if (containers.count > 1) {
            NSMutableArray<UIMenuElement *> *containerActions =
                [NSMutableArray array];
            for (NSDictionary *container in containers) {
                NSString *folder = container[@"folderName"];
                UIAction *action = [UIAction
                    actionWithTitle:container[@"name"]
                              image:nil
                         identifier:nil
                            handler:^(UIAction *uiAction) {
                    [LCNPEnv setSelectedContainerFolderName:folder forApp:app];
                }];
                action.state = [folder isEqualToString:selectedContainer]
                    ? UIMenuElementStateOn : UIMenuElementStateOff;
                [containerActions addObject:action];
            }
            [children addObject:[UIMenu menuWithTitle:@"Containers"
                                                image:nil
                                           identifier:nil
                                              options:UIMenuOptionsDisplayInline
                                             children:containerActions]];
        }

        // 2. 主菜单组（标题为应用文件夹名，同 LC relativeBundlePath）。
        NSMutableArray<UIMenuElement *> *section = [NSMutableArray array];
        if (!isShared && selectedContainer.length > 0) {
            [section addObject:[UIAction
                actionWithTitle:@"打开数据文件夹"
                          image:[UIImage systemImageNamed:@"folder"]
                     identifier:nil
                        handler:^(UIAction *action) {
                [weakSelf openDataFolderForApp:app
                                     container:selectedContainer];
            }]];
        }
        BOOL multitask = [self shouldLaunchInMultitaskForApp:app];
        [section addObject:[UIAction
            actionWithTitle:multitask ? @"启动" : @"多任务"
                      image:[UIImage systemImageNamed:
                                 multitask ? @"play.fill"
                                           : @"macwindow.badge.plus"]
                 identifier:nil
                    handler:^(UIAction *action) {
            [weakSelf launchApp:app
                      iconView:iconView
             oppositeMultitask:multitask];
        }]];
        UIMenu *homeScreenMenu = [UIMenu
            menuWithTitle:@"添加到主屏幕"
                    image:[UIImage systemImageNamed:@"plus.app"]
               identifier:nil
                  options:0
                 children:@[
            [UIAction actionWithTitle:@"复制启动链接"
                                image:[UIImage systemImageNamed:@"link"]
                           identifier:nil
                              handler:^(UIAction *action) {
                [weakSelf copyLaunchURLForApp:app
                                    container:selectedContainer];
            }],
            [UIAction actionWithTitle:@"保存App图标"
                                image:[UIImage systemImageNamed:
                                           @"square.and.arrow.down"]
                           identifier:nil
                              handler:^(UIAction *action) {
                [weakSelf saveIconForApp:app iconView:iconView];
            }],
            [UIAction actionWithTitle:@"创建AppClip"
                                image:[UIImage systemImageNamed:@"appclip"]
                           identifier:nil
                              handler:^(UIAction *action) {
                [weakSelf showMessage:
                    @"创建AppClip 请回 LC 原生界面长按应用操作"];
            }],
        ]];
        [section addObject:homeScreenMenu];
        [section addObject:[UIAction
            actionWithTitle:@"设置"
                      image:[UIImage systemImageNamed:@"gear"]
                 identifier:nil
                    handler:^(UIAction *action) {
            [weakSelf presentAppSettingsForApp:app];
        }]];
        if (!isShared) {
            UIAction *uninstall = [UIAction
                actionWithTitle:@"卸载"
                          image:[UIImage systemImageNamed:@"trash"]
                     identifier:nil
                        handler:^(UIAction *action) {
                [weakSelf confirmUninstallApp:app];
            }];
            uninstall.attributes = UIMenuElementAttributesDestructive;
            [section addObject:uninstall];
        }
        [children addObject:[UIMenu menuWithTitle:app.folderName ?: @""
                                            image:nil
                                       identifier:nil
                                          options:UIMenuOptionsDisplayInline
                                         children:section]];
        return [UIMenu menuWithTitle:@"" children:children];
    } @catch (NSException *exception) {
        return nil;
    }
}

- (BOOL)shouldLaunchInMultitaskForApp:(LCNPAppModel *)app {
    @try {
        NSInteger specified = [[LCNPEnv appInfoDictionaryForApp:app]
            [@"MultitaskSpecified"] integerValue];
        if (specified == 2) {
            return YES; // MultitaskSpecifiedYes
        }
        if (specified == 1) {
            return NO; // MultitaskSpecifiedNo
        }
        return [[NSUserDefaults standardUserDefaults]
            boolForKey:@"LCLaunchInMultitaskMode"];
    } @catch (NSException *exception) {
        return NO;
    }
}

- (void)closeRunningApp:(LCNPAppModel *)app {
    CGRect frame = [self iconFrameForApp:app];
    BOOL handled = [[LCNPGuestManager sharedManager]
        closeGuestForApp:app
               iconFrame:frame
              completion:^{
        [[LCNPDesktopManager sharedManager] refreshApps];
    }];
    if (!handled) {
        [self showMessage:@"没有找到运行中的应用窗口"];
    }
}

- (void)openDataFolderForApp:(LCNPAppModel *)app
                   container:(NSString *)containerFolder {
    @try {
        NSString *documents = [NSSearchPathForDirectoriesInDomains(
            NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSString *path = [documents stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Data/Application/%@", containerFolder]];
        NSURL *url = [NSURL URLWithString:
            [NSString stringWithFormat:@"shareddocuments://%@", path]];
        if (url == nil) {
            [self showMessage:@"数据文件夹未创建"];
            return;
        }
        [[UIApplication sharedApplication] openURL:url
                                           options:@{}
                                 completionHandler:^(BOOL success) {
            if (!success) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self showMessage:@"数据文件夹未创建"];
                });
            }
        }];
    } @catch (NSException *exception) {
        [self showMessage:@"打开数据文件夹失败"];
    }
}

/// 多任务⇄启动：临时写 MultitaskSpecified 再走启动链接，几秒后恢复原值。
- (void)launchApp:(LCNPAppModel *)app
         iconView:(LCNPAppIconView *)iconView
oppositeMultitask:(BOOL)currentlyMultitask {
    @try {
        NSDictionary *info = [LCNPEnv appInfoDictionaryForApp:app];
        id original = info[@"MultitaskSpecified"];
        NSNumber *temporary = currentlyMultitask ? @1 : @2;
        BOOL wrote = [LCNPEnv setAppInfoValue:temporary
                                       forKey:@"MultitaskSpecified"
                                          app:app];
        [self handleIconTap:iconView];
        if (wrote) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(5.0 * NSEC_PER_SEC)),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                [LCNPEnv setAppInfoValue:original
                                  forKey:@"MultitaskSpecified"
                                     app:app];
            });
        }
    } @catch (NSException *exception) {
        [self handleIconTap:iconView];
    }
}

- (void)copyLaunchURLForApp:(LCNPAppModel *)app
                  container:(NSString *)containerFolder {
    NSString *scheme = [LCNPEnv currentAppURLScheme] ?: @"livecontainer";
    NSMutableString *url = [NSMutableString stringWithFormat:
        @"%@://livecontainer-launch?bundle-name=%@", scheme, app.folderName];
    if (containerFolder.length > 0) {
        [url appendFormat:@"&container-folder-name=%@", containerFolder];
    }
    [UIPasteboard generalPasteboard].string = url;
    [self showMessage:@"启动链接已复制"];
}

- (void)saveIconForApp:(LCNPAppModel *)app
              iconView:(LCNPAppIconView *)iconView {
    @try {
        UIImage *icon = [app iconImage] ?: [iconView currentIconImage];
        if (icon == nil || self.presentedViewController != nil) {
            [self showMessage:@"图标还没加载好，稍后再试"];
            return;
        }
        UIActivityViewController *share =
            [[UIActivityViewController alloc]
                initWithActivityItems:@[icon] applicationActivities:nil];
        share.popoverPresentationController.sourceView = iconView;
        share.popoverPresentationController.sourceRect = iconView.bounds;
        [self presentViewController:share animated:YES completion:nil];
    } @catch (NSException *exception) {
        [self showMessage:@"保存图标失败"];
    }
}

- (void)confirmUninstallApp:(LCNPAppModel *)app {
    if (self.presentedViewController != nil) {
        return;
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"确认卸载"
                         message:[NSString stringWithFormat:
                             @"你确定要卸载%@吗？", app.displayName ?: @""]
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"卸载"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        [weakSelf confirmDeleteDataForApp:app];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDeleteDataForApp:(LCNPAppModel *)app {
    NSArray<NSDictionary *> *containers = [LCNPEnv containersForApp:app];
    if (containers.count == 0) {
        [self uninstallApp:app deleteData:NO];
        return;
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"删除数据"
                         message:[NSString stringWithFormat:
                             @"你希望删除%@的数据吗？你可以保留以便以后使用",
                             app.displayName ?: @""]
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"删除"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        [weakSelf uninstallApp:app deleteData:YES];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"否"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        [weakSelf uninstallApp:app deleteData:NO];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)uninstallApp:(LCNPAppModel *)app deleteData:(BOOL)deleteData {
    @try {
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSError *error = nil;
        if (app.appURL == nil ||
            ![fileManager removeItemAtURL:app.appURL error:&error]) {
            [self showMessage:error.localizedDescription.length > 0
                ? error.localizedDescription : @"卸载失败"];
            return;
        }
        if (deleteData) {
            NSString *documents = [NSSearchPathForDirectoriesInDomains(
                NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
            for (NSDictionary *container in [LCNPEnv containersForApp:app]) {
                NSString *path = [documents stringByAppendingPathComponent:
                    [NSString stringWithFormat:@"Data/Application/%@",
                        container[@"folderName"]]];
                [fileManager removeItemAtPath:path error:NULL];
            }
            // 钥匙串清理走 LC 私有 removeAppKeychain，这里不硬调，残留无害。
        }
        NSMutableArray<LCNPAppModel *> *apps =
            [NSMutableArray arrayWithArray:self.apps];
        [apps removeObject:app];
        self.apps = apps;
        [self rebuildGridAndDock];
        [[LCNPDesktopManager sharedManager] refreshApps];
    } @catch (NSException *exception) {
        [self showMessage:@"卸载失败"];
    }
}

#pragma mark 应用设置（LC 设置页复刻，走 LCAppInfo 数据）

- (void)presentAppSettingsForApp:(LCNPAppModel *)app {
    if (self.presentedViewController != nil) {
        return;
    }
    LCNPAppSettingsViewController *settings =
        [[LCNPAppSettingsViewController alloc] initWithApp:app];
    __weak typeof(self) weakSelf = self;
    settings.onChanged = ^{
        [[LCNPDesktopManager sharedManager] refreshApps];
        [weakSelf rebuildGridAndDock];
    };
    UINavigationController *navigation =
        [[UINavigationController alloc] initWithRootViewController:settings];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:navigation animated:YES completion:nil];
}


- (UIButton *)makeEditPillButtonWithTitle:(NSString *)title
                                   action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.titleLabel.font =
        [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.22];
    button.layer.cornerRadius = 16.0;
    button.layer.borderWidth = 0.5;
    button.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    [button addTarget:self
               action:action
     forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)handleEditSettingsTap {
    [self exitEditMode];
    [self selectTab:3];
}

- (void)handleEditNativeTap {
    [self exitEditMode];
    [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
}

- (void)enterEditMode {
    if (self.editingDesktop || self.launching) {
        return;
    }
    @try {
        self.editingDesktop = YES;
        // 首次进编辑就把当前顺序冻成自定义排序，之后新应用追加末尾。
        if (LCNPCustomOrderFolderNames().count == 0) {
            LCNPSaveCustomOrder(self.apps);
        }
        if (@available(iOS 10.0, *)) {
            UIImpactFeedbackGenerator *feedback =
                [[UIImpactFeedbackGenerator alloc]
                    initWithStyle:UIImpactFeedbackStyleLight];
            [feedback impactOccurred];
        }
        for (LCNPAppIconView *iconView in self.pageIconViews) {
            iconView.editing = YES;
        }
        for (LCNPAppIconView *iconView in self.dockIconViews) {
            iconView.editing = YES;
        }
        // 右上角「完成」玻璃胶囊，同 iOS 原生。
        if (self.editDoneButton == nil) {
            UIButton *done = [UIButton buttonWithType:UIButtonTypeCustom];
            [done setTitle:@"完成" forState:UIControlStateNormal];
            [done setTitleColor:[UIColor whiteColor]
                       forState:UIControlStateNormal];
            done.titleLabel.font =
                [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
            done.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.22];
            done.layer.cornerRadius = 16.0;
            done.layer.borderWidth = 0.5;
            done.layer.borderColor =
                [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
            [done addTarget:self
                     action:@selector(exitEditMode)
           forControlEvents:UIControlEventTouchUpInside];
            self.editDoneButton = done;
        }
        // 顶部左侧逃生入口：插件设置 / 回 LC（原长按空白菜单挪到这里）。
        if (self.editSettingsButton == nil) {
            self.editSettingsButton =
                [self makeEditPillButtonWithTitle:@"插件设置"
                                           action:@selector(handleEditSettingsTap)];
            self.editNativeButton =
                [self makeEditPillButtonWithTitle:@"回 LC"
                                           action:@selector(handleEditNativeTap)];
        }
        CGFloat width = CGRectGetWidth(self.view.bounds);
        CGFloat top = self.view.safeAreaInsets.top + 8.0;
        self.editDoneButton.frame = CGRectMake(
            width - 16.0 - 64.0, top, 64.0, 32.0);
        self.editSettingsButton.frame = CGRectMake(16.0, top, 84.0, 32.0);
        self.editNativeButton.frame = CGRectMake(108.0, top, 64.0, 32.0);
        for (UIButton *button in @[self.editDoneButton,
                                   self.editSettingsButton,
                                   self.editNativeButton]) {
            button.alpha = 0.0;
            [self.view addSubview:button];
        }
        [UIView animateWithDuration:0.22 animations:^{
            self.editDoneButton.alpha = 1.0;
            self.editSettingsButton.alpha = 1.0;
            self.editNativeButton.alpha = 1.0;
        }];
    } @catch (NSException *exception) {
        // 进编辑异常不崩，退回普通桌面。
        [self exitEditMode];
    }
}

- (void)exitEditMode {
    if (!self.editingDesktop) {
        return;
    }
    [self cancelDrag];
    self.editingDesktop = NO;
    for (LCNPAppIconView *iconView in self.pageIconViews) {
        iconView.editing = NO;
        iconView.alpha = 1.0;
    }
    for (LCNPAppIconView *iconView in self.dockIconViews) {
        iconView.editing = NO;
    }
    NSArray<UIButton *> *buttons = @[self.editDoneButton ?: [NSNull null],
                                     self.editSettingsButton ?: [NSNull null],
                                     self.editNativeButton ?: [NSNull null]];
    [UIView animateWithDuration:0.18 animations:^{
        for (id button in buttons) {
            if ([button isKindOfClass:[UIButton class]]) {
                [(UIButton *)button setAlpha:0.0];
            }
        }
    } completion:^(BOOL finished) {
        for (id button in buttons) {
            if ([button isKindOfClass:[UIButton class]]) {
                [(UIButton *)button removeFromSuperview];
            }
        }
    }];
    LCNPSaveCustomOrder(self.apps);
    if (self.needsRebuild) {
        self.needsRebuild = NO;
        [self rebuildGridAndDock];
    }
}

- (void)handleMinusTapForIconView:(LCNPAppIconView *)iconView {
    LCNPAppModel *app = iconView.app;
    if (app == nil || self.presentedViewController != nil) {
        return;
    }
    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *feedback =
            [[UIImpactFeedbackGenerator alloc]
                initWithStyle:UIImpactFeedbackStyleLight];
        [feedback impactOccurred];
    }
    NSString *title = [NSString stringWithFormat:@"隐藏「%@」？",
                       app.displayName ?: @"应用"];
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:@"隐藏后桌面不再显示，可在 LC 里取消隐藏。"
                                     preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"隐藏"
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        [weakSelf hideAppFromDesktop:app];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)hideAppFromDesktop:(LCNPAppModel *)app {
    @try {
        if (![LCNPEnv hideApp:app]) {
            [self showMessage:@"隐藏失败，请回 LC 原生界面操作"];
            return;
        }
        NSMutableArray<LCNPAppModel *> *apps =
            [NSMutableArray arrayWithArray:self.apps];
        [apps removeObject:app];
        self.apps = apps;
        // 自定义排序记录保留该应用位置，取消隐藏后回到原位。
        [self rebuildGridAndDock];
    } @catch (NSException *exception) {
        [self showMessage:@"隐藏失败，请回 LC 原生界面操作"];
    }
}

#pragma mark 编辑拖动换位（含跨页边缘翻页）

- (void)handleIconDrag:(LCNPAppIconView *)iconView
            recognizer:(UIGestureRecognizer *)recognizer {
    @try {
        if (!self.editingDesktop || iconView.isDockIcon) {
            return;
        }
        CGPoint point = [recognizer locationInView:self.view];
        if (recognizer.state == UIGestureRecognizerStateBegan) {
            [self beginDragForIconView:iconView atPoint:point];
        } else if (recognizer.state == UIGestureRecognizerStateChanged) {
            [self updateDragAtPoint:point];
        } else if (recognizer.state == UIGestureRecognizerStateEnded ||
                   recognizer.state == UIGestureRecognizerStateCancelled ||
                   recognizer.state == UIGestureRecognizerStateFailed) {
            [self endDragAtPoint:point
                       cancelled:recognizer.state !=
                                   UIGestureRecognizerStateEnded];
        }
    } @catch (NSException *exception) {
        [self cancelDrag];
    }
}

- (void)beginDragForIconView:(LCNPAppIconView *)iconView atPoint:(CGPoint)point {
    if (self.dragCloneView != nil || iconView.app == nil) {
        return;
    }
    // 拖动期间锁住翻页滚动，边缘翻页由插件自己控制。
    self.scrollView.scrollEnabled = NO;
    UIView *clone = [iconView snapshotViewAfterScreenUpdates:NO];
    if (clone == nil) {
        self.scrollView.scrollEnabled = YES;
        return;
    }
    CGRect cellFrame = [iconView convertRect:iconView.bounds toView:self.view];
    clone.frame = cellFrame;
    clone.layer.shadowColor = [UIColor blackColor].CGColor;
    clone.layer.shadowOpacity = 0.35;
    clone.layer.shadowRadius = 16.0;
    clone.layer.shadowOffset = CGSizeMake(0.0, 10.0);
    clone.userInteractionEnabled = NO;
    [self.view addSubview:clone];
    self.dragCloneView = clone;
    self.dragSourceIconView = iconView;
    self.draggingApp = iconView.app;
    self.dragTouchOffset = CGPointMake(point.x - CGRectGetMidX(cellFrame),
                                       point.y - CGRectGetMidY(cellFrame));
    self.lastEdgeFlipTime = 0;
    iconView.alpha = 0.0;
    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *feedback =
            [[UIImpactFeedbackGenerator alloc]
                initWithStyle:UIImpactFeedbackStyleMedium];
        [feedback impactOccurred];
    }
    [UIView animateWithDuration:0.22
                          delay:0.0
         usingSpringWithDamping:0.8
          initialSpringVelocity:0.3
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        clone.transform = CGAffineTransformMakeScale(1.12, 1.12);
        clone.alpha = 0.96;
    } completion:nil];
}

- (NSInteger)dragTargetIndexAtPoint:(CGPoint)point {
    NSInteger columns = MAX(1, self.gridColumns);
    NSInteger rows = MAX(1, self.gridRows);
    CGFloat pageWidth = CGRectGetWidth(self.scrollView.bounds);
    if (pageWidth <= 0 || self.gridCellWidth <= 0 || self.gridCellHeight <= 0) {
        return -1;
    }
    CGFloat contentX = point.x - CGRectGetMinX(self.scrollView.frame) +
        self.scrollView.contentOffset.x;
    CGFloat contentY = point.y - CGRectGetMinY(self.scrollView.frame);
    NSInteger page = (NSInteger)floor(contentX / pageWidth);
    NSInteger pageCount = MAX(1, self.pageControl.numberOfPages);
    page = MAX(0, MIN(page, pageCount - 1));
    CGFloat pageLocalX = contentX - page * pageWidth;
    NSInteger column = (NSInteger)floor(pageLocalX / self.gridCellWidth);
    NSInteger row = (NSInteger)floor(contentY / self.gridCellHeight);
    column = MAX(0, MIN(column, columns - 1));
    row = MAX(0, MIN(row, rows - 1));
    NSInteger index = page * columns * rows + row * columns + column;
    if (self.apps.count == 0) {
        return -1;
    }
    return MAX(0, MIN(index, (NSInteger)self.apps.count - 1));
}

- (CGRect)cellFrameInScrollForIndex:(NSInteger)index {
    NSInteger columns = MAX(1, self.gridColumns);
    NSInteger rows = MAX(1, self.gridRows);
    NSInteger perPage = columns * rows;
    CGFloat pageWidth = CGRectGetWidth(self.scrollView.bounds);
    NSInteger page = perPage > 0 ? index / perPage : 0;
    NSInteger position = perPage > 0 ? index % perPage : 0;
    NSInteger row = position / columns;
    NSInteger column = position % columns;
    return CGRectMake(page * pageWidth + column * self.gridCellWidth,
                      row * self.gridCellHeight,
                      self.gridCellWidth, self.gridCellHeight);
}

/// 换位后其余图标弹簧滑到新位置（不重建格子，抖动相位不重置）。
- (void)layoutPageIconViewsAnimated {
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.32
                          delay:0.0
         usingSpringWithDamping:0.85
          initialSpringVelocity:0.2
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        for (NSInteger index = 0;
             index < (NSInteger)strongSelf.pageIconViews.count; index++) {
            LCNPAppIconView *iconView = strongSelf.pageIconViews[index];
            if (iconView == strongSelf.dragSourceIconView) {
                continue;
            }
            // pageIconViews 顺序与 apps 对应关系在换位时同步维护（见 updateDrag）。
            iconView.frame = [strongSelf cellFrameInScrollForIndex:index];
        }
    } completion:nil];
}

- (void)updateDragAtPoint:(CGPoint)point {
    UIView *clone = self.dragCloneView;
    if (clone == nil || self.draggingApp == nil) {
        return;
    }
    clone.center = CGPointMake(point.x - self.dragTouchOffset.x,
                               point.y - self.dragTouchOffset.y);

    // 拖到左右边缘停留翻页（节流，避免连翻）。
    CGFloat width = CGRectGetWidth(self.view.bounds);
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSInteger pageCount = MAX(1, self.pageControl.numberOfPages);
    if (now - self.lastEdgeFlipTime > 0.65) {
        NSInteger targetPage = self.currentPage;
        if (point.x < 36.0 && self.currentPage > 0) {
            targetPage = self.currentPage - 1;
        } else if (point.x > width - 36.0 &&
                   self.currentPage < pageCount - 1) {
            targetPage = self.currentPage + 1;
        }
        if (targetPage != self.currentPage) {
            self.lastEdgeFlipTime = now;
            self.currentPage = targetPage;
            self.pageControl.currentPage = targetPage;
            [self.scrollView setContentOffset:CGPointMake(
                targetPage * CGRectGetWidth(self.scrollView.bounds), 0.0)
                                     animated:YES];
            [self saveCurrentPage];
            if (@available(iOS 10.0, *)) {
                UISelectionFeedbackGenerator *feedback =
                    [[UISelectionFeedbackGenerator alloc] init];
                [feedback selectionChanged];
            }
        }
    }

#if LCNP_IS_FULL
    // 拖到另一图标中心停留：武装文件夹，期间不换位。
    // 判定点用克隆中心（不是手指点，手指与图标中心有偏移），半径放宽到 36pt，
    // 且接近中心时先停换位，避免目标图标被换位挤走永远对不上。
    CGPoint dragPoint = clone.center;
    self.lastDragPoint = dragPoint;
    LCNPAppIconView *candidate = nil;
    CGFloat bestDistance = 36.0;
    for (LCNPAppIconView *v in self.pageIconViews) {
        if (v == self.dragSourceIconView || v.app == nil) continue;
        CGRect frame = [v convertRect:[v iconImageFrameInBounds] toView:self.view];
        CGPoint center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
        CGFloat distance = hypot(dragPoint.x - center.x, dragPoint.y - center.y);
        if (distance < bestDistance) {
            bestDistance = distance;
            candidate = v;
        }
    }
    if (candidate != nil) {
        if (self.folderCandidateView != candidate) {
            self.folderCandidateView.alpha = 1.0;
            self.folderCandidateView.transform = CGAffineTransformIdentity;
            self.folderCandidateView = candidate;
            self.folderCandidateSince = now;
            self.folderArmed = NO;
            // 手指停住不动时没有 Changed 事件，靠计时器到点武装，
            // 不能只在拖动事件里比时间（旧逻辑停留再久也不触发）。
            __weak typeof(self) weakSelf = self;
            __weak LCNPAppIconView *weakCandidate = candidate;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                LCNPAppIconView *c = weakCandidate;
                if (strongSelf == nil || c == nil ||
                    strongSelf.folderCandidateView != c ||
                    strongSelf.dragCloneView == nil ||
                    strongSelf.draggingApp == nil ||
                    strongSelf.folderArmed) {
                    return;
                }
                CGRect f = [c convertRect:[c iconImageFrameInBounds]
                                   toView:strongSelf.view];
                CGPoint ctr = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
                CGPoint last = strongSelf.lastDragPoint;
                if (hypot(last.x - ctr.x, last.y - ctr.y) > 44.0) {
                    return;
                }
                strongSelf.folderArmed = YES;
                c.alpha = 0.75;
                c.transform = CGAffineTransformMakeScale(1.18, 1.18);
                if (@available(iOS 10.0, *)) {
                    [[[UIImpactFeedbackGenerator alloc]
                        initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
                }
            });
        } else if (now - self.folderCandidateSince > 0.45 && !self.folderArmed) {
            self.folderArmed = YES;
            candidate.alpha = 0.75;
            candidate.transform = CGAffineTransformMakeScale(1.18, 1.18);
            if (@available(iOS 10.0, *)) {
                [[[UIImpactFeedbackGenerator alloc]
                    initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
            }
        }
        return;
    }
    if (self.folderCandidateView != nil && !self.folderArmed) {
        self.folderCandidateView.alpha = 1.0;
        self.folderCandidateView.transform = CGAffineTransformIdentity;
        self.folderCandidateView = nil;
    }
    // 已武装时小幅移出不取消，松手时再按距离判定（见 endDrag）。
#endif
#if LCNP_IS_FULL
    NSInteger targetIndex = [self dragTargetIndexAtPoint:clone.center];
#else
    NSInteger targetIndex = [self dragTargetIndexAtPoint:point];
#endif
    NSInteger currentIndex = (NSInteger)[self.apps indexOfObject:self.draggingApp];
    if (targetIndex < 0 || currentIndex == NSNotFound ||
        targetIndex == currentIndex) {
        return;
    }
    NSMutableArray<LCNPAppModel *> *apps =
        [NSMutableArray arrayWithArray:self.apps];
    LCNPAppModel *moving = apps[currentIndex];
    [apps removeObjectAtIndex:(NSUInteger)currentIndex];
    [apps insertObject:moving atIndex:(NSUInteger)targetIndex];
    self.apps = apps;
    // pageIconViews 与 apps 同步换位，动画布局才对得上。
    if (currentIndex < (NSInteger)self.pageIconViews.count &&
        targetIndex < (NSInteger)self.pageIconViews.count) {
        LCNPAppIconView *movingView = self.pageIconViews[currentIndex];
        [self.pageIconViews removeObjectAtIndex:(NSUInteger)currentIndex];
        [self.pageIconViews insertObject:movingView
                                 atIndex:(NSUInteger)targetIndex];
    }
    LCNPSaveCustomOrder(self.apps);
    [self layoutPageIconViewsAnimated];
    if (@available(iOS 10.0, *)) {
        UISelectionFeedbackGenerator *feedback =
            [[UISelectionFeedbackGenerator alloc] init];
        [feedback selectionChanged];
    }
}

- (void)endDragAtPoint:(CGPoint)point cancelled:(BOOL)cancelled {
#if LCNP_IS_FULL
    BOOL armedInRange = NO;
    if (self.folderArmed && self.folderCandidateView != nil) {
        CGRect f = [self.folderCandidateView
            convertRect:[self.folderCandidateView iconImageFrameInBounds]
                 toView:self.view];
        CGPoint ctr = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
        CGPoint last = self.dragCloneView != nil
            ? self.dragCloneView.center : point;
        armedInRange = hypot(last.x - ctr.x, last.y - ctr.y) <= 52.0;
    }
    if (!cancelled && armedInRange && self.folderCandidateView.app != nil &&
        self.draggingApp != nil) {
        LCNPAppModel *target = self.folderCandidateView.app;
        LCNPAppModel *moving = self.draggingApp;
        self.folderCandidateView.alpha = 1.0;
        self.folderCandidateView.transform = CGAffineTransformIdentity;
        self.folderCandidateView = nil;
        self.folderArmed = NO;
        [self cancelDrag];
        NSMutableDictionary *map = [NSMutableDictionary
            dictionaryWithDictionary:[self folderMap]];
        // 移动应用若已在别的文件夹先摘出；目标已有文件夹则并入。
        for (NSString *key in [map allKeys]) {
            NSMutableArray *names = [NSMutableArray arrayWithArray:map[key]];
            if ([names containsObject:moving.folderName] &&
                ![key isEqualToString:target.folderName]) {
                [names removeObject:moving.folderName];
                if (names.count > 1) map[key] = names;
                else [map removeObjectForKey:key];
            }
        }
        NSMutableArray *members = [NSMutableArray
            arrayWithArray:map[target.folderName] ?: @[target.folderName]];
        if (![members containsObject:moving.folderName]) {
            [members addObject:moving.folderName];
        }
        map[target.folderName] = members;
        [self saveFolderMap:map];
        [self applyApps:self.allApps ?: self.apps];
        return;
    }
    if (self.folderCandidateView != nil) {
        self.folderCandidateView.alpha = 1.0;
        self.folderCandidateView.transform = CGAffineTransformIdentity;
        self.folderCandidateView = nil;
        self.folderArmed = NO;
    }
#endif
    UIView *clone = self.dragCloneView;
    LCNPAppIconView *source = self.dragSourceIconView;
    if (clone == nil) {
        return;
    }
    self.dragCloneView = nil;
    self.dragSourceIconView = nil;
    self.draggingApp = nil;
    self.scrollView.scrollEnabled = YES;

    NSInteger index = source != nil
        ? (NSInteger)[self.pageIconViews indexOfObject:source] : NSNotFound;
    CGRect targetFrame = clone.frame;
    if (index != NSNotFound) {
        CGRect cellFrame = [self cellFrameInScrollForIndex:index];
        targetFrame = [self.scrollView convertRect:cellFrame toView:self.view];
    }
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.30
                          delay:0.0
         usingSpringWithDamping:0.85
          initialSpringVelocity:0.2
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        clone.transform = CGAffineTransformIdentity;
        clone.frame = targetFrame;
        clone.alpha = 1.0;
    } completion:^(BOOL finished) {
        [clone removeFromSuperview];
        source.alpha = 1.0;
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf != nil && strongSelf.needsRebuild) {
            strongSelf.needsRebuild = NO;
            [strongSelf rebuildGridAndDock];
        }
    }];
    LCNPSaveCustomOrder(self.apps);
}

- (void)cancelDrag {
    UIView *clone = self.dragCloneView;
    LCNPAppIconView *source = self.dragSourceIconView;
    self.dragCloneView = nil;
    self.dragSourceIconView = nil;
    self.draggingApp = nil;
    self.scrollView.scrollEnabled = YES;
    [clone removeFromSuperview];
    source.alpha = 1.0;
#if LCNP_IS_FULL
    self.folderCandidateView.alpha = 1.0;
    self.folderCandidateView.transform = CGAffineTransformIdentity;
    self.folderCandidateView = nil;
    self.folderArmed = NO;
#endif
}

/// 长按桌面空白处进抖动编辑模式（同 iOS 原生）。
/// 原长按空白菜单的「插件设置 / 回 LC 原生」挪到编辑模式顶部胶囊 + 设置页。
- (void)handleBlankLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan || self.launching ||
        self.selectedTab != 0 || !self.searchOverlayView.hidden ||
        self.editingDesktop) {
        return;
    }
    [self enterEditMode];
}

- (void)showMessage:(NSString *)message {
    [self showMessage:message attempt:0];
}

- (void)showMessage:(NSString *)message attempt:(NSInteger)attempt {
    if (self.presentedViewController != nil) {
        // 长按菜单等 sheet 还在消失动画中时提示会被吞，延迟重试几次再放弃。
        if (attempt < 4) {
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.35 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [weakSelf showMessage:message attempt:attempt + 1];
            });
        }
        return;
    }
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:LCNPDisplayName
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark 进应用放大动画

- (void)handleIconTap:(LCNPAppIconView *)iconView {
    @try {
        if (iconView.app == nil || self.editingDesktop) {
            return;
        }
#if LCNP_IS_FULL
        if (iconView.app.folderMemberNames.count > 1) {
            [self openFolderForIconView:iconView];
            return;
        }
#endif
        CGRect frame = [self frameInWindowForIconView:iconView];
        if (CGRectIsEmpty(frame)) {
            frame = [iconView convertRect:[iconView iconImageFrameInBounds] toView:nil];
        }
        [self launchApp:iconView.app fromRect:frame];
    } @catch (NSException *exception) {
        // 点图标异常绝不带崩宿主，复位启动状态回桌面。
        [self resetLaunchVisualsAnimated:YES];
        [[LCNPDesktopManager sharedManager] reclaimKeyWindow];
    }
}

- (void)launchApp:(LCNPAppModel *)app fromRect:(CGRect)iconFrame {
    if (app == nil || self.launching) {
        return;
    }
    [self exitEditMode];
    if (CGRectIsEmpty(iconFrame)) {
        iconFrame = [self iconFrameForApp:app];
    }
    if (CGRectIsEmpty(iconFrame)) {
        CGRect dockFrame = [self dockFrameInWindow];
        iconFrame = CGRectMake(CGRectGetMidX(dockFrame) - 30.0,
                               CGRectGetMidY(dockFrame) - 30.0, 60.0, 60.0);
    }

    // 降级隐藏保活的客体直接放大恢复，不重新 launch。
    if ([[LCNPGuestManager sharedManager] restoreHiddenGuestForApp:app
                                                          iconFrame:iconFrame]) {
        [[LCNPDesktopManager sharedManager] noteAppLaunched:app];
        [self saveCurrentPage];
        return;
    }

    if ([LCNPEnv launchURLForFolderName:app.folderName] == nil) {
        [self showMessage:@"启动失败，请回 LC 原生界面重试"];
        return;
    }

    UIWindow *window = self.view.window;
    if (window == nil) {
        [self showMessage:@"启动失败，请回 LC 原生界面重试"];
        return;
    }

    if (![LCNPSettings launchAnimationEnabled]) {
        // 进应用动画关掉：不做放大克隆，直接启动（仍先把 key 还给 LC 原生窗口）。
        [self saveCurrentPage];
        [[LCNPDesktopManager sharedManager] resignKeyToNativeWindow];
        __weak typeof(self) weakSelf = self;
        [LCNPEnv launchAppWithFolderName:app.folderName
                              completion:^(BOOL success) {
            if (success) {
                [[LCNPDesktopManager sharedManager] noteAppLaunched:app];
            } else {
                [[LCNPDesktopManager sharedManager] reclaimKeyWindow];
                [weakSelf showMessage:@"启动失败，请回 LC 原生界面重试"];
            }
        }];
        return;
    }

    self.launching = YES;
    self.launchToken += 1;
    NSUInteger token = self.launchToken;
    [self saveCurrentPage];

    // 3 秒兜底从点图标启动动画开始计时（面容锁拦截、openURL completion 不回等情况
    // 都能恢复桌面，不卡在放大画面）；客体正常出现时会先复位并递增 token，兜底自动失效。
    __weak typeof(self) weakSelfForFallback = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelfForFallback) fallbackSelf = weakSelfForFallback;
        if (fallbackSelf == nil || fallbackSelf.launchToken != token) {
            return;
        }
        [fallbackSelf resetLaunchVisualsAnimated:
            [[LCNPDesktopManager sharedManager] isDesktopVisible]];
    });

    // iOS 原生打开动画：不是把图标图片线性放大，而是图标位置的圆角矩形
    // 以弹簧曲线展开到全屏；图标图在展开初期快速淡出，露出应用主色底
    // （无启动快照时的兜底），桌面壁纸与图标同步轻微放大+淡出，
    // 圆角从图标圆角渐变到屏幕圆角。
    [self.launchCloneView removeFromSuperview];
    UIView *clone = [[UIView alloc] initWithFrame:iconFrame];
    clone.backgroundColor = LCNPLaunchBackgroundColor([app iconImage]);
    clone.clipsToBounds = YES;
    clone.layer.cornerRadius = 13.2;
    clone.userInteractionEnabled = NO;
    UIImageView *cloneIcon = [[UIImageView alloc] initWithFrame:clone.bounds];
    cloneIcon.image = [app iconImage];
    cloneIcon.contentMode = UIViewContentModeScaleAspectFill;
    cloneIcon.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                 UIViewAutoresizingFlexibleHeight;
    cloneIcon.tag = 2001;
    [clone addSubview:cloneIcon];
    [window addSubview:clone];
    self.launchCloneView = clone;

    // 图标图初期快速淡出（不跟着矩形一起放大到全屏）。
    [UIView animateWithDuration:0.18
                          delay:0.02
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        cloneIcon.alpha = 0.0;
        cloneIcon.transform = CGAffineTransformMakeScale(1.35, 1.35);
    } completion:nil];

    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.45
                          delay:0.0
         usingSpringWithDamping:0.86
          initialSpringVelocity:0.15
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        clone.frame = window.bounds;
        clone.layer.cornerRadius = 48.0;
        weakSelf.contentView.transform = CGAffineTransformMakeScale(1.06, 1.06);
        weakSelf.contentView.alpha = 0.0;
        weakSelf.tabBarView.transform = CGAffineTransformMakeScale(1.05, 1.05);
        weakSelf.tabBarView.alpha = 0.0;
        weakSelf.wallpaperView.transform = CGAffineTransformMakeScale(1.04, 1.04);
    } completion:^(BOOL finished) {
        __strong typeof(weakSelf) animationSelf = weakSelf;
        if (animationSelf == nil || animationSelf.launchToken != token) {
            return;
        }
        if (!finished) {
            // 动画被打断就不要照常 launch，复位 launching 并移除克隆图、恢复桌面画面。
            [animationSelf resetLaunchVisualsAnimated:YES];
            return;
        }
        // 启动前把 key window 还给 LC 原生窗口：LC 多任务启动取
        // keyWindow.rootViewController 当客体父 VC，桌面是 key window 时
        // 客体会挂到桌面 VC 下（视图却在 LC 的 hosting 层），容器不一致闪退。
        // 桌面窗口层级更高仍盖在上面，放大动画不受影响。
        [[LCNPDesktopManager sharedManager] resignKeyToNativeWindow];
        [LCNPEnv launchAppWithFolderName:app.folderName
                              completion:^(BOOL success) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf.launchToken != token) {
                return;
            }
            if (!success) {
                [[LCNPDesktopManager sharedManager] reclaimKeyWindow];
                [strongSelf reverseLaunchAnimationToRect:iconFrame];
                [strongSelf showMessage:@"启动失败，请回 LC 原生界面重试"];
                return;
            }
            // 成功只记最近打开；3 秒兜底已在启动动画开始时挂好，这里不再重复挂。
            [[LCNPDesktopManager sharedManager] noteAppLaunched:app];
        }];
    }];
}

- (void)reverseLaunchAnimationToRect:(CGRect)iconFrame {
    UIView *clone = self.launchCloneView;
    UIView *cloneIcon = [clone viewWithTag:2001];
    [UIView animateWithDuration:0.18
                          delay:0.20
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        cloneIcon.alpha = 1.0;
        cloneIcon.transform = CGAffineTransformIdentity;
    } completion:nil];
    __weak typeof(self) weakSelf = self;
    // 反向同款：圆角矩形弹簧缩回图标位置，图标图在末段淡回，桌面同步恢复。
    [UIView animateWithDuration:0.42
                          delay:0.0
         usingSpringWithDamping:0.86
          initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        clone.frame = iconFrame;
        clone.layer.cornerRadius = 13.2;
        weakSelf.contentView.transform = CGAffineTransformIdentity;
        weakSelf.contentView.alpha = 1.0;
        weakSelf.tabBarView.transform = CGAffineTransformIdentity;
        weakSelf.tabBarView.alpha = 1.0;
        weakSelf.wallpaperView.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [clone removeFromSuperview];
        if (strongSelf != nil && strongSelf.launchCloneView == clone) {
            strongSelf.launchCloneView = nil;
        }
        strongSelf.launching = NO;
    }];
}

- (void)resetLaunchVisualsAnimated:(BOOL)animated {
    self.launchToken += 1;
    UIView *clone = self.launchCloneView;
    self.launchCloneView = nil;
    self.launching = NO;
    if (!animated) {
        [clone removeFromSuperview];
        self.contentView.transform = CGAffineTransformIdentity;
        self.contentView.alpha = 1.0;
        self.tabBarView.transform = CGAffineTransformIdentity;
        self.tabBarView.alpha = 1.0;
        self.wallpaperView.transform = CGAffineTransformIdentity;
        return;
    }
    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.30
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        clone.alpha = 0.0;
        weakSelf.contentView.transform = CGAffineTransformIdentity;
        weakSelf.contentView.alpha = 1.0;
        weakSelf.tabBarView.transform = CGAffineTransformIdentity;
        weakSelf.tabBarView.alpha = 1.0;
        weakSelf.wallpaperView.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        [clone removeFromSuperview];
    }];
}

#pragma mark 搜索

- (void)setupSearchOverlay {
    UIBlurEffect *blur =
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    UIVisualEffectView *overlay = [[UIVisualEffectView alloc] initWithEffect:blur];
    overlay.hidden = YES;
    overlay.alpha = 0.0;
    [self.view addSubview:overlay];
    self.searchOverlayView = overlay;

    self.searchTextField = [[UITextField alloc] initWithFrame:CGRectZero];
    self.searchTextField.placeholder = @"搜索应用";
    self.searchTextField.font = [UIFont systemFontOfSize:16.0];
    self.searchTextField.textColor = [UIColor whiteColor];
    self.searchTextField.tintColor = [UIColor whiteColor];
    self.searchTextField.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.16];
    self.searchTextField.layer.cornerRadius = 10.0;
    self.searchTextField.clipsToBounds = YES;
    self.searchTextField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 1)];
    self.searchTextField.leftViewMode = UITextFieldViewModeAlways;
    self.searchTextField.returnKeyType = UIReturnKeySearch;
    self.searchTextField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchTextField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchTextField.delegate = self;
    [self.searchTextField addTarget:self
                             action:@selector(handleSearchTextChanged:)
                   forControlEvents:UIControlEventEditingChanged];
    [overlay.contentView addSubview:self.searchTextField];

    self.searchCancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.searchCancelButton setTitle:@"取消" forState:UIControlStateNormal];
    [self.searchCancelButton setTitleColor:[UIColor whiteColor]
                                  forState:UIControlStateNormal];
    self.searchCancelButton.titleLabel.font = [UIFont systemFontOfSize:16.0];
    [self.searchCancelButton addTarget:self
                                action:@selector(hideSearchOverlay)
                      forControlEvents:UIControlEventTouchUpInside];
    [overlay.contentView addSubview:self.searchCancelButton];

    self.searchTableView = [[UITableView alloc] initWithFrame:CGRectZero
                                                        style:UITableViewStylePlain];
    self.searchTableView.backgroundColor = [UIColor clearColor];
    self.searchTableView.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.16];
    self.searchTableView.dataSource = self;
    self.searchTableView.delegate = self;
    self.searchTableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.searchTableView registerClass:[UITableViewCell class]
                 forCellReuseIdentifier:@"LCNPSearchCell"];
    [overlay.contentView addSubview:self.searchTableView];
}

- (void)layoutSearchOverlay {
    if (self.searchOverlayView == nil) {
        return;
    }
    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat top = safe.top + 12.0;
    CGFloat cancelWidth = 56.0;
    self.searchTextField.frame = CGRectMake(16.0, top,
                                            width - 16.0 - cancelWidth - 8.0, 38.0);
    self.searchCancelButton.frame = CGRectMake(width - cancelWidth - 8.0, top,
                                               cancelWidth, 38.0);
    CGFloat tableY = top + 50.0;
    self.searchTableView.frame = CGRectMake(0.0, tableY, width,
                                            CGRectGetHeight(bounds) - tableY);
}

- (void)handleSearchPillTap {
    if (self.launching) {
        return;
    }
    self.searchTextField.text = @"";
    [self refreshSearchResults];
    self.searchOverlayView.hidden = NO;
    [self.view bringSubviewToFront:self.searchOverlayView];
    [UIView animateWithDuration:0.25 animations:^{
        self.searchOverlayView.alpha = 1.0;
    }];
    [self.searchTextField becomeFirstResponder];
}

- (void)hideSearchOverlay {
    [self.searchTextField resignFirstResponder];
    [UIView animateWithDuration:0.22 animations:^{
        self.searchOverlayView.alpha = 0.0;
    } completion:^(BOOL finished) {
        self.searchOverlayView.hidden = YES;
    }];
}

- (void)handleSearchTextChanged:(UITextField *)sender {
    [self refreshSearchResults];
}

- (void)refreshSearchResults {
    NSString *query = [self.searchTextField.text
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (query.length == 0) {
        self.searchResults = self.apps;
    } else {
        NSMutableArray<LCNPAppModel *> *matches = [NSMutableArray array];
        for (LCNPAppModel *app in self.apps) {
            if (app.displayName.length == 0) {
                continue;
            }
            NSRange range = [app.displayName rangeOfString:query
                                                   options:NSCaseInsensitiveSearch];
            if (range.location != NSNotFound) {
                [matches addObject:app];
            }
        }
        self.searchResults = matches;
    }
    [self.searchTableView reloadData];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.searchResults.count;
}

- (CGFloat)tableView:(UITableView *)tableView
heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 56.0;
}

- (UIImage *)thumbnailForApp:(LCNPAppModel *)app {
    if (app == nil) {
        return nil;
    }
    UIImage *cached = app.folderName.length > 0
        ? self.thumbnailCache[app.folderName] : nil;
    if (cached != nil) {
        return cached;
    }
    CGSize size = CGSizeMake(40.0, 40.0);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *icon = [app iconImage] ?: [app placeholderIconImage];
    UIImage *thumbnail = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        CGRect rect = CGRectMake(0.0, 0.0, size.width, size.height);
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect
                                                        cornerRadius:9.0];
        [path addClip];
        [icon drawInRect:rect];
    }];
    if (thumbnail != nil && app.folderName.length > 0) {
        self.thumbnailCache[app.folderName] = thumbnail;
    }
    return thumbnail;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell =
        [tableView dequeueReusableCellWithIdentifier:@"LCNPSearchCell"
                                        forIndexPath:indexPath];
    if (indexPath.row < 0 ||
        indexPath.row >= (NSInteger)self.searchResults.count) {
        cell.textLabel.text = nil;
        cell.imageView.image = nil;
        return cell;
    }
    LCNPAppModel *app = self.searchResults[indexPath.row];
    cell.backgroundColor = [UIColor clearColor];
    cell.textLabel.text = app.displayName;
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    cell.imageView.image = [self thumbnailForApp:app];
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    UIView *selectedBackground = [[UIView alloc] initWithFrame:cell.bounds];
    selectedBackground.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
    cell.selectedBackgroundView = selectedBackground;
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < 0 ||
        indexPath.row >= (NSInteger)self.searchResults.count) {
        return;
    }
    LCNPAppModel *app = self.searchResults[indexPath.row];
    CGRect iconFrame = [self iconFrameForApp:app];
    if (CGRectIsEmpty(iconFrame)) {
        UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
        if (cell != nil) {
            CGRect cellFrame = [cell convertRect:cell.bounds toView:nil];
            iconFrame = CGRectMake(CGRectGetMinX(cellFrame) + 16.0,
                                   CGRectGetMidY(cellFrame) - 20.0, 40.0, 40.0);
        }
    }
    [self hideSearchOverlay];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf launchApp:app fromRect:iconFrame];
    });
}

@end

#pragma mark - 逃生口浮动按钮

@interface LCNPEscapeViewController : UIViewController
@property (nonatomic, copy) void (^onTap)(void);
@end

@interface LCNPEscapeViewController ()
@property (nonatomic, assign) CGPoint panStartCenter;
@property (nonatomic, assign) CGPoint panStartScreenPoint;
@property (nonatomic, assign) BOOL didDrag;
@end

@implementation LCNPEscapeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    UIBlurEffect *blur =
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    UIVisualEffectView *pill = [[UIVisualEffectView alloc] initWithEffect:blur];
    pill.frame = self.view.bounds;
    pill.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                            UIViewAutoresizingFlexibleHeight;
    pill.layer.cornerRadius = 20.0;
    pill.clipsToBounds = YES;
    pill.layer.borderWidth = 0.5;
    pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
    pill.userInteractionEnabled = NO;
    [self.view addSubview:pill];

    UILabel *label = [[UILabel alloc] initWithFrame:self.view.bounds];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                             UIViewAutoresizingFlexibleHeight;
    label.text = @"桌面";
    label.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    label.textColor = [UIColor whiteColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.userInteractionEnabled = NO;
    [self.view addSubview:label];

    self.view.isAccessibilityElement = YES;
    self.view.accessibilityLabel = @"回到桌面";
    self.view.accessibilityTraits = UIAccessibilityTraitButton;

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handleTap)];
    [self.view addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handlePan:)];
    [self.view addGestureRecognizer:pan];
}

- (void)handleTap {
    if (self.didDrag) {
        // 刚拖动完的这次点按不算点击，复位后吞掉，避免拖完误触回桌面。
        self.didDrag = NO;
        return;
    }
    if (self.onTap != nil) {
        self.onTap();
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)recognizer {
    UIWindow *window = self.view.window;
    if (window == nil) {
        return;
    }
    if (recognizer.state == UIGestureRecognizerStateBegan) {
        self.panStartCenter = window.center;
        CGPoint location = [recognizer locationInView:nil];
        self.panStartScreenPoint = CGPointMake(window.frame.origin.x + location.x,
                                               window.frame.origin.y + location.y);
        self.didDrag = NO;
    } else if (recognizer.state == UIGestureRecognizerStateChanged) {
        // 用屏幕坐标算位移，避免窗口移动时坐标系跟着跑。
        CGPoint location = [recognizer locationInView:nil];
        CGPoint screenPoint = CGPointMake(window.frame.origin.x + location.x,
                                          window.frame.origin.y + location.y);
        CGPoint translation = CGPointMake(screenPoint.x - self.panStartScreenPoint.x,
                                          screenPoint.y - self.panStartScreenPoint.y);
        if (fabs(translation.x) > 6.0 || fabs(translation.y) > 6.0) {
            self.didDrag = YES;
        }
        CGRect screenBounds = window.windowScene.coordinateSpace.bounds;
        if (CGRectIsEmpty(screenBounds)) {
            screenBounds = [UIScreen mainScreen].bounds;
        }
        CGFloat halfWidth = CGRectGetWidth(window.frame) / 2.0;
        CGFloat halfHeight = CGRectGetHeight(window.frame) / 2.0;
        CGFloat centerX = self.panStartCenter.x + translation.x;
        CGFloat centerY = self.panStartCenter.y + translation.y;
        centerX = MAX(halfWidth + 4.0,
                      MIN(centerX, CGRectGetWidth(screenBounds) - halfWidth - 4.0));
        centerY = MAX(halfHeight + 40.0,
                      MIN(centerY, CGRectGetHeight(screenBounds) - halfHeight - 20.0));
        window.center = CGPointMake(centerX, centerY);
    } else if (recognizer.state == UIGestureRecognizerStateEnded ||
               recognizer.state == UIGestureRecognizerStateCancelled ||
               recognizer.state == UIGestureRecognizerStateFailed) {
        if (self.didDrag) {
            // tap 手势若紧跟着触发会被 handleTap 吞掉并复位；若 tap 没触发，
            // 延迟复位，避免下一次正常点击被误吞。
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.35 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                weakSelf.didDrag = NO;
            });
        }
    }
}

@end

#pragma mark - 桌面管理器

typedef NS_ENUM(NSInteger, LCNPDesktopMode) {
    LCNPDesktopModeVisible = 0,
    LCNPDesktopModeAutoHiddenByGuest,
    LCNPDesktopModeUnderGuest,
    LCNPDesktopModeHiddenToNative,
};

@interface LCNPDesktopManager ()
@property (nonatomic, strong) UIWindow *desktopWindow;
@property (nonatomic, strong) LCNPDesktopViewController *desktopViewController;
@property (nonatomic, strong) UIWindow *escapeWindow;
@property (nonatomic, assign) LCNPDesktopMode mode;
@property (nonatomic, assign) BOOL installRequested;
@property (nonatomic, assign) BOOL observingActive;
@property (nonatomic, assign) BOOL scanning;
@property (nonatomic, assign) BOOL pendingRefresh;
@property (nonatomic, assign) BOOL lastGuestVisible;
- (void)startObservingActiveIfNeeded;
- (void)handleDidBecomeActive;
- (void)showDesktopFromEscape;
- (void)activateNativeWindow;
- (void)showEscapeWindow;
@end

@implementation LCNPDesktopManager

+ (instancetype)sharedManager {
    static LCNPDesktopManager *manager = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        manager = [[LCNPDesktopManager alloc] init];
        manager.mode = LCNPDesktopModeVisible;
    });
    return manager;
}

- (BOOL)isDesktopVisible {
    return self.desktopWindow != nil && !self.desktopWindow.hidden &&
           (self.mode == LCNPDesktopModeVisible ||
            self.mode == LCNPDesktopModeUnderGuest);
}

- (void)installDesktop {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            self.installRequested = YES;
            [self startObservingActiveIfNeeded];
            if (self.desktopWindow != nil) {
                if (self.mode == LCNPDesktopModeVisible) {
                    [self.desktopWindow makeKeyAndVisible];
                }
                [self refreshApps];
                return;
            }
            UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
            if (scene == nil) {
                // 等 UIApplicationDidBecomeActiveNotification 再试。
                return;
            }
            LCNPDesktopViewController *viewController =
                [[LCNPDesktopViewController alloc] init];
            UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
            window.frame = scene.coordinateSpace.bounds;
            window.windowLevel = UIWindowLevelNormal + 1.0;
            window.backgroundColor = [UIColor blackColor];
            window.rootViewController = viewController;
            self.desktopViewController = viewController;
            self.desktopWindow = window;
            self.mode = LCNPDesktopModeVisible;
            [window makeKeyAndVisible];
            [self refreshApps];
            if (![LCNPSettings desktopEnabled]) {
                // 桌面模块关着：装好但立刻回原生界面，浮动按钮可临时回来改设置。
                [self hideDesktopToNativeInterface];
            }
        } @catch (NSException *exception) {
            // 桌面装不上也不能影响宿主。
        }
    });
}

- (void)startObservingActiveIfNeeded {
    if (self.observingActive) {
        return;
    }
    self.observingActive = YES;
    [[NSNotificationCenter defaultCenter]
        addObserver:self
           selector:@selector(handleDidBecomeActive)
               name:UIApplicationDidBecomeActiveNotification
             object:nil];
}

- (void)handleDidBecomeActive {
    if (!self.installRequested) {
        return;
    }
    if (self.desktopWindow == nil) {
        [self installDesktop];
        return;
    }
    [self refreshApps];
}

- (void)refreshApps {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.scanning) {
            self.pendingRefresh = YES;
            return;
        }
        self.scanning = YES;
        // 目录解析涉及私有 API，在主线程取好；后台只做文件/plist 扫描建模，不碰 UIKit/图标。
        NSURL *privateURL = [LCNPEnv privateApplicationsURL];
        NSURL *sharedURL = [LCNPEnv sharedApplicationsURL];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSArray<LCNPAppModel *> *apps = @[];
            @try {
                apps = [LCNPEnv scanAppsWithPrivateApplicationsURL:privateURL
                                               sharedApplicationsURL:sharedURL];
            } @catch (NSException *exception) {
                apps = @[];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.scanning = NO;
                @try {
                    [self.desktopViewController applyApps:apps];
                } @catch (NSException *exception) {
                    // 刷新失败保持旧列表。
                }
                if (self.pendingRefresh) {
                    self.pendingRefresh = NO;
                    [self refreshApps];
                }
            });
        });
    });
}

- (void)applyModuleSettings {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [self.desktopViewController applyModuleSettings];
            if (![LCNPSettings desktopEnabled]) {
                if (self.mode == LCNPDesktopModeVisible ||
                    self.mode == LCNPDesktopModeUnderGuest) {
                    [self hideDesktopToNativeInterface];
                }
            } else if (self.mode == LCNPDesktopModeHiddenToNative &&
                       self.desktopWindow != nil && !self.desktopWindow.hidden) {
                // 桌面开关重新打开且桌面正临时显示（逃生按钮进来改的）：收起逃生按钮。
                self.mode = LCNPDesktopModeVisible;
                self.escapeWindow.hidden = YES;
                [self.desktopWindow makeKeyWindow];
            }
        } @catch (NSException *exception) {
            // 开关生效异常不崩。
        }
    });
}

- (void)noteAppLaunched:(LCNPAppModel *)app {
    @try {
        LCNPRecordRecentFolderName(app.folderName);
        [self.desktopViewController rebuildDock];
    } @catch (NSException *exception) {
        // 记最近打开失败不影响已启动的应用。
    }
}

- (CGRect)iconFrameForApp:(LCNPAppModel *)app {
    return [self.desktopViewController iconFrameForApp:app];
}

- (CGRect)iconFrameForGuestBundleId:(NSString * _Nullable)bundleId
                              title:(NSString * _Nullable)title
                           dataUUID:(NSString * _Nullable)dataUUID {
    for (LCNPAppModel *app in self.desktopViewController.apps) {
        BOOL hasBundlePair = bundleId.length > 0 && app.bundleId.length > 0;
        BOOL hasUUIDPair = dataUUID.length > 0 && app.dataUUID.length > 0;
        // 双方都有 bundleId/dataUUID 且不一致，直接判不匹配，标题不能翻案（防同名关错应用）。
        if ((hasBundlePair && ![app.bundleId isEqualToString:bundleId]) ||
            (hasUUIDPair && ![app.dataUUID isEqualToString:dataUUID])) {
            continue;
        }
        BOOL matched = NO;
        if (hasBundlePair || hasUUIDPair) {
            // 走到这里说明可比的强标识都一致（不一致已在上面排除）。
            matched = YES;
        } else if (title.length > 0 &&
                   ([app.displayName isEqualToString:title] ||
                    [app.folderName isEqualToString:title])) {
            // 强标识缺失时才用标题兜底。
            matched = YES;
        }
        if (matched) {
            return [self.desktopViewController iconFrameForApp:app];
        }
    }
    return CGRectZero;
}

- (CGRect)dockFrame {
    return [self.desktopViewController dockFrameInWindow];
}

#pragma mark 显隐与逃生口

- (void)guestVisibilityChanged:(BOOL)guestVisible {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.lastGuestVisible = guestVisible;
        if (self.mode == LCNPDesktopModeHiddenToNative) {
            // 逃生期间不抢回桌面，只同步浮动按钮显隐。
            self.escapeWindow.hidden = guestVisible;
            return;
        }
        if (guestVisible) {
            if (self.mode == LCNPDesktopModeVisible) {
                self.mode = LCNPDesktopModeAutoHiddenByGuest;
                [self.desktopViewController resetLaunchVisualsAnimated:NO];
                self.desktopWindow.hidden = YES;
            }
            // UnderGuest 是上滑过程中主动露出的，不藏。
        } else {
            if (self.mode == LCNPDesktopModeAutoHiddenByGuest ||
                self.mode == LCNPDesktopModeUnderGuest) {
                [self showDesktopAfterGuestDismissed];
            }
        }
    });
}

- (void)showDesktopUnderGuestWindow:(UIWindow *)guestWindow {
    if (self.mode == LCNPDesktopModeHiddenToNative || self.desktopWindow == nil) {
        return;
    }
    self.mode = LCNPDesktopModeUnderGuest;
    if (guestWindow != nil) {
        self.desktopWindow.windowLevel = guestWindow.windowLevel - 0.1;
    } else {
        self.desktopWindow.windowLevel = UIWindowLevelNormal + 0.5;
    }
    self.desktopWindow.hidden = NO;
}

- (void)showDesktopAfterGuestDismissed {
    if (self.mode == LCNPDesktopModeHiddenToNative ||
        ![LCNPSettings desktopEnabled]) {
        self.escapeWindow.hidden = NO;
        return;
    }
    self.mode = LCNPDesktopModeVisible;
    self.desktopWindow.windowLevel = UIWindowLevelNormal + 1.0;
    if (self.desktopWindow != nil) {
        [self.desktopWindow makeKeyAndVisible];
    }
    [self refreshApps];
}

- (void)guestReturnedToForeground {
    if (self.mode == LCNPDesktopModeHiddenToNative) {
        self.escapeWindow.hidden = YES;
        return;
    }
    self.mode = LCNPDesktopModeAutoHiddenByGuest;
    [self.desktopViewController resetLaunchVisualsAnimated:NO];
    self.desktopWindow.hidden = YES;
}

- (void)hideDesktopToNativeInterface {
    self.mode = LCNPDesktopModeHiddenToNative;
    [self.desktopViewController resetLaunchVisualsAnimated:NO];
    self.desktopWindow.hidden = YES;
    [self showEscapeWindow];
    [self activateNativeWindow];
}

- (void)showDesktopFromEscape {
    self.mode = LCNPDesktopModeVisible;
    self.escapeWindow.hidden = YES;
    self.desktopWindow.windowLevel = UIWindowLevelNormal + 1.0;
    if (self.desktopWindow != nil) {
        [self.desktopWindow makeKeyAndVisible];
    }
    [self refreshApps];
}

- (void)resignKeyToNativeWindow {
    [self activateNativeWindow];
}

- (void)reclaimKeyWindow {
    @try {
        if (self.desktopWindow != nil && !self.desktopWindow.hidden &&
            self.mode == LCNPDesktopModeVisible) {
            [self.desktopWindow makeKeyWindow];
        }
    } @catch (NSException *exception) {
        // 拿不回 key 也不影响桌面显示。
    }
}

- (void)activateNativeWindow {
    @try {
        UIWindow *fallback = nil;
        for (UIWindow *window in [LCNPEnv allWindows]) {
            if (window == self.desktopWindow || window == self.escapeWindow) {
                continue;
            }
            if (window.hidden || window.alpha <= 0.01 ||
                window.rootViewController == nil) {
                continue;
            }
            // 优先 LC 原生主窗口（normal 层级、全屏），别把 key 给客体/浮窗。
            if (window.windowLevel == UIWindowLevelNormal &&
                CGRectGetWidth(window.bounds) >=
                    CGRectGetWidth([UIScreen mainScreen].bounds) - 1.0) {
                [window makeKeyWindow];
                return;
            }
            if (fallback == nil) {
                fallback = window;
            }
        }
        [fallback makeKeyWindow];
    } @catch (NSException *exception) {
        // 找不到就让系统自己切。
    }
}

- (void)showEscapeWindow {
    @try {
        if (self.escapeWindow != nil) {
            self.escapeWindow.hidden = NO;
            return;
        }
        UIWindowScene *scene = [LCNPEnv foregroundWindowScene];
        if (scene == nil) {
            scene = self.desktopWindow.windowScene;
        }
        if (scene == nil) {
            return;
        }
        CGRect screenBounds = scene.coordinateSpace.bounds;
        CGFloat width = 76.0;
        CGFloat height = 40.0;
        UIWindow *window = [[UIWindow alloc] initWithWindowScene:scene];
        window.frame = CGRectMake(CGRectGetWidth(screenBounds) - width - 14.0,
                                  CGRectGetHeight(screenBounds) * 0.72,
                                  width, height);
        window.windowLevel = UIWindowLevelNormal + 2.0;
        window.backgroundColor = [UIColor clearColor];
        LCNPEscapeViewController *viewController =
            [[LCNPEscapeViewController alloc] init];
        __weak typeof(self) weakSelf = self;
        viewController.onTap = ^{
            [weakSelf showDesktopFromEscape];
        };
        window.rootViewController = viewController;
        self.escapeWindow = window;
        window.hidden = NO;
    } @catch (NSException *exception) {
        // 逃生按钮创建失败时至少桌面已隐藏，原生界面可用。
    }
}

@end

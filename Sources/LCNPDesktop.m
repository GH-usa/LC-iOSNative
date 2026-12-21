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

#pragma mark - Dock 顺序（拖进/拖出/换位持久化）

static NSString *LCNPDockOrderKey(void) {
    return [LCNPDefaultsPrefix stringByAppendingString:@"dockOrder"];
}

/// 存过的 Dock 顺序；没存过返回 nil（Dock 按最近打开/前几个应用自动排）。
/// 存过空数组表示用户把 Dock 拖空了，尊重空 Dock，不自动补。
static NSArray<NSString *> *LCNPDockOrderFolderNames(void) {
    @try {
        id stored = [[LCNPEnv pluginDefaults] objectForKey:LCNPDockOrderKey()];
        if (![stored isKindOfClass:[NSArray class]]) {
            return nil;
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
        return nil;
    }
}

static void LCNPSaveDockOrder(NSArray<NSString *> *folderNames) {
    @try {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSString *name in folderNames) {
            if (name.length > 0 && ![names containsObject:name]) {
                [names addObject:name];
            }
            if (names.count >= 4) {
                break;
            }
        }
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        if ([[defaults objectForKey:LCNPDockOrderKey()] isEqual:names]) {
            return;
        }
        [defaults setObject:names forKey:LCNPDockOrderKey()];
        [defaults synchronize];
    } @catch (NSException *exception) {
        // Dock 顺序保存失败不崩，下次仍按自动排。
    }
}

static void LCNPClearDockOrder(void) {
    @try {
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults removeObjectForKey:LCNPDockOrderKey()];
        [defaults synchronize];
    } @catch (NSException *exception) {
    }
}

#pragma mark - 文件夹模型与持久化（iOS 原生文件夹）

/// 文件夹：名称 + 成员应用 folderName 顺序。结构存插件 defaults，
/// 网格/Dock 顺序里以 LCNPFolder:<id> 令牌占位，重开 LC 还在。
@interface LCNPFolderModel : NSObject
@property (nonatomic, copy) NSString *folderID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSMutableArray<NSString *> *memberFolderNames;
- (instancetype)copyModel;
@end

@implementation LCNPFolderModel
- (instancetype)copyModel {
    LCNPFolderModel *copy = [[LCNPFolderModel alloc] init];
    copy.folderID = self.folderID;
    copy.name = self.name;
    copy.memberFolderNames =
        [NSMutableArray arrayWithArray:self.memberFolderNames ?: @[]];
    return copy;
}
@end

/// 桌面项：应用或文件夹（二选一）。网格与 Dock 都按桌面项排布。
@interface LCNPDesktopItem : NSObject
@property (nonatomic, strong, nullable) LCNPAppModel *app;
@property (nonatomic, strong, nullable) LCNPFolderModel *folder;
+ (instancetype)itemWithApp:(LCNPAppModel *)app;
+ (instancetype)itemWithFolder:(LCNPFolderModel *)folder;
/// 顺序令牌：应用用 folderName，文件夹用 LCNPFolder:<id>。
- (NSString *)orderToken;
- (BOOL)isFolder;
@end

@implementation LCNPDesktopItem
+ (instancetype)itemWithApp:(LCNPAppModel *)app {
    LCNPDesktopItem *item = [[LCNPDesktopItem alloc] init];
    item.app = app;
    return item;
}
+ (instancetype)itemWithFolder:(LCNPFolderModel *)folder {
    LCNPDesktopItem *item = [[LCNPDesktopItem alloc] init];
    item.folder = folder;
    return item;
}
- (NSString *)orderToken {
    if (self.folder != nil) {
        return [@"LCNPFolder:" stringByAppendingString:self.folder.folderID ?: @""];
    }
    return self.app.folderName ?: @"";
}
- (BOOL)isFolder {
    return self.folder != nil;
}
@end

static NSString *LCNPFoldersKey(void) {
    return [LCNPDefaultsPrefix stringByAppendingString:@"folders"];
}

static NSMutableArray<LCNPFolderModel *> *LCNPLoadFolders(void) {
    NSMutableArray<LCNPFolderModel *> *folders = [NSMutableArray array];
    @try {
        id stored = [[LCNPEnv pluginDefaults] objectForKey:LCNPFoldersKey()];
        if (![stored isKindOfClass:[NSArray class]]) {
            return folders;
        }
        NSMutableSet<NSString *> *seenIDs = [NSMutableSet set];
        for (id entry in (NSArray *)stored) {
            if (![entry isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            NSDictionary *dict = (NSDictionary *)entry;
            NSString *folderID = dict[@"id"];
            if (![folderID isKindOfClass:[NSString class]] ||
                folderID.length == 0 || [seenIDs containsObject:folderID]) {
                continue;
            }
            [seenIDs addObject:folderID];
            LCNPFolderModel *folder = [[LCNPFolderModel alloc] init];
            folder.folderID = folderID;
            NSString *name = dict[@"name"];
            folder.name = [name isKindOfClass:[NSString class]] &&
                    name.length > 0 ? name : @"文件夹";
            folder.memberFolderNames = [NSMutableArray array];
            id members = dict[@"members"];
            if ([members isKindOfClass:[NSArray class]]) {
                for (id member in (NSArray *)members) {
                    if ([member isKindOfClass:[NSString class]] &&
                        [(NSString *)member length] > 0 &&
                        ![folder.memberFolderNames containsObject:(NSString *)member]) {
                        [folder.memberFolderNames addObject:(NSString *)member];
                    }
                }
            }
            [folders addObject:folder];
        }
    } @catch (NSException *exception) {
        return [NSMutableArray array];
    }
    return folders;
}

static void LCNPSaveFolders(NSArray<LCNPFolderModel *> *folders) {
    @try {
        NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
        for (LCNPFolderModel *folder in folders) {
            if (folder.folderID.length == 0) {
                continue;
            }
            [entries addObject:@{
                @"id": folder.folderID,
                @"name": folder.name.length > 0 ? folder.name : @"文件夹",
                @"members": [NSArray arrayWithArray:
                    folder.memberFolderNames ?: @[]],
            }];
        }
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        if ([[defaults objectForKey:LCNPFoldersKey()] isEqual:entries]) {
            return;
        }
        [defaults setObject:entries forKey:LCNPFoldersKey()];
        [defaults synchronize];
    } @catch (NSException *exception) {
        // 文件夹保存失败不崩，下次仍按旧结构。
    }
}

static void LCNPSaveDesktopItemOrder(NSArray<LCNPDesktopItem *> *items) {
    @try {
        NSMutableArray<NSString *> *tokens = [NSMutableArray array];
        for (LCNPDesktopItem *item in items) {
            NSString *token = [item orderToken];
            if (token.length > 0 && ![tokens containsObject:token]) {
                [tokens addObject:token];
            }
        }
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setObject:tokens forKey:LCNPCustomOrderKey()];
        [defaults synchronize];
    } @catch (NSException *exception) {
    }
}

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
/// 文件夹格（app 为 nil 时有效）：玻璃底 + 内含应用小图标九宫格预览。
@property (nonatomic, strong, nullable) LCNPFolderModel *folder;
@property (nonatomic, strong) NSArray<LCNPAppModel *> *folderApps;
@property (nonatomic, assign) BOOL showsLabel;
/// 是否 Dock 里的图标（长按同样进抖动编辑并可拖动；没有减号徽标，
/// 拖出 Dock 即从 Dock 移除，桌面网格里仍在）。
@property (nonatomic, assign) BOOL isDockIcon;
/// 编辑桌面模式（抖动 + 可拖动；桌面图标另有减号隐藏徽标）。
@property (nonatomic, assign, getter=isEditing) BOOL editing;
@property (nonatomic, copy) LCNPAppIconViewHandler onTap;
/// 长按全程回调：非编辑时长按直接进抖动编辑并开始拖该图标（iOS 原生），
/// 编辑中长按拖动换位。桌面与 Dock 图标同款。
@property (nonatomic, copy) LCNPAppIconGestureHandler onLongPressGesture;
/// 编辑模式拖动（pan）全程回调。
@property (nonatomic, copy) LCNPAppIconGestureHandler onDragGesture;
/// 编辑模式点左上角减号徽标。
@property (nonatomic, copy) LCNPAppIconViewHandler onMinusTap;
- (void)configureWithApp:(LCNPAppModel *)app showsLabel:(BOOL)showsLabel;
- (void)configureWithFolder:(LCNPFolderModel *)folder
                       apps:(NSArray<LCNPAppModel *> *)apps
                  showsLabel:(BOOL)showsLabel;
/// 缓存里已有真图标就换上（占位图阶段用）。返回是否已是真图标。
- (BOOL)refreshIconFromCache;
- (CGRect)iconImageFrameInBounds;
/// 右上角红色角标（iOS 原生样式，>99 显示 99+，0 隐藏）。
- (void)setBadgeCount:(NSInteger)count;
@end

@interface LCNPAppIconView () <UIGestureRecognizerDelegate>
- (void)ensureFolderBackground;
- (void)ensureMinusButton;
- (void)ensureBadgeLabel;
@property (nonatomic, strong) UIImageView *iconImageView;
@property (nonatomic, strong) UIVisualEffectView *folderBackgroundView;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *folderMiniIconViews;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIButton *minusButton;
@property (nonatomic, strong) UILabel *badgeLabel;
@property (nonatomic, assign) NSInteger badgeCount;
@property (nonatomic, strong) UIPanGestureRecognizer *dragPan;
@property (nonatomic, strong) UILongPressGestureRecognizer *iconLongPress;
@property (nonatomic, assign) BOOL longPressFired;
@property (nonatomic, assign) BOOL didSetup;
@end

@implementation LCNPAppIconView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self != nil) {
        // 子视图在 init 建好：绝不在 layoutSubviews 里 addSubview，
        // 布局回调中增删子视图会反复失效布局，批量建格时成环卡死/硬崩。
        [self setupIfNeeded];
    }
    return self;
}

- (void)setupIfNeeded {
    if (self.didSetup) {
        return;
    }
    self.didSetup = YES;
    self.backgroundColor = [UIColor clearColor];
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    self.iconImageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.iconImageView.contentMode = UIViewContentModeScaleAspectFill;
    self.iconImageView.clipsToBounds = YES;
    self.iconImageView.layer.cornerRadius = 13.2;
    self.iconImageView.layer.borderWidth = 0.5;
    self.iconImageView.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
    self.iconImageView.userInteractionEnabled = NO;
    // 占位阶段露蓝色圆角底（占位图已改为零绘制空图，见 LCNPCommon）；
    // 真图标 aspect-fill 盖满后底色不可见。
    self.iconImageView.backgroundColor =
        [UIColor colorWithRed:0.30 green:0.36 blue:0.72 alpha:1.0];
    [self addSubview:self.iconImageView];

    self.nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.nameLabel.font = [UIFont systemFontOfSize:12.0];
    self.nameLabel.textColor = [UIColor whiteColor];
    self.nameLabel.textAlignment = NSTextAlignmentCenter;
    self.nameLabel.numberOfLines = 2;
    self.nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.nameLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.45];
    self.nameLabel.shadowOffset = CGSizeMake(0.0, 1.0);
    self.nameLabel.userInteractionEnabled = NO;
    [self addSubview:self.nameLabel];

    UILongPressGestureRecognizer *longPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.45;
    // 触发前移动超限判失败，免得翻页滑动误进编辑；触发后继续拖动
    // 由 Changed 事件全程跟踪，不受此限。
    longPress.allowableMovement = 15.0;
    longPress.cancelsTouchesInView = NO;
    longPress.delegate = self;
    // 桌面与 Dock 图标长按都进抖动编辑并可立即拖动（iOS 原生），常开。
    self.iconLongPress = longPress;
    [self addGestureRecognizer:longPress];

    // 拖动 pan 懒建：首启填充时每格只挂长按一个手势，
    // 进编辑模式才补 pan，减半手势识别器数量。
}

- (void)ensureFolderBackground {
    if (self.folderBackgroundView != nil) { return; }
    // 文件夹图标：玻璃圆角底 + 最多 9 个成员小图标九宫格（iOS 原生）。
    UIBlurEffect *folderBlur =
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    self.folderBackgroundView =
        [[UIVisualEffectView alloc] initWithEffect:folderBlur];
    self.folderBackgroundView.layer.cornerRadius = 13.2;
    self.folderBackgroundView.clipsToBounds = YES;
    self.folderBackgroundView.layer.borderWidth = 0.5;
    self.folderBackgroundView.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    self.folderBackgroundView.userInteractionEnabled = NO;
    self.folderBackgroundView.hidden = YES;
    [self addSubview:self.folderBackgroundView];
    self.folderMiniIconViews = [NSMutableArray array];
    for (NSInteger index = 0; index < 9; index++) {
        UIImageView *mini = [[UIImageView alloc] initWithFrame:CGRectZero];
        mini.contentMode = UIViewContentModeScaleAspectFill;
        mini.clipsToBounds = YES;
        mini.layer.cornerRadius = 3.5;
        mini.userInteractionEnabled = NO;
        mini.hidden = YES;
        [self.folderBackgroundView.contentView addSubview:mini];
        [self.folderMiniIconViews addObject:mini];
    }

}

- (void)ensureMinusButton {
    if (self.minusButton != nil) { return; }
    // 编辑模式左上角减号徽标（iOS 原生：浅色圆底 + 深色减号 + 轻阴影）。
    self.minusButton = [UIButton buttonWithType:UIButtonTypeCustom];
    self.minusButton.backgroundColor = [UIColor colorWithWhite:0.96 alpha:1.0];
    self.minusButton.layer.cornerRadius = 11.0;
    self.minusButton.layer.shadowColor = [UIColor blackColor].CGColor;
    self.minusButton.layer.shadowOpacity = 0.25;
    self.minusButton.layer.shadowRadius = 3.0;
    self.minusButton.layer.shadowOffset = CGSizeMake(0.0, 1.0);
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
    self.minusButton.isAccessibilityElement = YES;
    self.minusButton.accessibilityLabel = @"隐藏应用";
    [self.minusButton addTarget:self
                         action:@selector(handleMinusTap)
               forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:self.minusButton];

}

- (void)ensureBadgeLabel {
    if (self.badgeLabel != nil) { return; }
    // iOS 原生角标：红底白字、圆角胶囊，压在图标右上角。
    self.badgeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.badgeLabel.backgroundColor =
        [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:1.0];
    self.badgeLabel.textColor = [UIColor whiteColor];
    self.badgeLabel.font =
        [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    self.badgeLabel.textAlignment = NSTextAlignmentCenter;
    self.badgeLabel.layer.cornerRadius = 9.5;
    self.badgeLabel.clipsToBounds = YES;
    self.badgeLabel.layer.borderWidth = 1.5;
    self.badgeLabel.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.9].CGColor;
    self.badgeLabel.userInteractionEnabled = NO;
    self.badgeLabel.hidden = YES;
    [self addSubview:self.badgeLabel];

}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:
        (UIGestureRecognizer *)otherGestureRecognizer {
    // 与桌面翻页滚动同时识别；拖动开始后由控制器锁住滚动。
    return YES;
}

- (void)setBadgeCount:(NSInteger)count {
    [self setupIfNeeded];
    if (count > 0) { [self ensureBadgeLabel]; }
    self.badgeCount = count;
    self.badgeLabel.hidden = count <= 0;
    self.badgeLabel.text = count > 99 ? @"99+"
        : [NSString stringWithFormat:@"%ld", (long)count];
    [self setNeedsLayout];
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

- (void)setEditing:(BOOL)editing {
    [self setupIfNeeded];
    if (_editing == editing && self.dragPan != nil) {
        return;
    }
    _editing = editing;
    if (editing) {
        [self ensureMinusButton];
        if (self.dragPan == nil) {
            self.dragPan = [[UIPanGestureRecognizer alloc]
                initWithTarget:self action:@selector(handleDragPan:)];
            self.dragPan.cancelsTouchesInView = NO;
            self.dragPan.delegate = self;
            [self addGestureRecognizer:self.dragPan];
        }
    }
    self.minusButton.hidden = !(editing && !self.isDockIcon && self.folder == nil);
    self.dragPan.enabled = editing;
    self.iconLongPress.enabled = YES;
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
    self.folder = nil;
    self.folderApps = @[];
    self.folderBackgroundView.hidden = YES;
    self.iconImageView.hidden = NO;
    self.app = app;
    self.showsLabel = showsLabel;
    // 只查缓存：没加载完先占位，真图标由主线程分片加载后 refreshIconFromCache 换上，
    // 避免批量建格时逐个同步生成图标卡住桌面刷新。
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    self.iconImageView.image = [app placeholderIconImage];
#else
    self.iconImageView.image = [app cachedIconImage] ?: [app placeholderIconImage];
#endif
    self.nameLabel.text = app.displayName;
    self.nameLabel.hidden = !showsLabel;
    self.accessibilityLabel = app.displayName;
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/H/I/J/K 隔离变体角标全关，建格时不读角标数据。
    [self setBadgeCount:0];
#else
    [self setBadgeCount:[LCNPSettings badgeCountForAppFolderName:app.folderName]];
#endif
    [self setNeedsLayout];
}

- (void)configureWithFolder:(LCNPFolderModel *)folder
                       apps:(NSArray<LCNPAppModel *> *)apps
                  showsLabel:(BOOL)showsLabel {
    [self setupIfNeeded];
    self.app = nil;
    [self ensureFolderBackground];
    self.folder = folder;
    self.folderApps = apps ?: @[];
    self.showsLabel = showsLabel;
    self.iconImageView.hidden = YES;
    self.folderBackgroundView.hidden = NO;
    self.nameLabel.text = folder.name.length > 0 ? folder.name : @"文件夹";
    self.nameLabel.hidden = !showsLabel;
    self.accessibilityLabel = self.nameLabel.text;
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    [self setBadgeCount:0];
#else
    NSInteger badgeTotal = 0;
    for (LCNPAppModel *member in self.folderApps) {
        badgeTotal += [LCNPSettings badgeCountForAppFolderName:member.folderName];
    }
    [self setBadgeCount:badgeTotal];
#endif
    [self refreshIconFromCache];
    [self setNeedsLayout];
}

- (BOOL)refreshIconFromCache {
    [self setupIfNeeded];
    if (self.folder != nil) {
        BOOL allCached = YES;
        for (NSUInteger index = 0;
             index < self.folderMiniIconViews.count; index++) {
            UIImageView *mini = self.folderMiniIconViews[index];
            if (index >= self.folderApps.count) {
                mini.hidden = YES;
                mini.image = nil;
                continue;
            }
            LCNPAppModel *member = self.folderApps[index];
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
            UIImage *cached = nil;
#else
            UIImage *cached = [member cachedIconImage];
#endif
            mini.image = cached ?: [member placeholderIconImage];
            mini.hidden = NO;
            if (cached == nil) {
                allCached = NO;
            }
        }
        return allCached;
    }
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/I/J/K 不读图标：刷新也只保持占位图。
    self.iconImageView.image = [self.app placeholderIconImage];
    return YES;
#else
    UIImage *cached = [self.app cachedIconImage];
    if (cached == nil) {
        return NO;
    }
    if (self.iconImageView.image != cached) {
        self.iconImageView.image = cached;
    }
    return YES;
#endif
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
    // 不在此 setup/addSubview（init 已建好），布局只摆 frame。
    if (self.iconImageView == nil) { return; }
    self.iconImageView.frame = [self iconImageFrameInBounds];
    self.folderBackgroundView.frame = [self iconImageFrameInBounds];
    {
        CGRect folderFrame = self.folderBackgroundView.bounds;
        CGFloat inset = 6.0;
        CGFloat gap = 3.0;
        CGFloat miniSide = (CGRectGetWidth(folderFrame) - inset * 2.0 -
                            gap * 2.0) / 3.0;
        for (NSUInteger index = 0;
             index < self.folderMiniIconViews.count; index++) {
            NSInteger row = (NSInteger)index / 3;
            NSInteger column = (NSInteger)index % 3;
            self.folderMiniIconViews[index].frame = CGRectMake(
                inset + column * (miniSide + gap),
                inset + row * (miniSide + gap), miniSide, miniSide);
        }
    }
    CGFloat labelY = CGRectGetMaxY(self.iconImageView.frame) + 3.0;
    CGFloat labelHeight = MAX(0.0, CGRectGetHeight(self.bounds) - labelY);
    self.nameLabel.frame = CGRectMake(2.0, labelY,
                                      CGRectGetWidth(self.bounds) - 4.0, labelHeight);
    CGRect iconFrame = self.iconImageView.frame;
    self.minusButton.frame = CGRectMake(CGRectGetMinX(iconFrame) - 8.0,
                                        CGRectGetMinY(iconFrame) - 8.0,
                                        22.0, 22.0);
    if (self.badgeLabel != nil && !self.badgeLabel.hidden) {
        CGSize textSize = [self.badgeLabel.text
            sizeWithAttributes:@{NSFontAttributeName: self.badgeLabel.font}];
        CGFloat badgeWidth = MAX(19.0, ceil(textSize.width) + 11.0);
        CGFloat badgeHeight = 19.0;
        self.badgeLabel.frame = CGRectMake(
            CGRectGetMaxX(iconFrame) - badgeWidth / 2.0 - 2.0,
            CGRectGetMinY(iconFrame) - badgeHeight / 2.0 + 2.0,
            badgeWidth, badgeHeight);
        self.badgeLabel.layer.zPosition = 10.0;
    }
}

- (void)setPressedVisual:(BOOL)pressed {
    [UIView animateWithDuration:0.14
                          delay:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        if (pressed) {
            self.transform = CGAffineTransformMakeScale(0.92, 0.92);
            self.alpha = 0.7;
        } else {
            self.transform = CGAffineTransformIdentity;
            self.alpha = 1.0;
        }
    } completion:nil];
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
    if (self.editing && self.folder == nil) {
        // 编辑模式点应用不打开（拖动换位 / 点减号隐藏 / 点空白退出）；
        // 点文件夹照常打开（同 iOS，进去还能拖出应用）。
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
    // 全程转发：Began 进抖动编辑并开始拖，Changed 跟手，Ended 落位。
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
/// 全部文件夹（成员应用仍在 apps 里，只是不单独占桌面格）。
@property (nonatomic, strong) NSMutableArray<LCNPFolderModel *> *folders;
/// 网格桌面项（应用/文件夹混合顺序，与 pageIconViews 一一对应）。
@property (nonatomic, strong) NSMutableArray<LCNPDesktopItem *> *desktopItems;
@property (nonatomic, assign) BOOL reconcilingFolders;
- (void)applyApps:(NSArray<LCNPAppModel *> *)apps;
- (void)rebuildDock;
- (CGRect)iconFrameForApp:(LCNPAppModel *)app;
- (CGRect)dockFrameInWindow;
- (void)resetLaunchVisualsAnimated:(BOOL)animated;
@end

@interface LCNPDesktopViewController ()
@property (nonatomic, strong) UIView *wallpaperView;
@property (nonatomic, strong) CAGradientLayer *wallpaperGradient;
@property (nonatomic, strong) UIImageView *wallpaperImageView;
@property (nonatomic, strong) NSMutableArray<CAGradientLayer *> *blobLayers;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIPageControl *pageControl;
@property (nonatomic, strong) UIView *searchPillView;
/// 底部指示槽当前是否显示圆点（否则显示搜索胶囊），同 iOS 原生桌面。
@property (nonatomic, assign) BOOL pageDotsShowing;
/// 翻页活动/停稳等待期间保持圆点；停稳一小会儿后变回搜索胶囊。
@property (nonatomic, assign) BOOL pageDotsHeld;
/// 延时变回搜索的令牌，新翻页/进编辑时作废旧的延时。
@property (nonatomic, assign) NSUInteger pageIndicatorToken;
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
@property (nonatomic, assign) BOOL initialContentReady;
@property (nonatomic, assign) BOOL applyingApps;
@property (nonatomic, assign) BOOL rebuildingGrid;
@property (nonatomic, assign) BOOL rebuildScheduled;
@property (nonatomic, assign) NSUInteger gridBuildToken;
/// 扫描结果分批填充网格的状态（每批少量、批间让出 runloop）。
@property (nonatomic, assign) BOOL gridFillInProgress;
@property (nonatomic, assign) NSUInteger gridFillToken;
@property (nonatomic, assign) NSInteger gridFillNextIndex;
@property (nonatomic, assign) CGFloat gridFillPageWidth;
@property (nonatomic, assign) CGFloat gridFillPageHeight;
@property (nonatomic, assign) NSInteger gridFillColumns;
@property (nonatomic, assign) NSInteger gridFillRows;
@property (nonatomic, assign) NSInteger gridFillPerPage;
@property (nonatomic, assign) NSUInteger deferredBadgeToken;
@property (nonatomic, assign) NSUInteger iconLoadToken;
@property (nonatomic, strong) UIView *tabBarView;
@property (nonatomic, strong) NSMutableArray<UIButton *> *tabButtons;
@property (nonatomic, strong) UILabel *sourceTabBadgeLabel;
@property (nonatomic, assign) NSInteger selectedTab;
@property (nonatomic, strong) LCNPSourcesViewController *sourcesViewController;
@property (nonatomic, strong) LCNPModulesViewController *modulesViewController;
@property (nonatomic, strong) LCNPSettingsViewController *settingsViewController;
#pragma mark 编辑桌面状态
@property (nonatomic, assign, getter=isEditingDesktop) BOOL editingDesktop;
@property (nonatomic, strong) UIButton *editDoneButton;
/// 编辑模式顶部逃生入口（原长按空白菜单挪到这里，不丢回 LC / 插件设置）。
@property (nonatomic, strong) UIButton *editSettingsButton;
@property (nonatomic, strong) UIButton *editNativeButton;
@property (nonatomic, strong) UIView *dragCloneView;
@property (nonatomic, weak) LCNPAppIconView *dragSourceIconView;
@property (nonatomic, strong) LCNPAppModel *draggingApp;
@property (nonatomic, strong) LCNPDesktopItem *draggingItem;
@property (nonatomic, strong) NSArray<LCNPDesktopItem *> *dragOriginalItems;
@property (nonatomic, strong) NSArray<LCNPFolderModel *> *dragOriginalFolders;
/// 拖应用悬停目标（停留片刻武装建夹/入夹，目标放大成文件夹预览）。
@property (nonatomic, weak) LCNPAppIconView *folderHoverTargetView;
@property (nonatomic, assign) BOOL folderHoverArmed;
@property (nonatomic, assign) NSUInteger folderHoverToken;
@property (nonatomic, assign) CGPoint folderHoverPoint;
/// 本次拖动源是否 Dock 图标（拖出 Dock 移除、拖回 Dock 换位）。
@property (nonatomic, assign) BOOL dragFromDock;
/// 拖动开始时的网格顺序/Dock 顺序快照，取消拖动时还原。
@property (nonatomic, strong) NSArray<LCNPAppModel *> *dragOriginalApps;
@property (nonatomic, strong) NSArray<NSString *> *dragOriginalDockNames;
@property (nonatomic, assign) BOOL dragDockOrderWasCustom;
@property (nonatomic, assign) CGPoint dragTouchOffset;
@property (nonatomic, assign) NSTimeInterval lastEdgeFlipTime;
/// 网格几何（rebuild 时记录，拖动换位/落点计算用）。
@property (nonatomic, assign) NSInteger gridColumns;
@property (nonatomic, assign) NSInteger gridRows;
@property (nonatomic, assign) CGFloat gridCellWidth;
@property (nonatomic, assign) CGFloat gridCellHeight;
@property (nonatomic, strong) UILongPressGestureRecognizer *blankLongPressGesture;
#pragma mark 文件夹打开面板
@property (nonatomic, strong) UIView *folderOverlayView;
@property (nonatomic, strong) UIVisualEffectView *folderPanelView;
@property (nonatomic, strong) UITextField *folderTitleField;
@property (nonatomic, strong) UIScrollView *folderScrollView;
@property (nonatomic, strong) UIPageControl *folderPageControl;
@property (nonatomic, strong) NSMutableArray<LCNPAppIconView *> *folderIconViews;
@property (nonatomic, copy) NSString *openFolderID;
/// 文件夹内拖出：拖动中的应用与是否已逃出面板转桌面拖动。
@property (nonatomic, strong) LCNPAppModel *folderDragApp;
@property (nonatomic, strong) UIView *folderDragCloneView;
@property (nonatomic, assign) BOOL folderDragEscaped;
@property (nonatomic, assign) CGPoint folderDragTouchOffset;
@property (nonatomic, strong) UITapGestureRecognizer *editBlankTapGesture;
- (void)selectTab:(NSInteger)tab;
- (void)applyModuleSettings;
- (void)reloadWallpaper;
/// 长按图标全程处理（进抖动编辑并立即拖动，桌面/Dock 同款）。
- (void)handleIconLongPress:(LCNPAppIconView *)iconView
                 recognizer:(UIGestureRecognizer *)recognizer;
/// 编辑模式拖动全程处理。
- (void)handleIconDrag:(LCNPAppIconView *)iconView
            recognizer:(UIGestureRecognizer *)recognizer;
- (void)handleMinusTapForIconView:(LCNPAppIconView *)iconView;
- (LCNPFolderModel *)folderWithID:(NSString *)folderID;
- (NSArray<LCNPAppModel *> *)appsForFolder:(LCNPFolderModel *)folder;
- (BOOL)isFolderMember:(NSString *)folderName;
- (NSArray<LCNPDesktopItem *> *)dockItems;
- (void)reconcileFoldersAndItems;
- (void)openFolder:(LCNPFolderModel *)folder fromIconView:(LCNPAppIconView *)iconView;
- (void)closeFolderAnimated:(BOOL)animated;
- (void)rebuildFolderContents;
- (void)refreshBadges;
- (void)scheduleRebuildGridAndDock;
- (void)rebuildGridAndDock;
- (void)rebuildGridAndDockBatched:(BOOL)batched;
- (void)fillNextGridBatchWithToken:(NSUInteger)token;
- (void)finishGridFillWithToken:(NSUInteger)token;
- (void)scheduleDeferredBadgeRefresh;
- (void)setupFolderOverlay;
- (void)layoutFolderOverlay;
- (void)layoutFolderIconViewsAnimated:(BOOL)animated;
- (void)handleFolderIconTap:(LCNPAppIconView *)iconView;
- (void)handleFolderIconGesture:(LCNPAppIconView *)iconView
                     recognizer:(UIGestureRecognizer *)recognizer;
- (void)escapeFolderDragAtPoint:(CGPoint)point
                       iconView:(LCNPAppIconView *)iconView;
- (void)handleFolderRenameEnd;
- (LCNPAppIconView *)folderHoverTargetAtPoint:(CGPoint)point;
- (void)clearFolderHover;
- (void)updateFolderHoverAtPoint:(CGPoint)point;
- (void)enterEditMode;
- (void)exitEditMode;
/// 搜索胶囊 <-> 页面圆点切换（翻页/编辑显示圆点，停稳变回搜索）。
- (void)refreshPageIndicatorAnimated:(BOOL)animated;
- (void)holdPageDots;
- (void)schedulePageDotsReturnToSearch;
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

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    return UIStatusBarStyleLightContent;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    // 桌面（含源/模块/设置页）不延后、不隐藏系统 home 条：
    // 上滑就是 iOS 系统手势直接回 iOS 桌面。延后只在客体应用前台时开。
    return NO;
}

- (UIViewController *)childForHomeIndicatorAutoHidden {
    return nil;
}

// 桌面不延后系统底部手势（见上）。进客体后系统查 LC 原生窗口根 VC 链，
// 那条链由 LCNPGuestManager 包裹根 VC 类，门控仅客体前台可见时开。
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return UIRectEdgeNone;
}

- (UIViewController *)childForScreenEdgesDeferringSystemGestures {
    return nil;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    @try {
        [self refreshBadges];
        [self setNeedsUpdateOfScreenEdgesDeferringSystemGestures];
        [self setNeedsUpdateOfHomeIndicatorAutoHidden];
    } @catch (NSException *exception) {
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];
    self.apps = self.apps ?: @[];
    self.pageIconViews = [NSMutableArray array];
    self.dockIconViews = [NSMutableArray array];
    // 文件夹结构随应用扫描在后台读好再注入，首帧不读 defaults。
    self.folders = self.folders ?: [NSMutableArray array];
    self.desktopItems = self.desktopItems ?: [NSMutableArray array];
    self.folderIconViews = [NSMutableArray array];
    self.blobLayers = [NSMutableArray array];
    self.searchResults = @[];
    self.thumbnailCache = [NSMutableDictionary dictionary];
    self.lastLayoutSize = CGSizeZero;
    self.needsRebuild = NO;
    self.initialContentReady = NO;

    // 首启每步独立 @try：壁纸/内容/搜索/文件夹/标签栏任一抛异常
    // 只缺那一块，绝不让 viewDidLoad 异常带崩 LC。
    @try { [self setupWallpaper]; } @catch (NSException *exception) {}
    @try { [self setupContent]; } @catch (NSException *exception) {}
    // 搜索/文件夹覆盖层（含多层模糊）懒建：首帧只建壁纸+空网格+Dock+标签栏。
    @try { [self setupTabBar]; } @catch (NSException *exception) {}
    @try {
        [[NSNotificationCenter defaultCenter]
            addObserver:self
               selector:@selector(refreshBadges)
                   name:LCNPBadgeCountsChangedNotification
                 object:nil];
    } @catch (NSException *exception) {}

    @try {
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
    } @catch (NSException *exception) {}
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

    // 自定义背景图层盖在渐变之上；没设图时隐藏，露默认渐变。
    self.wallpaperImageView = [[UIImageView alloc] initWithFrame:self.view.bounds];
    self.wallpaperImageView.contentMode = UIViewContentModeScaleAspectFill;
    self.wallpaperImageView.clipsToBounds = YES;
    self.wallpaperImageView.userInteractionEnabled = NO;
    self.wallpaperImageView.hidden = YES;
    [self.wallpaperView addSubview:self.wallpaperImageView];
    [self reloadWallpaper];
}

/// 读插件 defaults 里的自定义背景并铺满桌面（aspect fill）；
/// 没有/读不出则隐藏图片层，恢复默认渐变。设置页换图后调用，立即生效。
- (void)reloadWallpaper {
#if LCNP_VARIANT == 4 || LCNP_VARIANT == 6 || LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // D/F/G/H/I/J/K 隔离变体：不读自定义壁纸，只露默认渐变。
    self.wallpaperImageView.image = nil;
    self.wallpaperImageView.hidden = YES;
    return;
#endif
    // 自定义图在后台解码，首帧先露默认渐变；解好回主线程铺上。
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        UIImage *image = nil;
        @try { image = [LCNPSettings customWallpaperImage]; }
        @catch (NSException *exception) { image = nil; }
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (strongSelf == nil) { return; }
            @try {
                strongSelf.wallpaperImageView.image = image;
                strongSelf.wallpaperImageView.hidden = image == nil;
                strongSelf.wallpaperImageView.frame =
                    strongSelf.wallpaperView.bounds;
            } @catch (NSException *exception) {
                strongSelf.wallpaperImageView.hidden = YES;
            }
        });
    });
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
    // 与搜索胶囊共用 Dock 上方同一槽位：平时藏圆点只露搜索，
    // 翻页/编辑时圆点淡入、搜索淡出收缩（见 refreshPageIndicatorAnimated:）。
    self.pageControl.alpha = 0.0;
    self.pageControl.userInteractionEnabled = NO;
    self.pageControl.layer.shadowColor =
        [UIColor colorWithWhite:0.0 alpha:0.55].CGColor;
    self.pageControl.layer.shadowOffset = CGSizeMake(0.0, 1.0);
    self.pageControl.layer.shadowRadius = 2.0;
    self.pageControl.layer.shadowOpacity = 1.0;
    [self.pageControl addTarget:self
                         action:@selector(handlePageControlChanged:)
               forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:self.pageControl];

    self.searchPillView = [self makeSearchPillView];
    [self.contentView addSubview:self.searchPillView];
    [self.contentView bringSubviewToFront:self.pageControl];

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

#pragma mark 底部透明标签栏（桌面 / 源 / 模块 / 设置）

// 背景全透明（无玻璃/模糊/填充/描边），只留图标+文字，直接透出桌面背景；
// 选中态只靠颜色区分，图标文字带轻微阴影，自定义背景上也看得清。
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
        button.backgroundColor = [UIColor clearColor];
        // 透明背景上靠阴影保可读性（浅色自定义背景也不糊）。
        button.titleLabel.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.55];
        button.titleLabel.shadowOffset = CGSizeMake(0.0, 1.0);
        button.imageView.layer.shadowColor =
            [UIColor colorWithWhite:0.0 alpha:0.55].CGColor;
        button.imageView.layer.shadowOffset = CGSizeMake(0.0, 1.0);
        button.imageView.layer.shadowRadius = 2.0;
        button.imageView.layer.shadowOpacity = 1.0;
        [button addTarget:self
                   action:@selector(handleTabButton:)
         forControlEvents:UIControlEventTouchUpInside];
        [self.tabBarView addSubview:button];
        [self.tabButtons addObject:button];
    }
    // 源标签可更新总数角标（红底白字，同图标角标样式）。
    self.sourceTabBadgeLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    self.sourceTabBadgeLabel.backgroundColor =
        [UIColor colorWithRed:1.0 green:0.23 blue:0.19 alpha:1.0];
    self.sourceTabBadgeLabel.textColor = [UIColor whiteColor];
    self.sourceTabBadgeLabel.font =
        [UIFont systemFontOfSize:11.0 weight:UIFontWeightSemibold];
    self.sourceTabBadgeLabel.textAlignment = NSTextAlignmentCenter;
    self.sourceTabBadgeLabel.layer.cornerRadius = 8.0;
    self.sourceTabBadgeLabel.clipsToBounds = YES;
    self.sourceTabBadgeLabel.userInteractionEnabled = NO;
    self.sourceTabBadgeLabel.hidden = YES;
    [self.tabBarView addSubview:self.sourceTabBadgeLabel];
    self.selectedTab = 0;
    self.tabBarView.layer.zPosition = 50.0;
    [self updateTabButtonColors];
    // 角标等扫描完成/桌面出现后再刷，viewDidLoad 不触发布局链。
}

- (void)refreshBadges {
#if LCNP_VARIANT == 4 || LCNP_VARIANT == 6 || LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // D/F/G/H/I/J/K 隔离变体：角标全关，不读角标数据。
    return;
#endif
    if (self.applyingApps) { return; }
    @try {
        NSMutableArray<LCNPAppIconView *> *all = [NSMutableArray array];
        [all addObjectsFromArray:self.pageIconViews ?: @[]];
        [all addObjectsFromArray:self.dockIconViews ?: @[]];
        [all addObjectsFromArray:self.folderIconViews ?: @[]];
        for (LCNPAppIconView *iconView in all) {
            if (iconView.folder != nil) {
                NSInteger total = 0;
                for (NSString *name in iconView.folder.memberFolderNames) {
                    total += [LCNPSettings badgeCountForAppFolderName:name];
                }
                [iconView setBadgeCount:total];
            } else if (iconView.app != nil) {
                [iconView setBadgeCount:
                    [LCNPSettings badgeCountForAppFolderName:
                        iconView.app.folderName]];
            }
        }
        NSInteger total = [LCNPSettings totalUpdateBadgeCount];
        self.sourceTabBadgeLabel.hidden = total <= 0;
        self.sourceTabBadgeLabel.text = total > 99 ? @"99+"
            : [NSString stringWithFormat:@"%ld", (long)total];
        [self.view setNeedsLayout];
    } @catch (NSException *exception) {
        // 角标刷新异常不崩。
    }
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
    if (self.sourceTabBadgeLabel != nil &&
        !self.sourceTabBadgeLabel.hidden && self.tabButtons.count > 1) {
        UIButton *sourceButton = self.tabButtons[1];
        CGSize textSize = [self.sourceTabBadgeLabel.text
            sizeWithAttributes:@{NSFontAttributeName:
                self.sourceTabBadgeLabel.font}];
        CGFloat badgeWidth = MAX(16.0, ceil(textSize.width) + 9.0);
        self.sourceTabBadgeLabel.frame = CGRectMake(
            CGRectGetMidX(sourceButton.frame) + 6.0,
            CGRectGetMinY(sourceButton.frame) - 2.0,
            badgeWidth, 16.0);
        self.sourceTabBadgeLabel.layer.zPosition = 10.0;
    }
    // 布局回调里绝不重排子视图（会再次失效布局，极端时递归栈溢出）；
    // 标签栏靠 zPosition 常驻最上层。
}

- (CGFloat)tabBarTopInBounds:(CGRect)bounds safeArea:(UIEdgeInsets)safe {
    return CGRectGetHeight(bounds) - safe.bottom - 8.0 - 58.0;
}

- (void)updateTabButtonColors {
    for (UIButton *button in self.tabButtons) {
        BOOL selected = button.tag == self.selectedTab;
        // 背景透明、无胶囊底：选中纯白、未选中半透白，只靠颜色区分。
        button.backgroundColor = [UIColor clearColor];
        button.tintColor = selected
            ? [UIColor whiteColor]
            : [UIColor colorWithWhite:1.0 alpha:0.55];
        [button setTitleColor:button.tintColor forState:UIControlStateNormal];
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
#if LCNP_VARIANT == 4 || LCNP_VARIANT == 6 || LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // D/F/G/H/I/J/K 隔离变体：标签栏只作显示，不切源/模块/设置页，
    // 避免那三页的加载/预取污染桌面首启隔离。
    if (tab != 0) {
        return;
    }
#endif
    @try {
        if (tab < 0 || tab > 3 || self.launching) {
            return;
        }
        if (tab != 0) {
            [self closeFolderAnimated:NO];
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
            [self.view setNeedsLayout];
        }
    } @catch (NSException *exception) {
        // 切页异常不崩，留在当前页。
    }
}

- (void)applyModuleSettings {
    @try {
        self.dockView.hidden = ![LCNPSettings dockEnabled];
        self.searchPillView.hidden = ![LCNPSettings searchEnabled];
        if (![LCNPSettings searchEnabled]) {
            [self hideSearchOverlay];
        }
        [self rebuildDock];
        [self refreshPageIndicatorAnimated:YES];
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
    [self layoutFolderOverlay];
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

    // 搜索胶囊与页面圆点共用 Dock 上方同一槽位（标签栏在 Dock 下方，
    // 三者不打架）：槽高恒定，切换只动透明度/缩放，网格不跳。
    // 搜索关掉时槽位保留给翻页圆点，停稳后槽位空着。
    BOOL searchEnabled = [LCNPSettings searchEnabled];
    self.searchPillView.hidden = !searchEnabled;
    CGFloat pillWidth = 76.0;
    CGFloat slotHeight = 30.0;
    CGFloat slotY = dockY - 8.0 - slotHeight;
    // 切换动画带缩放 transform，布局用 bounds+center（transform 下设
    // frame 是未定义行为，会把胶囊/圆点位置弄漂）。
    self.searchPillView.bounds = CGRectMake(0.0, 0.0, pillWidth, slotHeight);
    self.searchPillView.center = CGPointMake(width / 2.0,
                                             slotY + slotHeight / 2.0);
    [self layoutSearchPillSubviews];

    CGFloat pageControlHeight = 18.0;
    self.pageControl.bounds = CGRectMake(0.0, 0.0, width, pageControlHeight);
    self.pageControl.center = CGPointMake(width / 2.0,
                                          slotY + slotHeight / 2.0);
    [self refreshPageIndicatorAnimated:NO];

    CGFloat scrollTop = safe.top + hintHeight + 10.0;
    CGFloat scrollHeight = MAX(120.0, slotY - scrollTop);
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
    if (self.initialContentReady && sizeChanged) {
        // 只因尺寸变化重建：needsRebuild 由 applyApps 自己排程，
        // 布局回调再排一次会与填充互相触发、成环重建。
        self.needsRebuild = YES;
        [self scheduleRebuildGridAndDock];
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


#pragma mark 文件夹结构对账（清理失效成员 / 解散 / 重建桌面项）

- (LCNPFolderModel *)folderWithID:(NSString *)folderID {
    for (LCNPFolderModel *folder in self.folders) {
        if ([folder.folderID isEqualToString:folderID]) {
            return folder;
        }
    }
    return nil;
}

- (LCNPAppModel *)appWithFolderName:(NSString *)folderName {
    for (LCNPAppModel *app in self.apps) {
        if ([app.folderName isEqualToString:folderName]) {
            return app;
        }
    }
    return nil;
}

- (NSArray<LCNPAppModel *> *)appsForFolder:(LCNPFolderModel *)folder {
    NSMutableArray<LCNPAppModel *> *result = [NSMutableArray array];
    for (NSString *name in folder.memberFolderNames) {
        LCNPAppModel *app = [self appWithFolderName:name];
        if (app != nil) {
            [result addObject:app];
        }
    }
    return result;
}

- (BOOL)isFolderMember:(NSString *)folderName {
    if (folderName.length == 0) {
        return NO;
    }
    for (LCNPFolderModel *folder in self.folders) {
        if ([folder.memberFolderNames containsObject:folderName]) {
            return YES;
        }
    }
    return NO;
}

/// 按当前 apps 对账文件夹与桌面项：
/// 成员已卸载/隐藏（不在扫描结果）自动清理；只剩 1 个自动解散
/// （剩余应用回到文件夹原位置，网格/Dock 都算）；空文件夹删除；
/// 同一应用只归第一个文件夹。桌面项按存过的令牌顺序重建，
/// 新应用/新文件夹追加末尾。结果持久化。
- (void)reconcileFoldersAndItems {
    if (self.reconcilingFolders) {
        return;
    }
    self.reconcilingFolders = YES;
    @try {
        if (self.folders == nil) {
            self.folders = LCNPLoadFolders();
        }
        NSMutableSet<NSString *> *visible = [NSMutableSet set];
        for (LCNPAppModel *app in self.apps) {
            if (app.folderName.length > 0) {
                [visible addObject:app.folderName];
            }
        }
        NSMutableSet<NSString *> *claimed = [NSMutableSet set];
        NSMutableArray<LCNPFolderModel *> *keptFolders = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSString *> *dissolvedToApp =
            [NSMutableDictionary dictionary];
        for (LCNPFolderModel *folder in self.folders) {
            NSMutableArray<NSString *> *members = [NSMutableArray array];
            NSArray *storedMembers =
                [folder.memberFolderNames isKindOfClass:[NSArray class]]
                    ? folder.memberFolderNames : @[];
            for (id rawName in storedMembers) {
                if (![rawName isKindOfClass:[NSString class]]) {
                    continue;
                }
                NSString *name = (NSString *)rawName;
                if ([visible containsObject:name] &&
                    ![claimed containsObject:name]) {
                    [members addObject:name];
                    [claimed addObject:name];
                }
            }
            folder.memberFolderNames = members;
            if (members.count >= 2) {
                [keptFolders addObject:folder];
            } else if (members.count == 1) {
                // 解散：令牌位置换成剩余应用；成员释放回桌面。
                dissolvedToApp[[@"LCNPFolder:" stringByAppendingString:
                    folder.folderID ?: @""]] = members.firstObject;
                [claimed removeObject:members.firstObject];
            }
        }
        self.folders = keptFolders;

        // 网格顺序：令牌 -> 桌面项；解散令牌换剩余应用；成员应用不占格。
        NSMutableArray<LCNPDesktopItem *> *items = [NSMutableArray array];
        NSMutableSet<NSString *> *usedTokens = [NSMutableSet set];
        for (NSString *token in LCNPCustomOrderFolderNames()) {
            NSString *effective = dissolvedToApp[token] ?: token;
            if ([usedTokens containsObject:effective]) {
                continue;
            }
            if ([effective hasPrefix:@"LCNPFolder:"]) {
                LCNPFolderModel *folder = [self folderWithID:
                    [effective substringFromIndex:@"LCNPFolder:".length]];
                if (folder != nil) {
                    [items addObject:[LCNPDesktopItem itemWithFolder:folder]];
                    [usedTokens addObject:effective];
                }
            } else {
                LCNPAppModel *app = [self appWithFolderName:effective];
                if (app != nil && ![claimed containsObject:effective]) {
                    [items addObject:[LCNPDesktopItem itemWithApp:app]];
                    [usedTokens addObject:effective];
                }
            }
        }
        for (LCNPFolderModel *folder in self.folders) {
            NSString *token = [@"LCNPFolder:" stringByAppendingString:
                folder.folderID ?: @""];
            // 文件夹在 Dock 里就不重复占网格格。
            NSArray<NSString *> *dockTokens = LCNPDockOrderFolderNames();
            if (![usedTokens containsObject:token] &&
                !(dockTokens != nil && [dockTokens containsObject:token])) {
                [items addObject:[LCNPDesktopItem itemWithFolder:folder]];
                [usedTokens addObject:token];
            }
        }
        for (LCNPAppModel *app in self.apps) {
            if (app.folderName.length == 0 ||
                [claimed containsObject:app.folderName] ||
                [usedTokens containsObject:app.folderName]) {
                continue;
            }
            [items addObject:[LCNPDesktopItem itemWithApp:app]];
            [usedTokens addObject:app.folderName];
        }
        self.desktopItems = items;

        // Dock 令牌同样对账：解散换剩余应用，成员/失效令牌清掉。
        NSArray<NSString *> *dockTokens = LCNPDockOrderFolderNames();
        if (dockTokens != nil) {
            NSMutableArray<NSString *> *cleanDock = [NSMutableArray array];
            for (NSString *token in dockTokens) {
                NSString *effective = dissolvedToApp[token] ?: token;
                BOOL valid = NO;
                if ([effective hasPrefix:@"LCNPFolder:"]) {
                    valid = [self folderWithID:
                        [effective substringFromIndex:
                            @"LCNPFolder:".length]] != nil;
                } else {
                    valid = [visible containsObject:effective] &&
                        ![claimed containsObject:effective];
                }
                if (valid && ![cleanDock containsObject:effective] &&
                    cleanDock.count < 4) {
                    [cleanDock addObject:effective];
                }
            }
            LCNPSaveDockOrder(cleanDock);
        }
        LCNPSaveFolders(self.folders);
        if (self.openFolderID != nil &&
            [self folderWithID:self.openFolderID] == nil) {
            [self closeFolderAnimated:NO];
        }
    } @catch (NSException *exception) {
        // 对账异常不崩，保留现有桌面项。
        if (self.desktopItems == nil) {
            self.desktopItems = [NSMutableArray array];
        }
    } @finally {
        self.reconcilingFolders = NO;
    }
}

/// Dock 桌面项：存过的令牌优先（拖空尊重）；没存过按最近打开/前几个
/// 非文件夹成员应用自动排（文件夹只在拖进 Dock 后出现）。
- (NSArray<LCNPDesktopItem *> *)dockItems {
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/H/I/J/K 文件夹全关：Dock 只取扫描顺序前 4 个应用，
    // 不读 Dock 顺序/最近打开/文件夹成员数据。
#if LCNP_VARIANT == 9 || LCNP_VARIANT == 11
    // I 只填网格 / K 网格极简格：Dock 不建格，恒无 Dock 项。
    return @[];
#endif
    NSMutableArray<LCNPDesktopItem *> *isolationResult = [NSMutableArray array];
    for (LCNPAppModel *app in self.apps) {
        if (isolationResult.count >= 4) {
            break;
        }
        [isolationResult addObject:[LCNPDesktopItem itemWithApp:app]];
    }
    return isolationResult;
#else
    NSArray<NSString *> *tokens = LCNPDockOrderFolderNames();
    NSMutableArray<LCNPDesktopItem *> *result = [NSMutableArray array];
    if (tokens != nil) {
        for (NSString *token in tokens) {
            if (result.count >= 4) {
                break;
            }
            if ([token hasPrefix:@"LCNPFolder:"]) {
                LCNPFolderModel *folder = [self folderWithID:
                    [token substringFromIndex:@"LCNPFolder:".length]];
                if (folder != nil) {
                    [result addObject:[LCNPDesktopItem itemWithFolder:folder]];
                }
            } else {
                LCNPAppModel *app = [self appWithFolderName:token];
                if (app != nil && ![self isFolderMember:token]) {
                    [result addObject:[LCNPDesktopItem itemWithApp:app]];
                }
            }
        }
        return result;
    }
    NSMutableSet<NSString *> *used = [NSMutableSet set];
    for (NSString *folderName in LCNPRecentFolderNames()) {
        if (result.count >= 4) {
            break;
        }
        LCNPAppModel *app = [self appWithFolderName:folderName];
        if (app != nil && ![used containsObject:folderName] &&
            ![self isFolderMember:folderName]) {
            [result addObject:[LCNPDesktopItem itemWithApp:app]];
            [used addObject:folderName];
        }
    }
    for (LCNPAppModel *app in self.apps) {
        if (result.count >= 4) {
            break;
        }
        if (app.folderName.length == 0 ||
            [used containsObject:app.folderName] ||
            [self isFolderMember:app.folderName]) {
            continue;
        }
        [result addObject:[LCNPDesktopItem itemWithApp:app]];
        [used addObject:app.folderName];
    }
    return result;
#endif
}

- (void)applyApps:(NSArray<LCNPAppModel *> *)apps {
#if LCNP_VARIANT == 4
    // D 空桌面不扫描变体：永不填充，initialContentReady 保持 NO，
    // 网格/Dock 重建与图标生成链都不会启动。
    return;
#endif
    // 只登记扫描结果：文件夹对账延后到下一轮 runloop 的重建开头，
    // 角标延后到网格分批填充完之后，扫描回调里不同步做重活。
    NSArray<LCNPAppModel *> *newApps =
        [apps isKindOfClass:[NSArray class]] ? apps : @[];
    if (self.initialContentReady && self.dragCloneView == nil &&
        newApps.count == self.apps.count && newApps.count > 0) {
        BOOL same = YES;
        for (NSUInteger i = 0; i < newApps.count; i++) {
            if (![newApps[i].folderName isEqualToString:
                    self.apps[i].folderName ?: @""]) {
                same = NO;
                break;
            }
        }
        if (same) {
            // 扫描结果没变（轮询/前台重复刷新）：不重建网格，
            // 避免填充-布局-再扫描成环、主线程被重建占满。
            self.apps = newApps;
            return;
        }
    }
    self.apps = newApps;
#if LCNP_VARIANT == 6
    // F 只扫描不填充变体：扫描与模型登记照常，但不建桌面项、
    // 不重建网格/Dock、不加载图标，initialContentReady 保持 NO。
    self.folders = [NSMutableArray array];
    self.desktopItems = [NSMutableArray array];
    self.initialContentReady = NO;
    self.needsRebuild = NO;
    return;
#elif LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/H/I/J/K 文件夹全关：桌面项直接按扫描顺序由应用构成，
    // 不读文件夹/自定义顺序，也不做文件夹对账。
    self.folders = [NSMutableArray array];
    if (self.dragCloneView == nil) {
        NSMutableArray<LCNPDesktopItem *> *isolationItems =
            [NSMutableArray arrayWithCapacity:self.apps.count];
        for (LCNPAppModel *app in self.apps) {
            [isolationItems addObject:[LCNPDesktopItem itemWithApp:app]];
        }
        self.desktopItems = isolationItems;
    }
#endif
#if LCNP_VARIANT == 10
    // J 只建 Dock 不填网格：网格桌面项恒空（Dock 按 apps 前 4 建格），
    // 重建只走 Dock 填充，网格分批填充 total 为 0。
    self.desktopItems = [NSMutableArray array];
#endif
    if (self.dragCloneView != nil) {
        // 拖动进行中不重建网格打断手势，收尾时再重建（对账随重建走）。
        self.needsRebuild = YES;
        return;
    }
    BOOL hintHidden = ![LCNPEnv isSanHeYiPresent];
    if (self.hintLabel.hidden != hintHidden) {
        self.hintLabel.hidden = hintHidden;
        // 提示显隐会改变网格顶部位置，布局后按新高度重建网格。
        self.needsRebuild = YES;
    }
    self.initialContentReady = YES;
    self.needsRebuild = YES;
    if (self.isViewLoaded) {
        [self.view setNeedsLayout];
        // 空桌面先完成一帧，下一轮对账后分批填充图标。
        [self scheduleRebuildGridAndDock];
        if (self.searchOverlayView != nil &&
            (self.searchOverlayView != nil && !self.searchOverlayView.hidden)) {
            [self refreshSearchResults];
        }
    }
}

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

- (void)scheduleRebuildGridAndDock {
    if (self.rebuildScheduled) { return; }
    self.rebuildScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil) { return; }
        strongSelf.rebuildScheduled = NO;
        if (!strongSelf.initialContentReady) { return; }
        strongSelf.needsRebuild = NO;
        // 扫描/布局触发的重建走分批填充；角标在填充完后延后刷。
        @try { [strongSelf rebuildGridAndDockBatched:YES]; }
        @catch (NSException *exception) {}
    });
}

/// 角标延后：网格填充完再把已装版本喂给角标重算并刷新，
/// 不跟扫描回调/建格挤在同一轮 runloop。令牌防旧一轮覆盖新结果。
- (void)scheduleDeferredBadgeRefresh {
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/H/I/J/K 角标全关：不登记已装版本、不读/不刷角标数据。
    return;
#else
    self.deferredBadgeToken += 1;
    NSUInteger token = self.deferredBadgeToken;
    NSArray<LCNPAppModel *> *snapshot = self.apps ?: @[];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil || token != strongSelf.deferredBadgeToken) {
            return;
        }
        @try {
            // noteInstalled 会发角标通知；applyingApps 期间 refreshBadges
            // 直接返回，避免通知与下面显式刷新重复刷两遍。
            strongSelf.applyingApps = YES;
            [LCNPSettings noteInstalledAppsForBadges:snapshot];
            strongSelf.applyingApps = NO;
            [strongSelf refreshBadges];
        } @catch (NSException *exception) {
            strongSelf.applyingApps = NO;
        }
    });
#endif
}

- (void)rebuildGridAndDock {
    // 拖动/文件夹/隐藏等交互路径要立刻拿到完整 pageIconViews，同步全建。
    [self rebuildGridAndDockBatched:NO];
}

- (void)rebuildGridAndDockBatched:(BOOL)batched {
    if (self.rebuildingGrid) {
        self.needsRebuild = YES;
        [self scheduleRebuildGridAndDock];
        return;
    }
    // 新一轮重建作废上一轮未填完的批次。
    self.gridFillToken += 1;
    NSUInteger fillToken = self.gridFillToken;
    self.gridFillInProgress = NO;
    self.rebuildingGrid = YES;
    @try {
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/H/I/J/K 文件夹全关：桌面项已在 applyApps 按扫描顺序建好，
    // 重建时绝不读文件夹结构、不做对账。
#else
    if (self.dragCloneView == nil && self.folderDragCloneView == nil) {
        // 文件夹对账延后到这里（扫描回调的下一轮 runloop）才做。
        [self reconcileFoldersAndItems];
    }
#endif
    if (!self.isViewLoaded || CGRectIsEmpty(self.scrollView.frame)) {
        self.needsRebuild = YES;
        return;
    }
    for (LCNPAppIconView *iconView in self.pageIconViews) {
        [iconView removeFromSuperview];
    }
    [self.pageIconViews removeAllObjects];
#if LCNP_VARIANT == 11
    // K 极简格是纯 UIView 不进 pageIconViews，靠 tag 清上一轮色块。
    for (UIView *subview in [self.scrollView.subviews copy]) {
        if (subview.tag == 0x4C4B) {
            [subview removeFromSuperview];
        }
    }
#endif

    CGFloat pageWidth = CGRectGetWidth(self.scrollView.bounds);
    CGFloat pageHeight = CGRectGetHeight(self.scrollView.bounds);
    NSInteger columns = 4;
    NSInteger rows = [self rowCountForScrollHeight:pageHeight];
    NSInteger perPage = columns * rows;
    self.gridColumns = columns;
    self.gridRows = rows;
    self.gridCellWidth = pageWidth / (CGFloat)columns;
    self.gridCellHeight = pageHeight / (CGFloat)rows;
    NSInteger pageCount = self.desktopItems.count == 0
        ? 1 : (NSInteger)ceil((double)self.desktopItems.count / (double)perPage);

    CGSize contentSize = CGSizeMake(pageWidth * pageCount, pageHeight);
    if (!CGSizeEqualToSize(self.scrollView.contentSize, contentSize)) {
        self.scrollView.contentSize = contentSize;
    }
    if (self.pageControl.numberOfPages != pageCount) {
        self.pageControl.numberOfPages = pageCount;
    }
    self.emptyLabel.hidden = self.desktopItems.count > 0;
#if LCNP_VARIANT == 10
    // J 网格恒空是隔离设计，不露「没有找到应用」提示污染判读。
    self.emptyLabel.hidden = YES;
#endif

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
    [self refreshPageIndicatorAnimated:NO];
    CGPoint targetOffset = CGPointMake(self.currentPage * pageWidth, 0.0);
    if (!CGPointEqualToPoint(self.scrollView.contentOffset, targetOffset)) {
        [self.scrollView setContentOffset:targetOffset animated:NO];
    }

    // Dock 最多 4 个，先建好露出来；网格再分批填。
    [self rebuildDock];

    self.gridFillPageWidth = pageWidth;
    self.gridFillPageHeight = pageHeight;
    self.gridFillColumns = columns;
    self.gridFillRows = rows;
    self.gridFillPerPage = perPage;
    self.gridFillNextIndex = 0;
    if (!batched || self.editingDesktop) {
        // 同步路径/编辑中一次填完，交互代码拿到的格子是完整的。
        [self fillNextGridBatchWithToken:fillToken];
    } else {
        self.gridFillInProgress = self.desktopItems.count > 0;
        [self fillNextGridBatchWithToken:fillToken];
    }
    } @finally {
        self.rebuildingGrid = NO;
    }
}

/// 分批填充网格：扫描路径每批 8 个、批间让出 runloop（约一帧），
/// 不在同一轮同步建满全部图标格。同步路径（fillToken 轮次内
/// gridFillInProgress 为 NO）一次填完。
- (void)fillNextGridBatchWithToken:(NSUInteger)token {
    if (token != self.gridFillToken) {
        return;
    }
    NSInteger total = (NSInteger)self.desktopItems.count;
    NSInteger batchLimit = self.gridFillInProgress ? 4 : total;
    NSInteger built = 0;
    CGFloat pageWidth = self.gridFillPageWidth;
    CGFloat pageHeight = self.gridFillPageHeight;
    NSInteger columns = MAX(1, self.gridFillColumns);
    NSInteger rows = MAX(1, self.gridFillRows);
    NSInteger perPage = MAX(1, self.gridFillPerPage);
    CGFloat cellWidth = pageWidth / (CGFloat)columns;
    CGFloat cellHeight = pageHeight / (CGFloat)rows;
    __weak typeof(self) weakSelf = self;
    while (self.gridFillNextIndex < total && built < batchLimit) {
        NSInteger index = self.gridFillNextIndex;
        self.gridFillNextIndex += 1;
        built += 1;
        @try {
            LCNPDesktopItem *item = self.desktopItems[index];
            NSInteger page = index / perPage;
            NSInteger position = index % perPage;
            NSInteger row = position / columns;
            NSInteger column = position % columns;
#if LCNP_VARIANT == 11
            // K 网格极简格：纯 UIView 色块，无标签/无手势/无图标视图，
            // 不进 pageIconViews（重建靠 tag 清除）。
            (void)item;
            UIView *block = [[UIView alloc] initWithFrame:
                CGRectInset(CGRectMake(page * pageWidth + column * cellWidth,
                                       row * cellHeight, cellWidth, cellHeight),
                            10.0, 10.0)];
            block.tag = 0x4C4B;
            block.backgroundColor =
                [UIColor colorWithRed:0.20 green:0.45 blue:0.95 alpha:1.0];
            block.userInteractionEnabled = NO;
            [self.scrollView addSubview:block];
#else
            LCNPAppIconView *iconView = [[LCNPAppIconView alloc] initWithFrame:
                CGRectMake(page * pageWidth + column * cellWidth,
                           row * cellHeight, cellWidth, cellHeight)];
            if (item.isFolder) {
                [iconView configureWithFolder:item.folder
                                         apps:[self appsForFolder:item.folder]
                                    showsLabel:YES];
            } else {
                [iconView configureWithApp:item.app showsLabel:YES];
            }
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
            if (self.editingDesktop) {
                iconView.editing = YES;
            }
            [self.scrollView addSubview:iconView];
            [self.pageIconViews addObject:iconView];
#endif
        } @catch (NSException *exception) {
            // 单个格子建失败跳过，不挡其余填充。
            continue;
        }
    }
    if (self.gridFillNextIndex < total) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(0.032 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf fillNextGridBatchWithToken:token];
        });
        return;
    }
    [self finishGridFillWithToken:token];
}

- (void)finishGridFillWithToken:(NSUInteger)token {
    if (token != self.gridFillToken) {
        return;
    }
    self.gridFillInProgress = NO;
    @try { [self scheduleIconLoading]; }
    @catch (NSException *exception) {}
    // 角标等填充完再延后刷，不跟建格同一轮。
    [self scheduleDeferredBadgeRefresh];
}

#pragma mark 图标分片加载（主线程）

/// 包内图标在主线程分片加载：Dock 与当前页优先，其余随后；每批少量、
/// 批间让出主线程，桌面先用占位图显示，图标到了再刷新对应格子。
- (void)scheduleIconLoading {
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/I/J/K 填充占位不读图标变体：不排图标加载队列。
    return;
#else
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

    for (LCNPDesktopItem *item in [self dockItems]) {
        if (item.isFolder) {
            for (LCNPAppModel *member in [self appsForFolder:item.folder]) {
                enqueue(member);
            }
        } else {
            enqueue(item.app);
        }
    }
    NSInteger perPage = 4 * [self rowCountForScrollHeight:
        CGRectGetHeight(self.scrollView.bounds)];
    if (perPage > 0 && self.desktopItems.count > 0) {
        NSInteger start = self.currentPage * perPage;
        if (start < 0) {
            start = 0;
        }
        if (start < (NSInteger)self.desktopItems.count) {
            NSInteger end = MIN(start + perPage,
                                (NSInteger)self.desktopItems.count);
            for (NSInteger index = start; index < end; index++) {
                LCNPDesktopItem *item = self.desktopItems[index];
                if (item.isFolder) {
                    for (LCNPAppModel *member in
                         [self appsForFolder:item.folder]) {
                        enqueue(member);
                    }
                } else {
                    enqueue(item.app);
                }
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
    // 首帧稳定后再读包内图标文件，且逐个限速；已停用私有图标生成。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf loadNextIconBatchWithToken:token queue:queue];
    });
#endif
}

- (void)loadNextIconBatchWithToken:(NSUInteger)token
                             queue:(NSMutableArray<LCNPAppModel *> *)queue {
    if (token != self.iconLoadToken) {
        return;
    }
    NSInteger loaded = 0;
    while (queue.count > 0 && loaded < 1) {
        LCNPAppModel *app = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([app cachedIconImage] != nil) {
            continue;
        }
        @autoreleasepool {
        @try {
            (void)[app iconImage];
        } @catch (NSException *exception) {
            // 单个图标失败不挡其余图标，占位图继续显示。
        }
        }
        loaded += 1;
    }
    [self refreshIconViewsFromCache];
    if (queue.count == 0) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)),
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
    for (LCNPAppIconView *iconView in self.folderIconViews) {
        [iconView refreshIconFromCache];
    }
}

- (NSArray<LCNPAppModel *> *)dockApps {
    NSMutableArray<LCNPAppModel *> *result = [NSMutableArray array];
    for (LCNPDesktopItem *item in [self dockItems]) {
        if (!item.isFolder && item.app != nil) {
            [result addObject:item.app];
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
#if LCNP_VARIANT == 9 || LCNP_VARIANT == 11
    // I 只填网格 / K 网格极简格：Dock 容器照常显示但永不建格。
    return;
#endif

    NSArray<LCNPDesktopItem *> *dockItems = [self dockItems];
    CGFloat dockWidth = CGRectGetWidth(self.dockView.bounds);
    CGFloat dockHeight = CGRectGetHeight(self.dockView.bounds);
    if (dockWidth <= 0 || dockItems.count == 0) {
        return;
    }
    CGFloat slotWidth = dockWidth / 4.0;
    __weak typeof(self) weakSelf = self;
    for (NSUInteger index = 0; index < dockItems.count; index++) {
        LCNPAppIconView *iconView = [[LCNPAppIconView alloc] initWithFrame:
            CGRectMake(index * slotWidth, 0.0, slotWidth, dockHeight)];
        LCNPDesktopItem *dockItem = dockItems[index];
        if (dockItem.isFolder) {
            [iconView configureWithFolder:dockItem.folder
                                     apps:[self appsForFolder:dockItem.folder]
                                showsLabel:NO];
        } else {
            [iconView configureWithApp:dockItem.app showsLabel:NO];
        }
        iconView.isDockIcon = YES;
        iconView.onTap = ^(LCNPAppIconView *tapped) {
            [weakSelf handleIconTap:tapped];
        };
        iconView.onLongPressGesture = ^(LCNPAppIconView *pressed,
                                        UIGestureRecognizer *recognizer) {
            [weakSelf handleIconLongPress:pressed recognizer:recognizer];
        };
        // Dock 图标长按同桌面：进抖动编辑并可立即拖动（换位/拖出 Dock）。
        iconView.onDragGesture = ^(LCNPAppIconView *dragged,
                                   UIGestureRecognizer *recognizer) {
            [weakSelf handleIconDrag:dragged recognizer:recognizer];
        };
        if (self.editingDesktop) {
            iconView.editing = YES;
        }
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

#pragma mark 搜索胶囊 <-> 页面圆点（iOS 原生节奏）

/// 圆点该不该露：多屏且（翻页活动/停稳等待中 或 抖动编辑中）。
/// 单屏永远不露圆点，只留搜索胶囊（搜索关掉则槽位空着）。
- (BOOL)shouldShowPageDots {
    return self.pageControl.numberOfPages > 1 &&
           (self.editingDesktop || self.pageDotsHeld);
}

- (void)refreshPageIndicatorAnimated:(BOOL)animated {
    if (self.pageControl == nil || self.searchPillView == nil) {
        return;
    }
    BOOL showDots = [self shouldShowPageDots];
    if (showDots == self.pageDotsShowing && !animated) {
        // 状态没变别打断正在跑的切换动画（布局会频繁进来）。
        // 但搜索开关刚拨动时胶囊 hidden 已在布局/设置处处理。
        return;
    }
    self.pageDotsShowing = showDots;
    self.pageControl.userInteractionEnabled = showDots;
    self.searchPillView.userInteractionEnabled = !showDots;
    void (^changes)(void) = ^{
        self.pageControl.alpha = showDots ? 1.0 : 0.0;
        self.pageControl.transform = showDots
            ? CGAffineTransformIdentity
            : CGAffineTransformMakeScale(0.85, 0.85);
        self.searchPillView.alpha = showDots ? 0.0 : 1.0;
        self.searchPillView.transform = showDots
            ? CGAffineTransformMakeScale(0.80, 0.80)
            : CGAffineTransformIdentity;
    };
    if (animated) {
        [UIView animateWithDuration:0.25
                              delay:0.0
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionCurveEaseOut
                         animations:changes
                         completion:nil];
    } else {
        changes();
    }
}

/// 翻页开始（拖动/点圆点跳页）：圆点立即接管槽位，作废待执行的变回。
- (void)holdPageDots {
    self.pageIndicatorToken += 1;
    self.pageDotsHeld = YES;
    [self refreshPageIndicatorAnimated:YES];
}

/// 停稳后按 iOS 原生节奏等一小会儿再变回搜索胶囊；
/// 期间再翻页或进编辑，旧的延时作废、圆点常驻。
- (void)schedulePageDotsReturnToSearch {
    NSUInteger token = ++self.pageIndicatorToken;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil || token != strongSelf.pageIndicatorToken ||
            strongSelf.editingDesktop ||
            strongSelf.scrollView.isDragging ||
            strongSelf.scrollView.isDecelerating) {
            return;
        }
        strongSelf.pageDotsHeld = NO;
        [strongSelf refreshPageIndicatorAnimated:YES];
    });
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    if (scrollView == self.scrollView) {
        [self holdPageDots];
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == self.folderScrollView) {
        CGFloat pageWidth = CGRectGetWidth(scrollView.bounds);
        if (pageWidth > 0) {
            self.folderPageControl.currentPage =
                (NSInteger)lround(scrollView.contentOffset.x / pageWidth);
        }
        return;
    }
    if (scrollView == self.scrollView) {
        // 当前页亮点实时跟手（updateCurrentPageFromScroll 按偏移取整）。
        [self updateCurrentPageFromScroll];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView == self.scrollView) {
        [self updateCurrentPageFromScroll];
        [self saveCurrentPage];
        [self schedulePageDotsReturnToSearch];
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView
                  willDecelerate:(BOOL)decelerate {
    if (scrollView == self.scrollView && !decelerate) {
        [self updateCurrentPageFromScroll];
        [self saveCurrentPage];
        [self schedulePageDotsReturnToSearch];
    }
}

- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)scrollView {
    if (scrollView == self.scrollView) {
        // 点圆点跳页/编辑拖到边缘翻页的动画停稳后同样走变回节奏
        // （编辑中 schedule 里会拦住，圆点常驻）。
        [self updateCurrentPageFromScroll];
        [self schedulePageDotsReturnToSearch];
    }
}

- (void)handlePageControlChanged:(UIPageControl *)sender {
    CGFloat pageWidth = CGRectGetWidth(self.scrollView.bounds);
    self.currentPage = sender.currentPage;
    [self holdPageDots];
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
    // 文件夹成员：落点用所在文件夹图标（网格或 Dock）。
    for (LCNPFolderModel *folder in self.folders) {
        if (![folder.memberFolderNames containsObject:app.folderName]) {
            continue;
        }
        for (LCNPAppIconView *iconView in self.pageIconViews) {
            if ([iconView.folder.folderID isEqualToString:folder.folderID]) {
                CGRect frame = [self frameInWindowForIconView:iconView];
                if (!CGRectIsEmpty(frame)) {
                    return frame;
                }
            }
        }
        for (LCNPAppIconView *iconView in self.dockIconViews) {
            if ([iconView.folder.folderID isEqualToString:folder.folderID]) {
                return [self frameInWindowForIconView:iconView];
            }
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

#pragma mark 空白手势

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    BOOL isFolderGesture = gestureRecognizer.view == self.folderOverlayView;
    if (isFolderGesture) {
        // 点空白/上滑关文件夹：触点在面板/图标/改名框上不接收。
        UIView *view = touch.view;
        while (view != nil && view != self.folderOverlayView) {
            if (view == self.folderPanelView ||
                [view isKindOfClass:[LCNPAppIconView class]] ||
                [view isKindOfClass:[UITextField class]] ||
                [view isKindOfClass:[UIControl class]]) {
                return NO;
            }
            view = view.superview;
        }
        return self.openFolderID != nil;
    }
    if ((self.searchOverlayView != nil && !self.searchOverlayView.hidden) || self.selectedTab != 0 ||
        self.openFolderID != nil) {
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

#pragma mark 长按图标：iOS 原生抖动编辑 + 立即拖动

/// 长按桌面/Dock 图标：直接进抖动编辑模式并开始拖该图标（iOS 原生），
/// 不再弹 LC 原生菜单。编辑中长按另一个图标同样直接拖它。
- (void)handleIconLongPress:(LCNPAppIconView *)iconView
                 recognizer:(UIGestureRecognizer *)recognizer {
    @try {
        if (iconView == nil || (iconView.app == nil && iconView.folder == nil) || self.launching ||
            self.selectedTab != 0 || (self.searchOverlayView != nil && !self.searchOverlayView.hidden)) {
            return;
        }
        CGPoint point = [recognizer locationInView:self.view];
        if (recognizer.state == UIGestureRecognizerStateBegan) {
            if (self.gridFillInProgress) {
                return;
            }
            if (!self.editingDesktop) {
                [self enterEditMode];
            }
            if (self.editingDesktop) {
                [self beginDragForIconView:iconView atPoint:point];
            }
        } else if (recognizer.state == UIGestureRecognizerStateChanged) {
            if (self.dragSourceIconView == iconView) {
                [self updateDragAtPoint:point];
            }
        } else if (recognizer.state == UIGestureRecognizerStateEnded ||
                   recognizer.state == UIGestureRecognizerStateCancelled ||
                   recognizer.state == UIGestureRecognizerStateFailed) {
            if (self.dragSourceIconView == iconView) {
                [self endDragAtPoint:point
                           cancelled:recognizer.state !=
                                       UIGestureRecognizerStateEnded];
            }
        }
    } @catch (NSException *exception) {
        [self cancelDrag];
    }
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
    // 网格还在分批填充时格子不全，进编辑会让拖动索引对不上；填完再进。
    if (self.editingDesktop || self.launching || self.gridFillInProgress) {
        return;
    }
    @try {
        self.editingDesktop = YES;
        // 抖动编辑中圆点常驻（同 iOS），搜索胶囊让位。
        self.pageIndicatorToken += 1;
        [self refreshPageIndicatorAnimated:YES];
        // 首次进编辑就把当前顺序冻成自定义排序，之后新应用追加末尾。
        if (LCNPCustomOrderFolderNames().count == 0) {
            LCNPSaveDesktopItemOrder(self.desktopItems);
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
        for (LCNPAppIconView *iconView in self.folderIconViews) {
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
    // 退出编辑：圆点按停稳节奏变回搜索胶囊（还在翻页则等停稳）。
    if (self.scrollView.isDragging || self.scrollView.isDecelerating) {
        [self holdPageDots];
    } else {
        [self schedulePageDotsReturnToSearch];
    }
    for (LCNPAppIconView *iconView in self.pageIconViews) {
        iconView.editing = NO;
        iconView.alpha = 1.0;
    }
    for (LCNPAppIconView *iconView in self.dockIconViews) {
        iconView.editing = NO;
        iconView.alpha = 1.0;
    }
    for (LCNPAppIconView *iconView in self.folderIconViews) {
        iconView.editing = NO;
        iconView.alpha = 1.0;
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
    LCNPSaveDesktopItemOrder(self.desktopItems);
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
        // 文件夹成员同步清理（只剩 1 个自动解散、空夹删除）。
        [self reconcileFoldersAndItems];
        [self rebuildGridAndDock];
        if (self.openFolderID != nil) {
            [self rebuildFolderContents];
        }
    } @catch (NSException *exception) {
        [self showMessage:@"隐藏失败，请回 LC 原生界面操作"];
    }
}

#pragma mark 编辑拖动换位（网格跨页 + Dock 拖入/拖出/换位）

- (void)handleIconDrag:(LCNPAppIconView *)iconView
            recognizer:(UIGestureRecognizer *)recognizer {
    @try {
        if (!self.editingDesktop || iconView == nil) {
            return;
        }
        CGPoint point = [recognizer locationInView:self.view];
        if (recognizer.state == UIGestureRecognizerStateBegan) {
            [self beginDragForIconView:iconView atPoint:point];
        } else if (recognizer.state == UIGestureRecognizerStateChanged) {
            if (self.dragSourceIconView == iconView) {
                [self updateDragAtPoint:point];
            }
        } else if (recognizer.state == UIGestureRecognizerStateEnded ||
                   recognizer.state == UIGestureRecognizerStateCancelled ||
                   recognizer.state == UIGestureRecognizerStateFailed) {
            if (self.dragSourceIconView == iconView) {
                [self endDragAtPoint:point
                           cancelled:recognizer.state !=
                                       UIGestureRecognizerStateEnded];
            }
        }
    } @catch (NSException *exception) {
        [self cancelDrag];
    }
}

- (void)beginDragForIconView:(LCNPAppIconView *)iconView atPoint:(CGPoint)point {
    if (self.dragCloneView != nil || (iconView.app == nil && iconView.folder == nil)) {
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
    self.draggingItem = iconView.folder != nil
        ? [LCNPDesktopItem itemWithFolder:iconView.folder]
        : [LCNPDesktopItem itemWithApp:iconView.app];
    // 网格拖动用 desktopItems 里的同一对象，换位才对得上。
    if (!iconView.isDockIcon) {
        for (LCNPDesktopItem *item in self.desktopItems) {
            if ([[item orderToken] isEqualToString:
                    [self.draggingItem orderToken]]) {
                self.draggingItem = item;
                break;
            }
        }
    }
    self.dragFromDock = iconView.isDockIcon;
    self.dragOriginalApps = [self.apps copy];
    self.dragOriginalItems = [self.desktopItems copy];
    NSMutableArray<LCNPFolderModel *> *folderCopies = [NSMutableArray array];
    for (LCNPFolderModel *folder in self.folders) {
        [folderCopies addObject:[folder copyModel]];
    }
    self.dragOriginalFolders = folderCopies;
    self.folderHoverTargetView = nil;
    self.folderHoverArmed = NO;
    self.folderHoverToken += 1;
    NSMutableArray<NSString *> *dockNames = [NSMutableArray array];
    for (LCNPDesktopItem *dockItem in [self dockItems]) {
        NSString *token = [dockItem orderToken];
        if (token.length > 0) {
            [dockNames addObject:token];
        }
    }
    self.dragOriginalDockNames = dockNames;
    self.dragDockOrderWasCustom = LCNPDockOrderFolderNames() != nil;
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

/// Dock 在桌面视图坐标系里的 frame；Dock 关掉/隐藏时返回空。
- (CGRect)dockFrameInDesktopView {
    if (self.dockView == nil || self.dockView.hidden ||
        ![LCNPSettings dockEnabled]) {
        return CGRectZero;
    }
    return [self.dockView convertRect:self.dockView.bounds toView:self.view];
}

/// 触点是否悬在 Dock 上（上下各放宽一点，拖进 Dock 不用瞄太准）。
- (BOOL)isPointOverDock:(CGPoint)point {
    CGRect dockFrame = [self dockFrameInDesktopView];
    if (CGRectIsEmpty(dockFrame)) {
        return NO;
    }
    return CGRectContainsPoint(CGRectInset(dockFrame, 0.0, -10.0), point);
}

/// 触点对应的 Dock 插入位（0..当前 Dock 图标数，含末尾追加位）。
- (NSInteger)dockInsertionIndexAtPoint:(CGPoint)point {
    CGRect dockFrame = [self dockFrameInDesktopView];
    CGFloat slotWidth = CGRectGetWidth(dockFrame) / 4.0;
    if (slotWidth <= 0) {
        return 0;
    }
    NSInteger index = (NSInteger)floor(
        (point.x - CGRectGetMinX(dockFrame)) / slotWidth + 0.5);
    NSInteger count = (NSInteger)[self dockItems].count;
    return MAX(0, MIN(index, count));
}

/// Dock 第 index 个槽位在桌面视图坐标系里的 frame（落位动画目标）。
- (CGRect)dockSlotFrameInDesktopView:(NSInteger)index {
    CGRect dockFrame = [self dockFrameInDesktopView];
    CGFloat slotWidth = CGRectGetWidth(dockFrame) / 4.0;
    index = MAX(0, MIN(index, 3));
    return CGRectMake(CGRectGetMinX(dockFrame) + index * slotWidth,
                      CGRectGetMinY(dockFrame),
                      slotWidth, CGRectGetHeight(dockFrame));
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
    if (self.desktopItems.count == 0) {
        return 0;
    }
    return MAX(0, MIN(index, (NSInteger)self.desktopItems.count - 1));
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
            // pageIconViews 顺序与 desktopItems 对应关系在换位时同步维护。
            iconView.frame = [strongSelf cellFrameInScrollForIndex:index];
        }
    } completion:nil];
}

/// 拖应用悬停在另一个应用/文件夹图标中心时，停留片刻武装建夹/入夹：
/// 目标放大成文件夹预览，松手建夹/加入；移开即解除并恢复换位。
/// 快速划过只换位（同 iOS 原生节奏）。
- (LCNPAppIconView *)folderHoverTargetAtPoint:(CGPoint)point {
    if (self.draggingApp == nil) {
        return nil;
    }
    NSMutableArray<LCNPAppIconView *> *candidates = [NSMutableArray array];
    [candidates addObjectsFromArray:self.pageIconViews];
    [candidates addObjectsFromArray:self.dockIconViews];
    for (LCNPAppIconView *iconView in candidates) {
        if (iconView == self.dragSourceIconView || iconView.alpha < 0.5 ||
            (iconView.app == nil && iconView.folder == nil)) {
            continue;
        }
        if (iconView.app != nil &&
            [iconView.app.folderName isEqualToString:
                self.draggingApp.folderName]) {
            continue;
        }
        CGRect iconFrame = [iconView convertRect:[iconView iconImageFrameInBounds]
                                          toView:self.view];
        // 只认当前可见区域内的图标（其他页的格子坐标在屏外）。
        if (!CGRectIntersectsRect(iconFrame, self.view.bounds)) {
            continue;
        }
        if (CGRectContainsPoint(CGRectInset(iconFrame, 6.0, 6.0), point)) {
            return iconView;
        }
    }
    return nil;
}

- (void)clearFolderHover {
    if (self.folderHoverTargetView != nil) {
        LCNPAppIconView *target = self.folderHoverTargetView;
        [UIView animateWithDuration:0.2 animations:^{
            target.transform = CGAffineTransformIdentity;
        }];
    }
    self.folderHoverTargetView = nil;
    self.folderHoverArmed = NO;
    self.folderHoverToken += 1;
}

- (void)updateFolderHoverAtPoint:(CGPoint)point {
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/H/I/J/K 文件夹全关：拖动不武装建文件夹/入文件夹。
    return;
#else
    LCNPAppIconView *target = [self folderHoverTargetAtPoint:point];
    self.folderHoverPoint = point;
    if (target == nil) {
        if (self.folderHoverTargetView != nil) {
            [self clearFolderHover];
        }
        return;
    }
    if (target == self.folderHoverTargetView) {
        return;
    }
    [self clearFolderHover];
    self.folderHoverTargetView = target;
    NSUInteger token = ++self.folderHoverToken;
    __weak typeof(self) weakSelf = self;
    __weak LCNPAppIconView *weakTarget = target;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf == nil || token != strongSelf.folderHoverToken ||
            strongSelf.folderHoverTargetView != weakTarget ||
            strongSelf.dragCloneView == nil) {
            return;
        }
        // 停留够久：武装，目标放大成文件夹预览（同 iOS）。
        strongSelf.folderHoverArmed = YES;
        if (@available(iOS 10.0, *)) {
            UIImpactFeedbackGenerator *feedback =
                [[UIImpactFeedbackGenerator alloc]
                    initWithStyle:UIImpactFeedbackStyleLight];
            [feedback impactOccurred];
        }
        [UIView animateWithDuration:0.25
                              delay:0.0
             usingSpringWithDamping:0.75
              initialSpringVelocity:0.3
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            weakTarget.transform = CGAffineTransformMakeScale(1.18, 1.18);
        } completion:nil];
    });
#endif
}

- (void)updateDragAtPoint:(CGPoint)point {
    UIView *clone = self.dragCloneView;
    if (clone == nil || self.draggingItem == nil) {
        return;
    }
    clone.center = CGPointMake(point.x - self.dragTouchOffset.x,
                               point.y - self.dragTouchOffset.y);

    // 拖应用悬停目标图标中心：先停留判定建夹，不搅网格顺序。
    [self updateFolderHoverAtPoint:point];
    if (self.folderHoverTargetView != nil) {
        return;
    }

    // 悬在 Dock 上时不搅网格顺序，松手才决定进 Dock/换位；
    // 不在网格区（搜索栏、页码点、标签栏一带）也不换位。
    if ([self isPointOverDock:point] ||
        !CGRectContainsPoint(self.scrollView.frame, point)) {
        return;
    }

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

    NSInteger targetIndex = [self dragTargetIndexAtPoint:point];
    NSInteger currentIndex =
        (NSInteger)[self.desktopItems indexOfObject:self.draggingItem];
    if (targetIndex < 0 || currentIndex == NSNotFound ||
        targetIndex == currentIndex) {
        return;
    }
    LCNPDesktopItem *moving = self.desktopItems[currentIndex];
    [self.desktopItems removeObjectAtIndex:(NSUInteger)currentIndex];
    [self.desktopItems insertObject:moving atIndex:(NSUInteger)targetIndex];
    if (currentIndex < (NSInteger)self.pageIconViews.count &&
        targetIndex < (NSInteger)self.pageIconViews.count) {
        LCNPAppIconView *movingView = self.pageIconViews[currentIndex];
        [self.pageIconViews removeObjectAtIndex:(NSUInteger)currentIndex];
        [self.pageIconViews insertObject:movingView
                                 atIndex:(NSUInteger)targetIndex];
    }
    LCNPSaveDesktopItemOrder(self.desktopItems);
    [self layoutPageIconViewsAnimated];
    if (@available(iOS 10.0, *)) {
        UISelectionFeedbackGenerator *feedback =
            [[UISelectionFeedbackGenerator alloc] init];
        [feedback selectionChanged];
    }
}

/// 还原拖动开始时的网格/Dock/文件夹结构（取消拖动用），并重建对齐。
- (void)restoreDragSnapshot {
    if (self.dragOriginalFolders != nil) {
        NSMutableArray<LCNPFolderModel *> *copies = [NSMutableArray array];
        for (LCNPFolderModel *folder in self.dragOriginalFolders) {
            [copies addObject:[folder copyModel]];
        }
        self.folders = copies;
        LCNPSaveFolders(self.folders);
    }
    if (self.dragOriginalItems != nil) {
        self.desktopItems =
            [NSMutableArray arrayWithArray:self.dragOriginalItems];
        LCNPSaveDesktopItemOrder(self.desktopItems);
    }
    if (self.dragDockOrderWasCustom) {
        LCNPSaveDockOrder(self.dragOriginalDockNames ?: @[]);
    } else {
        LCNPClearDockOrder();
    }
    [self rebuildGridAndDock];
}

/// 松手建夹/入夹。target 为悬停武装的目标图标（网格或 Dock）。
- (CGRect)performFolderDropOnTarget:(LCNPAppIconView *)target
                        draggedApp:(LCNPAppModel *)draggedApp {
    CGRect targetFrame = [target convertRect:target.bounds toView:self.view];
    NSMutableArray<NSString *> *dockTokens = [NSMutableArray array];
    for (LCNPDesktopItem *dockItem in [self dockItems]) {
        [dockTokens addObject:[dockItem orderToken]];
    }
    // 被拖应用从网格与 Dock 单独占位里都撤下（进文件夹后只在夹里）。
    for (NSInteger index = (NSInteger)self.desktopItems.count - 1;
         index >= 0; index--) {
        LCNPDesktopItem *item = self.desktopItems[index];
        if (!item.isFolder &&
            [item.app.folderName isEqualToString:draggedApp.folderName]) {
            [self.desktopItems removeObjectAtIndex:(NSUInteger)index];
        }
    }
    [dockTokens removeObject:draggedApp.folderName];

    if (target.folder != nil) {
        if (![target.folder.memberFolderNames
                containsObject:draggedApp.folderName]) {
            [target.folder.memberFolderNames addObject:draggedApp.folderName];
        }
    } else {
        LCNPFolderModel *folder = [[LCNPFolderModel alloc] init];
        folder.folderID = [[NSUUID UUID] UUIDString];
        folder.name = @"文件夹";
        folder.memberFolderNames = [NSMutableArray arrayWithObjects:
            target.app.folderName, draggedApp.folderName, nil];
        [self.folders addObject:folder];
        if (target.isDockIcon) {
            NSInteger dockIndex =
                (NSInteger)[dockTokens indexOfObject:target.app.folderName];
            NSString *token = [@"LCNPFolder:" stringByAppendingString:
                folder.folderID];
            if (dockIndex != NSNotFound) {
                dockTokens[dockIndex] = token;
            } else if (dockTokens.count < 4) {
                [dockTokens addObject:token];
            }
            // 目标应用的网格格撤下，文件夹只在 Dock 占位。
            for (NSInteger index = (NSInteger)self.desktopItems.count - 1;
                 index >= 0; index--) {
                LCNPDesktopItem *item = self.desktopItems[index];
                if (!item.isFolder &&
                    [item.app.folderName isEqualToString:
                        target.app.folderName]) {
                    [self.desktopItems removeObjectAtIndex:(NSUInteger)index];
                }
            }
        } else {
            for (NSInteger index = 0;
                 index < (NSInteger)self.desktopItems.count; index++) {
                LCNPDesktopItem *item = self.desktopItems[index];
                if (!item.isFolder &&
                    [item.app.folderName isEqualToString:
                        target.app.folderName]) {
                    self.desktopItems[index] =
                        [LCNPDesktopItem itemWithFolder:folder];
                    break;
                }
            }
            [dockTokens removeObject:target.app.folderName];
        }
    }
    LCNPSaveFolders(self.folders);
    LCNPSaveDesktopItemOrder(self.desktopItems);
    LCNPSaveDockOrder(dockTokens);
    return targetFrame;
}

- (void)endDragAtPoint:(CGPoint)point cancelled:(BOOL)cancelled {
    UIView *clone = self.dragCloneView;
    LCNPAppIconView *source = self.dragSourceIconView;
    LCNPAppModel *app = self.draggingApp;
    LCNPDesktopItem *item = self.draggingItem;
    NSString *token = [item orderToken];
    BOOL fromDock = self.dragFromDock;
    LCNPAppIconView *hoverTarget = self.folderHoverTargetView;
    BOOL folderDrop = !cancelled && self.folderHoverArmed &&
        hoverTarget != nil && app != nil &&
        [self folderHoverTargetAtPoint:point] == hoverTarget;
    if (clone == nil) {
        return;
    }
    self.dragCloneView = nil;
    self.dragSourceIconView = nil;
    self.draggingApp = nil;
    self.draggingItem = nil;
    self.dragFromDock = NO;
    self.scrollView.scrollEnabled = YES;
    [self clearFolderHover];

    BOOL dropOnDock = !cancelled && token.length > 0 &&
        [self isPointOverDock:point];
    BOOL dropOnGrid = !cancelled && token.length > 0 &&
        CGRectContainsPoint(self.scrollView.frame, point);
    BOOL dockChanged = NO;
    CGRect targetFrame = clone.frame;

    if (cancelled) {
        if (fromDock) {
            NSInteger index = (NSInteger)[self.dragOriginalDockNames
                indexOfObject:token];
            targetFrame = [self dockSlotFrameInDesktopView:
                index == NSNotFound ? 0 : index];
        } else {
            NSInteger index = NSNotFound;
            for (NSInteger i = 0;
                 i < (NSInteger)self.dragOriginalItems.count; i++) {
                if ([[self.dragOriginalItems[i] orderToken]
                        isEqualToString:token]) {
                    index = i;
                    break;
                }
            }
            if (index != NSNotFound) {
                CGRect cellFrame = [self cellFrameInScrollForIndex:index];
                targetFrame = [self.scrollView convertRect:cellFrame
                                                     toView:self.view];
            }
        }
        [self restoreDragSnapshot];
    } else if (folderDrop) {
        targetFrame = [self performFolderDropOnTarget:hoverTarget
                                          draggedApp:app];
        dockChanged = YES;
        self.needsRebuild = YES;
    } else if (dropOnDock) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (LCNPDesktopItem *dockItem in [self dockItems]) {
            [names addObject:[dockItem orderToken]];
        }
        NSInteger insertion = [self dockInsertionIndexAtPoint:point];
        NSInteger existing = (NSInteger)[names indexOfObject:token];
        if (existing != NSNotFound) {
            [names removeObjectAtIndex:(NSUInteger)existing];
            if (insertion > existing) {
                insertion -= 1;
            }
        }
        insertion = MAX(0, MIN(insertion, (NSInteger)names.count));
        [names insertObject:token atIndex:(NSUInteger)insertion];
        while (names.count > 4) {
            NSString *evicted = names.lastObject;
            [names removeLastObject];
            // 被挤出的文件夹回网格末尾（应用本来就在网格里）。
            if ([evicted hasPrefix:@"LCNPFolder:"]) {
                LCNPFolderModel *folder = [self folderWithID:
                    [evicted substringFromIndex:@"LCNPFolder:".length]];
                BOOL inGrid = NO;
                for (LCNPDesktopItem *gridItem in self.desktopItems) {
                    if ([[gridItem orderToken] isEqualToString:evicted]) {
                        inGrid = YES;
                        break;
                    }
                }
                if (folder != nil && !inGrid) {
                    [self.desktopItems addObject:
                        [LCNPDesktopItem itemWithFolder:folder]];
                }
            }
        }
        // 文件夹拖进 Dock 后只在 Dock 占位，网格格撤下（应用保留网格格）。
        if (item.isFolder && !fromDock) {
            [self.desktopItems removeObject:item];
            self.needsRebuild = YES;
        }
        LCNPSaveDockOrder(names);
        LCNPSaveDesktopItemOrder(self.desktopItems);
        dockChanged = YES;
        NSInteger finalIndex = (NSInteger)[names indexOfObject:token];
        targetFrame = [self dockSlotFrameInDesktopView:
            finalIndex == NSNotFound ? insertion : finalIndex];
    } else if (fromDock && dropOnGrid) {
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (LCNPDesktopItem *dockItem in [self dockItems]) {
            NSString *dockToken = [dockItem orderToken];
            if (![dockToken isEqualToString:token]) {
                [names addObject:dockToken];
            }
        }
        LCNPSaveDockOrder(names);
        dockChanged = YES;
        NSInteger index =
            (NSInteger)[self.desktopItems indexOfObject:item];
        if (index == NSNotFound) {
            // Dock 文件夹拖回网格：插入触点位置。
            index = [self dragTargetIndexAtPoint:point];
            index = MAX(0, MIN(index, (NSInteger)self.desktopItems.count));
            [self.desktopItems insertObject:item atIndex:(NSUInteger)index];
            self.needsRebuild = YES;
        }
        if (index != NSNotFound) {
            CGRect cellFrame = [self cellFrameInScrollForIndex:index];
            targetFrame = [self.scrollView convertRect:cellFrame
                                                 toView:self.view];
        }
        LCNPSaveDesktopItemOrder(self.desktopItems);
    } else if (fromDock) {
        NSInteger index = (NSInteger)[self.dragOriginalDockNames
            indexOfObject:token];
        targetFrame = [self dockSlotFrameInDesktopView:
            index == NSNotFound ? 0 : index];
    } else {
        NSInteger index = source != nil
            ? (NSInteger)[self.pageIconViews indexOfObject:source]
            : NSNotFound;
        if (index != NSNotFound) {
            CGRect cellFrame = [self cellFrameInScrollForIndex:index];
            targetFrame = [self.scrollView convertRect:cellFrame
                                                 toView:self.view];
        }
    }

    self.dragOriginalApps = nil;
    self.dragOriginalItems = nil;
    self.dragOriginalFolders = nil;
    self.dragOriginalDockNames = nil;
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
        if (strongSelf == nil) {
            return;
        }
        if (strongSelf.needsRebuild) {
            strongSelf.needsRebuild = NO;
            [strongSelf rebuildGridAndDock];
        } else if (dockChanged) {
            [strongSelf rebuildDock];
        }
    }];
    if (!cancelled) {
        LCNPSaveDesktopItemOrder(self.desktopItems);
    }
}

- (void)cancelDrag {
    UIView *clone = self.dragCloneView;
    LCNPAppIconView *source = self.dragSourceIconView;
    BOOL hadDrag = clone != nil;
    self.dragCloneView = nil;
    self.dragSourceIconView = nil;
    self.draggingApp = nil;
    self.draggingItem = nil;
    self.dragFromDock = NO;
    self.scrollView.scrollEnabled = YES;
    [self clearFolderHover];
    [clone removeFromSuperview];
    source.alpha = 1.0;
    if (hadDrag) {
        [self restoreDragSnapshot];
    }
    self.dragOriginalApps = nil;
    self.dragOriginalItems = nil;
    self.dragOriginalFolders = nil;
    self.dragOriginalDockNames = nil;
}

/// 长按桌面空白处进抖动编辑模式（同 iOS 原生，长按图标同款）。
/// 编辑模式顶部有「插件设置 / 回 LC」胶囊，设置页也有回 LC 入口。
- (void)handleBlankLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan || self.launching ||
        self.selectedTab != 0 || (self.searchOverlayView != nil && !self.searchOverlayView.hidden) ||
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
        // 已有弹窗还在消失动画中时提示会被吞，延迟重试几次再放弃。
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
        if (iconView.folder != nil) {
            [self openFolder:iconView.folder fromIconView:iconView];
            return;
        }
        if (iconView.app == nil || self.editingDesktop) {
            return;
        }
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
    [self closeFolderAnimated:NO];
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

#pragma mark 文件夹打开面板（iOS 原生：模糊变暗 + 面板展开 + 改名 + 分页网格）

- (void)setupFolderOverlay {
    if (self.folderOverlayView != nil) { return; }
    self.folderOverlayView = [[UIView alloc] initWithFrame:self.view.bounds];
    self.folderOverlayView.hidden = YES;
    self.folderOverlayView.alpha = 0.0;
    self.folderOverlayView.layer.zPosition = 40.0;
    [self.view addSubview:self.folderOverlayView];

    UIBlurEffect *blur =
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    UIVisualEffectView *backdrop =
        [[UIVisualEffectView alloc] initWithEffect:blur];
    backdrop.frame = self.folderOverlayView.bounds;
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                UIViewAutoresizingFlexibleHeight;
    [self.folderOverlayView addSubview:backdrop];
    UIView *dim = [[UIView alloc] initWithFrame:self.folderOverlayView.bounds];
    dim.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.28];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                           UIViewAutoresizingFlexibleHeight;
    [self.folderOverlayView addSubview:dim];

    UIBlurEffect *panelBlur =
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    self.folderPanelView = [[UIVisualEffectView alloc] initWithEffect:panelBlur];
    self.folderPanelView.layer.cornerRadius = 28.0;
    self.folderPanelView.clipsToBounds = YES;
    self.folderPanelView.layer.borderWidth = 0.5;
    self.folderPanelView.layer.borderColor =
        [UIColor colorWithWhite:1.0 alpha:0.22].CGColor;
    [self.folderOverlayView addSubview:self.folderPanelView];

    self.folderTitleField = [[UITextField alloc] initWithFrame:CGRectZero];
    self.folderTitleField.font =
        [UIFont systemFontOfSize:20.0 weight:UIFontWeightSemibold];
    self.folderTitleField.textColor = [UIColor whiteColor];
    self.folderTitleField.tintColor = [UIColor whiteColor];
    self.folderTitleField.textAlignment = NSTextAlignmentCenter;
    self.folderTitleField.returnKeyType = UIReturnKeyDone;
    self.folderTitleField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.folderTitleField.delegate = self;
    self.folderTitleField.accessibilityLabel = @"文件夹名称，点按改名";
    [self.folderTitleField addTarget:self
                              action:@selector(handleFolderRenameEnd)
                    forControlEvents:UIControlEventEditingDidEnd];
    [self.folderPanelView.contentView addSubview:self.folderTitleField];

    self.folderScrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.folderScrollView.pagingEnabled = YES;
    self.folderScrollView.showsHorizontalScrollIndicator = NO;
    self.folderScrollView.showsVerticalScrollIndicator = NO;
    self.folderScrollView.backgroundColor = [UIColor clearColor];
    self.folderScrollView.delegate = self;
    [self.folderPanelView.contentView addSubview:self.folderScrollView];

    self.folderPageControl = [[UIPageControl alloc] initWithFrame:CGRectZero];
    self.folderPageControl.currentPageIndicatorTintColor = [UIColor whiteColor];
    self.folderPageControl.pageIndicatorTintColor =
        [UIColor colorWithWhite:1.0 alpha:0.38];
    self.folderPageControl.hidesForSinglePage = YES;
    self.folderPageControl.userInteractionEnabled = NO;
    [self.folderPanelView.contentView addSubview:self.folderPageControl];

    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handleFolderBackdropTap)];
    tap.delegate = self;
    tap.cancelsTouchesInView = NO;
    [self.folderOverlayView addGestureRecognizer:tap];
    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                action:@selector(handleFolderSwipe:)];
    pan.delegate = self;
    pan.cancelsTouchesInView = NO;
    [self.folderOverlayView addGestureRecognizer:pan];
}

- (void)layoutFolderOverlay {
    if (self.folderOverlayView == nil) {
        return;
    }
    CGRect bounds = self.view.bounds;
    self.folderOverlayView.frame = bounds;
    CGFloat width = CGRectGetWidth(bounds);
    CGFloat height = CGRectGetHeight(bounds);
    CGFloat panelWidth = MIN(width - 40.0, 380.0);
    CGFloat panelHeight = MIN(height - 150.0, 420.0);
    self.folderPanelView.bounds = CGRectMake(0.0, 0.0, panelWidth, panelHeight);
    self.folderPanelView.center = CGPointMake(width / 2.0, height / 2.0 - 10.0);
    self.folderTitleField.frame = CGRectMake(20.0, 14.0, panelWidth - 40.0, 34.0);
    CGFloat scrollY = 56.0;
    CGFloat scrollHeight = panelHeight - scrollY - 30.0;
    self.folderScrollView.frame = CGRectMake(0.0, scrollY,
                                             panelWidth, scrollHeight);
    self.folderPageControl.frame = CGRectMake(0.0, panelHeight - 28.0,
                                              panelWidth, 20.0);
    [self layoutFolderIconViewsAnimated:NO];
}

- (void)layoutFolderIconViewsAnimated:(BOOL)animated {
    CGFloat panelWidth = CGRectGetWidth(self.folderPanelView.bounds);
    CGFloat scrollHeight = CGRectGetHeight(self.folderScrollView.bounds);
    if (panelWidth <= 0 || scrollHeight <= 0) {
        return;
    }
    CGFloat cellWidth = panelWidth / 3.0;
    CGFloat cellHeight = scrollHeight / 3.0;
    NSInteger perPage = 9;
    NSInteger pageCount = MAX(1, (NSInteger)ceil(
        (double)self.folderIconViews.count / (double)perPage));
    void (^changes)(void) = ^{
        for (NSInteger index = 0;
             index < (NSInteger)self.folderIconViews.count; index++) {
            NSInteger page = index / perPage;
            NSInteger position = index % perPage;
            NSInteger row = position / 3;
            NSInteger column = position % 3;
            self.folderIconViews[index].frame = CGRectMake(
                page * panelWidth + column * cellWidth, row * cellHeight,
                cellWidth, cellHeight);
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.3
                              delay:0.0
             usingSpringWithDamping:0.85
              initialSpringVelocity:0.2
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:changes
                         completion:nil];
    } else {
        changes();
    }
    self.folderScrollView.contentSize =
        CGSizeMake(panelWidth * pageCount, scrollHeight);
    self.folderPageControl.numberOfPages = pageCount;
}

- (void)rebuildFolderContents {
    LCNPFolderModel *folder = [self folderWithID:self.openFolderID];
    for (LCNPAppIconView *iconView in self.folderIconViews) {
        [iconView removeFromSuperview];
    }
    [self.folderIconViews removeAllObjects];
    if (folder == nil) {
        return;
    }
    if (!self.folderTitleField.isFirstResponder) {
        self.folderTitleField.text = folder.name;
    }
    __weak typeof(self) weakSelf = self;
    for (LCNPAppModel *app in [self appsForFolder:folder]) {
        LCNPAppIconView *iconView =
            [[LCNPAppIconView alloc] initWithFrame:CGRectZero];
        [iconView configureWithApp:app showsLabel:YES];
        iconView.isDockIcon = NO;
        iconView.onTap = ^(LCNPAppIconView *tapped) {
            [weakSelf handleFolderIconTap:tapped];
        };
        iconView.onLongPressGesture = ^(LCNPAppIconView *pressed,
                                        UIGestureRecognizer *recognizer) {
            [weakSelf handleFolderIconGesture:pressed recognizer:recognizer];
        };
        iconView.onDragGesture = ^(LCNPAppIconView *dragged,
                                   UIGestureRecognizer *recognizer) {
            [weakSelf handleFolderIconGesture:dragged recognizer:recognizer];
        };
        iconView.onMinusTap = ^(LCNPAppIconView *pressed) {
            [weakSelf handleMinusTapForIconView:pressed];
        };
        iconView.editing = self.editingDesktop;
        [self.folderScrollView addSubview:iconView];
        [self.folderIconViews addObject:iconView];
    }
    [self layoutFolderIconViewsAnimated:NO];
    [self scheduleIconLoading];
}

- (void)openFolder:(LCNPFolderModel *)folder
      fromIconView:(LCNPAppIconView *)iconView {
#if LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
    // G/H/I/J/K 文件夹全关：不建文件夹覆盖层。
    return;
#else
    @try {
        if (folder == nil || self.launching || self.selectedTab != 0) {
            return;
        }
        [self setupFolderOverlay];
        self.openFolderID = folder.folderID;
        [self rebuildFolderContents];
        [self layoutFolderOverlay];
        self.folderOverlayView.hidden = NO;
        [self.view bringSubviewToFront:self.folderOverlayView];
        [self.view bringSubviewToFront:self.tabBarView];
        self.folderOverlayView.alpha = 0.0;
        self.folderPanelView.transform = CGAffineTransformMakeScale(0.55, 0.55);
        self.folderPanelView.alpha = 0.0;
        if (@available(iOS 10.0, *)) {
            UIImpactFeedbackGenerator *feedback =
                [[UIImpactFeedbackGenerator alloc]
                    initWithStyle:UIImpactFeedbackStyleLight];
            [feedback impactOccurred];
        }
        [UIView animateWithDuration:0.38
                              delay:0.0
             usingSpringWithDamping:0.82
              initialSpringVelocity:0.25
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.folderOverlayView.alpha = 1.0;
            self.folderPanelView.alpha = 1.0;
            self.folderPanelView.transform = CGAffineTransformIdentity;
        } completion:nil];
    } @catch (NSException *exception) {
        self.folderOverlayView.hidden = YES;
        self.openFolderID = nil;
    }
#endif
}

- (void)handleFolderRenameEnd {
    LCNPFolderModel *folder = [self folderWithID:self.openFolderID];
    if (folder == nil) {
        return;
    }
    NSString *name = [self.folderTitleField.text
        stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name.length == 0) {
        self.folderTitleField.text = folder.name;
        return;
    }
    folder.name = name;
    LCNPSaveFolders(self.folders);
    [self rebuildGridAndDock];
}

- (void)closeFolderAnimated:(BOOL)animated {
    if (self.folderOverlayView == nil || self.folderOverlayView.hidden) {
        self.openFolderID = nil;
        return;
    }
    [self handleFolderRenameEnd];
    [self.folderTitleField resignFirstResponder];
    self.openFolderID = nil;
    void (^finish)(void) = ^{
        self.folderOverlayView.hidden = YES;
        self.folderOverlayView.alpha = 0.0;
        self.folderPanelView.transform = CGAffineTransformIdentity;
        self.folderPanelView.alpha = 1.0;
    };
    if (!animated) {
        finish();
        return;
    }
    [UIView animateWithDuration:0.28
                          delay:0.0
         usingSpringWithDamping:0.88
          initialSpringVelocity:0.0
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.folderOverlayView.alpha = 0.0;
        self.folderPanelView.transform = CGAffineTransformMakeScale(0.6, 0.6);
    } completion:^(BOOL finished) {
        finish();
    }];
}

- (void)handleFolderBackdropTap {
    [self closeFolderAnimated:YES];
}

- (void)handleFolderSwipe:(UIPanGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateChanged &&
        recognizer.state != UIGestureRecognizerStateEnded) {
        return;
    }
    CGPoint translation = [recognizer translationInView:self.view];
    if (translation.y < -56.0 || translation.y > 72.0) {
        [self closeFolderAnimated:YES];
    }
}

- (void)handleFolderIconTap:(LCNPAppIconView *)iconView {
    if (iconView.app == nil || self.editingDesktop) {
        return;
    }
    CGRect frame = [iconView convertRect:[iconView iconImageFrameInBounds]
                                  toView:nil];
    LCNPAppModel *app = iconView.app;
    [self closeFolderAnimated:NO];
    [self launchApp:app fromRect:frame];
}

/// 文件夹内拖动：夹内换位；拖出面板即关夹转桌面拖动（落网格/Dock/
/// 另一个文件夹都走桌面拖动逻辑）；取消还原拖动前结构。
- (void)handleFolderIconGesture:(LCNPAppIconView *)iconView
                     recognizer:(UIGestureRecognizer *)recognizer {
    @try {
        if (iconView == nil || iconView.app == nil || self.launching) {
            return;
        }
        CGPoint point = [recognizer locationInView:self.view];
        if (recognizer.state == UIGestureRecognizerStateBegan) {
            if (self.folderDragCloneView != nil ||
                self.dragCloneView != nil) {
                return;
            }
            if (!self.editingDesktop) {
                [self enterEditMode];
                for (LCNPAppIconView *folderIcon in self.folderIconViews) {
                    folderIcon.editing = YES;
                }
            }
            UIView *clone = [iconView snapshotViewAfterScreenUpdates:NO];
            if (clone == nil) {
                return;
            }
            CGRect cellFrame = [iconView convertRect:iconView.bounds
                                              toView:self.view];
            clone.frame = cellFrame;
            clone.layer.shadowColor = [UIColor blackColor].CGColor;
            clone.layer.shadowOpacity = 0.35;
            clone.layer.shadowRadius = 16.0;
            clone.layer.shadowOffset = CGSizeMake(0.0, 10.0);
            clone.userInteractionEnabled = NO;
            [self.view addSubview:clone];
            self.folderDragCloneView = clone;
            self.folderDragApp = iconView.app;
            self.folderDragEscaped = NO;
            self.folderDragTouchOffset =
                CGPointMake(point.x - CGRectGetMidX(cellFrame),
                            point.y - CGRectGetMidY(cellFrame));
            iconView.alpha = 0.0;
            [UIView animateWithDuration:0.2 animations:^{
                clone.transform = CGAffineTransformMakeScale(1.12, 1.12);
            }];
        } else if (recognizer.state == UIGestureRecognizerStateChanged) {
            if (self.folderDragApp != iconView.app) {
                return;
            }
            if (self.folderDragEscaped) {
                [self updateDragAtPoint:point];
                return;
            }
            UIView *clone = self.folderDragCloneView;
            clone.center = CGPointMake(point.x - self.folderDragTouchOffset.x,
                                       point.y - self.folderDragTouchOffset.y);
            CGRect panelFrame = [self.folderPanelView
                convertRect:self.folderPanelView.bounds toView:self.view];
            if (!CGRectContainsPoint(CGRectInset(panelFrame, -8.0, -8.0),
                                     point)) {
                [self escapeFolderDragAtPoint:point iconView:iconView];
                return;
            }
            // 夹内换位：按触点算目标格，成员顺序同步。
            LCNPFolderModel *folder = [self folderWithID:self.openFolderID];
            if (folder == nil) {
                return;
            }
            CGPoint inScroll = [self.folderScrollView convertPoint:point
                                                            fromView:self.view];
            CGFloat cellWidth = CGRectGetWidth(self.folderScrollView.bounds) / 3.0;
            CGFloat cellHeight =
                CGRectGetHeight(self.folderScrollView.bounds) / 3.0;
            if (cellWidth <= 0 || cellHeight <= 0) {
                return;
            }
            NSInteger page = (NSInteger)floor(
                inScroll.x / CGRectGetWidth(self.folderScrollView.bounds));
            CGFloat localX = inScroll.x -
                page * CGRectGetWidth(self.folderScrollView.bounds);
            NSInteger column = MAX(0, MIN(2,
                (NSInteger)floor(localX / cellWidth)));
            NSInteger row = MAX(0, MIN(2,
                (NSInteger)floor(inScroll.y / cellHeight)));
            NSInteger target = page * 9 + row * 3 + column;
            NSInteger current = (NSInteger)[folder.memberFolderNames
                indexOfObject:iconView.app.folderName];
            target = MAX(0, MIN(target,
                (NSInteger)folder.memberFolderNames.count - 1));
            if (current == NSNotFound || target == current) {
                return;
            }
            NSString *moving = folder.memberFolderNames[current];
            [folder.memberFolderNames removeObjectAtIndex:(NSUInteger)current];
            [folder.memberFolderNames insertObject:moving
                                           atIndex:(NSUInteger)target];
            if (current < (NSInteger)self.folderIconViews.count &&
                target < (NSInteger)self.folderIconViews.count) {
                LCNPAppIconView *movingView = self.folderIconViews[current];
                [self.folderIconViews removeObjectAtIndex:(NSUInteger)current];
                [self.folderIconViews insertObject:movingView
                                           atIndex:(NSUInteger)target];
            }
            LCNPSaveFolders(self.folders);
            [self layoutFolderIconViewsAnimated:YES];
        } else if (recognizer.state == UIGestureRecognizerStateEnded ||
                   recognizer.state == UIGestureRecognizerStateCancelled ||
                   recognizer.state == UIGestureRecognizerStateFailed) {
            if (self.folderDragApp != iconView.app) {
                return;
            }
            BOOL cancelled =
                recognizer.state != UIGestureRecognizerStateEnded;
            if (self.folderDragEscaped) {
                self.folderDragApp = nil;
                self.folderDragCloneView = nil;
                self.folderDragEscaped = NO;
                [self endDragAtPoint:point cancelled:cancelled];
                return;
            }
            UIView *clone = self.folderDragCloneView;
            self.folderDragCloneView = nil;
            self.folderDragApp = nil;
            CGRect cellFrame = [iconView convertRect:iconView.bounds
                                              toView:self.view];
            __weak LCNPAppIconView *weakIcon = iconView;
            [UIView animateWithDuration:0.28
                                  delay:0.0
                 usingSpringWithDamping:0.85
                  initialSpringVelocity:0.2
                                options:UIViewAnimationOptionBeginFromCurrentState
                             animations:^{
                clone.transform = CGAffineTransformIdentity;
                clone.frame = cellFrame;
            } completion:^(BOOL finished) {
                [clone removeFromSuperview];
                weakIcon.alpha = 1.0;
            }];
            LCNPSaveFolders(self.folders);
            [self rebuildGridAndDock];
        }
    } @catch (NSException *exception) {
        [self.folderDragCloneView removeFromSuperview];
        self.folderDragCloneView = nil;
        self.folderDragApp = nil;
        self.folderDragEscaped = NO;
        [self cancelDrag];
        [self rebuildFolderContents];
    }
}

/// 拖出文件夹面板：成员撤出（只剩 1 个自动解散、空夹删除），
/// 转成桌面拖动继续跟手，取消时由桌面拖动快照还原整个结构。
- (void)escapeFolderDragAtPoint:(CGPoint)point
                       iconView:(LCNPAppIconView *)iconView {
    LCNPFolderModel *folder = [self folderWithID:self.openFolderID];
    LCNPAppModel *app = self.folderDragApp;
    if (folder == nil || app == nil) {
        return;
    }
    // 快照在撤成员之前，取消拖动能把应用放回文件夹。
    self.dragOriginalItems = [self.desktopItems copy];
    NSMutableArray<LCNPFolderModel *> *copies = [NSMutableArray array];
    for (LCNPFolderModel *each in self.folders) {
        [copies addObject:[each copyModel]];
    }
    self.dragOriginalFolders = copies;
    NSMutableArray<NSString *> *dockTokens = [NSMutableArray array];
    for (LCNPDesktopItem *dockItem in [self dockItems]) {
        [dockTokens addObject:[dockItem orderToken]];
    }
    self.dragOriginalDockNames = dockTokens;
    self.dragDockOrderWasCustom = LCNPDockOrderFolderNames() != nil;

    [folder.memberFolderNames removeObject:app.folderName];
    self.openFolderID = nil;
    self.folderOverlayView.hidden = YES;
    self.folderOverlayView.alpha = 0.0;
    [self reconcileFoldersAndItems];
    // 应用先落到当前页末尾附近，桌面拖动换位再跟手调整。
    LCNPDesktopItem *item = [LCNPDesktopItem itemWithApp:app];
    NSInteger perPage = MAX(1, self.gridColumns * self.gridRows);
    NSInteger insertIndex = MIN((NSInteger)self.desktopItems.count,
                                (self.currentPage + 1) * perPage - 1);
    insertIndex = MAX(0, insertIndex);
    [self.desktopItems insertObject:item atIndex:(NSUInteger)insertIndex];
    LCNPSaveDesktopItemOrder(self.desktopItems);
    [self rebuildGridAndDock];

    LCNPAppIconView *source = nil;
    for (LCNPAppIconView *candidate in self.pageIconViews) {
        if ([candidate.app.folderName isEqualToString:app.folderName]) {
            source = candidate;
            break;
        }
    }
    if (source == nil) {
        return;
    }
    source.editing = YES;
    source.alpha = 0.0;
    self.dragCloneView = self.folderDragCloneView;
    self.dragSourceIconView = source;
    self.draggingApp = app;
    self.draggingItem = item;
    self.dragFromDock = NO;
    self.dragTouchOffset = self.folderDragTouchOffset;
    self.scrollView.scrollEnabled = NO;
    self.folderDragEscaped = YES;
    if (@available(iOS 10.0, *)) {
        UIImpactFeedbackGenerator *feedback =
            [[UIImpactFeedbackGenerator alloc]
                initWithStyle:UIImpactFeedbackStyleLight];
        [feedback impactOccurred];
    }
    [self updateDragAtPoint:point];
}

#pragma mark 搜索

- (void)setupSearchOverlay {
    if (self.searchOverlayView != nil) { return; }
    UIBlurEffect *blur =
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    UIVisualEffectView *overlay = [[UIVisualEffectView alloc] initWithEffect:blur];
    overlay.hidden = YES;
    overlay.alpha = 0.0;
    overlay.layer.zPosition = 40.0;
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
    if (self.launching || self.editingDesktop || self.pageDotsShowing) {
        return;
    }
    [self setupSearchOverlay];
    [self layoutSearchOverlay];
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
    if (textField == self.folderTitleField) {
        [self handleFolderRenameEnd];
    }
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
@property (nonatomic, assign) BOOL installScheduled;
@property (nonatomic, assign) NSUInteger installToken;
- (void)startObservingActiveIfNeeded;
- (void)handleDidBecomeActive;
- (UIWindowScene *)stableForegroundScene;
- (void)attemptInstallDesktopWithToken:(NSUInteger)token attempt:(NSInteger)attempt;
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

- (BOOL)isHiddenToNativeInterface {
    return self.mode == LCNPDesktopModeHiddenToNative;
}

- (UIWindowScene *)stableForegroundScene {
    // 只认真正前台活跃的 scene；inactive/后台 scene 建窗并 makeKey
    // 会跟 LC 自己的启动/恢复流程抢窗口，硬崩 @try 救不了。
    if ([UIApplication sharedApplication].applicationState !=
        UIApplicationStateActive) {
        return nil;
    }
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]] ||
            scene.activationState != UISceneActivationStateForegroundActive) {
            continue;
        }
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        if (CGRectIsEmpty(windowScene.coordinateSpace.bounds)) {
            continue;
        }
        // LC 原生窗口必须已经可见且有根 VC，说明 LC 界面已稳定。
        for (UIWindow *window in windowScene.windows) {
            if (window == self.desktopWindow ||
                window == self.escapeWindow || window.hidden ||
                window.alpha <= 0.01 ||
                window.rootViewController == nil ||
                CGRectIsEmpty(window.bounds)) {
                continue;
            }
            if (window.windowLevel == UIWindowLevelNormal) {
                return windowScene;
            }
        }
    }
    return nil;
}

- (void)installDesktop {
#if LCNP_VARIANT == 2
    // B 只轮询变体：绝不建桌面窗口/桌面 VC，也不登记前台重试。
    return;
#else
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            self.installRequested = YES;
            [self startObservingActiveIfNeeded];
            if (self.desktopWindow != nil) {
                if (self.mode == LCNPDesktopModeVisible &&
                    [self stableForegroundScene] != nil) {
                    [self.desktopWindow makeKeyAndVisible];
                }
                [self refreshApps];
                return;
            }
            if (self.installScheduled) {
                return;
            }
            self.installScheduled = YES;
            NSUInteger token = ++self.installToken;
            // 延迟到 LC 界面稳定后再装桌面：入口后先让 LC 自己完成启动，
            // 不在启动/恢复/解锁流程中途抢 key window。
            __weak typeof(self) weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [weakSelf attemptInstallDesktopWithToken:token attempt:0];
            });
        } @catch (NSException *exception) {
        }
    });
#endif
}

- (void)attemptInstallDesktopWithToken:(NSUInteger)token
                               attempt:(NSInteger)attempt {
#if LCNP_VARIANT == 2
    return;
#else
    @try {
        if (token != self.installToken || !self.installRequested) {
            return;
        }
        if (self.desktopWindow != nil) {
            self.installScheduled = NO;
            return;
        }
        UIWindowScene *scene = [self stableForegroundScene];
        if (scene == nil) {
            if (attempt < 20) {
                __weak typeof(self) weakSelf = self;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(0.5 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [weakSelf attemptInstallDesktopWithToken:token
                                                     attempt:attempt + 1];
                });
            } else {
                // 等下一次 DidBecomeActive 再重新排。
                self.installScheduled = NO;
            }
            return;
        }
        self.installScheduled = NO;
#if LCNP_VARIANT == 5
        // E 只建窗变体：与桌面相同的延迟/稳定 scene/层级/抢 key 时机，
        // 但只建透明空窗口，不装桌面 VC、不读设置、不扫应用。
        // 关触摸避免透明全屏窗挡住 LC 操作（与桌面窗唯一行为差异）。
        UIWindow *emptyWindow = [[UIWindow alloc] initWithWindowScene:scene];
        emptyWindow.frame = scene.coordinateSpace.bounds;
        emptyWindow.windowLevel = UIWindowLevelNormal + 1.0;
        emptyWindow.backgroundColor = [UIColor clearColor];
        emptyWindow.userInteractionEnabled = NO;
        emptyWindow.rootViewController = nil;
        self.desktopViewController = nil;
        self.desktopWindow = emptyWindow;
        self.mode = LCNPDesktopModeVisible;
        emptyWindow.hidden = NO;
        __weak typeof(self) weakSelfE = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelfE;
            if (strongSelf == nil ||
                strongSelf.desktopWindow != emptyWindow ||
                strongSelf.mode != LCNPDesktopModeVisible) {
                return;
            }
            if ([strongSelf stableForegroundScene] != nil) {
                [emptyWindow makeKeyWindow];
            }
        });
        return;
#endif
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
        // 首帧只显示空桌面，先不抢 key；下一轮确认仍稳定再 makeKey，
        // 扫描也延后到首帧之后。
        window.hidden = ![LCNPSettings desktopEnabled];
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                     (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (strongSelf == nil ||
                strongSelf.desktopWindow != window ||
                strongSelf.mode != LCNPDesktopModeVisible) {
                return;
            }
            if ([strongSelf stableForegroundScene] != nil) {
                [window makeKeyWindow];
            }
            [strongSelf refreshApps];
            if (![LCNPSettings desktopEnabled]) {
                [strongSelf hideDesktopToNativeInterface];
            }
        });
    } @catch (NSException *exception) {
        self.installScheduled = NO;
        // 桌面装不上也不能影响宿主。
    }
#endif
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
    @try {
        if (!self.installRequested) {
            return;
        }
        if (self.desktopWindow == nil) {
            [self installDesktop];
            return;
        }
        [self refreshApps];
    } @catch (NSException *exception) {
    }
}

- (void)refreshApps {
#if LCNP_VARIANT == 2 || LCNP_VARIANT == 4 || LCNP_VARIANT == 5
    // B 只轮询 / D 空桌面不扫描 / E 只建窗变体：不扫应用、不读文件夹。
    return;
#else
    dispatch_async(dispatch_get_main_queue(), ^{
      @try {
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
            NSMutableArray<LCNPFolderModel *> *folders = nil;
            @autoreleasepool {
            @try {
                apps = [LCNPEnv scanAppsWithPrivateApplicationsURL:privateURL
                                               sharedApplicationsURL:sharedURL];
            } @catch (NSException *exception) {
                apps = @[];
            }
#if LCNP_VARIANT == 6 || LCNP_VARIANT == 7 || LCNP_VARIANT == 8 || LCNP_VARIANT == 9 || LCNP_VARIANT == 10 || LCNP_VARIANT == 11
            // F/G/H/I/J/K 文件夹全关：后台只扫应用，不读文件夹结构。
            folders = nil;
#else
            @try {
                folders = LCNPLoadFolders();
            } @catch (NSException *exception) {
                folders = nil;
            }
#endif
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.scanning = NO;
                @try {
                    if (self.desktopViewController != nil &&
                        self.desktopViewController.folders.count == 0 &&
                        folders.count > 0) {
                        self.desktopViewController.folders = folders;
                    }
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
      } @catch (NSException *exception) {
        self.scanning = NO;
      }
    });
#endif
}

- (void)applyCustomWallpaper {
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [self.desktopViewController reloadWallpaper];
        } @catch (NSException *exception) {
            // 换背景异常不崩，桌面保留旧背景。
        }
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
            // 悬浮球开关立即显隐（在应用里关掉马上消失；桌面上本就不显示）。
            [[LCNPGuestManager sharedManager] refreshFloatingBall];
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
#if LCNP_VARIANT == 2
    // B 只轮询变体：轮询不驱动桌面显隐/扫描。
    return;
#else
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
#endif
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
#if LCNP_VARIANT == 2
    // B 只轮询变体：上滑回桌面路径不建窗、不扫应用。
    return;
#endif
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
            if (window == self.desktopWindow || window == self.escapeWindow ||
                [[LCNPGuestManager sharedManager] isFloatingBallWindow:window]) {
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
#if LCNP_VARIANT == 2 || LCNP_VARIANT == 5
    // B 只轮询 / E 只建窗变体：不建逃生按钮窗口。
    return;
#endif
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

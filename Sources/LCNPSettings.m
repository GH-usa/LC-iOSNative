// LCNPSettings.m
// LC原生插件（LC-iOSNative）v1
// 功能开关 + 设置/源/模块三页。风格照 iOS 原生（系统设置式分组列表、系统字体、
// SF Symbols），不照抄 LC 界面。全部防御性：读不到 LC 数据给中文空状态，绝不闪退。

#import "LCNPSettings.h"
#import "LCNPDesktop.h"
#import "LCNPFloatingBall.h"
#import "LCNPGuest.h"
#import <objc/message.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const LCNPRepoURLString = @"https://github.com/boshao1996/LC-iOSNative";
static NSString *const LCNPReleasesAPIURLString =
    @"https://api.github.com/repos/boshao1996/LC-iOSNative/releases/latest";
/// 设置里的软件源/模块入口先不删：代码保留，隐藏不显示。
/// 桌面「软件源」「模块」伪应用是当前入口；要恢复设置入口改 YES 即可。
static const BOOL LCNPSettingsShowSourceModuleEntries = NO;

#pragma mark - 功能开关

@interface LCNPSettings ()
+ (NSURL *)customWallpaperFileURL;
@end

@implementation LCNPSettings

+ (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)defaultValue {
    @try {
        id value = [[LCNPEnv pluginDefaults]
            objectForKey:[LCNPDefaultsPrefix stringByAppendingString:key]];
        if ([value isKindOfClass:[NSNumber class]]) {
            return [(NSNumber *)value boolValue]; // 已选过 = 尊重存值
        }
        return defaultValue; // 没存过 = 用该开关自己的默认
    } @catch (NSException *exception) {
        return defaultValue;
    }
}

+ (BOOL)boolForKey:(NSString *)key {
    return [self boolForKey:key defaultValue:YES];
}

+ (void)setBool:(BOOL)value forKey:(NSString *)key {
    @try {
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setBool:value
                   forKey:[LCNPDefaultsPrefix stringByAppendingString:key]];
        [defaults synchronize];
    } @catch (NSException *exception) {
        // 存不下也不崩，下次仍按默认开。
    }
}

+ (CGFloat)doubleForKey:(NSString *)key
                defaultValue:(CGFloat)defaultValue
                         min:(CGFloat)minValue
                         max:(CGFloat)maxValue {
    @try {
        id value = [[LCNPEnv pluginDefaults]
            objectForKey:[LCNPDefaultsPrefix stringByAppendingString:key]];
        CGFloat result = [value isKindOfClass:[NSNumber class]]
            ? [(NSNumber *)value doubleValue] : defaultValue;
        if (!isfinite(result)) result = defaultValue;
        return MAX(minValue, MIN(maxValue, result));
    } @catch (NSException *exception) {
        return defaultValue;
    }
}

+ (void)setDouble:(CGFloat)value
           forKey:(NSString *)key
              min:(CGFloat)minValue
              max:(CGFloat)maxValue {
    @try {
        CGFloat clamped = isfinite(value)
            ? MAX(minValue, MIN(maxValue, value)) : minValue;
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setDouble:clamped
                     forKey:[LCNPDefaultsPrefix stringByAppendingString:key]];
        [defaults synchronize];
    } @catch (NSException *exception) {
    }
}

+ (BOOL)launchAnimationEnabled { return [self boolForKey:@"module.launchAnimation"]; }
// 悬浮按钮先默认关闭，为 zContainer 悬浮功能让位；用户已选过则尊重存值。
+ (BOOL)floatingBallEnabled {
    return [self boolForKey:@"module.floatingBall" defaultValue:NO];
}
+ (BOOL)dockEnabled { return [self boolForKey:@"module.dock"]; }
+ (BOOL)searchEnabled { return [self boolForKey:@"module.search"]; }

+ (void)setLaunchAnimationEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.launchAnimation"]; }
+ (void)setFloatingBallEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.floatingBall"]; }
+ (void)setDockEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.dock"]; }
+ (void)setSearchEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.search"]; }
+ (CGFloat)floatingBallDiameter {
    return [self doubleForKey:@"floatingBall.diameter"
                 defaultValue:72.0 min:48.0 max:96.0];
}
+ (CGFloat)floatingBallOpacity {
    return [self doubleForKey:@"floatingBall.opacity"
                 defaultValue:0.80 min:0.62 max:1.0];
}
+ (BOOL)floatingBallIdleFadeEnabled {
    return [self boolForKey:@"floatingBall.idleFadeEnabled"];
}
+ (CGFloat)floatingBallIdleFadeAlpha {
    return [self doubleForKey:@"floatingBall.idleFadeAlpha"
                 defaultValue:0.58 min:0.55 max:0.85];
}
+ (NSTimeInterval)floatingBallIdleFadeDelay {
    return [self doubleForKey:@"floatingBall.idleFadeDelay"
                 defaultValue:3.0 min:1.0 max:10.0];
}
+ (BOOL)floatingBallEdgeSnapEnabled {
    return [self boolForKey:@"floatingBall.edgeSnapEnabled"];
}
+ (NSTimeInterval)floatingBallEdgeSnapDelay {
    return [self doubleForKey:@"floatingBall.edgeSnapDelay"
                 defaultValue:5.0 min:1.0 max:15.0];
}
+ (BOOL)floatingBallRedDotBlinkEnabled {
    return [self boolForKey:@"floatingBall.redDotBlinkEnabled"];
}
+ (void)setFloatingBallDiameter:(CGFloat)value {
    [self setDouble:value forKey:@"floatingBall.diameter" min:48.0 max:96.0];
}
+ (void)setFloatingBallOpacity:(CGFloat)value {
    [self setDouble:value forKey:@"floatingBall.opacity" min:0.62 max:1.0];
}
+ (void)setFloatingBallIdleFadeEnabled:(BOOL)enabled {
    [self setBool:enabled forKey:@"floatingBall.idleFadeEnabled"];
}
+ (void)setFloatingBallIdleFadeAlpha:(CGFloat)value {
    [self setDouble:value forKey:@"floatingBall.idleFadeAlpha" min:0.55 max:0.85];
}
+ (void)setFloatingBallIdleFadeDelay:(NSTimeInterval)value {
    [self setDouble:value forKey:@"floatingBall.idleFadeDelay" min:1.0 max:10.0];
}
+ (void)setFloatingBallEdgeSnapEnabled:(BOOL)enabled {
    [self setBool:enabled forKey:@"floatingBall.edgeSnapEnabled"];
}
+ (void)setFloatingBallEdgeSnapDelay:(NSTimeInterval)value {
    [self setDouble:value forKey:@"floatingBall.edgeSnapDelay" min:1.0 max:15.0];
}
+ (void)setFloatingBallRedDotBlinkEnabled:(BOOL)enabled {
    [self setBool:enabled forKey:@"floatingBall.redDotBlinkEnabled"];
}
// 布局模式内存缓存：选完立即以缓存为准重建桌面，不等 defaults
// 跨 suite 同步（宿主 appGroup 与 standard 可能读到旧值，表现为选了无效）。
static NSInteger LCNPDesktopLayoutModeCache = -1;
// 未选过布局时的默认：极简图标模式。只在两个 defaults 都没有有效存值时使用，
// 不写回存值，避免把默认误记成用户已选择；已有选择始终优先、不覆盖。
static const LCNPDesktopLayoutMode LCNPDefaultDesktopLayoutMode =
    LCNPDesktopLayoutModeNative;
// 已删的横向游戏封面(3)/大型海报展示(4)/横幅磁贴(5)/聚合文件夹(6)/精选混合桌面(7)旧存值统一迁移到 iOS 桌面网格。
static BOOL LCNPDesktopLayoutModeIsValid(NSInteger mode) {
    return mode == LCNPDesktopLayoutModeNative ||
           mode == LCNPDesktopLayoutModeSanHeYiGrid ||
           mode == LCNPDesktopLayoutModeAnimeCard ||
           mode == LCNPDesktopLayoutModeNativeList;
}
static LCNPDesktopLayoutMode LCNPDesktopLayoutModeNormalized(NSInteger mode) {
    if (mode == 3 || mode == 4 || mode == 5 || mode == 6 || mode == 7) {
        return LCNPDesktopLayoutModeSanHeYiGrid;
    }
    return LCNPDesktopLayoutModeIsValid(mode)
        ? (LCNPDesktopLayoutMode)mode : LCNPDefaultDesktopLayoutMode;
}
+ (LCNPDesktopLayoutMode)desktopLayoutMode {
    if (LCNPDesktopLayoutModeCache >= 0) {
        LCNPDesktopLayoutMode cached =
            LCNPDesktopLayoutModeNormalized(LCNPDesktopLayoutModeCache);
        if (cached != (LCNPDesktopLayoutMode)LCNPDesktopLayoutModeCache) {
            [self setDesktopLayoutMode:cached];
        }
        return cached;
    }
    @try {
        NSString *key = [LCNPDefaultsPrefix
            stringByAppendingString:@"desktop.layoutMode"];
        for (NSUserDefaults *defaults in
             @[[LCNPEnv pluginDefaults],
               [NSUserDefaults standardUserDefaults]]) {
            id value = [defaults objectForKey:key];
            if ([value isKindOfClass:[NSNumber class]]) {
                NSInteger mode = [value integerValue];
                if (LCNPDesktopLayoutModeIsValid(mode) ||
                    mode == 3 || mode == 4 || mode == 5 || mode == 6 || mode == 7) {
                    LCNPDesktopLayoutMode normalized =
                        LCNPDesktopLayoutModeNormalized(mode);
                    if (normalized != (LCNPDesktopLayoutMode)mode) {
                        // 双写回迁移后的值，下次启动不再读到已删布局。
                        [self setDesktopLayoutMode:normalized];
                    } else {
                        LCNPDesktopLayoutModeCache = normalized;
                    }
                    return normalized;
                }
            }
        }
    } @catch (NSException *exception) {}
    // 两个 defaults 都没有有效存值 = 未选过：默认极简图标，只缓存不落盘。
    LCNPDesktopLayoutModeCache = LCNPDefaultDesktopLayoutMode;
    return LCNPDefaultDesktopLayoutMode;
}
+ (void)setDesktopLayoutMode:(LCNPDesktopLayoutMode)mode {
    LCNPDesktopLayoutMode valid = LCNPDesktopLayoutModeNormalized(mode);
    LCNPDesktopLayoutModeCache = valid;
    @try {
        NSString *key = [LCNPDefaultsPrefix
            stringByAppendingString:@"desktop.layoutMode"];
        // 双写：appGroup 与 standard 都存，任一读路径都拿到新值。
        for (NSUserDefaults *defaults in
             @[[LCNPEnv pluginDefaults],
               [NSUserDefaults standardUserDefaults]]) {
            [defaults setInteger:valid forKey:key];
            [defaults synchronize];
        }
    } @catch (NSException *exception) {}
}
static NSInteger LCNPDesktopLayoutDensityCache = -1;
+ (NSInteger)desktopLayoutDensity {
    if (LCNPDesktopLayoutDensityCache >= 0 && LCNPDesktopLayoutDensityCache <= 3) {
        return LCNPDesktopLayoutDensityCache;
    }
    @try {
        NSString *key = [LCNPDefaultsPrefix
            stringByAppendingString:@"desktop.layoutDensity"];
        for (NSUserDefaults *defaults in
             @[[LCNPEnv pluginDefaults],
               [NSUserDefaults standardUserDefaults]]) {
            id value = [defaults objectForKey:key];
            if ([value isKindOfClass:[NSNumber class]]) {
                NSInteger density = [value integerValue];
                if (density >= 0 && density <= 3) {
                    LCNPDesktopLayoutDensityCache = density;
                    return density;
                }
            }
        }
    } @catch (NSException *exception) {}
    // 两个 defaults 都没有有效存值 = 未选过：默认舒适，只缓存不落盘，
    // 避免把未选误记成已选；已保存的选择在上面优先返回，不覆盖。
    LCNPDesktopLayoutDensityCache = 1;
    return 1;
}
+ (void)setDesktopLayoutDensity:(NSInteger)density {
    NSInteger valid = (density >= 0 && density <= 3) ? density : 1;
    LCNPDesktopLayoutDensityCache = valid;
    @try {
        NSString *key = [LCNPDefaultsPrefix
            stringByAppendingString:@"desktop.layoutDensity"];
        for (NSUserDefaults *defaults in
             @[[LCNPEnv pluginDefaults],
               [NSUserDefaults standardUserDefaults]]) {
            [defaults setInteger:valid forKey:key];
            [defaults synchronize];
        }
    } @catch (NSException *exception) {}
}
+ (NSString *)nameForDesktopLayoutDensity:(NSInteger)density {
    switch (density) {
        case 1: return @"舒适";
        case 2: return @"紧凑";
        case 3: return @"超紧凑";
        default: return @"标准";
    }
}
+ (CGFloat)desktopLayoutDensityFactor {
    switch ([self desktopLayoutDensity]) {
        case 1: return 1.12;
        case 2: return 0.88;
        case 3: return 0.76;
        default: return 1.0;
    }
}
+ (NSString *)nameForDesktopLayoutMode:(LCNPDesktopLayoutMode)mode {
    switch (LCNPDesktopLayoutModeNormalized(mode)) {
        case LCNPDesktopLayoutModeSanHeYiGrid: return @"iOS 桌面网格";
        case LCNPDesktopLayoutModeAnimeCard: return @"二次元游戏卡片";
        case LCNPDesktopLayoutModeNativeList: return @"原版列表";
        case LCNPDesktopLayoutModeNative:
        default: return @"极简图标模式";
    }
}
+ (NSURL *)customWallpaperFileURL {
    @try {
        // 优先应用组容器：宿主与经典客体看到同一份；取不到退回 Documents。
        NSString *groupID = LCNPStringFromObject(
            LCNPCallObjectClassMethod(@"LCSharedUtils", @"appGroupID"));
        NSURL *base = nil;
        if (groupID.length > 0) {
            base = [[NSFileManager defaultManager]
                containerURLForSecurityApplicationGroupIdentifier:groupID];
        }
        if (base == nil) {
            base = [[[NSFileManager defaultManager]
                URLsForDirectory:NSDocumentDirectory
                       inDomains:NSUserDomainMask] firstObject];
        }
        if (base == nil) return nil;
        NSURL *directory = [base URLByAppendingPathComponent:@"LC-iOSNative"
                                                 isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:NULL];
        return [directory URLByAppendingPathComponent:@"wallpaper.jpg"];
    } @catch (NSException *exception) {
        return nil;
    }
}
+ (NSData *)customWallpaperData {
    @try {
        NSURL *fileURL = [self customWallpaperFileURL];
        NSData *data = fileURL != nil
            ? [NSData dataWithContentsOfURL:fileURL] : nil;
        if ([data isKindOfClass:[NSData class]] && data.length > 0) {
            return data;
        }
        // 旧版把图片塞在 defaults：读到就迁到文件并清掉旧键。
        // 大图塞 defaults 时 synchronize 可能静默失败，是背景选了不生效的根因之一。
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        NSString *key = [LCNPDefaultsPrefix
            stringByAppendingString:@"wallpaper.imageData"];
        id legacy = [defaults objectForKey:key];
        if ([legacy isKindOfClass:[NSData class]] &&
            [(NSData *)legacy length] > 0) {
            if ([self setCustomWallpaperData:(NSData *)legacy]) {
                [defaults removeObjectForKey:key];
                [defaults synchronize];
            }
            return (NSData *)legacy;
        }
        return nil;
    } @catch (NSException *exception) { return nil; }
}
+ (BOOL)setCustomWallpaperData:(NSData *)data {
    @try {
        NSURL *fileURL = [self customWallpaperFileURL];
        if (fileURL == nil) return NO;
        NSFileManager *fileManager = [NSFileManager defaultManager];
        if (data.length == 0) {
            if ([fileManager fileExistsAtPath:fileURL.path]) {
                NSError *error = nil;
                if (![fileManager removeItemAtURL:fileURL error:&error]) {
                    return NO;
                }
            }
            return ![fileManager fileExistsAtPath:fileURL.path];
        }
        NSError *error = nil;
        if (![data writeToURL:fileURL
                      options:NSDataWritingAtomic
                        error:&error]) {
            return NO;
        }
        // 回读校验长度，写坏了当场报失败，不假装已设置。
        NSData *verify = [NSData dataWithContentsOfURL:fileURL];
        return verify.length == data.length;
    } @catch (NSException *exception) { return NO; }
}

@end

#pragma mark - 通用小工具

static UITableViewCell *LCNPCell(UITableView *tableView, NSString *identifier,
                                 UITableViewCellStyle style) {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:style
                                      reuseIdentifier:identifier];
    }
    cell.textLabel.font = [UIFont systemFontOfSize:16.0];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:13.0];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.numberOfLines = 2;
    return cell;
}

static void LCNPShowAlert(UIViewController *presenter, NSString *title,
                          NSString *message) {
    if (presenter == nil || presenter.presentedViewController != nil) {
        return;
    }
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

#pragma mark - iOS 原生风通用件（大标题 / 彩色图标方块 / 列表配置）

/// iOS 设置式彩色图标方块：29pt 圆角方底 + 白色 SF Symbol，带缓存。
static UIImage *LCNPSymbolSquareImage(NSString *symbol, UIColor *color) {
    static NSMutableDictionary<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    NSString *key = [NSString stringWithFormat:@"%@|%@", symbol,
                     color.description ?: @""];
    UIImage *cached = cache[key];
    if (cached != nil) {
        return cached;
    }
    CGSize size = CGSizeMake(29.0, 29.0);
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *image = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:
            CGRectMake(0.0, 0.0, size.width, size.height) cornerRadius:6.5];
        [(color ?: [UIColor systemBlueColor]) setFill];
        [path fill];
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration
                configurationWithPointSize:16.0
                                    weight:UIImageSymbolWeightMedium];
        UIImage *symbolImage = [[UIImage systemImageNamed:symbol
                                        withConfiguration:configuration]
            imageWithTintColor:[UIColor whiteColor]
                 renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (symbolImage != nil) {
            CGSize symbolSize = symbolImage.size;
            [symbolImage drawInRect:CGRectMake(
                (size.width - symbolSize.width) / 2.0,
                (size.height - symbolSize.height) / 2.0,
                symbolSize.width, symbolSize.height)];
        }

    }];
    if (image != nil) {
        cache[key] = image;
    }
    return image;
}

/// 用系统列表配置排版一行（图标 29pt、标题 17、副标题 15 次级色），
/// 间距/字号/分隔线都走系统默认，不自创配色。
static void LCNPConfigureNativeCell(UITableViewCell *cell, UIImage *image,
                                    NSString *title, NSString *subtitle) {
    @try {
        UIListContentConfiguration *configuration =
            [cell defaultContentConfiguration];
        configuration.image = image;
        configuration.imageProperties.maximumSize = CGSizeMake(29.0, 29.0);
        configuration.imageProperties.reservedLayoutSize =
            CGSizeMake(29.0, 29.0);
        configuration.imageProperties.cornerRadius = 6.5;
        configuration.imageToTextPadding = 12.0;
        configuration.text = title;
        configuration.textProperties.font = [UIFont systemFontOfSize:17.0];
        configuration.textProperties.color = [UIColor labelColor];
        configuration.secondaryText = subtitle.length > 0 ? subtitle : nil;
        configuration.secondaryTextProperties.font =
            [UIFont systemFontOfSize:15.0];
        configuration.secondaryTextProperties.color =
            [UIColor secondaryLabelColor];
        configuration.secondaryTextProperties.numberOfLines = 2;
        configuration.directionalLayoutMargins =
            NSDirectionalEdgeInsetsMake(10.0, 16.0, 10.0, 16.0);
        cell.contentConfiguration = configuration;
        // 设置卡片走清透玻璃口径：高透明底 + 细亮边，不用灰蒙蒙实底；
        // 分组圆角/分隔线仍由系统 insetGrouped 负责，保证可读。
        cell.backgroundColor = [UIColor colorWithDynamicProvider:
            ^UIColor *(UITraitCollection *traits) {
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithWhite:1.0 alpha:0.14]
                : [UIColor colorWithWhite:1.0 alpha:0.62];
        }];
    } @catch (NSException *exception) {
        cell.textLabel.text = title;
        cell.detailTextLabel.text = subtitle;
        cell.imageView.image = image;
    }
}

/// 大标题页眉（页面是子 VC、没有导航栏，用 tableHeaderView 还原 iOS 大标题排版）。
/// 三页统一的原生列表外观：系统分组背景、内嵌分组、分隔线对齐文字。
static void LCNPApplyNativeTableStyle(UITableViewController *controller,
                                      NSString *title, NSString *subtitle) {
    controller.title = title;
    controller.tableView.backgroundColor =
        [UIColor systemGroupedBackgroundColor];
    controller.tableView.separatorInset = UIEdgeInsetsMake(0.0, 57.0, 0.0, 0.0);
    controller.tableView.rowHeight = UITableViewAutomaticDimension;
    controller.tableView.estimatedRowHeight = 52.0;
    // 导航栈原生标题：设置根页大标题，源/模块子页小标题+系统返回。
    controller.tableView.tableHeaderView = nil;
    controller.navigationItem.largeTitleDisplayMode =
        ([title isEqualToString:@"设置"] || [title isEqualToString:@"源"] || [title isEqualToString:@"模块"])
            ? UINavigationItemLargeTitleDisplayModeAlways
            : UINavigationItemLargeTitleDisplayModeNever;
    controller.tableView.sectionHeaderTopPadding = 18.0;
    (void)subtitle;
}

#pragma mark - 设置页

@interface LCNPSettingsViewController ()
    <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, assign) BOOL checkingUpdate;
- (void)savePickedWallpaperFromInfo:(NSDictionary *)info;
@end

@implementation LCNPSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    LCNPApplyNativeTableStyle(self, @"设置", @"LC原生插件");
    UIBarButtonItem *back = [[UIBarButtonItem alloc]
        initWithTitle:@"桌面" style:UIBarButtonItemStylePlain
               target:self action:@selector(handleBackToDesktop)];
    back.image = [UIImage systemImageNamed:@"chevron.backward"];

    self.navigationItem.leftBarButtonItem = back;
}

- (void)handleBackToDesktop {
    if (self.onBackToDesktop != nil) self.onBackToDesktop();
}

- (void)lcnp_refreshPage {
    [self.tableView reloadData];
}

#pragma mark 数据

- (NSArray<NSDictionary *> *)switchRows {
    return @[
        @{@"title": @"进应用动画", @"detail": @"点图标放大进入应用；关掉直接打开",
          @"key": @"launchAnimation", @"symbol": @"arrow.up.left.and.arrow.down.right",
          @"color": [UIColor systemPurpleColor]},
        @{@"title": @"Dock", @"detail": @"桌面底部玻璃 Dock", @"key": @"dock",
          @"symbol": @"dock.rectangle", @"color": [UIColor systemTealColor]},
        @{@"title": @"搜索", @"detail": @"桌面搜索入口", @"key": @"search",
          @"symbol": @"magnifyingglass", @"color": [UIColor systemGrayColor]},
    ];
}

- (NSArray<NSDictionary *> *)sourceModuleEntryRows {
    return @[
        @{@"title": @"软件源",
          @"detail": @"SourceBox 式软件源、软件、更新与下载管理",
          @"symbol": @"books.vertical.fill",
          @"color": [UIColor systemTealColor]},
        @{@"title": @"模块",
          @"detail": @"导入、启用/停用与签名 Tweaks 模块",
          @"symbol": @"puzzlepiece.extension.fill",
          @"color": [UIColor systemPurpleColor]},
    ];
}

- (NSInteger)sourceModuleEntryCount {
    return LCNPSettingsShowSourceModuleEntries
        ? (NSInteger)[self sourceModuleEntryRows].count : 0;
}

- (BOOL)valueForSwitchKey:(NSString *)key {
    if ([key isEqualToString:@"launchAnimation"]) return [LCNPSettings launchAnimationEnabled];
    if ([key isEqualToString:@"dock"]) return [LCNPSettings dockEnabled];
    return [LCNPSettings searchEnabled];
}

- (void)handleSwitch:(UISwitch *)sender {
    @try {
        NSString *key = [self switchRows][sender.tag][@"key"];
        BOOL enabled = sender.isOn;
        if ([key isEqualToString:@"launchAnimation"]) {
            [LCNPSettings setLaunchAnimationEnabled:enabled];
        } else if ([key isEqualToString:@"dock"]) {
            [LCNPSettings setDockEnabled:enabled];
        } else if ([key isEqualToString:@"search"]) {
            [LCNPSettings setSearchEnabled:enabled];
        }
        // 即时生效：Dock/搜索马上刷新。
        [[LCNPDesktopManager sharedManager] applyModuleSettings];
    } @catch (NSException *exception) {
        // 开关异常不崩，界面下次进来按存的值显示。
    }
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 4;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"功能开关";
    if (section == 1) return @"外观";
    if (section == 2) return @"更新";
    return @"关于";
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"开关即时生效。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (section == 0) {
        return [self sourceModuleEntryCount] + 1
            + (NSInteger)[self switchRows].count;
    }
    if (section == 1) return 4;
    if (section == 2) return 3;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = LCNPCell(tableView, @"LCNPSettingsCell",
                                     UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    if (indexPath.section == 0) {
        // 软件源/模块入口代码保留但隐藏（count 为 0 时不占行）；
        // 其后悬浮球入口，其余为开关行。
        NSInteger entryCount = [self sourceModuleEntryCount];
        if (indexPath.row < entryCount) {
            NSDictionary *entry = [self sourceModuleEntryRows][indexPath.row];
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(entry[@"symbol"], entry[@"color"]),
                entry[@"title"], entry[@"detail"]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        if (indexPath.row == entryCount) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"circle.circle.fill", [UIColor systemOrangeColor]),
                @"悬浮球", @"单击展开右侧竖列、双击应用切换卡、拖动移动");
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        NSDictionary *row =
            [self switchRows][indexPath.row - entryCount - 1];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(row[@"symbol"], row[@"color"]),
            row[@"title"], row[@"detail"]);
        UISwitch *toggle = [[UISwitch alloc] init];
        toggle.tag = indexPath.row - entryCount - 1;
        toggle.on = [self valueForSwitchKey:row[@"key"]];
        [toggle addTarget:self action:@selector(handleSwitch:)
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"square.grid.2x2.fill", [UIColor systemBlueColor]),
                @"桌面布局",
                [LCNPSettings nameForDesktopLayoutMode:[LCNPSettings desktopLayoutMode]]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (indexPath.row == 1) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"rectangle.grid.1x2.fill", [UIColor systemIndigoColor]),
                @"布局密度",
                [LCNPSettings nameForDesktopLayoutDensity:
                    [LCNPSettings desktopLayoutDensity]]);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (indexPath.row == 2) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"photo.fill", [UIColor systemPinkColor]),
                @"自定义背景",
                [LCNPSettings customWallpaperData].length > 0
                    ? @"已设置，点按更换" : @"从相册选择图片作为桌面背景");
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"arrow.counterclockwise", [UIColor systemGrayColor]),
                @"恢复默认背景", @"清除自定义背景图片");
            if ([LCNPSettings customWallpaperData].length == 0) {
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
        }
        return cell;
    }
    if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"arrow.down.circle.fill", [UIColor systemGreenColor]),
                @"检查更新", self.checkingUpdate ? @"正在检查…" : @"检查 LC-iOSNative 是否有新版本");
            if (self.checkingUpdate) {
                UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
                    initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
                [spinner startAnimating];
                cell.accessoryView = spinner;
                cell.selectionStyle = UITableViewCellSelectionStyleNone;
            }
        } else if (indexPath.row == 1) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"info.circle.fill", [UIColor systemBlueColor]),
                @"当前版本", [@"v" stringByAppendingString:LCNPVersion]);
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"link", [UIColor systemIndigoColor]),
                @"仓库地址", LCNPRepoURLString);
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        return cell;
    }
    if (indexPath.row == 0) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"arrow.uturn.backward.circle.fill", [UIColor systemOrangeColor]),
            @"回 LC 原生界面", @"隐藏插件桌面，点浮动「桌面」按钮可回来");
    } else {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"app.badge.fill", [UIColor systemTealColor]),
            @"LC原生插件", @"照 iOS 原生效果的桌面、进应用与关闭应用");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    @try {
        if (indexPath.section == 0) {
            NSInteger entryCount = [self sourceModuleEntryCount];
            if (indexPath.row < entryCount) {
                if (indexPath.row == 0 && self.onOpenSources != nil) {
                    self.onOpenSources();
                } else if (indexPath.row == 1 && self.onOpenModules != nil) {
                    self.onOpenModules();
                }
            } else if (indexPath.row == entryCount
                       && self.onOpenFloatingBall != nil) {
                self.onOpenFloatingBall();
            }
            return;
        }
        if (indexPath.section == 1 && indexPath.row == 0) {
            UIAlertController *sheet = [UIAlertController
                alertControllerWithTitle:@"桌面布局" message:nil
                          preferredStyle:UIAlertControllerStyleActionSheet];
            __weak typeof(self) weakSelf = self;
            // 菜单正序四套：原版列表在前。
            for (NSNumber *value in @[@(LCNPDesktopLayoutModeNativeList),
                                      @(LCNPDesktopLayoutModeSanHeYiGrid),
                                      @(LCNPDesktopLayoutModeAnimeCard),
                                      @(LCNPDesktopLayoutModeNative)]) {
                LCNPDesktopLayoutMode mode = (LCNPDesktopLayoutMode)value.integerValue;
                NSString *title = [LCNPSettings nameForDesktopLayoutMode:mode];
                if ([LCNPSettings desktopLayoutMode] == mode) {
                    title = [@"✓ " stringByAppendingString:title];
                }
                [sheet addAction:[UIAlertAction actionWithTitle:title
                    style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *action) {
                        [LCNPSettings setDesktopLayoutMode:mode];
                        [[LCNPDesktopManager sharedManager] applyModuleSettings];
                        [weakSelf.tableView reloadData];
                    }]];
            }
            [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                style:UIAlertActionStyleCancel handler:nil]];
            sheet.popoverPresentationController.sourceView = tableView;
            sheet.popoverPresentationController.sourceRect =
                [tableView rectForRowAtIndexPath:indexPath];
            [self presentViewController:sheet animated:YES completion:nil];
            return;
        }
        if (indexPath.section == 1 && indexPath.row == 1) {
            UIAlertController *sheet = [UIAlertController
                alertControllerWithTitle:@"布局密度" message:@"紧凑档一屏放更多，桌面下方空位会被利用起来"
                          preferredStyle:UIAlertControllerStyleActionSheet];
            __weak typeof(self) weakSelf = self;
            for (NSNumber *value in @[@1, @0, @2, @3]) {
                NSInteger density = value.integerValue;
                NSString *title = [LCNPSettings nameForDesktopLayoutDensity:density];
                if ([LCNPSettings desktopLayoutDensity] == density) {
                    title = [@"✓ " stringByAppendingString:title];
                }
                [sheet addAction:[UIAlertAction actionWithTitle:title
                    style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *action) {
                        [LCNPSettings setDesktopLayoutDensity:density];
                        [[LCNPDesktopManager sharedManager] applyModuleSettings];
                        [weakSelf.tableView reloadData];
                    }]];
            }
            [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                style:UIAlertActionStyleCancel handler:nil]];
            sheet.popoverPresentationController.sourceView = tableView;
            sheet.popoverPresentationController.sourceRect =
                [tableView rectForRowAtIndexPath:indexPath];
            [self presentViewController:sheet animated:YES completion:nil];
            return;
        }
        if (indexPath.section == 1 && indexPath.row == 2) {
            if (![UIImagePickerController isSourceTypeAvailable:
                    UIImagePickerControllerSourceTypePhotoLibrary]) {
                LCNPShowAlert(self, @"打不开相册", @"这台设备暂时打不开相册。");
                return;
            }
            UIImagePickerController *picker = [[UIImagePickerController alloc] init];
            picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
            picker.delegate = self;
            [self presentViewController:picker animated:YES completion:nil];
            return;
        }
        if (indexPath.section == 1 && indexPath.row == 3) {
            if ([LCNPSettings customWallpaperData].length == 0) return;
            if ([LCNPSettings setCustomWallpaperData:nil]) {
                [[LCNPDesktopManager sharedManager] applyModuleSettings];
                [self.tableView reloadData];
            } else {
                LCNPShowAlert(self, @"恢复失败", @"清除自定义背景失败，请重试。");
            }
            return;
        }
        if (indexPath.section == 2 && indexPath.row == 0) {
            [self checkPluginUpdate];
            return;
        }
        if (indexPath.section == 2 && indexPath.row == 2) {
            // 点按直接打开 GitHub 仓库，不复制地址。
            NSURL *url = [NSURL URLWithString:LCNPRepoURLString];
            __weak typeof(self) weakSelf = self;
            [[UIApplication sharedApplication] openURL:url options:@{}
                completionHandler:^(BOOL opened) {
                    if (!opened) {
                        LCNPShowAlert(weakSelf, @"打不开仓库",
                            @"暂时打不开 GitHub 仓库，请检查网络后重试。");
                    }
                }];
            return;
        }
        if (indexPath.section == 3 && indexPath.row == 0) {
            [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
        }
    } @catch (NSException *exception) {
        LCNPShowAlert(self, @"操作失败", @"刚才的操作没完成，请重试。");
    }
}

- (void)checkPluginUpdate {
    if (self.checkingUpdate) return;
    self.checkingUpdate = YES;
    [self.tableView reloadData];
    NSURL *url = [NSURL URLWithString:LCNPReleasesAPIURLString];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 20.0;
    [request setValue:@"LC-iOSNative/1" forHTTPHeaderField:@"User-Agent"];
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return;
            strongSelf.checkingUpdate = NO;
            [strongSelf.tableView reloadData];
            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
                ? ((NSHTTPURLResponse *)response).statusCode : 0;
            if (status == 404) {
                LCNPShowAlert(strongSelf, @"已是最新", @"暂无正式发布，当前 v1 为最新测试版。");
                return;
            }
            if (error != nil || data.length == 0 || status < 200 || status >= 300) {
                LCNPShowAlert(strongSelf, @"检查失败",
                    error.localizedDescription ?: @"网络请求失败，请稍后重试。");
                return;
            }
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            NSString *tag = [json isKindOfClass:[NSDictionary class]]
                ? LCNPStringFromObject(json[@"tag_name"]) : nil;
            if (tag.length == 0) {
                LCNPShowAlert(strongSelf, @"检查失败", @"没有读到发布版本。");
            } else if (LCNPVersionIsNewer(tag, LCNPVersion)) {
                LCNPShowAlert(strongSelf, @"有新版本",
                    [NSString stringWithFormat:@"发现 %@，当前为 v%@。", tag, LCNPVersion]);
            } else {
                LCNPShowAlert(strongSelf, @"已是最新",
                    [NSString stringWithFormat:@"当前 v%@ 已是最新。", LCNPVersion]);
            }
        });
    }] resume];
}

- (void)imagePickerController:(UIImagePickerController *)picker
didFinishPickingMediaWithInfo:(NSDictionary *)info {
    __weak typeof(self) weakSelf = self;
    [picker dismissViewControllerAnimated:YES completion:^{
        [weakSelf savePickedWallpaperFromInfo:info];
    }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)savePickedWallpaperFromInfo:(NSDictionary *)info {
    @try {
        UIImage *image = info[UIImagePickerControllerOriginalImage];
        if (![image isKindOfClass:[UIImage class]]) {
            LCNPShowAlert(self, @"设置失败", @"没有读到所选图片。");
            return;
        }
        CGFloat longEdge = MAX(image.size.width, image.size.height);
        UIImage *output = image;
        if (longEdge > 2048.0) {
            CGFloat scale = 2048.0 / longEdge;
            CGSize size = CGSizeMake(MAX(1.0, image.size.width * scale),
                                     MAX(1.0, image.size.height * scale));
            UIGraphicsImageRenderer *renderer =
                [[UIGraphicsImageRenderer alloc] initWithSize:size];
            output = [renderer imageWithActions:
                ^(UIGraphicsImageRendererContext *context) {
                    [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
                }];
        }
        NSData *data = UIImageJPEGRepresentation(output, 0.88);
        if (data.length == 0 || data.length > 8 * 1024 * 1024) {
            LCNPShowAlert(self, @"设置失败", @"图片太大或无法保存，请换一张。");
            return;
        }
        if (![LCNPSettings setCustomWallpaperData:data]) {
            LCNPShowAlert(self, @"设置失败", @"背景保存失败，请重试。");
            return;
        }
        [[LCNPDesktopManager sharedManager] applyModuleSettings];
        [self.tableView reloadData];
    } @catch (NSException *exception) {
        LCNPShowAlert(self, @"设置失败", @"设置背景时出错，请重试。");
    }
}

@end

#pragma mark - 悬浮球设置页

@interface LCNPFloatingBallSettingsViewController ()
- (void)applyBallSettings;
@end

@implementation LCNPFloatingBallSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    LCNPApplyNativeTableStyle(self, @"悬浮球", nil);
    self.navigationItem.largeTitleDisplayMode =
        UINavigationItemLargeTitleDisplayModeAlways;
}

- (void)lcnp_refreshPage { [self.tableView reloadData]; }
- (void)applyBallSettings {
    // 只套悬浮球本身；桌面重建与球设置无关，不重复触发。
    [[LCNPFloatingBallManager sharedManager] applyEnabledSetting];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 5; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"开关与手势", @"大小与透明度", @"闲置淡化", @"贴边吸附", @"红点"][section];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [@[@5, @2, @3, @2, @1][section] integerValue];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = LCNPCell(tableView, @"LCNPBallSettingsCell",
                                     UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSString *title = nil;
    NSString *detail = nil;
    NSString *symbol = @"circle.circle.fill";
    UIColor *color = [UIColor systemOrangeColor];
    UISwitch *toggle = nil;
    UISlider *slider = nil;
    if (indexPath.section == 0) {
        NSArray *rows = @[
            @[@"显示悬浮球", @"桌面、多任务与经典模式都显示"],
            @[@"单击", @"展开/收起右侧竖列（运行应用、加号、首页）"],
            @[@"双击", @"打开应用切换卡，竖列留在右侧"],
            @[@"竖列", @"点图标进应用、加号开切换卡、首页回桌面"],
            @[@"拖动", @"移动悬浮球位置"],
        ];
        title = rows[indexPath.row][0];
        detail = rows[indexPath.row][1];
        if (indexPath.row == 0) {
            toggle = [[UISwitch alloc] init];
            toggle.tag = 100;
            toggle.on = [LCNPSettings floatingBallEnabled];
        }
    } else if (indexPath.section == 1) {
        slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 150, 31)];
        if (indexPath.row == 0) {
            title = @"大小";
            detail = [NSString stringWithFormat:@"%.0f", [LCNPSettings floatingBallDiameter]];
            slider.minimumValue = 48; slider.maximumValue = 96;
            slider.value = [LCNPSettings floatingBallDiameter]; slider.tag = 200;
        } else {
            title = @"不透明度";
            detail = [NSString stringWithFormat:@"%.0f%%", [LCNPSettings floatingBallOpacity] * 100.0];
            slider.minimumValue = 0.62; slider.maximumValue = 1.0;
            slider.value = [LCNPSettings floatingBallOpacity]; slider.tag = 201;
        }
    } else if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            title = @"闲置淡化"; detail = @"停一会儿自动变淡";
            toggle = [[UISwitch alloc] init]; toggle.tag = 300;
            toggle.on = [LCNPSettings floatingBallIdleFadeEnabled];
        } else {
            slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 150, 31)];
            if (indexPath.row == 1) {
                title = @"等待时间";
                detail = [NSString stringWithFormat:@"%.0f 秒", [LCNPSettings floatingBallIdleFadeDelay]];
                slider.minimumValue = 1; slider.maximumValue = 10;
                slider.value = [LCNPSettings floatingBallIdleFadeDelay]; slider.tag = 301;
            } else {
                title = @"淡化程度";
                detail = [NSString stringWithFormat:@"%.0f%%", [LCNPSettings floatingBallIdleFadeAlpha] * 100.0];
                slider.minimumValue = 0.55; slider.maximumValue = 0.85;
                slider.value = [LCNPSettings floatingBallIdleFadeAlpha]; slider.tag = 302;
            }
        }
    } else if (indexPath.section == 3) {
        if (indexPath.row == 0) {
            title = @"贴边吸附"; detail = @"停一会儿自动贴到屏幕边缘";
            toggle = [[UISwitch alloc] init]; toggle.tag = 400;
            toggle.on = [LCNPSettings floatingBallEdgeSnapEnabled];
        } else {
            title = @"等待时间";
            detail = [NSString stringWithFormat:@"%.0f 秒", [LCNPSettings floatingBallEdgeSnapDelay]];
            slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 150, 31)];
            slider.minimumValue = 1; slider.maximumValue = 15;
            slider.value = [LCNPSettings floatingBallEdgeSnapDelay]; slider.tag = 401;
        }
    } else {
        title = @"红点闪烁"; detail = @"悬浮球中心红点呼吸闪烁";
        toggle = [[UISwitch alloc] init]; toggle.tag = 500;
        toggle.on = [LCNPSettings floatingBallRedDotBlinkEnabled];
    }
    LCNPConfigureNativeCell(cell, LCNPSymbolSquareImage(symbol, color), title, detail);
    if (toggle != nil) {
        [toggle addTarget:self action:@selector(handleBallSwitch:)
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    } else if (slider != nil) {
        [slider addTarget:self action:@selector(handleBallSlider:)
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
    }
    return cell;
}

- (void)handleBallSwitch:(UISwitch *)sender {
    switch (sender.tag) {
        case 100: [LCNPSettings setFloatingBallEnabled:sender.isOn]; break;
        case 300: [LCNPSettings setFloatingBallIdleFadeEnabled:sender.isOn]; break;
        case 400: [LCNPSettings setFloatingBallEdgeSnapEnabled:sender.isOn]; break;
        default: [LCNPSettings setFloatingBallRedDotBlinkEnabled:sender.isOn]; break;
    }
    [self applyBallSettings];
}

- (void)handleBallSlider:(UISlider *)sender {
    switch (sender.tag) {
        case 200: [LCNPSettings setFloatingBallDiameter:sender.value]; break;
        case 201: [LCNPSettings setFloatingBallOpacity:sender.value]; break;
        case 301: [LCNPSettings setFloatingBallIdleFadeDelay:sender.value]; break;
        case 302: [LCNPSettings setFloatingBallIdleFadeAlpha:sender.value]; break;
        default: [LCNPSettings setFloatingBallEdgeSnapDelay:sender.value]; break;
    }
    [self applyBallSettings];
    if (sender.tracking == NO) [self.tableView reloadData];
}

@end

#pragma mark - App 更新页（原生 App Store 风）

static NSString *LCNPUpdateDateText(NSDate *date) {
    if (date == nil) return @"";
    NSCalendar *calendar = [NSCalendar currentCalendar];
    if ([calendar isDateInToday:date]) return @"今天";
    if ([calendar isDateInYesterday:date]) return @"昨天";
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_CN"];
    NSInteger year = [calendar component:NSCalendarUnitYear fromDate:date];
    NSInteger nowYear = [calendar component:NSCalendarUnitYear
                                   fromDate:[NSDate date]];
    formatter.dateFormat = year == nowYear ? @"M月d日" : @"yyyy年M月d日";
    return [formatter stringFromDate:date] ?: @"";
}

static NSDate *LCNPParseSourceDate(NSString *value) {
    if (value.length == 0) return nil;
    static NSArray<NSDateFormatter *> *formatters = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableArray *list = [NSMutableArray array];
        for (NSString *format in @[@"yyyy-MM-dd'T'HH:mm:ssZ",
                                   @"yyyy-MM-dd'T'HH:mm:ss",
                                   @"yyyy-MM-dd HH:mm:ss",
                                   @"yyyy-MM-dd", @"yyyy/MM/dd"]) {
            NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
            formatter.locale =
                [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            formatter.dateFormat = format;
            [list addObject:formatter];
        }
        formatters = list;
    });
    for (NSDateFormatter *formatter in formatters) {
        NSDate *date = [formatter dateFromString:value];
        if (date != nil) return date;
    }
    return nil;
}

@interface LCNPAppUpdateCell : UITableViewCell
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UIButton *actionButton;
@property (nonatomic, strong) UILabel *descriptionLabel;
@property (nonatomic, strong) UIButton *moreButton;
@property (nonatomic, strong) UIView *separatorView;
@property (nonatomic, copy) void (^onAction)(void);
@property (nonatomic, copy) void (^onMore)(void);
@property (nonatomic, assign) BOOL expanded;
@property (nonatomic, assign) BOOL needsMore;
/// 0 单行整卡 1 首行 2 中间行 3 末行：一张白卡多行，只首末圆角。
@property (nonatomic, assign) NSInteger cardPosition;
- (void)configureWithIcon:(UIImage *)icon
                     name:(NSString *)name
                     date:(NSString *)date
              description:(NSString *)description
              actionTitle:(NSString *)actionTitle
                 expanded:(BOOL)expanded
           showsSeparator:(BOOL)showsSeparator
             cardPosition:(NSInteger)cardPosition;
+ (CGFloat)heightForName:(NSString *)name
             description:(NSString *)description
                expanded:(BOOL)expanded
                   width:(CGFloat)width;
@end

@implementation LCNPAppUpdateCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self == nil) return nil;
    self.backgroundColor = [UIColor clearColor];
    self.contentView.backgroundColor = [UIColor clearColor];
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _cardView = [[UIView alloc] init];
    _cardView.backgroundColor =
        [UIColor secondarySystemGroupedBackgroundColor];
    _cardView.layer.cornerCurve = kCACornerCurveContinuous;
    [self.contentView addSubview:_cardView];

    _iconView = [[UIImageView alloc] init];
    _iconView.contentMode = UIViewContentModeScaleAspectFill;
    _iconView.clipsToBounds = YES;
    _iconView.layer.cornerRadius = 14.0;
    _iconView.layer.cornerCurve = kCACornerCurveContinuous;
    [_cardView addSubview:_iconView];

    _nameLabel = [[UILabel alloc] init];
    _nameLabel.font = [UIFont systemFontOfSize:18.0
                                        weight:UIFontWeightSemibold];
    _nameLabel.numberOfLines = 2;
    [_cardView addSubview:_nameLabel];

    _dateLabel = [[UILabel alloc] init];
    _dateLabel.font = [UIFont systemFontOfSize:15.0];
    _dateLabel.textColor = [UIColor secondaryLabelColor];
    [_cardView addSubview:_dateLabel];

    _actionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _actionButton.titleLabel.font =
        [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
    [_actionButton setTitleColor:[UIColor systemBlueColor]
                        forState:UIControlStateNormal];
    _actionButton.backgroundColor = [UIColor tertiarySystemFillColor];
    _actionButton.layer.cornerRadius = 17.0;
    _actionButton.layer.cornerCurve = kCACornerCurveContinuous;
    [_actionButton addTarget:self
                      action:@selector(actionTapped)
            forControlEvents:UIControlEventTouchUpInside];
    [_cardView addSubview:_actionButton];

    _descriptionLabel = [[UILabel alloc] init];
    _descriptionLabel.font = [UIFont systemFontOfSize:15.0];
    _descriptionLabel.textColor = [UIColor secondaryLabelColor];
    _descriptionLabel.numberOfLines = 0;
    [_cardView addSubview:_descriptionLabel];

    _moreButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _moreButton.titleLabel.font = [UIFont systemFontOfSize:15.0];
    [_moreButton setTitleColor:[UIColor systemBlueColor]
                      forState:UIControlStateNormal];
    _moreButton.contentHorizontalAlignment =
        UIControlContentHorizontalAlignmentRight;
    [_moreButton addTarget:self
                    action:@selector(moreTapped)
          forControlEvents:UIControlEventTouchUpInside];
    [_cardView addSubview:_moreButton];

    _separatorView = [[UIView alloc] init];
    _separatorView.backgroundColor = [UIColor separatorColor];
    [_cardView addSubview:_separatorView];
    return self;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.iconView.image = nil;
    self.nameLabel.text = nil;
    self.dateLabel.text = nil;
    self.descriptionLabel.text = nil;
    [self.actionButton setTitle:nil forState:UIControlStateNormal];
    self.onAction = nil;
    self.onMore = nil;
}

- (void)actionTapped {
    if (self.onAction != nil) self.onAction();
}

- (void)moreTapped {
    if (self.onMore != nil) self.onMore();
}

- (void)configureWithIcon:(UIImage *)icon
                     name:(NSString *)name
                     date:(NSString *)date
              description:(NSString *)description
              actionTitle:(NSString *)actionTitle
                 expanded:(BOOL)expanded
           showsSeparator:(BOOL)showsSeparator
             cardPosition:(NSInteger)cardPosition {
    self.iconView.image = icon;
    self.nameLabel.text = name;
    self.dateLabel.text = date;
    self.descriptionLabel.text = description;
    [self.actionButton setTitle:actionTitle
                       forState:UIControlStateNormal];
    self.expanded = expanded;
    self.separatorView.hidden = !showsSeparator;
    self.cardPosition = cardPosition;
    CGFloat descriptionWidth = MAX(120.0,
        CGRectGetWidth(self.bounds) - 64.0);
    CGRect rect = [description ?: @""
        boundingRectWithSize:CGSizeMake(descriptionWidth, 10000.0)
                     options:NSStringDrawingUsesLineFragmentOrigin
                  attributes:@{NSFontAttributeName:
                      [UIFont systemFontOfSize:15.0]}
                     context:nil];
    self.needsMore = ceil(CGRectGetHeight(rect)) > 42.0;
    self.moreButton.hidden = !self.needsMore;
    [self.moreButton setTitle:expanded ? @"收起" : @"更多"
                     forState:UIControlStateNormal];
    [self setNeedsLayout];
}

+ (CGFloat)heightForName:(NSString *)name
             description:(NSString *)description
                expanded:(BOOL)expanded
                   width:(CGFloat)width {
    CGFloat cardWidth = MAX(200.0, width - 32.0);
    CGFloat textWidth = cardWidth - 16.0 - 60.0 - 12.0 - 72.0 - 8.0;
    CGRect nameRect = [name ?: @""
        boundingRectWithSize:CGSizeMake(MAX(80.0, textWidth), 48.0)
                     options:NSStringDrawingUsesLineFragmentOrigin
                  attributes:@{NSFontAttributeName:
                      [UIFont systemFontOfSize:18.0
                                        weight:UIFontWeightSemibold]}
                     context:nil];
    CGFloat headerHeight = MAX(60.0, ceil(CGRectGetHeight(nameRect)) + 22.0);
    CGFloat descriptionWidth = cardWidth - 32.0 - 52.0;
    CGRect descriptionRect = [description ?: @""
        boundingRectWithSize:CGSizeMake(MAX(120.0, descriptionWidth),
                                        expanded ? 10000.0 : 42.0)
                     options:NSStringDrawingUsesLineFragmentOrigin
                  attributes:@{NSFontAttributeName:
                      [UIFont systemFontOfSize:15.0]}
                     context:nil];
    CGFloat descriptionHeight =
        MIN(expanded ? 10000.0 : 42.0, ceil(CGRectGetHeight(descriptionRect)));
    return 16.0 + headerHeight + 10.0 + MAX(20.0, descriptionHeight) + 16.0;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.contentView.bounds;
    self.cardView.frame = CGRectMake(16.0, 0.0,
        MAX(0.0, CGRectGetWidth(bounds) - 32.0), CGRectGetHeight(bounds));
    // 一张白卡多行：只有首行上圆角、末行下圆角，中间行直角相连。
    self.cardView.layer.cornerRadius = 24.0;
    CACornerMask corners = 0;
    if (self.cardPosition == 0 || self.cardPosition == 1) {
        corners |= kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    }
    if (self.cardPosition == 0 || self.cardPosition == 3) {
        corners |= kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    }
    self.cardView.layer.maskedCorners = corners;
    self.cardView.clipsToBounds = YES;
    CGFloat cardWidth = CGRectGetWidth(self.cardView.bounds);
    self.iconView.frame = CGRectMake(16.0, 16.0, 60.0, 60.0);
    self.actionButton.frame =
        CGRectMake(cardWidth - 16.0 - 72.0, 29.0, 72.0, 34.0);
    CGFloat nameX = 88.0;
    CGFloat nameWidth = MAX(80.0, cardWidth - nameX - 72.0 - 24.0);
    CGSize nameSize = [self.nameLabel sizeThatFits:
        CGSizeMake(nameWidth, 48.0)];
    CGFloat nameHeight = MIN(48.0, MAX(23.0, ceil(nameSize.height)));
    self.nameLabel.frame = CGRectMake(nameX, 16.0, nameWidth, nameHeight);
    self.dateLabel.frame =
        CGRectMake(nameX, 16.0 + nameHeight + 1.0, nameWidth, 20.0);
    CGFloat headerBottom = MAX(76.0, 16.0 + nameHeight + 22.0);
    CGFloat descriptionY = headerBottom + 10.0;
    CGFloat descriptionWidth = MAX(120.0,
        cardWidth - 32.0 - (self.needsMore ? 52.0 : 0.0));
    CGSize descriptionSize = [self.descriptionLabel sizeThatFits:
        CGSizeMake(descriptionWidth, self.expanded ? 10000.0 : 42.0)];
    CGFloat descriptionHeight = MIN(self.expanded ? 10000.0 : 42.0,
                                    MAX(20.0, ceil(descriptionSize.height)));
    self.descriptionLabel.frame = CGRectMake(16.0, descriptionY,
                                             descriptionWidth,
                                             descriptionHeight);
    self.moreButton.frame = CGRectMake(cardWidth - 16.0 - 48.0,
        descriptionY + descriptionHeight - 22.0, 48.0, 22.0);
    self.separatorView.frame = CGRectMake(16.0,
        CGRectGetHeight(bounds) - 0.5, cardWidth - 32.0, 0.5);
}

@end

@interface LCNPAppUpdatesViewController ()
    <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *topBarView;
@property (nonatomic, strong) NSArray<NSDictionary *> *availableRows;
@property (nonatomic, strong) NSArray<NSDictionary *> *recentRows;
@property (nonatomic, strong) NSMutableSet<NSString *> *expandedKeys;
@property (nonatomic, assign) BOOL refreshing;
@property (nonatomic, assign) BOOL didRefreshOnce;
@property (nonatomic, copy) NSString *refreshStatusText;
@end

@implementation LCNPAppUpdatesViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.expandedKeys = [NSMutableSet set];
    self.availableRows = @[];
    self.recentRows = @[];

    self.topBarView = [[UIView alloc] initWithFrame:CGRectZero];
    self.topBarView.backgroundColor = [UIColor clearColor];
    [self.view addSubview:self.topBarView];

    UIButton *back = [self glassCircleButtonWithSymbol:@"chevron.backward"
                                                 label:@"返回"];
    [back addTarget:self action:@selector(handleBack)
   forControlEvents:UIControlEventTouchUpInside];
    back.tag = 1;
    [self.topBarView addSubview:back];
    UIButton *close = [self glassCircleButtonWithSymbol:@"xmark"
                                                  label:@"关闭"];
    [close addTarget:self action:@selector(handleBack)
    forControlEvents:UIControlEventTouchUpInside];
    close.tag = 2;
    [self.topBarView addSubview:close];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
    title.text = @"App 更新";
    title.font = [UIFont systemFontOfSize:19.0 weight:UIFontWeightSemibold];
    title.textColor = [UIColor labelColor];
    title.textAlignment = NSTextAlignmentCenter;
    title.tag = 3;
    [self.topBarView addSubview:title];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero
                                                  style:UITableViewStylePlain];
    self.tableView.backgroundColor = [UIColor clearColor];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.alwaysBounceVertical = YES;
    [self.tableView registerClass:[LCNPAppUpdateCell class]
           forCellReuseIdentifier:@"LCNPAppUpdateCell"];
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(handlePullRefresh:)
      forControlEvents:UIControlEventValueChanged];
    self.tableView.refreshControl = refresh;
    [self.view addSubview:self.tableView];

    [[NSNotificationCenter defaultCenter]
        addObserver:self selector:@selector(lcnp_refreshPage)
               name:@"LCNPSourceVersionsUpdated" object:nil];
    [self lcnp_refreshPage];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UIButton *)glassCircleButtonWithSymbol:(NSString *)symbol
                                    label:(NSString *)label {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIVisualEffectView *glass = LCNPCreateLiquidGlassView(22.0);
    glass.frame = CGRectMake(0.0, 0.0, 44.0, 44.0);
    glass.userInteractionEnabled = NO;
    [button addSubview:glass];
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:17.0
                                                        weight:UIImageSymbolWeightSemibold];
    [button setImage:[UIImage systemImageNamed:symbol
                             withConfiguration:configuration]
            forState:UIControlStateNormal];

    // 玻璃层是子视图会盖住按钮图标：图标置顶并用深色，浅底才看得见。
    button.tintColor = [UIColor colorWithWhite:0.15 alpha:1.0];
    if (button.imageView != nil) {
        [button bringSubviewToFront:button.imageView];
    }
    button.accessibilityLabel = label;
    return button;
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat top = self.view.safeAreaInsets.top;
    CGFloat barHeight = top + 64.0;
    self.topBarView.frame = CGRectMake(0.0, 0.0,
                                       CGRectGetWidth(bounds), barHeight);
    UIButton *back = (UIButton *)[self.topBarView viewWithTag:1];
    UIButton *close = (UIButton *)[self.topBarView viewWithTag:2];
    UILabel *title = (UILabel *)[self.topBarView viewWithTag:3];
    back.frame = CGRectMake(16.0, top + 10.0, 44.0, 44.0);
    close.frame = CGRectMake(CGRectGetWidth(bounds) - 60.0,
                             top + 10.0, 44.0, 44.0);
    title.frame = CGRectMake(76.0, top + 10.0,
                             CGRectGetWidth(bounds) - 152.0, 44.0);
    self.tableView.frame = CGRectMake(0.0, barHeight,
                                      CGRectGetWidth(bounds),
                                      CGRectGetHeight(bounds) - barHeight);
}

- (void)handleBack {
    if (self.onBackToDesktop != nil) self.onBackToDesktop();
}

- (void)handlePullRefresh:(UIRefreshControl *)sender {
    if (self.refreshing) return;
    self.refreshing = YES;
    self.refreshStatusText = @"正在检查更新…";
    [self.tableView reloadData];
    if (self.onRefreshSources == nil) {
        self.refreshing = NO;
        [sender endRefreshing];
        [self lcnp_refreshPage];
        return;
    }
    __weak typeof(self) weakSelf = self;
    self.onRefreshSources(^(BOOL success, NSString *errorMessage) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        strongSelf.refreshing = NO;
        strongSelf.didRefreshOnce = YES;
        [sender endRefreshing];
        [strongSelf lcnp_refreshPage];
        if (!success) {
            strongSelf.refreshStatusText = errorMessage.length > 0
                ? [NSString stringWithFormat:@"刷新失败：%@", errorMessage]
                : @"刷新失败，检查网络后重试";
        } else if (strongSelf.availableRows.count == 0) {
            strongSelf.refreshStatusText = @"已是最新";
        } else {
            strongSelf.refreshStatusText =
                [NSString stringWithFormat:@"有 %ld 个可用更新",
                    (long)strongSelf.availableRows.count];
        }
        [strongSelf.tableView reloadData];
    });
}

- (LCNPAppModel *)installedAppForRecord:(NSDictionary *)record {
    NSString *key = LCNPStringFromObject(record[@"key"]);
    NSString *bundleId = LCNPStringFromObject(record[@"bundleId"]);
    NSString *folderName = LCNPStringFromObject(record[@"folderName"]);
    NSString *toVersion = LCNPStringFromObject(record[@"toVersion"]);
    // 严格按唯一性匹配：先文件夹名（唯一），再 bundleId+版本，
    // 最后才 key。旧版三条件 OR 会跨字段误配到别的应用，
    // 图标和打开目标都串成同一个。
    if (folderName.length > 0) {
        for (LCNPAppModel *app in self.installedApps ?: @[]) {
            if (!app.isPluginPseudoApp &&
                [app.folderName isEqualToString:folderName]) return app;
        }
    }
    if (bundleId.length > 0) {
        LCNPAppModel *fallback = nil;
        for (LCNPAppModel *app in self.installedApps ?: @[]) {
            if (app.isPluginPseudoApp ||
                ![app.bundleId isEqualToString:bundleId]) continue;
            if (toVersion.length == 0 ||
                LCNPCompareVersions(app.versionString, toVersion) ==
                    NSOrderedSame) return app;
            if (fallback == nil) fallback = app;
        }
        if (fallback != nil) return fallback;
    }
    if (key.length > 0) {
        for (LCNPAppModel *app in self.installedApps ?: @[]) {
            if (!app.isPluginPseudoApp &&
                [LCNPUpdateKeyForApp(app) isEqualToString:key]) return app;
        }
    }
    return nil;
}

- (void)lcnp_refreshPage {
    if (!self.isViewLoaded) return;
    @try {
        LCNPReconcileInstalledAppsForUpdates(self.installedApps ?: @[]);
        NSDictionary *infos = LCNPStoredSourceAppInfos();
        NSMutableArray *available = [NSMutableArray array];
        for (LCNPAppModel *app in self.installedApps ?: @[]) {
            if (app.isPluginPseudoApp || app.folderMemberNames.count > 1) {
                continue;
            }
            NSDictionary *info = app.bundleId.length > 0
                ? infos[app.bundleId] : nil;
            NSString *sourceVersion =
                LCNPStringFromObject(info[@"version"]);
            if (!LCNPVersionIsNewer(sourceVersion, app.versionString)) {
                continue;
            }
            NSDate *date = LCNPParseSourceDate(
                LCNPStringFromObject(info[@"date"]));
            NSString *description =
                LCNPStringFromObject(info[@"description"]);
            if (description.length == 0) {
                description = LCNPStringFromObject(info[@"subtitle"]);
            }
            if (description.length == 0) {
                description = [NSString stringWithFormat:@"更新到版本 %@",
                    sourceVersion];
            }
            [available addObject:@{
                @"app": app,
                @"name": app.displayName ?: @"应用",
                @"date": date != nil ? LCNPUpdateDateText(date)
                    : [NSString stringWithFormat:@"版本 %@", sourceVersion],
                @"description": description,
                @"action": @"更新",
                @"info": info ?: @{},
                @"key": [NSString stringWithFormat:@"available-%@",
                    LCNPUpdateKeyForApp(app)],
            }];
        }
        self.availableRows = available;

        NSMutableArray *recent = [NSMutableArray array];
        for (NSDictionary *record in LCNPUpdateRecords()) {
            LCNPAppModel *app = [self installedAppForRecord:record];
            if (app == nil) continue;
            NSDictionary *info = app.bundleId.length > 0
                ? infos[app.bundleId] : nil;
            NSString *description =
                LCNPStringFromObject(record[@"description"]);
            if (description.length == 0 && info != nil &&
                LCNPCompareVersions(LCNPStringFromObject(info[@"version"]),
                    LCNPStringFromObject(record[@"toVersion"])) ==
                    NSOrderedSame) {
                description = LCNPStringFromObject(info[@"description"]);
            }
            if (description.length == 0) {
                description = [NSString stringWithFormat:@"已更新到版本 %@",
                    LCNPStringFromObject(record[@"toVersion"]) ?: @""];
            }
            NSDate *date = [record[@"date"] isKindOfClass:[NSDate class]]
                ? record[@"date"] : nil;
            [recent addObject:@{
                @"app": app,
                @"name": LCNPStringFromObject(record[@"name"]).length > 0
                    ? LCNPStringFromObject(record[@"name"])
                    : (app.displayName ?: @"应用"),
                @"date": LCNPUpdateDateText(date),
                @"description": description,
                @"action": @"打开",
                @"info": info ?: @{},
                @"key": [NSString stringWithFormat:@"recent-%@-%@",
                    LCNPStringFromObject(record[@"key"]) ?: @"",
                    LCNPStringFromObject(record[@"toVersion"]) ?: @""],
            }];
        }
        self.recentRows = recent;
        [self.tableView reloadData];
    } @catch (NSException *exception) {
        [self.tableView reloadData];
    }
}

- (NSArray<NSDictionary *> *)rowsForSection:(NSInteger)section {
    return section == 0 ? self.availableRows : self.recentRows;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    NSArray *rows = [self rowsForSection:section];
    return MAX(1, (NSInteger)rows.count);
}

- (UIView *)tableView:(UITableView *)tableView
viewForHeaderInSection:(NSInteger)section {
    UIView *header = [[UIView alloc] initWithFrame:
        CGRectMake(0.0, 0.0, CGRectGetWidth(tableView.bounds), 44.0)];
    UILabel *label = [[UILabel alloc] initWithFrame:
        CGRectMake(20.0, 8.0, CGRectGetWidth(tableView.bounds) - 40.0, 30.0)];
    label.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightSemibold];
    label.textColor = [UIColor secondaryLabelColor];
    if (section == 0) {
        label.text = self.refreshStatusText.length > 0
            ? [NSString stringWithFormat:@"可用更新 · %@",
                  self.refreshStatusText]
            : @"可用更新";
    } else {
        label.text = @"最近更新";
    }
    [header addSubview:label];
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView
heightForHeaderInSection:(NSInteger)section {
    return 44.0;
}

- (CGFloat)tableView:(UITableView *)tableView
heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *rows = [self rowsForSection:indexPath.section];
    if (rows.count == 0) return 64.0;
    NSDictionary *row = rows[indexPath.row];
    BOOL expanded = [self.expandedKeys containsObject:row[@"key"]];
    return [LCNPAppUpdateCell heightForName:row[@"name"]
                                description:row[@"description"]
                                   expanded:expanded
                                      width:CGRectGetWidth(tableView.bounds)];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSArray *rows = [self rowsForSection:indexPath.section];
    if (rows.count == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.backgroundColor = [UIColor clearColor];
        cell.contentView.backgroundColor = [UIColor clearColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        // 空卡也留 16 边距，不贴边裁切。
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16.0, 0.0,
            MAX(0.0, CGRectGetWidth(tableView.bounds) - 32.0), 64.0)];
        card.backgroundColor =
            [UIColor secondarySystemGroupedBackgroundColor];
        card.layer.cornerRadius = 24.0;
        card.layer.cornerCurve = kCACornerCurveContinuous;
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [cell.contentView addSubview:card];
        UILabel *emptyLabel = [[UILabel alloc] initWithFrame:
            CGRectMake(16.0, 0.0, CGRectGetWidth(card.bounds) - 32.0, 64.0)];
        emptyLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        emptyLabel.text = indexPath.section == 0
            ? (self.refreshing ? @"正在检查更新…"
                : (self.didRefreshOnce ? @"已是最新" : @"暂无可用更新，下拉刷新检查"))
            : @"暂无最近更新记录";
        emptyLabel.textColor = [UIColor secondaryLabelColor];
        emptyLabel.font = [UIFont systemFontOfSize:16.0];
        [card addSubview:emptyLabel];
        return cell;
    }
    NSDictionary *row = rows[indexPath.row];
    LCNPAppModel *app = row[@"app"];
    LCNPAppUpdateCell *cell = [tableView
        dequeueReusableCellWithIdentifier:@"LCNPAppUpdateCell"
                             forIndexPath:indexPath];
    BOOL expanded = [self.expandedKeys containsObject:row[@"key"]];
    [cell configureWithIcon:[app cachedIconImage] ?: [app iconImage]
                       name:row[@"name"]
                       date:row[@"date"]
                description:row[@"description"]
                actionTitle:row[@"action"]
                   expanded:expanded
             showsSeparator:indexPath.row < (NSInteger)rows.count - 1
             cardPosition:rows.count == 1 ? 0
                 : (indexPath.row == 0 ? 1
                 : (indexPath.row == (NSInteger)rows.count - 1 ? 3 : 2))];
    __weak typeof(self) weakSelf = self;
    NSString *key = row[@"key"];
    cell.onMore = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        if ([strongSelf.expandedKeys containsObject:key]) {
            [strongSelf.expandedKeys removeObject:key];
        } else {
            [strongSelf.expandedKeys addObject:key];
        }
        [strongSelf.tableView reloadRowsAtIndexPaths:@[indexPath]
                                    withRowAnimation:UITableViewRowAnimationAutomatic];
    };
    cell.onAction = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) return;
        if (indexPath.section == 0) {
            [strongSelf confirmUpdateRow:row];
        } else if (strongSelf.onOpenApp != nil) {
            strongSelf.onOpenApp(app);
        }
    };
    return cell;
}

- (void)confirmUpdateRow:(NSDictionary *)row {
    NSDictionary *info = row[@"info"];
    NSString *downloadURL = LCNPStringFromObject(info[@"downloadURL"]);
    if (downloadURL.length == 0) {
        LCNPShowAlert(self, @"没有下载地址",
                      @"这个应用没给下载地址，请回 LC 原生源页安装。");
        return;
    }
    if (self.presentedViewController != nil) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:row[@"name"]
                         message:@"通过 LC 下载安装新版本？"
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"更新"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        @try {
            NSURLComponents *components = [[NSURLComponents alloc] init];
            components.scheme = [LCNPEnv currentAppURLScheme];
            components.host = @"install";
            components.queryItems = @[[NSURLQueryItem
                queryItemWithName:@"url" value:downloadURL]];
            NSURL *installURL = components.URL;
            [[LCNPDesktopManager sharedManager] resignKeyToNativeWindow];
            [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
            if (installURL != nil) {
                [[UIApplication sharedApplication] openURL:installURL
                                                   options:@{}
                                         completionHandler:nil];
            } else {
                LCNPShowAlert(weakSelf, @"安装失败",
                              @"拼不出安装链接，请回 LC 原生源页安装。");
            }
        } @catch (NSException *exception) {
            LCNPShowAlert(weakSelf, @"安装失败",
                          @"安装时出错，请回 LC 原生源页安装。");
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
        style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - 模块页

/// 模块签名状态：优先调 LC 本体的 checkCodeSignature（照 LC 原生「已签名」
/// 徽标口径），符号不在时退回查 Mach-O 是否带 LC_CODE_SIGNATURE。
static BOOL LCNPModuleFileSigned(NSString *path) {
    if (path.length == 0) return NO;
    @try {
        typedef bool (*LCNPCheckSignatureFn)(const char *);
        static LCNPCheckSignatureFn checkFn = NULL;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            checkFn = (LCNPCheckSignatureFn)dlsym(RTLD_DEFAULT,
                                                  "checkCodeSignature");
        });
        if (checkFn != NULL) {
            return checkFn(path.fileSystemRepresentation);
        }
        NSData *data = [NSData dataWithContentsOfFile:path
                                              options:NSDataReadingMappedIfSafe
                                                error:NULL];
        if (data.length < 32) return NO;
        const uint8_t *bytes = data.bytes;
        uint32_t magic = 0;
        memcpy(&magic, bytes, 4);
        // 只处理常见的 64 位 Mach-O（arm64 dylib）；fat 取第一个切片。
        NSUInteger offset = 0;
        if (magic == 0xCAFEBABE || magic == 0xBEBAFECA) {
            if (data.length < 48) return NO;
            uint32_t sliceOffset = 0;
            memcpy(&sliceOffset, bytes + 8 + 8, 4);
            offset = NSSwapBigIntToHost(sliceOffset);
            if (offset + 32 > data.length) return NO;
            memcpy(&magic, bytes + offset, 4);
        }
        if (magic != 0xFEEDFACF && magic != 0xCFFAEDFE) return NO;
        uint32_t commandCount = 0;
        memcpy(&commandCount, bytes + offset + 16, 4);
        if (magic == 0xCFFAEDFE) commandCount = NSSwapInt(commandCount);
        NSUInteger cursor = offset + 32;
        for (uint32_t i = 0; i < commandCount && cursor + 8 <= data.length; i++) {
            uint32_t type = 0, size = 0;
            memcpy(&type, bytes + cursor, 4);
            memcpy(&size, bytes + cursor + 4, 4);
            if (magic == 0xCFFAEDFE) {
                type = NSSwapInt(type);
                size = NSSwapInt(size);
            }
            if (type == 0x1D) return YES; // LC_CODE_SIGNATURE
            if (size < 8) break;
            cursor += size;
        }
    } @catch (NSException *exception) {
        return NO;
    }
    return NO;
}

static BOOL LCNPModuleSigned(NSString *path, BOOL isFolder) {
    if (!isFolder) return LCNPModuleFileSigned(path);
    // 文件夹：里面模块全签了才算已签名；framework 查主二进制。
    @try {
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSArray<NSString *> *entries =
            [fileManager contentsOfDirectoryAtPath:path error:NULL];
        BOOL found = NO;
        for (NSString *name in entries) {
            NSString *base = [name hasSuffix:@".disabled"]
                ? [name substringToIndex:name.length - @".disabled".length]
                : name;
            NSString *entryPath = [path stringByAppendingPathComponent:name];
            if ([base hasSuffix:@".dylib"]) {
                found = YES;
                if (!LCNPModuleFileSigned(entryPath)) return NO;
            } else if ([base hasSuffix:@".framework"]) {
                found = YES;
                NSString *binary = [base stringByDeletingPathExtension];
                NSString *binaryPath =
                    [entryPath stringByAppendingPathComponent:binary];
                if (!LCNPModuleFileSigned(binaryPath)) return NO;
            }
        }
        return found;
    } @catch (NSException *exception) {
        return NO;
    }
}

/// 模块是否已加载进当前进程（dyld 镜像名单里有同名 dylib/framework）。
/// 已加载运行的哪怕文件已被改名停用，本次运行里它就是开着的，开关须显示开。
static BOOL LCNPModuleIsLoaded(NSString *baseName) {
    @try {
        if (baseName.length == 0) return NO;
        NSString *frameworkNeedle =
            [NSString stringWithFormat:@"/%@/", baseName];
        uint32_t count = _dyld_image_count();
        for (uint32_t i = 0; i < count; i++) {
            const char *imageName = _dyld_get_image_name(i);
            if (imageName == NULL) continue;
            NSString *path = [NSString stringWithUTF8String:imageName];
            NSString *fileName = path.lastPathComponent;
            if ([fileName hasSuffix:@".disabled"]) {
                fileName = [fileName substringToIndex:
                    fileName.length - @".disabled".length];
            }
            if ([fileName isEqualToString:baseName] ||
                [path containsString:frameworkNeedle]) {
                return YES;
            }
        }
    } @catch (NSException *exception) {
        return NO;
    }
    return NO;
}

/// 左上 SideStore 图标照 LC 原版：用内置 SideStore 的真图标
/// （BuiltInSideStoreAppInfo.iconIsDarkIcon：Frameworks/SideStoreApp.framework
/// 的应用图标，缓存 Documents/SideStore/Library/Caches/
/// BuiltInSideStoreIconCache/LCAppIcon{Light,Dark}.png），不是双箭头符号。
static UIImage *LCNPSideStoreIconImage(void) {
    static UIImage *cached = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @try {
            BOOL dark = NO;
            dark = UITraitCollection.currentTraitCollection
                       .userInterfaceStyle == UIUserInterfaceStyleDark;

            NSURL *documents = [NSFileManager.defaultManager
                URLsForDirectory:NSDocumentDirectory
                       inDomains:NSUserDomainMask].firstObject;
            NSString *cacheDir = [documents.path
                stringByAppendingPathComponent:
                    @"SideStore/Library/Caches/BuiltInSideStoreIconCache"];
            for (NSString *name in @[dark ? @"LCAppIconDark.png"
                                          : @"LCAppIconLight.png",
                                     @"LCAppIconLight.png",
                                     @"LCAppIconDark.png"]) {
                UIImage *image = [UIImage imageWithContentsOfFile:
                    [cacheDir stringByAppendingPathComponent:name]];
                if (image != nil) { cached = image; return; }
            }
            NSURL *frameworkURL = [NSBundle.mainBundle.bundleURL
                URLByAppendingPathComponent:
                    @"Frameworks/SideStoreApp.framework"];
            // 原版 generateIconForBundleURL:style:hasBorder: 生成图标。
            SEL genSel = NSSelectorFromString(
                @"generateIconForBundleURL:style:hasBorder:");
            if ([UIImage respondsToSelector:genSel]) {
                cached = ((UIImage *(*)(id, SEL, NSURL *, NSInteger, BOOL))
                    objc_msgSend)((id)UIImage.class, genSel, frameworkURL,
                                  dark ? 1 : 0, YES);
                if (cached != nil) return;
            }
            // 退回 framework 包内图标文件（Assets.car 读不到时找 png）。
            NSBundle *framework = [NSBundle bundleWithURL:frameworkURL];
            NSDictionary *icons = framework.infoDictionary[@"CFBundleIcons"];
            NSArray *files = icons[@"CFBundlePrimaryIcon"][@"CFBundleIconFiles"];
            for (NSString *file in files.reverseObjectEnumerator) {
                for (NSString *suffix in @[@"@3x.png", @"@2x.png", @".png"]) {
                    NSString *path = [frameworkURL.path
                        stringByAppendingPathComponent:
                            [file stringByAppendingString:suffix]];
                    UIImage *image = [UIImage imageWithContentsOfFile:path];
                    if (image != nil) { cached = image; return; }
                }
            }
            for (NSString *file in @[@"AppIcon60x60@3x.png",
                                     @"AppIcon60x60@2x.png"]) {
                UIImage *image = [UIImage imageWithContentsOfFile:
                    [frameworkURL.path stringByAppendingPathComponent:file]];
                if (image != nil) { cached = image; return; }
            }
        } @catch (NSException *exception) {
            cached = nil;
        }
    });
    return cached;
}

@interface LCNPModulesViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *modules;
@property (nonatomic, assign) BOOL signingModules;
- (void)reloadModules;
- (NSArray<NSURL *> *)tweakDirectoryURLs;
- (void)installModuleBarButtons;
- (void)handleModuleBack;
- (void)handleOpenSideStore;
- (void)handleSignAllModules;
- (NSArray<NSURL *> *)moduleFilesToSign;
- (void)handleImportModule;
- (void)handleNewModuleFolder;
- (NSURL *)primaryTweakDirectoryURL;
- (void)migrateSharedOnlyModulesToNativeDirectory;
- (void)patchImportedModuleAtURL:(NSURL *)url;
@end

@implementation LCNPModulesViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    LCNPApplyNativeTableStyle(self, @"模块", @"Tweaks 插件");
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self
                action:@selector(handlePullRefresh:)
      forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
    [self installModuleBarButtons];
    [self reloadModules];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 设置推入时也要显示右上角入口；每次出现都重装。
    [self installModuleBarButtons];
    [self migrateSharedOnlyModulesToNativeDirectory];
    [self reloadModules];
}

- (void)handleModuleBack {
    // 桌面「模块」伪应用进入：直接回桌面，不回设置。
    if (self.onBackToDesktop != nil) {
        self.onBackToDesktop();
        return;
    }
    if (self.navigationController.viewControllers.count > 1) {
        [self.navigationController popViewControllerAnimated:YES];
    } else {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)installModuleBarButtons {
    // 左上：返回桌面 + SideStore 小圆图标并排；右上签名 + 加号小胶囊。
    // 不放更多/刷新。签名必须常驻（没证书点按给中文提示），签名中转圈。
    // 图标必须预缩放并锁尺寸：真图标原图很大，只设 frame 时 iOS 26
    // 导航栏会按原图固有尺寸把胶囊撑成巨大长条并拉伸图标。
    UIImageSymbolConfiguration *barSymbol =
        [UIImageSymbolConfiguration configurationWithPointSize:17.0
                                                       weight:UIImageSymbolWeightSemibold];
    UIBarButtonItem *back = [[UIBarButtonItem alloc]
        initWithImage:[[UIImage systemImageNamed:@"chevron.backward"]
                          imageByApplyingSymbolConfiguration:barSymbol]
                style:UIBarButtonItemStylePlain
               target:self
               action:@selector(handleModuleBack)];
    back.accessibilityLabel = @"返回桌面";

    // 图标 28×28 放在 42×34 容器里：左右上下都留内边距，
    // 不挨胶囊描边（34 图标正好顶满胶囊高度、右边贴边）。
    UIView *sideStoreContainer = [[UIView alloc]
        initWithFrame:CGRectMake(0.0, 0.0, 42.0, 34.0)];
    sideStoreContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [sideStoreContainer.widthAnchor constraintEqualToConstant:42.0],
        [sideStoreContainer.heightAnchor constraintEqualToConstant:34.0],
    ]];
    UIButton *sideStoreButton = [UIButton buttonWithType:UIButtonTypeCustom];
    sideStoreButton.frame = CGRectMake(4.0, 3.0, 28.0, 28.0);
    sideStoreButton.clipsToBounds = YES;
    sideStoreButton.layer.cornerRadius = 7.0;
    [sideStoreContainer addSubview:sideStoreButton];
    UIImage *sideStoreIcon = LCNPSideStoreIconImage();
    if (sideStoreIcon != nil) {
        // 预缩到 28×28 再上按钮，aspect fit 不拉伸。
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc]
            initWithSize:CGSizeMake(28.0, 28.0)];
        UIImage *smallIcon = [renderer
            imageWithActions:^(UIGraphicsImageRendererContext *context) {
                CGSize size = sideStoreIcon.size;
                CGFloat scale = MIN(28.0 / MAX(size.width, 1.0),
                                    28.0 / MAX(size.height, 1.0));
                CGSize drawSize = CGSizeMake(size.width * scale,
                                             size.height * scale);
                CGRect drawRect = CGRectMake((28.0 - drawSize.width) / 2.0,
                                             (28.0 - drawSize.height) / 2.0,
                                             drawSize.width, drawSize.height);
                [sideStoreIcon drawInRect:drawRect];
            }];
        [sideStoreButton setImage:smallIcon
                         forState:UIControlStateNormal];
        sideStoreButton.imageView.contentMode =
            UIViewContentModeScaleAspectFit;
        sideStoreButton.imageView.clipsToBounds = YES;
        sideStoreButton.imageView.layer.cornerRadius = 7.0;
        sideStoreButton.imageView.layer.masksToBounds = YES;
    } else {
        // 读不到真图标（无二合一）时蓝底白 S，不用双箭头冒充。
        sideStoreButton.backgroundColor = [UIColor systemBlueColor];
        sideStoreButton.layer.masksToBounds = YES;
        [sideStoreButton setTitle:@"S" forState:UIControlStateNormal];
        [sideStoreButton setTitleColor:[UIColor whiteColor]
                              forState:UIControlStateNormal];
        sideStoreButton.titleLabel.font =
            [UIFont boldSystemFontOfSize:17.0];
    }
    [sideStoreButton addTarget:self
                        action:@selector(handleOpenSideStore)
              forControlEvents:UIControlEventTouchUpInside];
    sideStoreButton.accessibilityLabel = @"SideStore";
    UIBarButtonItem *sideStore =
        [[UIBarButtonItem alloc] initWithCustomView:sideStoreContainer];
    self.navigationItem.leftBarButtonItems = @[back, sideStore];
    self.navigationItem.hidesBackButton = YES;

    // 签名不用 signature 符号（小尺寸糊成乱画），换清晰的印章对勾；
    // 同样放进带内边距的容器，不挨胶囊描边，签名中转圈同尺寸不跳动。
    UIView *signContainer = [[UIView alloc]
        initWithFrame:CGRectMake(0.0, 0.0, 40.0, 34.0)];
    signContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [signContainer.widthAnchor constraintEqualToConstant:40.0],
        [signContainer.heightAnchor constraintEqualToConstant:34.0],
    ]];
    if (self.signingModules) {
        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
            initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        spinner.center = CGPointMake(22.0, 17.0);
        [spinner startAnimating];
        [signContainer addSubview:spinner];
    } else {
        UIButton *signButton = [UIButton buttonWithType:UIButtonTypeSystem];
        signButton.frame = CGRectMake(8.0, 3.0, 28.0, 28.0);
        [signButton setImage:[[UIImage systemImageNamed:@"checkmark.seal"]
                                 imageByApplyingSymbolConfiguration:
                                     [UIImageSymbolConfiguration
                                         configurationWithPointSize:17.0
                                                             weight:UIImageSymbolWeightSemibold]]
                    forState:UIControlStateNormal];
        signButton.tintColor = [UIColor labelColor];
        [signButton addTarget:self
                       action:@selector(handleSignAllModules)
             forControlEvents:UIControlEventTouchUpInside];
        signButton.accessibilityLabel = @"全部签名";
        [signContainer addSubview:signButton];
    }
    UIBarButtonItem *sign =
        [[UIBarButtonItem alloc] initWithCustomView:signContainer];
    sign.accessibilityLabel = @"全部签名";

    UIBarButtonItem *add = nil;
    __weak typeof(self) weakSelf = self;
    UIMenu *addMenu = [UIMenu menuWithTitle:@"" children:@[
        [UIAction actionWithTitle:@"导入模块"
                            image:[UIImage systemImageNamed:
                                       @"square.and.arrow.down"]
                       identifier:nil
                          handler:^(UIAction *action) {
            [weakSelf handleImportModule];
        }],
        [UIAction actionWithTitle:@"新建文件夹"
                            image:[UIImage systemImageNamed:@"folder.badge.plus"]
                       identifier:nil
                          handler:^(UIAction *action) {
            [weakSelf handleNewModuleFolder];
        }],
    ]];
    add = [[UIBarButtonItem alloc]
        initWithImage:[[UIImage systemImageNamed:@"plus"]
                          imageByApplyingSymbolConfiguration:barSymbol]
                style:UIBarButtonItemStylePlain
               target:nil action:nil];
    add.menu = addMenu;
    add.accessibilityLabel = @"添加模块";

    self.navigationItem.rightBarButtonItems = @[add, sign];
}

- (void)handleOpenSideStore {
    // 照原版 openSideStore：启动内置 SideStore（builtinSideStore），
    // 不是 sidestore:// 外跳；起不来再退 sidestore://，还不行中文提示。
    // 必须走桌面进应用同一套前置：此前只拼 URL 打开，桌面回首页锁定
    // （homeDesktopPinned）没解除，SideStore 客体在桌面窗口底下起来后
    // 轮询又把桌面顶回来，用户看到的不是 SS 页面；桌面窗口还是 key
    // window 时多任务客体父 VC 也会挂错。先解锁锁定、还 key 再启动。
    NSURL *frameworkURL = [NSBundle.mainBundle.bundleURL
        URLByAppendingPathComponent:@"Frameworks/SideStoreApp.framework"];
    BOOL builtinExists = [[NSFileManager defaultManager]
        fileExistsAtPath:frameworkURL.path];
    __weak typeof(self) weakSelf = self;
    void (^openExternalSideStore)(void) = ^{
        NSURL *url = [NSURL URLWithString:@"sidestore://"];
        [[UIApplication sharedApplication] openURL:url options:@{}
            completionHandler:^(BOOL opened) {
                if (!opened) {
                    [[LCNPDesktopManager sharedManager] reclaimKeyWindow];
                    LCNPShowAlert(weakSelf, @"打不开 SideStore",
                        @"当前 LC 没有 SideStore 入口，请回 LC 原生界面切换。");
                }
            }];
    };
    if (!builtinExists) {
        openExternalSideStore();
        return;
    }
    // 合成 SideStore 模型供客体匹配：已在前台/已最小化保活的原客体
    // 直接唤回，不重复 launch（同桌面点图标口径）。
    LCNPAppModel *sideStore = [[LCNPAppModel alloc] init];
    sideStore.folderName = @"builtinSideStore";
    sideStore.displayName = @"SideStore";
    sideStore.bundleId =
        [NSBundle bundleWithURL:frameworkURL].bundleIdentifier ?: @"";
    sideStore.versionString = @"";
    sideStore.appURL = frameworkURL;
    sideStore.dataUUID = @"";
    sideStore.folderMemberNames = @[];
    [[LCNPDesktopManager sharedManager] prepareForGuestLaunch:sideStore];
    if ([[LCNPGuestManager sharedManager]
            activateRunningGuestForApp:sideStore]) {
        [[LCNPGuestManager sharedManager]
            minimizeVisibleGuestsExceptApp:sideStore];
        return;
    }
    [[LCNPGuestManager sharedManager]
        minimizeVisibleGuestsExceptApp:sideStore];
    if ([[LCNPGuestManager sharedManager]
            restoreHiddenGuestForApp:sideStore iconFrame:CGRectZero]) {
        return;
    }
    // 内置 SideStore 容器由 LC 自己管，清掉可能残留的插件选中容器，
    // 免得启动 URL 带上旧 container-folder-name 被 LC 路由到别处。
    NSUserDefaults *pluginDefaults = [LCNPEnv pluginDefaults];
    [pluginDefaults removeObjectForKey:
        [LCNPDefaultsPrefix stringByAppendingString:
            @"selectedContainer.builtinSideStore"]];
    [pluginDefaults synchronize];
    [[LCNPDesktopManager sharedManager] resignKeyToNativeWindow];
    [LCNPEnv launchAppWithFolderName:@"builtinSideStore"
                          completion:^(BOOL success) {
        if (success) return;
        openExternalSideStore();
    }];
}

- (NSArray<NSURL *> *)moduleFilesToSign {
    // 照 LCUtils.signTweaks 收集：全局 Tweaks 目录顶层 .dylib 与
    // .framework 主二进制（含 .disabled 的，force 全签）。
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSFileManager *fileManager = [NSFileManager defaultManager];
    for (NSURL *directory in [self tweakDirectoryURLs]) {
        NSArray<NSURL *> *entries = [fileManager
            contentsOfDirectoryAtURL:directory
          includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                             options:0 error:NULL];
        for (NSURL *entry in entries) {
            NSString *name = entry.lastPathComponent;
            NSString *base = [name hasSuffix:@".disabled"]
                ? [name substringToIndex:name.length - @".disabled".length]
                : name;
            NSNumber *isDirectory = nil;
            [entry getResourceValue:&isDirectory
                             forKey:NSURLIsDirectoryKey error:NULL];
            NSURL *file = nil;
            if ([isDirectory boolValue] &&
                [base hasSuffix:@".framework"]) {
                NSBundle *bundle = [NSBundle bundleWithURL:entry];
                file = bundle.executableURL;
                if (file == nil) {
                    file = [entry URLByAppendingPathComponent:
                        [base stringByDeletingPathExtension]];
                }
            } else if (![isDirectory boolValue] &&
                       [base hasSuffix:@".dylib"]) {
                file = entry;
            }
            if (file != nil && ![seen containsObject:file.path] &&
                [fileManager fileExistsAtPath:file.path]) {
                [seen addObject:file.path];
                [files addObject:file];
            }
        }
    }
    return files;
}

- (void)handleSignAllModules {
    if (self.signingModules) return;
    // 照 LC 原版：certificatePassword() != nil 才有签名（空字符串也是
    // 已导入证书的合法密码，不能按长度拦）；证书数据也要在。
    id password = nil;
    id certificateData = nil;
    @try {
        Class sharedClass = NSClassFromString(@"LCSharedUtils");
        SEL passwordSelector = NSSelectorFromString(@"certificatePassword");
        if (sharedClass != Nil &&
            [sharedClass respondsToSelector:passwordSelector]) {
            password = ((id (*)(id, SEL))objc_msgSend)(
                (id)sharedClass, passwordSelector);
        }
        Class utilsClass = NSClassFromString(@"LCUtils");
        SEL dataSelector = NSSelectorFromString(@"certificateData");
        if (utilsClass != Nil &&
            [utilsClass respondsToSelector:dataSelector]) {
            certificateData = ((id (*)(id, SEL))objc_msgSend)(
                (id)utilsClass, dataSelector);
        }
    } @catch (NSException *exception) {
        password = nil;
        certificateData = nil;
    }
    if (password == nil || certificateData == nil) {
        LCNPShowAlert(self, @"还不能签名",
            @"还没导入签名证书。请回 LC 原生设置导入证书后再全部签名。");
        return;
    }
    NSArray<NSURL *> *files = [self moduleFilesToSign];
    if (files.count == 0) {
        LCNPShowAlert(self, @"没有可签名的模块",
            @"Tweaks 目录里没有 .dylib / .framework 模块。");
        return;
    }
    // signTweaks 是 Swift async 扩展方法、没有 ObjC 选择器（旧代码调
    // signTweaksWithTweakFolderUrl:... 永远找不到、签不了）；它内部最终
    // 调宿主 ObjC 入口 LCUtils signFilesWithURLs:completionHandler:，
    // 这里照 signTweaks(force:true) 语义收集文件后真调这个入口。
    Class utilsClass = NSClassFromString(@"LCUtils");
    SEL signSelector =
        NSSelectorFromString(@"signFilesWithURLs:completionHandler:");
    if (utilsClass == Nil || ![utilsClass respondsToSelector:signSelector]) {
        LCNPShowAlert(self, @"签名失败",
            @"当前 LC 没有签名入口，请回 LC 原生模块页点签名图标。");
        return;
    }
    // 照原版签名前 LCPatchAppBundleFixupARM64eSlice（符号在才调）。
    @try {
        typedef void (*LCNPFixupFn)(NSURL *);
        LCNPFixupFn fixup = (LCNPFixupFn)dlsym(
            RTLD_DEFAULT, "LCPatchAppBundleFixupARM64eSlice");
        if (fixup != NULL) {
            for (NSURL *file in files) fixup(file);
        }
    } @catch (NSException *exception) {
    }
    self.signingModules = YES;
    [self installModuleBarButtons];
    __weak typeof(self) weakSelf = self;
    void (^completion)(BOOL, NSError *) = ^(BOOL success, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return;
            strongSelf.signingModules = NO;
            [strongSelf installModuleBarButtons];
            [strongSelf reloadModules];
            if (success) {
                LCNPShowAlert(strongSelf, @"已全部签名",
                    [NSString stringWithFormat:
                        @"%lu 个模块已重新签名，下次打开 LC 或进应用时加载。",
                        (unsigned long)files.count]);
            } else {
                LCNPShowAlert(strongSelf, @"签名失败",
                    error.localizedDescription.length > 0
                        ? error.localizedDescription
                        : @"签名时出错，请回 LC 原生模块页点签名图标重试。");
            }
        });
    };
    @try {
        ((id (*)(id, SEL, NSArray *, id))objc_msgSend)(
            (id)utilsClass, signSelector, files, (id)completion);
    } @catch (NSException *exception) {
        self.signingModules = NO;
        [self installModuleBarButtons];
        LCNPShowAlert(self, @"签名失败",
            @"签名时出错，请回 LC 原生模块页点签名图标重试。");
    }
}

- (NSURL *)primaryTweakDirectoryURL {
    NSURL *directory = [self tweakDirectoryURLs].firstObject;
    if (directory != nil) {
        [[NSFileManager defaultManager] createDirectoryAtURL:directory
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:NULL];
    }
    return directory;
}

- (void)handleImportModule {
    if (self.presentedViewController != nil) return;
    if ([self primaryTweakDirectoryURL] == nil) {
        LCNPShowAlert(self, @"导入不了",
                      @"没找到 Tweaks 目录，请回 LC 原生模块页导入。");
        return;
    }
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    UTType *dylib = [UTType typeWithFilenameExtension:@"dylib"];
    if (dylib != nil) [types addObject:dylib];
    UTType *framework = [UTType typeWithFilenameExtension:@"framework"
                                              conformingToType:UTTypePackage];
    if (framework != nil) [types addObject:framework];
    if (types.count == 0) [types addObject:UTTypeData];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:types asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    picker.shouldShowFileExtensions = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *directory = [self primaryTweakDirectoryURL];
    if (directory == nil) {
        LCNPShowAlert(self, @"导入失败",
                      @"没找到 Tweaks 目录，请回 LC 原生模块页导入。");
        return;
    }
    NSFileManager *fileManager = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *imported = [NSMutableArray array];
    NSMutableArray<NSString *> *failed = [NSMutableArray array];
    for (NSURL *url in urls) {
        NSString *name = url.lastPathComponent;
        NSString *lower = name.lowercaseString;
        if (![lower hasSuffix:@".dylib"] &&
            ![lower hasSuffix:@".framework"]) {
            [failed addObject:name];
            continue;
        }
        NSURL *destination = [directory URLByAppendingPathComponent:name];
        if ([fileManager fileExistsAtPath:destination.path] ||
            [fileManager fileExistsAtPath:
                [destination.path stringByAppendingString:@".disabled"]]) {
            [failed addObject:[NSString stringWithFormat:@"%@（已存在）", name]];
            continue;
        }
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSError *error = nil;
        BOOL copied = [fileManager copyItemAtURL:url
                                           toURL:destination
                                           error:&error];
        if (scoped) [url stopAccessingSecurityScopedResource];
        if (copied) {
            [self patchImportedModuleAtURL:destination];
            [imported addObject:name];
        } else {
            [failed addObject:name];
        }
    }
    [self reloadModules];
    if (imported.count > 0 && failed.count == 0) {
        LCNPShowAlert(self, @"已导入",
            [NSString stringWithFormat:@"%@ 已放进 Tweaks 目录。点右上角签名图标全部签名后，下次打开 LC 或进应用时加载。",
                [imported componentsJoinedByString:@"、"]]);
    } else if (imported.count > 0) {
        LCNPShowAlert(self, @"部分导入",
            [NSString stringWithFormat:@"已导入：%@\n没导入：%@",
                [imported componentsJoinedByString:@"、"],
                [failed componentsJoinedByString:@"、"]]);
    } else {
        LCNPShowAlert(self, @"导入失败",
            failed.count > 0
                ? [NSString stringWithFormat:@"没导入：%@。同名模块先在 LC 原生模块页处理。",
                      [failed componentsJoinedByString:@"、"]]
                : @"没有选中可导入的 .dylib / .framework 模块。");
    }
}

- (void)handleNewModuleFolder {
    if (self.presentedViewController != nil) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"新建文件夹"
                         message:@"在 Tweaks 目录里新建文件夹。"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"文件夹名称";
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"创建"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text
            stringByTrimmingCharactersInSet:
                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0 || [name containsString:@"/"]) {
            LCNPShowAlert(weakSelf, @"创建不了", @"文件夹名称不对。");
            return;
        }
        NSURL *directory = [weakSelf primaryTweakDirectoryURL];
        NSURL *destination = [directory URLByAppendingPathComponent:name
                                                        isDirectory:YES];
        NSError *error = nil;
        BOOL created = directory != nil &&
            [[NSFileManager defaultManager] createDirectoryAtURL:destination
                                     withIntermediateDirectories:NO
                                                      attributes:nil
                                                           error:&error];
        if (!created) {
            LCNPShowAlert(weakSelf, @"创建失败",
                error.localizedDescription.length > 0
                    ? error.localizedDescription
                    : @"请回 LC 原生模块页创建。");
            return;
        }
        [weakSelf reloadModules];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)lcnp_refreshPage {
    [self reloadModules];
}

- (void)handlePullRefresh:(UIRefreshControl *)sender {
    [self reloadModules];
    [sender endRefreshing];
}

/// 全局 Tweaks 目录候选：私有 Documents/Tweaks 在前、应用组
/// LiveContainer/Tweaks 在后。LC 原生模块页（LCTweaksView）与
/// loadTweaksToSelf 只认 Documents/Tweaks（LCPath.tweakPath），
/// 导入/新建必须落这里，原生页才看得见、重启才加载；应用组目录
/// 只作共享应用的副本一并列出/签名/启停/删除，不能作导入落点
/// （此前导入落应用组：插件页看得见、原生页看不见、重启不加载）。
- (NSArray<NSURL *> *)tweakDirectoryURLs {
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    @try {
        NSURL *privateApps = [LCNPEnv privateApplicationsURL];
        if (privateApps != nil) {
            NSURL *tweaks = [[privateApps URLByDeletingLastPathComponent]
                URLByAppendingPathComponent:@"Tweaks" isDirectory:YES];
            [urls addObject:tweaks];
        }
        NSURL *sharedApps = [LCNPEnv sharedApplicationsURL];
        if (sharedApps != nil) {
            NSURL *tweaks = [[sharedApps URLByDeletingLastPathComponent]
                URLByAppendingPathComponent:@"Tweaks" isDirectory:YES];
            if (![urls containsObject:tweaks]) {
                [urls addObject:tweaks];
            }
        }
    } @catch (NSException *exception) {
        // 读不到目录给空状态。
    }
    return urls;
}

/// 照 LC 原生导入（LCTweaksView.startInstallTweak）：落盘后给模块
/// 补 @executable_path/../../Tweaks 的 rpath，依赖同目录模块时才
/// 找得到。宿主符号在才调，找不到不拦导入。
- (void)patchImportedModuleAtURL:(NSURL *)url {
    @try {
        NSURL *file = url;
        NSString *base = url.lastPathComponent;
        if ([base hasSuffix:@".disabled"]) {
            base = [base substringToIndex:base.length - @".disabled".length];
        }
        if ([base hasSuffix:@".framework"]) {
            NSBundle *bundle = [NSBundle bundleWithURL:url];
            file = bundle.executableURL ?:
                [url URLByAppendingPathComponent:
                    [base stringByDeletingPathExtension]];
        }
        if (file == nil) return;
        typedef void (^LCNPParseCallback)(const char *, void *, int, void *,
                                          uint64_t);
        typedef id (*LCNPParseFn)(const char *, BOOL, LCNPParseCallback);
        typedef void (*LCNPPatchFn)(const char *, void *);
        LCNPParseFn parse = (LCNPParseFn)dlsym(RTLD_DEFAULT, "LCParseMachO");
        LCNPPatchFn patch = (LCNPPatchFn)dlsym(RTLD_DEFAULT,
                                               "LCPatchAddRPath");
        if (parse == NULL || patch == NULL) return;
        parse(file.path.UTF8String, NO,
              ^(const char *path, void *header, int fd, void *filePtr,
                uint64_t size) {
                  patch(path, header);
              });
    } @catch (NSException *exception) {
    }
}

/// 旧版导入误落应用组 Tweaks 的顶层 .dylib/.framework（原生页
/// 看不见、重启不加载）：补一份到原生 Documents/Tweaks 并补 rpath，
/// 应用组副本保留（共享应用仍从那边加载，启停/删除双目录同步）。
/// 文件夹与 TweakLoader 不动，避免改变既有共享文件夹口径。
- (void)migrateSharedOnlyModulesToNativeDirectory {
    @try {
        NSArray<NSURL *> *directories = [self tweakDirectoryURLs];
        if (directories.count < 2) return;
        NSURL *nativeDirectory = directories.firstObject;
        NSURL *sharedDirectory = directories[1];
        NSFileManager *fileManager = [NSFileManager defaultManager];
        [fileManager createDirectoryAtURL:nativeDirectory
              withIntermediateDirectories:YES attributes:nil error:NULL];
        NSArray<NSURL *> *entries = [fileManager
            contentsOfDirectoryAtURL:sharedDirectory
          includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                             options:NSDirectoryEnumerationSkipsHiddenFiles
                               error:NULL];
        for (NSURL *entry in entries) {
            NSString *name = entry.lastPathComponent;
            NSString *base = [name hasSuffix:@".disabled"]
                ? [name substringToIndex:name.length - @".disabled".length]
                : name;
            if ([base isEqualToString:@"TweakLoader.dylib"] ||
                (![base hasSuffix:@".dylib"] &&
                 ![base hasSuffix:@".framework"])) {
                continue;
            }
            NSURL *destination =
                [nativeDirectory URLByAppendingPathComponent:name];
            NSString *alternateName = [name hasSuffix:@".disabled"]
                ? base : [name stringByAppendingString:@".disabled"];
            NSURL *alternate =
                [nativeDirectory URLByAppendingPathComponent:alternateName];
            if ([fileManager fileExistsAtPath:destination.path] ||
                [fileManager fileExistsAtPath:alternate.path]) {
                continue;
            }
            // 不补 rpath：副本已签名，改 Mach-O 会弄失效签名；
            // 原样复制保留签名，重启即可加载。需要 rpath 的模块
            // 重新从本页导入（导入时补 rpath 后再签名，照原生顺序）。
            [fileManager copyItemAtURL:entry toURL:destination error:NULL];
        }
    } @catch (NSException *exception) {
    }
}

- (void)reloadModules {
    NSMutableArray<NSDictionary *> *modules = [NSMutableArray array];
    @try {
        NSFileManager *fileManager = [NSFileManager defaultManager];
        // 同名模块可能在应用组与私有 Tweaks 各有一份、一开一关。
        // 不能先到先得去重（先扫到的停用副本会盖住另一份启用/已加载的，
        // 明明在运行开关却显示关）；按名聚合：任一副本启用、或已加载
        // 进当前进程，就显示开。路径/签名优先取启用那份。
        NSMutableDictionary<NSString *, NSMutableDictionary *> *byName =
            [NSMutableDictionary dictionary];
        for (NSURL *directory in [self tweakDirectoryURLs]) {
            NSArray<NSURL *> *entries = [fileManager
                contentsOfDirectoryAtURL:directory
              includingPropertiesForKeys:@[NSURLFileSizeKey, NSURLIsDirectoryKey]
                                 options:NSDirectoryEnumerationSkipsHiddenFiles
                                   error:NULL];
            for (NSURL *entry in entries) {
                NSString *name = entry.lastPathComponent;
                BOOL disabled = [name hasSuffix:@".disabled"];
                NSString *baseName = disabled
                    ? [name substringToIndex:name.length - @".disabled".length]
                    : name;
                NSNumber *isDirectory = nil;
                [entry getResourceValue:&isDirectory
                                 forKey:NSURLIsDirectoryKey error:NULL];
                BOOL isFolder = [isDirectory boolValue] &&
                    ![baseName hasSuffix:@".framework"];
                if (!isFolder &&
                    ![baseName hasSuffix:@".dylib"] &&
                    ![baseName hasSuffix:@".framework"]) {
                    continue;
                }
                NSNumber *size = nil;
                [entry getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
                NSMutableDictionary *existing = byName[baseName];
                if (existing == nil) {
                    NSMutableDictionary *module = [@{
                        @"name": baseName,
                        @"path": entry.path ?: @"",
                        @"size": size ?: @0,
                        @"enabled": @(!disabled),
                        @"isFolder": @(isFolder),
                        @"signed": @(LCNPModuleSigned(entry.path ?: @"",
                                                       isFolder)),
                    } mutableCopy];
                    byName[baseName] = module;
                    [modules addObject:module];
                } else {
                    BOOL wasEnabled = [existing[@"enabled"] boolValue];
                    existing[@"enabled"] = @(wasEnabled || !disabled);
                    // 启用副本优先作代表（路径/大小/签名/文件夹判定跟它走）。
                    if (!disabled && !wasEnabled) {
                        existing[@"path"] = entry.path ?: @"";
                        existing[@"size"] = size ?: @0;
                        existing[@"isFolder"] = @(isFolder);
                        existing[@"signed"] =
                            @(LCNPModuleSigned(entry.path ?: @"", isFolder));
                    }
                }
            }
        }
        // 已加载运行的显示开（文件可能已被改名停用，下次打开才真停）。
        for (NSMutableDictionary *module in modules) {
            if (![module[@"enabled"] boolValue] &&
                LCNPModuleIsLoaded(module[@"name"])) {
                module[@"enabled"] = @YES;
            }
        }
        [modules sortUsingComparator:^NSComparisonResult(NSDictionary *left,
                                                         NSDictionary *right) {
            return [left[@"name"] localizedStandardCompare:right[@"name"]];
        }];
    } @catch (NSException *exception) {
        // 读不到给空状态。
    }
    self.modules = modules;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (self.modules.count == 0) {
        return @"没读到 Tweaks 目录里的模块。点右上角 + 导入模块，或回 LC 原生模块页导入。";
    }
    return @"这是全局文件夹，这里的全部模块会被加载到所有 App 中。要为 App 单独加载模块，请新建文件夹。";
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.modules.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    // 照 LC 原生模块行：行首绿色「已签名」徽标（未签名灰色「未签名」），
    // 蓝色类型图标，名称可换行，右侧开关；文件夹带 > 和开关，
    // TweakLoader 无开关。停用的整行变淡。
    static NSString *const reuseID = @"LCNPModuleCell";
    UITableViewCell *cell =
        [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (cell == nil) {
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleDefault
          reuseIdentifier:reuseID];
        UIView *content = cell.contentView;
        UIImageView *badgeIcon = [[UIImageView alloc] init];
        badgeIcon.tag = 1;
        badgeIcon.contentMode = UIViewContentModeScaleAspectFit;
        badgeIcon.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *badgeLabel = [[UILabel alloc] init];
        badgeLabel.tag = 2;
        badgeLabel.font = [UIFont systemFontOfSize:13.0];
        badgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
        UIImageView *typeIcon = [[UIImageView alloc] init];
        typeIcon.tag = 3;
        typeIcon.contentMode = UIViewContentModeScaleAspectFit;
        typeIcon.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *nameLabel = [[UILabel alloc] init];
        nameLabel.tag = 4;
        nameLabel.font = [UIFont systemFontOfSize:17.0];
        nameLabel.numberOfLines = 0;
        nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        UIImageView *chevron = [[UIImageView alloc] init];
        chevron.tag = 5;
        chevron.image = [UIImage systemImageNamed:@"chevron.forward"];
        chevron.tintColor = [UIColor tertiaryLabelColor];
        chevron.contentMode = UIViewContentModeScaleAspectFit;
        chevron.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:badgeIcon];
        [content addSubview:badgeLabel];
        [content addSubview:typeIcon];
        [content addSubview:nameLabel];
        [content addSubview:chevron];
        [NSLayoutConstraint activateConstraints:@[
            [badgeIcon.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:16.0],
            [badgeIcon.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
            [badgeIcon.widthAnchor constraintEqualToConstant:22.0],
            [badgeIcon.heightAnchor constraintEqualToConstant:22.0],
            [badgeLabel.leadingAnchor constraintEqualToAnchor:badgeIcon.trailingAnchor constant:4.0],
            [badgeLabel.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
            [badgeLabel.widthAnchor constraintEqualToConstant:44.0],
            [typeIcon.leadingAnchor constraintEqualToAnchor:badgeLabel.trailingAnchor constant:10.0],
            [typeIcon.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
            [typeIcon.widthAnchor constraintEqualToConstant:26.0],
            [typeIcon.heightAnchor constraintEqualToConstant:26.0],
            [nameLabel.leadingAnchor constraintEqualToAnchor:typeIcon.trailingAnchor constant:10.0],
            [nameLabel.topAnchor constraintGreaterThanOrEqualToAnchor:content.topAnchor constant:10.0],
            [nameLabel.bottomAnchor constraintLessThanOrEqualToAnchor:content.bottomAnchor constant:-10.0],
            [nameLabel.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
            [chevron.leadingAnchor constraintEqualToAnchor:nameLabel.trailingAnchor constant:6.0],
            [chevron.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-8.0],
            [chevron.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
            [chevron.widthAnchor constraintEqualToConstant:12.0],
            [chevron.heightAnchor constraintEqualToConstant:18.0],
        ]];
    }
    NSDictionary *module = self.modules[indexPath.row];
    BOOL enabled = [module[@"enabled"] boolValue];
    BOOL isFolder = [module[@"isFolder"] boolValue];
    BOOL signedModule = [module[@"signed"] boolValue];
    BOOL isLoader = [module[@"name"] isEqualToString:@"TweakLoader.dylib"];
    cell.textLabel.text = nil;
    cell.detailTextLabel.text = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    UIImageView *badgeIcon = [cell.contentView viewWithTag:1];
    UILabel *badgeLabel = [cell.contentView viewWithTag:2];
    UIImageView *typeIcon = [cell.contentView viewWithTag:3];
    UILabel *nameLabel = [cell.contentView viewWithTag:4];
    UIImageView *chevron = [cell.contentView viewWithTag:5];
    badgeIcon.image = [UIImage systemImageNamed:
        signedModule ? @"checkmark.seal.fill" : @"xmark.seal.fill"];
    badgeIcon.tintColor = signedModule ? [UIColor systemGreenColor]
                                       : [UIColor systemGrayColor];
    badgeLabel.text = signedModule ? @"已签名" : @"未签名";
    badgeLabel.textColor = signedModule ? [UIColor systemGreenColor]
                                        : [UIColor systemGrayColor];
    typeIcon.image = [UIImage systemImageNamed:
        isFolder ? @"folder.fill" : @"building.columns.fill"];
    typeIcon.tintColor = [UIColor systemBlueColor];
    nameLabel.text = module[@"name"];
    nameLabel.textColor = [UIColor labelColor];
    chevron.hidden = !isFolder;
    cell.contentView.alpha = enabled ? 1.0 : 0.4;
    cell.selectionStyle = isFolder ? UITableViewCellSelectionStyleDefault
                                   : UITableViewCellSelectionStyleNone;
    if (isLoader) {
        cell.accessoryView = nil;
    } else {
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        toggle.tag = indexPath.row;
        toggle.on = enabled;
        [toggle addTarget:self
                   action:@selector(handleModuleSwitch:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < (NSInteger)self.modules.count &&
        [self.modules[indexPath.row][@"isFolder"] boolValue]) {
        // 点文件夹只看里面有什么，绝不跳回 LC 原生模块页；
        // 关闭/启用用行右开关（开关点按不触发行选中跳转）。
        NSDictionary *folder = self.modules[indexPath.row];
        NSArray<NSString *> *contents = [[NSFileManager defaultManager]
            contentsOfDirectoryAtPath:folder[@"path"] error:NULL] ?: @[];
        NSString *message = contents.count > 0
            ? [contents componentsJoinedByString:@"\n"]
            : @"文件夹是空的。";
        LCNPShowAlert(self, folder[@"name"] ?: @"文件夹", message);
    }
}

// 左滑删除照 LC 原版 List.onDelete：红色「删除」，点下直接删
// （无二次确认；长按菜单删除同样直接删），文件夹整目录删。
// TweakLoader.dylib 原版 onDelete 其实也能删，但它是 LC 加载器、
// 删了全部插件失效，这里按要求不可删（不给左滑）。
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:
        (NSIndexPath *)indexPath {
    if (indexPath.row >= (NSInteger)self.modules.count) return nil;
    NSDictionary *module = self.modules[indexPath.row];
    if ([module[@"name"] isEqualToString:@"TweakLoader.dylib"]) return nil;
    __weak typeof(self) weakSelf = self;
    UIContextualAction *delete = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleDestructive
                            title:@"删除"
                          handler:^(UIContextualAction *action,
                                    UIView *sourceView,
                                    void (^completion)(BOOL)) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) { completion(NO); return; }
        // 删自己先说清（同停用自己口径），其余照原版直接删。
        if ([module[@"name"] hasPrefix:@"LC-iOSNative"]) {
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"删除 LC-iOSNative？"
                                 message:@"删掉后下次打开 LC 桌面、源、模块、设置都不会加载。"
                          preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction
                actionWithTitle:@"删除"
                          style:UIAlertActionStyleDestructive
                        handler:^(UIAlertAction *a) {
                completion([strongSelf deleteModule:module]);
            }]];
            [alert addAction:[UIAlertAction
                actionWithTitle:@"取消"
                          style:UIAlertActionStyleCancel
                        handler:^(UIAlertAction *a) { completion(NO); }]];
            [strongSelf presentViewController:alert
                                     animated:YES completion:nil];
            return;
        }
        completion([strongSelf deleteModule:module]);
    }];
    delete.image = [UIImage systemImageNamed:@"trash"];
    delete.backgroundColor = [UIColor systemRedColor];
    UISwipeActionsConfiguration *config =
        [UISwipeActionsConfiguration configurationWithActions:@[delete]];
    config.performsFirstActionWithFullSwipe = YES;
    return config;
}

- (BOOL)deleteModule:(NSDictionary *)module {
    @try {
        NSString *path = module[@"path"];
        if (path.length == 0 ||
            [module[@"name"] isEqualToString:@"TweakLoader.dylib"]) {
            return NO;
        }
        // 双目录同名副本一起删（启用/停用两种后缀），只删一份另一份
        // 还在、刷新又冒出来。
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSString *baseName = module[@"name"] ?: path.lastPathComponent;
        NSMutableArray<NSString *> *targets = [NSMutableArray array];
        for (NSURL *directory in [self tweakDirectoryURLs]) {
            for (NSString *candidate in @[baseName,
                    [baseName stringByAppendingString:@".disabled"]]) {
                NSString *candidatePath =
                    [directory.path stringByAppendingPathComponent:candidate];
                if ([fileManager fileExistsAtPath:candidatePath] &&
                    ![targets containsObject:candidatePath]) {
                    [targets addObject:candidatePath];
                }
            }
        }
        if (targets.count == 0 && path.length > 0) [targets addObject:path];
        NSError *error = nil;
        BOOL removed = targets.count > 0;
        for (NSString *target in targets) {
            NSError *removeError = nil;
            if (![fileManager removeItemAtPath:target error:&removeError]) {
                removed = NO;
                error = removeError;
            }
        }
        if (!removed) {
            LCNPShowAlert(self, @"删除失败",
                error.localizedDescription.length > 0
                    ? error.localizedDescription
                    : @"删不掉，请回 LC 原生模块页左滑删除。");
            return NO;
        }
        [self reloadModules];
        return YES;
    } @catch (NSException *exception) {
        LCNPShowAlert(self, @"删除失败",
                      @"删不掉，请回 LC 原生模块页左滑删除。");
        return NO;
    }
}

- (void)handleModuleSwitch:(UISwitch *)sender {
    @try {
        if (sender.tag < 0 || sender.tag >= (NSInteger)self.modules.count) {
            return;
        }
        NSDictionary *module = self.modules[sender.tag];
        NSString *path = module[@"path"];
        BOOL wantEnabled = sender.isOn;
        NSString *newPath = wantEnabled
            ? [path stringByDeletingPathExtension] // 去掉 .disabled
            : [path stringByAppendingString:@".disabled"];
        if (!wantEnabled && [module[@"name"] hasPrefix:@"LC-iOSNative"]) {
            // 停用自己：下次打开 LC 桌面就没了，先说清再改名。
            sender.on = YES;
            if (self.presentedViewController != nil) {
                return;
            }
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:@"停用 LC-iOSNative？"
                                 message:@"下次打开 LC 时桌面、源、模块、设置都不会加载。要恢复需在 LC 原生 Tweaks 页重新启用。"
                          preferredStyle:UIAlertControllerStyleAlert];
            __weak typeof(self) weakSelf = self;
            [alert addAction:[UIAlertAction actionWithTitle:@"停用"
                                                      style:UIAlertActionStyleDestructive
                                                    handler:^(UIAlertAction *action) {
                [weakSelf renameModuleAtPath:path toPath:newPath switch:sender];
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                                      style:UIAlertActionStyleCancel
                                                    handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
            return;
        }
        [self renameModuleAtPath:path toPath:newPath switch:sender];
    } @catch (NSException *exception) {
        sender.on = !sender.isOn;
        LCNPShowAlert(self, @"改不了", @"启用/停用时出错，请重试。");
    }
}

- (void)renameModuleAtPath:(NSString *)path
                    toPath:(NSString *)newPath
                    switch:(UISwitch *)sender {
    @try {
        // 同名模块可能在应用组与私有 Tweaks 各有一份（列表去重只露一行），
        // 只改一份另一份还开着，刷新又变回启用=关闭没生效。
        // 这里把两个目录里的同名副本（启用/停用两种后缀）一起改到目标状态，
        // 目标已存在先删目标再改名，最后核实真改成了才刷新。
        BOOL wantEnabled = ![newPath hasSuffix:@".disabled"];
        NSString *fileName = path.lastPathComponent;
        NSString *baseName = [fileName hasSuffix:@".disabled"]
            ? [fileName substringToIndex:fileName.length - @".disabled".length]
            : fileName;
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSMutableArray<NSString *> *sources = [NSMutableArray array];
        for (NSURL *directory in [self tweakDirectoryURLs]) {
            for (NSString *candidate in @[baseName,
                                          [baseName stringByAppendingString:@".disabled"]]) {
                NSString *candidatePath =
                    [directory.path stringByAppendingPathComponent:candidate];
                if ([fileManager fileExistsAtPath:candidatePath] &&
                    ![sources containsObject:candidatePath]) {
                    [sources addObject:candidatePath];
                }
            }
        }
        if (sources.count == 0 && path.length > 0) [sources addObject:path];
        NSString *targetName = wantEnabled
            ? baseName : [baseName stringByAppendingString:@".disabled"];
        BOOL anyMoved = NO;
        NSError *lastError = nil;
        for (NSString *source in sources) {
            NSString *target = [[source stringByDeletingLastPathComponent]
                stringByAppendingPathComponent:targetName];
            if ([source isEqualToString:target]) { anyMoved = YES; continue; }
            if ([fileManager fileExistsAtPath:target]) {
                [fileManager removeItemAtPath:target error:NULL];
            }
            NSError *error = nil;
            if ([fileManager moveItemAtPath:source toPath:target error:&error]) {
                anyMoved = YES;
            } else {
                lastError = error;
            }
        }
        // 核实：目标状态文件存在、相反状态不再残留，才算真生效。
        BOOL verified = anyMoved;
        for (NSURL *directory in [self tweakDirectoryURLs]) {
            NSString *wrongName = wantEnabled
                ? [baseName stringByAppendingString:@".disabled"] : baseName;
            NSString *wrongPath =
                [directory.path stringByAppendingPathComponent:wrongName];
            if ([fileManager fileExistsAtPath:wrongPath]) verified = NO;
        }
        if (!verified) {
            sender.on = !sender.isOn;
            LCNPShowAlert(self, @"改不了",
                          lastError.localizedDescription.length > 0
                              ? lastError.localizedDescription
                              : @"启用/停用没改成，请重试。");
            [self reloadModules];
            return;
        }
        [self reloadModules];
    } @catch (NSException *exception) {
        sender.on = !sender.isOn;
        LCNPShowAlert(self, @"改不了", @"启用/停用时出错，请重试。");
        [self reloadModules];
    }
}

@end

#pragma mark - 应用设置（对照 LC 原生 LCAppSettingsView 全项）

// 原生项与 LCAppInfo.plist 键一一对应（查 research/lc-src LCAppSettingsView /
// LCAppModel / LCAppInfo）：数据（包文件名/备注/模块文件夹/共享私有转换）、
// 容器（列表/新建/外部/未使用 + 容器详情）、辅助进程/JIT/JIT脚本/32位模拟器、
// 锁定/隐藏、多任务三态、语言、修复四项、旋转锁定、隐藏LC/不注入/不加载
// TweakLoader、兼容模式、强制SDK、旧修复文件导入、强制重新签名、统计。
// 能写 plist/文件的直接接；共享私有转换涉及整包原子搬移，插件里不冒险，
// 如实标明回 LC 原生界面操作。

static NSURL *LCNPAppDataRootURL(LCNPAppModel *app) {
    @try {
        NSURL *apps = app.isFromPrivateDirectory
            ? [LCNPEnv privateApplicationsURL]
            : [LCNPEnv sharedApplicationsURL];
        if (apps == nil) return nil;
        return [[apps URLByDeletingLastPathComponent]
            URLByAppendingPathComponent:@"Data/Application" isDirectory:YES];
    } @catch (NSException *exception) {
        return nil;
    }
}

static NSURL *LCNPContainerURL(LCNPAppModel *app, NSDictionary *container) {
    @try {
        NSData *bookmark = container[@"bookmarkData"];
        if ([bookmark isKindOfClass:[NSData class]] && bookmark.length > 0) {
            BOOL stale = NO;
            NSURL *resolved = [NSURL URLByResolvingBookmarkData:bookmark
                options:0 relativeToURL:nil bookmarkDataIsStale:&stale error:NULL];
            if (resolved != nil) return resolved;
        }
        NSURL *root = LCNPAppDataRootURL(app);
        NSString *folder = LCNPStringFromObject(container[@"folderName"]);
        if (root == nil || folder.length == 0) return nil;
        return [root URLByAppendingPathComponent:folder isDirectory:YES];
    } @catch (NSException *exception) {
        return nil;
    }
}

static NSMutableDictionary *LCNPReadPlistDict(NSURL *url) {
    @try {
        if (url == nil) return nil;
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfURL:url];
        return [dict isKindOfClass:[NSDictionary class]]
            ? [dict mutableCopy] : nil;
    } @catch (NSException *exception) {
        return nil;
    }
}

static BOOL LCNPWritePlistDict(NSDictionary *dict, NSURL *url) {
    @try {
        if (dict == nil || url == nil) return NO;
        [[NSFileManager defaultManager]
            createDirectoryAtURL:[url URLByDeletingLastPathComponent]
            withIntermediateDirectories:YES attributes:nil error:NULL];
        NSError *error = nil;
        NSData *data = [NSPropertyListSerialization
            dataWithPropertyList:dict
                          format:NSPropertyListBinaryFormat_v1_0
                         options:0 error:&error];
        return data.length > 0 && error == nil &&
            [data writeToURL:url atomically:YES];
    } @catch (NSException *exception) {
        return NO;
    }
}

/// 容器是否正被某个 LC 使用（宿主 LCSharedUtils，防御调用）。
static NSString *LCNPContainerInUseScheme(NSString *folderName) {
    @try {
        Class cls = NSClassFromString(@"LCSharedUtils");
        SEL sel = NSSelectorFromString(@"getContainerUsingLCSchemeWithFolderName:");
        if (cls == Nil || ![cls respondsToSelector:sel]) return nil;
        id result = ((id (*)(id, SEL, id))objc_msgSend)(cls, sel, folderName);
        return LCNPStringFromObject(result);
    } @catch (NSException *exception) {
        return nil;
    }
}

static NSInteger LCNPFreeKeychainGroupId(LCNPAppModel *app) {
    NSMutableSet<NSNumber *> *used = [NSMutableSet set];
    for (NSDictionary *container in [LCNPEnv containersForApp:app]) {
        NSURL *url = LCNPContainerURL(app, container);
        NSDictionary *info = LCNPReadPlistDict(
            [url URLByAppendingPathComponent:@"LCContainerInfo.plist"]);
        NSNumber *group = info[@"keychainGroupId"];
        if ([group isKindOfClass:[NSNumber class]]) [used addObject:group];
    }
    for (NSInteger i = 0; i < 128; i++) {
        if (![used containsObject:@(i)]) return i;
    }
    return -1;
}

static BOOL LCNPWriteContainerInfo(LCNPAppModel *app, NSDictionary *container,
                                   NSDictionary *changes) {
    NSURL *url = LCNPContainerURL(app, container);
    if (url == nil) return NO;
    NSURL *plistURL = [url URLByAppendingPathComponent:@"LCContainerInfo.plist"];
    NSMutableDictionary *info = LCNPReadPlistDict(plistURL);
    if (info == nil) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:plistURL.path]) {
            return NO;
        }
        info = [NSMutableDictionary dictionary];
        info[@"appIdentifier"] = app.bundleId ?: @"";
        info[@"name"] = container[@"name"] ?: container[@"folderName"] ?: @"";
        NSInteger group = LCNPFreeKeychainGroupId(app);
        info[@"keychainGroupId"] = @(group >= 0 ? group : 0);
    }
    for (NSString *key in changes) {
        id value = changes[key];
        if (value == [NSNull null]) {
            [info removeObjectForKey:key];
        } else {
            info[key] = value;
        }
    }
    return LCNPWritePlistDict(info, plistURL);
}

/// 更新 LCContainers 数组（保留 bookmarkData 等原键）。
static BOOL LCNPSetContainers(LCNPAppModel *app,
                              NSArray<NSDictionary *> *containers) {
    return [LCNPEnv setAppInfoValue:containers forKey:@"LCContainers" app:app];
}

static NSArray<NSDictionary *> *LCNPRawContainers(LCNPAppModel *app) {
    id raw = [LCNPEnv appInfoDictionaryForApp:app][@"LCContainers"];
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    if ([raw isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)raw) {
            if ([item isKindOfClass:[NSDictionary class]] &&
                LCNPStringFromObject(item[@"folderName"]).length > 0) {
                [result addObject:item];
            }
        }
    }
    if (result.count == 0 && app.dataUUID.length > 0) {
        [result addObject:@{@"folderName": app.dataUUID, @"name": app.dataUUID}];
    }
    return result;
}

#pragma mark 容器设置（Settings.bundle）

@interface LCNPAppPreferenceViewController : UITableViewController
- (instancetype)initWithPlistURL:(NSURL *)plistURL
                        bundleId:(NSString *)bundleId
                    containerURL:(NSURL *)containerURL
                  settingsBundle:(NSBundle *)settingsBundle;
@end

@implementation LCNPAppPreferenceViewController {
    NSURL *_plistURL;
    NSString *_bundleId;
    NSURL *_containerURL;
    NSBundle *_settingsBundle;
    NSArray<NSDictionary *> *_sections;
    NSMutableDictionary *_values;
    NSURL *_valuesURL;
    NSString *_stringsTable;
}

- (instancetype)initWithPlistURL:(NSURL *)plistURL
                        bundleId:(NSString *)bundleId
                    containerURL:(NSURL *)containerURL
                  settingsBundle:(NSBundle *)settingsBundle {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _plistURL = plistURL;
        _bundleId = bundleId ?: @"";
        _containerURL = containerURL;
        _settingsBundle = settingsBundle;
    }
    return self;
}

- (NSString *)localize:(NSString *)key {
    if (key.length == 0 || _stringsTable.length == 0) return key ?: @"";
    NSString *value = [_settingsBundle localizedStringForKey:key
                                                         value:nil
                                                         table:_stringsTable];
    return value.length > 0 ? value : key;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"容器设置";
    NSDictionary *dict = LCNPReadPlistDict(_plistURL);
    _stringsTable = LCNPStringFromObject(dict[@"StringsTable"]);
    NSString *suite = LCNPStringFromObject(
        dict[@"ApplicationGroupContainerIdentifier"]) ?: _bundleId;
    _valuesURL = [[_containerURL URLByAppendingPathComponent:
        @"Library/Preferences" isDirectory:YES]
        URLByAppendingPathComponent:
            [suite stringByAppendingPathExtension:@"plist"]];
    _values = LCNPReadPlistDict(_valuesURL) ?: [NSMutableDictionary dictionary];
    NSMutableArray<NSDictionary *> *sections = [NSMutableArray array];
    NSMutableDictionary *current = nil;
    for (id item in dict[@"PreferenceSpecifiers"]) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSString *type = LCNPStringFromObject(item[@"Type"]);
        if ([type isEqualToString:@"PSGroupSpecifier"]) {
            current = [@{@"header": [self localize:item[@"Title"]],
                          @"footer": [self localize:item[@"FooterText"]],
                          @"rows": [NSMutableArray array]} mutableCopy];
            [sections addObject:current];
            continue;
        }
        if (current == nil) {
            current = [@{@"header": @"", @"footer": @"",
                          @"rows": [NSMutableArray array]} mutableCopy];
            [sections addObject:current];
        }
        [current[@"rows"] addObject:item];
    }
    _sections = sections;
    if (_sections.count == 0) {
        LCNPShowAlert(self, @"读不了", @"这个应用的容器设置读不出来。");
    }
}

- (void)saveValues {
    LCNPWritePlistDict(_values, _valuesURL);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)_sections.count;
}
- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[_sections[section][@"rows"] count];
}
- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    NSString *header = _sections[section][@"header"];
    return header.length > 0 ? header : nil;
}
- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    NSString *footer = _sections[section][@"footer"];
    return footer.length > 0 ? footer : nil;
}

- (NSDictionary *)specAt:(NSIndexPath *)indexPath {
    return _sections[indexPath.section][@"rows"][indexPath.row];
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView
        dequeueReusableCellWithIdentifier:@"LCNPPrefCell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleValue1
          reuseIdentifier:@"LCNPPrefCell"];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSDictionary *spec = [self specAt:indexPath];
    NSString *type = LCNPStringFromObject(spec[@"Type"]);
    NSString *key = LCNPStringFromObject(spec[@"Key"]);
    cell.textLabel.text = [self localize:spec[@"Title"]];
    id value = key.length > 0 ? _values[key] : nil;
    if (value == nil) value = spec[@"DefaultValue"];
    if ([type isEqualToString:@"PSToggleSwitchSpecifier"]) {
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        id trueValue = spec[@"TrueValue"];
        toggle.on = trueValue != nil ? [value isEqual:trueValue]
                                     : [value boolValue];
        toggle.tag = indexPath.section * 1000 + indexPath.row;
        [toggle addTarget:self action:@selector(handlePrefToggle:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.detailTextLabel.text = nil;
    } else if ([type isEqualToString:@"PSSliderSpecifier"]) {
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 150, 30)];
        slider.minimumValue = [spec[@"MinimumValue"] floatValue];
        slider.maximumValue = [spec[@"MaximumValue"] floatValue];
        slider.value = [value floatValue];
        slider.tag = indexPath.section * 1000 + indexPath.row;
        [slider addTarget:self action:@selector(handlePrefSlider:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
        cell.detailTextLabel.text = nil;
    } else {
        NSString *detail = nil;
        NSArray *values = spec[@"Values"];
        NSArray *titles = spec[@"Titles"];
        if ([values isKindOfClass:[NSArray class]] &&
            [titles isKindOfClass:[NSArray class]]) {
            NSUInteger idx = [values indexOfObject:value ?: [NSNull null]];
            if (idx != NSNotFound && idx < titles.count) {
                detail = [self localize:LCNPStringFromObject(titles[idx])];
            }
        }
        cell.detailTextLabel.text = detail ?: [value description] ?: @"";
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        if ([type isEqualToString:@"PSChildPaneSpecifier"]) {
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
    }
    return cell;
}

- (void)handlePrefToggle:(UISwitch *)sender {
    NSDictionary *spec = _sections[sender.tag / 1000][@"rows"][sender.tag % 1000];
    NSString *key = LCNPStringFromObject(spec[@"Key"]);
    if (key.length == 0) return;
    id trueValue = spec[@"TrueValue"];
    id falseValue = spec[@"FalseValue"];
    _values[key] = sender.isOn ? (trueValue ?: @YES) : (falseValue ?: @NO);
    [self saveValues];
}

- (void)handlePrefSlider:(UISlider *)sender {
    NSDictionary *spec = _sections[sender.tag / 1000][@"rows"][sender.tag % 1000];
    NSString *key = LCNPStringFromObject(spec[@"Key"]);
    if (key.length == 0) return;
    _values[key] = @(sender.value);
    [self saveValues];
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *spec = [self specAt:indexPath];
    NSString *type = LCNPStringFromObject(spec[@"Type"]);
    NSString *key = LCNPStringFromObject(spec[@"Key"]);
    if ([type isEqualToString:@"PSChildPaneSpecifier"]) {
        NSString *file = LCNPStringFromObject(spec[@"File"]);
        NSURL *url = [[_plistURL URLByDeletingLastPathComponent]
            URLByAppendingPathComponent:
                [file stringByAppendingPathExtension:@"plist"]];
        LCNPAppPreferenceViewController *child =
            [[LCNPAppPreferenceViewController alloc]
                initWithPlistURL:url bundleId:_bundleId
                    containerURL:_containerURL settingsBundle:_settingsBundle];
        child.title = [self localize:spec[@"Title"]];
        [self.navigationController pushViewController:child animated:YES];
        return;
    }
    if ([type isEqualToString:@"PSTextFieldSpecifier"] && key.length > 0) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:[self localize:spec[@"Title"]]
                             message:nil
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.text = [self->_values[key] description] ?:
                [spec[@"DefaultValue"] description] ?: @"";
        }];
        __weak typeof(self) weakSelf = self;
        [alert addAction:[UIAlertAction actionWithTitle:@"取消"
            style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf == nil) return;
                strongSelf->_values[key] =
                    alert.textFields.firstObject.text ?: @"";
                [strongSelf saveValues];
                [strongSelf.tableView reloadData];
            }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    NSArray *values = spec[@"Values"];
    NSArray *titles = spec[@"Titles"];
    if (([type isEqualToString:@"PSMultiValueSpecifier"] ||
         [type isEqualToString:@"PSRadioGroupSpecifier"]) &&
        key.length > 0 && [values isKindOfClass:[NSArray class]] &&
        [titles isKindOfClass:[NSArray class]]) {
        UIAlertController *sheet = [UIAlertController
            alertControllerWithTitle:[self localize:spec[@"Title"]]
                             message:nil
                      preferredStyle:UIAlertControllerStyleActionSheet];
        __weak typeof(self) weakSelf = self;
        for (NSUInteger i = 0; i < MIN(values.count, titles.count); i++) {
            id optionValue = values[i];
            NSString *optionTitle =
                [self localize:LCNPStringFromObject(titles[i])];
            BOOL selected = [_values[key] ?: spec[@"DefaultValue"]
                isEqual:optionValue];
            [sheet addAction:[UIAlertAction
                actionWithTitle:selected
                    ? [@"✓ " stringByAppendingString:optionTitle] : optionTitle
                style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *action) {
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (strongSelf == nil) return;
                    strongSelf->_values[key] = optionValue;
                    [strongSelf saveValues];
                    [strongSelf.tableView reloadData];
                }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
            style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView =
            [tableView cellForRowAtIndexPath:indexPath];
        [self presentViewController:sheet animated:YES completion:nil];
    }
}

@end

#pragma mark 通用单选列表（语言/未使用容器）

@interface LCNPPickerListViewController : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *options; // title/detail/value
@property (nonatomic, copy) NSString *selectedValue;
@property (nonatomic, copy) void (^onPick)(NSString *value);
@end

@implementation LCNPPickerListViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
}
- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return MAX(1, (NSInteger)self.options.count);
}
- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView
        dequeueReusableCellWithIdentifier:@"LCNPPickerCell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleSubtitle
          reuseIdentifier:@"LCNPPickerCell"];
    }
    if (self.options.count == 0) {
        cell.textLabel.text = @"没有可选的";
        cell.detailTextLabel.text = nil;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *option = self.options[indexPath.row];
    cell.textLabel.text = option[@"title"];
    cell.detailTextLabel.text = option[@"detail"];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType =
        [option[@"value"] isEqualToString:self.selectedValue ?: @""]
            ? UITableViewCellAccessoryCheckmark
            : UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}
- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.options.count) return;
    if (self.onPick != nil) self.onPick(self.options[indexPath.row][@"value"]);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark 容器详情（对照 LCContainerView）

@interface LCNPContainerViewController : UITableViewController
- (instancetype)initWithApp:(LCNPAppModel *)app
                  container:(NSDictionary *)container
                  onChanged:(void (^)(void))onChanged;
@end

@implementation LCNPContainerViewController {
    LCNPAppModel *_app;
    NSMutableDictionary *_container;
    void (^_onChanged)(void);
    NSArray<NSDictionary *> *_sections;
}

- (instancetype)initWithApp:(LCNPAppModel *)app
                  container:(NSDictionary *)container
                  onChanged:(void (^)(void))onChanged {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _app = app;
        _container = [container mutableCopy];
        _onChanged = [onChanged copy];
    }
    return self;
}

- (NSString *)folderName {
    return LCNPStringFromObject(_container[@"folderName"]) ?: @"";
}
- (BOOL)isDefault {
    return [[LCNPEnv appInfoDictionaryForApp:_app][@"LCDataUUID"]
        isEqualToString:[self folderName]];
}
- (NSDictionary *)containerInfo {
    NSURL *url = LCNPContainerURL(_app, _container);
    return LCNPReadPlistDict(
        [url URLByAppendingPathComponent:@"LCContainerInfo.plist"]) ?: @{};
}
- (BOOL)inUse {
    return LCNPContainerInUseScheme([self folderName]).length > 0;
}

- (void)rebuild {
    NSDictionary *info = [self containerInfo];
    BOOL external = _container[@"bookmarkData"] != nil;
    NSURL *url = LCNPContainerURL(_app, _container);
    BOOL unavailable = external && url == nil;
    NSMutableArray<NSDictionary *> *rows0 = [NSMutableArray array];
    [rows0 addObject:@{@"kind": @"rename", @"title": @"容器名称",
                       @"detail": _container[@"name"] ?: [self folderName]}];
    [rows0 addObject:@{@"kind": @"info", @"title": @"容器文件夹名",
                       @"detail": [self folderName]}];
    [rows0 addObject:@{@"kind": @"toggle", @"key": @"isolateAppGroup",
                       @"title": @"独立AppGroup",
                       @"on": @([info[@"isolateAppGroup"] boolValue])}];
    NSURL *settingsBundleURL = [_app.appURL
        URLByAppendingPathComponent:@"Settings.bundle" isDirectory:YES];
    if ([[NSFileManager defaultManager]
            fileExistsAtPath:settingsBundleURL.path]) {
        [rows0 addObject:@{@"kind": @"preferences", @"title": @"容器设置",
                           @"detail": @"Settings.bundle"}];
    }
    [rows0 addObject:@{@"kind": @"default",
                       @"title": [self isDefault] ? @"该容器为默认容器"
                                                  : @"设置为默认容器",
                       @"detail": [self isDefault]
                           ? @"当没有指定容器时，LiveContainer会使用默认容器。"
                           : @""}];
    NSMutableArray<NSDictionary *> *rows1 = [NSMutableArray array];
    BOOL spoof = [info[@"spoofIdentifierForVendor"] boolValue];
    [rows1 addObject:@{@"kind": @"toggle", @"key": @"spoofIdentifierForVendor",
                       @"title": @"伪造identifierForVendor", @"on": @(spoof)}];
    if (spoof) {
        [rows1 addObject:@{@"kind": @"idfv", @"title": @"UUID",
                           @"detail": LCNPStringFromObject(
                               info[@"spoofedIdentifierForVendor"]) ?: @"自动"}];
    }
    NSMutableArray<NSDictionary *> *rows2 = [NSMutableArray array];
    if ([self inUse]) {
        [rows2 addObject:@{@"kind": @"info", @"title": @"容器当前正在使用",
                           @"detail": @""}];
    } else {
        if (_app.isFromPrivateDirectory || external) {
            [rows2 addObject:@{@"kind": @"openData", @"title": @"打开数据文件夹",
                               @"detail": @""}];
            [rows2 addObject:@{@"kind": @"unbind", @"title": @"与App解绑",
                               @"detail": @""}];
        }
        [rows2 addObject:@{@"kind": @"deleteData", @"title": @"删除数据",
                           @"detail": @"", @"destructive": @YES}];
        [rows2 addObject:@{@"kind": @"cleanKeychain", @"title": @"清除钥匙串",
                           @"detail": @"", @"destructive": @YES}];
        if (!external) {
            [rows2 addObject:@{@"kind": @"remove", @"title": @"移除容器",
                               @"detail": @"", @"destructive": @YES}];
        }
    }
    if (unavailable) {
        _sections = @[
            @{@"header": @"", @"footer": @"", @"rows": @[
                @{@"kind": @"info", @"title": @"此容器当前不可用",
                  @"detail": @"外部容器书签解析不到，先确认原文件夹还在"}]},
            @{@"header": @"", @"footer": @"", @"rows": @[
                @{@"kind": @"remove", @"title": @"移除容器", @"detail": @"",
                  @"destructive": @YES}]},
        ];
    } else {
        _sections = @[
            @{@"header": @"", @"footer": @"当没有指定容器时，LiveContainer会使用默认容器。",
              @"rows": rows0},
            @{@"header": @"", @"footer": @"", @"rows": rows1},
            @{@"header": @"", @"footer": @"", @"rows": rows2},
        ];
    }
    self.title = _container[@"name"] ?: [self folderName];
    [self.tableView reloadData];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    [self rebuild];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuild];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)_sections.count;
}
- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[_sections[section][@"rows"] count];
}
- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    NSString *footer = _sections[section][@"footer"];
    return footer.length > 0 ? footer : nil;
}
- (NSDictionary *)rowAt:(NSIndexPath *)indexPath {
    return _sections[indexPath.section][@"rows"][indexPath.row];
}
- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView
        dequeueReusableCellWithIdentifier:@"LCNPContainerCell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleValue1
          reuseIdentifier:@"LCNPContainerCell"];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    NSDictionary *row = [self rowAt:indexPath];
    cell.textLabel.text = row[@"title"];
    cell.textLabel.textColor = [row[@"destructive"] boolValue]
        ? [UIColor systemRedColor] : [UIColor labelColor];
    cell.detailTextLabel.text = row[@"detail"];
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    if ([row[@"kind"] isEqualToString:@"toggle"]) {
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        toggle.on = [row[@"on"] boolValue];
        toggle.tag = indexPath.section * 1000 + indexPath.row;
        [toggle addTarget:self action:@selector(handleContainerToggle:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([row[@"kind"] isEqualToString:@"preferences"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([row[@"kind"] isEqualToString:@"info"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.textColor = [UIColor secondaryLabelColor];
    }
    return cell;
}

- (void)notifyChanged {
    if (_onChanged != nil) _onChanged();
    [self rebuild];
}

- (void)handleContainerToggle:(UISwitch *)sender {
    NSDictionary *row = _sections[sender.tag / 1000][@"rows"][sender.tag % 1000];
    NSString *key = row[@"key"];
    NSMutableDictionary *changes = [@{key: @(sender.isOn)} mutableCopy];
    if ([key isEqualToString:@"spoofIdentifierForVendor"] && sender.isOn &&
        LCNPStringFromObject(
            [self containerInfo][@"spoofedIdentifierForVendor"]).length == 0) {
        changes[@"spoofedIdentifierForVendor"] = [NSUUID UUID].UUIDString;
    }
    if (!LCNPWriteContainerInfo(_app, _container, changes)) {
        sender.on = !sender.isOn;
        LCNPShowAlert(self, @"改不了", @"写入容器设置失败。");
        return;
    }
    [self notifyChanged];
}

- (void)confirmTitle:(NSString *)title
             message:(NSString *)message
             handler:(void (^)(void))handler {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:title message:message
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
        style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除"
        style:UIAlertActionStyleDestructive
        handler:^(UIAlertAction *action) { handler(); }]];
    [self presentViewController:alert animated:YES completion:nil];
}

/// 解绑/移除后更新 LCContainers 与默认容器（照原生 unbindContainer）。
- (void)unbind {
    NSMutableArray<NSDictionary *> *containers =
        [LCNPRawContainers(_app) mutableCopy];
    [containers removeAllObjects];
    for (NSDictionary *item in LCNPRawContainers(_app)) {
        if (![item[@"folderName"] isEqualToString:[self folderName]]) {
            [containers addObject:item];
        }
    }
    LCNPSetContainers(_app, containers);
    if ([self isDefault]) {
        NSString *next = containers.firstObject[@"folderName"];
        [LCNPEnv setAppInfoValue:next forKey:@"LCDataUUID" app:_app];
        _app.dataUUID = next ?: @"";
    }
    if (_onChanged != nil) _onChanged();
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = [self rowAt:indexPath];
    NSString *kind = row[@"kind"];
    __weak typeof(self) weakSelf = self;
    if ([kind isEqualToString:@"rename"] || [kind isEqualToString:@"idfv"]) {
        BOOL isIDFV = [kind isEqualToString:@"idfv"];
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:row[@"title"] message:nil
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            field.text = isIDFV
                ? LCNPStringFromObject(
                      [strongSelf containerInfo][@"spoofedIdentifierForVendor"])
                : (strongSelf != nil ? strongSelf->_container[@"name"] : @"");
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消"
            style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf == nil) return;
                NSString *text = alert.textFields.firstObject.text ?: @"";
                if (isIDFV) {
                    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:text];
                    if (uuid == nil) {
                        LCNPShowAlert(strongSelf, @"无效的 IDFV",
                                      @"请输入一个有效的 UUID。");
                        return;
                    }
                    LCNPWriteContainerInfo(strongSelf->_app, strongSelf->_container,
                        @{@"spoofedIdentifierForVendor": uuid.UUIDString});
                } else if (text.length > 0) {
                    strongSelf->_container[@"name"] = text;
                    NSMutableArray<NSDictionary *> *containers =
                        [NSMutableArray array];
                    for (NSDictionary *item in LCNPRawContainers(strongSelf->_app)) {
                        if ([item[@"folderName"]
                                isEqualToString:[strongSelf folderName]]) {
                            NSMutableDictionary *copy = [item mutableCopy];
                            copy[@"name"] = text;
                            [containers addObject:copy];
                        } else {
                            [containers addObject:item];
                        }
                    }
                    LCNPSetContainers(strongSelf->_app, containers);
                    LCNPWriteContainerInfo(strongSelf->_app, strongSelf->_container,
                                           @{@"name": text});
                }
                [strongSelf notifyChanged];
            }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if ([kind isEqualToString:@"preferences"]) {
        NSURL *settingsURL = [_app.appURL
            URLByAppendingPathComponent:@"Settings.bundle" isDirectory:YES];
        NSBundle *bundle = [NSBundle bundleWithURL:settingsURL];
        NSURL *containerURL = LCNPContainerURL(_app, _container);
        if (bundle == nil || containerURL == nil) {
            LCNPShowAlert(self, @"打不开", @"容器设置读不出来。");
            return;
        }
        LCNPAppPreferenceViewController *vc =
            [[LCNPAppPreferenceViewController alloc]
                initWithPlistURL:[settingsURL
                    URLByAppendingPathComponent:@"Root.plist"]
                        bundleId:_app.bundleId
                    containerURL:containerURL
                  settingsBundle:bundle];
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([kind isEqualToString:@"default"]) {
        if (![self isDefault]) {
            [LCNPEnv setAppInfoValue:[self folderName]
                              forKey:@"LCDataUUID" app:_app];
            _app.dataUUID = [self folderName];
            [self notifyChanged];
        }
    } else if ([kind isEqualToString:@"openData"]) {
        NSURL *root = LCNPAppDataRootURL(_app);
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
            @"shareddocuments://%@/%@", root.path, [self folderName]]];
        if (url != nil) {
            [[UIApplication sharedApplication] openURL:url options:@{}
                completionHandler:nil];
        }
    } else if ([kind isEqualToString:@"unbind"]) {
        [self unbind];
    } else if ([kind isEqualToString:@"deleteData"]) {
        [self confirmTitle:@"删除数据"
                   message:@"你确定要删除该容器的所有数据吗？"
                   handler:^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return;
            NSURL *url = LCNPContainerURL(strongSelf->_app, strongSelf->_container);
            NSFileManager *fm = [NSFileManager defaultManager];
            for (NSString *name in
                 [fm contentsOfDirectoryAtPath:url.path error:NULL]) {
                if ([name isEqualToString:@"LCContainerInfo.plist"]) continue;
                [fm removeItemAtURL:[url URLByAppendingPathComponent:name]
                              error:NULL];
            }
            [strongSelf notifyChanged];
        }];
    } else if ([kind isEqualToString:@"cleanKeychain"]) {
        [self confirmTitle:@"清除钥匙串"
                   message:@"你确定要清除该容器的钥匙串吗？"
                   handler:^{
            // 照 LCUtils.removeAppKeychain：按 alis=容器文件夹名删五类钥匙串项。
            // Security 框架未链接本插件，运行时 dlsym 宿主已加载的 SecItemDelete，
            // kSecClass/kSecAttrLabel 及类值用其公开字符串值。
            typedef int (*LCNPSecItemDelete)(CFDictionaryRef);
            LCNPSecItemDelete deleteFn = (LCNPSecItemDelete)
                dlsym(RTLD_DEFAULT, "SecItemDelete");
            if (deleteFn == NULL) {
                LCNPShowAlert(weakSelf, @"清不了",
                              @"宿主里找不到钥匙串删除入口，请回 LC 原生界面操作。");
                return;
            }
            for (NSString *cls in @[@"genp", @"inet", @"cert", @"keys", @"idnt"]) {
                NSDictionary *query = @{@"class": cls,
                                        @"alis": [weakSelf folderName]};
                deleteFn((__bridge CFDictionaryRef)query);
            }
            LCNPShowAlert(weakSelf, @"已清除", @"该容器的钥匙串已清除。");
        }];
    } else if ([kind isEqualToString:@"remove"]) {
        [self confirmTitle:@"移除容器"
                   message:@"你确定要删除此容器吗？"
                   handler:^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return;
            NSURL *url = LCNPContainerURL(strongSelf->_app, strongSelf->_container);
            if (url != nil) {
                [[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
            }
            [strongSelf unbind];
        }];
    }
}

@end

#pragma mark 应用设置主页

@interface LCNPAppSettingsViewController ()
    <UIDocumentPickerDelegate>
@property (nonatomic, copy) NSArray<NSDictionary *> *sections;
@property (nonatomic, assign) BOOL signing;
@property (nonatomic, assign) BOOL pickingJITScript;
@end

@implementation LCNPAppSettingsViewController

- (instancetype)initWithApp:(LCNPAppModel *)app {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _app = app;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.app.displayName ?: @"应用设置";
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self
                                                      action:@selector(handleDone)];
    [self rebuild];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self rebuild];
}
- (void)handleDone {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSDictionary *)info {
    return [LCNPEnv appInfoDictionaryForApp:self.app];
}
- (BOOL)isShared {
    return !self.app.isFromPrivateDirectory;
}
- (BOOL)is32Bit {
    return [self.info[@"is32bit"] boolValue];
}

- (NSDictionary *)toggleRow:(NSString *)title
                        key:(NSString *)key
                     detail:(NSString *)detail {
    return @{@"kind": @"toggle", @"title": title, @"key": key,
             @"detail": detail ?: @"",
             @"on": @([self.info[key] boolValue])};
}

- (NSArray<NSString *> *)tweakFolderNames {
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    NSURL *apps = [self isShared] ? [LCNPEnv sharedApplicationsURL]
                                  : [LCNPEnv privateApplicationsURL];
    NSURL *tweaks = [[apps URLByDeletingLastPathComponent]
        URLByAppendingPathComponent:@"Tweaks" isDirectory:YES];
    for (NSString *name in [[NSFileManager defaultManager]
             contentsOfDirectoryAtPath:tweaks.path error:NULL]) {
        NSString *path = [tweaks.path stringByAppendingPathComponent:name];
        BOOL isDir = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:path
                                                 isDirectory:&isDir] &&
            isDir && ![name hasSuffix:@".framework"]) {
            [names addObject:name];
        }
    }
    return [[names allObjects] sortedArrayUsingSelector:
        @selector(localizedStandardCompare:)];
}

- (void)rebuild {
    NSDictionary *info = [self info];
    BOOL locked = [info[@"isLocked"] boolValue];
    BOOL jit = [info[@"isJITNeeded"] boolValue];
    BOOL is32 = [self is32Bit];
    NSInteger osMajor =
        NSProcessInfo.processInfo.operatingSystemVersion.majorVersion;
    NSMutableArray<NSDictionary *> *sections = [NSMutableArray array];

    // 数据
    NSMutableArray *data = [NSMutableArray array];
    [data addObject:@{@"kind": @"copy", @"title": @"包文件名",
                      @"detail": self.app.folderName ?: @""}];
    [data addObject:@{@"kind": @"remark", @"title": @"备注",
                      @"detail": LCNPStringFromObject(info[@"remark"]) ?: @"输入备注..."}];
    NSString *tweakFolder = LCNPStringFromObject(info[@"LCTweakFolder"]);
    [data addObject:@{@"kind": [self isShared] ? @"info" : @"tweakFolder",
                      @"title": @"模块文件夹",
                      @"detail": tweakFolder.length > 0 ? tweakFolder : @"无"}];
    [data addObject:@{@"kind": @"convert",
                      @"title": [self isShared] ? @"转换为私有App"
                                                : @"转换为共享App",
                      @"detail": @"整包搬移请回 LC 原生界面操作"}];
    [sections addObject:@{@"header": @"数据", @"footer": @"", @"rows": data}];

    // 容器
    NSMutableArray *containers = [NSMutableArray array];
    for (NSDictionary *container in LCNPRawContainers(self.app)) {
        BOOL isDefault = [info[@"LCDataUUID"]
            isEqualToString:container[@"folderName"]];
        [containers addObject:@{@"kind": @"container",
            @"title": container[@"name"] ?: container[@"folderName"],
            @"detail": isDefault ? @"默认容器" : @"",
            @"container": container}];
    }
    if (LCNPRawContainers(self.app).count < 128) {
        [containers addObject:@{@"kind": @"newContainer",
                                @"title": @"创建新的数据文件夹", @"detail": @""}];
        [containers addObject:@{@"kind": @"externalContainer",
                                @"title": @"选择外部容器", @"detail": @""}];
        if (![self isShared]) {
            [containers addObject:@{@"kind": @"unusedContainer",
                                    @"title": @"选择未使用的容器", @"detail": @""}];
        }
    }
    [sections addObject:@{@"header": @"容器", @"footer": @"", @"rows": containers}];

    // 辅助进程 / JIT
    NSMutableArray *jitRows = [NSMutableArray array];
    NSMutableDictionary *helper = [[self toggleRow:@"启用应用辅助进程"
        key:@"helperProcessesSupport" detail:@""] mutableCopy];
    helper[@"disabled"] = @(is32);
    [jitRows addObject:helper];
    NSMutableDictionary *jitRow = [[self toggleRow:@"带JIT启动"
        key:@"isJITNeeded" detail:@""] mutableCopy];
    jitRow[@"disabled"] = @(is32);
    [jitRows addObject:jitRow];
    if (osMajor >= 26 && jit && !is32) {
        NSString *script = LCNPStringFromObject(info[@"jitLaunchScriptJs"]);
        [jitRows addObject:@{@"kind": @"jitScript", @"title": @"JIT启动脚本",
            @"detail": script.length > 0 ? @"已选择脚本（点按更换，长按清除）"
                                         : @"未选择文件"}];
    }
    if (is32) {
        [jitRows addObject:@{@"kind": @"emulator", @"title": @"32位模拟器",
            @"detail": LCNPStringFromObject(info[@"selected32BitEmulator"])
                .length > 0 ? info[@"selected32BitEmulator"] : @"默认"}];
    }
    [sections addObject:@{@"header": @"",
        @"footer": osMajor >= 26 && jit
            ? @"在启动App前LiveContainer会尝试获取JIT权限。\n在带JIT启动时传递给StikDebug的脚本"
            : @"在启动App前LiveContainer会尝试获取JIT权限。",
        @"rows": jitRows}];

    // 锁定 / 隐藏（照原生：隐藏只在锁定时出现）
    NSMutableArray *lockRows = [NSMutableArray array];
    [lockRows addObject:[self toggleRow:@"锁定App" key:@"isLocked" detail:@""]];
    if (locked) {
        [lockRows addObject:[self toggleRow:@"隐藏App" key:@"isHidden" detail:@""]];
    }
    [sections addObject:@{@"header": @"",
        @"footer": locked ? @"要完全隐藏App，请在设置中启用严格隐藏模式。" : @"",
        @"rows": lockRows}];

    // 多任务三态
    NSInteger specified = [info[@"MultitaskSpecified"] integerValue];
    NSString *multiDetail = specified == 1 ? @"否" : (specified == 2 ? @"是" : @"默认");
    [sections addObject:@{@"header": @"", @"footer": @"插件默认多任务开启，「默认」即开启。",
        @"rows": @[@{@"kind": @"multitask", @"title": @"多任务",
                     @"detail": multiDetail}]}];

    // 语言
    NSString *language = LCNPStringFromObject(info[@"LCSelectedLanguage"]);
    NSString *languageDetail = @"自动";
    if (language.length > 0) {
        languageDetail = [[NSLocale currentLocale]
            displayNameForKey:NSLocaleIdentifier value:language]
            ?: language;
    }
    [sections addObject:@{@"header": @"", @"footer": @"",
        @"rows": @[@{@"kind": @"language", @"title": @"语言",
                     @"detail": languageDetail}]}];

    // 修复
    NSMutableArray *fixes = [NSMutableArray array];
    [fixes addObject:[self toggleRow:@"修复文件导入" key:@"fixFilePickerNew" detail:@""]];
    [fixes addObject:[self toggleRow:@"修复本地通知" key:@"fixLocalNotification" detail:@""]];
    if (osMajor >= 26) {
        [fixes addObject:[self toggleRow:@"修复后台处理任务"
            key:@"fixBackgroundTaskIdentifiers" detail:@""]];
    }
    [fixes addObject:[self toggleRow:@"使用LiveContainer的包名"
        key:@"doUseLCBundleId" detail:@""]];
    [sections addObject:@{@"header": @"修复",
        @"footer": @"通过使用LiveContainer的包名解决上述问题。", @"rows": fixes}];

    // 旋转锁定（仅 iPhone，照原生）
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
        NSInteger orientation = [info[@"LCOrientationLock"] integerValue];
        [sections addObject:@{@"header": @"", @"footer": @"",
            @"rows": @[@{@"kind": @"orientation", @"title": @"旋转锁定",
                @"detail": orientation == 1 ? @"横屏"
                    : (orientation == 2 ? @"竖屏" : @"禁用")}]}];
    }

    // 隐藏 LC / TweakLoader
    NSMutableArray *loader = [NSMutableArray array];
    [loader addObject:[self toggleRow:@"从dyld API中隐藏LiveContainer"
        key:@"hideLiveContainer" detail:@""]];
    NSMutableDictionary *dontInject = [[self toggleRow:@"不注入TweakLoader"
        key:@"dontInjectTweakLoader" detail:@""] mutableCopy];
    dontInject[@"disabled"] = @([info[@"LCTweakLoaderCantInject"] boolValue]);
    [loader addObject:dontInject];
    if ([info[@"dontInjectTweakLoader"] boolValue]) {
        [loader addObject:[self toggleRow:@"不加载TweakLoader"
            key:@"dontLoadTweakLoader" detail:@""]];
    }
    [sections addObject:@{@"header": @"",
        @"footer": @"可能可以帮助绕过一些App的注入检测。", @"rows": loader}];

    // 兼容模式
    [sections addObject:@{@"header": @"",
        @"footer": @"引导系统以合适的分辨率显示应用。在 iPadOS 上，不原生支持 iPad 的应用会以 iPhone 模式显示。",
        @"rows": @[[self toggleRow:@"兼容模式" key:@"classicMode" detail:@""]]}];

    // 强制 SDK
    [sections addObject:@{@"header": @"",
        @"footer": @"强制指定SDK版本会使得系统库拥有App构建的SDK版本的行为。",
        @"rows": @[@{@"kind": @"toggle", @"title": @"强制指定SDK版本",
                     @"key": @"spoofSDKVersion", @"detail": @"",
                     @"on": @([info[@"spoofSDKVersion"] unsignedIntValue] != 0)}]}];

    // 旧修复文件导入
    [sections addObject:@{@"header": @"",
        @"footer": @"若导入文件时点击“打开”没有反应，可启用本选项。启用后所有导入的文件会被复制到App数据文件夹的Inbox目录下。",
        @"rows": @[[self toggleRow:@"(旧方法)修复文件导入"
            key:@"doSymlinkInbox" detail:@""]]}];

    // 强制重新签名
    [sections addObject:@{@"header": @"",
        @"footer": @"如果App启动时的报错包含“Invalid Signature”，则可以尝试强制重新签名。如果仍然报错，则可能需要刷新免JIT证书。",
        @"rows": @[@{@"kind": @"forceSign",
                     @"title": self.signing ? @"签名中…" : @"强制重新签名",
                     @"detail": @""}]}];

    // 统计
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateStyle = NSDateFormatterShortStyle;
    formatter.timeStyle = NSDateFormatterMediumStyle;
    id lastLaunched = info[@"lastLaunched"];
    id installationDate = info[@"installationDate"];
    [sections addObject:@{@"header": @"统计", @"footer": @"", @"rows": @[
        @{@"kind": @"info", @"title": @"上次打开",
          @"detail": [lastLaunched isKindOfClass:[NSDate class]]
              ? [formatter stringFromDate:lastLaunched] : @"未知"},
        @{@"kind": @"info", @"title": @"安装时间",
          @"detail": [installationDate isKindOfClass:[NSDate class]]
              ? [formatter stringFromDate:installationDate] : @"未知"},
    ]}];

    self.sections = sections;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return (NSInteger)self.sections.count;
}
- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)[self.sections[section][@"rows"] count];
}
- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    NSString *header = self.sections[section][@"header"];
    return header.length > 0 ? header : nil;
}
- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    NSString *footer = self.sections[section][@"footer"];
    return footer.length > 0 ? footer : nil;
}
- (NSDictionary *)rowAt:(NSIndexPath *)indexPath {
    return self.sections[indexPath.section][@"rows"][indexPath.row];
}
- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView
        dequeueReusableCellWithIdentifier:@"LCNPAppSettingCell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc]
            initWithStyle:UITableViewCellStyleValue1
          reuseIdentifier:@"LCNPAppSettingCell"];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    NSDictionary *row = [self rowAt:indexPath];
    cell.textLabel.text = row[@"title"];
    cell.detailTextLabel.text = row[@"detail"];
    BOOL disabled = [row[@"disabled"] boolValue];
    cell.textLabel.textColor = disabled
        ? [UIColor tertiaryLabelColor] : [UIColor labelColor];
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    if ([row[@"kind"] isEqualToString:@"toggle"]) {
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        toggle.on = [row[@"on"] boolValue];
        toggle.enabled = !disabled;
        toggle.tag = indexPath.section * 1000 + indexPath.row;
        [toggle addTarget:self action:@selector(handleToggle:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.detailTextLabel.text = nil;
    } else if ([row[@"kind"] isEqualToString:@"container"] ||
               [row[@"kind"] isEqualToString:@"language"]) {
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([row[@"kind"] isEqualToString:@"info"]) {
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
}

- (void)notifyChanged {
    [self rebuild];
    if (self.onChanged != nil) self.onChanged();
}
- (void)writeFailed:(UISwitch *)sender {
    if (sender != nil) sender.on = !sender.isOn;
    LCNPShowAlert(self, @"改不了", @"写入应用设置失败，请回 LC 原生界面操作。");
}

/// 读可执行文件 Mach-O 的 SDK 版本（照 LC setSpoofSDKVersion）。
- (uint32_t)executableSDKVersion {
    @try {
        NSDictionary *plist = [NSDictionary dictionaryWithContentsOfURL:
            [self.app.appURL URLByAppendingPathComponent:@"Info.plist"]];
        NSString *exec = LCNPStringFromObject(plist[@"CFBundleExecutable"]);
        if (exec.length == 0) return 0;
        NSData *data = [NSData dataWithContentsOfURL:
            [self.app.appURL URLByAppendingPathComponent:exec]
            options:NSDataReadingMappedIfSafe error:NULL];
        if (data.length < 32) return 0;
        const uint32_t *words = data.bytes;
        NSUInteger offset = 0;
        if (words[0] == 0xcafebabe || words[0] == 0xbebafeca) {
            // fat：找 arm64 切片（大端头）
            uint32_t count = CFSwapInt32BigToHost(words[1]);
            for (uint32_t i = 0; i < count && data.length >= 8 + (i + 1) * 20; i++) {
                const uint32_t *arch = words + 2 + i * 5;
                if (CFSwapInt32BigToHost(arch[0]) == 0x0100000c) {
                    offset = CFSwapInt32BigToHost(arch[2]);
                    break;
                }
            }
            if (offset == 0 || offset + 32 > data.length) return 0;
            words = (const uint32_t *)((const uint8_t *)data.bytes + offset);
        }
        if (words[0] != 0xfeedfacf) return 0; // MH_MAGIC_64
        uint32_t ncmds = words[4];
        NSUInteger cursor = offset + 32;
        for (uint32_t i = 0; i < ncmds && cursor + 8 <= data.length; i++) {
            const uint32_t *cmd =
                (const uint32_t *)((const uint8_t *)data.bytes + cursor);
            if (cmd[0] == 0x32 && cmd[1] >= 24) { // LC_BUILD_VERSION
                return cmd[3]; // sdk
            }
            if (cmd[0] == 0x24 && cmd[1] >= 16) { // LC_VERSION_MIN_IPHONEOS
                return cmd[3];
            }
            if (cmd[1] < 8) break;
            cursor += cmd[1];
        }
        return 0;
    } @catch (NSException *exception) {
        return 0;
    }
}

- (void)handleToggle:(UISwitch *)sender {
    @try {
        NSDictionary *row =
            self.sections[sender.tag / 1000][@"rows"][sender.tag % 1000];
        NSString *key = row[@"key"];
        BOOL on = sender.isOn;
        __weak typeof(self) weakSelf = self;
        if ([key isEqualToString:@"isLocked"] && !on) {
            // 照原生：取消锁定先验证，验证过连隐藏一起清。
            // 只清当前设置页这一个应用，其他应用 plist 不动。
            sender.on = YES;
            LCNPAppModel *targetApp = self.app;
            [LCNPEnv authenticateHiddenAppsWithCompletion:^(BOOL success) {
                if (!success || targetApp == nil) return;
                BOOL wasHidden =
                    [[LCNPEnv appInfoDictionaryForApp:targetApp][@"isHidden"]
                        boolValue];
                if (![LCNPEnv setAppInfoValue:@NO forKey:@"isLocked"
                                          app:targetApp]) {
                    return;
                }
                if (wasHidden &&
                    [LCNPEnv setAppInfoValue:@NO forKey:@"isHidden"
                                         app:targetApp]) {
                    targetApp.isHidden = NO;
                }
                [weakSelf notifyChanged];
            }];
            return;
        }
        BOOL success = NO;
        if ([key isEqualToString:@"spoofSDKVersion"]) {
            uint32_t value = 0;
            if (on) {
                value = [self executableSDKVersion];
                uint32_t minSDK = [self is32Bit] ? 0x20000 : 0xb0000;
                if (([self is32Bit] || value != 0) && value < minSDK) {
                    value = minSDK;
                }
            }
            success = [LCNPEnv setAppInfoValue:@(value) forKey:key app:self.app];
        } else if ([key isEqualToString:@"doUseLCBundleId"]) {
            success = [self setUseLCBundleId:on];
        } else {
            success = [LCNPEnv setAppInfoValue:@(on) forKey:key app:self.app];
            if (success && [key isEqualToString:@"dontInjectTweakLoader"]) {
                // 照原生：改注入要重打补丁。
                [LCNPEnv setAppInfoValue:@(-1) forKey:@"LCPatchRevision"
                                     app:self.app];
            }
            if (success && [key isEqualToString:@"classicMode"] && !on) {
                [LCNPEnv setAppInfoValue:nil forKey:@"LCClassicModeCache"
                                     app:self.app];
            }
        }
        if (!success) {
            [self writeFailed:sender];
            return;
        }
        if ([key isEqualToString:@"isHidden"]) {
            self.app.isHidden = on;
            if (on && self.app.folderName.length > 0) {
                // 只让桌面把这一个应用从临时显示名单摘掉重新藏回，
                // 其他已显示的隐藏应用不受影响。
                [[NSNotificationCenter defaultCenter]
                    postNotificationName:@"LCNPAppRehideRequested"
                                  object:nil
                                userInfo:@{@"folderName":
                                               self.app.folderName}];
            }
        }
        [self notifyChanged];
    } @catch (NSException *exception) {
        sender.on = !sender.isOn;
    }
}

/// 照 LC setDoUseLCBundleId：换 Info.plist 的 CFBundleIdentifier 并存原值。
- (BOOL)setUseLCBundleId:(BOOL)use {
    NSURL *infoURL = [self.app.appURL URLByAppendingPathComponent:@"Info.plist"];
    NSMutableDictionary *plist = LCNPReadPlistDict(infoURL);
    if (plist == nil) return NO;
    if (use) {
        NSString *original = LCNPStringFromObject(plist[@"CFBundleIdentifier"]);
        if (original.length > 0 &&
            ![LCNPEnv setAppInfoValue:original
                               forKey:@"LCOrignalBundleIdentifier"
                                  app:self.app]) {
            return NO;
        }
        plist[@"CFBundleIdentifier"] =
            NSBundle.mainBundle.bundleIdentifier ?: original;
    } else {
        NSString *original =
            LCNPStringFromObject(self.info[@"LCOrignalBundleIdentifier"]);
        if (original.length > 0) {
            plist[@"CFBundleIdentifier"] = original;
            [LCNPEnv setAppInfoValue:nil forKey:@"LCOrignalBundleIdentifier"
                                 app:self.app];
        }
    }
    if (!LCNPWritePlistDict(plist, infoURL)) return NO;
    return [LCNPEnv setAppInfoValue:@(use) forKey:@"doUseLCBundleId"
                                app:self.app];
}

- (void)presentChoiceTitle:(NSString *)title
                   options:(NSArray<NSDictionary *> *)options
                  selected:(NSString *)selected
                    source:(UIView *)source
                    handler:(void (^)(NSString *value))handler {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:title message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *option in options) {
        NSString *value = option[@"value"];
        NSString *label = option[@"title"];
        if ([value isEqualToString:selected ?: @""]) {
            label = [@"✓ " stringByAppendingString:label];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:label
            style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *action) { handler(value); }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
        style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)addContainerWithFolder:(NSString *)folder
                          name:(NSString *)name
                  bookmarkData:(NSData *)bookmarkData
                   externalURL:(NSURL *)externalURL {
    NSMutableDictionary *entry = [@{@"folderName": folder,
                                    @"name": name ?: folder} mutableCopy];
    if (bookmarkData != nil) entry[@"bookmarkData"] = bookmarkData;
    NSMutableArray<NSDictionary *> *containers =
        [LCNPRawContainers(self.app) mutableCopy];
    // LCNPRawContainers 兜底项（无 LCContainers 时）也要落盘，照原生升级。
    [containers addObject:entry];
    if (!LCNPSetContainers(self.app, containers)) {
        [self writeFailed:nil];
        return;
    }
    NSURL *url = externalURL ?: LCNPContainerURL(self.app, entry);
    if (url != nil) {
        NSURL *plistURL = [url URLByAppendingPathComponent:@"LCContainerInfo.plist"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:plistURL.path]) {
            NSInteger group = LCNPFreeKeychainGroupId(self.app);
            LCNPWritePlistDict(@{
                @"appIdentifier": self.app.bundleId ?: @"",
                @"name": name ?: folder,
                @"keychainGroupId": @(group >= 0 ? group : 0),
                @"isolateAppGroup": @NO,
                @"spoofIdentifierForVendor": @NO,
            }, plistURL);
        }
    }
    if (LCNPStringFromObject(self.info[@"LCDataUUID"]).length == 0) {
        [LCNPEnv setAppInfoValue:folder forKey:@"LCDataUUID" app:self.app];
        self.app.dataUUID = folder;
    }
    [self notifyChanged];
}

- (void)forceSign {
    if (self.signing) return;
    __weak typeof(self) weakSelf = self;
    void (^start)(void) = ^{
        Class cls = NSClassFromString(@"LCAppInfo");
        SEL initSel = NSSelectorFromString(@"initWithBundlePath:");
        SEL signSel = NSSelectorFromString(
            @"patchExecAndSignIfNeedWithCompletionHandler:progressHandler:forceSign:");
        if (cls == Nil || ![cls instancesRespondToSelector:initSel] ||
            ![cls instancesRespondToSelector:signSel]) {
            LCNPShowAlert(weakSelf, @"签不了",
                          @"宿主里找不到签名入口，请回 LC 原生界面操作。");
            return;
        }
        weakSelf.signing = YES;
        [weakSelf rebuild];
        id appInfo = ((id (*)(id, SEL, id))objc_msgSend)(
            [cls alloc], initSel, weakSelf.app.appURL.path);
        void (^completion)(BOOL, NSString *) = ^(BOOL success, NSString *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                weakSelf.signing = NO;
                [weakSelf rebuild];
                if (success) {
                    LCNPShowAlert(weakSelf, @"签名完成",
                                  @"应用已强制重新签名。");
                } else {
                    LCNPShowAlert(weakSelf, @"签名失败",
                                  error.length > 0 ? error : @"未知错误");
                }
            });
        };
        ((void (*)(id, SEL, id, id, BOOL))objc_msgSend)(
            appInfo, signSel, completion, nil, YES);
    };
    if ([self.info[@"dontSign"] boolValue]) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"强制重新签名"
                             message:@"此App未被签名，你确定要签名吗？"
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消"
            style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [LCNPEnv setAppInfoValue:@NO forKey:@"dontSign"
                                     app:weakSelf.app];
                start();
            }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else {
        start();
    }
}

#pragma mark 文件选择（JIT 脚本 / 外部容器）

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (url == nil) return;
    if (self.pickingJITScript) {
        self.pickingJITScript = NO;
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (scoped) [url stopAccessingSecurityScopedResource];
        if (data.length == 0 ||
            ![LCNPEnv setAppInfoValue:[data base64EncodedStringWithOptions:0]
                               forKey:@"jitLaunchScriptJs" app:self.app]) {
            LCNPShowAlert(self, @"读不了", @"JIT 脚本读取失败。");
            return;
        }
        [self notifyChanged];
        return;
    }
    // 外部容器
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSArray *contents = [[NSFileManager defaultManager]
        contentsOfDirectoryAtPath:url.path error:NULL];
    if (contents == nil) {
        if (scoped) [url stopAccessingSecurityScopedResource];
        LCNPShowAlert(self, @"打不开", @"选的文件夹读不了。");
        return;
    }
    NSError *error = nil;
    NSData *bookmark = [url bookmarkDataWithOptions:0
                     includingResourceValuesForKeys:nil
                                      relativeToURL:nil error:&error];
    if (bookmark.length == 0) {
        if (scoped) [url stopAccessingSecurityScopedResource];
        LCNPShowAlert(self, @"加不了", @"无法为所选文件夹生成书签。");
        return;
    }
    NSString *folder = url.lastPathComponent;
    NSDictionary *existing = LCNPReadPlistDict(
        [url URLByAppendingPathComponent:@"LCContainerInfo.plist"]);
    NSString *name = LCNPStringFromObject(existing[@"name"]) ?: folder;
    [self addContainerWithFolder:folder name:name
                    bookmarkData:bookmark externalURL:url];
    if (scoped) [url stopAccessingSecurityScopedResource];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    self.pickingJITScript = NO;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = [self rowAt:indexPath];
    NSString *kind = row[@"kind"];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    __weak typeof(self) weakSelf = self;
    if ([kind isEqualToString:@"copy"]) {
        [UIPasteboard generalPasteboard].string = row[@"detail"];
        LCNPShowAlert(self, @"已复制", row[@"detail"]);
    } else if ([kind isEqualToString:@"remark"]) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"备注" message:nil
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = @"输入备注...";
            field.text = LCNPStringFromObject(weakSelf.info[@"remark"]);
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消"
            style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                NSString *text = alert.textFields.firstObject.text ?: @"";
                BOOL ok = [LCNPEnv
                    setAppInfoValue:text.length > 0 ? text : nil
                             forKey:@"remark" app:weakSelf.app];
                if (!ok) { [weakSelf writeFailed:nil]; return; }
                [weakSelf notifyChanged];
            }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if ([kind isEqualToString:@"tweakFolder"]) {
        NSMutableArray<NSDictionary *> *options = [NSMutableArray array];
        [options addObject:@{@"title": @"无", @"value": @""}];
        for (NSString *name in [self tweakFolderNames]) {
            [options addObject:@{@"title": name, @"value": name}];
        }
        NSString *current =
            LCNPStringFromObject(self.info[@"LCTweakFolder"]) ?: @"";
        [self presentChoiceTitle:@"模块文件夹" options:options
                        selected:current source:cell
                         handler:^(NSString *value) {
            BOOL ok = [LCNPEnv
                setAppInfoValue:value.length > 0 ? value : nil
                         forKey:@"LCTweakFolder" app:weakSelf.app];
            if (!ok) { [weakSelf writeFailed:nil]; return; }
            [weakSelf notifyChanged];
        }];
    } else if ([kind isEqualToString:@"convert"]) {
        LCNPShowAlert(self, row[@"title"],
            [self isShared]
                ? @"将App转换为私有App允许您在文件App中访问其数据和模块，但它不能由其他LiveContainers运行。整包搬移不在插件里做，请回 LC 原生界面操作。"
                : @"将App移动到AppGroup以允许其他LiveContainers运行此App，并保留其所有数据和模块。整包搬移不在插件里做，请回 LC 原生界面操作。");
    } else if ([kind isEqualToString:@"container"]) {
        LCNPContainerViewController *vc = [[LCNPContainerViewController alloc]
            initWithApp:self.app container:row[@"container"]
              onChanged:^{ [weakSelf notifyChanged]; }];
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([kind isEqualToString:@"newContainer"]) {
        NSString *uuid = [NSUUID UUID].UUIDString;
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:@"输入新的文件夹名" message:nil
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.text = uuid;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消"
            style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"创建"
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                NSString *name = alert.textFields.firstObject.text ?: @"";
                if (name.length == 0) return;
                NSURL *root = LCNPAppDataRootURL(weakSelf.app);
                NSURL *dest = [root URLByAppendingPathComponent:uuid
                                                   isDirectory:YES];
                NSError *error = nil;
                if (root == nil ||
                    ![[NSFileManager defaultManager]
                        createDirectoryAtURL:dest
                        withIntermediateDirectories:YES
                                         attributes:nil error:&error]) {
                    LCNPShowAlert(weakSelf, @"创建失败",
                                  error.localizedDescription ?: @"未知错误");
                    return;
                }
                [weakSelf addContainerWithFolder:uuid name:name
                                    bookmarkData:nil externalURL:dest];
            }]];
        [self presentViewController:alert animated:YES completion:nil];
    } else if ([kind isEqualToString:@"externalContainer"]) {
        self.pickingJITScript = NO;
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc]
                initForOpeningContentTypes:@[UTTypeFolder] asCopy:NO];
        picker.delegate = self;
        picker.allowsMultipleSelection = NO;
        [self presentViewController:picker animated:YES completion:nil];
    } else if ([kind isEqualToString:@"unusedContainer"]) {
        NSURL *root = LCNPAppDataRootURL(self.app);
        NSMutableSet<NSString *> *bound = [NSMutableSet set];
        for (LCNPAppModel *other in [LCNPEnv scanApps]) {
            for (NSDictionary *container in LCNPRawContainers(other)) {
                [bound addObject:container[@"folderName"]];
            }
        }
        NSMutableArray<NSDictionary *> *options = [NSMutableArray array];
        for (NSString *name in [[NSFileManager defaultManager]
                 contentsOfDirectoryAtPath:root.path error:NULL]) {
            if ([bound containsObject:name]) continue;
            NSURL *url = [root URLByAppendingPathComponent:name isDirectory:YES];
            BOOL isDir = NO;
            if (![[NSFileManager defaultManager] fileExistsAtPath:url.path
                                                      isDirectory:&isDir] ||
                !isDir) continue;
            NSDictionary *info = LCNPReadPlistDict(
                [url URLByAppendingPathComponent:@"LCContainerInfo.plist"]);
            NSString *displayName =
                LCNPStringFromObject(info[@"name"]) ?: name;
            NSString *owner =
                LCNPStringFromObject(info[@"appIdentifier"]) ?: @"未知App";
            [options addObject:@{@"title": displayName,
                                 @"detail": [NSString stringWithFormat:
                                     @"%@ - %@", name, owner],
                                 @"value": name}];
        }
        LCNPPickerListViewController *vc =
            [[LCNPPickerListViewController alloc]
                initWithStyle:UITableViewStyleInsetGrouped];
        vc.title = @"选择未使用的容器";
        vc.options = options;
        vc.onPick = ^(NSString *folder) {
            NSURL *url = [root URLByAppendingPathComponent:folder
                                              isDirectory:YES];
            NSDictionary *info = LCNPReadPlistDict(
                [url URLByAppendingPathComponent:@"LCContainerInfo.plist"]);
            NSString *name = LCNPStringFromObject(info[@"name"]) ?: folder;
            [weakSelf addContainerWithFolder:folder name:name
                                bookmarkData:nil externalURL:url];
        };
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([kind isEqualToString:@"jitScript"]) {
        NSString *script = LCNPStringFromObject(self.info[@"jitLaunchScriptJs"]);
        if (script.length > 0) {
            UIAlertController *sheet = [UIAlertController
                alertControllerWithTitle:@"JIT启动脚本" message:nil
                          preferredStyle:UIAlertControllerStyleActionSheet];
            [sheet addAction:[UIAlertAction actionWithTitle:@"更换脚本"
                style:UIAlertActionStyleDefault
                handler:^(UIAlertAction *action) {
                    [weakSelf pickJITScript];
                }]];
            [sheet addAction:[UIAlertAction actionWithTitle:@"清除脚本"
                style:UIAlertActionStyleDestructive
                handler:^(UIAlertAction *action) {
                    [LCNPEnv setAppInfoValue:nil forKey:@"jitLaunchScriptJs"
                                         app:weakSelf.app];
                    [weakSelf notifyChanged];
                }]];
            [sheet addAction:[UIAlertAction actionWithTitle:@"取消"
                style:UIAlertActionStyleCancel handler:nil]];
            sheet.popoverPresentationController.sourceView = cell;
            [self presentViewController:sheet animated:YES completion:nil];
        } else {
            [self pickJITScript];
        }
    } else if ([kind isEqualToString:@"emulator"]) {
        NSMutableArray<NSDictionary *> *options = [NSMutableArray array];
        [options addObject:@{@"title": @"默认", @"value": @""}];
        for (LCNPAppModel *other in [LCNPEnv scanApps]) {
            if ([[LCNPEnv appInfoDictionaryForApp:other][@"is32bitEmulator"]
                    boolValue]) {
                [options addObject:@{@"title": other.displayName ?: other.folderName,
                                     @"value": other.folderName ?: @""}];
            }
        }
        [self presentChoiceTitle:@"32位模拟器" options:options
            selected:LCNPStringFromObject(self.info[@"selected32BitEmulator"]) ?: @""
              source:cell handler:^(NSString *value) {
            BOOL ok = [LCNPEnv
                setAppInfoValue:value.length > 0 ? value : nil
                         forKey:@"selected32BitEmulator" app:weakSelf.app];
            if (!ok) { [weakSelf writeFailed:nil]; return; }
            [weakSelf notifyChanged];
        }];
    } else if ([kind isEqualToString:@"multitask"]) {
        [self presentChoiceTitle:@"多任务" options:@[
            @{@"title": @"默认", @"value": @"0"},
            @{@"title": @"否", @"value": @"1"},
            @{@"title": @"是", @"value": @"2"},
        ] selected:[NSString stringWithFormat:@"%ld",
                        (long)[self.info[@"MultitaskSpecified"] integerValue]]
          source:cell handler:^(NSString *value) {
            BOOL ok = [LCNPEnv setAppInfoValue:@(value.integerValue)
                                         forKey:@"MultitaskSpecified"
                                            app:weakSelf.app];
            if (!ok) { [weakSelf writeFailed:nil]; return; }
            [weakSelf notifyChanged];
        }];
    } else if ([kind isEqualToString:@"language"]) {
        NSMutableArray<NSDictionary *> *options = [NSMutableArray array];
        [options addObject:@{@"title": @"自动", @"detail": @"", @"value": @""}];
        for (NSString *name in [[NSFileManager defaultManager]
                 contentsOfDirectoryAtPath:self.app.appURL.path error:NULL]) {
            if (![name hasSuffix:@".lproj"]) continue;
            NSString *code = [name stringByDeletingPathExtension];
            if ([code isEqualToString:@"Base"]) continue;
            NSString *localized = [[NSLocale localeWithLocaleIdentifier:code]
                displayNameForKey:NSLocaleIdentifier value:code] ?: code;
            NSString *current = [[NSLocale currentLocale]
                displayNameForKey:NSLocaleIdentifier value:code] ?: @"";
            [options addObject:@{@"title": localized,
                                 @"detail": [NSString stringWithFormat:
                                     @"%@ - %@", current, code],
                                 @"value": code}];
        }
        LCNPPickerListViewController *vc =
            [[LCNPPickerListViewController alloc]
                initWithStyle:UITableViewStyleInsetGrouped];
        vc.title = @"语言";
        vc.options = options;
        vc.selectedValue =
            LCNPStringFromObject(self.info[@"LCSelectedLanguage"]) ?: @"";
        vc.onPick = ^(NSString *value) {
            BOOL ok = [LCNPEnv
                setAppInfoValue:value.length > 0 ? value : nil
                         forKey:@"LCSelectedLanguage" app:weakSelf.app];
            if (!ok) { [weakSelf writeFailed:nil]; return; }
            [weakSelf notifyChanged];
        };
        [self.navigationController pushViewController:vc animated:YES];
    } else if ([kind isEqualToString:@"orientation"]) {
        [self presentChoiceTitle:@"旋转锁定" options:@[
            @{@"title": @"禁用", @"value": @"0"},
            @{@"title": @"横屏", @"value": @"1"},
            @{@"title": @"竖屏", @"value": @"2"},
        ] selected:[NSString stringWithFormat:@"%ld",
                        (long)[self.info[@"LCOrientationLock"] integerValue]]
          source:cell handler:^(NSString *value) {
            BOOL ok = [LCNPEnv setAppInfoValue:@(value.integerValue)
                                         forKey:@"LCOrientationLock"
                                            app:weakSelf.app];
            if (!ok) { [weakSelf writeFailed:nil]; return; }
            [weakSelf notifyChanged];
        }];
    } else if ([kind isEqualToString:@"forceSign"]) {
        [self forceSign];
    }
}

- (void)pickJITScript {
    self.pickingJITScript = YES;
    UTType *jsType = [UTType typeWithIdentifier:@"com.netscape.javascript-source"]
        ?: UTTypeData;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:@[jsType] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

@end

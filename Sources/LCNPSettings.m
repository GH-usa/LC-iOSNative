// LCNPSettings.m
// LC原生插件（LC-iOSNative）v1
// 模块开关 + 设置/源/模块三页。风格照 iOS 原生（系统设置式分组列表、系统字体、
// SF Symbols），不照抄 LC 界面。全部防御性：读不到 LC 数据给中文空状态，绝不闪退。

#import "LCNPSettings.h"
#import "LCNPDesktop.h"
// PHPicker 是系统相册选择器（进程外），不需要相册用途说明键、不用授权，
// LC 的 Info.plist 缺 NSPhotoLibraryUsageDescription 也不影响。
// PhotosUI 只弱链接（build.sh -weak_framework），这里不 import、不直接
// 引用 PHPicker* 类，全部 NSClassFromString 动态取类：框架缺失/类取不到
// 时只弹中文提示，绝不因强依赖在启动加载 dylib 时就闪退。
#import <objc/message.h>
#import <ImageIO/ImageIO.h>

NSString *const LCNPBadgeCountsChangedNotification =
    @"LCNPBadgeCountsChangedNotification";
static BOOL LCNPVersionIsNewer(NSString *candidate, NSString *current);

static NSString *const LCNPRepoURLString = @"https://github.com/boshao1996/LC-iOSNative";
static NSString *const LCNPReleasesAPIURLString =
    @"https://api.github.com/repos/boshao1996/LC-iOSNative/releases/latest";

#pragma mark - 模块开关

@implementation LCNPSettings

+ (BOOL)boolForKey:(NSString *)key defaultValue:(BOOL)defaultValue {
    @try {
        id value = [[LCNPEnv pluginDefaults]
            objectForKey:[LCNPDefaultsPrefix stringByAppendingString:key]];
        if ([value isKindOfClass:[NSNumber class]]) {
            return [(NSNumber *)value boolValue];
        }
        return defaultValue; // 没存过 = 默认值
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

+ (BOOL)desktopEnabled { return [self boolForKey:@"module.desktop"]; }
+ (BOOL)launchAnimationEnabled { return [self boolForKey:@"module.launchAnimation"]; }
+ (BOOL)closeGestureEnabled { return [self boolForKey:@"module.closeGesture"]; }
+ (BOOL)dockEnabled { return [self boolForKey:@"module.dock"]; }
+ (BOOL)searchEnabled { return [self boolForKey:@"module.search"]; }
// 悬浮球默认关：不打扰，主动开才在应用里出现。
+ (BOOL)floatingBallEnabled {
    return [self boolForKey:@"module.floatingBall" defaultValue:NO];
}

+ (void)setDesktopEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.desktop"]; }
+ (void)setLaunchAnimationEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.launchAnimation"]; }
+ (void)setCloseGestureEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.closeGesture"]; }
+ (void)setDockEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.dock"]; }
+ (void)setSearchEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.search"]; }
+ (void)setFloatingBallEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.floatingBall"]; }

#pragma mark 自定义背景

+ (NSString *)wallpaperDefaultsKey {
    return [LCNPDefaultsPrefix stringByAppendingString:@"wallpaper.imageData"];
}

+ (nullable UIImage *)customWallpaperImage {
    // 调用方在后台队列调这里（桌面 reloadWallpaper）：用 ImageIO
    // 缩略图接口在后台强制解码并限长边 2048，回主线程铺图时
    // 不再触发懒解码。imageWithData: 只建壳、解码拖到显示那一刻。
    @try {
        id data = [[LCNPEnv pluginDefaults] objectForKey:[self wallpaperDefaultsKey]];
        // 长度上限防异常大图在首启解码时内存硬崩（正常存的是压过的 JPEG）。
        if (![data isKindOfClass:[NSData class]] ||
            [(NSData *)data length] == 0 ||
            [(NSData *)data length] > 32 * 1024 * 1024) {
            return nil;
        }
        CGImageSourceRef source =
            CGImageSourceCreateWithData((__bridge CFDataRef)(NSData *)data, NULL);
        if (source == NULL) {
            return nil;
        }
        NSDictionary *options = @{
            (NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (NSString *)kCGImageSourceThumbnailMaxPixelSize: @2048,
            (NSString *)kCGImageSourceShouldCacheImmediately: @YES,
        };
        CGImageRef decoded = CGImageSourceCreateThumbnailAtIndex(
            source, 0, (__bridge CFDictionaryRef)options);
        CFRelease(source);
        if (decoded == NULL) {
            return nil;
        }
        size_t width = CGImageGetWidth(decoded);
        size_t height = CGImageGetHeight(decoded);
        if (width == 0 || height == 0 || width > 4096 || height > 4096) {
            CGImageRelease(decoded);
            return nil;
        }
        UIImage *image = [UIImage imageWithCGImage:decoded
                                             scale:1.0
                                       orientation:UIImageOrientationUp];
        CGImageRelease(decoded);
        return image;
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (BOOL)hasCustomWallpaper {
    @try {
        id data = [[LCNPEnv pluginDefaults] objectForKey:[self wallpaperDefaultsKey]];
        return [data isKindOfClass:[NSData class]] && [(NSData *)data length] > 0;
    } @catch (NSException *exception) {
        return NO;
    }
}

+ (BOOL)setCustomWallpaperImage:(UIImage *)image {
    @try {
        if (image == nil || image.size.width <= 0 || image.size.height <= 0) {
            return NO;
        }
        // 长边压到 2048 再存 JPEG：桌面铺满足够清晰，defaults 不塞原图大文件。
        UIImage *stored = image;
        CGFloat longest = MAX(image.size.width, image.size.height);
        if (longest > 2048.0) {
            CGFloat scale = 2048.0 / longest;
            CGSize target = CGSizeMake(image.size.width * scale,
                                       image.size.height * scale);
            UIGraphicsImageRendererFormat *format =
                [UIGraphicsImageRendererFormat defaultFormat];
            format.scale = 1.0;
            UIGraphicsImageRenderer *renderer =
                [[UIGraphicsImageRenderer alloc] initWithSize:target format:format];
            stored = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                [image drawInRect:CGRectMake(0.0, 0.0, target.width, target.height)];
            }];
        }
        NSData *data = UIImageJPEGRepresentation(stored, 0.85);
        if (data.length == 0) {
            return NO;
        }
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setObject:data forKey:[self wallpaperDefaultsKey]];
        [defaults synchronize];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

+ (void)clearCustomWallpaper {
    @try {
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults removeObjectForKey:[self wallpaperDefaultsKey]];
        [defaults synchronize];
    } @catch (NSException *exception) {
        // 清不掉也不崩，桌面下次仍读旧图。
    }
}

#pragma mark 更新角标（源可更新替代，LC 不存客体通知角标）

static NSMutableDictionary<NSString *, NSString *> *LCNPSourceVersionByBundleID;
static NSMutableArray<NSDictionary *> *LCNPInstalledBadgeSnapshot;
static NSMutableDictionary<NSString *, NSNumber *> *LCNPBadgeCounts;

+ (void)recomputeBadges {
    @try {
        if (LCNPBadgeCounts == nil) {
            LCNPBadgeCounts = [NSMutableDictionary dictionary];
        }
        [LCNPBadgeCounts removeAllObjects];
        for (id rawInstalled in LCNPInstalledBadgeSnapshot ?: @[]) {
            if (![rawInstalled isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            NSDictionary *installed = (NSDictionary *)rawInstalled;
            NSString *bundleID = [installed[@"bundleID"]
                isKindOfClass:[NSString class]] ? installed[@"bundleID"] : nil;
            NSString *folderName = [installed[@"folderName"]
                isKindOfClass:[NSString class]] ? installed[@"folderName"] : nil;
            NSString *version = [installed[@"version"]
                isKindOfClass:[NSString class]] ? installed[@"version"] : nil;
            NSString *sourceVersion = bundleID.length > 0
                ? LCNPSourceVersionByBundleID[bundleID] : nil;
            if (folderName.length > 0 && sourceVersion.length > 0 &&
                version.length > 0 &&
                LCNPVersionIsNewer(sourceVersion, version)) {
                LCNPBadgeCounts[folderName] = @1;
            }
        }
        [[NSNotificationCenter defaultCenter]
            postNotificationName:LCNPBadgeCountsChangedNotification
                          object:nil];
    } @catch (NSException *exception) {
        // 角标重算异常不崩，保留旧角标下次再算。
    }
}

+ (void)noteInstalledAppsForBadges:(NSArray<LCNPAppModel *> *)apps {
    @try {
        LCNPInstalledBadgeSnapshot = [NSMutableArray array];
        for (id rawApp in [apps isKindOfClass:[NSArray class]] ? apps : @[]) {
            if (![rawApp isKindOfClass:[LCNPAppModel class]]) {
                continue;
            }
            LCNPAppModel *app = (LCNPAppModel *)rawApp;
            [LCNPInstalledBadgeSnapshot addObject:@{
                @"folderName": [app.folderName isKindOfClass:[NSString class]]
                    ? app.folderName : @"",
                @"bundleID": [app.bundleId isKindOfClass:[NSString class]]
                    ? app.bundleId : @"",
                @"version": [app.versionString isKindOfClass:[NSString class]]
                    ? app.versionString : @"",
            }];
        }
        [self recomputeBadges];
    } @catch (NSException *exception) {
    }
}

+ (void)resetSourceVersionsForBadges {
    @try {
        LCNPSourceVersionByBundleID = [NSMutableDictionary dictionary];
        [self recomputeBadges];
    } @catch (NSException *exception) {
    }
}

+ (void)noteSourceAppsForBadges:(NSArray<NSDictionary *> *)apps {
    @try {
        if (LCNPSourceVersionByBundleID == nil) {
            LCNPSourceVersionByBundleID = [NSMutableDictionary dictionary];
        }
        for (NSDictionary *app in apps ?: @[]) {
            NSString *bundleID = app[@"bundleID"];
            NSString *version = app[@"version"];
            if (![bundleID isKindOfClass:[NSString class]] ||
                ![version isKindOfClass:[NSString class]] ||
                bundleID.length == 0 || version.length == 0) {
                continue;
            }
            NSString *existing = LCNPSourceVersionByBundleID[bundleID];
            if (existing == nil || LCNPVersionIsNewer(version, existing)) {
                LCNPSourceVersionByBundleID[bundleID] = version;
            }
        }
        [self recomputeBadges];
    } @catch (NSException *exception) {
    }
}

+ (NSInteger)badgeCountForAppFolderName:(NSString *)folderName {
    @try {
        return folderName.length > 0
            ? [LCNPBadgeCounts[folderName] integerValue] : 0;
    } @catch (NSException *exception) {
        return 0;
    }
}

+ (NSInteger)totalUpdateBadgeCount {
    @try {
        NSInteger total = 0;
        for (NSNumber *count in LCNPBadgeCounts.allValues) {
            total += count.integerValue;
        }
        return total;
    } @catch (NSException *exception) {
        return 0;
    }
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
        if (@available(iOS 13.0, *)) {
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
        cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } @catch (NSException *exception) {
        cell.textLabel.text = title;
        cell.detailTextLabel.text = subtitle;
        cell.imageView.image = image;
    }
}

/// 大标题页眉（页面是子 VC、没有导航栏，用 tableHeaderView 还原 iOS 大标题排版）。
static UIView *LCNPPageHeaderView(NSString *title, NSString *subtitle) {
    CGFloat width = [UIScreen mainScreen].bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, width,
                                                              subtitle.length > 0 ? 86.0 : 62.0)];
    header.backgroundColor = [UIColor clearColor];
    UILabel *titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(
        20.0, 14.0, width - 40.0, 40.0)];
    titleLabel.text = title;
    titleLabel.font = [UIFont systemFontOfSize:34.0 weight:UIFontWeightBold];
    titleLabel.textColor = [UIColor labelColor];
    [header addSubview:titleLabel];
    if (subtitle.length > 0) {
        UILabel *subtitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(
            20.0, 56.0, width - 40.0, 20.0)];
        subtitleLabel.text = subtitle;
        subtitleLabel.font = [UIFont systemFontOfSize:15.0];
        subtitleLabel.textColor = [UIColor secondaryLabelColor];
        [header addSubview:subtitleLabel];
    }
    return header;
}

/// 三页统一的原生列表外观：系统分组背景、内嵌分组、分隔线对齐文字。
static void LCNPApplyNativeTableStyle(UITableViewController *controller,
                                      NSString *title, NSString *subtitle) {
    controller.title = title;
    controller.tableView.backgroundColor =
        [UIColor systemGroupedBackgroundColor];
    controller.tableView.separatorInset = UIEdgeInsetsMake(0.0, 57.0, 0.0, 0.0);
    controller.tableView.rowHeight = UITableViewAutomaticDimension;
    controller.tableView.estimatedRowHeight = 52.0;
    controller.tableView.tableHeaderView =
        LCNPPageHeaderView(title, subtitle);
    controller.tableView.sectionHeaderTopPadding = 18.0;
}


/// 版本号比较：按数字段逐段比，单段也行（当前 v1：tag "v1"/"1" 不算新、"v2" 算新、
/// "1.0" 与 "1" 相等）。解析不了按不新处理。
static BOOL LCNPVersionIsNewer(NSString *candidate, NSString *current) {
    @try {
        NSString *cleaned = [candidate stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if ([cleaned hasPrefix:@"v"] || [cleaned hasPrefix:@"V"]) {
            cleaned = [cleaned substringFromIndex:1];
        }
        NSArray<NSString *> *left = [cleaned componentsSeparatedByString:@"."];
        NSArray<NSString *> *right = [current componentsSeparatedByString:@"."];
        NSUInteger count = MAX(left.count, right.count);
        for (NSUInteger index = 0; index < count; index++) {
            NSInteger leftValue = index < left.count ? left[index].integerValue : 0;
            NSInteger rightValue = index < right.count ? right[index].integerValue : 0;
            if (leftValue != rightValue) {
                return leftValue > rightValue;
            }
        }
        return NO;
    } @catch (NSException *exception) {
        return NO;
    }
}

#pragma mark - 设置页

@interface LCNPSettingsViewController ()
@property (nonatomic, assign) BOOL checkingUpdate;
@end

@implementation LCNPSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    LCNPApplyNativeTableStyle(self, @"设置", @"LC原生插件");
}

- (void)lcnp_refreshPage {
    [self.tableView reloadData];
}

#pragma mark 数据

- (NSArray<NSDictionary *> *)switchRows {
    return @[
        @{@"title": @"桌面", @"detail": @"关掉后回 LC 原生界面，点浮动「桌面」按钮可临时回来改",
          @"key": @"desktop", @"symbol": @"square.grid.2x2.fill",
          @"color": [UIColor systemBlueColor]},
        @{@"title": @"进应用动画", @"detail": @"点图标放大进入应用；关掉直接打开",
          @"key": @"launchAnimation", @"symbol": @"arrow.up.left.and.arrow.down.right",
          @"color": [UIColor systemPurpleColor]},
        @{@"title": @"关闭手势", @"detail": @"多任务/经典模式底部上滑回桌面",
          @"key": @"closeGesture", @"symbol": @"hand.draw.fill",
          @"color": [UIColor systemOrangeColor]},
        @{@"title": @"Dock", @"detail": @"桌面底部玻璃 Dock", @"key": @"dock",
          @"symbol": @"dock.rectangle", @"color": [UIColor systemTealColor]},
        @{@"title": @"搜索", @"detail": @"桌面搜索入口", @"key": @"search",
          @"symbol": @"magnifyingglass", @"color": [UIColor systemGrayColor]},
        @{@"title": @"悬浮球", @"detail": @"进应用后显示玻璃圆球，点按回桌面；可拖动贴边，桌面上不显示",
          @"key": @"floatingBall", @"symbol": @"circle.circle.fill",
          @"color": [UIColor systemCyanColor]},
    ];
}

- (BOOL)valueForSwitchKey:(NSString *)key {
    if ([key isEqualToString:@"desktop"]) return [LCNPSettings desktopEnabled];
    if ([key isEqualToString:@"launchAnimation"]) return [LCNPSettings launchAnimationEnabled];
    if ([key isEqualToString:@"closeGesture"]) return [LCNPSettings closeGestureEnabled];
    if ([key isEqualToString:@"dock"]) return [LCNPSettings dockEnabled];
    if ([key isEqualToString:@"floatingBall"]) return [LCNPSettings floatingBallEnabled];
    return [LCNPSettings searchEnabled];
}

- (void)handleSwitch:(UISwitch *)sender {
    @try {
        NSString *key = [self switchRows][sender.tag][@"key"];
        BOOL enabled = sender.isOn;
        if ([key isEqualToString:@"desktop"]) {
            [LCNPSettings setDesktopEnabled:enabled];
        } else if ([key isEqualToString:@"launchAnimation"]) {
            [LCNPSettings setLaunchAnimationEnabled:enabled];
        } else if ([key isEqualToString:@"closeGesture"]) {
            [LCNPSettings setCloseGestureEnabled:enabled];
        } else if ([key isEqualToString:@"dock"]) {
            [LCNPSettings setDockEnabled:enabled];
        } else if ([key isEqualToString:@"search"]) {
            [LCNPSettings setSearchEnabled:enabled];
        } else if ([key isEqualToString:@"floatingBall"]) {
            [LCNPSettings setFloatingBallEnabled:enabled];
        }
        // 即时生效：桌面/Dock/搜索马上刷新，悬浮球马上显隐（宿主即时同步，
        // 经典客体靠轮询在 0.8 秒内跟上）；关闭手势由客体轮询下一轮拾取。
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
    if (section == 0) return @"模块开关";
    if (section == 1) return @"外观";
    if (section == 2) return @"更新";
    return @"关于";
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"开关即时生效；经典模式里已打开应用的关闭手势下次进应用生效。";
    }
    if (section == 1) {
        return @"从相册选图设为桌面背景，立即生效；源/模块/设置页保持系统列表背景。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return (NSInteger)[self switchRows].count;
    if (section == 1) return 2;
    if (section == 2) return 3;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = LCNPCell(tableView, @"LCNPSettingsCell",
                                     UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    if (indexPath.section == 0) {
        NSDictionary *row = [self switchRows][indexPath.row];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(row[@"symbol"], row[@"color"]),
            row[@"title"], row[@"detail"]);
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        toggle.tag = indexPath.row;
        toggle.on = [self valueForSwitchKey:row[@"key"]];
        [toggle addTarget:self
                   action:@selector(handleSwitch:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return cell;
    }
    if (indexPath.section == 1) {
        BOOL hasWallpaper = [LCNPSettings hasCustomWallpaper];
        if (indexPath.row == 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"photo.fill",
                                      [UIColor systemPinkColor]),
                @"自定义背景",
                hasWallpaper ? @"已设置自定义背景，点按换一张"
                             : @"当前默认渐变，点按从相册选图");
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"arrow.counterclockwise",
                                      [UIColor systemGrayColor]),
                @"恢复默认背景",
                hasWallpaper ? @"去掉自定义背景，回到默认渐变"
                             : @"当前已是默认背景");
            cell.selectionStyle = hasWallpaper
                ? UITableViewCellSelectionStyleDefault
                : UITableViewCellSelectionStyleNone;
        }
        return cell;
    }
    if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"info.circle.fill",
                                      [UIColor systemBlueColor]),
                @"当前版本",
                [NSString stringWithFormat:@"LC-iOSNative v%@", LCNPVersion]);
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 1) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"arrow.down.circle.fill",
                                      [UIColor systemGreenColor]),
                self.checkingUpdate ? @"正在检查更新…" : @"检查 LC-iOSNative 更新",
                @"从 GitHub Releases 查新版");
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            if (self.checkingUpdate) {
                UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
                    initWithActivityIndicatorStyle:
                        UIActivityIndicatorViewStyleMedium];
                [spinner startAnimating];
                cell.accessoryView = spinner;
                cell.accessoryType = UITableViewCellAccessoryNone;
            }
        } else {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"link", [UIColor systemIndigoColor]),
                @"仓库地址（点按复制）", LCNPRepoURLString);
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        }
    } else {
        if (indexPath.row == 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"arrow.uturn.backward.circle.fill",
                                      [UIColor systemOrangeColor]),
                @"回 LC 原生界面", @"隐藏桌面，点浮动「桌面」按钮回来");
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"app.fill", [UIColor systemBlueColor]),
                LCNPDisplayName,
                [NSString stringWithFormat:@"版本 v%@ · 桌面 / 进应用 / 关闭应用",
                                           LCNPVersion]);
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    @try {
        if (indexPath.section == 1 && indexPath.row == 0) {
            [self pickCustomWallpaper];
        } else if (indexPath.section == 1 && indexPath.row == 1) {
            if ([LCNPSettings hasCustomWallpaper]) {
                [LCNPSettings clearCustomWallpaper];
                [[LCNPDesktopManager sharedManager] applyCustomWallpaper];
                [self.tableView reloadData];
                LCNPShowAlert(self, @"已恢复", @"桌面已恢复默认背景。");
            }
        } else if (indexPath.section == 2 && indexPath.row == 1) {
            [self checkForUpdate];
        } else if (indexPath.section == 2 && indexPath.row == 2) {
            [UIPasteboard generalPasteboard].string = LCNPRepoURLString;
            LCNPShowAlert(self, @"已复制", @"仓库地址已复制到剪贴板。");
        } else if (indexPath.section == 3 && indexPath.row == 0) {
            [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
        }
    } @catch (NSException *exception) {
        // 点按异常不崩。
    }
}

#pragma mark 自定义背景选图

- (void)pickCustomWallpaper {
    @try {
        if (self.presentedViewController != nil) {
            return;
        }
        // PHPicker 进程外选图：免相册权限、不需要用途说明键。
        // 动态取类（弱链接）：取不到给中文提示，不崩、不改背景。
        Class pickerClass = NSClassFromString(@"PHPickerViewController");
        Class configurationClass =
            NSClassFromString(@"PHPickerConfiguration");
        Class filterClass = NSClassFromString(@"PHPickerFilter");
        if (pickerClass == Nil || configurationClass == Nil ||
            filterClass == Nil) {
            LCNPShowAlert(self, @"打不开相册",
                          @"这台设备打不开相册选择器，桌面背景未更改。");
            return;
        }
        id configuration = [[configurationClass alloc] init];
        id filter = ((id (*)(id, SEL))objc_msgSend)(
            filterClass, @selector(imagesFilter));
        if (configuration == nil || filter == nil) {
            LCNPShowAlert(self, @"打不开相册",
                          @"相册选择器准备失败，桌面背景未更改，请重试。");
            return;
        }
        [configuration setValue:filter forKey:@"filter"];
        [configuration setValue:@1 forKey:@"selectionLimit"];
        id picker = ((id (*)(id, SEL, id))objc_msgSend)(
            [pickerClass alloc], @selector(initWithConfiguration:),
            configuration);
        if (![picker isKindOfClass:[UIViewController class]]) {
            LCNPShowAlert(self, @"打不开相册",
                          @"相册选择器打开失败，桌面背景未更改，请重试。");
            return;
        }
        [picker setValue:self forKey:@"delegate"];
        [self presentViewController:(UIViewController *)picker
                           animated:YES
                         completion:nil];
    } @catch (NSException *exception) {
        LCNPShowAlert(self, @"打不开相册", @"相册选择器打开失败，请重试。");
    }
}

// PHPickerViewControllerDelegate 回调（不声明协议、不引用 PHPicker 类型，
// 选择器靠动态类在运行时对上）。
- (void)picker:(id)picker
didFinishPicking:(NSArray *)results {
    __weak typeof(self) weakSelf = self;
    UIViewController *pickerViewController =
        [picker isKindOfClass:[UIViewController class]]
            ? (UIViewController *)picker : nil;
    if (pickerViewController == nil) {
        LCNPShowAlert(self, @"选图失败", @"选图出错，桌面背景未更改。");
        return;
    }
    [pickerViewController dismissViewControllerAnimated:YES completion:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        @try {
            id result = results.firstObject;
            if (result == nil) {
                LCNPShowAlert(strongSelf, @"已取消", @"没有选图，桌面背景未更改。");
                return;
            }
            id providerValue = LCNPValueForKeySafe(result, @"itemProvider");
            NSItemProvider *provider =
                [providerValue isKindOfClass:[NSItemProvider class]]
                    ? (NSItemProvider *)providerValue : nil;
            if (![provider canLoadObjectOfClass:[UIImage class]]) {
                LCNPShowAlert(strongSelf, @"选图失败",
                              @"这张图读不出来，换一张试试。");
                return;
            }
            [provider loadObjectOfClass:[UIImage class]
                      completionHandler:^(id<NSItemProviderReading> object,
                                          NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) innerSelf = weakSelf;
                    if (innerSelf == nil) {
                        return;
                    }
                    @try {
                        UIImage *image =
                            [object isKindOfClass:[UIImage class]]
                                ? (UIImage *)object : nil;
                        if (error != nil || image == nil ||
                            ![LCNPSettings setCustomWallpaperImage:image]) {
                            LCNPShowAlert(innerSelf, @"设置失败",
                                          @"背景图保存失败，桌面未更改，换一张试试。");
                            return;
                        }
                        [[LCNPDesktopManager sharedManager] applyCustomWallpaper];
                        [innerSelf.tableView reloadData];
                        LCNPShowAlert(innerSelf, @"已设置",
                                      @"桌面背景已换好，切回桌面页就能看到。");
                    } @catch (NSException *exception) {
                        LCNPShowAlert(innerSelf, @"设置失败",
                                      @"背景图保存失败，桌面未更改。");
                    }
                });
            }];
        } @catch (NSException *exception) {
            LCNPShowAlert(strongSelf, @"选图失败", @"选图出错，桌面背景未更改。");
        }
    }];
}

#pragma mark 检查更新

- (void)checkForUpdate {
    if (self.checkingUpdate) {
        return;
    }
    self.checkingUpdate = YES;
    [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    void (^finish)(NSString *, NSString *, NSString *) =
        ^(NSString *title, NSString *message, NSString *downloadURL) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) {
                return;
            }
            strongSelf.checkingUpdate = NO;
            [strongSelf.tableView reloadData];
            if (strongSelf.presentedViewController != nil) {
                return;
            }
            UIAlertController *alert = [UIAlertController
                alertControllerWithTitle:title
                                 message:message
                          preferredStyle:UIAlertControllerStyleAlert];
            if (downloadURL.length > 0) {
                [alert addAction:[UIAlertAction
                    actionWithTitle:@"打开下载页"
                              style:UIAlertActionStyleDefault
                            handler:^(UIAlertAction *action) {
                    NSURL *url = [NSURL URLWithString:downloadURL];
                    if (url != nil) {
                        [[UIApplication sharedApplication] openURL:url
                                                           options:@{}
                                                 completionHandler:nil];
                    }
                }]];
                [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                                          style:UIAlertActionStyleCancel
                                                        handler:nil]];
            } else {
                [alert addAction:[UIAlertAction actionWithTitle:@"好"
                                                          style:UIAlertActionStyleDefault
                                                        handler:nil]];
            }
            [strongSelf presentViewController:alert animated:YES completion:nil];
        });
    };
    @try {
        NSURL *url = [NSURL URLWithString:LCNPReleasesAPIURLString];
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        request.timeoutInterval = 15.0;
        [request setValue:@"application/vnd.github+json"
       forHTTPHeaderField:@"Accept"];
        NSURLSessionDataTask *task = [[NSURLSession sharedSession]
            dataTaskWithRequest:request
              completionHandler:^(NSData *data, NSURLResponse *response,
                                  NSError *error) {
            @try {
                if (error != nil || data == nil) {
                    finish(@"检查更新失败",
                           @"网络连不上 GitHub，请检查网络或代理后重试。", nil);
                    return;
                }
                NSInteger status = [(NSHTTPURLResponse *)response statusCode];
                if (status == 404) {
                    finish(@"暂无发布",
                           [NSString stringWithFormat:
                               @"仓库还没有发布版本，当前 v%@ 已是最新。",
                               LCNPVersion], nil);
                    return;
                }
                if (status != 200) {
                    finish(@"检查更新失败",
                           [NSString stringWithFormat:
                               @"GitHub 返回了 %ld，请稍后再试。", (long)status],
                           nil);
                    return;
                }
                id json = [NSJSONSerialization JSONObjectWithData:data
                                                          options:0
                                                            error:NULL];
                if (![json isKindOfClass:[NSDictionary class]]) {
                    finish(@"检查更新失败", @"更新信息读不懂，请稍后再试。", nil);
                    return;
                }
                NSDictionary *release = (NSDictionary *)json;
                NSString *tag = LCNPStringFromObject(release[@"tag_name"]) ?: @"";
                NSString *body = LCNPStringFromObject(release[@"body"]) ?: @"";
                NSString *pageURL = LCNPStringFromObject(release[@"html_url"])
                    ?: [LCNPRepoURLString stringByAppendingString:@"/releases"];
                if (tag.length == 0 || !LCNPVersionIsNewer(tag, LCNPVersion)) {
                    finish(@"已是最新",
                           [NSString stringWithFormat:@"当前 v%@ 已是最新版本。",
                                                      LCNPVersion], nil);
                    return;
                }
                NSString *notes = body.length > 500
                    ? [[body substringToIndex:500] stringByAppendingString:@"…"]
                    : body;
                finish([NSString stringWithFormat:@"发现新版 %@", tag],
                       notes.length > 0 ? notes : @"有新版本可以下载。",
                       pageURL);
            } @catch (NSException *exception) {
                finish(@"检查更新失败", @"检查更新时出错，请稍后再试。", nil);
            }
        }];
        [task resume];
    } @catch (NSException *exception) {
        finish(@"检查更新失败", @"检查更新时出错，请稍后再试。", nil);
    }
}

@end

#pragma mark - 源页

#pragma mark 源存储读取（多处多类型兜底）

/// 把一个存储值里能认出的源地址都收集出来：字符串数组 / URL 数组 /
/// 单个字符串（换行或分号分隔）/ Data（plist、JSON 或纯文本）/
/// 字典（url/sourceURL/link 键）。认不出就跳过，绝不崩。
static void LCNPCollectSourceURLStrings(id value,
                                        NSMutableArray<NSString *> *output,
                                        NSInteger depth) {
    if (value == nil || depth > 4) {
        return;
    }
    @try {
        if ([value isKindOfClass:[NSString class]]) {
            NSString *text = [(NSString *)value
                stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (text.length == 0) {
                return;
            }
            // 单个字符串里塞了多个地址（换行/分号分隔）时拆开。
            if ([text containsString:@"\n"] || [text containsString:@";"]) {
                for (NSString *part in [text
                         componentsSeparatedByCharactersInSet:
                             [NSCharacterSet characterSetWithCharactersInString:
                                                 @"\n;"]]) {
                    LCNPCollectSourceURLStrings(part, output, depth + 1);
                }
                return;
            }
            if (![output containsObject:text]) {
                [output addObject:text];
            }
        } else if ([value isKindOfClass:[NSURL class]]) {
            LCNPCollectSourceURLStrings([(NSURL *)value absoluteString],
                                        output, depth + 1);
        } else if ([value isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)value) {
                LCNPCollectSourceURLStrings(item, output, depth + 1);
            }
        } else if ([value isKindOfClass:[NSDictionary class]]) {
            NSDictionary *dict = (NSDictionary *)value;
            for (NSString *key in @[@"url", @"URL", @"sourceURL",
                                    @"sourceUrl", @"link", @"address"]) {
                if (dict[key] != nil) {
                    LCNPCollectSourceURLStrings(dict[key], output, depth + 1);
                    return;
                }
            }
        } else if ([value isKindOfClass:[NSData class]]) {
            NSData *data = (NSData *)value;
            id plist = [NSPropertyListSerialization
                propertyListWithData:data
                             options:NSPropertyListImmutable
                              format:NULL
                               error:NULL];
            if (plist != nil) {
                LCNPCollectSourceURLStrings(plist, output, depth + 1);
                return;
            }
            id json = [NSJSONSerialization JSONObjectWithData:data
                                                      options:0
                                                        error:NULL];
            if (json != nil) {
                LCNPCollectSourceURLStrings(json, output, depth + 1);
                return;
            }
            NSString *text = [[NSString alloc] initWithData:data
                                                   encoding:NSUTF8StringEncoding];
            LCNPCollectSourceURLStrings(text, output, depth + 1);
        }
    } @catch (NSException *exception) {
        // 单个值认不出跳过，不影响其他源。
    }
}

/// 规范化源地址：没写协议补 https，本地路径转 file 地址；拼不出返回 nil。
static NSString *LCNPNormalizedSourceURLString(NSString *raw) {
    NSString *text = [raw stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length == 0) {
        return nil;
    }
    if ([text hasPrefix:@"/"]) {
        return [NSURL fileURLWithPath:text].absoluteString;
    }
    if (![text containsString:@"://"]) {
        text = [@"https://" stringByAppendingString:text];
    }
    NSURL *url = [NSURL URLWithString:text];
    if (url == nil || (url.host.length == 0 && !url.isFileURL)) {
        return nil;
    }
    return url.absoluteString;
}

/// 内置默认源（Jonny 源），始终置顶，与用户已添加源合并去重。
static NSString *const LCNPBuiltInSourceURLString =
    @"https://raw.githubusercontent.com/Jonny-Zhou/Source/release/apps.json";

/// 读 LC 已添加的源：lc-src 核实 LCAltStoreSourceURLs 存在
/// standardUserDefaults、值是字符串数组；vaeann 二合一无证据不同。
/// 为防版本差异，standard + 插件 defaults（应用组）+ 显式应用组 suite +
/// LCUtils appGroupUserDefault 四处都读、去重合并。
static NSArray<NSString *> *LCNPStoredSourceURLStrings(void) {
    NSMutableArray<NSString *> *collected = [NSMutableArray array];
    NSMutableArray<NSUserDefaults *> *candidates = [NSMutableArray array];
    @try {
        [candidates addObject:[NSUserDefaults standardUserDefaults]];
        NSUserDefaults *plugin = [LCNPEnv pluginDefaults];
        if (plugin != nil && ![candidates containsObject:plugin]) {
            [candidates addObject:plugin];
        }
        // 显式应用组 suite（LCSharedUtils appGroupID）。
        NSString *groupID = LCNPStringFromObject(
            LCNPCallObjectClassMethod(@"LCSharedUtils", @"appGroupID"));
        if (groupID.length > 0) {
            NSUserDefaults *suite =
                [[NSUserDefaults alloc] initWithSuiteName:groupID];
            if (suite != nil && ![candidates containsObject:suite]) {
                [candidates addObject:suite];
            }
        }
        // LCUtils appGroupUserDefault（若该版本有这个入口）。
        id lcDefaults = LCNPCallObjectClassMethod(@"LCUtils",
                                                  @"appGroupUserDefault");
        if ([lcDefaults isKindOfClass:[NSUserDefaults class]] &&
            ![candidates containsObject:(NSUserDefaults *)lcDefaults]) {
            [candidates addObject:(NSUserDefaults *)lcDefaults];
        }
        for (NSUserDefaults *defaults in candidates) {
            LCNPCollectSourceURLStrings(
                [defaults objectForKey:@"LCAltStoreSourceURLs"], collected, 0);
        }
    } @catch (NSException *exception) {
        // 读不到按没源处理，页面给具体提示。
    }
    NSMutableArray<NSString *> *normalized =
        [NSMutableArray arrayWithObject:LCNPBuiltInSourceURLString];
    for (NSString *raw in collected) {
        NSString *url = LCNPNormalizedSourceURLString(raw);
        if (url.length > 0 && ![normalized containsObject:url]) {
            [normalized addObject:url];
        }
    }
    return normalized;
}

#pragma mark 源 JSON 拉取与解析

static NSString *LCNPFirstString(NSDictionary *dict, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        NSString *value = LCNPStringFromObject(dict[key]);
        if (value.length > 0) {
            return value;
        }
    }
    return @"";
}

/// 相对地址按源地址补全；已是完整地址原样返回。
static NSString *LCNPAbsoluteURLString(NSString *value, NSURL *baseURL) {
    if (value.length == 0) {
        return @"";
    }
    NSURL *url = [NSURL URLWithString:value relativeToURL:baseURL];
    return url.absoluteString ?: value;
}

/// 解析源 JSON（AltStore 格式及常见变体）。成功返回
/// @{name, iconURL, apps:[{name,version,subtitle,downloadURL,iconURL}]}；
/// 失败返回 nil 并在 errorMessage 给中文原因。
static NSDictionary *LCNPParseSourceJSON(NSData *data, NSURL *sourceURL,
                                         NSString **errorMessage) {
    NSError *jsonError = nil;
    id json = [NSJSONSerialization JSONObjectWithData:data
                                              options:0
                                                error:&jsonError];
    if (json == nil) {
        if (errorMessage != NULL) {
            *errorMessage = @"源返回的不是 JSON（可能被代理/网关拦了，"
                            @"或地址指向网页不是源文件）";
        }
        return nil;
    }
    NSDictionary *root = nil;
    NSArray *rawApps = nil;
    if ([json isKindOfClass:[NSArray class]]) {
        rawApps = (NSArray *)json;
        root = @{};
    } else if ([json isKindOfClass:[NSDictionary class]]) {
        root = (NSDictionary *)json;
        for (NSString *key in @[@"apps", @"results", @"list", @"items"]) {
            if ([root[key] isKindOfClass:[NSArray class]]) {
                rawApps = root[key];
                break;
            }
        }
        if (rawApps == nil && [root[@"data"] isKindOfClass:[NSDictionary class]]) {
            NSDictionary *nested = root[@"data"];
            for (NSString *key in @[@"apps", @"results", @"list", @"items"]) {
                if ([nested[key] isKindOfClass:[NSArray class]]) {
                    rawApps = nested[key];
                    break;
                }
            }
            if (rawApps != nil && root[@"name"] == nil) {
                root = nested;
            }
        }
        if (rawApps == nil && [root[@"data"] isKindOfClass:[NSArray class]]) {
            rawApps = root[@"data"];
        }
    }
    if (rawApps == nil) {
        if (errorMessage != NULL) {
            *errorMessage = @"源格式不对：没找到 apps 应用数组";
        }
        return nil;
    }
    NSMutableArray<NSDictionary *> *apps = [NSMutableArray array];
    for (id rawApp in rawApps) {
        if (![rawApp isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSDictionary *appDict = (NSDictionary *)rawApp;
        NSString *name = LCNPFirstString(appDict,
            @[@"name", @"title", @"appName"]);
        NSString *version = LCNPFirstString(appDict,
            @[@"version", @"appVersion", @"latestVersion"]);
        NSString *downloadURL = LCNPFirstString(appDict,
            @[@"downloadURL", @"downloadUrl", @"url", @"ipaURL",
              @"ipaUrl", @"link"]);
        NSString *subtitle = LCNPFirstString(appDict,
            @[@"subtitle", @"description", @"developerName",
              @"localizedDescription"]);
        NSString *iconURL = LCNPFirstString(appDict,
            @[@"iconURL", @"iconUrl", @"icon"]);
        NSString *bundleID = LCNPFirstString(appDict,
            @[@"bundleIdentifier", @"bundleId", @"bundleID"]);
        id versions = appDict[@"versions"];
        if ([versions isKindOfClass:[NSArray class]] &&
            [(NSArray *)versions count] > 0) {
            id first = [(NSArray *)versions firstObject];
            if ([first isKindOfClass:[NSDictionary class]]) {
                NSDictionary *versionDict = (NSDictionary *)first;
                if (version.length == 0) {
                    version = LCNPFirstString(versionDict,
                        @[@"version", @"buildNumber", @"buildVersion"]);
                }
                if (downloadURL.length == 0) {
                    downloadURL = LCNPFirstString(versionDict,
                        @[@"downloadURL", @"downloadUrl", @"url",
                          @"ipaURL", @"ipaUrl", @"link"]);
                }
            }
        }
        [apps addObject:@{
            @"name": name.length > 0 ? name : @"未命名应用",
            @"version": version,
            @"subtitle": subtitle,
            @"downloadURL": LCNPAbsoluteURLString(downloadURL, sourceURL),
            @"iconURL": LCNPAbsoluteURLString(iconURL, sourceURL),
            @"bundleID": bundleID,
        }];
    }
    return @{
        @"name": LCNPFirstString(root, @[@"name", @"title"]),
        @"iconURL": LCNPAbsoluteURLString(
            LCNPFirstString(root, @[@"iconURL", @"iconUrl", @"icon"]),
            sourceURL),
        @"apps": apps,
    };
}

/// 拉一个源：带 UA/Accept、跟随重定向（NSURLSession 默认）、查 HTTP 状态。
/// completion 在主线程回调，成功给解析结果，失败给中文原因。
static void LCNPFetchSource(NSString *urlString,
    void (^completion)(NSDictionary *parsed, NSString *errorMessage)) {
    NSURL *url = [NSURL URLWithString:urlString];
    if (url == nil) {
        completion(nil, @"源地址读不懂，请回 LC 原生源页检查");
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 20.0;
    [request setValue:[NSString stringWithFormat:
                           @"LiveContainer LC-iOSNative/%@ (iOS; AltStore source)",
                           LCNPVersion]
        forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"application/json, text/plain, */*"
        forHTTPHeaderField:@"Accept"];
    NSURLSessionDataTask *task = [[NSURLSession sharedSession]
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response,
                              NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                if (error != nil) {
                    completion(nil, [NSString stringWithFormat:
                        @"网络失败（%ld）：%@，检查网络或代理后重试",
                        (long)error.code,
                        error.localizedDescription ?: @"连不上这个源"]);
                    return;
                }
                if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
                    NSInteger status = [(NSHTTPURLResponse *)response statusCode];
                    if (status < 200 || status > 299) {
                        completion(nil, [NSString stringWithFormat:
                            @"源服务器返回 HTTP %ld，地址可能失效或被拦",
                            (long)status]);
                        return;
                    }
                }
                if (data.length == 0) {
                    completion(nil, @"源返回了空内容");
                    return;
                }
                NSString *parseError = nil;
                NSDictionary *parsed = LCNPParseSourceJSON(data, url,
                                                           &parseError);
                if (parsed == nil) {
                    completion(nil, parseError ?: @"源格式不对");
                    return;
                }
                completion(parsed, nil);
            } @catch (NSException *exception) {
                completion(nil, @"读源时出错，请稍后再试");
            }
        });
    }];
    [task resume];
}

@interface LCNPSourcesViewController ()
@property (nonatomic, strong) NSArray<NSString *> *sourceURLs;
/// url -> @{name, count, error, iconURL}，预取后填，列表行直接显示。
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *sourceMeta;
@property (nonatomic, copy) NSString *openedSourceURL;
@property (nonatomic, copy) NSString *openedSourceName;
@property (nonatomic, strong) NSArray<NSDictionary *> *openedApps;
@property (nonatomic, assign) BOOL loadingApps;
@property (nonatomic, copy) NSString *loadError;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *iconCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *iconLoading;
@property (nonatomic, assign) NSUInteger prefetchToken;
- (void)reloadSources;
- (void)openSourceAtURL:(NSString *)urlString;
- (void)confirmInstallApp:(NSDictionary *)app;
@end

@implementation LCNPSourcesViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    LCNPApplyNativeTableStyle(self, @"源", @"内置源与 LC 已添加的软件源");
    self.sourceMeta = [NSMutableDictionary dictionary];
    self.iconCache = [NSMutableDictionary dictionary];
    self.iconLoading = [NSMutableSet set];
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self
                action:@selector(handlePullRefresh:)
      forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
    [self reloadSources];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.openedSourceURL == nil) {
        [self reloadSources];
    }
}

/// 切到源标签时刷新（子 VC 只改 hidden，viewWillAppear 不会再来，
/// 不刷就会一直显示旧列表/空白——这是源加载不出的主因之一）。
/// 已打开某个源时不打断，只重画；出错/空列表时自动重试一次。
- (void)lcnp_refreshPage {
    if (self.openedSourceURL != nil) {
        if (!self.loadingApps &&
            (self.loadError.length > 0 || self.openedApps.count == 0)) {
            [self openSourceAtURL:self.openedSourceURL];
        } else {
            [self.tableView reloadData];
        }
        return;
    }
    [self reloadSources];
}

- (void)handlePullRefresh:(UIRefreshControl *)sender {
    if (self.openedSourceURL != nil) {
        [self openSourceAtURL:self.openedSourceURL];
    } else {
        [self.sourceMeta removeAllObjects];
        [self reloadSources];
    }
    [sender endRefreshing];
}

- (void)reloadSources {
    // 源刷新重算角标：先清旧源版本，再用缓存/新拉取逐个喂回，
    // 源被删/应用已更新时旧角标不残留。
    [LCNPSettings resetSourceVersionsForBadges];
    for (NSDictionary *meta in self.sourceMeta.allValues) {
        if ([meta[@"apps"] isKindOfClass:[NSArray class]]) {
            [LCNPSettings noteSourceAppsForBadges:meta[@"apps"]];
        }
    }
    self.sourceURLs = LCNPStoredSourceURLStrings();
    [self.tableView reloadData];
    [self prefetchSourceMeta];
}

/// 预取每个源的名称/应用数/错误，列表行直接显示状态，不用点进去才知道坏没坏。
- (void)prefetchSourceMeta {
    self.prefetchToken += 1;
    NSUInteger token = self.prefetchToken;
    __weak typeof(self) weakSelf = self;
    for (NSString *url in self.sourceURLs) {
        if (self.sourceMeta[url] != nil) {
            continue;
        }
        LCNPFetchSource(url, ^(NSDictionary *parsed, NSString *errorMessage) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil || strongSelf.prefetchToken != token) {
                return;
            }
            if (parsed != nil) {
                strongSelf.sourceMeta[url] = @{
                    @"name": parsed[@"name"] ?: @"",
                    @"count": @([(NSArray *)parsed[@"apps"] count]),
                    @"iconURL": parsed[@"iconURL"] ?: @"",
                    @"apps": parsed[@"apps"] ?: @[],
                };
                [LCNPSettings noteSourceAppsForBadges:parsed[@"apps"]];
            } else {
                strongSelf.sourceMeta[url] = @{
                    @"error": errorMessage ?: @"加载失败",
                };
            }
            if (strongSelf.openedSourceURL == nil) {
                [strongSelf.tableView reloadData];
            }
        });
    }
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    if (self.openedSourceURL != nil) {
        return self.openedSourceName.length > 0 ? self.openedSourceName
                                                : @"源应用";
    }
    return @"软件源";
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (self.openedSourceURL != nil) {
        if (self.loadError.length > 0) {
            return @"点上面错误行可重试；还不行就回 LC 原生源页看这个源。";
        }
        return @"点应用或「获取」可通过 LC 安装。";
    }
    if (self.sourceURLs.count == 0) {
        return @"没读到 LC 已添加的源（已查 LC 的 standard 与应用组两处存储）。"
               @"先在 LC 原生源页添加源，再切回来这里看。";
    }
    return @"点一个源看它的应用列表；下拉可刷新。";
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (self.openedSourceURL != nil) {
        // 返回行 + （加载/错误/空状态行 或 应用行）
        if (self.loadingApps || self.loadError.length > 0 ||
            self.openedApps.count == 0) {
            return 2;
        }
        return (NSInteger)self.openedApps.count + 1;
    }
    // 源行（没源时一行空状态）+ 兜底入口行
    return MAX(1, (NSInteger)self.sourceURLs.count) + 1;
}

/// 应用/源图标异步加载（带缓存），没加载好先用彩色符号方块占位。
- (UIImage *)iconForURLString:(NSString *)urlString
                     fallback:(UIImage *)fallback {
    if (urlString.length == 0) {
        return fallback;
    }
    UIImage *cached = self.iconCache[urlString];
    if (cached != nil) {
        return cached;
    }
    if (![self.iconLoading containsObject:urlString]) {
        [self.iconLoading addObject:urlString];
        NSURL *url = [NSURL URLWithString:urlString];
        __weak typeof(self) weakSelf = self;
        if (url != nil) {
            [[[NSURLSession sharedSession] dataTaskWithURL:url
                completionHandler:^(NSData *data, NSURLResponse *response,
                                    NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) strongSelf = weakSelf;
                    if (strongSelf == nil) {
                        return;
                    }
                    [strongSelf.iconLoading removeObject:urlString];
                    UIImage *image = data.length > 0
                        ? [UIImage imageWithData:data] : nil;
                    if (image != nil) {
                        strongSelf.iconCache[urlString] = image;
                        [strongSelf.tableView reloadData];
                    }
                });
            }] resume];
        } else {
            [self.iconLoading removeObject:urlString];
        }
    }
    return fallback;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = LCNPCell(tableView, @"LCNPSourceCell",
                                     UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    if (self.openedSourceURL != nil) {
        if (indexPath.row == 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"chevron.backward",
                                      [UIColor systemBlueColor]),
                @"返回源列表", self.openedSourceURL);
            return cell;
        }
        if (self.loadingApps) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"arrow.down.circle",
                                      [UIColor systemGrayColor]),
                @"正在加载应用…", @"拉取源列表中");
            UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
                initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            [spinner startAnimating];
            cell.accessoryView = spinner;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        if (self.loadError.length > 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"exclamationmark.triangle.fill",
                                      [UIColor systemOrangeColor]),
                @"源加载失败（点按重试）", self.loadError);
            return cell;
        }
        if (self.openedApps.count == 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"tray.fill",
                                      [UIColor systemGrayColor]),
                @"这个源没有应用", @"源里没读到应用，可回 LC 原生源页查看");
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        NSDictionary *app = self.openedApps[indexPath.row - 1];
        NSMutableString *detail = [NSMutableString string];
        if ([app[@"version"] length] > 0) {
            [detail appendFormat:@"版本 %@", app[@"version"]];
        }
        if ([app[@"subtitle"] length] > 0) {
            if (detail.length > 0) [detail appendString:@" · "];
            [detail appendString:app[@"subtitle"]];
        }
        UIImage *fallback = LCNPSymbolSquareImage(@"app.fill",
                                                  [UIColor systemBlueColor]);
        LCNPConfigureNativeCell(cell,
            [self iconForURLString:app[@"iconURL"] fallback:fallback],
            app[@"name"], detail);
        // App Store 式「获取」胶囊按钮。
        UIButton *getButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [getButton setTitle:@"获取" forState:UIControlStateNormal];
        getButton.titleLabel.font =
            [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
        getButton.backgroundColor =
            [UIColor tertiarySystemFillColor];
        getButton.layer.cornerRadius = 15.0;
        getButton.frame = CGRectMake(0.0, 0.0, 64.0, 30.0);
        getButton.tag = indexPath.row - 1;
        [getButton addTarget:self
                      action:@selector(handleGetButton:)
            forControlEvents:UIControlEventTouchUpInside];
        cell.accessoryView = getButton;
        return cell;
    }

    if (self.sourceURLs.count == 0 && indexPath.row == 0) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"tray.fill", [UIColor systemGrayColor]),
            @"没读到已添加的源",
            @"先在 LC 原生源页添加源，再切回来");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (indexPath.row < (NSInteger)self.sourceURLs.count) {
        NSString *url = self.sourceURLs[indexPath.row];
        NSDictionary *meta = self.sourceMeta[url];
        NSString *host = [NSURL URLWithString:url].host ?: url;
        NSString *title = [meta[@"name"] length] > 0 ? meta[@"name"] : host;
        NSString *detail = nil;
        if ([meta[@"error"] length] > 0) {
            detail = [NSString stringWithFormat:@"加载失败：%@", meta[@"error"]];
        } else if (meta[@"count"] != nil) {
            detail = [NSString stringWithFormat:@"%@ · %ld 个应用", host,
                      (long)[meta[@"count"] integerValue]];
        } else {
            detail = [NSString stringWithFormat:@"%@ · 正在检查…", host];
        }
        if ([url isEqualToString:LCNPBuiltInSourceURLString]) {
            detail = [@"内置 · " stringByAppendingString:detail];
        }
        UIImage *fallback = LCNPSymbolSquareImage(@"globe",
                                                  [UIColor systemBlueColor]);
        LCNPConfigureNativeCell(cell,
            [self iconForURLString:meta[@"iconURL"] fallback:fallback],
            title, detail);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    LCNPConfigureNativeCell(cell,
        LCNPSymbolSquareImage(@"arrow.uturn.backward.circle.fill",
                              [UIColor systemOrangeColor]),
        @"打开 LC 原生源页", @"隐藏桌面回 LC，在 LC 里管理源");
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)handleGetButton:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.openedApps.count) {
        return;
    }
    [self confirmInstallApp:self.openedApps[sender.tag]];
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    @try {
        if (self.openedSourceURL != nil) {
            if (indexPath.row == 0) {
                self.openedSourceURL = nil;
                self.openedApps = @[];
                self.loadError = nil;
                [self reloadSources];
                return;
            }
            if (self.loadingApps) {
                return;
            }
            if (self.loadError.length > 0) {
                [self openSourceAtURL:self.openedSourceURL];
                return;
            }
            if (self.openedApps.count == 0) {
                return;
            }
            [self confirmInstallApp:self.openedApps[indexPath.row - 1]];
            return;
        }
        if (indexPath.row < (NSInteger)self.sourceURLs.count) {
            [self openSourceAtURL:self.sourceURLs[indexPath.row]];
        } else if (self.sourceURLs.count > 0 || indexPath.row > 0) {
            [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
        }
    } @catch (NSException *exception) {
        // 点按异常不崩。
    }
}

- (void)openSourceAtURL:(NSString *)urlString {
    if (urlString.length == 0) {
        return;
    }
    self.openedSourceURL = urlString;
    NSDictionary *meta = self.sourceMeta[urlString];
    self.openedSourceName = [meta[@"name"] length] > 0 ? meta[@"name"] : nil;
    self.openedApps = @[];
    self.loadError = nil;
    self.loadingApps = YES;
    [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    LCNPFetchSource(urlString, ^(NSDictionary *parsed, NSString *errorMessage) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil ||
            ![strongSelf.openedSourceURL isEqualToString:urlString]) {
            return;
        }
        strongSelf.loadingApps = NO;
        if (parsed == nil) {
            // 错误直接显示在页面上（具体中文原因），不再只弹框/空白。
            strongSelf.loadError = errorMessage ?: @"源加载失败";
            strongSelf.sourceMeta[urlString] =
                @{@"error": strongSelf.loadError};
            [strongSelf.tableView reloadData];
            return;
        }
        if ([parsed[@"name"] length] > 0) {
            strongSelf.openedSourceName = parsed[@"name"];
        }
        strongSelf.openedApps = parsed[@"apps"] ?: @[];
        strongSelf.sourceMeta[urlString] = @{
            @"name": parsed[@"name"] ?: @"",
            @"count": @(strongSelf.openedApps.count),
            @"iconURL": parsed[@"iconURL"] ?: @"",
            @"apps": strongSelf.openedApps ?: @[],
        };
        [LCNPSettings noteSourceAppsForBadges:strongSelf.openedApps];
        [strongSelf.tableView reloadData];
    });
}

- (void)confirmInstallApp:(NSDictionary *)app {
    NSString *downloadURL = app[@"downloadURL"];
    if (downloadURL.length == 0) {
        LCNPShowAlert(self, @"没有下载地址",
                      @"这个应用没给下载地址，请回 LC 原生源页安装。");
        return;
    }
    if (self.presentedViewController != nil) {
        return;
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:app[@"name"]
                         message:@"通过 LC 安装这个应用？"
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"安装"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        @try {
            // 走 LC 自己的 install URL 入口，并先把桌面藏起来让 LC 界面显示进度。
            NSString *scheme = [LCNPEnv currentAppURLScheme];
            NSURLComponents *components = [[NSURLComponents alloc] init];
            components.scheme = scheme;
            components.host = @"install";
            components.queryItems = @[[NSURLQueryItem queryItemWithName:@"url"
                                                                   value:downloadURL]];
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
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - 模块页

@interface LCNPModulesViewController ()
@property (nonatomic, strong) NSArray<NSDictionary *> *modules;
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
    [self reloadModules];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadModules];
}

- (void)lcnp_refreshPage {
    [self reloadModules];
}

- (void)handlePullRefresh:(UIRefreshControl *)sender {
    [self reloadModules];
    [sender endRefreshing];
}

/// 全局 Tweaks 目录候选：应用组 LiveContainer/Tweaks 与私有 Documents/Tweaks。
- (NSArray<NSURL *> *)tweakDirectoryURLs {
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    @try {
        NSURL *sharedApps = [LCNPEnv sharedApplicationsURL];
        if (sharedApps != nil) {
            NSURL *tweaks = [[sharedApps URLByDeletingLastPathComponent]
                URLByAppendingPathComponent:@"Tweaks" isDirectory:YES];
            [urls addObject:tweaks];
        }
        NSURL *privateApps = [LCNPEnv privateApplicationsURL];
        if (privateApps != nil) {
            NSURL *tweaks = [[privateApps URLByDeletingLastPathComponent]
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

- (void)reloadModules {
    NSMutableArray<NSDictionary *> *modules = [NSMutableArray array];
    @try {
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSMutableSet<NSString *> *seen = [NSMutableSet set];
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
                if (![baseName hasSuffix:@".dylib"] &&
                    ![baseName hasSuffix:@".framework"]) {
                    continue;
                }
                if ([seen containsObject:baseName]) {
                    continue;
                }
                [seen addObject:baseName];
                NSNumber *size = nil;
                [entry getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
                [modules addObject:@{
                    @"name": baseName,
                    @"path": entry.path ?: @"",
                    @"size": size ?: @0,
                    @"enabled": @(!disabled),
                }];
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
    return @"Tweaks 模块";
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (self.modules.count == 0) {
        return @"没读到 Tweaks 目录里的模块。先在 LC 原生 Tweaks 页导入模块，再回来这里看。";
    }
    return @"启用/停用按 LC 的 .disabled 后缀机制改名，下次打开 LC 或进应用时生效；已加载的模块不会立刻卸载。";
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.modules.count + 1; // + 兜底入口行
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = LCNPCell(tableView, @"LCNPModuleCell",
                                     UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    if (indexPath.row >= (NSInteger)self.modules.count) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"puzzlepiece.extension.fill",
                                  [UIColor systemGrayColor]),
            @"打开 LC 原生 Tweaks 页", @"隐藏桌面回 LC，在 LC 里管理模块");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }
    NSDictionary *module = self.modules[indexPath.row];
    long long bytes = [module[@"size"] longLongValue];
    NSString *sizeText = [NSByteCountFormatter stringFromByteCount:bytes
                                                        countStyle:NSByteCountFormatterCountStyleFile];
    BOOL enabled = [module[@"enabled"] boolValue];
    BOOL isLoader = [module[@"name"] isEqualToString:@"TweakLoader.dylib"];
    LCNPConfigureNativeCell(cell,
        LCNPSymbolSquareImage(@"puzzlepiece.extension.fill",
            enabled ? [UIColor systemPurpleColor]
                    : [UIColor systemGrayColor]),
        module[@"name"],
        isLoader ? [NSString stringWithFormat:@"%@ · LC 加载器，不能停用", sizeText]
                 : [NSString stringWithFormat:@"%@ · %@", sizeText,
                       enabled ? @"已启用" : @"已停用"]);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    toggle.tag = indexPath.row;
    toggle.on = enabled;
    // TweakLoader 是 LC 加载器本身，停用会让全部插件失效，不给关。
    toggle.enabled = !isLoader;
    [toggle addTarget:self
               action:@selector(handleModuleSwitch:)
     forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row >= (NSInteger)self.modules.count) {
        [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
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
        LCNPShowAlert(self, @"改不了", @"启用/停用时出错，请回 LC 原生 Tweaks 页操作。");
    }
}

- (void)renameModuleAtPath:(NSString *)path
                    toPath:(NSString *)newPath
                    switch:(UISwitch *)sender {
    @try {
        NSError *error = nil;
        BOOL success = [[NSFileManager defaultManager] moveItemAtPath:path
                                                               toPath:newPath
                                                                error:&error];
        if (!success) {
            sender.on = !sender.isOn;
            LCNPShowAlert(self, @"改不了",
                          error.localizedDescription.length > 0
                              ? error.localizedDescription
                              : @"改名失败，请回 LC 原生 Tweaks 页操作。");
            return;
        }
        [self reloadModules];
    } @catch (NSException *exception) {
        sender.on = !sender.isOn;
        LCNPShowAlert(self, @"改不了", @"启用/停用时出错，请回 LC 原生 Tweaks 页操作。");
    }
}

@end

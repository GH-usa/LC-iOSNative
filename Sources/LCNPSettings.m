// LCNPSettings.m
// LC原生插件（LC-iOSNative）v1
// 模块开关 + 设置/源/模块三页。风格照 iOS 原生（系统设置式分组列表、系统字体、
// SF Symbols），不照抄 LC 界面。全部防御性：读不到 LC 数据给中文空状态，绝不闪退。

#import "LCNPSettings.h"
#import "LCNPDesktop.h"
#import "LCNPFloatingBall.h"
#import <math.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const LCNPRepoURLString = @"https://github.com/boshao1996/LC-iOSNative";
static NSString *const LCNPReleasesAPIURLString =
    @"https://api.github.com/repos/boshao1996/LC-iOSNative/releases/latest";

#pragma mark - 模块开关

@interface LCNPSettings ()
+ (NSURL *)customWallpaperFileURL;
@end

@implementation LCNPSettings

+ (BOOL)boolForKey:(NSString *)key {
    @try {
        id value = [[LCNPEnv pluginDefaults]
            objectForKey:[LCNPDefaultsPrefix stringByAppendingString:key]];
        if ([value isKindOfClass:[NSNumber class]]) {
            return [(NSNumber *)value boolValue];
        }
        return YES; // 没存过 = 默认开
    } @catch (NSException *exception) {
        return YES;
    }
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

+ (BOOL)desktopEnabled { return [self boolForKey:@"module.desktop"]; }
+ (BOOL)launchAnimationEnabled { return [self boolForKey:@"module.launchAnimation"]; }
+ (BOOL)floatingBallEnabled { return [self boolForKey:@"module.floatingBall"]; }
+ (BOOL)dockEnabled { return [self boolForKey:@"module.dock"]; }
+ (BOOL)searchEnabled { return [self boolForKey:@"module.search"]; }

+ (void)setDesktopEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.desktop"]; }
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
+ (LCNPDesktopLayoutMode)desktopLayoutMode {
    @try {
        id value = [[LCNPEnv pluginDefaults] objectForKey:
            [LCNPDefaultsPrefix stringByAppendingString:@"desktop.layoutMode"]];
        if ([value isKindOfClass:[NSNumber class]] &&
            [value integerValue] == LCNPDesktopLayoutModeSanHeYiGrid) {
            return LCNPDesktopLayoutModeSanHeYiGrid;
        }
    } @catch (NSException *exception) {}
    return LCNPDesktopLayoutModeNative;
}
+ (void)setDesktopLayoutMode:(LCNPDesktopLayoutMode)mode {
    @try {
        NSUserDefaults *defaults = [LCNPEnv pluginDefaults];
        [defaults setInteger:(mode == LCNPDesktopLayoutModeSanHeYiGrid
            ? LCNPDesktopLayoutModeSanHeYiGrid : LCNPDesktopLayoutModeNative)
                      forKey:[LCNPDefaultsPrefix
                          stringByAppendingString:@"desktop.layoutMode"]];
        [defaults synchronize];
    } @catch (NSException *exception) {}
}
+ (NSString *)nameForDesktopLayoutMode:(LCNPDesktopLayoutMode)mode {
    return mode == LCNPDesktopLayoutModeSanHeYiGrid
        ? @"iOS 桌面网格" : @"原生桌面";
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
        [title isEqualToString:@"设置"]
            ? UINavigationItemLargeTitleDisplayModeAlways
            : UINavigationItemLargeTitleDisplayModeNever;
    controller.tableView.sectionHeaderTopPadding = 18.0;
    (void)subtitle;
}


/// 版本号比较：按数字段逐段比，单段也行（当前 v1：tag "v1"/"1" 不算新、"v2" 算新、
/// "1.0" 与 "1" 相等）。解析不了按不新处理。
static BOOL LCNPPluginVersionIsNewer(NSString *candidate, NSString *current) {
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
    if (@available(iOS 13.0, *)) {
        back.image = [UIImage systemImageNamed:@"chevron.backward"];
    }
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
        @{@"title": @"桌面", @"detail": @"关掉后回 LC 原生界面，点浮动「桌面」按钮可临时回来改",
          @"key": @"desktop", @"symbol": @"square.grid.2x2.fill",
          @"color": [UIColor systemBlueColor]},
        @{@"title": @"进应用动画", @"detail": @"点图标放大进入应用；关掉直接打开",
          @"key": @"launchAnimation", @"symbol": @"arrow.up.left.and.arrow.down.right",
          @"color": [UIColor systemPurpleColor]},
        @{@"title": @"悬浮球", @"detail": @"单击回应用页、双击应用切换器、拖动移动",
          @"key": @"floatingBall", @"symbol": @"circle.circle.fill",
          @"color": [UIColor systemOrangeColor]},
        @{@"title": @"Dock", @"detail": @"桌面底部玻璃 Dock", @"key": @"dock",
          @"symbol": @"dock.rectangle", @"color": [UIColor systemTealColor]},
        @{@"title": @"搜索", @"detail": @"桌面搜索入口", @"key": @"search",
          @"symbol": @"magnifyingglass", @"color": [UIColor systemGrayColor]},
    ];
}

- (BOOL)valueForSwitchKey:(NSString *)key {
    if ([key isEqualToString:@"desktop"]) return [LCNPSettings desktopEnabled];
    if ([key isEqualToString:@"launchAnimation"]) return [LCNPSettings launchAnimationEnabled];
    if ([key isEqualToString:@"floatingBall"]) return [LCNPSettings floatingBallEnabled];
    if ([key isEqualToString:@"dock"]) return [LCNPSettings dockEnabled];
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
        } else if ([key isEqualToString:@"floatingBall"]) {
            [LCNPSettings setFloatingBallEnabled:enabled];
            [[LCNPFloatingBallManager sharedManager] applyEnabledSetting];
        } else if ([key isEqualToString:@"dock"]) {
            [LCNPSettings setDockEnabled:enabled];
        } else if ([key isEqualToString:@"search"]) {
            [LCNPSettings setSearchEnabled:enabled];
        }
        // 即时生效：桌面/Dock/搜索马上刷新；悬浮球宿主侧马上显隐，
        // 经典客体里已打开应用下次进应用按新开关显示。
        [[LCNPDesktopManager sharedManager] applyModuleSettings];
    } @catch (NSException *exception) {
        // 开关异常不崩，界面下次进来按存的值显示。
    }
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 5;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"源、模块与悬浮球";
    if (section == 1) return @"模块开关";
    if (section == 2) return @"外观";
    if (section == 3) return @"更新";
    return @"关于";
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"开关即时生效；经典模式里已打开应用的悬浮球下次进应用按新开关显示。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 3;
    if (section == 1) return (NSInteger)[self switchRows].count;
    if (section == 2) return 3;
    if (section == 3) return 3;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = LCNPCell(tableView, @"LCNPSettingsCell",
                                     UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"tray.full.fill",
                                      [UIColor systemBlueColor]),
                @"源", @"LC 已添加的软件源");
        } else if (indexPath.row == 1) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"puzzlepiece.extension.fill",
                                      [UIColor systemPurpleColor]),
                @"模块", @"Tweaks 插件启用/停用");
        } else {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"circle.circle.fill",
                                      [UIColor systemOrangeColor]),
                @"悬浮球", @"开关、手势、大小、淡化与贴边");
        }
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.section == 1) {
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
    if (indexPath.section == 2) {
        BOOL hasWallpaper = [LCNPSettings customWallpaperData].length > 0;
        if (indexPath.row == 0) {
            LCNPDesktopLayoutMode mode = [LCNPSettings desktopLayoutMode];
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"square.grid.3x3.fill",
                                      [UIColor systemBlueColor]),
                @"桌面布局",
                mode == LCNPDesktopLayoutModeSanHeYiGrid
                    ? @"iOS 桌面网格 · 2 列玻璃卡片"
                    : @"原生桌面 · 4 列图标");
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (indexPath.row == 1) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"photo.fill", [UIColor systemPinkColor]),
                @"自定义背景", hasWallpaper ? @"已设置，点按更换" : @"默认渐变，点按从相册选");
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"arrow.counterclockwise",
                                      [UIColor systemGrayColor]),
                @"恢复默认背景", hasWallpaper ? @"去掉自定义背景" : @"当前已是默认");
            cell.selectionStyle = hasWallpaper
                ? UITableViewCellSelectionStyleDefault
                : UITableViewCellSelectionStyleNone;
        }
        return cell;
    }
    if (indexPath.section == 3) {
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
        if (indexPath.section == 0 && indexPath.row == 0) {
            if (self.onOpenSources != nil) self.onOpenSources();
        } else if (indexPath.section == 0 && indexPath.row == 1) {
            if (self.onOpenModules != nil) self.onOpenModules();
        } else if (indexPath.section == 0 && indexPath.row == 2) {
            if (self.onOpenFloatingBall != nil) self.onOpenFloatingBall();
        } else if (indexPath.section == 2 && indexPath.row == 0) {
            [self pickDesktopLayout];
        } else if (indexPath.section == 2 && indexPath.row == 1) {
            [self pickWallpaper];
        } else if (indexPath.section == 2 && indexPath.row == 2) {
            if (![LCNPSettings setCustomWallpaperData:nil]) {
                LCNPShowAlert(self, @"恢复失败", @"去掉自定义背景失败，请重试。");
                return;
            }
            [[LCNPDesktopManager sharedManager] applyModuleSettings];
            [self.tableView reloadData];
        } else if (indexPath.section == 3 && indexPath.row == 1) {
            [self checkForUpdate];
        } else if (indexPath.section == 3 && indexPath.row == 2) {
            [UIPasteboard generalPasteboard].string = LCNPRepoURLString;
            LCNPShowAlert(self, @"已复制", @"仓库地址已复制到剪贴板。");
        } else if (indexPath.section == 4 && indexPath.row == 0) {
            [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
        }
    } @catch (NSException *exception) {
        // 点按异常不崩。
    }
}

#pragma mark 桌面布局
- (void)pickDesktopLayout {
    LCNPDesktopLayoutMode current = [LCNPSettings desktopLayoutMode];
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:@"桌面布局"
                         message:@"原生桌面 4 列图标；iOS 桌面网格为三合一的 2 列玻璃卡片，应用少时也会溢出到第二屏。"
                  preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    for (NSNumber *value in @[@(LCNPDesktopLayoutModeNative),
                              @(LCNPDesktopLayoutModeSanHeYiGrid)]) {
        LCNPDesktopLayoutMode mode = (LCNPDesktopLayoutMode)value.integerValue;
        NSString *title = [LCNPSettings nameForDesktopLayoutMode:mode];
        if (mode == current) title = [@"✓ " stringByAppendingString:title];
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
    // iPad 弹框锚点，避免无锚点崩溃。
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect =
        [self.tableView rectForRowAtIndexPath:
            [NSIndexPath indexPathForRow:0 inSection:2]];
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark 自定义背景
- (void)pickWallpaper {
    @try {
        if (![UIImagePickerController isSourceTypeAvailable:
                UIImagePickerControllerSourceTypePhotoLibrary]) {
            LCNPShowAlert(self, @"选不了背景", @"相册不可用。");
            return;
        }
        UIImagePickerController *picker = [[UIImagePickerController alloc] init];
        picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    } @catch (NSException *exception) {
        LCNPShowAlert(self, @"选不了背景", @"打开相册出错。");
    }
}
- (void)imagePickerController:(UIImagePickerController *)picker
didFinishPickingMediaWithInfo:(NSDictionary *)info {
    // 先关相册再保存刷新，避免 dismiss 动画期间桌面刷新被盖住/吞掉。
    __weak typeof(self) weakSelf = self;
    [picker dismissViewControllerAnimated:YES completion:^{
        [weakSelf savePickedWallpaperFromInfo:info];
    }];
}
- (void)savePickedWallpaperFromInfo:(NSDictionary *)info {
    @try {
        UIImage *image = info[UIImagePickerControllerOriginalImage];
        if (![image isKindOfClass:[UIImage class]]) {
            LCNPShowAlert(self, @"设置失败", @"没读到选中的图片，换一张试试。");
            return;
        }
        // 始终重绘：统一方向（EXIF 旋转）、scale=1、长边上限 2048px。
        // 旧逻辑小图不重绘直接存 JPEG，方向信息丢失后背景会横/裁错；
        // 大图默认 scale=3 会渲成 6144px，又大又可能被解码上限判没。
        CGFloat maxSide = 2048.0;
        CGFloat longest = MAX(image.size.width, image.size.height);
        CGFloat scale = longest > 0 ? MIN(1.0, maxSide / longest) : 1.0;
        CGSize size = CGSizeMake(MAX(1.0, floor(image.size.width * scale)),
                                 MAX(1.0, floor(image.size.height * scale)));
        UIGraphicsImageRendererFormat *format =
            [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = 1.0;
        format.opaque = YES;
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
        UIImage *scaled = [renderer imageWithActions:
            ^(UIGraphicsImageRendererContext *ctx) {
            [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
        }];
        NSData *data = UIImageJPEGRepresentation(scaled, 0.85);
        // 仍过大就降质量/尺寸重试，避免文件与解码负担过重。
        CGFloat quality = 0.85;
        while ((data.length == 0 || data.length > 4 * 1024 * 1024) &&
               quality > 0.45) {
            quality -= 0.15;
            data = UIImageJPEGRepresentation(scaled, quality);
        }
        if (data.length == 0 || data.length > 8 * 1024 * 1024) {
            LCNPShowAlert(self, @"设置失败", @"图片太大了，换一张试试。");
            return;
        }
        if (![LCNPSettings setCustomWallpaperData:data]) {
            LCNPShowAlert(self, @"设置失败", @"保存背景失败，请重试。");
            return;
        }
        [[LCNPDesktopManager sharedManager] applyModuleSettings];
        [self.tableView reloadData];
    } @catch (NSException *exception) {
        LCNPShowAlert(self, @"设置失败", @"保存背景出错。");
    }
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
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
                if (tag.length == 0 || !LCNPPluginVersionIsNewer(tag, LCNPVersion)) {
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

#pragma mark - 悬浮球设置页

@implementation LCNPFloatingBallSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    LCNPApplyNativeTableStyle(self, @"悬浮球", nil);
}

- (void)lcnp_refreshPage {
    [self.tableView reloadData];
}

- (void)applyFloatingBallSettings {
    [[LCNPFloatingBallManager sharedManager] applyEnabledSetting];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 6;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case 0: return @"悬浮球";
        case 1: return @"手势";
        case 2: return @"外观";
        case 3: return @"闲置淡化";
        case 4: return @"贴边吸附";
        default: return @"红点";
    }
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (section == 1) {
        return @"单击回应用页，双击打开应用切换器，拖动移动悬浮球。";
    }
    if (section == 5) {
        return @"所有改动即时生效并保存；经典模式里已打开的应用下次进入时套用。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case 0: return 1;
        case 1: return 3;
        case 2: return 2;
        case 3: return 3;
        case 4: return 2;
        default: return 1;
    }
}

- (UISwitch *)switchWithTag:(NSInteger)tag on:(BOOL)on {
    UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    toggle.tag = tag;
    toggle.on = on;
    [toggle addTarget:self action:@selector(handleFloatingSwitch:)
     forControlEvents:UIControlEventValueChanged];
    return toggle;
}

- (UISlider *)sliderWithTag:(NSInteger)tag
                        min:(CGFloat)minValue
                        max:(CGFloat)maxValue
                      value:(CGFloat)value {
    UISlider *slider = [[UISlider alloc]
        initWithFrame:CGRectMake(0.0, 0.0, 150.0, 31.0)];
    slider.tag = tag;
    slider.minimumValue = (float)minValue;
    slider.maximumValue = (float)maxValue;
    slider.value = (float)value;
    slider.continuous = YES;
    [slider addTarget:self action:@selector(handleFloatingSlider:)
     forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(handleFloatingSliderEnded:)
     forControlEvents:UIControlEventTouchUpInside |
                     UIControlEventTouchUpOutside |
                     UIControlEventTouchCancel];
    return slider;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = LCNPCell(tableView,
        @"LCNPFloatingBallSettingsCell", UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (indexPath.section == 0) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"circle.circle.fill",
                                  [UIColor systemOrangeColor]),
            @"显示悬浮球", @"桌面与应用内都显示");
        cell.accessoryView = [self switchWithTag:0
                                              on:[LCNPSettings floatingBallEnabled]];
        return cell;
    }
    if (indexPath.section == 1) {
        NSArray<NSDictionary *> *rows = @[
            @{@"title": @"单击", @"detail": @"回应用页（收起应用保活，回插件桌面）",
              @"symbol": @"hand.tap.fill", @"color": [UIColor systemBlueColor]},
            @{@"title": @"双击", @"detail": @"原生堆叠应用切换器",
              @"symbol": @"square.stack.3d.up.fill",
              @"color": [UIColor systemPurpleColor]},
            @{@"title": @"拖动", @"detail": @"移动悬浮球",
              @"symbol": @"arrow.up.and.down.and.arrow.left.and.right",
              @"color": [UIColor systemTealColor]},
        ];
        NSDictionary *row = rows[indexPath.row];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(row[@"symbol"], row[@"color"]),
            row[@"title"], row[@"detail"]);
        return cell;
    }
    if (indexPath.section == 2 && indexPath.row == 0) {
        CGFloat value = [LCNPSettings floatingBallDiameter];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"arrow.up.left.and.arrow.down.right",
                                  [UIColor systemOrangeColor]),
            @"大小", [NSString stringWithFormat:@"%.0f pt", value]);
        cell.accessoryView = [self sliderWithTag:10 min:48.0 max:96.0
                                           value:value];
        return cell;
    }
    if (indexPath.section == 2) {
        CGFloat value = [LCNPSettings floatingBallOpacity];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"circle.lefthalf.filled",
                                  [UIColor systemGrayColor]),
            @"不透明度", [NSString stringWithFormat:@"%.0f%%", value * 100.0]);
        cell.accessoryView = [self sliderWithTag:11 min:0.62 max:1.0
                                           value:value];
        return cell;
    }
    if (indexPath.section == 3 && indexPath.row == 0) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"moon.fill", [UIColor systemIndigoColor]),
            @"闲置淡化", @"没操作时变淡，不挡应用内容");
        cell.accessoryView = [self switchWithTag:1
            on:[LCNPSettings floatingBallIdleFadeEnabled]];
        return cell;
    }
    if (indexPath.section == 3 && indexPath.row == 1) {
        CGFloat value = [LCNPSettings floatingBallIdleFadeDelay];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"timer", [UIColor systemBlueColor]),
            @"淡化等待", [NSString stringWithFormat:@"%.0f 秒", value]);
        cell.accessoryView = [self sliderWithTag:12 min:1.0 max:10.0
                                           value:value];
        return cell;
    }
    if (indexPath.section == 3) {
        CGFloat value = [LCNPSettings floatingBallIdleFadeAlpha];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"circle.righthalf.filled",
                                  [UIColor systemGrayColor]),
            @"淡化程度", [NSString stringWithFormat:@"%.0f%%", value * 100.0]);
        cell.accessoryView = [self sliderWithTag:13 min:0.55 max:0.85
                                           value:value];
        return cell;
    }
    if (indexPath.section == 4 && indexPath.row == 0) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"rectangle.righthalf.inset.filled.arrow.right",
                                  [UIColor systemTealColor]),
            @"贴边吸附", @"闲置后贴到屏幕边缘，露出大半颗球");
        cell.accessoryView = [self switchWithTag:2
            on:[LCNPSettings floatingBallEdgeSnapEnabled]];
        return cell;
    }
    if (indexPath.section == 4) {
        CGFloat value = [LCNPSettings floatingBallEdgeSnapDelay];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"timer", [UIColor systemBlueColor]),
            @"吸附等待", [NSString stringWithFormat:@"%.0f 秒", value]);
        cell.accessoryView = [self sliderWithTag:14 min:1.0 max:15.0
                                           value:value];
        return cell;
    }
    LCNPConfigureNativeCell(cell,
        LCNPSymbolSquareImage(@"circle.fill", [UIColor systemRedColor]),
        @"红点闪烁", @"球心红点呼吸闪烁");
    cell.accessoryView = [self switchWithTag:3
        on:[LCNPSettings floatingBallRedDotBlinkEnabled]];
    return cell;
}

- (void)handleFloatingSwitch:(UISwitch *)sender {
    @try {
        switch (sender.tag) {
            case 0:
                [LCNPSettings setFloatingBallEnabled:sender.isOn];
                break;
            case 1:
                [LCNPSettings setFloatingBallIdleFadeEnabled:sender.isOn];
                break;
            case 2:
                [LCNPSettings setFloatingBallEdgeSnapEnabled:sender.isOn];
                break;
            default:
                [LCNPSettings setFloatingBallRedDotBlinkEnabled:sender.isOn];
                break;
        }
        [self applyFloatingBallSettings];
    } @catch (NSException *exception) {
    }
}

- (void)handleFloatingSlider:(UISlider *)sender {
    @try {
        CGFloat value = sender.value;
        NSString *detail = nil;
        switch (sender.tag) {
            case 10:
                value = round(value);
                [LCNPSettings setFloatingBallDiameter:value];
                detail = [NSString stringWithFormat:@"%.0f pt", value];
                break;
            case 11:
                [LCNPSettings setFloatingBallOpacity:value];
                detail = [NSString stringWithFormat:@"%.0f%%", value * 100.0];
                break;
            case 12:
                value = round(value);
                [LCNPSettings setFloatingBallIdleFadeDelay:value];
                detail = [NSString stringWithFormat:@"%.0f 秒", value];
                break;
            case 13:
                [LCNPSettings setFloatingBallIdleFadeAlpha:value];
                detail = [NSString stringWithFormat:@"%.0f%%", value * 100.0];
                break;
            default:
                value = round(value);
                [LCNPSettings setFloatingBallEdgeSnapDelay:value];
                detail = [NSString stringWithFormat:@"%.0f 秒", value];
                break;
        }
        UIView *view = sender.superview;
        while (view != nil && ![view isKindOfClass:[UITableViewCell class]]) {
            view = view.superview;
        }
        if ([view isKindOfClass:[UITableViewCell class]]) {
            UITableViewCell *cell = (UITableViewCell *)view;
            if ([cell.contentConfiguration
                    isKindOfClass:[UIListContentConfiguration class]]) {
                UIListContentConfiguration *configuration =
                    [(UIListContentConfiguration *)cell.contentConfiguration copy];
                configuration.secondaryText = detail;
                cell.contentConfiguration = configuration;
            } else {
                cell.detailTextLabel.text = detail;
            }
        }
        [self applyFloatingBallSettings];
    } @catch (NSException *exception) {
    }
}

- (void)handleFloatingSliderEnded:(UISlider *)sender {
    [self.tableView reloadData];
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
    // 只读 LC 已添加的源，不内置任何源。
    NSMutableArray<NSString *> *normalized = [NSMutableArray array];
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
/// @{name, iconURL, apps:[{name,version,subtitle,downloadURL,iconURL,
/// description,date,bundleIdentifier}]}；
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
        NSString *updateDescription = LCNPFirstString(appDict,
            @[@"localizedDescription", @"releaseNotes", @"whatsNew",
              @"versionDescription", @"description"]);
        NSString *versionDate = LCNPFirstString(appDict,
            @[@"date", @"releaseDate", @"versionDate", @"updatedAt"]);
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
                // 更新说明/日期优先取最新版本条目（与版本对应，不张冠李戴）。
                NSString *versionDescription = LCNPFirstString(versionDict,
                    @[@"localizedDescription", @"releaseNotes", @"whatsNew",
                      @"versionDescription", @"description"]);
                if (versionDescription.length > 0) {
                    updateDescription = versionDescription;
                }
                NSString *entryDate = LCNPFirstString(versionDict,
                    @[@"date", @"releaseDate", @"versionDate", @"updatedAt"]);
                if (entryDate.length > 0) versionDate = entryDate;
                if (iconURL.length == 0) {
                    iconURL = LCNPFirstString(versionDict,
                        @[@"iconURL", @"iconUrl", @"icon"]);
                }
            }
        }
        NSString *bundleId = LCNPFirstString(appDict,
            @[@"bundleIdentifier", @"bundleId", @"bundleID"]);
        [apps addObject:@{
            @"bundleIdentifier": bundleId,
            @"name": name.length > 0 ? name : @"未命名应用",
            @"version": version,
            @"subtitle": subtitle,
            @"downloadURL": LCNPAbsoluteURLString(downloadURL, sourceURL),
            @"iconURL": LCNPAbsoluteURLString(iconURL, sourceURL),
            @"description": updateDescription,
            @"date": versionDate,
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

#if LCNP_IS_FULL
/// 聚合全部已拉源的应用信息全量存好（同 bundleId 取版本最新者），
/// App 更新页/蓝点回填都读这份；广播通知桌面刷新蓝点与更新页。
static void LCNPStoreAggregatedSourceInfos(
        NSDictionary<NSString *, NSArray<NSDictionary *> *> *appsByURL,
        NSDictionary<NSString *, NSDictionary *> *metaByURL) {
    @try {
        NSMutableDictionary *infos = [NSMutableDictionary dictionary];
        for (NSString *url in appsByURL) {
            NSString *sourceName = LCNPStringFromObject(metaByURL[url][@"name"]);
            for (NSDictionary *app in appsByURL[url] ?: @[]) {
                NSString *bid = LCNPStringFromObject(app[@"bundleIdentifier"]);
                NSString *ver = LCNPStringFromObject(app[@"version"]);
                if (bid.length == 0 || ver.length == 0) continue;
                NSDictionary *existing = infos[bid];
                if (existing != nil &&
                    !LCNPVersionIsNewer(ver,
                        LCNPStringFromObject(existing[@"version"]))) {
                    continue;
                }
                infos[bid] = @{
                    @"name": LCNPStringFromObject(app[@"name"]) ?: @"",
                    @"version": ver,
                    @"downloadURL":
                        LCNPStringFromObject(app[@"downloadURL"]) ?: @"",
                    @"iconURL": LCNPStringFromObject(app[@"iconURL"]) ?: @"",
                    @"description":
                        LCNPStringFromObject(app[@"description"]) ?: @"",
                    @"subtitle": LCNPStringFromObject(app[@"subtitle"]) ?: @"",
                    @"date": LCNPStringFromObject(app[@"date"]) ?: @"",
                    @"sourceName": sourceName ?: @"",
                    @"sourceURL": url ?: @"",
                };
            }
        }
        if (infos.count > 0) {
            LCNPStoreSourceAppInfos(infos);
        }
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"LCNPSourceVersionsUpdated" object:nil];
    } @catch (NSException *exception) {}
}
#endif
@interface LCNPSourcesViewController ()
@property (nonatomic, strong) NSArray<NSString *> *sourceURLs;
/// url -> @{name, count, error, iconURL}
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *sourceMeta;
/// url -> 应用数组（全部导航聚合、各源导航单选都从这里取）。
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSDictionary *> *> *sourceAppsByURL;
@property (nonatomic, strong) NSMutableSet<NSString *> *loadingSourceURLs;
/// nil = 全部；非 nil = 选中的源地址。
@property (nonatomic, copy) NSString *selectedSourceURL;
@property (nonatomic, strong) NSArray<NSDictionary *> *displayedApps;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *iconCache;
@property (nonatomic, strong) NSMutableSet<NSString *> *iconLoading;
@property (nonatomic, assign) NSUInteger prefetchToken;
@property (nonatomic, strong) UIScrollView *sourceNavigationScrollView;
@property (nonatomic, strong) NSMutableArray<void (^)(BOOL, NSString *)> *refreshCompletions;
- (void)reloadSources;
- (void)refreshAllSources;
- (void)confirmInstallApp:(NSDictionary *)app;
- (void)installSourceBarButtons;
- (void)rebuildSourceNavigation;
- (void)reloadSourceTable;
- (void)fetchMissingSources;
- (void)handleAddSource;
- (void)handleRefreshSources;
@end

@implementation LCNPSourcesViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    LCNPApplyNativeTableStyle(self, @"源", @"LC 已添加的软件源");
    self.sourceMeta = [NSMutableDictionary dictionary];
    self.sourceAppsByURL = [NSMutableDictionary dictionary];
    self.loadingSourceURLs = [NSMutableSet set];
    self.iconCache = [NSMutableDictionary dictionary];
    self.iconLoading = [NSMutableSet set];
    self.displayedApps = @[];
    self.refreshCompletions = [NSMutableArray array];
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self
                action:@selector(handlePullRefresh:)
      forControlEvents:UIControlEventValueChanged];
    self.refreshControl = refresh;
    [self installSourceBarButtons];
    [self reloadSources];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 设置推入时也要显示右上角入口；每次出现都重装，防止导航栏状态覆盖。
    [self installSourceBarButtons];
    [self lcnp_refreshPage];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width > 0 &&
        fabs(CGRectGetWidth(self.tableView.tableHeaderView.frame) - width) > 1.0) {
        [self rebuildSourceNavigation];
    }
}

- (void)installSourceBarButtons {
    UIBarButtonItem *add = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                             target:self
                             action:@selector(handleAddSource)];
    add.accessibilityLabel = @"添加源";
    UIBarButtonItem *refresh = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                             target:self
                             action:@selector(handleRefreshSources)];
    refresh.accessibilityLabel = @"刷新源";
    UIBarButtonItem *more = nil;
    if (@available(iOS 14.0, *)) {
        __weak typeof(self) weakSelf = self;
        UIMenu *menu = [UIMenu menuWithTitle:@"" children:@[
            [UIAction actionWithTitle:@"添加源"
                                image:[UIImage systemImageNamed:@"plus"]
                           identifier:nil
                              handler:^(UIAction *action) {
                [weakSelf handleAddSource];
            }],
            [UIAction actionWithTitle:@"刷新全部源"
                                image:[UIImage systemImageNamed:@"arrow.clockwise"]
                           identifier:nil
                              handler:^(UIAction *action) {
                [weakSelf handleRefreshSources];
            }],
            [UIAction actionWithTitle:@"打开 LC 原生源页"
                                image:[UIImage systemImageNamed:
                                           @"arrow.uturn.backward.circle"]
                           identifier:nil
                              handler:^(UIAction *action) {
                [[LCNPDesktopManager sharedManager]
                    hideDesktopToNativeInterface];
            }],
        ]];
        more = [[UIBarButtonItem alloc]
            initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]
                    style:UIBarButtonItemStylePlain
                   target:nil action:nil];
        more.menu = menu;
        more.accessibilityLabel = @"源管理";
    }
    self.navigationItem.rightBarButtonItems =
        more != nil ? @[add, refresh, more] : @[add, refresh];
}

- (void)lcnp_refreshPage {
    self.sourceURLs = LCNPStoredSourceURLStrings();
    if (self.selectedSourceURL != nil &&
        ![self.sourceURLs containsObject:self.selectedSourceURL]) {
        self.selectedSourceURL = nil;
    }
    [self reloadSourceTable];
    [self fetchMissingSources];
}

- (void)handlePullRefresh:(UIRefreshControl *)sender {
    [self refreshAllSources];
    [sender endRefreshing];
}

- (void)handleRefreshSources {
    [self refreshAllSources];
}

- (void)reloadSources {
    self.sourceURLs = LCNPStoredSourceURLStrings();
    if (self.selectedSourceURL != nil &&
        ![self.sourceURLs containsObject:self.selectedSourceURL]) {
        self.selectedSourceURL = nil;
    }
    [self reloadSourceTable];
    [self fetchMissingSources];
}

- (void)refreshAllSources {
    [self refreshAllSourcesWithCompletion:nil];
}

- (void)refreshAllSourcesWithCompletion:
        (void (^)(BOOL success, NSString *errorMessage))completion {
    if (completion != nil) {
        if (self.refreshCompletions == nil) {
            self.refreshCompletions = [NSMutableArray array];
        }
        [self.refreshCompletions addObject:[completion copy]];
    }
    self.sourceURLs = LCNPStoredSourceURLStrings();
    [self.sourceMeta removeAllObjects];
    [self.sourceAppsByURL removeAllObjects];
    [self.loadingSourceURLs removeAllObjects];
    if (self.selectedSourceURL != nil &&
        ![self.sourceURLs containsObject:self.selectedSourceURL]) {
        self.selectedSourceURL = nil;
    }
    [self reloadSourceTable];
    [self fetchMissingSources];
    [self finishRefreshCompletionsIfIdle];
}

/// 全部源都拉完（或本来就没源）时回调下拉刷新；有源失败但其余成功
/// 仍算成功刷新，全部失败才报失败。
- (void)finishRefreshCompletionsIfIdle {
    if (self.refreshCompletions.count == 0) return;
    if (self.loadingSourceURLs.count > 0) return;
    for (NSString *url in self.sourceURLs) {
        if (self.sourceMeta[url] == nil) return;
    }
    NSArray *completions = [self.refreshCompletions copy];
    [self.refreshCompletions removeAllObjects];
#if LCNP_IS_FULL
    LCNPStoreAggregatedSourceInfos(self.sourceAppsByURL, self.sourceMeta);
#endif
    BOOL anySuccess = self.sourceURLs.count == 0;
    NSString *firstError = nil;
    for (NSString *url in self.sourceURLs) {
        NSDictionary *meta = self.sourceMeta[url];
        if (meta[@"error"] == nil) {
            anySuccess = YES;
        } else if (firstError == nil) {
            firstError = meta[@"error"];
        }
    }
    for (void (^completion)(BOOL, NSString *) in completions) {
        completion(anySuccess, anySuccess ? nil : firstError);
    }
}

- (NSString *)displayNameForSourceURL:(NSString *)url {
    NSDictionary *meta = self.sourceMeta[url];
    if ([meta[@"name"] length] > 0) return meta[@"name"];
    return [NSURL URLWithString:url].host ?: url;
}

- (void)fetchMissingSources {
    self.prefetchToken += 1;
    NSUInteger token = self.prefetchToken;
    __weak typeof(self) weakSelf = self;
    for (NSString *url in self.sourceURLs) {
        if (self.sourceMeta[url] != nil ||
            [self.loadingSourceURLs containsObject:url]) {
            continue;
        }
        [self.loadingSourceURLs addObject:url];
        LCNPFetchSource(url, ^(NSDictionary *parsed, NSString *errorMessage) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) return;
            [strongSelf.loadingSourceURLs removeObject:url];
            if (strongSelf.prefetchToken != token &&
                strongSelf.sourceMeta[url] != nil) {
                return;
            }
            if (parsed != nil) {
                strongSelf.sourceAppsByURL[url] = parsed[@"apps"] ?: @[];
                strongSelf.sourceMeta[url] = @{
                    @"name": parsed[@"name"] ?: @"",
                    @"count": @([(NSArray *)parsed[@"apps"] count]),
                    @"iconURL": parsed[@"iconURL"] ?: @"",
                };
            } else {
                strongSelf.sourceAppsByURL[url] = @[];
                strongSelf.sourceMeta[url] = @{
                    @"error": errorMessage ?: @"加载失败",
                };
            }
#if LCNP_IS_FULL
            LCNPStoreAggregatedSourceInfos(strongSelf.sourceAppsByURL,
                                           strongSelf.sourceMeta);
#endif
            [strongSelf reloadSourceTable];
            [strongSelf finishRefreshCompletionsIfIdle];
        });
    }
    [self reloadSourceTable];
    [self finishRefreshCompletionsIfIdle];
}

#pragma mark 顶部源导航

- (void)rebuildSourceNavigation {
    CGFloat width = CGRectGetWidth(self.tableView.bounds);
    if (width <= 0) width = CGRectGetWidth([UIScreen mainScreen].bounds);
    CGPoint oldOffset = self.sourceNavigationScrollView.contentOffset;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0,
                                                               width, 52.0)];
    header.backgroundColor = [UIColor clearColor];
    UIScrollView *scroll = [[UIScrollView alloc]
        initWithFrame:CGRectMake(0.0, 6.0, width, 40.0)];
    scroll.showsHorizontalScrollIndicator = NO;
    scroll.showsVerticalScrollIndicator = NO;
    scroll.alwaysBounceHorizontal = YES;
    [header addSubview:scroll];
    self.sourceNavigationScrollView = scroll;

    NSMutableArray<NSString *> *titles = [NSMutableArray arrayWithObject:@"全部"];
    for (NSString *url in self.sourceURLs) {
        [titles addObject:[self displayNameForSourceURL:url]];
    }
    CGFloat x = 16.0;
    for (NSInteger index = 0; index < (NSInteger)titles.count; index++) {
        NSString *title = titles[index];
        BOOL selected = index == 0
            ? self.selectedSourceURL == nil
            : [self.sourceURLs[index - 1] isEqualToString:self.selectedSourceURL];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:title forState:UIControlStateNormal];
        button.titleLabel.font =
            [UIFont systemFontOfSize:15.0
                              weight:selected ? UIFontWeightSemibold
                                              : UIFontWeightRegular];
        button.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [button setTitleColor:selected ? [UIColor whiteColor]
                                       : [UIColor labelColor]
                     forState:UIControlStateNormal];
        button.backgroundColor = selected
            ? [UIColor systemBlueColor]
            : [UIColor colorWithWhite:1.0 alpha:0.20];
        LCNPApplyLiquidGlassEdge(button, 17.0);
        button.contentEdgeInsets = UIEdgeInsetsMake(0.0, 14.0, 0.0, 14.0);
        CGSize titleSize = [title sizeWithAttributes:@{
            NSFontAttributeName: button.titleLabel.font}];
        CGFloat buttonWidth = MIN(168.0, MAX(58.0, titleSize.width + 30.0));
        button.frame = CGRectMake(x, 3.0, buttonWidth, 34.0);
        button.tag = index;
        button.accessibilityLabel = index == 0
            ? @"全部源" : [NSString stringWithFormat:@"源 %@", title];
        button.accessibilityTraits = selected
            ? UIAccessibilityTraitButton | UIAccessibilityTraitSelected
            : UIAccessibilityTraitButton;
        [button addTarget:self action:@selector(handleSourceNavigationButton:)
         forControlEvents:UIControlEventTouchUpInside];
        [scroll addSubview:button];
        x += buttonWidth + 8.0;
    }
    scroll.contentSize = CGSizeMake(MAX(width, x + 8.0), 40.0);
    CGFloat maxOffset = MAX(0.0, scroll.contentSize.width - width);
    scroll.contentOffset = CGPointMake(MIN(oldOffset.x, maxOffset), 0.0);
    self.tableView.tableHeaderView = header;
}

- (void)handleSourceNavigationButton:(UIButton *)sender {
    if (sender.tag <= 0) {
        self.selectedSourceURL = nil;
    } else if (sender.tag - 1 < (NSInteger)self.sourceURLs.count) {
        self.selectedSourceURL = self.sourceURLs[sender.tag - 1];
    }
    [self reloadSourceTable];
    [self fetchMissingSources];
}

- (NSArray<NSDictionary *> *)currentDisplayedApps {
    if (self.selectedSourceURL != nil) {
        NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
        NSString *sourceName =
            [self displayNameForSourceURL:self.selectedSourceURL];
        for (NSDictionary *app in
             self.sourceAppsByURL[self.selectedSourceURL] ?: @[]) {
            NSMutableDictionary *copy = [app mutableCopy];
            copy[@"sourceURL"] = self.selectedSourceURL;
            copy[@"sourceName"] = sourceName;
            [result addObject:copy];
        }
        return result;
    }
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *url in self.sourceURLs) {
        NSString *sourceName = [self displayNameForSourceURL:url];
        for (NSDictionary *app in self.sourceAppsByURL[url] ?: @[]) {
            NSString *key = [NSString stringWithFormat:@"%@|%@|%@",
                app[@"bundleIdentifier"] ?: @"", app[@"downloadURL"] ?: @"",
                app[@"name"] ?: @""];
            if ([seen containsObject:key]) continue;
            [seen addObject:key];
            NSMutableDictionary *copy = [app mutableCopy];
            copy[@"sourceURL"] = url;
            copy[@"sourceName"] = sourceName;
            [result addObject:copy];
        }
    }
    return result;
}

- (void)reloadSourceTable {
    self.displayedApps = [self currentDisplayedApps];
    [self rebuildSourceNavigation];
    [self.tableView reloadData];
}

#pragma mark 添加源

- (void)handleAddSource {
    if (self.presentedViewController != nil) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"添加源"
                         message:@"输入 AltStore 源地址，没写协议会自动补 https。"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"https://example.com/apps.json";
        textField.keyboardType = UIKeyboardTypeURL;
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"添加"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        [weakSelf addSourceFromRawValue:alert.textFields.firstObject.text];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)addSourceFromRawValue:(NSString *)rawValue {
    NSString *url = LCNPNormalizedSourceURLString(rawValue ?: @"");
    if (url.length == 0) {
        LCNPShowAlert(self, @"添加不了", @"源地址读不懂，检查后再试。");
        return;
    }
    NSMutableArray<NSString *> *stored =
        [LCNPStoredSourceURLStrings() mutableCopy];
    if ([stored containsObject:url]) {
        LCNPShowAlert(self, @"已经添加过", @"这个源已经在列表里了。");
        self.selectedSourceURL = url;
        [self reloadSourceTable];
        return;
    }
    [stored addObject:url];
    // LC 原生源页读 standard 的 LCAltStoreSourceURLs（字符串数组），
    // 写同一处，插件与 LC 原生页看到同一份源列表。
    NSUserDefaults *standard = [NSUserDefaults standardUserDefaults];
    [standard setObject:stored forKey:@"LCAltStoreSourceURLs"];
    [standard synchronize];
    self.sourceURLs = stored;
    self.selectedSourceURL = url;
    [self.sourceMeta removeObjectForKey:url];
    [self.sourceAppsByURL removeObjectForKey:url];
    [self reloadSourceTable];
    [self fetchMissingSources];
}

#pragma mark 表格

- (BOOL)selectedSourceIsLoading {
    if (self.selectedSourceURL != nil) {
        return [self.loadingSourceURLs containsObject:self.selectedSourceURL];
    }
    return self.loadingSourceURLs.count > 0;
}

- (NSString *)selectedSourceError {
    if (self.selectedSourceURL == nil) return nil;
    return self.sourceMeta[self.selectedSourceURL][@"error"];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    if (self.selectedSourceURL != nil) {
        return [self displayNameForSourceURL:self.selectedSourceURL];
    }
    return @"全部应用";
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (self.sourceURLs.count == 0) {
        return @"还没有源。点右上角 + 添加源，或打开 LC 原生源页添加。";
    }
    if ([self selectedSourceError].length > 0) {
        return @"点错误行可重试；还不行就回 LC 原生源页看这个源。";
    }
    return @"顶部胶囊切换全部/各源；点应用或「获取」可通过 LC 安装。";
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (self.sourceURLs.count == 0) return 2; // 空状态 + 原生页
    if (self.displayedApps.count == 0) return 2; // 状态行 + 原生页
    return (NSInteger)self.displayedApps.count + 1; // 应用 + 原生页
}

- (UIImage *)iconForURLString:(NSString *)urlString
                     fallback:(UIImage *)fallback {
    if (urlString.length == 0) return fallback;
    UIImage *cached = self.iconCache[urlString];
    if (cached != nil) return cached;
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
                    if (strongSelf == nil) return;
                    [strongSelf.iconLoading removeObject:urlString];
                    UIImage *image = data.length > 0
                        ? [UIImage imageWithData:data] : nil;
                    if (image != nil) {
                        strongSelf.iconCache[urlString] = image;
                        [strongSelf reloadSourceTable];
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

    BOOL isNativeRow = indexPath.row ==
        [self tableView:tableView numberOfRowsInSection:indexPath.section] - 1;
    if (isNativeRow) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"arrow.uturn.backward.circle.fill",
                                  [UIColor systemOrangeColor]),
            @"打开 LC 原生源页", @"隐藏桌面回 LC，在 LC 里管理源");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (self.sourceURLs.count == 0) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"tray.fill", [UIColor systemGrayColor]),
            @"还没有源", @"点右上角 + 添加源");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (self.displayedApps.count == 0) {
        if ([self selectedSourceIsLoading]) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"arrow.down.circle",
                                      [UIColor systemGrayColor]),
                @"正在加载应用…", @"拉取源列表中");
            UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc]
                initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
            [spinner startAnimating];
            cell.accessoryView = spinner;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if ([self selectedSourceError].length > 0) {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"exclamationmark.triangle.fill",
                                      [UIColor systemOrangeColor]),
                @"源加载失败（点按重试）", [self selectedSourceError]);
        } else {
            LCNPConfigureNativeCell(cell,
                LCNPSymbolSquareImage(@"tray.fill", [UIColor systemGrayColor]),
                self.selectedSourceURL != nil ? @"这个源没有应用"
                                              : @"没有可显示的应用",
                @"可点右上角刷新，或回 LC 原生源页查看");
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        return cell;
    }

    NSDictionary *app = self.displayedApps[indexPath.row];
    NSMutableString *detail = [NSMutableString string];
    if ([app[@"version"] length] > 0) {
        [detail appendFormat:@"版本 %@", app[@"version"]];
    }
    if (self.selectedSourceURL == nil && [app[@"sourceName"] length] > 0) {
        if (detail.length > 0) [detail appendString:@" · "];
        [detail appendString:app[@"sourceName"]];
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
    UIButton *getButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [getButton setTitle:@"获取" forState:UIControlStateNormal];
    getButton.titleLabel.font =
        [UIFont systemFontOfSize:15.0 weight:UIFontWeightBold];
    getButton.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.20];
    LCNPApplyLiquidGlassEdge(getButton, 15.0);
    getButton.frame = CGRectMake(0.0, 0.0, 64.0, 30.0);
    getButton.tag = indexPath.row;
    [getButton addTarget:self
                  action:@selector(handleGetButton:)
        forControlEvents:UIControlEventTouchUpInside];
    cell.accessoryView = getButton;
    return cell;
}

- (void)handleGetButton:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)self.displayedApps.count) {
        return;
    }
    [self confirmInstallApp:self.displayedApps[sender.tag]];
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    @try {
        NSInteger rows = [self tableView:tableView
                  numberOfRowsInSection:indexPath.section];
        if (indexPath.row == rows - 1) {
            [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
            return;
        }
        if (self.displayedApps.count == 0) {
            if ([self selectedSourceError].length > 0) {
                if (self.selectedSourceURL != nil) {
                    [self.sourceMeta removeObjectForKey:self.selectedSourceURL];
                    [self.sourceAppsByURL removeObjectForKey:self.selectedSourceURL];
                }
                [self reloadSourceTable];
                [self fetchMissingSources];
            }
            return;
        }
        if (indexPath.row < (NSInteger)self.displayedApps.count) {
            [self confirmInstallApp:self.displayedApps[indexPath.row]];
        }
    } @catch (NSException *exception) {
    }
}

- (void)confirmInstallApp:(NSDictionary *)app {
    NSString *downloadURL = app[@"downloadURL"];
    if (downloadURL.length == 0) {
        LCNPShowAlert(self, @"没有下载地址",
                      @"这个应用没给下载地址，请回 LC 原生源页安装。");
        return;
    }
    if (self.presentedViewController != nil) return;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:app[@"name"]
                         message:@"通过 LC 安装这个应用？"
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"安装"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *action) {
        @try {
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
@property (nonatomic, assign) BOOL showsSeparator;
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
    self.showsSeparator = showsSeparator;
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
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:17.0
                                                            weight:UIImageSymbolWeightSemibold];
        [button setImage:[UIImage systemImageNamed:symbol
                                 withConfiguration:configuration]
                forState:UIControlStateNormal];
    }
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

@interface LCNPModulesViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *modules;
- (void)reloadModules;
- (NSArray<NSURL *> *)tweakDirectoryURLs;
- (void)installModuleBarButtons;
- (void)handleRefreshModules;
- (void)handleImportModule;
- (void)handleNewModuleFolder;
- (NSURL *)primaryTweakDirectoryURL;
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
    [self reloadModules];
}

- (void)installModuleBarButtons {
    UIBarButtonItem *refresh = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                             target:self
                             action:@selector(handleRefreshModules)];
    refresh.accessibilityLabel = @"刷新模块";
    UIBarButtonItem *add = nil;
    UIBarButtonItem *more = nil;
    if (@available(iOS 14.0, *)) {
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
            initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                 target:nil action:nil];
        add.menu = addMenu;
        add.accessibilityLabel = @"添加模块";

        UIMenu *moreMenu = [UIMenu menuWithTitle:@"" children:@[
            [UIAction actionWithTitle:@"刷新"
                                image:[UIImage systemImageNamed:@"arrow.clockwise"]
                           identifier:nil
                              handler:^(UIAction *action) {
                [weakSelf handleRefreshModules];
            }],
            [UIAction actionWithTitle:@"打开 LC 原生模块页"
                                image:[UIImage systemImageNamed:
                                           @"arrow.uturn.backward.circle"]
                           identifier:nil
                              handler:^(UIAction *action) {
                [[LCNPDesktopManager sharedManager]
                    hideDesktopToNativeInterface];
            }],
        ]];
        more = [[UIBarButtonItem alloc]
            initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]
                    style:UIBarButtonItemStylePlain
                   target:nil action:nil];
        more.menu = moreMenu;
        more.accessibilityLabel = @"模块管理";
    } else {
        add = [[UIBarButtonItem alloc]
            initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                 target:self
                                 action:@selector(handleImportModule)];
        add.accessibilityLabel = @"导入模块";
    }
    self.navigationItem.rightBarButtonItems =
        more != nil ? @[add, refresh, more] : @[add, refresh];
}

- (void)handleRefreshModules {
    [self reloadModules];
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
            [imported addObject:name];
        } else {
            [failed addObject:name];
        }
    }
    [self reloadModules];
    if (imported.count > 0 && failed.count == 0) {
        LCNPShowAlert(self, @"已导入",
            [NSString stringWithFormat:@"%@ 已放进 Tweaks 目录。签名/生效请按 LC 原生模块页流程，下次打开 LC 或进应用时加载。",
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

- (void)documentPickerWasCancelled:
    (UIDocumentPickerViewController *)controller {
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
                    @"isFolder": @(isFolder),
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
        return @"没读到 Tweaks 目录里的模块。点右上角 + 导入模块，或回 LC 原生模块页导入。";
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
    if ([module[@"isFolder"] boolValue]) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"folder.fill", [UIColor systemBlueColor]),
            module[@"name"], @"文件夹 · 在 LC 原生模块页打开管理");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }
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
    if (indexPath.row >= (NSInteger)self.modules.count ||
        [self.modules[indexPath.row][@"isFolder"] boolValue]) {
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

#pragma mark - 应用设置（LC 原生设置页复刻）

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
    self.tableView.separatorInset = UIEdgeInsetsMake(0.0, 57.0, 0.0, 0.0);
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self
                                                      action:@selector(handleDone)];
}

- (void)handleDone {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSArray<NSDictionary *> *)toggleRows {
    return @[
        @{@"title": @"隐藏应用", @"key": @"isHidden",
          @"symbol": @"eye.slash.fill", @"color": [UIColor systemGrayColor],
          @"detail": @"桌面不再显示，在 LC 里取消隐藏"},
        @{@"title": @"锁定应用", @"key": @"isLocked",
          @"symbol": @"lock.fill", @"color": [UIColor systemOrangeColor],
          @"detail": @"打开时需要面容/密码验证"},
        @{@"title": @"需要 JIT", @"key": @"isJITNeeded",
          @"symbol": @"bolt.fill", @"color": [UIColor systemYellowColor],
          @"detail": @"启动时需要 JIT 支持"},
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"应用";
    if (section == 1) return @"多任务";
    return @"容器";
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return (NSInteger)[self toggleRows].count + 1;
    if (section == 1) return 1;
    return MAX(1, (NSInteger)[LCNPEnv containersForApp:self.app].count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"LCNPAppSettingCell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:@"LCNPAppSettingCell"];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSDictionary *info = [LCNPEnv appInfoDictionaryForApp:self.app];

    if (indexPath.section == 0 && indexPath.row < (NSInteger)[self toggleRows].count) {
        NSDictionary *row = [self toggleRows][indexPath.row];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(row[@"symbol"], row[@"color"]),
            row[@"title"], row[@"detail"]);
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        toggle.tag = indexPath.row;
        toggle.on = [info[row[@"key"]] boolValue];
        [toggle addTarget:self
                   action:@selector(handleToggle:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return cell;
    }
    if (indexPath.section == 0) {
        NSString *detail = [NSString stringWithFormat:@"%@ · 版本 %@",
            self.app.bundleId.length > 0 ? self.app.bundleId : self.app.folderName,
            self.app.versionString.length > 0 ? self.app.versionString : @"未知"];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"app.fill", [UIColor systemBlueColor]),
            self.app.displayName ?: @"应用", detail);
        return cell;
    }
    if (indexPath.section == 1) {
        NSInteger specified = [info[@"MultitaskSpecified"] integerValue];
        // 插件默认多任务：未指定即开；只有单独指定为否/经典模式才关。
        BOOL multitask = specified != 1 && ![info[@"classicMode"] boolValue];
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"macwindow.badge.plus",
                                  [UIColor systemPurpleColor]),
            @"以多任务模式启动",
            specified == 0 ? @"插件默认开启，多客体保活" : @"已为此应用单独指定");
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        toggle.tag = 100;
        toggle.on = multitask;
        [toggle addTarget:self
                   action:@selector(handleToggle:)
         forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
        return cell;
    }
    NSArray<NSDictionary *> *containers = [LCNPEnv containersForApp:self.app];
    if (containers.count == 0) {
        LCNPConfigureNativeCell(cell,
            LCNPSymbolSquareImage(@"shippingbox.fill",
                                  [UIColor systemGrayColor]),
            @"没有容器", @"首次启动时 LC 会自动创建");
        return cell;
    }
    NSDictionary *container = containers[indexPath.row];
    LCNPConfigureNativeCell(cell,
        LCNPSymbolSquareImage(@"shippingbox.fill", [UIColor systemTealColor]),
        container[@"name"], container[@"folderName"]);
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.accessoryType =
        [container[@"folderName"] isEqualToString:
            [LCNPEnv selectedContainerFolderNameForApp:self.app]]
            ? UITableViewCellAccessoryCheckmark
            : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 2) {
        return;
    }
    NSArray<NSDictionary *> *containers = [LCNPEnv containersForApp:self.app];
    if (indexPath.row < 0 || indexPath.row >= (NSInteger)containers.count) {
        return;
    }
    [LCNPEnv setSelectedContainerFolderName:
        containers[indexPath.row][@"folderName"] forApp:self.app];
    [tableView reloadData];
    if (self.onChanged != nil) {
        self.onChanged();
    }
}

- (void)handleToggle:(UISwitch *)sender {
    @try {
        BOOL success = NO;
        if (sender.tag == 100) {
            success = [LCNPEnv setAppInfoValue:sender.isOn ? @2 : @1
                                        forKey:@"MultitaskSpecified"
                                           app:self.app];
        } else if (sender.tag >= 0 &&
                   sender.tag < (NSInteger)[self toggleRows].count) {
            NSString *key = [self toggleRows][sender.tag][@"key"];
            success = [LCNPEnv setAppInfoValue:@(sender.isOn)
                                        forKey:key
                                           app:self.app];
        }
        if (!success) {
            sender.on = !sender.isOn;
            LCNPShowAlert(self, @"改不了", @"写入应用设置失败，请回 LC 原生界面操作。");
            return;
        }
        [self.tableView reloadData];
        if (self.onChanged != nil) {
            self.onChanged();
        }
    } @catch (NSException *exception) {
        sender.on = !sender.isOn;
    }
}

@end


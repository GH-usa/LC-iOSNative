// LCNPSettings.m
// LC原生插件（LC-iOSNative）v0.2
// 模块开关 + 设置/源/模块三页。风格照 iOS 原生（系统设置式分组列表、系统字体、
// SF Symbols），不照抄 LC 界面。全部防御性：读不到 LC 数据给中文空状态，绝不闪退。

#import "LCNPSettings.h"
#import "LCNPDesktop.h"

static NSString *const LCNPRepoURLString = @"https://github.com/boshao1996/LC-iOSNative";
static NSString *const LCNPReleasesAPIURLString =
    @"https://api.github.com/repos/boshao1996/LC-iOSNative/releases/latest";

#pragma mark - 模块开关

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

+ (BOOL)desktopEnabled { return [self boolForKey:@"module.desktop"]; }
+ (BOOL)launchAnimationEnabled { return [self boolForKey:@"module.launchAnimation"]; }
+ (BOOL)closeGestureEnabled { return [self boolForKey:@"module.closeGesture"]; }
+ (BOOL)dockEnabled { return [self boolForKey:@"module.dock"]; }
+ (BOOL)searchEnabled { return [self boolForKey:@"module.search"]; }

+ (void)setDesktopEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.desktop"]; }
+ (void)setLaunchAnimationEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.launchAnimation"]; }
+ (void)setCloseGestureEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.closeGesture"]; }
+ (void)setDockEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.dock"]; }
+ (void)setSearchEnabled:(BOOL)enabled { [self setBool:enabled forKey:@"module.search"]; }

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

/// 版本号比较：按数字段逐段比（"0.10" > "0.2"），解析不了按不新处理。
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
    self.title = @"设置";
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
}

#pragma mark 数据

- (NSArray<NSDictionary *> *)switchRows {
    return @[
        @{@"title": @"桌面", @"detail": @"关掉后回 LC 原生界面，点浮动「桌面」按钮可临时回来改",
          @"key": @"desktop"},
        @{@"title": @"进应用动画", @"detail": @"点图标放大进入应用；关掉直接打开",
          @"key": @"launchAnimation"},
        @{@"title": @"关闭手势", @"detail": @"多任务/经典模式底部上滑回桌面",
          @"key": @"closeGesture"},
        @{@"title": @"Dock", @"detail": @"桌面底部玻璃 Dock", @"key": @"dock"},
        @{@"title": @"搜索", @"detail": @"桌面搜索入口", @"key": @"search"},
    ];
}

- (BOOL)valueForSwitchKey:(NSString *)key {
    if ([key isEqualToString:@"desktop"]) return [LCNPSettings desktopEnabled];
    if ([key isEqualToString:@"launchAnimation"]) return [LCNPSettings launchAnimationEnabled];
    if ([key isEqualToString:@"closeGesture"]) return [LCNPSettings closeGestureEnabled];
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
        } else if ([key isEqualToString:@"closeGesture"]) {
            [LCNPSettings setCloseGestureEnabled:enabled];
        } else if ([key isEqualToString:@"dock"]) {
            [LCNPSettings setDockEnabled:enabled];
        } else if ([key isEqualToString:@"search"]) {
            [LCNPSettings setSearchEnabled:enabled];
        }
        // 即时生效：桌面/Dock/搜索马上刷新；关闭手势由客体轮询下一轮拾取，
        // 经典客体里已显示的 home 条要下次进应用才消失。
        [[LCNPDesktopManager sharedManager] applyModuleSettings];
    } @catch (NSException *exception) {
        // 开关异常不崩，界面下次进来按存的值显示。
    }
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"模块开关";
    if (section == 1) return @"更新";
    return @"关于";
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"开关即时生效；经典模式里已打开应用的关闭手势下次进应用生效。";
    }
    return nil;
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return (NSInteger)[self switchRows].count;
    if (section == 1) return 3;
    return 2;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) {
        NSDictionary *row = [self switchRows][indexPath.row];
        UITableViewCell *cell = LCNPCell(tableView, @"LCNPSwitchCell",
                                         UITableViewCellStyleSubtitle);
        cell.textLabel.text = row[@"title"];
        cell.detailTextLabel.text = row[@"detail"];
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
    UITableViewCell *cell = LCNPCell(tableView, @"LCNPValueCell",
                                     UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"当前版本";
            cell.detailTextLabel.text =
                [NSString stringWithFormat:@"LC-iOSNative v%@", LCNPVersion];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (indexPath.row == 1) {
            cell.textLabel.text = self.checkingUpdate ? @"正在检查更新…" : @"检查 LC-iOSNative 更新";
            cell.detailTextLabel.text = @"从 GitHub Releases 查新版";
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        } else {
            cell.textLabel.text = @"仓库地址（点按复制）";
            cell.detailTextLabel.text = LCNPRepoURLString;
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        }
    } else {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"回 LC 原生界面";
            cell.detailTextLabel.text = @"隐藏桌面，点浮动「桌面」按钮回来";
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        } else {
            cell.textLabel.text = LCNPDisplayName;
            cell.detailTextLabel.text =
                [NSString stringWithFormat:@"版本 v%@ · 桌面 / 进应用 / 关闭应用",
                                           LCNPVersion];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    @try {
        if (indexPath.section == 1 && indexPath.row == 1) {
            [self checkForUpdate];
        } else if (indexPath.section == 1 && indexPath.row == 2) {
            [UIPasteboard generalPasteboard].string = LCNPRepoURLString;
            LCNPShowAlert(self, @"已复制", @"仓库地址已复制到剪贴板。");
        } else if (indexPath.section == 2 && indexPath.row == 0) {
            [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
        }
    } @catch (NSException *exception) {
        // 点按异常不崩。
    }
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

@interface LCNPSourcesViewController ()
@property (nonatomic, strong) NSArray<NSString *> *sourceURLs;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *sourceNames;
@property (nonatomic, copy) NSString *openedSourceURL;
@property (nonatomic, copy) NSString *openedSourceName;
@property (nonatomic, strong) NSArray<NSDictionary *> *openedApps;
@property (nonatomic, assign) BOOL loadingApps;
@end

@implementation LCNPSourcesViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"源";
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.sourceNames = [NSMutableDictionary dictionary];
    [self reloadSources];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.openedSourceURL == nil) {
        [self reloadSources];
    }
}

- (void)reloadSources {
    @try {
        // LC 源存储：standardUserDefaults 的 LCAltStoreSourceURLs（字符串数组）。
        NSMutableArray<NSString *> *urls = [NSMutableArray array];
        for (NSUserDefaults *defaults in
             @[[NSUserDefaults standardUserDefaults], [LCNPEnv pluginDefaults]]) {
            id stored = [defaults objectForKey:@"LCAltStoreSourceURLs"];
            if (![stored isKindOfClass:[NSArray class]]) {
                continue;
            }
            for (id item in (NSArray *)stored) {
                if ([item isKindOfClass:[NSString class]] &&
                    [(NSString *)item length] > 0 &&
                    ![urls containsObject:(NSString *)item]) {
                    [urls addObject:(NSString *)item];
                }
            }
        }
        self.sourceURLs = urls;
    } @catch (NSException *exception) {
        self.sourceURLs = @[];
    }
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView
titleForHeaderInSection:(NSInteger)section {
    if (self.openedSourceURL != nil) {
        return self.openedSourceName.length > 0 ? self.openedSourceName : @"源应用";
    }
    return @"已添加的源";
}

- (NSString *)tableView:(UITableView *)tableView
titleForFooterInSection:(NSInteger)section {
    if (self.openedSourceURL != nil) {
        return @"点应用可通过 LC 安装。";
    }
    if (self.sourceURLs.count == 0) {
        return @"没读到 LC 已添加的源。先在 LC 原生源页添加源，再回来这里看。";
    }
    return @"点一个源看它的应用列表。";
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    if (self.openedSourceURL != nil) {
        return (NSInteger)self.openedApps.count + 1; // + 返回行
    }
    return (NSInteger)self.sourceURLs.count + 1; // + 兜底入口行
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = LCNPCell(tableView, @"LCNPSourceCell",
                                     UITableViewCellStyleSubtitle);
    cell.accessoryView = nil;
    if (self.openedSourceURL != nil) {
        if (indexPath.row == 0) {
            cell.textLabel.text = @"‹ 返回源列表";
            cell.detailTextLabel.text = self.loadingApps ? @"正在加载应用…" : nil;
            cell.accessoryType = UITableViewCellAccessoryNone;
            return cell;
        }
        NSDictionary *app = self.openedApps[indexPath.row - 1];
        cell.textLabel.text = app[@"name"];
        NSMutableString *detail = [NSMutableString string];
        if ([app[@"version"] length] > 0) {
            [detail appendFormat:@"版本 %@", app[@"version"]];
        }
        if ([app[@"subtitle"] length] > 0) {
            if (detail.length > 0) [detail appendString:@" · "];
            [detail appendString:app[@"subtitle"]];
        }
        cell.detailTextLabel.text = detail;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }
    if (indexPath.row < (NSInteger)self.sourceURLs.count) {
        NSString *url = self.sourceURLs[indexPath.row];
        NSString *name = self.sourceNames[url];
        cell.textLabel.text = name.length > 0 ? name : [NSURL URLWithString:url].host ?: url;
        cell.detailTextLabel.text = url;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text = @"打开 LC 原生源页";
        cell.detailTextLabel.text = @"隐藏桌面回 LC，在 LC 里管理源";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    @try {
        if (self.openedSourceURL != nil) {
            if (indexPath.row == 0) {
                self.openedSourceURL = nil;
                self.openedApps = @[];
                [self reloadSources];
                return;
            }
            NSDictionary *app = self.openedApps[indexPath.row - 1];
            [self confirmInstallApp:app];
            return;
        }
        if (indexPath.row < (NSInteger)self.sourceURLs.count) {
            [self openSourceAtURL:self.sourceURLs[indexPath.row]];
        } else {
            [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
        }
    } @catch (NSException *exception) {
        // 点按异常不崩。
    }
}

- (void)openSourceAtURL:(NSString *)urlString {
    if (self.loadingApps) {
        return;
    }
    self.openedSourceURL = urlString;
    self.openedSourceName = self.sourceNames[urlString];
    self.openedApps = @[];
    self.loadingApps = YES;
    [self.tableView reloadData];
    __weak typeof(self) weakSelf = self;
    @try {
        NSURL *url = [NSURL URLWithString:urlString];
        if (url == nil) {
            self.loadingApps = NO;
            LCNPShowAlert(self, @"源地址不对", @"这个源的地址读不懂，请回 LC 原生源页检查。");
            return;
        }
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        request.timeoutInterval = 20.0;
        NSURLSessionDataTask *task = [[NSURLSession sharedSession]
            dataTaskWithRequest:request
              completionHandler:^(NSData *data, NSURLResponse *response,
                                  NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf == nil ||
                    ![strongSelf.openedSourceURL isEqualToString:urlString]) {
                    return;
                }
                strongSelf.loadingApps = NO;
                @try {
                    if (error != nil || data == nil) {
                        LCNPShowAlert(strongSelf, @"源加载失败",
                                      @"网络连不上这个源，请检查网络或代理后重试。");
                        [strongSelf.tableView reloadData];
                        return;
                    }
                    id json = [NSJSONSerialization JSONObjectWithData:data
                                                              options:0
                                                                error:NULL];
                    if (![json isKindOfClass:[NSDictionary class]]) {
                        LCNPShowAlert(strongSelf, @"源加载失败",
                                      @"这个源返回的内容读不懂。");
                        [strongSelf.tableView reloadData];
                        return;
                    }
                    NSDictionary *source = (NSDictionary *)json;
                    NSString *name = LCNPStringFromObject(source[@"name"]);
                    if (name.length > 0) {
                        strongSelf.openedSourceName = name;
                        strongSelf.sourceNames[urlString] = name;
                    }
                    NSMutableArray<NSDictionary *> *apps = [NSMutableArray array];
                    id rawApps = source[@"apps"];
                    if ([rawApps isKindOfClass:[NSArray class]]) {
                        for (id rawApp in (NSArray *)rawApps) {
                            if (![rawApp isKindOfClass:[NSDictionary class]]) {
                                continue;
                            }
                            NSDictionary *appDict = (NSDictionary *)rawApp;
                            NSString *appName =
                                LCNPStringFromObject(appDict[@"name"]) ?: @"未命名应用";
                            NSString *version =
                                LCNPStringFromObject(appDict[@"version"]) ?: @"";
                            NSString *downloadURL =
                                LCNPStringFromObject(appDict[@"downloadURL"]) ?: @"";
                            id versions = appDict[@"versions"];
                            if ([versions isKindOfClass:[NSArray class]] &&
                                [(NSArray *)versions count] > 0) {
                                id first = [(NSArray *)versions firstObject];
                                if ([first isKindOfClass:[NSDictionary class]]) {
                                    if (version.length == 0) {
                                        version = LCNPStringFromObject(
                                            [(NSDictionary *)first objectForKey:@"version"]) ?: @"";
                                    }
                                    if (downloadURL.length == 0) {
                                        downloadURL = LCNPStringFromObject(
                                            [(NSDictionary *)first objectForKey:@"downloadURL"]) ?: @"";
                                    }
                                }
                            }
                            [apps addObject:@{
                                @"name": appName,
                                @"version": version,
                                @"subtitle": LCNPStringFromObject(appDict[@"subtitle"]) ?: @"",
                                @"downloadURL": downloadURL,
                            }];
                        }
                    }
                    strongSelf.openedApps = apps;
                    [strongSelf.tableView reloadData];
                    if (apps.count == 0) {
                        LCNPShowAlert(strongSelf, @"这个源没有应用",
                                      @"源里没读到应用列表，可回 LC 原生源页查看。");
                    }
                } @catch (NSException *exception) {
                    LCNPShowAlert(strongSelf, @"源加载失败", @"读源时出错，请稍后再试。");
                    [strongSelf.tableView reloadData];
                }
            });
        }];
        [task resume];
    } @catch (NSException *exception) {
        self.loadingApps = NO;
        LCNPShowAlert(self, @"源加载失败", @"读源时出错，请稍后再试。");
    }
}

- (void)confirmInstallApp:(NSDictionary *)app {
    NSString *downloadURL = app[@"downloadURL"];
    if (downloadURL.length == 0) {
        LCNPShowAlert(self, @"没有下载地址", @"这个应用没给下载地址，请回 LC 原生源页安装。");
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
                LCNPShowAlert(weakSelf, @"安装失败", @"拼不出安装链接，请回 LC 原生源页安装。");
            }
        } @catch (NSException *exception) {
            LCNPShowAlert(weakSelf, @"安装失败", @"安装时出错，请回 LC 原生源页安装。");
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
    self.title = @"模块";
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    [self reloadModules];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadModules];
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
    if (indexPath.row >= (NSInteger)self.modules.count) {
        cell.textLabel.text = @"打开 LC 原生 Tweaks 页";
        cell.detailTextLabel.text = @"隐藏桌面回 LC，在 LC 里管理模块";
        cell.accessoryView = nil;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }
    NSDictionary *module = self.modules[indexPath.row];
    cell.textLabel.text = module[@"name"];
    long long bytes = [module[@"size"] longLongValue];
    NSString *sizeText = [NSByteCountFormatter stringFromByteCount:bytes
                                                        countStyle:NSByteCountFormatterCountStyleFile];
    BOOL enabled = [module[@"enabled"] boolValue];
    cell.detailTextLabel.text =
        [NSString stringWithFormat:@"%@ · %@", sizeText, enabled ? @"已启用" : @"已停用"];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.accessoryType = UITableViewCellAccessoryNone;
    UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    toggle.tag = indexPath.row;
    toggle.on = enabled;
    // TweakLoader 是 LC 加载器本身，停用会让全部插件失效，不给关。
    toggle.enabled = ![module[@"name"] isEqualToString:@"TweakLoader.dylib"];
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

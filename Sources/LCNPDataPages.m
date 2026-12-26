// LCNPDataPages.m
// 存储管理 / 数据管理（插件自绘版本）。

#import "LCNPDataPages.h"
#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#pragma mark - 通用工具

static NSString *LCNPDPBytes(unsigned long long bytes) {
    NSByteCountFormatter *formatter = [[NSByteCountFormatter alloc] init];
    formatter.countStyle = NSByteCountFormatterCountStyleFile;
    return [formatter stringFromByteCount:(long long)bytes];
}

static NSString *LCNPDPTrimmedSizeText(unsigned long long bytes) {
    if (bytes <= 0) return @"0 KB";
    return LCNPDPBytes(bytes);
}

/// 单文件 / 整目录占用（不跟随符号链接）。
static unsigned long long LCNPDPItemSize(NSURL *url) {
    if (url == nil) return 0;
    NSString *path = url.path;
    if (path.length == 0) return 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDirectory = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDirectory]) return 0;
    if (!isDirectory) {
        NSNumber *size = nil;
        [url getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        return size.unsignedLongLongValue;
    }
    unsigned long long total = 0;
    NSArray *keys = @[ NSURLFileSizeKey, NSURLIsDirectoryKey,
                       NSURLIsSymbolicLinkKey ];
    NSDirectoryEnumerator *enumerator =
        [fm enumeratorAtURL:url
 includingPropertiesForKeys:keys
                    options:0
               errorHandler:^BOOL(NSURL *item, NSError *error) { return YES; }];
    for (NSURL *item in enumerator) {
        NSNumber *isLink = nil;
        [item getResourceValue:&isLink forKey:NSURLIsSymbolicLinkKey error:nil];
        if (isLink.boolValue) continue;
        NSNumber *isDir = nil;
        [item getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        if (isDir.boolValue) continue;
        NSNumber *size = nil;
        [item getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        total += size.unsignedLongLongValue;
    }
    return total;
}

static unsigned long long LCNPPDPathSize(NSString *path) {
    if (path.length == 0) return 0;
    return LCNPDPItemSize([NSURL fileURLWithPath:path]);
}

static NSString *LCNPDPHomePath(void) { return NSHomeDirectory(); }

static NSString *LCNPDPPrivateDataBase(void) {
    return [[LCNPDPHomePath() stringByAppendingPathComponent:@"Documents"]
            stringByAppendingPathComponent:@"Data/Application"];
}

static NSString *LCNPDPSharedDataBase(void) {
    id groupPath = LCNPCallObjectClassMethod(@"LCSharedUtils", @"appGroupPath");
    if (![groupPath isKindOfClass:[NSString class]] ||
        [(NSString *)groupPath length] == 0) {
        return nil;
    }
    return [(NSString *)groupPath
            stringByAppendingPathComponent:@"LiveContainer/Data/Application"];
}

static NSArray<NSString *> *LCNPDPContainerFolderNames(LCNPAppModel *app) {
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    if (app.dataUUID.length > 0) [names addObject:app.dataUUID];
    if (app.folderName.length > 0) [names addObject:app.folderName];
    for (NSDictionary *container in [LCNPEnv containersForApp:app]) {
        NSString *folder = container[@"folderName"];
        if ([folder isKindOfClass:[NSString class]] && folder.length > 0) {
            [names addObject:folder];
        }
    }
    return names.array;
}

/// 返回该 App 已存在的数据容器目录（私有 + 共享）。
static NSArray<NSString *> *LCNPDPContainerPaths(LCNPAppModel *app) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    NSArray<NSString *> *names = LCNPDPContainerFolderNames(app);
    if (names.count == 0) return paths;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *base in @[ LCNPDPPrivateDataBase(),
                              LCNPDPSharedDataBase() ?: @"" ]) {
        if (base.length == 0) continue;
        for (NSString *name in names) {
            NSString *path = [base stringByAppendingPathComponent:name];
            BOOL isDir = NO;
            if ([fm fileExistsAtPath:path isDirectory:&isDir] && isDir) {
                [paths addObject:path];
            }
        }
    }
    return paths;
}

static UIAlertController *LCNPDPConfirm(NSString *title, NSString *message,
                                        NSString *confirmTitle,
                                        void (^handler)(void)) {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:confirmTitle
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        if (handler) handler();
    }]];
    return alert;
}

static void LCNPDPToast(UIViewController *controller, NSString *text) {
    if (controller.view.window == nil) return;
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    label.textColor = [UIColor whiteColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.78];
    label.layer.cornerRadius = 12;
    label.layer.masksToBounds = YES;
    CGSize size = [label sizeThatFits:CGSizeMake(260, 200)];
    label.frame = CGRectMake(0, 0, size.width + 28, size.height + 18);
    label.center = CGPointMake(CGRectGetMidX(controller.view.bounds),
                               CGRectGetMidY(controller.view.bounds));
    label.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin |
                             UIViewAutoresizingFlexibleRightMargin |
                             UIViewAutoresizingFlexibleTopMargin |
                             UIViewAutoresizingFlexibleBottomMargin;
    label.alpha = 0;
    [controller.view addSubview:label];
    [UIView animateWithDuration:0.18 animations:^{ label.alpha = 1; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.4 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.25 animations:^{ label.alpha = 0; }
                         completion:^(BOOL finished) { [label removeFromSuperview]; }];
    });
}

#pragma mark - 存储条目

@interface LCNPStorageEntry : NSObject
@property (nonatomic, strong) LCNPAppModel *app;
@property (nonatomic, assign) unsigned long long bundleSize;
@property (nonatomic, assign) unsigned long long dataSize;
@property (nonatomic, assign) unsigned long long tmpSize;
@property (nonatomic, copy) NSArray<NSString *> *containerPaths;
@property (nonatomic, readonly) unsigned long long totalSize;
@end

@implementation LCNPStorageEntry
- (unsigned long long)totalSize {
    return self.bundleSize + self.dataSize;
}
@end

#pragma mark - 存储管理页

@interface LCNPStorageDetailViewController : UITableViewController
@property (nonatomic, strong) LCNPStorageEntry *entry;
@property (nonatomic, strong) NSArray<NSString *> *containerPaths;
@end

@interface LCNPStorageViewController : UITableViewController
@property (nonatomic, strong) NSArray<LCNPStorageEntry *> *entries;
@property (nonatomic, assign) unsigned long long totalBytes;
@property (nonatomic, assign) unsigned long long freeBytes;
@property (nonatomic, assign) unsigned long long capacityBytes;
@property (nonatomic, assign) BOOL computing;
@end

@implementation LCNPStorageViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"存储管理";
    self.tableView.rowHeight = 56;
    [self startComputing];
}

- (void)startComputing {
    self.computing = YES;
    [self.tableView reloadData];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<LCNPAppModel *> *apps =
            [[LCNPDesktopManager sharedManager] installedAppsForSwitcherIconLookup];
        NSMutableArray<LCNPStorageEntry *> *entries = [NSMutableArray array];
        for (LCNPAppModel *app in apps) {
            LCNPStorageEntry *entry = [[LCNPStorageEntry alloc] init];
            entry.app = app;
            entry.bundleSize = LCNPDPItemSize(app.appURL);
            NSArray<NSString *> *containers = LCNPDPContainerPaths(app);
            entry.containerPaths = containers;
            unsigned long long data = 0;
            unsigned long long tmp = 0;
            for (NSString *container in containers) {
                data += LCNPPDPathSize(container);
                tmp += LCNPPDPathSize([container stringByAppendingPathComponent:@"tmp"]);
            }
            entry.dataSize = data;
            entry.tmpSize = tmp;
            [entries addObject:entry];
        }
        [entries sortUsingComparator:^NSComparisonResult(LCNPStorageEntry *a,
                                                         LCNPStorageEntry *b) {
            if (a.totalSize == b.totalSize) return NSOrderedSame;
            return a.totalSize > b.totalSize ? NSOrderedAscending : NSOrderedDescending;
        }];
        unsigned long long total = 0;
        for (LCNPStorageEntry *entry in entries) total += entry.totalSize;
        NSDictionary *attributes =
            [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory()
                                                                    error:nil];
        unsigned long long freeBytes =
            [attributes[NSFileSystemFreeSize] unsignedLongLongValue];
        unsigned long long capacity =
            [attributes[NSFileSystemSize] unsignedLongLongValue];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.entries = entries;
            self.totalBytes = total;
            self.freeBytes = freeBytes;
            self.capacityBytes = capacity;
            self.computing = NO;
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    return (NSInteger)self.entries.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"总览";
    if (self.computing) return @"应用（统计中…）";
    return [NSString stringWithFormat:@"应用（%lu）", (unsigned long)self.entries.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        if (self.computing) return @"正在统计各 App 的占用空间…";
        if (self.capacityBytes > 0) {
            return [NSString stringWithFormat:@"设备共 %@，剩余 %@。",
                    LCNPDPBytes(self.capacityBytes), LCNPDPBytes(self.freeBytes)];
        }
        return nil;
    }
    return @"每个 App 的数字包含主程序、数据容器（临时文件也计入数据容器）。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:@"cell"];
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.detailTextLabel.text = nil;
    cell.imageView.image = nil;
    if (indexPath.section == 0) {
        UIListContentConfiguration *content =
            [UIListContentConfiguration valueCellConfiguration];
        if (indexPath.row == 0) {
            content.text = @"应用总占用";
            content.secondaryText = self.computing ? @"统计中…" : LCNPDPBytes(self.totalBytes);
            content.image = [UIImage systemImageNamed:@"internaldrive"];
            content.imageProperties.tintColor = [UIColor systemBlueColor];
        } else {
            content.text = @"可用空间";
            content.secondaryText = self.capacityBytes > 0
                ? LCNPDPBytes(self.freeBytes) : @"—";
            content.image = [UIImage systemImageNamed:@"externaldrive"];
            content.imageProperties.tintColor = [UIColor systemGreenColor];
        }
        cell.contentConfiguration = content;
        return cell;
    }
    LCNPStorageEntry *entry = self.entries[(NSUInteger)indexPath.row];
    UIListContentConfiguration *content =
        [UIListContentConfiguration subtitleCellConfiguration];
    content.text = entry.app.effectiveDisplayName.length > 0
        ? entry.app.effectiveDisplayName : entry.app.folderName;
    content.secondaryText = [NSString stringWithFormat:@"%@　主程序 %@ · 数据 %@",
                             LCNPDPBytes(entry.totalSize),
                             LCNPDPBytes(entry.bundleSize),
                             LCNPDPBytes(entry.dataSize)];
    content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
    content.image = entry.app.iconImage
        ?: [UIImage systemImageNamed:@"app.dashed"];
    content.imageProperties.maximumSize = CGSizeMake(30, 30);
    content.imageProperties.cornerRadius = 7;
    cell.contentConfiguration = content;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;
    if ((NSUInteger)indexPath.row >= self.entries.count) return;
    LCNPStorageDetailViewController *detail =
        [[LCNPStorageDetailViewController alloc] init];
    detail.entry = self.entries[(NSUInteger)indexPath.row];
    [self.navigationController pushViewController:detail animated:YES];
}

@end
/// 重新统计一个 App 的占用（列表和明细页共用）。
static unsigned long long LCNPDPClearDirectory(NSString *path) {
    if (path.length == 0) return 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir) return 0;
    unsigned long long freed = 0;
    for (NSString *item in [fm contentsOfDirectoryAtPath:path error:nil]) {
        NSString *child = [path stringByAppendingPathComponent:item];
        freed += LCNPPDPathSize(child);
        [fm removeItemAtPath:child error:nil];
    }
    return freed;
}

static LCNPStorageEntry *LCNPDPBuildEntry(LCNPAppModel *app) {
    LCNPStorageEntry *entry = [[LCNPStorageEntry alloc] init];
    entry.app = app;
    entry.bundleSize = LCNPDPItemSize(app.appURL);
    NSArray<NSString *> *containers = LCNPDPContainerPaths(app);
    entry.containerPaths = containers;
    unsigned long long data = 0;
    unsigned long long tmp = 0;
    for (NSString *path in containers) {
        data += LCNPDPItemSize([NSURL fileURLWithPath:path]);
        tmp += LCNPDPItemSize([NSURL fileURLWithPath:[path stringByAppendingPathComponent:@"tmp"]]);
    }
    entry.dataSize = data;
    entry.tmpSize = tmp;
    return entry;
}

#pragma mark - 存储明细页

@implementation LCNPStorageDetailViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.entry.app.effectiveDisplayName.length > 0
        ? self.entry.app.effectiveDisplayName : @"应用";
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.containerPaths = LCNPDPContainerPaths(self.entry.app);
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"]
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(recompute)];
}

- (void)recompute {
    self.navigationItem.rightBarButtonItem.enabled = NO;
    LCNPAppModel *app = self.entry.app;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        LCNPStorageEntry *fresh = LCNPDPBuildEntry(app);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.entry = fresh;
            self.containerPaths = fresh.containerPaths;
            self.navigationItem.rightBarButtonItem.enabled = YES;
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 4 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"占用明细" : @"操作";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section != 0) return nil;
    return @"「数据容器」包含该 App 的文档、缓存与临时文件；临时文件是其中的一部分。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"detail"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"detail"];
    }
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
    if (indexPath.section == 0) {
        NSString *title = @"";
        unsigned long long value = 0;
        switch (indexPath.row) {
            case 0: title = @"主程序"; value = self.entry.bundleSize; break;
            case 1: title = @"数据容器"; value = self.entry.dataSize; break;
            case 2: title = @"其中临时文件"; value = self.entry.tmpSize; break;
            default: title = @"合计"; value = self.entry.totalSize; break;
        }
        content.text = title;
        content.secondaryText = LCNPDPBytes(value);
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        content.text = @"清理临时文件";
        content.textProperties.color = [UIColor systemRedColor];
        content.image = [UIImage systemImageNamed:@"trash"];
        content.imageProperties.tintColor = [UIColor systemRedColor];
    }
    cell.contentConfiguration = content;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 1) return;
    [self confirmCleanTmp];
}

- (void)confirmCleanTmp {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清理临时文件"
                                                                  message:@"删除该 App 数据容器里的 tmp 内容，不影响文档与设置。"
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"清理" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [weakSelf cleanTmpNow];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)cleanTmpNow {
    NSArray<NSString *> *containers = self.containerPaths;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        unsigned long long freed = 0;
        for (NSString *path in containers) {
            freed += LCNPDPClearDirectory([path stringByAppendingPathComponent:@"tmp"]);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf recompute];
            UIAlertController *done = [UIAlertController alertControllerWithTitle:@"已清理"
                                                                         message:[NSString stringWithFormat:@"释放了 %@。", LCNPDPBytes(freed)]
                                                                  preferredStyle:UIAlertControllerStyleAlert];
            [done addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [weakSelf presentViewController:done animated:YES completion:nil];
        });
    });
}

@end
#pragma mark - 数据管理页

@interface LCNPDataPageViewController : UITableViewController
@property (nonatomic, assign) unsigned long long tmpBytes;
@property (nonatomic, assign) unsigned long long cacheBytes;
@property (nonatomic, assign) BOOL computing;
@end

@implementation LCNPDataPageViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"数据管理";
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.clockwise"]
                                         style:UIBarButtonItemStylePlain
                                        target:self
                                        action:@selector(refreshData)];
}

- (void)refreshData {
    self.computing = YES;
    [self.tableView reloadData];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        unsigned long long tmp = LCNPPDPathSize(NSTemporaryDirectory());
        unsigned long long cache = LCNPPDPathSize([LCNPDPHomePath() stringByAppendingPathComponent:@"Library/Caches"]);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.tmpBytes = tmp;
            self.cacheBytes = cache;
            self.computing = NO;
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"清理" : @"目录";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section != 0) return nil;
    return @"只清理 LiveContainer 自身的临时文件与缓存；AppGroup 迁移、游离数据文件夹等操作仍请用原生「数据管理」。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"cell"];
    }
    UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
    if (indexPath.section == 0) {
        BOOL isTmp = indexPath.row == 0;
        content.text = isTmp ? @"临时文件" : @"缓存";
        content.secondaryText = self.computing ? @"计算中…"
            : LCNPDPBytes(isTmp ? self.tmpBytes : self.cacheBytes);
        content.image = [UIImage systemImageNamed:isTmp ? @"clock.arrow.circlepath" : @"archivebox"];
        content.imageProperties.tintColor = isTmp ? [UIColor systemOrangeColor] : [UIColor systemTealColor];
    } else {
        BOOL copy = indexPath.row == 0;
        content.text = copy ? @"复制 LiveContainer 目录路径" : @"在 Filza 中打开";
        content.image = [UIImage systemImageNamed:copy ? @"doc.on.doc" : @"folder"];
        content.imageProperties.tintColor = [UIColor systemBlueColor];
    }
    cell.contentConfiguration = content;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 1) {
        NSString *path = LCNPDPHomePath();
        if (indexPath.row == 0) {
            UIPasteboard.generalPasteboard.string = path;
            [self lcndpToast:@"路径已复制"];
        } else if ([[UIApplication sharedApplication] canOpenURL:[NSURL URLWithString:@"filza://"]]) {
            NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"filza://%@", path]];
            [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        } else {
            UIPasteboard.generalPasteboard.string = path;
            [self lcndpToast:@"未安装 Filza，路径已复制"];
        }
        return;
    }
    BOOL isTmp = indexPath.row == 0;
    NSString *target = isTmp
        ? [LCNPDPHomePath() stringByAppendingPathComponent:@"tmp"]
        : [LCNPDPHomePath() stringByAppendingPathComponent:@"Library/Caches"];
    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:isTmp ? @"清理临时文件？" : @"清理缓存？"
                         message:@"只删除目录里的文件，目录本身保留。"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"清理" style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            unsigned long long freed = LCNPDPClearDirectory(target);
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf lcndpToast:[NSString stringWithFormat:@"已清理 %@", LCNPDPBytes(freed)]];
                [weakSelf refreshData];
            });
        });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)lcndpToast:(NSString *)text {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.82];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 2;
    label.layer.cornerRadius = 12;
    label.clipsToBounds = YES;
    [label sizeToFit];
    CGRect frame = label.frame;
    frame.size.width += 32;
    frame.size.height += 20;
    frame.origin.x = (self.view.bounds.size.width - frame.size.width) / 2;
    frame.origin.y = self.view.bounds.size.height - frame.size.height - 120;
    label.frame = frame;
    label.alpha = 0;
    [self.view addSubview:label];
    [UIView animateWithDuration:0.18 animations:^{ label.alpha = 1; } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.25 delay:1.6 options:0 animations:^{ label.alpha = 0; }
                         completion:^(BOOL finished) { [label removeFromSuperview]; }];
    }];
}

@end

UIViewController *LCNPStoragePageCreate(void) {
    return [[LCNPStorageViewController alloc] init];
}

UIViewController *LCNPDataPageCreate(void) {
    return [[LCNPDataPageViewController alloc] init];
}

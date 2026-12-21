// LCNPSettings.h
// LC原生插件（LC-iOSNative）v1
// 模块开关（存插件自己的 defaults，默认全开）与 iOS 原生列表风设置界面、更新检查。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "LCNPCommon.h"

NS_ASSUME_NONNULL_BEGIN

/// 角标重算后发此通知，桌面刷新图标/文件夹/源标签角标。
extern NSString *const LCNPBadgeCountsChangedNotification;

/// 模块开关。全部默认开；读取防御性，任何异常按开处理，绝不因开关判断闪退。
@interface LCNPSettings : NSObject

+ (BOOL)desktopEnabled;
+ (BOOL)launchAnimationEnabled;
+ (BOOL)closeGestureEnabled;
+ (BOOL)dockEnabled;
+ (BOOL)searchEnabled;
/// 悬浮球：默认关（主动开才出现，不打扰）；进应用显示、点按回桌面。
+ (BOOL)floatingBallEnabled;

+ (void)setDesktopEnabled:(BOOL)enabled;
+ (void)setLaunchAnimationEnabled:(BOOL)enabled;
+ (void)setCloseGestureEnabled:(BOOL)enabled;
+ (void)setDockEnabled:(BOOL)enabled;
+ (void)setSearchEnabled:(BOOL)enabled;
+ (void)setFloatingBallEnabled:(BOOL)enabled;

/// 自定义桌面背景：选图压缩后存插件 defaults（应用组），桌面启动/设置后读取。
/// 没设过返回 nil（桌面用默认渐变）；存取防御性，失败返回 NO/nil 不崩。
+ (nullable UIImage *)customWallpaperImage;
+ (BOOL)hasCustomWallpaper;
+ (BOOL)setCustomWallpaperImage:(UIImage *)image;
+ (void)clearCustomWallpaper;

/// 更新角标（替代数据）：lc-src 核实 LC 不存客体通知角标数，
/// 角标改用「源里有更高版本可更新」：该应用角标 1，文件夹合计，
/// 源标签显示可更新总数。桌面扫描/源拉取后喂数据进来重算，
/// 更新装好后版本对齐角标自动消失，不残留。
+ (void)noteInstalledAppsForBadges:(NSArray<LCNPAppModel *> *)apps;
+ (void)resetSourceVersionsForBadges;
+ (void)noteSourceAppsForBadges:(NSArray<NSDictionary *> *)apps;
+ (NSInteger)badgeCountForAppFolderName:(NSString *)folderName;
+ (NSInteger)totalUpdateBadgeCount;

@end

/// 设置页（iOS 原生分组列表风）：模块开关、检查更新、当前版本与仓库地址、回 LC 原生界面。
/// 放在桌面底部标签栏第四页；编辑模式顶部「插件设置」也切到这一页。
/// 不在桌面加设置图标，避免占网格位与应用图标打架。
@interface LCNPSettingsViewController : UITableViewController
/// 切到该标签时刷新（子 VC 切页只改 hidden，viewWillAppear 不会再来）。
- (void)lcnp_refreshPage;
@end

/// 源页（iOS 原生列表风）：读 LC 已添加的软件源，点源看应用列表并可安装。
@interface LCNPSourcesViewController : UITableViewController
- (void)lcnp_refreshPage;
@end

/// 模块页（iOS 原生列表风）：Tweaks 目录 dylib 列表，可启用/停用（.disabled 后缀机制）。
@interface LCNPModulesViewController : UITableViewController
- (void)lcnp_refreshPage;
@end

NS_ASSUME_NONNULL_END

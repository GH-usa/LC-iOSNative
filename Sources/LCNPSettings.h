// LCNPSettings.h
// LC原生插件（LC-iOSNative）v0.2
// 模块开关（存插件自己的 defaults，默认全开）与 iOS 原生列表风设置界面、更新检查。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "LCNPCommon.h"

NS_ASSUME_NONNULL_BEGIN

/// 模块开关。全部默认开；读取防御性，任何异常按开处理，绝不因开关判断闪退。
@interface LCNPSettings : NSObject

+ (BOOL)desktopEnabled;
+ (BOOL)launchAnimationEnabled;
+ (BOOL)closeGestureEnabled;
+ (BOOL)dockEnabled;
+ (BOOL)searchEnabled;

+ (void)setDesktopEnabled:(BOOL)enabled;
+ (void)setLaunchAnimationEnabled:(BOOL)enabled;
+ (void)setCloseGestureEnabled:(BOOL)enabled;
+ (void)setDockEnabled:(BOOL)enabled;
+ (void)setSearchEnabled:(BOOL)enabled;

@end

/// 设置页（iOS 原生分组列表风）：模块开关、检查更新、当前版本与仓库地址、回 LC 原生界面。
/// 放在桌面底部标签栏第四页；长按空白菜单「插件设置」也切到这一页。
/// 不在桌面加设置图标，避免占网格位与应用图标打架。
@interface LCNPSettingsViewController : UITableViewController
@end

/// 源页（iOS 原生列表风）：读 LC 已添加的软件源，点源看应用列表并可安装。
@interface LCNPSourcesViewController : UITableViewController
@end

/// 模块页（iOS 原生列表风）：Tweaks 目录 dylib 列表，可启用/停用（.disabled 后缀机制）。
@interface LCNPModulesViewController : UITableViewController
@end

NS_ASSUME_NONNULL_END

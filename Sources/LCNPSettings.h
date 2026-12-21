// LCNPSettings.h
// LC原生插件（LC-iOSNative）v1
// 模块开关（存插件自己的 defaults，默认全开）与 iOS 原生列表风设置界面、更新检查。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "LCNPCommon.h"

NS_ASSUME_NONNULL_BEGIN

/// 桌面布局：三合一九套。0 为极简图标（原原生桌面，旧存值不迁移），
/// 1 为 iOS 桌面网格，其余按三合一规格补齐。
typedef NS_ENUM(NSInteger, LCNPDesktopLayoutMode) {
    LCNPDesktopLayoutModeNative = 0,          // 极简图标模式
    LCNPDesktopLayoutModeSanHeYiGrid = 1,    // iOS 桌面网格
    LCNPDesktopLayoutModeAnimeCard = 2,      // 二次元游戏卡片
    LCNPDesktopLayoutModeHorizontalCover = 3,// 横向游戏封面
    LCNPDesktopLayoutModeLargePoster = 4,    // 大型海报展示
    LCNPDesktopLayoutModeBannerTiles = 5,    // 横幅磁贴
    LCNPDesktopLayoutModeCollectionFolders = 6, // 聚合文件夹
    LCNPDesktopLayoutModeFeaturedGrid = 7,   // 精选混合桌面
    LCNPDesktopLayoutModeNativeList = 8,     // 原版列表
};

/// 模块开关（桌面默认常开、无开关）。全部默认开；读取防御性，任何异常按开处理，绝不因开关判断闪退。
@interface LCNPSettings : NSObject

+ (BOOL)launchAnimationEnabled;
+ (BOOL)floatingBallEnabled;
+ (BOOL)dockEnabled;
+ (BOOL)searchEnabled;
+ (LCNPDesktopLayoutMode)desktopLayoutMode;
+ (NSString *)nameForDesktopLayoutMode:(LCNPDesktopLayoutMode)mode;
/// 布局密度（三合一式）：0 标准 / 1 舒适 / 2 紧凑 / 3 超紧凑。
+ (NSInteger)desktopLayoutDensity;
+ (NSString *)nameForDesktopLayoutDensity:(NSInteger)density;
+ (CGFloat)desktopLayoutDensityFactor;

+ (void)setLaunchAnimationEnabled:(BOOL)enabled;
+ (void)setFloatingBallEnabled:(BOOL)enabled;
+ (void)setDockEnabled:(BOOL)enabled;
+ (void)setSearchEnabled:(BOOL)enabled;
+ (void)setDesktopLayoutMode:(LCNPDesktopLayoutMode)mode;
+ (void)setDesktopLayoutDensity:(NSInteger)density;

/// 悬浮球可调项（插件 defaults 持久化，改完由悬浮球管理器即时套用）。
+ (CGFloat)floatingBallDiameter;
+ (CGFloat)floatingBallOpacity;
+ (BOOL)floatingBallIdleFadeEnabled;
+ (CGFloat)floatingBallIdleFadeAlpha;
+ (NSTimeInterval)floatingBallIdleFadeDelay;
+ (BOOL)floatingBallEdgeSnapEnabled;
+ (NSTimeInterval)floatingBallEdgeSnapDelay;
+ (BOOL)floatingBallRedDotBlinkEnabled;
+ (void)setFloatingBallDiameter:(CGFloat)value;
+ (void)setFloatingBallOpacity:(CGFloat)value;
+ (void)setFloatingBallIdleFadeEnabled:(BOOL)enabled;
+ (void)setFloatingBallIdleFadeAlpha:(CGFloat)value;
+ (void)setFloatingBallIdleFadeDelay:(NSTimeInterval)value;
+ (void)setFloatingBallEdgeSnapEnabled:(BOOL)enabled;
+ (void)setFloatingBallEdgeSnapDelay:(NSTimeInterval)value;
+ (void)setFloatingBallRedDotBlinkEnabled:(BOOL)enabled;
+ (nullable NSData *)customWallpaperData;
/// 保存/清除自定义背景。图片写文件（不塞 NSUserDefaults，避免大图同步失败），
/// 成功返回 YES，调用方失败时给中文提示。
+ (BOOL)setCustomWallpaperData:(nullable NSData *)data;

@end

/// 设置页（iOS 原生分组列表风）：源/模块入口、模块开关、检查更新、
/// 当前版本与仓库地址、回 LC 原生界面。桌面「设置」图标点开，
/// 源/模块在设置导航栈里推入、返回回设置；左上角回桌面。
@interface LCNPSettingsViewController : UITableViewController
@property (nonatomic, copy, nullable) void (^onBackToDesktop)(void);
@property (nonatomic, copy, nullable) void (^onOpenSources)(void);
@property (nonatomic, copy, nullable) void (^onOpenModules)(void);
@property (nonatomic, copy, nullable) void (^onOpenFloatingBall)(void);
- (void)lcnp_refreshPage;
@end

/// 悬浮球设置页：开关、手势说明、大小/透明度、闲置淡化、贴边吸附、红点闪烁。
@interface LCNPFloatingBallSettingsViewController : UITableViewController
- (void)lcnp_refreshPage;
@end

/// 软件源管理（照 Jonny SourceBox 四页：软件源 / 软件 / 更新 / 下载）：
/// 源列表与 LC 已添加源同步，含搜索、多选批量、更新检查、分段下载与派发安装。
@interface LCNPSourcesViewController : UIViewController
- (void)lcnp_refreshPage;
/// 重新拉全部源（App 更新页下拉刷新用）；全部完成（成功或失败）后回调，
/// 成功时源应用信息已全量存好并广播 LCNPSourceVersionsUpdated。
- (void)refreshAllSourcesWithCompletion:
    (nullable void (^)(BOOL success, NSString *_Nullable errorMessage))completion;
@end

/// App 更新页（原生 App Store 风）：可用更新（源版本>已装，按钮「更新」
/// 走 LC 源下载安装）+ 最近更新（版本变化记录，按钮「打开」清蓝点）；
/// 下拉刷新重新拉全部源，无新版显示已是最新。
@interface LCNPAppUpdatesViewController : UIViewController
@property (nonatomic, strong) NSArray<LCNPAppModel *> *installedApps;
@property (nonatomic, copy, nullable) void (^onBackToDesktop)(void);
@property (nonatomic, copy, nullable) void (^onOpenApp)(LCNPAppModel *app);
@property (nonatomic, copy, nullable) void (^onRefreshSources)
    (void (^completion)(BOOL success, NSString *_Nullable errorMessage));
- (void)lcnp_refreshPage;
@end

/// 模块页（iOS 原生列表风）：Tweaks 目录 dylib 列表，可启用/停用（.disabled 后缀机制）。
@interface LCNPModulesViewController : UITableViewController
- (void)lcnp_refreshPage;
@end

/// 应用设置（LC 原生设置页复刻）：隐藏/锁定/JIT/多任务/容器，写 LCAppInfo.plist。
/// 长按图标 LC 原生菜单「设置」打开。
@interface LCNPAppSettingsViewController : UITableViewController
@property (nonatomic, strong) LCNPAppModel *app;
@property (nonatomic, copy, nullable) void (^onChanged)(void);
- (instancetype)initWithApp:(LCNPAppModel *)app;
@end

NS_ASSUME_NONNULL_END

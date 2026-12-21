// LCNPCommon.h
// LC原生插件（LC-iOSNative）v1
// 宿主判定、私有 API 防御调用、应用模型与扫描、启动与回首页。
// 只用公开 UIKit/Foundation API；私有 API 一律运行时防御调用。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

// 闪退隔离变体（build.sh 用 -DLCNP_VARIANT=<n> 区分，同批十二包）：
//   0 = 完整版（默认，LC-iOSNative_v1.dylib）
//   1 = A 对照：constructor 完全不做事，只验证 dylib 装载本身
//   2 = B 只轮询：只装宿主轮询/home 条，不装桌面窗口
//   3 = C 完整关延后：完整功能，但彻底关上滑延后包裹
//   4 = D 空桌面不扫描：装桌面窗口+空网格+标签栏，不扫应用/不填充/
//       不生成图标/不读文件夹与自定义壁纸
//   5 = E 只建窗：只建透明空窗口不装桌面 VC，其余轮询照常
//   6 = F 只扫描不填充：扫应用并登记结果，网格/Dock 保持空；
//       文件夹/角标/自定义壁纸全关
//   7 = G 填充占位不读图标：按扫描顺序填充网格/Dock，图标全占位、
//       不读包内图标文件；文件夹/角标/自定义壁纸全关
//   8 = H 填充读图标关其余：同 G 填充并读包内图标文件；
//       文件夹对账/角标/自定义壁纸全关
//   9 = I 只填网格不建 Dock：同 G 占位填充网格，Dock 不建格；
//       文件夹/角标/自定义壁纸全关
//  10 = J 只建 Dock 不填网格：Dock 建 4 格占位，网格保持空；
//       文件夹/角标/自定义壁纸全关
//  11 = K 网格极简格：同 I 不建 Dock，网格用纯 UIView 色块填充
//       （无标签/无手势/无图标视图）；文件夹/角标/自定义壁纸全关
#ifndef LCNP_VARIANT
#define LCNP_VARIANT 0
#endif
#if LCNP_VARIANT < 0 || LCNP_VARIANT > 11
#error "LCNP_VARIANT must be 0 through 11"
#endif

NS_ASSUME_NONNULL_BEGIN

/// 插件版本号（显示用）。
extern NSString *const LCNPVersion;
/// 插件显示名。
extern NSString *const LCNPDisplayName;
/// NSUserDefaults 键前缀。
extern NSString *const LCNPDefaultsPrefix;

#pragma mark - 应用模型

@interface LCNPAppModel : NSObject

/// .app 文件夹名（含 .app 后缀），启动 URL 的 bundle-name 参数用它。
@property (nonatomic, copy) NSString *folderName;
/// 显示名（CFBundleDisplayName / CFBundleName / 文件夹名兜底）。
@property (nonatomic, copy) NSString *displayName;
/// CFBundleIdentifier，取不到为空串。
@property (nonatomic, copy) NSString *bundleId;
/// CFBundleShortVersionString，取不到为空串。
@property (nonatomic, copy) NSString *versionString;
/// .app 包目录 URL。
@property (nonatomic, copy) NSURL *appURL;
/// LCAppInfo 里的 LCDataUUID，取不到为空串。
@property (nonatomic, copy) NSString *dataUUID;
/// LCAppInfo 里的 lastLaunched，没有为 nil。
@property (nonatomic, copy, nullable) NSDate *lastLaunched;
@property (nonatomic, assign) BOOL isLocked;
@property (nonatomic, assign) BOOL isJITNeeded;
/// 是否来自私有目录（同名时私有优先）。
@property (nonatomic, assign) BOOL isFromPrivateDirectory;

/// 图标（带缓存；没加载到返回 nil，格子露蓝色圆角底占位）。
/// 只读包内图标文件，主线程分片加载；后台调用只返回缓存。
- (nullable UIImage *)iconImage;
/// 仅查缓存的图标，没有返回 nil（不触发加载）。
- (nullable UIImage *)cachedIconImage;
/// 占位不给图，恒返回 nil（零尺寸空图进 UIImageView 是闪退嫌疑，已去掉）。
- (nullable UIImage *)placeholderIconImage;

@end

#pragma mark - 环境与私有 API

@interface LCNPEnv : NSObject

/// 是否 LiveProcess（isLiveProcess == YES）。这种进程里什么都不做。
+ (BOOL)isLiveProcess;
/// 是否宿主进程（全部条件满足才算，任一不满足返回 NO）。
+ (BOOL)isHostProcess;
/// 是否经典模式客体进程（lcGuestAppId 非空且非 LiveProcess）。
+ (BOOL)isClassicGuestProcess;
/// 三合一插件是否在场（LCATEntry / LCOrbitCore 任一类存在）。
+ (BOOL)isSanHeYiPresent;

/// 当前 LC 的 URL scheme，取不到返回 nil。
+ (nullable NSString *)currentAppURLScheme;
/// 拼启动 URL：scheme://livecontainer-launch?bundle-name=<文件夹名>。
+ (nullable NSURL *)launchURLForFolderName:(NSString *)folderName;
/// 打开启动 URL。completion 在主线程回调，success 表示系统是否成功打开。
+ (void)launchAppWithFolderName:(NSString *)folderName
                     completion:(nullable void (^)(BOOL success))completion;

/// 经典客体回首页 API 是否可用（决定要不要显示 home 条）。
+ (BOOL)canReturnToHostHome;
/// 经典客体回 LC 首页。成功返回 YES。
+ (BOOL)returnToHostHome;

/// 私有/共享应用目录（涉及私有 API 与 scheme 判定，须在主线程取好再交给后台扫描）。
+ (nullable NSURL *)privateApplicationsURL;
+ (nullable NSURL *)sharedApplicationsURL;
/// 扫描全部应用（同步耗时，须在后台队列调用）。已排序、去重、过滤隐藏与 32 位翻译层。
/// 后台只做文件/plist 扫描建模，不加载图标；图标回主线程分片加载。
+ (NSArray<LCNPAppModel *> *)scanAppsWithPrivateApplicationsURL:(nullable NSURL *)privateURL
                                     sharedApplicationsURL:(nullable NSURL *)sharedURL;
/// 便利入口：当场解析目录再扫描（解析目录涉及私有 API，调用方应在主线程；桌面刷新走上面的分工版）。
+ (NSArray<LCNPAppModel *> *)scanApps;
/// 隐藏应用（编辑桌面减号用）：把 isHidden=YES 写进该应用 LCAppInfo.plist
/// （与 LC 本体 setIsHidden 同一机制，保留其余键，二进制 plist 原子写并回读校验）。
/// 成功返回 YES；路径异常/写失败/回读不符返回 NO，调用方给中文提示。
+ (BOOL)hideApp:(LCNPAppModel *)app;
/// 写 LCAppInfo.plist 一个键（保留其余键，二进制原子写并回读校验；value 为 nil 则删键）。
+ (BOOL)setAppInfoValue:(nullable id)value
                 forKey:(NSString *)key
                    app:(LCNPAppModel *)app;
/// 插件自己的 defaults（优先 LC 应用组，宿主与经典客体进程能读到同一份开关；
/// 取不到应用组时退回 standardUserDefaults）。永不返回 nil。
+ (NSUserDefaults *)pluginDefaults;

/// 前台 UIWindowScene，取不到返回 nil。
+ (nullable UIWindowScene *)foregroundWindowScene;
/// 全部场景里的全部 window（含本插件自己的）。
+ (NSArray<UIWindow *> *)allWindows;
/// 当前 key window（遍历场景找 isKeyWindow），取不到返回 nil。
+ (nullable UIWindow *)currentKeyWindow;

@end

#pragma mark - 防御式私有调用工具（供各模块复用）

/// 类是否存在。
BOOL LCNPClassExists(NSString *className);
/// 防御调用无参类方法返回 BOOL。类/方法不存在返回 fallback。
BOOL LCNPCallBoolClassMethod(NSString *className, NSString *selectorName, BOOL fallback);
/// 防御调用无参类方法返回对象。类/方法不存在或异常返回 nil。
id _Nullable LCNPCallObjectClassMethod(NSString *className, NSString *selectorName);
/// 防御调用无参实例方法返回对象。
id _Nullable LCNPCallObjectInstanceMethod(id _Nullable target, NSString *selectorName);
/// 防御调用无参实例方法（void 返回）。成功发出调用返回 YES。
BOOL LCNPCallVoidInstanceMethod(id _Nullable target, NSString *selectorName);
/// KVC 防御取值（异常返回 nil）。
id _Nullable LCNPValueForKeySafe(id _Nullable target, NSString *key);
/// 把任意对象尽量转成非空字符串（NSString 原样，NSURL 取 path，其他返回 nil）。
NSString *_Nullable LCNPStringFromObject(id _Nullable object);

NS_ASSUME_NONNULL_END

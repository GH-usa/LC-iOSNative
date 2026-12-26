#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 尝试替用户「按一下」LC 原生列表里某个 App 的卸载入口。
/// 成功返回 YES（LC 自己的卸载确认框已被弹出）；失败返回 NO，
/// reason 会带回失败卡在哪一步，便于界面提示与排查。
FOUNDATION_EXPORT BOOL LCNPNativeUninstallTriggerForAppName(NSString *displayName);
FOUNDATION_EXPORT BOOL LCNPNativeUninstallTriggerForAppNameDetailed(NSString *displayName,
                                                                   NSString *_Nullable *_Nullable reason);
/// 用「显示名 + bundle id」定位；bundle id 是 LC 行副标题里一定能搜到的串，
/// 比显示名靠谱（显示名可能被 LC 加工过）。
FOUNDATION_EXPORT BOOL LCNPNativeUninstallTriggerForAppIdentity(NSString *displayName,
                                                               NSString *_Nullable bundleId,
                                                               NSString *_Nullable *_Nullable reason);

/// 目标行没被 SwiftUI 实例化时，用滚动把它「滚」出来：每次向前推进一屏。
FOUNDATION_EXPORT BOOL LCNPNativeSearchListForApp(NSString *displayName, NSString *bundleId);
FOUNDATION_EXPORT void LCNPNativeSearchListClear(void);
FOUNDATION_EXPORT void LCNPNativeScheduleSearchCleanup(NSString *bundlePath);
FOUNDATION_EXPORT void LCNPNativeScrollListReset(void);
FOUNDATION_EXPORT BOOL LCNPNativeScrollListAdvance(void);

/// 触发之后用来确认「LC 真的把确认框弹出来了」；否则回退文字引导。
FOUNDATION_EXPORT BOOL LCNPNativeAlertIsPresented(void);

NS_ASSUME_NONNULL_END
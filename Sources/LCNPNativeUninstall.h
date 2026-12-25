#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 尝试替用户「按一下」LC 原生列表里某个 App 的卸载入口。
/// 成功返回 YES（LC 自己的卸载确认框已被弹出）；失败返回 NO，
/// reason 会带回失败卡在哪一步，便于界面提示与排查。
FOUNDATION_EXPORT BOOL LCNPNativeUninstallTriggerForAppName(NSString *displayName);
FOUNDATION_EXPORT BOOL LCNPNativeAlertIsPresented(void);
FOUNDATION_EXPORT BOOL LCNPNativeUninstallTriggerForAppNameDetailed(NSString *displayName,
                                                                   NSString *_Nullable *_Nullable reason);

NS_ASSUME_NONNULL_END
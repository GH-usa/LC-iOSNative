#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 尝试替用户「按一下」LC 原生列表里某个 App 的卸载入口：
/// 自动取到 AppBanner 的上下文菜单，执行其中 destructive（卸载）动作，
/// 从而弹出 LC 自己的卸载确认框 —— 之后由 LC 完成删除并更新它的 SwiftUI
/// 内存模型，插件桌面与原生列表天然一致。
///
/// 任何一步对不上（类名、方法签名、菜单结构变化）都返回 NO，由调用方
/// 回退到「切原生列表 + 文字提示」的老流程。
FOUNDATION_EXPORT BOOL LCNPNativeUninstallTriggerForAppName(NSString *displayName);

NS_ASSUME_NONNULL_END
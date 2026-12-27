// LCNPLaunchShield.h
// 冷启动遮罩 + 安装弹窗重定向（宿主进程）
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装 swizzle（幂等，可在 +load / constructor 里尽早调用）
void LCNPLaunchShieldInstall(void);

/// 已经有宿主窗口可见但遮罩没建起来时，补一张遮罩
void LCNPLaunchShieldEnsure(void);

/// 插件桌面已经画好，淡出遮罩
void LCNPLaunchShieldReveal(void);

NS_ASSUME_NONNULL_END
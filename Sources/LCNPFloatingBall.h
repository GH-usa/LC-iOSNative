// LCNPFloatingBall.h
// LC原生插件（LC-iOSNative）v1
// 三合一微珠悬浮球核心适配：桌面与应用内都显示；单击回首页（桌面）、
// 双击新布局、三击 iPad 布局、长按 iPhone 布局；设置靠桌面齿轮图标进入。
// 闲置淡化、贴边吸附、可拖动。
// 只搬悬浮球/悬浮坞/多任务布局核心，不带主题、源与更新等无关功能。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface LCNPFloatingBallManager : NSObject

+ (instancetype)sharedManager;

/// 宿主进程：同步客体可见性并刷新悬浮球（桌面与应用内都显示）。
- (void)syncHostGuestVisible:(BOOL)guestVisible;
/// 经典客体进程：安装悬浮球（场景未就绪时等回前台重试）。
- (void)installClassicFloatingBall;
/// 设置开关变化后即时生效（宿主侧马上显隐；经典客体下次进应用生效）。
- (void)applyEnabledSetting;

@end

NS_ASSUME_NONNULL_END

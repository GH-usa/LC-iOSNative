// LCNPFloatingBall.h
// LC原生插件（LC-iOSNative）v1
// 三合一微珠悬浮球核心适配：桌面与应用内都显示；单击回应用页、
// 双击原生堆叠应用切换器、长按进插件设置、拖动移动；三击无动作。
// 闲置淡化、贴边吸附（露出大半颗，保证看得见）。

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

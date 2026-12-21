// LCNPFloatingBall.h
// LC原生插件（LC-iOSNative）v1
// 悬浮球：原液态玻璃白环红点（默认 44pt，大小/不透明度/闲置淡化/贴边/
// 红点设置恢复）；单击展开竖列（图标与球同大）、双击应用切换卡、长按关闭全部
// 应用、拖动四边吸附、闲置淡化→贴边露半→完全隐藏摸屏恢复。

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

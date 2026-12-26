#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 右边缘把手（移植自 LCOS 的 edge bar）：
/// - 屏幕右侧边缘一条 5×40pt 的白色玻璃条 + 12%（最多 46pt）宽的触摸区；
/// - 贴边向上滑：在「插件桌面」和「LC 原生界面」之间切换（等价 LCOS 的切壳）；
/// - 轻点：只闪一下把手，作为视觉提示；
/// - 平时淡出（alpha 0.18），手指碰到边缘或切换时亮起。
@interface LCNPEdgeHandle : NSObject

/// 宿主进程里调用一次即可；内部自行找 scene、建窗口。
+ (void)install;

/// 是否已经挂上（调试用）。
+ (BOOL)isInstalled;

@end

NS_ASSUME_NONNULL_END
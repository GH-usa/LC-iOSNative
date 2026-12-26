//
//  LCNPMultitaskGesture.h
//  右边缘左滑手势：松手回主页，滑出去后按住停顿 0.5s 打开多任务。
//  桌面双击、右边缘把手等其它入口手势已全部取消，只保留这一个。
//

#import <UIKit/UIKit.h>

@interface LCNPMultitaskGesture : NSObject

/// 手势窗口是否已建好。
+ (BOOL)isInstalled;
/// 安装（内含重试与 scene 激活补挂，可重复调用）。
+ (void)install;
/// 在已有视图（桌面 / 客体窗口的 rootView）上再挂一份识别器做兜底。
+ (void)installOnView:(UIView *)view;

@end
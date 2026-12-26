//
//  LCNPMultitaskGesture.h
//  多任务手势：从屏幕右边缘向左滑，打开应用切换卡。
//  桌面双击、右边缘把手等其它入口手势已全部取消，只保留这一个。
//

#import <Foundation/Foundation.h>

@interface LCNPMultitaskGesture : NSObject

/// 手势窗口是否已建好。
+ (BOOL)isInstalled;
/// 安装（内含重试与 scene 激活补挂，可重复调用）。
+ (void)install;

@end
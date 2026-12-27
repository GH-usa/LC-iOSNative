//
//  LCNPMultitaskGesture.h
//  右边缘左滑手势：松手回主页，滑出去后按住停顿 0.5s 打开多任务。
//  桌面双击、右边缘把手等其它入口手势已全部取消，只保留这一个。
//

#import <Foundation/Foundation.h>

@interface LCNPMultitaskGesture : NSObject

/// 手势窗口是否已建好。
+ (BOOL)isInstalled;
/// 安装（内含重试与 scene 激活补挂，可重复调用）。
+ (void)install;
/// 微珠左滑等外部入口：直接打开切换器（不跳回桌面）。
+ (void)lcnpHandleSwitcherSwipeRequest;

@end
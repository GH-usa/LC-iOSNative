// LCNPReturnGesture.h
// 悬浮球移除后的“回桌面”手势：双指向上滑。
// 只在经典客体进程安装（与旧悬浮球同一进程），纯旁听、不拦触摸。

#import <Foundation/Foundation.h>

/// 在当前进程安装返回手势（重复调用安全）。
void LCNPReturnGestureInstall(void);
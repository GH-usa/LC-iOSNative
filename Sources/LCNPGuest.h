// LCNPGuest.h
// LC原生插件（LC-iOSNative）v0.2
// 关闭/回桌面：多任务客体底部上滑手势 + home 指示条、经典客体 home 条。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "LCNPCommon.h"

NS_ASSUME_NONNULL_BEGIN

@interface LCNPGuestManager : NSObject

+ (instancetype)sharedManager;

/// 宿主进程：开始轮询多任务客体窗口（装手势、同步桌面显隐）。
- (void)startHostMonitoring;
/// 当前是否有可见的多任务客体窗口。
- (BOOL)hasVisibleGuestWindow;
/// 某应用是否多任务运行中（按 bundleId / dataUUID / 标题匹配）。
- (BOOL)isGuestRunningForApp:(LCNPAppModel *)app;
/// 真关闭某应用的多任务客体：先缩小动画再 closeWindow。没找到返回 NO。
- (BOOL)closeGuestForApp:(LCNPAppModel *)app
               iconFrame:(CGRect)iconFrame
              completion:(nullable void (^)(void))completion;
/// 降级路径恢复：minimize 不可用而被本插件隐藏保活的客体，放大动画恢复。
/// 命中并开始恢复返回 YES；没有这类客体返回 NO（走正常 launch）。
- (BOOL)restoreHiddenGuestForApp:(LCNPAppModel *)app iconFrame:(CGRect)iconFrame;

/// 经典客体进程：装底部 home 条（回首页 API 不可用时不装）。
- (void)installClassicHomeBar;

@end

NS_ASSUME_NONNULL_END

// LCNPGuest.h
// LC原生插件（LC-iOSNative）v1
// 多任务客体发现/关闭/恢复与经典客体回首页核心；回桌面由悬浮球触发，
// 不再安装上滑手势、home 条或系统手势延后。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "LCNPCommon.h"

NS_ASSUME_NONNULL_BEGIN

/// 三合一多任务布局呈现：新布局（大卡片 + 底部应用栏）、
/// iPhone 布局（横向叠卡）、iPad 布局（网格总览）。
typedef NS_ENUM(NSInteger, LCNPLayoutPresentation) {
    LCNPLayoutPresentationNew = 0,
    LCNPLayoutPresentationIPhone = 1,
    LCNPLayoutPresentationIPad = 2,
};

@interface LCNPGuestManager : NSObject

+ (instancetype)sharedManager;

/// 宿主进程：开始轮询多任务客体窗口，同步桌面与悬浮球显隐。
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

/// 把当前可见多任务客体缩小回插件桌面（保活，不真关闭）。
/// 没有可见客体时返回 NO，调用方直接显示桌面。
- (BOOL)returnVisibleGuestToDesktop;
/// 切到上一个多任务客体；没有可切换客体返回 NO。
- (BOOL)switchToPreviousGuest;
/// 悬浮球布局手势：应用内按新/iPhone/iPad 布局打开多任务总览；
/// 已打开时原地切布局。没有可见客体返回 NO，调用方走桌面兜底。
- (BOOL)presentLayout:(LCNPLayoutPresentation)presentation;
/// 关闭多任务布局总览（不影响客体运行）。
- (void)dismissLayout;
@property (nonatomic, readonly, getter=isLayoutPresented) BOOL layoutPresented;
/// 经典客体进程：悬浮球触发的回 LC 首页（带缩小动画）。成功开始返回 YES。
- (BOOL)classicReturnHomeFromFloatingBall;

@end

NS_ASSUME_NONNULL_END

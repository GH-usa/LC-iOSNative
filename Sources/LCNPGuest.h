// LCNPGuest.h
// LC原生插件（LC-iOSNative）v1
// 多任务客体发现/关闭/恢复与经典客体回首页核心；回桌面由悬浮球触发，
// 不再安装上滑手势、home 条或系统手势延后。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "LCNPCommon.h"

NS_ASSUME_NONNULL_BEGIN

/// 三合一多任务布局呈现：新布局（顶部横排小卡 + 中间大窗口 + 底部坞）、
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
/// 恢复已保活客体：minimize 收起、降级隐藏或视图已隐藏的原客体直接
/// 放大恢复，不走 launch URL、不重启。没有这类客体返回 NO。
- (BOOL)restoreHiddenGuestForApp:(LCNPAppModel *)app iconFrame:(CGRect)iconFrame;
/// 已在前台运行的原客体直接带回前台（不重复 launch）。命中返回 YES。
- (BOOL)activateRunningGuestForApp:(LCNPAppModel *)app;
/// 切换到某应用前，把其他前台客体 minimize 保活（不关闭）。
- (void)minimizeVisibleGuestsExceptApp:(nullable LCNPAppModel *)app;

/// 把当前可见多任务客体缩小回插件桌面（保活，不真关闭）。
/// 没有可见客体时返回 NO，调用方直接显示桌面。全部收起后由本方法
/// 强制露插件桌面，不让 LC 原生列表页成为回首页结果。
- (BOOL)returnVisibleGuestToDesktop;
/// 同上，全部客体收起并露插件桌面后回调（设置入口等收起完成再切页）。
- (BOOL)returnVisibleGuestToDesktopWithCompletion:
    (nullable void (^)(void))completion;
/// 是否有任一运行中客体（含已最小化保活、桌面上也能打开布局）。
- (BOOL)hasRunningGuest;
/// 插件主动启动/唤回某应用前调用：清掉该客体的“已最小化回桌面”标记，
/// 轮询恢复按真实前台客体处理。
- (void)noteGuestLaunchForApp:(LCNPAppModel *)app;
/// 用户明确逃生回 LC 原生界面时调用：清掉全部最小化标记，之后在原生
/// 界面里恢复客体也能被轮询正常识别。
- (void)clearMinimizedMarks;
/// 切到上一个多任务客体；没有可切换客体返回 NO。
- (BOOL)switchToPreviousGuest;
/// 悬浮球布局手势：应用内或桌面上按新/iPhone/iPad 布局打开多任务总览，
/// 列全部运行客体（含最小化保活）；已打开时原地切布局。
/// 没有运行客体返回 NO，调用方给可见反馈。
- (BOOL)presentLayout:(LCNPLayoutPresentation)presentation;
/// 关闭多任务布局总览（不影响客体运行）。
- (void)dismissLayout;
@property (nonatomic, readonly, getter=isLayoutPresented) BOOL layoutPresented;
/// 经典客体进程：悬浮球触发的回 LC 首页（带缩小动画）。成功开始返回 YES。
- (BOOL)classicReturnHomeFromFloatingBall;

@end

NS_ASSUME_NONNULL_END

// LCNPDesktop.h
// LC原生插件（LC-iOSNative）v0.1
// 桌面：分页图标、Dock、搜索、进应用放大动画、回原生界面逃生口。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "LCNPCommon.h"

NS_ASSUME_NONNULL_BEGIN

@interface LCNPDesktopManager : NSObject

+ (instancetype)sharedManager;

/// 安装桌面（宿主进程调用）。场景未就绪时等前台通知再试。
- (void)installDesktop;
/// 桌面当前是否显示（自动被客体盖住或逃生隐藏时为 NO）。
@property (nonatomic, readonly, getter=isDesktopVisible) BOOL desktopVisible;

/// 后台重扫应用并刷新桌面。
- (void)refreshApps;
/// 逃生口：隐藏桌面回 LC 原生界面，显示可拖动的「桌面」浮动按钮。
- (void)hideDesktopToNativeInterface;

/// 客体可见性变化（客体模块轮询回调）：可见时自动藏桌面，全关后恢复。
/// 逃生到原生界面期间只同步浮动按钮显隐，不抢回桌面。
- (void)guestVisibilityChanged:(BOOL)guestVisible;
/// 上滑回桌面过程中把桌面显示到客体窗口之下（露出桌面）。
- (void)showDesktopUnderGuestWindow:(nullable UIWindow *)guestWindow;
/// 回桌面完成/关闭客体后，桌面恢复正常层级并显示。
- (void)showDesktopAfterGuestDismissed;
/// 客体重新回到前台（上滑取消/降级恢复完成）：桌面藏到客体之后。
- (void)guestReturnedToForeground;

/// 某应用图标在桌面 window 中的 frame；不在当前页或找不到返回 CGRectZero。
- (CGRect)iconFrameForApp:(LCNPAppModel *)app;
/// 按客体标识找图标 frame（bundleId / dataUUID / 标题任一匹配）。
- (CGRect)iconFrameForGuestBundleId:(nullable NSString *)bundleId
                              title:(nullable NSString *)title
                           dataUUID:(nullable NSString *)dataUUID;
/// Dock 区域 frame（找不到图标时的缩小动画落点）。
- (CGRect)dockFrame;
/// 记一次最近打开（更新 Dock 顺序）。
- (void)noteAppLaunched:(LCNPAppModel *)app;

@end

NS_ASSUME_NONNULL_END

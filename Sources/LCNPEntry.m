// LCNPEntry.m
// LC原生插件（LC-iOSNative）v1.2
// 入口：延迟后按宿主 / 经典客体 / 其他分流，全程防御，绝不闪退。

#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import "LCNPGuest.h"
#import "LCNPFloatingBall.h"
#import "LCNPLaunchShield.h"
#import "LCNPMultitaskGesture.h"

static BOOL LCNPEntryInstalled = NO;
static NSInteger LCNPEntryAttempts = 0;

static void LCNPEntryAttempt(void) {
    @try {
        if (LCNPEntryInstalled) {
            return;
        }
        if ([LCNPEnv isLiveProcess]) {
            // LiveProcess（多任务客体）里不建桌面，也不装右边缘手势：
            // 这类客体的前台窗口属于宿主，手势由宿主窗口负责。
            // 视频自动暂停：播放器在客体进程里，宿主只按应用+容器
            // 发信号，这里暂停/恢复自己真正在播的视频。
            [LCNPGuestManager startGuestVideoAutoPauseClassic:NO];
            [LCNPGuestManager startBackgroundKeepAlive];
            LCNPEntryInstalled = YES;
            return;
        }
        if ([LCNPEnv isHostProcess]) {
            // 插件默认多任务：宿主一进来就打开 LC 全局多任务启动，
            // 未单独指定为否/经典模式的应用都多客体保活。
            // 先装应用设置合并保护，再建桌面：宿主旧内存 save 不冲插件设置。
            [LCNPEnv installAppInfoSaveMergeProtection];
            [LCNPEnv ensureMultitaskLaunchDefaultsWithVirtualWindow:NO];
            [[LCNPDesktopManager sharedManager] installDesktop];
            [[LCNPGuestManager sharedManager] startHostMonitoring];
            [LCNPMultitaskGesture install];
            [LCNPGuestManager startBackgroundKeepAlive];
            LCNPEntryInstalled = YES;
            return;
        }
        if ([LCNPEnv isClassicGuestProcess]) {
            [LCNPGuestManager startGuestVideoAutoPauseClassic:YES];
            [LCNPGuestManager startBackgroundKeepAlive];
            // 悬浮球已取消：经典模式客体里改用右边缘向左滑回插件桌面，
            // 手势窗口铺在自己的进程里，只吃右边缘一条热区。
            [LCNPMultitaskGesture install];
            LCNPEntryInstalled = YES;
            return;
        }
        // 宿主状态可能还没就绪（各 LC 版本启动时序不同），重试 20 秒后放弃。
        LCNPEntryAttempts += 1;
        if (LCNPEntryAttempts < 20) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LCNPEntryAttempt();
            });
        }
    } @catch (NSException *exception) {
        // 入口异常绝不带崩宿主/客体；未装成则按重试节奏再试，
        // 不因一次异常整进程放弃。
        if (!LCNPEntryInstalled && LCNPEntryAttempts < 20) {
            LCNPEntryAttempts += 1;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LCNPEntryAttempt();
            });
        }
    }
}

__attribute__((constructor))
static void LCNPEntryPoint(void) {
    @try {
        // 第一时间挂上冷启动遮罩/弹窗重定向：此刻 LC 的 UIWindow 还没建，
        // 等它 makeKeyAndVisible 时黑幕同步盖上，原生界面一帧都不露。
        LCNPLaunchShieldInstall();
        dispatch_async(dispatch_get_main_queue(), ^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.05 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LCNPEntryAttempt();
            });
        });
    } @catch (NSException *exception) {
        // 静默放弃。
    }
}

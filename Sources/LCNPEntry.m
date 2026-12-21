// LCNPEntry.m
// LC原生插件（LC-iOSNative）v1
// 入口：延迟后按宿主 / 经典客体 / 其他分流，全程防御，绝不闪退。

#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import "LCNPGuest.h"
#import "LCNPFloatingBall.h"

static BOOL LCNPEntryInstalled = NO;
static NSInteger LCNPEntryAttempts = 0;

static void LCNPEntryAttempt(void) {
    @try {
        if (LCNPEntryInstalled) {
            return;
        }
        if ([LCNPEnv isLiveProcess]) {
            // LiveProcess（多任务客体）里不建桌面/悬浮球，只旁听触摸
            // 跨进程通知宿主唤回闲置隐藏的悬浮球：客体触摸不进宿主
            // 事件入口，不装这个在应用里摸任意处球不出来。
            LCNPEntryInstalled = YES;
            [LCNPFloatingBallManager installLiveProcessTouchListener];
            // 视频自动暂停：播放器在客体进程里，宿主只按应用+容器
            // 发信号，这里暂停/恢复自己真正在播的视频。
            [LCNPGuestManager startGuestVideoAutoPauseClassic:NO];
            return;
        }
        if ([LCNPEnv isHostProcess]) {
            LCNPEntryInstalled = YES;
            // 插件默认多任务：宿主一进来就打开 LC 全局多任务启动，
            // 未单独指定为否/经典模式的应用都多客体保活。
            [LCNPEnv ensureMultitaskLaunchDefaultsWithVirtualWindow:NO];
            [[LCNPDesktopManager sharedManager] installDesktop];
            [[LCNPGuestManager sharedManager] startHostMonitoring];
            return;
        }
        if ([LCNPEnv isClassicGuestProcess]) {
            LCNPEntryInstalled = YES;
            [LCNPGuestManager startGuestVideoAutoPauseClassic:YES];
            [[LCNPFloatingBallManager sharedManager] installClassicFloatingBall];
            return;
        }
        // 宿主状态可能还没就绪，短暂重试几次后放弃。
        LCNPEntryAttempts += 1;
        if (LCNPEntryAttempts < 6) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LCNPEntryAttempt();
            });
        }
    } @catch (NSException *exception) {
        // 入口异常绝不带崩宿主/客体。
    }
}

__attribute__((constructor))
static void LCNPEntryPoint(void) {
    @try {
        dispatch_async(dispatch_get_main_queue(), ^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LCNPEntryAttempt();
            });
        });
    } @catch (NSException *exception) {
        // 静默放弃。
    }
}

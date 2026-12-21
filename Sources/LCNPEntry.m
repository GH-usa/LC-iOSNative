// LCNPEntry.m
// LC原生插件（LC-iOSNative）v1
// 入口：延迟后按宿主 / 经典客体 / 其他分流，全程防御，绝不闪退。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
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
            // LiveProcess 里什么都不做，也不再重试。
            LCNPEntryInstalled = YES;
            return;
        }
        if ([LCNPEnv isHostProcess]) {
            LCNPEntryInstalled = YES;
            // 插件默认多任务：宿主一进来就打开 LC 全局多任务启动，
            // 未单独指定为否/经典模式的应用都多客体保活。
            NSUserDefaults *standard = [NSUserDefaults standardUserDefaults];
            if (![standard boolForKey:@"LCLaunchInMultitaskMode"]) {
                [standard setBool:YES forKey:@"LCLaunchInMultitaskMode"];
                [standard synchronize];
            }
            [[LCNPDesktopManager sharedManager] installDesktop];
            [[LCNPGuestManager sharedManager] startHostMonitoring];
            return;
        }
        if ([LCNPEnv isClassicGuestProcess]) {
            LCNPEntryInstalled = YES;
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

// LCNPEntry.m
// LC原生插件（LC-iOSNative）v1
// 入口：延迟后按宿主 / 经典客体 / 其他分流，全程防御，绝不闪退。
// 桌面安装与宿主轮询分开 @try：任一失败不连累另一项、不崩宿主。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import "LCNPCommon.h"
#import "LCNPDesktop.h"
#import "LCNPGuest.h"

#if LCNP_VARIANT != 1
static BOOL LCNPEntryInstalled = NO;
static NSInteger LCNPEntryAttempts = 0;

static BOOL LCNPEntryIsLiveProcess(void) {
    @try {
        return [LCNPEnv isLiveProcess];
    } @catch (NSException *exception) {
        return NO;
    }
}

static BOOL LCNPEntryIsHostProcess(void) {
    @try {
        return [LCNPEnv isHostProcess];
    } @catch (NSException *exception) {
        return NO;
    }
}

static BOOL LCNPEntryIsClassicGuestProcess(void) {
    @try {
        return [LCNPEnv isClassicGuestProcess];
    } @catch (NSException *exception) {
        return NO;
    }
}

static void LCNPEntryAttempt(void) {
    @try {
        if (LCNPEntryInstalled) {
            return;
        }
        if (LCNPEntryIsLiveProcess()) {
            // LiveProcess 里什么都不做，也不再重试。
            LCNPEntryInstalled = YES;
            return;
        }
        if (LCNPEntryIsHostProcess()) {
            LCNPEntryInstalled = YES;
            // 桌面与轮询分开装：桌面失败轮询照装，轮询失败桌面照用。
            // B 只轮询变体跳过桌面窗口，只装下方宿主轮询。
#if LCNP_VARIANT != 2
            @try {
                [[LCNPDesktopManager sharedManager] installDesktop];
            } @catch (NSException *exception) {
            }
#endif
            @try {
                [[LCNPGuestManager sharedManager] startHostMonitoring];
            } @catch (NSException *exception) {
            }
            return;
        }
        if (LCNPEntryIsClassicGuestProcess()) {
            LCNPEntryInstalled = YES;
            @try {
                [[LCNPGuestManager sharedManager] installClassicHomeBar];
            } @catch (NSException *exception) {
            }
            return;
        }
        // 宿主状态可能还没就绪，短暂重试几次后放弃。
        LCNPEntryAttempts += 1;
        if (LCNPEntryAttempts < 6) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @try {
                    LCNPEntryAttempt();
                } @catch (NSException *exception) {
                }
            });
        }
    } @catch (NSException *exception) {
        // 入口异常绝不带崩宿主/客体。
    }
}
#endif // LCNP_VARIANT != 1

__attribute__((constructor))
static void LCNPEntryPoint(void) {
#if LCNP_VARIANT == 1
    // A 对照变体：constructor 完全不做事，不派发、不装桌面/轮询/home 条。
    // 只保留 dylib 本身的装载与类注册，用于隔离「装载即崩」还是「启动逻辑崩」。
    return;
#else
    @try {
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)(0.5 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    @try {
                        LCNPEntryAttempt();
                    } @catch (NSException *exception) {
                    }
                });
            } @catch (NSException *exception) {
            }
        });
    } @catch (NSException *exception) {
        // 静默放弃。
    }
#endif
}

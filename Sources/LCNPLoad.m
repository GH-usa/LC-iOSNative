// LCNPLoad.m
// [LCMod] 和 LCOS 一样把 +[LCNPLoad load] 当作最早期入口：类加载时立刻调用，
// 不依赖 constructor 顺序、不依赖任何 UI 就绪，第一件事就是写日志。
// 若日志里能看到 "LCNPLoad +load"，说明 dylib 确实进了这个进程；
// 看不到，就是注入侧的问题（没被注入 / 注入到了别的进程）。

#import <UIKit/UIKit.h>
#import "LCNPDebugLog.h"

@interface LCNPLoad : NSObject
@end

@implementation LCNPLoad

+ (void)load {
    @try {
        LCNPDebugLogWrite(@"LCNPLoad +load invoked, bundle=%@", [[NSBundle mainBundle] bundleIdentifier]);
    } @catch (NSException *e) {
    }
}

@end

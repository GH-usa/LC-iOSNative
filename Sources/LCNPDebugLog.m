// LCNPDebugLog.m
// [LCMod] 临时诊断日志：每次进程启动重写，随后追加。
// 目的：不依赖 Mac/Console，也能确认插件代码到底执行到哪一步。

#import "LCNPDebugLog.h"

#import <UIKit/UIKit.h>

static NSString *LCNPDebugLogFilePath = nil;
static NSMutableArray<NSString *> *LCNPDebugLogCandidates = nil;

static NSArray<NSString *> *LCNPDebugLogDirectories(void) {
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    @try {
        NSString *temp = NSTemporaryDirectory();
        if (temp.length > 0) [dirs addObject:temp];
    } @catch (NSException *exception) {
    }
    @try {
        NSArray *paths = NSSearchPathForDirectoriesInDomains(
            NSCachesDirectory, NSUserDomainMask, YES);
        if (paths.count > 0) [dirs addObject:paths.firstObject];
    } @catch (NSException *exception) {
    }
    @try {
        NSArray *paths = NSSearchPathForDirectoriesInDomains(
            NSDocumentDirectory, NSUserDomainMask, YES);
        if (paths.count > 0) [dirs addObject:paths.firstObject];
    } @catch (NSException *exception) {
    }
    return dirs;
}

NSString *LCNPDebugLogPath(void) {
    return LCNPDebugLogFilePath ?: @"";
}

void LCNPDebugLogInit(void) {
    @try {
        if (LCNPDebugLogCandidates != nil) {
            return;
        }
        LCNPDebugLogCandidates = [NSMutableArray array];
        for (NSString *dir in LCNPDebugLogDirectories()) {
            NSString *path = [dir stringByAppendingPathComponent:@"lcmod.log"];
            NSError *error = nil;
            NSString *header = [NSString stringWithFormat:
                @"=== LCMod debug log start %@ ===\n",
                [NSDate date]];
            if ([header writeToFile:path
                         atomically:YES
                           encoding:NSUTF8StringEncoding
                              error:&error]) {
                LCNPDebugLogFilePath = path;
                [LCNPDebugLogCandidates removeAllObjects];
                [LCNPDebugLogCandidates addObject:path];
                // 其余点位只在主路径不可写时兜底。
                break;
            }
        }
        // 一个都没写成功：仍留下候选，别让日志把自己搞崩。
    } @catch (NSException *exception) {
    }
}

void LCNPDebugLogWrite(NSString *format, ...) {
    @try {
        if (format == nil) {
            return;
        }
        va_list args;
        va_start(args, format);
        NSString *message = [[NSString alloc] initWithFormat:format
                                                    arguments:args];
        va_end(args);
        if (message == nil) {
            return;
        }
        NSString *line = [NSString stringWithFormat:@"[%@] %@\n",
                          [NSDate date], message];
        if (LCNPDebugLogFilePath == nil) {
            LCNPDebugLogInit();
        }
        if (LCNPDebugLogFilePath == nil) {
            if ([LCNPDebugLogCandidates count] == 0) {
                return;
            }
            LCNPDebugLogFilePath = LCNPDebugLogCandidates.firstObject;
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:
                                 LCNPDebugLogFilePath];
        if (handle == nil) {
            // lcmod.log 被删掉就重建。
            [[line writeToFile:LCNPDebugLogFilePath
                    atomically:YES
                      encoding:NSUTF8StringEncoding
                         error:nil] length];
            return;
        }
        [handle seekToEndOfFile];
        [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    } @catch (NSException *exception) {
    }
}
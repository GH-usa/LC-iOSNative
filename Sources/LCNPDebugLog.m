// LCNPDebugLog.m
// [LCMod] 临时诊断日志。
// 目的：不依赖 Console/Mac，能确认 dylib 到底有没有被加载、代码走到哪一步。

#import "LCNPDebugLog.h"

#import <UIKit/UIKit.h>

static NSString *LCNPDebugLogFilePath = nil;
static BOOL LCNPDebugLogBroken = NO;

static NSArray<NSString *> *LCNPDebugLogDirectories(void) {
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    // 用固定容器路径：连 NSHomeDirectory 被沙盒重定向时也能找到。
    NSString *home = NSHomeDirectory();
    if (home.length > 0) {
        [dirs addObject:[home stringByAppendingPathComponent:@"Documents"]];
        [dirs addObject:[home stringByAppendingPathComponent:@"Library/Caches"]];
    }
    @try {
        NSString *temp = NSTemporaryDirectory();
        if (temp.length > 0) [dirs addObject:temp];
    } @catch (NSException *exception) {
    }
    [dirs addObject:@"/tmp"];
    return dirs;
}

NSString *LCNPDebugLogPath(void) {
    return LCNPDebugLogFilePath ?: @"";
}

static void LCNPDebugLogAppend(NSString *line) {
    if (line.length == 0 || LCNPDebugLogBroken) {
        return;
    }
    if (LCNPDebugLogFilePath == nil) {
        for (NSString *dir in LCNPDebugLogDirectories()) {
            @try {
                if (![[NSFileManager defaultManager]
                        fileExistsAtPath:dir]) {
                    [[NSFileManager defaultManager]
                        createDirectoryAtPath:dir
              withIntermediateDirectories:YES
                               attributes:nil
                                    error:nil];
                }
                NSString *path = [dir stringByAppendingPathComponent:
                                       @"lcmod.log"];
                NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:
                                         path];
                if (handle == nil) {
                    if (![line writeToFile:path
                                atomically:YES
                                  encoding:NSUTF8StringEncoding
                                     error:nil]) {
                        continue;
                    }
                } else {
                    [handle seekToEndOfFile];
                    [handle writeData:[line dataUsingEncoding:
                                            NSUTF8StringEncoding]];
                    [handle closeFile];
                }
                LCNPDebugLogFilePath = path;
                return;
            } @catch (NSException *exception) {
            }
        }
        LCNPDebugLogBroken = YES;
        return;
    }
    @try {
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:
                                 LCNPDebugLogFilePath];
        if (handle == nil) {
            [line writeToFile:LCNPDebugLogFilePath
                   atomically:YES
                     encoding:NSUTF8StringEncoding
                        error:nil];
            return;
        }
        [handle seekToEndOfFile];
        [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    } @catch (NSException *exception) {
        LCNPDebugLogBroken = YES;
    }
}

void LCNPDebugLogInit(void) {
    // 首次写入会自动落在哪个路径，这里只补一行分隔头。
    static BOOL started = NO;
    if (started) return;
    started = YES;
    LCNPDebugLogAppend([NSString stringWithFormat:
        @"=== LCMod log start %@ pid=%d ===\n",
        [NSDate date], (int)getpid()]);
}

void LCNPDebugLogWrite(NSString *format, ...) {
    @try {
        if (format == nil) return;
        LCNPDebugLogInit();
        va_list args;
        va_start(args, format);
        NSString *message = [[NSString alloc] initWithFormat:format
                                                    arguments:args];
        va_end(args);
        if (message == nil) return;
        NSString *line = [NSString stringWithFormat:@"[%@] %@\n",
                          [NSDate date], message];
        LCNPDebugLogAppend(line);
        NSLog(@"[LCMod] %@", message);
    } @catch (NSException *exception) {
    }
}
// LCNPDebugLog.h
// [LCMod] 临时诊断：把关键路径写进宿主容器里的纯文本日志。
// 容器可通过「文件」App 访问（UIFileSharingEnabled / LSSupportsOpeningDocumentsInPlace）
// 时，日志也能在 Documents 里看到。

#import <Foundation/Foundation.h>

void LCNPDebugLogInit(void);
void LCNPDebugLogWrite(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
NSString *LCNPDebugLogPath(void);
// LCNPSourceBox.m
// LC原生插件（LC-iOSNative）v1
// 软件源管理：照 Jonny SourceBox（Jonny-Zhou/Source 仓库 SourceBox 源码）
// 四页结构与功能口径用 UIKit 复刻：软件源 / 软件 / 更新 / 下载，底部玻璃
// Dock、渐隐切页、源卡片、软件横幅/双列卡、状态胶囊、搜索与源筛选、
// 多选批量安装、更新/已忽略、GitHub 更新、分段下载/断点续传、下载后
// 派发本地 IPA 给 LiveContainer 安装。插件在 LC 宿主内运行，源列表与
// LC 的 LCAltStoreSourceURLs 同步；不照抄 SourceBox 源码，界面尺寸与
// 文案按其公开源码核对。全部防御性，异常给中文提示，不闪退。

#import "LCNPSettings.h"
#import "LCNPDesktop.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>
#import <Security/Security.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <zlib.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

static NSString *const LCNPSBChangedNotification = @"LCNPSourceBoxChanged";
static NSString *const LCNPSBRecordsKey = @"sourceBox.records.v1";
static NSString *const LCNPSBMetadataKey = @"sourceBox.metadata.v1";
static NSString *const LCNPSBIgnoredKey = @"sourceBox.ignoredApps.v1";
static NSString *const LCNPSBSkippedKey = @"sourceBox.skippedVersions.v1";
static NSString *const LCNPSBShowFilteredKey = @"sourceBox.showFiltered.v1";
static NSString *const LCNPSBLayoutKey = @"sourceBox.layoutMode.v1";
static NSString *const LCNPSBSortKey = @"sourceBox.sortMode.v1";
static NSString *const LCNPSBGitHubEnabledKey = @"sourceBox.githubUpdatesEnabled.v1";
static NSString *const LCNPSBGitHubCacheKey = @"sourceBox.githubCache.v1";
static NSString *const LCNPSBUDIDKey = @"sourceBox.deviceUDID.v1";
static NSString *const LCNPSBClipboardKey = @"sourceBox.clipboardPromptedChange.v1";
static NSString *const LCNPSBBIDAliasKey = @"sourceBox.bundleIDAliases.v1";

static NSString *LCNPSBString(id value) {
    if ([value isKindOfClass:[NSString class]]) {
        NSString *text = [(NSString *)value stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return text.length > 0 ? text : nil;
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)value stringValue];
    }
    return nil;
}

static NSNumber *LCNPSBNumber(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return value;
    if ([value isKindOfClass:[NSString class]]) {
        NSString *text = [(NSString *)value stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (text.length == 0) return nil;
        return @([text longLongValue]);
    }
    return nil;
}

static BOOL LCNPSBBool(id value, BOOL fallback) {
    if ([value isKindOfClass:[NSNumber class]]) return [value boolValue];
    if ([value isKindOfClass:[NSString class]]) {
        NSString *text = [value lowercaseString];
        if ([text isEqualToString:@"1"] || [text isEqualToString:@"true"] ||
            [text isEqualToString:@"yes"]) return YES;
        if ([text isEqualToString:@"0"] || [text isEqualToString:@"false"] ||
            [text isEqualToString:@"no"]) return NO;
    }
    return fallback;
}

static NSString *LCNPSBTrim(NSString *value) {
    return [value stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

static NSString *LCNPSBBytes(long long value) {
    if (value <= 0) return @"未知大小";
    return [NSByteCountFormatter stringFromByteCount:value
                                           countStyle:NSByteCountFormatterCountStyleFile];
}

static NSString *LCNPSBDownloadedBytes(long long value) {
    if (value <= 0) return @"0 KB";
    return [NSByteCountFormatter stringFromByteCount:value
                                           countStyle:NSByteCountFormatterCountStyleFile];
}

static NSString *LCNPSBSpeed(double value) {
    if (value <= 0) return @"";
    return [NSString stringWithFormat:@"%@/s",
        [NSByteCountFormatter stringFromByteCount:(long long)value
                                       countStyle:NSByteCountFormatterCountStyleFile]];
}

static NSString *LCNPSBSpeedShort(double value) {
    if (value <= 0) return @"";
    if (value >= 1000000.0) return [NSString stringWithFormat:@"%.1fM/s", value / 1000000.0];
    if (value >= 1000.0) return [NSString stringWithFormat:@"%.0fK/s", value / 1000.0];
    return [NSString stringWithFormat:@"%.0fB/s", value];
}

static NSString *LCNPSBElapsed(NSTimeInterval seconds) {
    NSInteger total = MAX(0, (NSInteger)seconds);
    if (total < 60) return [NSString stringWithFormat:@"%lds", (long)total];
    return [NSString stringWithFormat:@"%ldm%02lds", (long)(total / 60), (long)(total % 60)];
}

static NSDate *LCNPSBParseDate(NSString *value) {
    if (value.length == 0) return nil;
    NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
    iso.formatOptions = NSISO8601DateFormatWithInternetDateTime |
                        NSISO8601DateFormatWithFractionalSeconds;
    NSDate *date = [iso dateFromString:value];
    if (date != nil) return date;
    iso.formatOptions = NSISO8601DateFormatWithInternetDateTime;
    date = [iso dateFromString:value];
    if (date != nil) return date;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    for (NSString *format in @[@"yyyy-MM-dd'T'HH:mm:ss", @"yyyy-MM-dd HH:mm:ss", @"yyyy-MM-dd"]) {
        formatter.dateFormat = format;
        date = [formatter dateFromString:value];
        if (date != nil) return date;
    }
    return nil;
}

static NSString *LCNPSBRelativeDate(NSDate *date) {
    if (date == nil) return @"尚未更新";
    NSCalendar *calendar = [NSCalendar currentCalendar];
    if ([calendar isDateInToday:date]) return @"更新于 今天";
    if ([calendar isDateInYesterday:date]) return @"更新于 昨天";
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"zh_Hans_CN"];
    formatter.dateFormat = @"yyyy/M/d";
    return [@"更新于 " stringByAppendingString:[formatter stringFromDate:date] ?: @""];
}

static UIColor *LCNPSBColorFromHex(NSString *hex) {
    NSString *text = LCNPSBTrim(hex ?: @"");
    if ([text hasPrefix:@"#"]) text = [text substringFromIndex:1];
    if (text.length != 6) {
        return [UIColor colorWithRed:0.05 green:0.49 blue:0.53 alpha:1.0];
    }
    unsigned int value = 0;
    if (![[NSScanner scannerWithString:text] scanHexInt:&value]) {
        return [UIColor colorWithRed:0.05 green:0.49 blue:0.53 alpha:1.0];
    }
    return [UIColor colorWithRed:((value >> 16) & 0xFF) / 255.0
                           green:((value >> 8) & 0xFF) / 255.0
                            blue:(value & 0xFF) / 255.0 alpha:1.0];
}

static UIColor *LCNPSBFallbackTint(NSString *seed) {
    NSArray<UIColor *> *palette = @[
        [UIColor colorWithRed:0.48 green:0.36 blue:1.0 alpha:1.0],
        [UIColor colorWithRed:0.85 green:0.30 blue:0.52 alpha:1.0],
        [UIColor colorWithRed:0.04 green:0.55 blue:1.0 alpha:1.0],
        [UIColor colorWithRed:0.65 green:0.20 blue:0.95 alpha:1.0],
        [UIColor colorWithRed:0.0 green:0.55 blue:0.55 alpha:1.0],
        [UIColor colorWithRed:0.95 green:0.55 blue:0.10 alpha:1.0],
    ];
    NSUInteger hash = 0;
    for (NSUInteger i = 0; i < seed.length; i++) {
        hash = (hash * 31 + [seed characterAtIndex:i]) & 0x7fffffff;
    }
    return palette[hash % palette.count];
}

static NSString *LCNPSBNormalizedName(NSString *name) {
    NSMutableString *result = [NSMutableString string];
    NSString *lower = [name lowercaseString] ?: @"";
    NSCharacterSet *allowed = [NSCharacterSet alphanumericCharacterSet];
    for (NSUInteger i = 0; i < lower.length; i++) {
        unichar c = [lower characterAtIndex:i];
        if ([allowed characterIsMember:c]) {
            [result appendFormat:@"%C", c];
        }
    }
    return result;
}

static NSString *LCNPSBHashID(NSString *prefix, NSString *seed) {
    uint64_t hash = 0xcbf29ce484222325ULL;
    NSData *data = [seed dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) {
        hash ^= bytes[i];
        hash *= 0x100000001b3ULL;
    }
    return [NSString stringWithFormat:@"%@%llx", prefix, (unsigned long long)hash];
}

static NSURL *LCNPSBBaseDirectory(void) {
    static NSURL *base = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        @try {
            NSString *groupID = LCNPStringFromObject(
                LCNPCallObjectClassMethod(@"LCSharedUtils", @"appGroupID"));
            NSURL *root = nil;
            if (groupID.length > 0) {
                root = [[NSFileManager defaultManager]
                    containerURLForSecurityApplicationGroupIdentifier:groupID];
            }
            if (root == nil) {
                root = [[[NSFileManager defaultManager]
                    URLsForDirectory:NSDocumentDirectory
                           inDomains:NSUserDomainMask] firstObject];
            }
            if (root != nil) {
                base = [[root URLByAppendingPathComponent:@"LC-iOSNative" isDirectory:YES]
                    URLByAppendingPathComponent:@"SourceBox" isDirectory:YES];
                [[NSFileManager defaultManager] createDirectoryAtURL:base
                                         withIntermediateDirectories:YES
                                                          attributes:nil error:NULL];
            }
        } @catch (NSException *exception) {
            base = nil;
        }
    });
    return base;
}

static NSURL *LCNPSBSubdirectory(NSString *name) {
    NSURL *base = LCNPSBBaseDirectory();
    if (base == nil) return nil;
    NSURL *url = [base URLByAppendingPathComponent:name isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:url
                             withIntermediateDirectories:YES
                                              attributes:nil error:NULL];
    return url;
}

static void LCNPSBPostChanged(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:LCNPSBChangedNotification object:nil];
    });
}

static UIImage *LCNPSBSymbol(NSString *name, CGFloat size, UIColor *color) {
    if (@available(iOS 13.0, *)) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:size
                                                            weight:UIImageSymbolWeightMedium];
        UIImage *image = [UIImage systemImageNamed:name withConfiguration:configuration];
        if (color != nil) {
            image = [image imageWithTintColor:color
                                renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
        return image;
    }
    return nil;
}

static UILabel *LCNPSBLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color) {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color ?: [UIColor labelColor];
    label.numberOfLines = 1;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    return label;
}

static UIButton *LCNPSBGlassButton(NSString *title, NSString *symbol) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = [UIColor colorWithDynamicProvider:
        ^UIColor *(UITraitCollection *traits) {
            return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithWhite:1.0 alpha:0.14]
                : [UIColor colorWithWhite:1.0 alpha:0.66];
        }];
    button.layer.cornerRadius = 21.0;
    button.layer.borderWidth = 1.0;
    button.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.16].CGColor;
    button.tintColor = [UIColor labelColor];
    [button setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    if (title.length > 0) {
        [button setTitle:title forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        button.contentEdgeInsets = UIEdgeInsetsMake(0, 18, 0, 18);
    }
    if (symbol.length > 0) {
        [button setImage:LCNPSBSymbol(symbol, 18, [UIColor labelColor])
                forState:UIControlStateNormal];
    }
    return button;
}

static UIButton *LCNPSBBlueCapsule(NSString *title, NSString *symbol) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.backgroundColor = [UIColor colorWithRed:0.0 green:0.45 blue:0.95 alpha:1.0];
    button.layer.cornerRadius = 18.0;
    button.tintColor = [UIColor whiteColor];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    button.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
    if (symbol.length > 0) {
        [button setImage:LCNPSBSymbol(symbol, 15, [UIColor whiteColor])
                forState:UIControlStateNormal];
        button.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
    }
    return button;
}

#pragma mark - 图标缓存

@interface LCNPSBIconCache : NSObject
+ (instancetype)sharedCache;
- (nullable UIImage *)cachedImageForURLString:(nullable NSString *)urlString;
- (void)loadImageForURLString:(nullable NSString *)urlString
                   completion:(void (^)(UIImage *_Nullable image))completion;
- (void)prefetchURLStrings:(NSArray<NSString *> *)urlStrings;
@end

@implementation LCNPSBIconCache {
    NSCache<NSString *, UIImage *> *_memory;
    NSMutableDictionary<NSString *, NSMutableArray *> *_waiters;
    dispatch_queue_t _queue;
}

+ (instancetype)sharedCache {
    static LCNPSBIconCache *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [[LCNPSBIconCache alloc] init]; });
    return cache;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _memory = [[NSCache alloc] init];
        _memory.countLimit = 400;
        _waiters = [NSMutableDictionary dictionary];
        _queue = dispatch_queue_create("LCNPSourceBox.icon", DISPATCH_QUEUE_CONCURRENT);
    }
    return self;
}

- (NSString *)cacheKey:(NSString *)urlString {
    return LCNPSBHashID(@"", urlString ?: @"");
}

- (UIImage *)cachedImageForURLString:(NSString *)urlString {
    if (urlString.length == 0) return nil;
    return [_memory objectForKey:[self cacheKey:urlString]];
}

- (UIImage *)downsampledImageFromData:(NSData *)data {
    if (data.length == 0 || data.length > 12 * 1024 * 1024) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (source == NULL) return nil;
    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @336,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
    };
    CGImageRef imageRef = CGImageSourceCreateThumbnailAtIndex(
        source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (imageRef == NULL) return nil;
    UIImage *image = [UIImage imageWithCGImage:imageRef];
    CGImageRelease(imageRef);
    return image;
}

- (void)loadImageForURLString:(NSString *)urlString
                   completion:(void (^)(UIImage *))completion {
    if (urlString.length == 0) {
        if (completion != nil) completion(nil);
        return;
    }
    NSString *key = [self cacheKey:urlString];
    UIImage *cached = [_memory objectForKey:key];
    if (cached != nil) {
        if (completion != nil) completion(cached);
        return;
    }
    @synchronized (self) {
        NSMutableArray *waiters = _waiters[key];
        if (waiters != nil) {
            if (completion != nil) [waiters addObject:[completion copy]];
            return;
        }
        _waiters[key] = completion != nil ? [@[[completion copy]] mutableCopy]
                                          : [NSMutableArray array];
    }
    dispatch_async(_queue, ^{
        UIImage *image = nil;
        @try {
            NSURL *directory = LCNPSBSubdirectory(@"Icons");
            NSURL *fileURL = [directory URLByAppendingPathComponent:key];
            NSData *data = fileURL != nil ? [NSData dataWithContentsOfURL:fileURL] : nil;
            image = [self downsampledImageFromData:data];
            if (image == nil) {
                NSURL *url = [NSURL URLWithString:urlString];
                if (url != nil && ([url.scheme.lowercaseString isEqualToString:@"https"] ||
                                   [url.scheme.lowercaseString isEqualToString:@"http"])) {
                    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
                    request.timeoutInterval = 20.0;
                    [request setValue:@"LC-iOSNative/1 SourceBox" forHTTPHeaderField:@"User-Agent"];
                    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
                    __block NSData *downloaded = nil;
                    [[[NSURLSession sharedSession] dataTaskWithRequest:request
                        completionHandler:^(NSData *taskData, NSURLResponse *response, NSError *error) {
                            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
                                ? ((NSHTTPURLResponse *)response).statusCode : 0;
                            if (error == nil && status >= 200 && status < 300) {
                                downloaded = taskData;
                            }
                            dispatch_semaphore_signal(semaphore);
                        }] resume];
                    dispatch_semaphore_wait(semaphore,
                        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)));
                    image = [self downsampledImageFromData:downloaded];
                    if (image != nil && fileURL != nil) {
                        [downloaded writeToURL:fileURL atomically:YES];
                    }
                }
            }
        } @catch (NSException *exception) {
            image = nil;
        }
        NSArray *waiters = nil;
        @synchronized (self) {
            if (image != nil) [self->_memory setObject:image forKey:key];
            waiters = [self->_waiters[key] copy];
            [self->_waiters removeObjectForKey:key];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (void (^waiter)(UIImage *) in waiters) waiter(image);
        });
    });
}

- (void)prefetchURLStrings:(NSArray<NSString *> *)urlStrings {
    NSUInteger count = MIN(urlStrings.count, 48);
    for (NSUInteger i = 0; i < count; i++) {
        [self loadImageForURLString:urlStrings[i] completion:nil];
    }
}

@end

#pragma mark - IPA 检查（只读中央目录与 Info.plist，不整包解压）

static uint16_t LCNPSBReadU16(const unsigned char *bytes) {
    return (uint16_t)(bytes[0] | (bytes[1] << 8));
}
static uint32_t LCNPSBReadU32(const unsigned char *bytes) {
    return (uint32_t)bytes[0] | ((uint32_t)bytes[1] << 8) |
           ((uint32_t)bytes[2] << 16) | ((uint32_t)bytes[3] << 24);
}

static NSData *LCNPSBInflateRaw(NSData *data, NSUInteger expectedSize) {
    if (data.length == 0 || expectedSize == 0 || expectedSize > 16 * 1024 * 1024) return nil;
    NSMutableData *output = [NSMutableData dataWithLength:expectedSize];
    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    stream.next_in = (Bytef *)data.bytes;
    stream.avail_in = (uInt)data.length;
    stream.next_out = output.mutableBytes;
    stream.avail_out = (uInt)output.length;
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return nil;
    int result = inflate(&stream, Z_FINISH);
    inflateEnd(&stream);
    if (result != Z_STREAM_END && result != Z_OK) return nil;
    output.length = stream.total_out;
    return output;
}

static NSDictionary *LCNPSBInspectIPAData(NSData *zipData) {
    @try {
        if (zipData.length < 22) return nil;
        const unsigned char *bytes = zipData.bytes;
        NSUInteger searchLength = MIN(zipData.length, (NSUInteger)(65557));
        NSInteger eocd = -1;
        for (NSInteger i = (NSInteger)zipData.length - 22;
             i >= (NSInteger)(zipData.length - searchLength); i--) {
            if (LCNPSBReadU32(bytes + i) == 0x06054b50) { eocd = i; break; }
        }
        if (eocd < 0) return nil;
        uint32_t centralSize = LCNPSBReadU32(bytes + eocd + 12);
        uint32_t centralOffset = LCNPSBReadU32(bytes + eocd + 16);
        if (centralOffset == 0xFFFFFFFF || centralSize == 0xFFFFFFFF ||
            (uint64_t)centralOffset + centralSize > zipData.length) return nil;
        NSUInteger cursor = centralOffset;
        NSDictionary *infoEntry = nil;
        NSMutableArray<NSDictionary *> *iconEntries = [NSMutableArray array];
        while (cursor + 46 <= zipData.length &&
               LCNPSBReadU32(bytes + cursor) == 0x02014b50) {
            uint16_t method = LCNPSBReadU16(bytes + cursor + 10);
            uint32_t compressed = LCNPSBReadU32(bytes + cursor + 20);
            uint32_t uncompressed = LCNPSBReadU32(bytes + cursor + 24);
            uint16_t nameLength = LCNPSBReadU16(bytes + cursor + 28);
            uint16_t extraLength = LCNPSBReadU16(bytes + cursor + 30);
            uint16_t commentLength = LCNPSBReadU16(bytes + cursor + 32);
            uint32_t localOffset = LCNPSBReadU32(bytes + cursor + 42);
            if (cursor + 46 + nameLength > zipData.length) break;
            NSString *name = [[NSString alloc] initWithBytes:bytes + cursor + 46
                                                      length:nameLength
                                                    encoding:NSUTF8StringEncoding] ?: @"";
            NSDictionary *entry = @{
                @"name": name, @"method": @(method),
                @"compressed": @(compressed), @"uncompressed": @(uncompressed),
                @"localOffset": @(localOffset),
            };
            NSArray<NSString *> *parts = [name componentsSeparatedByString:@"/"];
            if (parts.count == 3 && [parts[0] isEqualToString:@"Payload"] &&
                [parts[1] hasSuffix:@".app"] && [parts[2] isEqualToString:@"Info.plist"]) {
                infoEntry = entry;
            } else if (parts.count == 3 && [parts[0] isEqualToString:@"Payload"] &&
                       [parts[1] hasSuffix:@".app"] &&
                       [parts[2].lowercaseString containsString:@"appicon"] &&
                       [parts[2].lowercaseString hasSuffix:@".png"]) {
                [iconEntries addObject:entry];
            }
            cursor += 46 + nameLength + extraLength + commentLength;
        }
        if (infoEntry == nil) return nil;
        NSData *(^extract)(NSDictionary *) = ^NSData *(NSDictionary *entry) {
            NSUInteger local = [entry[@"localOffset"] unsignedIntegerValue];
            if (local + 30 > zipData.length ||
                LCNPSBReadU32(bytes + local) != 0x04034b50) return nil;
            uint16_t nameLength = LCNPSBReadU16(bytes + local + 26);
            uint16_t extraLength = LCNPSBReadU16(bytes + local + 28);
            NSUInteger start = local + 30 + nameLength + extraLength;
            NSUInteger compressed = [entry[@"compressed"] unsignedIntegerValue];
            if (start + compressed > zipData.length) return nil;
            NSData *raw = [zipData subdataWithRange:NSMakeRange(start, compressed)];
            uint16_t method = [entry[@"method"] unsignedShortValue];
            if (method == 0) return raw;
            if (method == 8) {
                return LCNPSBInflateRaw(raw,
                    [entry[@"uncompressed"] unsignedIntegerValue]);
            }
            return nil;
        };
        NSData *plistData = extract(infoEntry);
        if (plistData.length == 0) return nil;
        id plist = [NSPropertyListSerialization propertyListWithData:plistData
                                                               options:0
                                                                format:NULL error:NULL];
        if (![plist isKindOfClass:[NSDictionary class]]) return nil;
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        NSString *bundleID = LCNPSBString(plist[@"CFBundleIdentifier"]);
        NSString *name = LCNPSBString(plist[@"CFBundleDisplayName"]) ?:
                         LCNPSBString(plist[@"CFBundleName"]);
        NSString *version = LCNPSBString(plist[@"CFBundleShortVersionString"]);
        NSString *build = LCNPSBString(plist[@"CFBundleVersion"]);
        if (bundleID.length > 0) result[@"bundleIdentifier"] = bundleID;
        if (name.length > 0) result[@"name"] = name;
        if (version.length > 0) result[@"version"] = version;
        if (build.length > 0) result[@"build"] = build;
        [iconEntries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [b[@"uncompressed"] compare:a[@"uncompressed"]];
        }];
        if (iconEntries.count > 0) {
            NSData *iconData = extract(iconEntries.firstObject);
            if (iconData.length > 0 && iconData.length < 4 * 1024 * 1024) {
                result[@"iconData"] = iconData;
            }
        }
        return result;
    } @catch (NSException *exception) {
        return nil;
    }
}

static NSDictionary *LCNPSBInspectIPAFile(NSURL *fileURL) {
    @try {
        NSNumber *size = nil;
        [fileURL getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
        if (size.longLongValue <= 0 || size.longLongValue > 2LL * 1024 * 1024 * 1024) return nil;
        // IPA 检查需要中央目录；大包只读尾部定位后再按条目偏移读，
        // 这里为简单可靠，超过 512MB 不整读，避免内存峰值。
        if (size.longLongValue > 512LL * 1024 * 1024) return nil;
        NSData *data = [NSData dataWithContentsOfURL:fileURL
                                             options:NSDataReadingMappedIfSafe error:NULL];
        return LCNPSBInspectIPAData(data);
    } @catch (NSException *exception) {
        return nil;
    }
}

static NSData *LCNPSBRangeData(NSURL *url, long long start, long long end,
                               NSString *token) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 30.0;
    [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld", start, end]
        forHTTPHeaderField:@"Range"];
    [request setValue:@"LC-iOSNative/1 SourceBox" forHTTPHeaderField:@"User-Agent"];
    if (token.length > 0) {
        [request setValue:[@"Bearer " stringByAppendingString:token]
            forHTTPHeaderField:@"Authorization"];
    }
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block NSData *result = nil;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
                ? ((NSHTTPURLResponse *)response).statusCode : 0;
            if (error == nil && (status == 206 || status == 200)) result = data;
            dispatch_semaphore_signal(semaphore);
        }] resume];
    dispatch_semaphore_wait(semaphore,
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(35 * NSEC_PER_SEC)));
    return result;
}

// 远程 IPA 只取尾部中央目录 + Info.plist 条目，核对真实包名；
// 服务器不支持 Range 时返回 nil，调用方不拿未核对结果冒充已确认。
static NSDictionary *LCNPSBInspectRemoteIPA(NSURL *url, long long totalBytes,
                                            NSString *token) {
    @try {
        if (url == nil || totalBytes < 22) return nil;
        long long tailLength = MIN(totalBytes, 1024LL * 1024);
        NSData *tail = LCNPSBRangeData(url, totalBytes - tailLength,
                                       totalBytes - 1, token);
        if (tail.length < 22) return nil;
        const unsigned char *bytes = tail.bytes;
        NSInteger eocd = -1;
        for (NSInteger i = (NSInteger)tail.length - 22; i >= 0; i--) {
            if (LCNPSBReadU32(bytes + i) == 0x06054b50) { eocd = i; break; }
        }
        if (eocd < 0) return nil;
        uint32_t centralSize = LCNPSBReadU32(bytes + eocd + 12);
        uint32_t centralOffset = LCNPSBReadU32(bytes + eocd + 16);
        if (centralSize == 0 || centralSize > 8 * 1024 * 1024) return nil;
        NSData *central = LCNPSBRangeData(url, centralOffset,
                                          (long long)centralOffset + centralSize - 1,
                                          token);
        if (central.length < 46) return nil;
        const unsigned char *centralBytes = central.bytes;
        NSUInteger cursor = 0;
        NSDictionary *infoEntry = nil;
        while (cursor + 46 <= central.length &&
               LCNPSBReadU32(centralBytes + cursor) == 0x02014b50) {
            uint16_t method = LCNPSBReadU16(centralBytes + cursor + 10);
            uint32_t compressed = LCNPSBReadU32(centralBytes + cursor + 20);
            uint32_t uncompressed = LCNPSBReadU32(centralBytes + cursor + 24);
            uint16_t nameLength = LCNPSBReadU16(centralBytes + cursor + 28);
            uint16_t extraLength = LCNPSBReadU16(centralBytes + cursor + 30);
            uint16_t commentLength = LCNPSBReadU16(centralBytes + cursor + 32);
            uint32_t localOffset = LCNPSBReadU32(centralBytes + cursor + 42);
            if (cursor + 46 + nameLength > central.length) break;
            NSString *name = [[NSString alloc]
                initWithBytes:centralBytes + cursor + 46 length:nameLength
                     encoding:NSUTF8StringEncoding] ?: @"";
            NSArray<NSString *> *parts = [name componentsSeparatedByString:@"/"];
            if (parts.count == 3 && [parts[0] isEqualToString:@"Payload"] &&
                [parts[1] hasSuffix:@".app"] && [parts[2] isEqualToString:@"Info.plist"]) {
                infoEntry = @{@"method": @(method), @"compressed": @(compressed),
                              @"uncompressed": @(uncompressed),
                              @"localOffset": @(localOffset)};
                break;
            }
            cursor += 46 + nameLength + extraLength + commentLength;
        }
        if (infoEntry == nil) return nil;
        long long local = [infoEntry[@"localOffset"] longLongValue];
        NSData *header = LCNPSBRangeData(url, local, local + 4095, token);
        if (header.length < 30 || LCNPSBReadU32(header.bytes) != 0x04034b50) return nil;
        uint16_t nameLength = LCNPSBReadU16(header.bytes + 26);
        uint16_t extraLength = LCNPSBReadU16(header.bytes + 28);
        long long start = local + 30 + nameLength + extraLength;
        long long compressed = [infoEntry[@"compressed"] longLongValue];
        if (compressed <= 0 || compressed > 4 * 1024 * 1024) return nil;
        NSData *raw = LCNPSBRangeData(url, start, start + compressed - 1, token);
        NSData *plistData = nil;
        if ([infoEntry[@"method"] unsignedShortValue] == 0) plistData = raw;
        else if ([infoEntry[@"method"] unsignedShortValue] == 8) {
            plistData = LCNPSBInflateRaw(raw,
                [infoEntry[@"uncompressed"] unsignedIntegerValue]);
        }
        id plist = plistData.length > 0
            ? [NSPropertyListSerialization propertyListWithData:plistData
                                                         options:0 format:NULL error:NULL]
            : nil;
        if (![plist isKindOfClass:[NSDictionary class]]) return nil;
        NSMutableDictionary *result = [NSMutableDictionary dictionary];
        NSString *bundleID = LCNPSBString(plist[@"CFBundleIdentifier"]);
        NSString *name = LCNPSBString(plist[@"CFBundleDisplayName"]) ?:
                         LCNPSBString(plist[@"CFBundleName"]);
        NSString *version = LCNPSBString(plist[@"CFBundleShortVersionString"]);
        NSString *build = LCNPSBString(plist[@"CFBundleVersion"]);
        if (bundleID.length > 0) result[@"bundleIdentifier"] = bundleID;
        if (name.length > 0) result[@"name"] = name;
        if (version.length > 0) result[@"version"] = version;
        if (build.length > 0) result[@"build"] = build;
        return result;
    } @catch (NSException *exception) {
        return nil;
    }
}

#pragma mark - 下载引擎（分段、断点续传、暂停/继续、批量队列）

@class LCNPSBStore;

@interface LCNPSBDownloadEngine : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *jobs;
@property (nonatomic, copy, nullable) void (^onJobCompleted)(NSDictionary *job);
+ (instancetype)sharedEngine;
- (void)loadJobs;
- (NSMutableDictionary *)enqueueJob:(NSDictionary *)job;
- (void)pauseJob:(NSDictionary *)job;
- (void)resumeJob:(NSDictionary *)job;
- (void)cancelJob:(NSDictionary *)job deleteFiles:(BOOL)deleteFiles;
- (void)clearFinished;
- (void)updateJob:(NSDictionary *)job values:(NSDictionary *)values;
- (nullable NSMutableDictionary *)jobWithID:(NSString *)jobID;
- (nullable NSDictionary *)activeJobForBundleID:(NSString *)bundleID
                                        version:(nullable NSString *)version;
- (nullable NSDictionary *)failedJobForBundleID:(NSString *)bundleID
                                        version:(nullable NSString *)version
                                   installPhase:(BOOL)installPhase;
- (long long)downloadedBytesForJob:(NSDictionary *)job;
- (double)progressForJob:(NSDictionary *)job;
- (double)speedForJob:(NSDictionary *)job;
- (NSURL *)finalFileURLForJob:(NSDictionary *)job;
- (void)handleDidEnterBackground;
- (void)handleWillEnterForeground;
@end

@implementation LCNPSBDownloadEngine {
    NSURLSession *_session;
    NSMutableDictionary<NSString *, NSMutableArray<NSURLSessionDataTask *> *> *_tasks;
    NSMutableDictionary<NSString *, NSMutableDictionary *> *_speedSamples;
    dispatch_queue_t _queue;
    UIBackgroundTaskIdentifier _backgroundTask;
    NSTimer *_notifyTimer;
    BOOL _notifyPending;
}

+ (instancetype)sharedEngine {
    static LCNPSBDownloadEngine *engine = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ engine = [[LCNPSBDownloadEngine alloc] init]; });
    return engine;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _jobs = [NSMutableArray array];
        _tasks = [NSMutableDictionary dictionary];
        _speedSamples = [NSMutableDictionary dictionary];
        _queue = dispatch_queue_create("LCNPSourceBox.download", DISPATCH_QUEUE_SERIAL);
        _backgroundTask = UIBackgroundTaskInvalid;
        NSURLSessionConfiguration *configuration =
            [NSURLSessionConfiguration defaultSessionConfiguration];
        configuration.HTTPMaximumConnectionsPerHost = 16;
        configuration.timeoutIntervalForRequest = 60.0;
        configuration.timeoutIntervalForResource = 24 * 60 * 60;
        configuration.allowsCellularAccess = YES;
        configuration.waitsForConnectivity = YES;
        _session = [NSURLSession sessionWithConfiguration:configuration
                                                 delegate:self delegateQueue:nil];
        [self loadJobs];
    }
    return self;
}

- (NSURL *)jobsFileURL {
    NSURL *directory = LCNPSBSubdirectory(@"Downloads");
    return [directory URLByAppendingPathComponent:@"jobs.json"];
}

- (NSURL *)jobDirectory:(NSString *)jobID {
    NSURL *directory = LCNPSBSubdirectory(@"Downloads");
    NSURL *url = [directory URLByAppendingPathComponent:jobID ?: @"unknown"
                                            isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:url
                             withIntermediateDirectories:YES
                                              attributes:nil error:NULL];
    return url;
}

- (void)loadJobs {
    @try {
        NSData *data = [NSData dataWithContentsOfURL:[self jobsFileURL]];
        id json = data.length > 0
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if ([json isKindOfClass:[NSArray class]]) {
            for (id item in json) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSMutableDictionary *job = [item mutableCopy];
                if ([job[@"state"] isEqualToString:@"downloading"] ||
                    [job[@"state"] isEqualToString:@"preparing"]) {
                    job[@"state"] = @"paused";
                    job[@"errorMessage"] = @"下载已暂停，点继续可断点续传";
                }
                [_jobs addObject:job];
            }
        }
    } @catch (NSException *exception) {
    }
}

- (void)saveJobs {
    @try {
        NSMutableArray *plain = [NSMutableArray array];
        for (NSDictionary *job in _jobs) {
            NSMutableDictionary *copy = [job mutableCopy];
            [copy removeObjectForKey:@"speed"];
            [plain addObject:copy];
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:plain options:0 error:NULL];
        [data writeToURL:[self jobsFileURL] atomically:YES];
    } @catch (NSException *exception) {
    }
}

- (void)notifyChangedSoon {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_notifyPending) return;
        self->_notifyPending = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            self->_notifyPending = NO;
            LCNPSBPostChanged();
        });
    });
}

- (NSMutableDictionary *)jobWithID:(NSString *)jobID {
    for (NSMutableDictionary *job in _jobs) {
        if ([job[@"id"] isEqualToString:jobID]) return job;
    }
    return nil;
}

- (NSURL *)finalFileURLForJob:(NSDictionary *)job {
    NSString *fileName = LCNPSBString(job[@"fileName"]);
    if (fileName.length == 0) {
        NSString *extension = LCNPSBBool(job[@"isAPK"], NO) ? @"apk" : @"ipa";
        fileName = [NSString stringWithFormat:@"%@.%@",
            LCNPSBString(job[@"appName"]) ?: @"app", extension];
    }
    fileName = [[fileName componentsSeparatedByCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@"/:"]] componentsJoinedByString:@"-"];
    return [[self jobDirectory:job[@"id"]] URLByAppendingPathComponent:fileName];
}

- (long long)fileSizeAtURL:(NSURL *)url {
    NSNumber *size = nil;
    [url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
    return size.longLongValue;
}

- (long long)downloadedBytesForJob:(NSDictionary *)job {
    if ([job[@"state"] isEqualToString:@"completed"]) {
        long long finalSize = [self fileSizeAtURL:[self finalFileURLForJob:job]];
        if (finalSize > 0) return finalSize;
    }
    long long total = 0;
    NSArray *segments = [job[@"segments"] isKindOfClass:[NSArray class]]
        ? job[@"segments"] : @[];
    NSURL *directory = [self jobDirectory:job[@"id"]];
    for (NSUInteger i = 0; i < segments.count; i++) {
        NSURL *file = [directory URLByAppendingPathComponent:
            [NSString stringWithFormat:@"seg-%lu.part", (unsigned long)i]];
        total += [self fileSizeAtURL:file];
    }
    return total;
}

- (double)progressForJob:(NSDictionary *)job {
    long long total = [job[@"totalBytes"] longLongValue];
    if (total <= 0) return [job[@"state"] isEqualToString:@"completed"] ? 1.0 : 0.0;
    return MIN(1.0, MAX(0.0, (double)[self downloadedBytesForJob:job] / (double)total));
}

- (double)speedForJob:(NSDictionary *)job {
    NSDictionary *sample = _speedSamples[job[@"id"] ?: @""];
    return [sample[@"speed"] doubleValue];
}

- (NSDictionary *)activeJobForBundleID:(NSString *)bundleID version:(NSString *)version {
    for (NSDictionary *job in _jobs) {
        if (![job[@"bundleIdentifier"] isEqualToString:bundleID]) continue;
        if (version.length > 0 && ![job[@"version"] isEqualToString:version]) continue;
        NSString *state = job[@"state"];
        if ([state isEqualToString:@"downloading"] || [state isEqualToString:@"preparing"] ||
            [state isEqualToString:@"queued"] || [state isEqualToString:@"paused"] ||
            ([state isEqualToString:@"completed"] &&
             ([job[@"dispatchState"] isEqualToString:@"dispatching"] ||
              [job[@"dispatchState"] isEqualToString:@"waitingResult"] ||
              [job[@"dispatchState"] isEqualToString:@"deferred"]))) {
            return job;
        }
    }
    return nil;
}

- (NSDictionary *)failedJobForBundleID:(NSString *)bundleID
                               version:(NSString *)version
                          installPhase:(BOOL)installPhase {
    for (NSDictionary *job in _jobs) {
        if (![job[@"bundleIdentifier"] isEqualToString:bundleID]) continue;
        if (version.length > 0 && ![job[@"version"] isEqualToString:version]) continue;
        if (installPhase && [job[@"dispatchState"] isEqualToString:@"failed"]) return job;
        if (!installPhase && [job[@"state"] isEqualToString:@"failed"]) return job;
    }
    return nil;
}

- (NSMutableDictionary *)enqueueJob:(NSDictionary *)jobInfo {
    NSString *bundleID = LCNPSBString(jobInfo[@"bundleIdentifier"]) ?: @"";
    NSString *version = LCNPSBString(jobInfo[@"version"]) ?: @"";
    NSDictionary *active = [self activeJobForBundleID:bundleID version:version];
    if (active != nil) return (NSMutableDictionary *)active;
    NSMutableDictionary *job = [jobInfo mutableCopy];
    if (LCNPSBString(job[@"id"]).length == 0) job[@"id"] = [NSUUID UUID].UUIDString;
    if (job[@"state"] == nil) job[@"state"] = @"queued";
    if (job[@"dispatchState"] == nil) job[@"dispatchState"] = @"notDispatched";
    if (job[@"createdAt"] == nil) job[@"createdAt"] = @([NSDate date].timeIntervalSince1970);
    if (job[@"segments"] == nil) job[@"segments"] = @[];
    [_jobs insertObject:job atIndex:0];
    [self saveJobs];
    LCNPSBPostChanged();
    [self pumpQueue];
    return job;
}

- (NSUInteger)activeDownloadCount {
    NSUInteger count = 0;
    for (NSDictionary *job in _jobs) {
        if ([job[@"state"] isEqualToString:@"downloading"] ||
            [job[@"state"] isEqualToString:@"preparing"]) count++;
    }
    return count;
}

- (void)pumpQueue {
    // SourceBox 批量队列串行派发安装；下载本身最多 3 个任务并行，
    // 每个任务内部再分段多连接，避免大批任务把连接打满。
    while ([self activeDownloadCount] < 3) {
        NSMutableDictionary *next = nil;
        for (NSMutableDictionary *job in [_jobs reverseObjectEnumerator]) {
            if ([job[@"state"] isEqualToString:@"queued"]) { next = job; break; }
        }
        if (next == nil) break;
        [self startJob:next];
    }
}

- (void)updateJob:(NSDictionary *)job values:(NSDictionary *)values {
    NSMutableDictionary *target = [self jobWithID:job[@"id"]];
    if (target == nil) return;
    for (NSString *key in values) {
        id value = values[key];
        if (value == [NSNull null]) [target removeObjectForKey:key];
        else target[key] = value;
    }
    [self saveJobs];
    LCNPSBPostChanged();
}

- (void)startJob:(NSMutableDictionary *)job {
    if (LCNPSBBool(job[@"isLocalFile"], NO)) {
        job[@"state"] = @"completed";
        job[@"finishedAt"] = @([NSDate date].timeIntervalSince1970);
        [self saveJobs];
        LCNPSBPostChanged();
        if (self.onJobCompleted != nil) self.onJobCompleted(job);
        [self pumpQueue];
        return;
    }
    NSURL *url = [NSURL URLWithString:LCNPSBString(job[@"urlString"]) ?: @""];
    if (url == nil || url.host.length == 0) {
        job[@"state"] = @"failed";
        job[@"errorMessage"] = @"下载地址无效";
        [self saveJobs];
        LCNPSBPostChanged();
        [self pumpQueue];
        return;
    }
    job[@"state"] = @"preparing";
    [job removeObjectForKey:@"errorMessage"];
    [self saveJobs];
    LCNPSBPostChanged();
    NSString *jobID = job[@"id"];
    // 先探活：Range 0-0 拿到总大小、是否支持分段、最终地址与校验头。
    // 已有分段进度且总大小已知时直接续传，不重复探活拖慢恢复。
    if ([job[@"totalBytes"] longLongValue] > 0 &&
        [job[@"segments"] isKindOfClass:[NSArray class]] &&
        [job[@"segments"] count] > 0) {
        [self beginSegmentsForJob:job];
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 45.0;
    [request setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
    [request setValue:@"LC-iOSNative/1 SourceBox" forHTTPHeaderField:@"User-Agent"];
    __weak typeof(self) weakSelf = self;
    dispatch_queue_t queue = _queue;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(queue, ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            NSMutableDictionary *target = [strongSelf jobWithID:jobID];
            if (target == nil || ![target[@"state"] isEqualToString:@"preparing"]) return;
            NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]]
                ? (NSHTTPURLResponse *)response : nil;
            NSInteger status = http.statusCode;
            if (error != nil || (status != 206 && status != 200)) {
                target[@"state"] = @"failed";
                target[@"errorMessage"] = status > 0
                    ? [NSString stringWithFormat:@"下载失败（HTTP %ld）", (long)status]
                    : (error.localizedDescription ?: @"下载失败");
                [strongSelf saveJobs];
                LCNPSBPostChanged();
                [strongSelf pumpQueue];
                return;
            }
            long long total = 0;
            BOOL acceptsRanges = status == 206;
            NSString *contentRange = http.allHeaderFields[@"Content-Range"];
            if (contentRange.length > 0) {
                NSArray<NSString *> *parts = [contentRange componentsSeparatedByString:@"/"];
                if (parts.count == 2) total = [parts.lastObject longLongValue];
            }
            if (total <= 0 && response.expectedContentLength > 0 && status == 200) {
                total = response.expectedContentLength;
            }
            if (response.URL != nil) target[@"finalURLString"] = response.URL.absoluteString;
            NSString *etag = http.allHeaderFields[@"ETag"];
            NSString *modified = http.allHeaderFields[@"Last-Modified"];
            if (etag.length > 0) target[@"etag"] = etag;
            if (modified.length > 0) target[@"lastModified"] = modified;
            if (total > 0) target[@"totalBytes"] = @(total);
            target[@"acceptsRanges"] = @(acceptsRanges);
            [strongSelf planSegmentsForJob:target total:total acceptsRanges:acceptsRanges];
            [strongSelf saveJobs];
            [strongSelf beginSegmentsForJob:target];
        });
    }] resume];
}

- (void)planSegmentsForJob:(NSMutableDictionary *)job
                     total:(long long)total
            acceptsRanges:(BOOL)acceptsRanges {
    if ([job[@"segments"] isKindOfClass:[NSArray class]] &&
        [job[@"segments"] count] > 0) return;
    NSMutableArray *segments = [NSMutableArray array];
    if (total <= 0 || !acceptsRanges) {
        [segments addObject:@{@"start": @0, @"end": @-1}];
    } else {
        // 约 8MB 一段、最多 16 段并行；小文件不硬拆。
        long long segmentSize = 8LL * 1024 * 1024;
        NSInteger count = (NSInteger)MIN(16, MAX(1, (total + segmentSize - 1) / segmentSize));
        long long each = (total + count - 1) / count;
        for (NSInteger i = 0; i < count; i++) {
            long long start = i * each;
            long long end = MIN(total - 1, start + each - 1);
            if (start > end) break;
            [segments addObject:@{@"start": @(start), @"end": @(end)}];
        }
    }
    job[@"segments"] = segments;
}

- (void)beginSegmentsForJob:(NSMutableDictionary *)job {
    NSString *jobID = job[@"id"];
    NSURL *url = [NSURL URLWithString:
        LCNPSBString(job[@"finalURLString"]) ?: LCNPSBString(job[@"urlString"]) ?: @""];
    if (url == nil) {
        job[@"state"] = @"failed";
        job[@"errorMessage"] = @"下载地址无效";
        [self saveJobs];
        LCNPSBPostChanged();
        [self pumpQueue];
        return;
    }
    NSArray *segments = job[@"segments"];
    NSURL *directory = [self jobDirectory:jobID];
    NSMutableArray<NSURLSessionDataTask *> *tasks = [NSMutableArray array];
    BOOL allComplete = YES;
    for (NSUInteger i = 0; i < segments.count; i++) {
        NSDictionary *segment = segments[i];
        long long start = [segment[@"start"] longLongValue];
        long long end = [segment[@"end"] longLongValue];
        NSURL *file = [directory URLByAppendingPathComponent:
            [NSString stringWithFormat:@"seg-%lu.part", (unsigned long)i]];
        long long written = [self fileSizeAtURL:file];
        if (end >= start && written >= end - start + 1) continue;
        allComplete = NO;
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        request.timeoutInterval = 60.0;
        [request setValue:@"LC-iOSNative/1 SourceBox" forHTTPHeaderField:@"User-Agent"];
        if (end >= start) {
            [request setValue:[NSString stringWithFormat:@"bytes=%lld-%lld",
                start + written, end] forHTTPHeaderField:@"Range"];
        } else if (written > 0 && LCNPSBBool(job[@"acceptsRanges"], NO)) {
            [request setValue:[NSString stringWithFormat:@"bytes=%lld-", written]
                forHTTPHeaderField:@"Range"];
        } else if (written > 0) {
            // 服务器不支持断点：单流只能重下这一段，不假装续传。
            [[NSFileManager defaultManager] removeItemAtURL:file error:NULL];
        }
        NSURLSessionDataTask *task = [_session dataTaskWithRequest:request];
        task.taskDescription = [NSString stringWithFormat:@"%@|%lu", jobID, (unsigned long)i];
        [tasks addObject:task];
    }
    if (allComplete) {
        [self finishJobIfComplete:job];
        return;
    }
    job[@"state"] = @"downloading";
    _tasks[jobID] = tasks;
    _speedSamples[jobID] = [@{@"bytes": @([self downloadedBytesForJob:job]),
                                @"time": @([NSDate date].timeIntervalSince1970),
                                @"speed": @0} mutableCopy];
    [self saveJobs];
    LCNPSBPostChanged();
    for (NSURLSessionDataTask *task in tasks) [task resume];
}

- (void)pauseJob:(NSDictionary *)job {
    NSMutableDictionary *target = [self jobWithID:job[@"id"]];
    if (target == nil) return;
    target[@"state"] = @"paused";
    for (NSURLSessionDataTask *task in _tasks[target[@"id"]] ?: @[]) [task cancel];
    [_tasks removeObjectForKey:target[@"id"]];
    [self saveJobs];
    LCNPSBPostChanged();
    [self pumpQueue];
}

- (void)resumeJob:(NSDictionary *)job {
    NSMutableDictionary *target = [self jobWithID:job[@"id"]];
    if (target == nil) return;
    if ([target[@"state"] isEqualToString:@"completed"]) {
        if (self.onJobCompleted != nil) self.onJobCompleted(target);
        return;
    }
    target[@"state"] = @"queued";
    [target removeObjectForKey:@"errorMessage"];
    [self saveJobs];
    LCNPSBPostChanged();
    [self pumpQueue];
}

- (void)cancelJob:(NSDictionary *)job deleteFiles:(BOOL)deleteFiles {
    NSString *jobID = job[@"id"];
    for (NSURLSessionDataTask *task in _tasks[jobID] ?: @[]) [task cancel];
    [_tasks removeObjectForKey:jobID];
    NSMutableDictionary *target = [self jobWithID:jobID];
    if (target != nil) [_jobs removeObject:target];
    if (deleteFiles) {
        [[NSFileManager defaultManager] removeItemAtURL:[self jobDirectory:jobID]
                                                  error:NULL];
    }
    [self saveJobs];
    LCNPSBPostChanged();
    [self pumpQueue];
}

- (void)clearFinished {
    NSMutableArray *keep = [NSMutableArray array];
    for (NSMutableDictionary *job in _jobs) {
        BOOL finished = [job[@"state"] isEqualToString:@"completed"] &&
            ([job[@"dispatchState"] isEqualToString:@"succeeded"] ||
             [job[@"dispatchState"] isEqualToString:@"failed"] ||
             [job[@"dispatchState"] isEqualToString:@"notDispatched"]);
        if (finished) {
            [[NSFileManager defaultManager] removeItemAtURL:[self jobDirectory:job[@"id"]]
                                                      error:NULL];
        } else {
            [keep addObject:job];
        }
    }
    _jobs = keep;
    [self saveJobs];
    LCNPSBPostChanged();
}

- (void)finishJobIfComplete:(NSMutableDictionary *)job {
    NSString *jobID = job[@"id"];
    NSArray *segments = job[@"segments"];
    NSURL *directory = [self jobDirectory:jobID];
    long long total = [job[@"totalBytes"] longLongValue];
    long long downloaded = [self downloadedBytesForJob:job];
    if (total > 0 && downloaded < total) {
        // 还有缺口：重新排队补缺失分段（断点续传只补缺口）。
        job[@"state"] = @"queued";
        [self saveJobs];
        [self pumpQueue];
        return;
    }
    NSURL *finalURL = [self finalFileURLForJob:job];
    [[NSFileManager defaultManager] removeItemAtURL:finalURL error:NULL];
    [[NSFileManager defaultManager] createFileAtPath:finalURL.path
                                            contents:nil attributes:nil];
    NSFileHandle *output = [NSFileHandle fileHandleForWritingToURL:finalURL error:NULL];
    if (output == nil) {
        job[@"state"] = @"failed";
        job[@"errorMessage"] = @"下载文件合并失败";
        [self saveJobs];
        LCNPSBPostChanged();
        [self pumpQueue];
        return;
    }
    @try {
        for (NSUInteger i = 0; i < segments.count; i++) {
            NSURL *file = [directory URLByAppendingPathComponent:
                [NSString stringWithFormat:@"seg-%lu.part", (unsigned long)i]];
            NSFileHandle *input = [NSFileHandle fileHandleForReadingFromURL:file error:NULL];
            while (YES) {
                NSData *chunk = [input readDataOfLength:1024 * 1024];
                if (chunk.length == 0) break;
                [output writeData:chunk];
            }
            [input closeFile];
        }
        [output closeFile];
    } @catch (NSException *exception) {
        job[@"state"] = @"failed";
        job[@"errorMessage"] = @"下载文件合并失败";
        [self saveJobs];
        LCNPSBPostChanged();
        [self pumpQueue];
        return;
    }
    long long finalSize = [self fileSizeAtURL:finalURL];
    if (total <= 0) job[@"totalBytes"] = @(finalSize);
    // 下载完核对真实包名/版本（占位包名源与链接下载靠这一步对账）。
    if (!LCNPSBBool(job[@"isAPK"], NO)) {
        NSDictionary *info = LCNPSBInspectIPAFile(finalURL);
        if (info[@"bundleIdentifier"] != nil) {
            job[@"realBundleIdentifier"] = info[@"bundleIdentifier"];
            if ([job[@"bundleIdentifier"] hasPrefix:@"sb."]) {
                job[@"bundleIdentifier"] = info[@"bundleIdentifier"];
            }
        }
        if (info[@"name"] != nil && LCNPSBBool(job[@"isLinkDownload"], NO)) {
            job[@"appName"] = info[@"name"];
        }
        if (info[@"version"] != nil &&
            (LCNPSBString(job[@"version"]).length == 0 ||
             LCNPSBBool(job[@"isLinkDownload"], NO))) {
            job[@"version"] = info[@"version"];
        }
        if (info[@"build"] != nil) job[@"build"] = info[@"build"];
        if (info[@"iconData"] != nil) {
            NSURL *iconURL = [directory URLByAppendingPathComponent:@"icon.png"];
            [info[@"iconData"] writeToURL:iconURL atomically:YES];
            job[@"localIconPath"] = iconURL.path;
        }
    }
    job[@"state"] = @"completed";
    job[@"finishedAt"] = @([NSDate date].timeIntervalSince1970);
    [job removeObjectForKey:@"errorMessage"];
    [_tasks removeObjectForKey:jobID];
    [self saveJobs];
    LCNPSBPostChanged();
    if (self.onJobCompleted != nil) self.onJobCompleted(job);
    [self pumpQueue];
}

#pragma mark NSURLSessionDataDelegate

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]]
        ? (NSHTTPURLResponse *)response : nil;
    NSInteger status = http.statusCode;
    if (status != 200 && status != 206) {
        completionHandler(NSURLSessionResponseCancel);
        NSArray<NSString *> *parts = [dataTask.taskDescription componentsSeparatedByString:@"|"];
        dispatch_async(_queue, ^{
            NSMutableDictionary *job = [self jobWithID:parts.firstObject];
            if (job == nil || [job[@"state"] isEqualToString:@"paused"]) return;
            job[@"state"] = @"failed";
            job[@"errorMessage"] = [NSString stringWithFormat:@"下载失败（HTTP %ld）", (long)status];
            for (NSURLSessionDataTask *task in self->_tasks[job[@"id"]] ?: @[]) [task cancel];
            [self->_tasks removeObjectForKey:job[@"id"]];
            [self saveJobs];
            LCNPSBPostChanged();
            [self pumpQueue];
        });
        return;
    }
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
    NSArray<NSString *> *parts = [dataTask.taskDescription componentsSeparatedByString:@"|"];
    if (parts.count != 2) return;
    NSString *jobID = parts[0];
    NSUInteger segmentIndex = (NSUInteger)parts[1].integerValue;
    dispatch_async(_queue, ^{
        NSMutableDictionary *job = [self jobWithID:jobID];
        if (job == nil || [job[@"state"] isEqualToString:@"paused"]) return;
        NSURL *file = [[self jobDirectory:jobID] URLByAppendingPathComponent:
            [NSString stringWithFormat:@"seg-%lu.part", (unsigned long)segmentIndex]];
        if (![[NSFileManager defaultManager] fileExistsAtPath:file.path]) {
            [[NSFileManager defaultManager] createFileAtPath:file.path
                                                    contents:nil attributes:nil];
        }
        NSFileHandle *handle = [NSFileHandle fileHandleForWritingToURL:file error:NULL];
        @try {
            [handle seekToEndOfFile];
            [handle writeData:data];
            [handle closeFile];
        } @catch (NSException *exception) {
            job[@"state"] = @"failed";
            job[@"errorMessage"] = @"写入下载文件失败";
            [self saveJobs];
            LCNPSBPostChanged();
            return;
        }
        NSMutableDictionary *sample = self->_speedSamples[jobID];
        NSTimeInterval now = [NSDate date].timeIntervalSince1970;
        if (sample != nil && now - [sample[@"time"] doubleValue] >= 0.8) {
            long long bytes = [self downloadedBytesForJob:job];
            double elapsed = now - [sample[@"time"] doubleValue];
            double speed = elapsed > 0
                ? MAX(0, (double)(bytes - [sample[@"bytes"] longLongValue])) / elapsed : 0;
            sample[@"bytes"] = @(bytes);
            sample[@"time"] = @(now);
            sample[@"speed"] = @(speed);
        }
        [self notifyChangedSoon];
    });
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
    NSArray<NSString *> *parts = [task.taskDescription componentsSeparatedByString:@"|"];
    if (parts.count != 2) return;
    NSString *jobID = parts[0];
    dispatch_async(_queue, ^{
        NSMutableDictionary *job = [self jobWithID:jobID];
        if (job == nil) return;
        if ([job[@"state"] isEqualToString:@"paused"] ||
            [job[@"state"] isEqualToString:@"failed"]) return;
        NSMutableArray *tasks = self->_tasks[jobID];
        [tasks removeObject:(NSURLSessionDataTask *)task];
        if (error != nil && error.code != NSURLErrorCancelled) {
            // 单段失败先自动重试一次整任务续传；仍失败才标失败，
            // 已下分段保留，点重试只补缺口。
            NSInteger retries = [job[@"retryCount"] integerValue];
            if (retries < 2) {
                job[@"retryCount"] = @(retries + 1);
                for (NSURLSessionDataTask *other in tasks) [other cancel];
                [self->_tasks removeObjectForKey:jobID];
                job[@"state"] = @"queued";
                [self saveJobs];
                LCNPSBPostChanged();
                [self pumpQueue];
                return;
            }
            job[@"state"] = @"failed";
            job[@"errorMessage"] = error.localizedDescription ?: @"下载失败";
            for (NSURLSessionDataTask *other in tasks) [other cancel];
            [self->_tasks removeObjectForKey:jobID];
            [self saveJobs];
            LCNPSBPostChanged();
            [self pumpQueue];
            return;
        }
        if (tasks.count == 0) {
            [self->_tasks removeObjectForKey:jobID];
            [self finishJobIfComplete:job];
        }
    });
}

- (void)handleDidEnterBackground {
    // 插件在 LC 宿主进程内，没有独立后台下载会话；切后台申请后台时间
    // 继续下，时间用完暂停保留进度，回前台自动续传。
    if ([self activeDownloadCount] == 0) return;
    __weak typeof(self) weakSelf = self;
    _backgroundTask = [[UIApplication sharedApplication]
        beginBackgroundTaskWithName:@"LCNPSourceBoxDownload"
                  expirationHandler:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        for (NSMutableDictionary *job in [strongSelf.jobs copy]) {
            if ([job[@"state"] isEqualToString:@"downloading"] ||
                [job[@"state"] isEqualToString:@"preparing"]) {
                job[@"state"] = @"queued";
                for (NSURLSessionDataTask *task in strongSelf->_tasks[job[@"id"]] ?: @[]) {
                    [task cancel];
                }
                [strongSelf->_tasks removeObjectForKey:job[@"id"]];
            }
        }
        [strongSelf saveJobs];
        if (strongSelf->_backgroundTask != UIBackgroundTaskInvalid) {
            [[UIApplication sharedApplication] endBackgroundTask:strongSelf->_backgroundTask];
            strongSelf->_backgroundTask = UIBackgroundTaskInvalid;
        }
    }];
}

- (void)handleWillEnterForeground {
    if (_backgroundTask != UIBackgroundTaskInvalid) {
        [[UIApplication sharedApplication] endBackgroundTask:_backgroundTask];
        _backgroundTask = UIBackgroundTaskInvalid;
    }
    [self pumpQueue];
}

@end

#pragma mark - GitHub Token（只存本机钥匙串）

static NSString *LCNPSBGitHubToken(void) {
    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassGenericPassword,
        (id)kSecAttrService: @"LC-iOSNative.SourceBox.GitHub",
        (id)kSecAttrAccount: @"token",
        (id)kSecReturnData: @YES,
        (id)kSecMatchLimit: (id)kSecMatchLimitOne,
    };
    CFTypeRef result = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)query, &result);
    if (status != errSecSuccess || result == NULL) return nil;
    NSData *data = (__bridge_transfer NSData *)result;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

static void LCNPSBSetGitHubToken(NSString *token) {
    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassGenericPassword,
        (id)kSecAttrService: @"LC-iOSNative.SourceBox.GitHub",
        (id)kSecAttrAccount: @"token",
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
    if (token.length == 0) return;
    NSMutableDictionary *item = [query mutableCopy];
    item[(id)kSecValueData] = [token dataUsingEncoding:NSUTF8StringEncoding];
    item[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly;
    SecItemAdd((__bridge CFDictionaryRef)item, NULL);
}

#pragma mark - 链接下载解析

static NSDictionary *LCNPSBParseDownloadLink(NSString *raw, NSString **errorMessage) {
    NSString *trimmed = LCNPSBTrim(raw ?: @"");
    if (trimmed.length == 0) {
        if (errorMessage != NULL) *errorMessage = @"先粘贴一个下载链接";
        return nil;
    }
    NSString *candidate = trimmed;
    if ([NSURL URLWithString:trimmed].scheme.length == 0) {
        NSRegularExpression *regex = [NSRegularExpression
            regularExpressionWithPattern:@"(?i)(https?|altstore|sidestore|sourcebox|itms-services)://[^\\s<>\"'，。；]+"
                                 options:0 error:NULL];
        NSTextCheckingResult *match = [regex firstMatchInString:trimmed options:0
                                                           range:NSMakeRange(0, trimmed.length)];
        if (match == nil) {
            if (errorMessage != NULL) *errorMessage = @"链接格式不正确，请粘贴 IPA 直链或 altstore:// 安装链接";
            return nil;
        }
        candidate = [trimmed substringWithRange:match.range];
        while (candidate.length > 0 &&
               [@")]}>,.;" containsString:[candidate substringFromIndex:candidate.length - 1]]) {
            candidate = [candidate substringToIndex:candidate.length - 1];
        }
    }
    for (NSInteger depth = 0; depth <= 3; depth++) {
        NSURL *url = [NSURL URLWithString:candidate];
        NSString *scheme = url.scheme.lowercaseString;
        if (url == nil || scheme.length == 0) break;
        if ([@[@"altstore", @"sidestore", @"sourcebox", @"itms-services"] containsObject:scheme]) {
            NSURLComponents *components = [NSURLComponents componentsWithURL:url
                                                     resolvingAgainstBaseURL:NO];
            NSString *inner = nil;
            for (NSString *name in @[@"url", @"downloadURL", @"downloadUrl", @"ipa", @"link", @"file"]) {
                for (NSURLQueryItem *item in components.queryItems ?: @[]) {
                    if ([item.name.lowercaseString isEqualToString:name.lowercaseString] &&
                        item.value.length > 0) {
                        inner = item.value;
                        break;
                    }
                }
                if (inner.length > 0) break;
            }
            if (inner.length == 0) break;
            if ([scheme isEqualToString:@"itms-services"]) {
                return @{@"url": inner, @"isManifest": @YES};
            }
            candidate = inner;
            continue;
        }
        if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
            NSURL *direct = url;
            if ([url.host.lowercaseString isEqualToString:@"github.com"]) {
                NSArray<NSString *> *parts = [url.pathComponents filteredArrayUsingPredicate:
                    [NSPredicate predicateWithFormat:@"SELF != '/'"]];
                if (parts.count >= 5 &&
                    ([parts[2] isEqualToString:@"blob"] || [parts[2] isEqualToString:@"raw"])) {
                    NSString *rest = [[parts subarrayWithRange:NSMakeRange(3, parts.count - 3)]
                        componentsJoinedByString:@"/"];
                    direct = [NSURL URLWithString:[NSString stringWithFormat:
                        @"https://raw.githubusercontent.com/%@/%@/%@", parts[0], parts[1], rest]] ?: url;
                }
            }
            if ([direct.pathExtension.lowercaseString isEqualToString:@"json"]) {
                if (errorMessage != NULL) {
                    *errorMessage = @"这是软件源链接，不是 IPA。请到「软件源」里添加这个源";
                }
                return nil;
            }
            NSString *base = [direct.lastPathComponent stringByRemovingPercentEncoding] ?:
                             direct.lastPathComponent;
            if ([base.lowercaseString hasSuffix:@".ipa"] ||
                [base.lowercaseString hasSuffix:@".apk"]) {
                base = [base substringToIndex:base.length - 4];
            }
            base = LCNPSBTrim([base stringByReplacingOccurrencesOfString:@"_" withString:@" "]);
            NSSet *generic = [NSSet setWithArray:@[@"", @"download", @"app", @"file", @"index", @"manifest"]];
            if ([generic containsObject:base.lowercaseString]) base = direct.host ?: @"链接下载";
            NSString *version = nil;
            NSRegularExpression *versionRegex = [NSRegularExpression
                regularExpressionWithPattern:@"(?i)(?:^|[^0-9])v?(\\d+\\.\\d+(?:\\.\\d+){0,3})"
                                     options:0 error:NULL];
            NSTextCheckingResult *match = [versionRegex firstMatchInString:direct.lastPathComponent
                                                                    options:0
                                                                      range:NSMakeRange(0, direct.lastPathComponent.length)];
            if (match != nil && match.numberOfRanges > 1) {
                version = [direct.lastPathComponent substringWithRange:[match rangeAtIndex:1]];
            }
            NSMutableDictionary *result = [@{
                @"url": direct.absoluteString,
                @"isManifest": @([direct.pathExtension.lowercaseString isEqualToString:@"plist"]),
                @"name": base.length > 60 ? [base substringToIndex:60] : base,
                @"isAPK": @([direct.pathExtension.lowercaseString isEqualToString:@"apk"]),
            } mutableCopy];
            if (version.length > 0) result[@"version"] = version;
            return result;
        }
        if (errorMessage != NULL) {
            *errorMessage = [NSString stringWithFormat:
                @"不支持 %@:// 链接，请粘贴 http(s) IPA 直链", scheme];
        }
        return nil;
    }
    if (errorMessage != NULL) *errorMessage = @"链接格式不正确，请粘贴 IPA 直链或 altstore:// 安装链接";
    return nil;
}

#pragma mark - 数据层

@interface LCNPSBStore : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *records;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *payloads;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *metadata;
@property (nonatomic, strong) NSMutableSet<NSString *> *refreshing;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *refreshProgress;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDate *> *refreshFinishedAt;
@property (nonatomic, strong) NSArray<NSDictionary *> *catalog;
@property (nonatomic, strong) NSArray<NSDictionary *> *catalogNewest;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSDictionary *> *> *sourceEntries;
@property (nonatomic, strong) NSMutableDictionary<NSString *, LCNPAppModel *> *installedByBundleID;
@property (nonatomic, strong) NSMutableDictionary<NSString *, LCNPAppModel *> *installedByNameKey;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *githubUpdates;
@property (nonatomic, assign) BOOL githubChecking;
@property (nonatomic, copy) NSString *githubStatusText;
@property (nonatomic, assign) BOOL cacheLoaded;
@property (nonatomic, copy, nullable) NSString *globalError;
+ (instancetype)sharedStore;
- (void)loadIfNeeded;
- (void)refreshInstalled;
- (void)autoRefreshIfNeeded;
- (void)refreshAllForce:(BOOL)force completion:(nullable void (^)(void))completion;
- (void)refreshRecord:(NSDictionary *)record force:(BOOL)force
           completion:(nullable void (^)(void))completion;
- (NSArray<NSString *> *)extractSourceLinks:(NSString *)text;
- (NSArray<NSDictionary *> *)addSourcesFromText:(NSString *)text;
- (NSDictionary *)importHostSources;
- (void)addLocalSourceData:(NSData *)data suggestedName:(NSString *)name;
- (void)deleteRecord:(NSDictionary *)record;
- (void)setRecord:(NSDictionary *)record enabled:(BOOL)enabled;
- (void)applyRecordOrder:(NSArray<NSString *> *)recordIDs;
- (void)updateRecord:(NSDictionary *)record customName:(NSString *)customName
           urlString:(NSString *)urlString;
- (NSString *)sourceNameForRecord:(NSDictionary *)record;
- (nullable NSNumber *)appCountForRecord:(NSDictionary *)record;
- (NSInteger)filteredCountForRecord:(NSDictionary *)record;
- (NSInteger)lockedCountForRecord:(NSDictionary *)record;
- (NSInteger)downloadableCountForRecord:(NSDictionary *)record;
- (BOOL)isStoreRecord:(NSDictionary *)record;
- (NSArray<NSDictionary *> *)entriesForRecord:(NSDictionary *)record newest:(BOOL)newest;
- (NSDictionary *)bestEntryForEntry:(NSDictionary *)entry;
- (NSArray<NSDictionary *> *)membersForEntry:(NSDictionary *)entry;
- (NSString *)sourceSummaryForEntry:(NSDictionary *)entry;
- (nullable LCNPAppModel *)installedAppForEntry:(NSDictionary *)entry;
- (NSDictionary *)installStateForEntry:(NSDictionary *)entry;
- (NSArray<NSDictionary *> *)visibleUpdates;
- (NSArray<NSDictionary *> *)upToDateEntries;
- (NSArray<NSDictionary *> *)ignoredEntries;
- (NSInteger)badgeUpdateCount;
- (void)ignoreEntry:(NSDictionary *)entry;
- (void)skipVersionForEntry:(NSDictionary *)entry;
- (void)unignoreEntry:(NSDictionary *)entry;
- (BOOL)isIgnoredEntry:(NSDictionary *)entry;
- (nullable NSString *)skippedVersionForEntry:(NSDictionary *)entry;
- (void)enqueueEntry:(NSDictionary *)entry version:(nullable NSDictionary *)version;
- (NSInteger)enqueueBatchEntries:(NSArray<NSDictionary *> *)entries;
- (void)enqueueLinkURL:(NSURL *)url name:(NSString *)name
               version:(nullable NSString *)version isAPK:(BOOL)isAPK;
- (NSInteger)enqueueLocalFiles:(NSArray<NSURL *> *)fileURLs;
- (void)dispatchJob:(NSDictionary *)job;
- (void)checkPendingDispatches;
- (BOOL)githubUpdatesEnabled;
- (void)setGithubUpdatesEnabled:(BOOL)enabled;
- (void)startGitHubCheckForce:(BOOL)force;
- (NSString *)unlockStateForRecord:(NSDictionary *)record;
- (nullable NSString *)effectiveUDIDForRecord:(NSDictionary *)record;
- (void)setUDID:(NSString *)udid forRecord:(NSDictionary *)record;
- (void)unlockRecord:(NSDictionary *)record udid:(NSString *)udid code:(NSString *)code
          completion:(void (^)(BOOL bound, NSString *message))completion;
- (BOOL)showFilteredEntries;
- (NSInteger)layoutMode;
- (void)setLayoutMode:(NSInteger)mode;
- (NSInteger)sortMode;
- (void)setSortMode:(NSInteger)mode;
- (NSArray<NSDictionary *> *)catalogEntries;
- (NSArray<NSDictionary *> *)entriesForRecord:(NSDictionary *)record;
- (void)queueDispatchForJob:(NSDictionary *)job;
- (void)setShowFilteredEntries:(BOOL)show;
@end

@implementation LCNPSBStore {
    NSURLSession *_fetchSession;
    NSMutableDictionary<NSString *, NSMutableData *> *_fetchData;
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *_fetchCandidates;
    NSMutableDictionary<NSString *, NSMutableArray *> *_fetchCompletions;
    dispatch_queue_t _workQueue;
    BOOL _loaded;
    BOOL _installedScanning;
    NSDate *_lastAutoRefresh;
    NSDate *_githubLastChecked;
    BOOL _dispatching;
    NSMutableArray<NSString *> *_dispatchQueue;
    NSTimer *_dispatchTimer;
    NSMutableDictionary *_githubCache;
}

+ (instancetype)sharedStore {
    static LCNPSBStore *store = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ store = [[LCNPSBStore alloc] init]; });
    return store;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _records = [NSMutableArray array];
        _payloads = [NSMutableDictionary dictionary];
        _metadata = [NSMutableDictionary dictionary];
        _refreshing = [NSMutableSet set];
        _refreshProgress = [NSMutableDictionary dictionary];
        _refreshFinishedAt = [NSMutableDictionary dictionary];
        _catalog = @[];
        _catalogNewest = @[];
        _sourceEntries = [NSMutableDictionary dictionary];
        _installedByBundleID = [NSMutableDictionary dictionary];
        _installedByNameKey = [NSMutableDictionary dictionary];
        _githubUpdates = [NSMutableArray array];
        _githubStatusText = @"";
        _fetchData = [NSMutableDictionary dictionary];
        _fetchCandidates = [NSMutableDictionary dictionary];
        _fetchCompletions = [NSMutableDictionary dictionary];
        _dispatchQueue = [NSMutableArray array];
        _workQueue = dispatch_queue_create("LCNPSourceBox.store", DISPATCH_QUEUE_SERIAL);
        NSURLSessionConfiguration *configuration =
            [NSURLSessionConfiguration defaultSessionConfiguration];
        configuration.HTTPMaximumConnectionsPerHost = 8;
        configuration.timeoutIntervalForRequest = 60.0;
        configuration.waitsForConnectivity = YES;
        _fetchSession = [NSURLSession sessionWithConfiguration:configuration
                                                      delegate:self delegateQueue:nil];
        __weak typeof(self) weakSelf = self;
        [LCNPSBDownloadEngine sharedEngine].onJobCompleted = ^(NSDictionary *job) {
            [weakSelf queueDispatchForJob:job];
        };
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(handleDidBecomeActive)
                name:UIApplicationDidBecomeActiveNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
            selector:@selector(handleDidEnterBackground)
                name:UIApplicationDidEnterBackgroundNotification object:nil];
    }
    return self;
}

- (void)handleDidBecomeActive {
    [[LCNPSBDownloadEngine sharedEngine] handleWillEnterForeground];
    [self refreshInstalled];
    [self checkPendingDispatches];
    [self autoRefreshIfNeeded];
}

- (void)handleDidEnterBackground {
    [[LCNPSBDownloadEngine sharedEngine] handleDidEnterBackground];
}

- (NSUserDefaults *)defaults { return [LCNPEnv pluginDefaults]; }
- (NSString *)defaultsKey:(NSString *)key {
    return [LCNPDefaultsPrefix stringByAppendingString:key];
}

- (id)storedObjectForKey:(NSString *)key {
    return [[self defaults] objectForKey:[self defaultsKey:key]];
}
- (void)storeObject:(id)object forKey:(NSString *)key {
    NSUserDefaults *defaults = [self defaults];
    if (object == nil) [defaults removeObjectForKey:[self defaultsKey:key]];
    else [defaults setObject:object forKey:[self defaultsKey:key]];
    [defaults synchronize];
}

#pragma mark 源列表与 LC 同步

- (NSArray<NSString *> *)hostSourceURLs {
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    NSMutableArray<NSUserDefaults *> *stores = [NSMutableArray array];
    @try {
        [stores addObject:[NSUserDefaults standardUserDefaults]];
        id appGroup = LCNPCallObjectClassMethod(@"LCUtils", @"appGroupUserDefault");
        if ([appGroup isKindOfClass:[NSUserDefaults class]] &&
            ![stores containsObject:appGroup]) [stores addObject:appGroup];
        NSString *groupID = LCNPStringFromObject(
            LCNPCallObjectClassMethod(@"LCSharedUtils", @"appGroupID"));
        if (groupID.length > 0) {
            NSUserDefaults *suite = [[NSUserDefaults alloc] initWithSuiteName:groupID];
            if (suite != nil) [stores addObject:suite];
        }
        [stores addObject:[self defaults]];
    } @catch (NSException *exception) {
    }
    for (NSUserDefaults *store in stores) {
        id value = [store objectForKey:@"LCAltStoreSourceURLs"];
        NSArray *items = nil;
        if ([value isKindOfClass:[NSArray class]]) items = value;
        else if ([value isKindOfClass:[NSString class]]) items = @[value];
        for (id item in items ?: @[]) {
            NSString *url = LCNPSBString(item);
            if (url.length > 0 && ![urls containsObject:url]) [urls addObject:url];
        }
    }
    return urls;
}

- (void)writeHostSourceURLs {
    NSMutableArray<NSString *> *urls = [NSMutableArray array];
    for (NSDictionary *record in _records) {
        if (LCNPSBBool(record[@"isLocalFile"], NO)) continue;
        if (!LCNPSBBool(record[@"enabled"], YES)) continue;
        NSString *url = LCNPSBString(record[@"urlString"]);
        if (url.length > 0 && ![urls containsObject:url]) [urls addObject:url];
    }
    @try {
        [[NSUserDefaults standardUserDefaults] setObject:urls forKey:@"LCAltStoreSourceURLs"];
        [[NSUserDefaults standardUserDefaults] synchronize];
        id appGroup = LCNPCallObjectClassMethod(@"LCUtils", @"appGroupUserDefault");
        if ([appGroup isKindOfClass:[NSUserDefaults class]]) {
            [(NSUserDefaults *)appGroup setObject:urls forKey:@"LCAltStoreSourceURLs"];
            [(NSUserDefaults *)appGroup synchronize];
        }
    } @catch (NSException *exception) {
    }
}

- (void)saveRecords {
    NSMutableArray *plain = [NSMutableArray array];
    for (NSDictionary *record in _records) [plain addObject:[record copy]];
    [self storeObject:plain forKey:LCNPSBRecordsKey];
    [self writeHostSourceURLs];
}

- (NSMutableDictionary *)recordWithID:(NSString *)recordID {
    for (NSMutableDictionary *record in _records) {
        if ([record[@"id"] isEqualToString:recordID]) return record;
    }
    return nil;
}

- (NSMutableDictionary *)recordWithURL:(NSString *)urlString {
    for (NSMutableDictionary *record in _records) {
        if ([record[@"urlString"] isEqualToString:urlString]) return record;
    }
    return nil;
}

- (void)loadIfNeeded {
    if (_loaded) return;
    _loaded = YES;
    @try {
        id storedRecords = [self storedObjectForKey:LCNPSBRecordsKey];
        if ([storedRecords isKindOfClass:[NSArray class]]) {
            for (id item in storedRecords) {
                if ([item isKindOfClass:[NSDictionary class]]) {
                    [_records addObject:[item mutableCopy]];
                }
            }
        }
        id storedMetadata = [self storedObjectForKey:LCNPSBMetadataKey];
        if ([storedMetadata isKindOfClass:[NSDictionary class]]) {
            _metadata = [storedMetadata mutableCopy];
        }
        id githubCache = [self storedObjectForKey:LCNPSBGitHubCacheKey];
        _githubCache = [githubCache isKindOfClass:[NSDictionary class]]
            ? [githubCache mutableCopy] : [NSMutableDictionary dictionary];
        // 插件在 LC 宿主内：LC 已添加的源直接进列表，不让大哥再导入一遍。
        BOOL changed = NO;
        for (NSString *url in [self hostSourceURLs]) {
            if ([self recordWithURL:url] == nil) {
                [_records addObject:[@{
                    @"id": [NSUUID UUID].UUIDString,
                    @"urlString": url,
                    @"isLocalFile": @NO,
                    @"enabled": @YES,
                    @"addedAt": @([NSDate date].timeIntervalSince1970),
                } mutableCopy]];
                changed = YES;
            }
        }
        if (changed) [self saveRecords];
    } @catch (NSException *exception) {
    }
    [self refreshInstalled];
    dispatch_async(_workQueue, ^{
        for (NSDictionary *record in [self->_records copy]) {
            NSData *data = [self cachedPayloadDataForRecord:record];
            if (data.length > 0) {
                NSDictionary *payload = [self parseSourceData:data
                                                 fallbackName:[self sourceNameForRecord:record]
                                                        error:NULL];
                if (payload != nil) {
                    @synchronized (self) { self->_payloads[record[@"id"]] = payload; }
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_cacheLoaded = YES;
            [self rebuildCatalog];
            [self autoRefreshIfNeeded];
        });
    });
}

- (NSURL *)payloadCacheURLForRecord:(NSDictionary *)record {
    NSURL *directory = LCNPSBSubdirectory(@"SourceCache");
    return [directory URLByAppendingPathComponent:
        [NSString stringWithFormat:@"%@.json", record[@"id"] ?: @"unknown"]];
}

- (NSData *)cachedPayloadDataForRecord:(NSDictionary *)record {
    return [NSData dataWithContentsOfURL:[self payloadCacheURLForRecord:record]];
}

#pragma mark 源解析

- (NSString *)cleanStoreSourceName:(NSString *)name {
    NSString *result = name ?: @"未命名源";
    NSArray<NSString *> *suffixes = @[
        @"官方源-解锁更多好玩的app", @"官方源", @"自签源", @"-解锁更多好玩的app",
    ];
    for (NSString *suffix in suffixes) {
        if ([result hasSuffix:suffix] && result.length > suffix.length) {
            result = [result substringToIndex:result.length - suffix.length];
            break;
        }
    }
    if ([result isEqualToString:@"聚合"]) return result;
    return LCNPSBTrim(result).length > 0 ? LCNPSBTrim(result) : name;
}

- (NSString *)cleanStoreAppName:(NSString *)name
                        version:(NSString **)version
                           date:(NSString **)date {
    NSString *result = name ?: @"";
    // 91/聚合类商店名尾巴：丨版本号、|日期、🆕 等只清尾巴，地区后缀保留。
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:@"[丨|]\\s*(?:🆕\\s*)?v?(\\d+\\.\\d+(?:\\.\\d+){0,3})\\s*$"
                             options:0 error:NULL];
    NSTextCheckingResult *match = [regex firstMatchInString:result options:0
                                                       range:NSMakeRange(0, result.length)];
    if (match != nil) {
        if (version != NULL && match.numberOfRanges > 1) {
            *version = [result substringWithRange:[match rangeAtIndex:1]];
        }
        result = [result substringToIndex:match.range.location];
    }
    result = [result stringByReplacingOccurrencesOfString:@"🆕" withString:@""];
    return LCNPSBTrim(result).length > 0 ? LCNPSBTrim(result) : name;
}

- (NSDictionary *)parseVersion:(NSDictionary *)raw {
    NSString *version = LCNPSBString(raw[@"version"]);
    NSString *downloadURL = LCNPSBString(raw[@"downloadURL"]) ?:
                            LCNPSBString(raw[@"downloadUrl"]);
    if (version.length == 0 || downloadURL == nil) return nil;
    NSMutableDictionary *result = [@{
        @"version": version,
        @"downloadURL": downloadURL,
    } mutableCopy];
    NSString *build = LCNPSBString(raw[@"buildVersion"]);
    NSString *date = LCNPSBString(raw[@"date"]);
    NSNumber *size = LCNPSBNumber(raw[@"size"]);
    NSString *notes = LCNPSBString(raw[@"localizedDescription"]) ?:
                      LCNPSBString(raw[@"versionDescription"]);
    NSString *minOS = LCNPSBString(raw[@"minOSVersion"]);
    if (build.length > 0) result[@"buildVersion"] = build;
    if (date.length > 0) result[@"date"] = date;
    if (size != nil) result[@"size"] = size;
    if (notes.length > 0) result[@"localizedDescription"] = notes;
    if (minOS.length > 0) result[@"minOSVersion"] = minOS;
    result[@"locked"] = @(LCNPSBBool(raw[@"locked"], NO));
    return result;
}

- (NSDictionary *)parseApp:(NSDictionary *)raw {
    if (![raw isKindOfClass:[NSDictionary class]]) return nil;
    NSString *rawBundleID = LCNPSBString(raw[@"bundleIdentifier"]) ?:
                            LCNPSBString(raw[@"bundleID"]) ?:
                            LCNPSBString(raw[@"bundleId"]);
    NSString *appName = LCNPSBString(raw[@"name"]);
    NSString *iconURL = LCNPSBString(raw[@"iconURL"]) ?: LCNPSBString(raw[@"iconUrl"]);
    NSString *lockValue = LCNPSBString(raw[@"lock"]);
    BOOL locked = [lockValue isEqualToString:@"1"] ||
                  [lockValue.lowercaseString isEqualToString:@"true"];
    BOOL isStoreApp = NO;
    NSString *bundleID = rawBundleID;
    if (bundleID.length > 0) {
        isStoreApp = lockValue != nil;
    } else if (appName.length > 0) {
        NSString *seed = [NSString stringWithFormat:@"%@|%@|%@|%@",
            appName, iconURL ?: @"", LCNPSBString(raw[@"version"]) ?: @"",
            LCNPSBNumber(raw[@"size"]) ?: @0];
        bundleID = LCNPSBHashID(@"sb.store.", seed);
        isStoreApp = YES;
    } else {
        return nil;
    }
    NSMutableArray *versions = [NSMutableArray array];
    id rawVersions = raw[@"versions"];
    if ([rawVersions isKindOfClass:[NSArray class]]) {
        for (id item in rawVersions) {
            if ([item isKindOfClass:[NSDictionary class]]) {
                NSDictionary *version = [self parseVersion:item];
                if (version != nil) [versions addObject:version];
            }
        }
    } else if ([rawVersions isKindOfClass:[NSDictionary class]]) {
        NSDictionary *version = [self parseVersion:rawVersions];
        if (version != nil) [versions addObject:version];
    }
    if (versions.count == 0) {
        NSString *legacyVersion = LCNPSBString(raw[@"version"]);
        NSString *legacyURL = LCNPSBString(raw[@"downloadURL"]) ?:
                              LCNPSBString(raw[@"downloadUrl"]);
        if (legacyVersion.length > 0 && legacyURL.length > 0) {
            NSMutableDictionary *version = [@{
                @"version": legacyVersion, @"downloadURL": legacyURL, @"locked": @NO,
            } mutableCopy];
            NSString *build = LCNPSBString(raw[@"buildVersion"]);
            NSString *date = LCNPSBString(raw[@"versionDate"]) ?: LCNPSBString(raw[@"date"]);
            NSNumber *size = LCNPSBNumber(raw[@"size"]);
            NSString *notes = LCNPSBString(raw[@"versionDescription"]);
            NSString *minOS = LCNPSBString(raw[@"minOSVersion"]);
            if (build.length > 0) version[@"buildVersion"] = build;
            if (date.length > 0) version[@"date"] = date;
            if (size != nil) version[@"size"] = size;
            if (notes.length > 0) version[@"localizedDescription"] = notes;
            if (minOS.length > 0) version[@"minOSVersion"] = minOS;
            [versions addObject:version];
        } else if (legacyVersion.length > 0 && (locked || lockValue != nil)) {
            NSMutableDictionary *version = [@{
                @"version": legacyVersion, @"downloadURL": @"", @"locked": @YES,
            } mutableCopy];
            NSNumber *size = LCNPSBNumber(raw[@"size"]);
            if (size != nil) version[@"size"] = size;
            [versions addObject:version];
            locked = YES;
        }
    }
    NSDictionary *latest = versions.firstObject;
    if (latest != nil && [self isValidDownloadURL:latest[@"downloadURL"]]) {
        locked = NO;
    }
    NSString *displayName = appName ?: bundleID;
    if (isStoreApp && appName.length > 0) {
        NSString *recoveredVersion = nil;
        displayName = [self cleanStoreAppName:appName version:&recoveredVersion date:NULL];
        if (versions.count == 0 && locked && recoveredVersion.length > 0) {
            [versions addObject:@{@"version": recoveredVersion,
                                   @"downloadURL": @"", @"locked": @YES}];
        }
    }
    NSMutableArray<NSString *> *screenshots = [NSMutableArray array];
    id rawScreenshots = raw[@"screenshotURLs"] ?: raw[@"screenshots"];
    if ([rawScreenshots isKindOfClass:[NSArray class]]) {
        for (id item in rawScreenshots) {
            NSString *url = LCNPSBString(item);
            if (url.length == 0 && [item isKindOfClass:[NSDictionary class]]) {
                url = LCNPSBString(item[@"imageURL"]) ?: LCNPSBString(item[@"url"]);
            }
            if (url.length > 0) [screenshots addObject:url];
        }
    } else if (LCNPSBString(rawScreenshots).length > 0) {
        [screenshots addObject:LCNPSBString(rawScreenshots)];
    }
    NSMutableDictionary *result = [@{
        @"name": displayName,
        @"bundleIdentifier": bundleID,
        @"versions": versions,
        @"screenshotURLs": screenshots,
        @"locked": @(locked),
        @"isStoreApp": @(isStoreApp),
    } mutableCopy];
    NSString *developer = LCNPSBString(raw[@"developerName"]);
    NSString *subtitle = LCNPSBString(raw[@"subtitle"]);
    NSString *description = LCNPSBString(raw[@"localizedDescription"]) ?:
                            LCNPSBString(raw[@"versionDescription"]);
    NSString *tint = LCNPSBString(raw[@"tintColor"]);
    NSString *category = LCNPSBString(raw[@"category"]);
    if (category.length == 0 && [raw[@"categories"] isKindOfClass:[NSArray class]]) {
        category = LCNPSBString([raw[@"categories"] firstObject]);
    }
    if (developer.length > 0) result[@"developerName"] = developer;
    if (subtitle.length > 0) result[@"subtitle"] = subtitle;
    if (description.length > 0) result[@"localizedDescription"] = description;
    if (iconURL.length > 0) result[@"iconURL"] = iconURL;
    if (tint.length > 0) result[@"tintColor"] = tint;
    if (category.length > 0) result[@"category"] = category;
    if (LCNPSBBool(raw[@"beta"], NO)) result[@"beta"] = @YES;
    return result;
}

- (BOOL)isValidDownloadURL:(NSString *)raw {
    NSURL *url = [NSURL URLWithString:LCNPSBTrim(raw ?: @"")];
    NSString *scheme = url.scheme.lowercaseString;
    return url.host.length > 0 &&
        ([scheme isEqualToString:@"https"] || [scheme isEqualToString:@"http"]);
}

- (NSDictionary *)parseSourceDictionary:(NSDictionary *)raw fallbackName:(NSString *)fallbackName {
    NSMutableArray *apps = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *seen = [NSMutableDictionary dictionary];
    NSInteger skipped = 0;
    id rawApps = raw[@"apps"];
    if ([rawApps isKindOfClass:[NSArray class]]) {
        for (id item in rawApps) {
            NSDictionary *app = [self parseApp:item];
            if (app == nil) { skipped++; continue; }
            NSMutableDictionary *mutableApp = [app mutableCopy];
            NSString *bundleID = mutableApp[@"bundleIdentifier"];
            NSInteger count = [seen[bundleID] integerValue];
            seen[bundleID] = @(count + 1);
            if (count > 0) {
                mutableApp[@"bundleIdentifier"] =
                    [NSString stringWithFormat:@"%@.%ld", bundleID, (long)(count + 1)];
            }
            [apps addObject:mutableApp];
        }
    }
    NSString *identifier = LCNPSBString(raw[@"identifier"]);
    NSString *name = LCNPSBString(raw[@"name"]) ?: identifier ?: fallbackName ?: @"未命名源";
    NSString *unlockURL = LCNPSBString(raw[@"unlockURL"]);
    NSString *payURL = LCNPSBString(raw[@"payURL"]);
    BOOL isStore = unlockURL.length > 0 || payURL.length > 0;
    if (!isStore) {
        for (NSDictionary *app in apps) {
            if (LCNPSBBool(app[@"isStoreApp"], NO)) { isStore = YES; break; }
        }
    }
    if (isStore) name = [self cleanStoreSourceName:name];
    NSMutableDictionary *result = [@{
        @"name": name,
        @"apps": apps,
        @"skippedApps": @(skipped),
        @"isStore": @(isStore),
    } mutableCopy];
    NSString *subtitle = LCNPSBString(raw[@"subtitle"]);
    NSString *description = LCNPSBString(raw[@"description"]);
    NSString *iconURL = LCNPSBString(raw[@"iconURL"]) ?:
                        LCNPSBString(raw[@"iconUrl"]) ?:
                        LCNPSBString(raw[@"sourceicon"]);
    NSString *tint = LCNPSBString(raw[@"tintColor"]);
    NSString *message = LCNPSBString(raw[@"message"]);
    if (identifier.length > 0) result[@"identifier"] = identifier;
    if (subtitle.length > 0) result[@"subtitle"] = subtitle;
    if (description.length > 0) result[@"description"] = description;
    if (iconURL.length > 0) result[@"iconURL"] = iconURL;
    if (tint.length > 0) result[@"tintColor"] = tint;
    if (message.length > 0) result[@"message"] = message;
    if (unlockURL.length > 0) result[@"unlockURL"] = unlockURL;
    if (payURL.length > 0) result[@"payURL"] = payURL;
    return result;
}

- (NSDictionary *)parseSourceData:(NSData *)data
                     fallbackName:(NSString *)fallbackName
                            error:(NSString **)errorMessage {
    @try {
        NSData *bytes = data;
        if (bytes.length >= 3) {
            const unsigned char *head = bytes.bytes;
            if (head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF) {
                bytes = [bytes subdataWithRange:NSMakeRange(3, bytes.length - 3)];
            }
        }
        if (bytes.length == 0) {
            if (errorMessage != NULL) *errorMessage = @"源返回了空内容";
            return nil;
        }
        NSString *head = [[NSString alloc]
            initWithData:[bytes subdataWithRange:NSMakeRange(0, MIN(bytes.length, 4096))]
                encoding:NSUTF8StringEncoding] ?: @"";
        NSString *trimmedHead = LCNPSBTrim(head);
        if ([trimmedHead hasPrefix:@"<"]) {
            if (errorMessage != NULL) {
                *errorMessage = @"该地址返回的是网页，不是源数据。请填写 AltSource 的 JSON 地址（通常以 .json 结尾）";
            }
            return nil;
        }
        id json = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL];
        if ([json isKindOfClass:[NSArray class]]) {
            NSDictionary *payload = [self parseSourceDictionary:
                @{@"name": fallbackName ?: @"未命名源", @"apps": json}
                fallbackName:fallbackName];
            if ([payload[@"apps"] count] == 0) {
                if (errorMessage != NULL) *errorMessage = @"源里没有可识别的软件条目";
                return nil;
            }
            return payload;
        }
        if ([json isKindOfClass:[NSDictionary class]]) {
            NSDictionary *payload = [self parseSourceDictionary:json fallbackName:fallbackName];
            if ([payload[@"apps"] count] > 0) return payload;
            id wrapped = json[@"source"];
            if ([wrapped isKindOfClass:[NSDictionary class]]) {
                payload = [self parseSourceDictionary:wrapped fallbackName:fallbackName];
                if ([payload[@"apps"] count] > 0) return payload;
            }
            if (errorMessage != NULL) *errorMessage = @"源里没有可识别的软件条目";
            return nil;
        }
        NSString *full = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] ?: @"";
        if ([full containsString:@"Package:"] && [full containsString:@"Filename:"]) {
            if (errorMessage != NULL) {
                *errorMessage = @"这是 Cydia/Sileo 源格式，只支持 AltStore/SideStore 的 JSON 源";
            }
        } else if (errorMessage != NULL) {
            *errorMessage = @"该地址不是 AltSource 源格式";
        }
        return nil;
    } @catch (NSException *exception) {
        if (errorMessage != NULL) *errorMessage = @"源数据解析失败";
        return nil;
    }
}

#pragma mark 垃圾过滤与目录

- (NSString *)junkReasonForApp:(NSDictionary *)app {
    NSString *name = LCNPSBTrim(app[@"name"] ?: @"");
    if (name.length == 0) return @"占位条目";
    NSString *lower = name.lowercaseString;
    NSSet *placeholders = [NSSet setWithArray:
        @[@"test", @"demo", @"示例", @"样本", @"未命名", @"unknown", @"null", @"暂无"]];
    if ([placeholders containsObject:lower] ||
        [lower containsString:@"测试"] || [lower containsString:@"占位"] ||
        [lower containsString:@"placeholder"]) return @"占位条目";
    NSString *haystack = [[NSString stringWithFormat:@"%@ %@",
        name, app[@"subtitle"] ?: @""] lowercaseString];
    BOOL realIdentity = !LCNPSBBool(app[@"isStoreApp"], NO) &&
        ![app[@"bundleIdentifier"] hasPrefix:@"sb.store."] &&
        [[app[@"versions"] firstObject][@"size"] longLongValue] > 0;
    if (!realIdentity) {
        for (NSString *token in @[@"p12", @"个人证书", @"企业证书", @"证书购买",
                                  @"购买证书", @"出售证书", @"证书出售", @"卖证书",
                                  @"证书批发", @"批发证书", @"证书零售", @"共享证书",
                                  @"独享证书", @"证书定制", @"定制证书", @"证书卡密",
                                  @"卡密证书", @"二次认证", @"爱锋助手"]) {
            if ([haystack containsString:token]) return @"证书贩卖";
        }
        if ([haystack containsString:@"已破解"]) {
            for (NSString *token in @[@"认证", @"证书", @"爱锋", @"签名", @"助手", @"p12"]) {
                if ([haystack containsString:token]) return @"证书贩卖";
            }
        }
    }
    BOOL blockerContext = NO;
    for (NSString *token in @[@"拦截", @"屏蔽", @"去广告", @"无广告", @"过滤", @"净化"]) {
        if ([haystack containsString:token]) blockerContext = YES;
    }
    for (NSString *token in @[@"推广", @"加群", @"进群", @"联系客服", @"客服微信",
                              @"微信客服", @"加微信", @"qq群", @"扫码进群", @"兼职",
                              @"刷单", @"日赚", @"月入", @"免费领取", @"领取红包",
                              @"博彩", @"赌博", @"代理加盟", @"招代理", @"加vx",
                              @"点下载", @"点击下载"]) {
        if ([haystack containsString:token]) return @"推广广告";
    }
    if (!blockerContext && [haystack containsString:@"广告"]) return @"推广广告";
    if ([haystack containsString:@"公告"] &&
        ([haystack containsString:@"【"] || [haystack containsString:@"["] ||
         [haystack containsString:@"下载"] || [haystack containsString:@"客服"])) {
        return @"推广广告";
    }
    NSDictionary *latest = [app[@"versions"] firstObject];
    if (latest == nil || LCNPSBTrim(latest[@"version"] ?: @"").length == 0) {
        return @"无版本";
    }
    if (LCNPSBBool(app[@"isStoreApp"], NO) &&
        ([latest[@"version"] isEqualToString:@"114514"] ||
         [latest[@"version"] isEqualToString:@"114.514"])) return @"占位条目";
    BOOL awaitingUnlock = LCNPSBBool(app[@"locked"], NO) ||
                          LCNPSBBool(latest[@"locked"], NO);
    if (!awaitingUnlock) {
        BOOL hasValid = NO;
        for (NSDictionary *version in app[@"versions"] ?: @[]) {
            if (!LCNPSBBool(version[@"locked"], NO) &&
                [self isValidDownloadURL:version[@"downloadURL"]]) {
                hasValid = YES;
                break;
            }
        }
        if (!hasValid) return @"无下载链接";
    }
    if (latest[@"size"] != nil && [latest[@"size"] longLongValue] == 0) {
        return @"大小为 0";
    }
    return nil;
}

- (NSDictionary *)entryForApp:(NSDictionary *)app
                       record:(NSDictionary *)record
                   sourceRank:(NSInteger)sourceRank
                    flatIndex:(NSInteger)flatIndex {
    NSString *sourceName = [self sourceNameForRecord:record];
    NSDictionary *payload = _payloads[record[@"id"]];
    NSMutableDictionary *entry = [@{
        @"app": app,
        @"sourceID": record[@"id"] ?: @"",
        @"sourceName": sourceName,
        @"sourceRank": @(sourceRank),
        @"flatIndex": @(flatIndex),
        @"searchText": [[NSString stringWithFormat:@"%@ %@ %@ %@",
            app[@"name"] ?: @"", app[@"bundleIdentifier"] ?: @"",
            app[@"developerName"] ?: @"", app[@"subtitle"] ?: @""] lowercaseString],
        @"nameKey": LCNPSBNormalizedName(app[@"name"]),
        @"alternates": @[],
    } mutableCopy];
    NSString *tint = LCNPSBString(payload[@"tintColor"]);
    if (tint.length > 0) entry[@"sourceTint"] = tint;
    NSString *junk = [self junkReasonForApp:app];
    if (junk.length > 0) entry[@"junkReason"] = junk;
    NSDictionary *latest = [app[@"versions"] firstObject];
    NSDate *date = LCNPSBParseDate(latest[@"date"]);
    if (date != nil) entry[@"latestDate"] = @([date timeIntervalSince1970]);
    NSString *bundleID = app[@"bundleIdentifier"] ?: @"";
    NSString *groupKey = nil;
    if (LCNPSBBool(app[@"isStoreApp"], NO) || [bundleID hasPrefix:@"sb.store."]) {
        NSString *version = latest[@"version"] ?: @"";
        NSMutableString *major = [NSMutableString string];
        for (NSUInteger i = 0; i < version.length; i++) {
            unichar c = [version characterAtIndex:i];
            if (c < '0' || c > '9') break;
            [major appendFormat:@"%C", c];
        }
        groupKey = [NSString stringWithFormat:@"name:%@|%@",
            entry[@"nameKey"], major];
    } else {
        groupKey = [@"bid:" stringByAppendingString:bundleID];
    }
    entry[@"groupKey"] = groupKey;
    entry[@"id"] = [NSString stringWithFormat:@"%@|%@", bundleID, record[@"id"] ?: @""];
    return entry;
}

- (void)rebuildCatalog {
    dispatch_async(_workQueue, ^{
        NSMutableArray<NSDictionary *> *flat = [NSMutableArray array];
        NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *bySource =
            [NSMutableDictionary dictionary];
        NSInteger flatIndex = 0;
        NSArray<NSDictionary *> *records = nil;
        NSDictionary *payloads = nil;
        @synchronized (self) {
            records = [self->_records copy];
            payloads = [self->_payloads copy];
        }
        for (NSUInteger rank = 0; rank < records.count; rank++) {
            NSDictionary *record = records[rank];
            if (!LCNPSBBool(record[@"enabled"], YES)) continue;
            NSDictionary *payload = payloads[record[@"id"]];
            NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
            // 重复刷屏：同一源同名同版本出现多次，后面的标已过滤。
            NSMutableDictionary<NSString *, NSNumber *> *duplicateCounts =
                [NSMutableDictionary dictionary];
            for (NSDictionary *app in payload[@"apps"] ?: @[]) {
                NSMutableDictionary *entry = [[self entryForApp:app record:record
                                                     sourceRank:(NSInteger)rank
                                                      flatIndex:flatIndex++] mutableCopy];
                NSString *duplicateKey = [NSString stringWithFormat:@"%@|%@",
                    entry[@"nameKey"],
                    [app[@"versions"] firstObject][@"version"] ?: @""];
                NSInteger duplicateCount = [duplicateCounts[duplicateKey] integerValue];
                duplicateCounts[duplicateKey] = @(duplicateCount + 1);
                if (duplicateCount >= 3 && entry[@"junkReason"] == nil) {
                    entry[@"junkReason"] = @"重复刷屏";
                }
                [entries addObject:entry];
                [flat addObject:entry];
            }
            bySource[record[@"id"]] = entries;
        }
        BOOL showFiltered = [self showFilteredEntries];
        NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *groups =
            [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *groupOrder = [NSMutableArray array];
        for (NSDictionary *entry in flat) {
            if (entry[@"junkReason"] != nil && !showFiltered) continue;
            NSString *key = entry[@"groupKey"];
            if (groups[key] == nil) {
                groups[key] = [NSMutableArray array];
                [groupOrder addObject:key];
            }
            [groups[key] addObject:entry];
        }
        NSMutableArray<NSDictionary *> *catalog = [NSMutableArray array];
        for (NSString *key in groupOrder) {
            NSArray<NSDictionary *> *members = groups[key];
            NSMutableDictionary *primary = [members.firstObject mutableCopy];
            if (members.count > 1) {
                primary[@"alternates"] =
                    [members subarrayWithRange:NSMakeRange(1, members.count - 1)];
            }
            [catalog addObject:primary];
        }
        NSArray<NSDictionary *> *newest = [catalog sortedArrayUsingComparator:
            ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                NSTimeInterval da = [a[@"latestDate"] doubleValue];
                NSTimeInterval db = [b[@"latestDate"] doubleValue];
                if (da != db) return da > db ? NSOrderedAscending : NSOrderedDescending;
                NSComparisonResult byName = [a[@"nameKey"] compare:b[@"nameKey"]];
                if (byName != NSOrderedSame) return byName;
                return [a[@"id"] compare:b[@"id"]];
            }];
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_catalog = catalog;
            self->_catalogNewest = newest;
            self->_sourceEntries = bySource;
            [self publishSourceAppInfos];
            LCNPSBPostChanged();
        });
    });
}

- (void)publishSourceAppInfos {
    NSMutableDictionary *infos = [NSMutableDictionary dictionary];
    for (NSDictionary *entry in _catalog) {
        NSDictionary *best = [self bestEntryForEntry:entry];
        NSDictionary *app = best[@"app"];
        NSDictionary *latest = [app[@"versions"] firstObject];
        NSString *bundleID = app[@"bundleIdentifier"];
        if (bundleID.length == 0 || [bundleID hasPrefix:@"sb.store."] ||
            latest == nil) continue;
        NSMutableDictionary *info = [@{
            @"name": app[@"name"] ?: @"",
            @"version": latest[@"version"] ?: @"",
            @"downloadURL": latest[@"downloadURL"] ?: @"",
            @"sourceName": best[@"sourceName"] ?: @"",
        } mutableCopy];
        if (app[@"iconURL"] != nil) info[@"iconURL"] = app[@"iconURL"];
        if (latest[@"localizedDescription"] != nil) {
            info[@"description"] = latest[@"localizedDescription"];
        }
        if (latest[@"date"] != nil) info[@"date"] = latest[@"date"];
        NSDictionary *existing = infos[bundleID];
        if (existing == nil ||
            LCNPVersionIsNewer(info[@"version"], existing[@"version"])) {
            infos[bundleID] = info;
        }
    }
    if (infos.count > 0) {
        LCNPStoreSourceAppInfos(infos);
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"LCNPSourceVersionsUpdated" object:nil];
    }
}

- (NSArray<NSDictionary *> *)membersForEntry:(NSDictionary *)entry {
    NSMutableArray *members = [NSMutableArray arrayWithObject:entry];
    [members addObjectsFromArray:entry[@"alternates"] ?: @[]];
    return members;
}

- (NSDictionary *)bestEntryForEntry:(NSDictionary *)entry {
    NSDictionary *best = entry;
    for (NSDictionary *member in [self membersForEntry:entry]) {
        NSDictionary *memberLatest = [member[@"app"][@"versions"] firstObject];
        NSDictionary *bestLatest = [best[@"app"][@"versions"] firstObject];
        BOOL memberDownloadable = memberLatest != nil &&
            !LCNPSBBool(memberLatest[@"locked"], NO) &&
            [self isValidDownloadURL:memberLatest[@"downloadURL"]];
        BOOL bestDownloadable = bestLatest != nil &&
            !LCNPSBBool(bestLatest[@"locked"], NO) &&
            [self isValidDownloadURL:bestLatest[@"downloadURL"]];
        if (memberDownloadable != bestDownloadable) {
            if (memberDownloadable) best = member;
            continue;
        }
        BOOL memberReal = !LCNPSBBool(member[@"app"][@"isStoreApp"], NO);
        BOOL bestReal = !LCNPSBBool(best[@"app"][@"isStoreApp"], NO);
        if (memberReal != bestReal) {
            if (memberReal) best = member;
            continue;
        }
        NSComparisonResult byVersion = LCNPCompareVersions(
            memberLatest[@"version"], bestLatest[@"version"]);
        if (byVersion == NSOrderedDescending) { best = member; continue; }
        if (byVersion == NSOrderedSame &&
            [member[@"sourceRank"] integerValue] < [best[@"sourceRank"] integerValue]) {
            best = member;
        }
    }
    return best;
}

- (NSString *)sourceSummaryForEntry:(NSDictionary *)entry {
    NSMutableSet *sources = [NSMutableSet set];
    for (NSDictionary *member in [self membersForEntry:entry]) {
        [sources addObject:member[@"sourceID"] ?: @""];
    }
    NSString *primary = [self bestEntryForEntry:entry][@"sourceName"] ?: @"";
    return sources.count > 1
        ? [NSString stringWithFormat:@"%@ · %lu 个源", primary, (unsigned long)sources.count]
        : primary;
}

- (NSArray<NSDictionary *> *)entriesForRecord:(NSDictionary *)record newest:(BOOL)newest {
    NSArray<NSDictionary *> *entries = _sourceEntries[record[@"id"]] ?: @[];
    BOOL showFiltered = [self showFilteredEntries];
    NSMutableArray *visible = [NSMutableArray array];
    for (NSDictionary *entry in entries) {
        if (entry[@"junkReason"] == nil || showFiltered) [visible addObject:entry];
    }
    if (!newest) return visible;
    return [visible sortedArrayUsingComparator:
        ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSTimeInterval da = [a[@"latestDate"] doubleValue];
            NSTimeInterval db = [b[@"latestDate"] doubleValue];
            if (da != db) return da > db ? NSOrderedAscending : NSOrderedDescending;
            return [a[@"nameKey"] compare:b[@"nameKey"]];
        }];
}

#pragma mark 已安装与状态

- (void)refreshInstalled {
    if (_installedScanning) return;
    _installedScanning = YES;
    NSURL *privateURL = [LCNPEnv privateApplicationsURL];
    NSURL *sharedURL = [LCNPEnv sharedApplicationsURL];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<LCNPAppModel *> *apps =
            [LCNPEnv scanAppsWithPrivateApplicationsURL:privateURL
                               sharedApplicationsURL:sharedURL];
        NSMutableDictionary *byBundle = [NSMutableDictionary dictionary];
        NSMutableDictionary *byName = [NSMutableDictionary dictionary];
        for (LCNPAppModel *app in apps) {
            if (app.isPluginPseudoApp) continue;
            if (app.bundleId.length > 0 && byBundle[app.bundleId] == nil) {
                byBundle[app.bundleId] = app;
            }
            NSString *key = LCNPSBNormalizedName(app.displayName);
            if (key.length > 0 && byName[key] == nil) byName[key] = app;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_installedScanning = NO;
            self->_installedByBundleID = byBundle;
            self->_installedByNameKey = byName;
            [self checkPendingDispatches];
            LCNPSBPostChanged();
        });
    });
}

- (NSString *)realBundleIDForSourceBundleID:(NSString *)bundleID {
    NSDictionary *aliases = [self storedObjectForKey:LCNPSBBIDAliasKey];
    if ([aliases isKindOfClass:[NSDictionary class]] &&
        LCNPSBString(aliases[bundleID]).length > 0) {
        return aliases[bundleID];
    }
    return bundleID ?: @"";
}

- (void)recordBundleIDAlias:(NSString *)sourceBundleID real:(NSString *)realBundleID {
    if (sourceBundleID.length == 0 || realBundleID.length == 0 ||
        [sourceBundleID isEqualToString:realBundleID]) return;
    NSMutableDictionary *aliases =
        [[self storedObjectForKey:LCNPSBBIDAliasKey] mutableCopy] ?:
        [NSMutableDictionary dictionary];
    aliases[sourceBundleID] = realBundleID;
    [self storeObject:aliases forKey:LCNPSBBIDAliasKey];
}

- (LCNPAppModel *)installedAppForEntry:(NSDictionary *)entry {
    for (NSDictionary *member in [self membersForEntry:entry]) {
        NSString *bundleID = [self realBundleIDForSourceBundleID:
            member[@"app"][@"bundleIdentifier"]];
        LCNPAppModel *app = _installedByBundleID[bundleID];
        if (app != nil) return app;
    }
    // UDID 商店占位包名靠名称匹配已安装应用。
    NSDictionary *best = [self bestEntryForEntry:entry];
    if (LCNPSBBool(best[@"app"][@"isStoreApp"], NO)) {
        return _installedByNameKey[best[@"nameKey"]];
    }
    return nil;
}

- (NSDictionary *)installStateForEntry:(NSDictionary *)entry {
    LCNPSBDownloadEngine *engine = [LCNPSBDownloadEngine sharedEngine];
    NSDictionary *best = [self bestEntryForEntry:entry];
    NSDictionary *latest = [best[@"app"][@"versions"] firstObject];
    for (NSDictionary *member in [self membersForEntry:entry]) {
        NSString *bundleID = member[@"app"][@"bundleIdentifier"];
        NSDictionary *memberLatest = [member[@"app"][@"versions"] firstObject];
        NSDictionary *job = [engine activeJobForBundleID:bundleID
                                                  version:memberLatest[@"version"]];
        if (job == nil) {
            NSString *real = [self realBundleIDForSourceBundleID:bundleID];
            job = [engine activeJobForBundleID:real version:memberLatest[@"version"]];
        }
        if (job != nil) {
            NSString *state = job[@"state"];
            if ([state isEqualToString:@"completed"]) {
                NSTimeInterval since = [job[@"dispatchStartedAt"] doubleValue];
                if (since <= 0) since = [NSDate date].timeIntervalSince1970;
                return @{@"kind": @"installing", @"since": @(since), @"job": job};
            }
            if ([state isEqualToString:@"preparing"]) {
                return @{@"kind": @"preparing",
                         @"progress": @([engine progressForJob:job]), @"job": job};
            }
            if ([state isEqualToString:@"queued"]) {
                return @{@"kind": @"queued", @"job": job};
            }
            if ([state isEqualToString:@"paused"]) {
                return @{@"kind": @"paused",
                         @"progress": @([engine progressForJob:job]), @"job": job};
            }
            return @{@"kind": @"downloading",
                     @"progress": @([engine progressForJob:job]),
                     @"speed": @([engine speedForJob:job]), @"job": job};
        }
        NSDictionary *failedInstall = [engine failedJobForBundleID:bundleID
                                                            version:memberLatest[@"version"]
                                                       installPhase:YES];
        if (failedInstall != nil) {
            return @{@"kind": @"installFailed",
                     @"message": failedInstall[@"dispatchMessage"] ?: @"安装失败",
                     @"job": failedInstall};
        }
        NSDictionary *failedDownload = [engine failedJobForBundleID:bundleID
                                                             version:memberLatest[@"version"]
                                                        installPhase:NO];
        if (failedDownload != nil) {
            return @{@"kind": @"downloadFailed",
                     @"message": failedDownload[@"errorMessage"] ?: @"下载失败",
                     @"job": failedDownload};
        }
    }
    BOOL allLocked = YES;
    for (NSDictionary *member in [self membersForEntry:entry]) {
        NSDictionary *memberLatest = [member[@"app"][@"versions"] firstObject];
        BOOL locked = LCNPSBBool(member[@"app"][@"locked"], NO) ||
                      LCNPSBBool(memberLatest[@"locked"], NO);
        if (!locked) allLocked = NO;
    }
    if (allLocked) return @{@"kind": @"locked"};
    LCNPAppModel *installed = [self installedAppForEntry:entry];
    if (installed != nil) {
        if (latest != nil && LCNPVersionIsNewer(latest[@"version"],
                                                installed.versionString)) {
            return @{@"kind": @"updateAvailable",
                     @"installedVersion": installed.versionString ?: @""};
        }
        return @{@"kind": @"installed"};
    }
    return @{@"kind": @"notInstalled"};
}

#pragma mark 更新列表

- (NSSet<NSString *> *)ignoredKeys {
    id stored = [self storedObjectForKey:LCNPSBIgnoredKey];
    return [stored isKindOfClass:[NSArray class]]
        ? [NSSet setWithArray:stored] : [NSSet set];
}
- (NSDictionary *)skippedVersions {
    id stored = [self storedObjectForKey:LCNPSBSkippedKey];
    return [stored isKindOfClass:[NSDictionary class]] ? stored : @{};
}
- (BOOL)isIgnoredEntry:(NSDictionary *)entry {
    return [[self ignoredKeys] containsObject:entry[@"groupKey"]];
}
- (NSString *)skippedVersionForEntry:(NSDictionary *)entry {
    return LCNPSBString([self skippedVersions][entry[@"groupKey"]]);
}
- (void)ignoreEntry:(NSDictionary *)entry {
    NSMutableSet *keys = [[self ignoredKeys] mutableCopy];
    [keys addObject:entry[@"groupKey"]];
    [self storeObject:[keys allObjects] forKey:LCNPSBIgnoredKey];
    LCNPSBPostChanged();
}
- (void)skipVersionForEntry:(NSDictionary *)entry {
    NSDictionary *best = [self bestEntryForEntry:entry];
    NSString *version = [best[@"app"][@"versions"] firstObject][@"version"];
    if (version.length == 0) return;
    NSMutableDictionary *skipped = [[self skippedVersions] mutableCopy];
    skipped[entry[@"groupKey"]] = version;
    [self storeObject:skipped forKey:LCNPSBSkippedKey];
    LCNPSBPostChanged();
}
- (void)unignoreEntry:(NSDictionary *)entry {
    NSMutableSet *keys = [[self ignoredKeys] mutableCopy];
    [keys removeObject:entry[@"groupKey"]];
    [self storeObject:[keys allObjects] forKey:LCNPSBIgnoredKey];
    NSMutableDictionary *skipped = [[self skippedVersions] mutableCopy];
    [skipped removeObjectForKey:entry[@"groupKey"]];
    [self storeObject:skipped forKey:LCNPSBSkippedKey];
    LCNPSBPostChanged();
}

- (BOOL)entryIsUpdate:(NSDictionary *)entry {
    LCNPAppModel *installed = [self installedAppForEntry:entry];
    if (installed == nil) return NO;
    NSDictionary *best = [self bestEntryForEntry:entry];
    NSDictionary *latest = [best[@"app"][@"versions"] firstObject];
    if (latest == nil || LCNPSBBool(latest[@"locked"], NO) ||
        ![self isValidDownloadURL:latest[@"downloadURL"]]) return NO;
    return LCNPVersionIsNewer(latest[@"version"], installed.versionString);
}

- (NSArray<NSDictionary *> *)visibleUpdates {
    NSMutableDictionary<NSString *, NSDictionary *> *byKey = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    void (^offer)(NSDictionary *) = ^(NSDictionary *entry) {
        if ([self isIgnoredEntry:entry]) return;
        NSDictionary *best = [self bestEntryForEntry:entry];
        NSString *version = [best[@"app"][@"versions"] firstObject][@"version"];
        if ([[self skippedVersionForEntry:entry] isEqualToString:version]) return;
        if (![self entryIsUpdate:entry]) return;
        LCNPAppModel *installed = [self installedAppForEntry:entry];
        NSString *key = installed.bundleId.length > 0
            ? installed.bundleId : entry[@"groupKey"];
        NSDictionary *existing = byKey[key];
        if (existing == nil) {
            byKey[key] = entry;
            [order addObject:key];
            return;
        }
        NSString *existingVersion =
            [[self bestEntryForEntry:existing][@"app"][@"versions"] firstObject][@"version"];
        if (LCNPVersionIsNewer(version, existingVersion)) byKey[key] = entry;
    };
    for (NSDictionary *entry in _catalog) offer(entry);
    if ([self githubUpdatesEnabled]) {
        for (NSDictionary *entry in _githubUpdates) offer(entry);
    }
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *key in order) [result addObject:byKey[key]];
    return result;
}

- (NSArray<NSDictionary *> *)upToDateEntries {
    NSMutableArray *result = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSDictionary *entry in _catalog) {
        LCNPAppModel *installed = [self installedAppForEntry:entry];
        if (installed == nil || [self entryIsUpdate:entry]) continue;
        NSString *key = installed.bundleId.length > 0
            ? installed.bundleId : entry[@"groupKey"];
        if ([seen containsObject:key]) continue;
        [seen addObject:key];
        [result addObject:entry];
    }
    return result;
}

- (NSArray<NSDictionary *> *)ignoredEntries {
    NSMutableArray *result = [NSMutableArray array];
    NSMutableArray *all = [_catalog mutableCopy];
    [all addObjectsFromArray:_githubUpdates];
    for (NSDictionary *entry in all) {
        if (![self entryIsUpdate:entry]) continue;
        NSDictionary *best = [self bestEntryForEntry:entry];
        NSString *version = [best[@"app"][@"versions"] firstObject][@"version"];
        if ([self isIgnoredEntry:entry] ||
            [[self skippedVersionForEntry:entry] isEqualToString:version]) {
            [result addObject:entry];
        }
    }
    return result;
}

- (NSInteger)badgeUpdateCount {
    return (NSInteger)[self visibleUpdates].count;
}

- (BOOL)showFilteredEntries {
    return LCNPSBBool([self storedObjectForKey:LCNPSBShowFilteredKey], NO);
}
- (void)setShowFilteredEntries:(BOOL)show {
    [self storeObject:@(show) forKey:LCNPSBShowFilteredKey];
    [self rebuildCatalog];
}

#pragma mark 源增删改与刷新

- (NSString *)sourceNameForRecord:(NSDictionary *)record {
    NSString *custom = LCNPSBString(record[@"customName"]);
    if (custom.length > 0) return custom;
    NSDictionary *payload = _payloads[record[@"id"]];
    NSString *name = LCNPSBString(payload[@"name"]);
    if (name.length > 0) return name;
    NSDictionary *meta = _metadata[record[@"id"]];
    name = LCNPSBString(meta[@"name"]);
    if (name.length > 0) return name;
    if (LCNPSBBool(record[@"isLocalFile"], NO)) {
        return [record[@"urlString"] stringByReplacingOccurrencesOfString:@"local://"
                                                                withString:@""];
    }
    NSURL *url = [NSURL URLWithString:record[@"urlString"] ?: @""];
    return url.host ?: @"未命名源";
}

- (NSNumber *)appCountForRecord:(NSDictionary *)record {
    NSDictionary *payload = _payloads[record[@"id"]];
    if (payload != nil) return @([payload[@"apps"] count]);
    NSDictionary *meta = _metadata[record[@"id"]];
    return LCNPSBNumber(meta[@"appCount"]);
}

- (NSInteger)filteredCountForRecord:(NSDictionary *)record {
    NSInteger count = 0;
    for (NSDictionary *entry in _sourceEntries[record[@"id"]] ?: @[]) {
        if (entry[@"junkReason"] != nil) count++;
    }
    if (count == 0) {
        NSDictionary *meta = _metadata[record[@"id"]];
        count = [meta[@"filteredCount"] integerValue];
    }
    return count;
}

- (NSInteger)lockedCountForRecord:(NSDictionary *)record {
    NSInteger count = 0;
    for (NSDictionary *entry in _sourceEntries[record[@"id"]] ?: @[]) {
        if (entry[@"junkReason"] != nil) continue;
        NSDictionary *app = entry[@"app"];
        NSDictionary *latest = [app[@"versions"] firstObject];
        if (LCNPSBBool(app[@"locked"], NO) || LCNPSBBool(latest[@"locked"], NO)) count++;
    }
    return count;
}

- (NSInteger)downloadableCountForRecord:(NSDictionary *)record {
    NSInteger count = 0;
    for (NSDictionary *entry in _sourceEntries[record[@"id"]] ?: @[]) {
        if (entry[@"junkReason"] != nil) continue;
        NSDictionary *app = entry[@"app"];
        NSDictionary *latest = [app[@"versions"] firstObject];
        if (LCNPSBBool(app[@"isStoreApp"], NO) && latest != nil &&
            !LCNPSBBool(latest[@"locked"], NO) &&
            [self isValidDownloadURL:latest[@"downloadURL"]]) count++;
    }
    return count;
}

- (BOOL)isStoreRecord:(NSDictionary *)record {
    if (LCNPSBBool(record[@"isStore"], NO)) return YES;
    return LCNPSBBool(_payloads[record[@"id"]][@"isStore"], NO);
}

- (NSArray<NSString *> *)extractSourceLinks:(NSString *)text {
    NSMutableArray<NSString *> *links = [NSMutableArray array];
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:@"(?i)https?://[^\\s<>\"'，。；]+"
                             options:0 error:NULL];
    NSArray<NSTextCheckingResult *> *matches =
        [regex matchesInString:text ?: @"" options:0
                         range:NSMakeRange(0, [text length])];
    for (NSTextCheckingResult *match in matches) {
        NSString *link = [text substringWithRange:match.range];
        while (link.length > 0 &&
               [@")]}>,.;" containsString:[link substringFromIndex:link.length - 1]]) {
            link = [link substringToIndex:link.length - 1];
        }
        NSURL *url = [NSURL URLWithString:link];
        if (url.host.length > 0 && ![links containsObject:link]) [links addObject:link];
    }
    return links;
}

- (NSArray<NSDictionary *> *)addSourcesFromText:(NSString *)text {
    NSArray<NSString *> *links = [self extractSourceLinks:text];
    NSMutableArray *results = [NSMutableArray array];
    for (NSString *link in links) {
        if ([self recordWithURL:link] != nil) {
            [results addObject:@{@"link": link, @"outcome": @"existing",
                                 @"label": @"已存在，跳过"}];
            continue;
        }
        NSMutableDictionary *record = [@{
            @"id": [NSUUID UUID].UUIDString,
            @"urlString": link,
            @"isLocalFile": @NO,
            @"enabled": @YES,
            @"addedAt": @([NSDate date].timeIntervalSince1970),
        } mutableCopy];
        [_records addObject:record];
        [results addObject:@{@"link": link, @"outcome": @"added",
                             @"label": @"已添加"}];
        [self refreshRecord:record force:YES completion:nil];
    }
    if (results.count > 0) {
        [self saveRecords];
        LCNPSBPostChanged();
    }
    return results;
}

- (NSDictionary *)importHostSources {
    NSArray<NSString *> *hostURLs = [self hostSourceURLs];
    NSInteger added = 0;
    NSInteger skipped = 0;
    for (NSString *url in hostURLs) {
        if ([self recordWithURL:url] != nil) { skipped++; continue; }
        NSMutableDictionary *record = [@{
            @"id": [NSUUID UUID].UUIDString,
            @"urlString": url,
            @"isLocalFile": @NO,
            @"enabled": @YES,
            @"addedAt": @([NSDate date].timeIntervalSince1970),
        } mutableCopy];
        [_records addObject:record];
        added++;
        [self refreshRecord:record force:YES completion:nil];
    }
    if (added > 0) [self saveRecords];
    LCNPSBPostChanged();
    return @{@"hostCount": @(hostURLs.count), @"added": @(added),
             @"skippedExisting": @(skipped)};
}

- (void)addLocalSourceData:(NSData *)data suggestedName:(NSString *)name {
    NSString *error = nil;
    NSDictionary *payload = [self parseSourceData:data
                                     fallbackName:[name stringByDeletingPathExtension]
                                            error:&error];
    if (payload == nil) {
        _globalError = error ?: @"本地源文件解析失败";
        LCNPSBPostChanged();
        return;
    }
    NSString *recordID = [NSUUID UUID].UUIDString;
    NSMutableDictionary *record = [@{
        @"id": recordID,
        @"urlString": [@"local://" stringByAppendingString:name ?: @"source.json"],
        @"isLocalFile": @YES,
        @"enabled": @YES,
        @"addedAt": @([NSDate date].timeIntervalSince1970),
        @"lastFetchedAt": @([NSDate date].timeIntervalSince1970),
        @"isStore": payload[@"isStore"] ?: @NO,
    } mutableCopy];
    [_records addObject:record];
    [data writeToURL:[self payloadCacheURLForRecord:record] atomically:YES];
    _payloads[recordID] = payload;
    [self saveMetadataForRecord:record payload:payload];
    [self saveRecords];
    [self rebuildCatalog];
}

- (void)deleteRecord:(NSDictionary *)record {
    NSMutableDictionary *target = [self recordWithID:record[@"id"]];
    if (target == nil) return;
    [_records removeObject:target];
    [_payloads removeObjectForKey:target[@"id"]];
    [_metadata removeObjectForKey:target[@"id"]];
    [self storeObject:_metadata forKey:LCNPSBMetadataKey];
    [[NSFileManager defaultManager] removeItemAtURL:
        [self payloadCacheURLForRecord:target] error:NULL];
    [self saveRecords];
    [self rebuildCatalog];
}

- (void)setRecord:(NSDictionary *)record enabled:(BOOL)enabled {
    NSMutableDictionary *target = [self recordWithID:record[@"id"]];
    if (target == nil) return;
    target[@"enabled"] = @(enabled);
    [self saveRecords];
    [self rebuildCatalog];
    if (enabled && _payloads[target[@"id"]] == nil) {
        [self refreshRecord:target force:NO completion:nil];
    }
}

- (void)applyRecordOrder:(NSArray<NSString *> *)recordIDs {
    NSMutableArray *ordered = [NSMutableArray array];
    for (NSString *recordID in recordIDs) {
        NSMutableDictionary *record = [self recordWithID:recordID];
        if (record != nil && ![ordered containsObject:record]) [ordered addObject:record];
    }
    for (NSMutableDictionary *record in _records) {
        if (![ordered containsObject:record]) [ordered addObject:record];
    }
    _records = ordered;
    [self saveRecords];
    [self rebuildCatalog];
}

- (void)updateRecord:(NSDictionary *)record
          customName:(NSString *)customName
           urlString:(NSString *)urlString {
    NSMutableDictionary *target = [self recordWithID:record[@"id"]];
    if (target == nil) return;
    NSString *cleanName = LCNPSBTrim(customName ?: @"");
    if (cleanName.length > 0) target[@"customName"] = cleanName;
    else [target removeObjectForKey:@"customName"];
    NSString *cleanURL = LCNPSBTrim(urlString ?: @"");
    BOOL urlChanged = cleanURL.length > 0 &&
        ![cleanURL isEqualToString:target[@"urlString"]] &&
        !LCNPSBBool(target[@"isLocalFile"], NO);
    if (urlChanged) {
        target[@"urlString"] = cleanURL;
        [target removeObjectForKey:@"etag"];
        [target removeObjectForKey:@"lastModified"];
        [target removeObjectForKey:@"lastError"];
        [target removeObjectForKey:@"lastErrorDetail"];
    }
    [self saveRecords];
    [self rebuildCatalog];
    if (urlChanged) [self refreshRecord:target force:YES completion:nil];
}

- (void)saveMetadataForRecord:(NSDictionary *)record payload:(NSDictionary *)payload {
    NSInteger filtered = 0;
    NSInteger locked = 0;
    for (NSDictionary *app in payload[@"apps"] ?: @[]) {
        if ([self junkReasonForApp:app] != nil) filtered++;
        NSDictionary *latest = [app[@"versions"] firstObject];
        if (LCNPSBBool(app[@"locked"], NO) || LCNPSBBool(latest[@"locked"], NO)) locked++;
    }
    NSMutableDictionary *meta = [@{
        @"name": payload[@"name"] ?: @"",
        @"appCount": @([payload[@"apps"] count]),
        @"filteredCount": @(filtered),
        @"lockedCount": @(locked),
        @"isStore": payload[@"isStore"] ?: @NO,
        @"updatedAt": @([NSDate date].timeIntervalSince1970),
    } mutableCopy];
    if (payload[@"iconURL"] != nil) meta[@"iconURL"] = payload[@"iconURL"];
    if (payload[@"tintColor"] != nil) meta[@"tintColor"] = payload[@"tintColor"];
    _metadata[record[@"id"]] = meta;
    [self storeObject:_metadata forKey:LCNPSBMetadataKey];
}

- (NSArray<NSURL *> *)candidateURLsForURL:(NSURL *)url {
    NSMutableArray<NSURL *> *urls = [NSMutableArray arrayWithObject:url];
    NSString *host = url.host.lowercaseString ?: @"";
    if ([host isEqualToString:@"raw.githubusercontent.com"] ||
        [host isEqualToString:@"github.com"]) {
        for (NSString *mirror in @[@"https://gh-proxy.com/", @"https://ghfast.top/"]) {
            NSURL *mirrored = [NSURL URLWithString:
                [mirror stringByAppendingString:url.absoluteString]];
            if (mirrored != nil) [urls addObject:mirrored];
        }
        NSArray<NSString *> *parts = [url.pathComponents filteredArrayUsingPredicate:
            [NSPredicate predicateWithFormat:@"SELF != '/'"]];
        NSString *owner = nil, *repo = nil, *branch = nil;
        NSArray<NSString *> *path = nil;
        if ([host isEqualToString:@"raw.githubusercontent.com"] && parts.count >= 4) {
            owner = parts[0]; repo = parts[1]; branch = parts[2];
            path = [parts subarrayWithRange:NSMakeRange(3, parts.count - 3)];
        } else if ([host isEqualToString:@"github.com"] && parts.count >= 5 &&
                   [parts[2] isEqualToString:@"raw"]) {
            owner = parts[0]; repo = parts[1]; branch = parts[3];
            path = [parts subarrayWithRange:NSMakeRange(4, parts.count - 4)];
        }
        if (owner.length > 0) {
            NSString *string = [NSString stringWithFormat:
                @"https://cdn.jsdelivr.net/gh/%@/%@@%@/%@",
                owner, repo, branch, [path componentsJoinedByString:@"/"]];
            if (url.query.length > 0) {
                string = [string stringByAppendingFormat:@"?%@", url.query];
            }
            NSURL *jsDelivr = [NSURL URLWithString:string];
            if (jsDelivr != nil) [urls addObject:jsDelivr];
        }
        NSURL *mirrored = [NSURL URLWithString:
            [@"https://mirror.ghproxy.com/" stringByAppendingString:url.absoluteString]];
        if (mirrored != nil) [urls addObject:mirrored];
    }
    return urls;
}

- (NSURL *)fetchURLForRecord:(NSDictionary *)record {
    NSURL *url = [NSURL URLWithString:record[@"urlString"] ?: @""];
    if (url == nil) return nil;
    NSString *udid = [self effectiveUDIDForRecord:record];
    if (![self isStoreRecord:record] || udid.length == 0) return url;
    NSURLComponents *components = [NSURLComponents componentsWithURL:url
                                             resolvingAgainstBaseURL:NO];
    NSMutableArray<NSURLQueryItem *> *items =
        [(components.queryItems ?: @[]) mutableCopy];
    [items filterUsingPredicate:
        [NSPredicate predicateWithFormat:@"name != 'udid'"]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"udid" value:udid]];
    components.queryItems = items;
    return components.URL ?: url;
}

- (void)autoRefreshIfNeeded {
    [self loadIfNeeded];
    if (_lastAutoRefresh != nil &&
        [[NSDate date] timeIntervalSinceDate:_lastAutoRefresh] < 5 * 60) return;
    _lastAutoRefresh = [NSDate date];
    [self refreshAllForce:NO completion:nil];
    if ([self githubUpdatesEnabled]) [self startGitHubCheckForce:NO];
}

- (void)refreshAllForce:(BOOL)force completion:(void (^)(void))completion {
    [self loadIfNeeded];
    NSArray<NSDictionary *> *records = [_records copy];
    if (records.count == 0) {
        if (completion != nil) completion();
        return;
    }
    // 小源优先、大源随后，更新更快出现（照 SourceBox 刷新顺序）。
    records = [records sortedArrayUsingComparator:
        ^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            long long sa = [a[@"lastBytes"] longLongValue];
            long long sb = [b[@"lastBytes"] longLongValue];
            if (sa == 0) sa = LLONG_MAX;
            if (sb == 0) sb = LLONG_MAX;
            if (sa != sb) return sa < sb ? NSOrderedAscending : NSOrderedDescending;
            return NSOrderedSame;
        }];
    __block NSInteger remaining = records.count;
    for (NSDictionary *record in records) {
        [self refreshRecord:record force:force completion:^{
            remaining--;
            if (remaining <= 0 && completion != nil) completion();
        }];
    }
}

- (void)refreshRecord:(NSDictionary *)record
                force:(BOOL)force
           completion:(void (^)(void))completion {
    NSMutableDictionary *target = [self recordWithID:record[@"id"]];
    if (target == nil) {
        if (completion != nil) completion();
        return;
    }
    NSString *recordID = target[@"id"];
    if (LCNPSBBool(target[@"isLocalFile"], NO)) {
        if (completion != nil) completion();
        return;
    }
    if ([_refreshing containsObject:recordID]) {
        if (completion != nil) {
            NSMutableArray *completions = _fetchCompletions[recordID];
            if (completions == nil) {
                completions = [NSMutableArray array];
                _fetchCompletions[recordID] = completions;
            }
            [completions addObject:[completion copy]];
        }
        return;
    }
    NSTimeInterval lastFetched = [target[@"lastFetchedAt"] doubleValue];
    if (!force && lastFetched > 0 &&
        [[NSDate date] timeIntervalSince1970] - lastFetched < 5 * 60 &&
        _payloads[recordID] != nil) {
        if (completion != nil) completion();
        return;
    }
    NSURL *fetchURL = [self fetchURLForRecord:target];
    if (fetchURL == nil || fetchURL.host.length == 0) {
        target[@"lastError"] = @"源地址无效";
        target[@"lastErrorDetail"] = target[@"urlString"] ?: @"";
        [self saveRecords];
        LCNPSBPostChanged();
        if (completion != nil) completion();
        return;
    }
    [_refreshing addObject:recordID];
    _refreshProgress[recordID] = @0;
    _fetchData[recordID] = [NSMutableData data];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    for (NSURL *url in [self candidateURLsForURL:fetchURL]) {
        [candidates addObject:url.absoluteString];
    }
    _fetchCandidates[recordID] = candidates;
    if (completion != nil) {
        _fetchCompletions[recordID] = [@[[completion copy]] mutableCopy];
    }
    LCNPSBPostChanged();
    [self startFetchForRecord:target];
}

- (void)startFetchForRecord:(NSMutableDictionary *)record {
    NSString *recordID = record[@"id"];
    NSMutableArray<NSString *> *candidates = _fetchCandidates[recordID];
    if (candidates.count == 0) {
        [self finishFetchForRecord:record data:nil status:0 errorMessage:@"刷新失败"];
        return;
    }
    NSString *urlString = candidates.firstObject;
    [candidates removeObjectAtIndex:0];
    _fetchData[recordID] = [NSMutableData data];
    NSMutableURLRequest *request =
        [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    request.timeoutInterval = [record[@"lastBytes"] longLongValue] > 5 * 1024 * 1024
        ? 120.0 : 45.0;
    [request setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
    [request setValue:@"LC-iOSNative/1 SourceBox" forHTTPHeaderField:@"User-Agent"];
    BOOL isDirect = [urlString isEqualToString:[self fetchURLForRecord:record].absoluteString];
    if (isDirect && LCNPSBString(record[@"etag"]).length > 0) {
        [request setValue:record[@"etag"] forHTTPHeaderField:@"If-None-Match"];
    }
    if (isDirect && LCNPSBString(record[@"lastModified"]).length > 0) {
        [request setValue:record[@"lastModified"] forHTTPHeaderField:@"If-Modified-Since"];
    }
    NSURLSessionDataTask *task = [_fetchSession dataTaskWithRequest:request];
    task.taskDescription = recordID;
    [task resume];
}

- (void)finishFetchForRecord:(NSMutableDictionary *)record
                        data:(NSData *)data
                      status:(NSInteger)status
                errorMessage:(NSString *)errorMessage {
    NSString *recordID = record[@"id"];
    [_refreshing removeObject:recordID];
    [_refreshProgress removeObjectForKey:recordID];
    [_fetchData removeObjectForKey:recordID];
    [_fetchCandidates removeObjectForKey:recordID];
    NSArray *completions = [_fetchCompletions[recordID] copy];
    [_fetchCompletions removeObjectForKey:recordID];
    if (status == 304) {
        record[@"lastFetchedAt"] = @([NSDate date].timeIntervalSince1970);
        [record removeObjectForKey:@"lastError"];
        [record removeObjectForKey:@"lastErrorDetail"];
        _refreshFinishedAt[recordID] = [NSDate date];
        [self saveRecords];
        LCNPSBPostChanged();
    } else if (data.length > 0) {
        dispatch_async(_workQueue, ^{
            NSString *parseError = nil;
            NSDictionary *payload = [self parseSourceData:data
                                             fallbackName:[self sourceNameForRecord:record]
                                                    error:&parseError];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (payload != nil) {
                    [data writeToURL:[self payloadCacheURLForRecord:record] atomically:YES];
                    self->_payloads[recordID] = payload;
                    record[@"lastFetchedAt"] = @([NSDate date].timeIntervalSince1970);
                    record[@"lastBytes"] = @(data.length);
                    record[@"isStore"] = payload[@"isStore"] ?: @NO;
                    [record removeObjectForKey:@"lastError"];
                    [record removeObjectForKey:@"lastErrorDetail"];
                    self->_refreshFinishedAt[recordID] = [NSDate date];
                    [self saveMetadataForRecord:record payload:payload];
                    [self saveRecords];
                    [self rebuildCatalog];
                } else {
                    record[@"lastError"] = parseError ?: @"源数据解析失败";
                    record[@"lastErrorDetail"] = [NSString stringWithFormat:
                        @"%@\n地址：%@", parseError ?: @"源数据解析失败",
                        record[@"urlString"] ?: @""];
                    [self saveRecords];
                    LCNPSBPostChanged();
                }
                for (void (^done)(void) in completions) done();
            });
        });
        return;
    } else {
        record[@"lastError"] = errorMessage ?: @"刷新失败";
        record[@"lastErrorDetail"] = [NSString stringWithFormat:
            @"%@\n地址：%@", errorMessage ?: @"刷新失败", record[@"urlString"] ?: @""];
        [self saveRecords];
        LCNPSBPostChanged();
    }
    for (void (^done)(void) in completions) done();
}

#pragma mark NSURLSessionDataDelegate（源刷新）

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
    NSString *recordID = dataTask.taskDescription;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSMutableData *buffer = self->_fetchData[recordID];
        [buffer appendData:data];
        long long expected = dataTask.response.expectedContentLength;
        if (expected > 0) {
            self->_refreshProgress[recordID] =
                @(MIN(1.0, (double)buffer.length / (double)expected));
            LCNPSBPostChanged();
        }
    });
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
    NSString *recordID = task.taskDescription;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSMutableDictionary *record = [self recordWithID:recordID];
        if (record == nil) return;
        NSHTTPURLResponse *http =
            [task.response isKindOfClass:[NSHTTPURLResponse class]]
                ? (NSHTTPURLResponse *)task.response : nil;
        NSInteger status = http.statusCode;
        NSData *data = [self->_fetchData[recordID] copy];
        BOOL hasMoreCandidates = [self->_fetchCandidates[recordID] count] > 0;
        if (status == 304) {
            [self finishFetchForRecord:record data:nil status:304 errorMessage:nil];
            return;
        }
        if (error == nil && status >= 200 && status < 300 && data.length > 0) {
            NSString *etag = http.allHeaderFields[@"ETag"];
            NSString *modified = http.allHeaderFields[@"Last-Modified"];
            if (etag.length > 0) record[@"etag"] = etag;
            if (modified.length > 0) record[@"lastModified"] = modified;
            [self finishFetchForRecord:record data:data status:status errorMessage:nil];
            return;
        }
        if (hasMoreCandidates && error.code != NSURLErrorCancelled) {
            // 直连失败自动换镜像（GitHub 源），不让大哥手动重试。
            [self startFetchForRecord:record];
            return;
        }
        NSString *message = nil;
        if (status > 0) message = [NSString stringWithFormat:@"刷新失败（HTTP %ld）", (long)status];
        else if (error != nil) message = error.localizedDescription;
        else message = @"源返回了空内容";
        [self finishFetchForRecord:record data:nil status:status errorMessage:message];
    });
}

#pragma mark UDID 解锁

- (NSString *)effectiveUDIDForRecord:(NSDictionary *)record {
    NSString *udid = LCNPSBString(record[@"udid"]) ?:
                     LCNPSBString([self storedObjectForKey:LCNPSBUDIDKey]);
    return LCNPSBTrim(udid ?: @"").length > 0 ? LCNPSBTrim(udid) : nil;
}

- (void)setUDID:(NSString *)udid forRecord:(NSDictionary *)record {
    NSString *clean = LCNPSBTrim(udid ?: @"");
    [self storeObject:clean.length > 0 ? clean : nil forKey:LCNPSBUDIDKey];
    NSMutableDictionary *target = [self recordWithID:record[@"id"]];
    if (target != nil) {
        if (clean.length > 0) target[@"udid"] = clean;
        else [target removeObjectForKey:@"udid"];
        [target removeObjectForKey:@"etag"];
        [target removeObjectForKey:@"lastModified"];
        [self saveRecords];
        [self refreshRecord:target force:YES completion:nil];
    }
}

- (NSString *)unlockStateForRecord:(NSDictionary *)record {
    if ([self effectiveUDIDForRecord:record].length == 0) return @"未绑定 UDID";
    NSDictionary *payload = _payloads[record[@"id"]];
    if (payload == nil || ![self isStoreRecord:record]) return @"已填写 UDID";
    NSInteger downloadable = [self downloadableCountForRecord:record];
    NSInteger locked = [self lockedCountForRecord:record];
    if (downloadable > 0) {
        return locked > 0
            ? [NSString stringWithFormat:@"已绑定 · %ld 个软件可下载 · %ld 个待解锁",
                (long)downloadable, (long)locked]
            : [NSString stringWithFormat:@"已绑定 · %ld 个软件可下载", (long)downloadable];
    }
    return @"已填写 UDID · 尚未解锁（需要解锁码绑定）";
}

- (void)unlockRecord:(NSDictionary *)record
                udid:(NSString *)udid
                code:(NSString *)code
          completion:(void (^)(BOOL, NSString *))completion {
    NSString *cleanUDID = LCNPSBTrim(udid ?: @"");
    NSString *cleanCode = [LCNPSBTrim(code ?: @"") uppercaseString];
    if (cleanUDID.length == 0 || cleanCode.length == 0) {
        if (completion != nil) completion(NO, @"UDID 和解锁码都要填");
        return;
    }
    NSURL *base = [NSURL URLWithString:record[@"urlString"] ?: @""];
    NSURLComponents *components = [NSURLComponents componentsWithURL:base
                                             resolvingAgainstBaseURL:NO];
    NSMutableArray<NSURLQueryItem *> *items =
        [(components.queryItems ?: @[]) mutableCopy];
    [items filterUsingPredicate:
        [NSPredicate predicateWithFormat:@"name != 'udid' AND name != 'code'"]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"udid" value:cleanUDID]];
    [items addObject:[NSURLQueryItem queryItemWithName:@"code" value:cleanCode]];
    components.queryItems = items;
    NSURL *url = components.URL;
    if (url == nil) {
        if (completion != nil) completion(NO, @"解锁地址生成失败");
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 30.0;
    [request setValue:@"application/json, text/plain, */*" forHTTPHeaderField:@"Accept"];
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
                ? ((NSHTTPURLResponse *)response).statusCode : 0;
            if (error != nil || status < 200 || status >= 300) {
                if (completion != nil) {
                    completion(NO, error.localizedDescription ?: @"解锁服务器无响应");
                }
                return;
            }
            NSString *message = nil;
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            if ([json isKindOfClass:[NSDictionary class]]) {
                message = LCNPSBString(json[@"message"]) ?: LCNPSBString(json[@"msg"]);
            }
            if (message.length == 0) {
                message = LCNPSBTrim([[NSString alloc]
                    initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, 200))]
                        encoding:NSUTF8StringEncoding] ?: @"");
            }
            if ([message containsString:@"成功"]) {
                NSMutableDictionary *target = [strongSelf recordWithID:record[@"id"]];
                if (target != nil) target[@"unlockCode"] = cleanCode;
                [strongSelf setUDID:cleanUDID forRecord:record];
                if (completion != nil) completion(YES, message);
            } else if (completion != nil) {
                completion(NO, message.length > 0 ? message : @"解锁失败");
            }
        });
    }] resume];
}

#pragma mark 下载入队与派发安装

- (void)enqueueEntry:(NSDictionary *)entry version:(NSDictionary *)version {
    NSDictionary *best = [self bestEntryForEntry:entry];
    NSDictionary *app = best[@"app"];
    NSDictionary *targetVersion = version ?: [app[@"versions"] firstObject];
    if (targetVersion == nil ||
        ![self isValidDownloadURL:targetVersion[@"downloadURL"]]) {
        _globalError = @"这个应用没有可下载的安装包";
        LCNPSBPostChanged();
        return;
    }
    NSURL *url = [NSURL URLWithString:targetVersion[@"downloadURL"]];
    NSString *extension = url.pathExtension.lowercaseString;
    BOOL isAPK = [extension isEqualToString:@"apk"];
    NSString *fileName = [NSString stringWithFormat:@"%@-%@.%@",
        app[@"name"] ?: @"app", targetVersion[@"version"] ?: @"",
        isAPK ? @"apk" : @"ipa"];
    [[LCNPSBDownloadEngine sharedEngine] enqueueJob:@{
        @"bundleIdentifier": app[@"bundleIdentifier"] ?: @"",
        @"appName": app[@"name"] ?: @"",
        @"version": targetVersion[@"version"] ?: @"",
        @"build": targetVersion[@"buildVersion"] ?: @"",
        @"urlString": targetVersion[@"downloadURL"],
        @"totalBytes": targetVersion[@"size"] ?: @0,
        @"iconURL": app[@"iconURL"] ?: @"",
        @"sourceName": best[@"sourceName"] ?: @"",
        @"fileName": fileName,
        @"isAPK": @(isAPK),
    }];
}

- (NSInteger)enqueueBatchEntries:(NSArray<NSDictionary *> *)entries {
    NSString *batchID = [NSUUID UUID].UUIDString;
    NSInteger queued = 0;
    for (NSDictionary *entry in entries) {
        NSDictionary *best = [self bestEntryForEntry:entry];
        NSDictionary *app = best[@"app"];
        NSDictionary *latest = [app[@"versions"] firstObject];
        if (latest == nil || ![self isValidDownloadURL:latest[@"downloadURL"]]) continue;
        if ([[LCNPSBDownloadEngine sharedEngine]
                activeJobForBundleID:app[@"bundleIdentifier"]
                             version:latest[@"version"]] != nil) continue;
        NSURL *url = [NSURL URLWithString:latest[@"downloadURL"]];
        BOOL isAPK = [url.pathExtension.lowercaseString isEqualToString:@"apk"];
        [[LCNPSBDownloadEngine sharedEngine] enqueueJob:@{
            @"bundleIdentifier": app[@"bundleIdentifier"] ?: @"",
            @"appName": app[@"name"] ?: @"",
            @"version": latest[@"version"] ?: @"",
            @"build": latest[@"buildVersion"] ?: @"",
            @"urlString": latest[@"downloadURL"],
            @"totalBytes": latest[@"size"] ?: @0,
            @"iconURL": app[@"iconURL"] ?: @"",
            @"sourceName": best[@"sourceName"] ?: @"",
            @"fileName": [NSString stringWithFormat:@"%@-%@.%@",
                app[@"name"] ?: @"app", latest[@"version"] ?: @"",
                isAPK ? @"apk" : @"ipa"],
            @"isAPK": @(isAPK),
            @"batchID": batchID,
        }];
        queued++;
    }
    return queued;
}

- (void)enqueueLinkURL:(NSURL *)url
                  name:(NSString *)name
               version:(NSString *)version
                 isAPK:(BOOL)isAPK {
    [[LCNPSBDownloadEngine sharedEngine] enqueueJob:@{
        @"bundleIdentifier": LCNPSBHashID(@"sb.link.", url.absoluteString ?: @""),
        @"appName": name.length > 0 ? name : @"链接下载",
        @"version": version ?: @"",
        @"urlString": url.absoluteString ?: @"",
        @"totalBytes": @0,
        @"fileName": [NSString stringWithFormat:@"%@.%@",
            name.length > 0 ? name : @"app", isAPK ? @"apk" : @"ipa"],
        @"isAPK": @(isAPK),
        @"isLinkDownload": @YES,
    }];
}

- (NSInteger)enqueueLocalFiles:(NSArray<NSURL *> *)fileURLs {
    NSString *batchID = fileURLs.count > 1 ? [NSUUID UUID].UUIDString : nil;
    NSInteger queued = 0;
    for (NSURL *fileURL in fileURLs) {
        BOOL scoped = [fileURL startAccessingSecurityScopedResource];
        @try {
            NSString *extension = fileURL.pathExtension.lowercaseString;
            BOOL isAPK = [extension isEqualToString:@"apk"];
            NSString *jobID = [NSUUID UUID].UUIDString;
            NSURL *directory = [LCNPSBSubdirectory(@"Downloads")
                URLByAppendingPathComponent:jobID isDirectory:YES];
            [[NSFileManager defaultManager] createDirectoryAtURL:directory
                                     withIntermediateDirectories:YES
                                                      attributes:nil error:NULL];
            NSString *fileName = fileURL.lastPathComponent.length > 0
                ? fileURL.lastPathComponent : (isAPK ? @"app.apk" : @"app.ipa");
            NSURL *destination = [directory URLByAppendingPathComponent:fileName];
            NSError *error = nil;
            if (![[NSFileManager defaultManager] copyItemAtURL:fileURL
                                                         toURL:destination
                                                         error:&error]) {
                continue;
            }
            NSNumber *size = nil;
            [destination getResourceValue:&size forKey:NSURLFileSizeKey error:NULL];
            NSMutableDictionary *job = [@{
                @"id": jobID,
                @"bundleIdentifier": LCNPSBHashID(@"sb.local.", destination.path),
                @"appName": [fileName stringByDeletingPathExtension],
                @"version": @"",
                @"urlString": @"",
                @"totalBytes": size ?: @0,
                @"fileName": fileName,
                @"isAPK": @(isAPK),
                @"isLocalFile": @YES,
                @"state": @"completed",
                @"dispatchState": @"deferred",
                @"createdAt": @([NSDate date].timeIntervalSince1970),
                @"finishedAt": @([NSDate date].timeIntervalSince1970),
                @"segments": @[],
            } mutableCopy];
            if (batchID.length > 0) job[@"batchID"] = batchID;
            if (!isAPK) {
                NSDictionary *info = LCNPSBInspectIPAFile(destination);
                if (info[@"bundleIdentifier"] != nil) {
                    job[@"bundleIdentifier"] = info[@"bundleIdentifier"];
                    job[@"realBundleIdentifier"] = info[@"bundleIdentifier"];
                }
                if (info[@"name"] != nil) job[@"appName"] = info[@"name"];
                if (info[@"version"] != nil) job[@"version"] = info[@"version"];
                if (info[@"build"] != nil) job[@"build"] = info[@"build"];
                if (info[@"iconData"] != nil) {
                    NSURL *iconURL = [directory URLByAppendingPathComponent:@"icon.png"];
                    [info[@"iconData"] writeToURL:iconURL atomically:YES];
                    job[@"localIconPath"] = iconURL.path;
                }
            }
            NSDictionary *enqueued =
                [[LCNPSBDownloadEngine sharedEngine] enqueueJob:job];
            [self queueDispatchForJob:enqueued];
            queued++;
        } @catch (NSException *exception) {
        } @finally {
            if (scoped) [fileURL stopAccessingSecurityScopedResource];
        }
    }
    return queued;
}

- (void)queueDispatchForJob:(NSDictionary *)job {
    NSString *jobID = job[@"id"];
    if (jobID.length == 0) return;
    if (![_dispatchQueue containsObject:jobID]) [_dispatchQueue addObject:jobID];
    [[LCNPSBDownloadEngine sharedEngine] updateJob:job
        values:@{@"dispatchState": @"deferred"}];
    [self pumpDispatchQueue];
}

- (void)pumpDispatchQueue {
    if (_dispatching || _dispatchQueue.count == 0) return;
    NSString *jobID = _dispatchQueue.firstObject;
    [_dispatchQueue removeObjectAtIndex:0];
    NSDictionary *job = [[LCNPSBDownloadEngine sharedEngine] jobWithID:jobID];
    if (job == nil) {
        [self pumpDispatchQueue];
        return;
    }
    _dispatching = YES;
    [self dispatchJob:job];
}

- (void)dispatchJob:(NSDictionary *)job {
    LCNPSBDownloadEngine *engine = [LCNPSBDownloadEngine sharedEngine];
    if (LCNPSBBool(job[@"isAPK"], NO)) {
        [engine updateJob:job values:@{
            @"dispatchState": @"failed",
            @"dispatchMessage": @"当前 LiveContainer 不支持 APK 安装（SourceBox 的 APK 需 zContainer 安卓核心）",
        }];
        _dispatching = NO;
        [self pumpDispatchQueue];
        return;
    }
    NSURL *fileURL = [engine finalFileURLForJob:job];
    if (![[NSFileManager defaultManager] fileExistsAtPath:fileURL.path]) {
        [engine updateJob:job values:@{
            @"dispatchState": @"failed",
            @"dispatchMessage": @"安装包文件不见了，请重新下载",
        }];
        _dispatching = NO;
        [self pumpDispatchQueue];
        return;
    }
    NSString *sourceBundleID = job[@"bundleIdentifier"];
    NSString *realBundleID = job[@"realBundleIdentifier"];
    if (realBundleID.length > 0) {
        [self recordBundleIDAlias:sourceBundleID real:realBundleID];
    }
    [engine updateJob:job values:@{
        @"dispatchState": @"waitingResult",
        @"dispatchStartedAt": @([NSDate date].timeIntervalSince1970),
        @"dispatchMessage": [NSNull null],
    }];
    // 插件在 LC 宿主内：藏桌面露出 LC 原生应用页，把本地 IPA 文件
    // URL 发给 LC 自己的 InstallAppNotification 安装入口（替换确认、
    // 签名都走 LC 本体），不再让 LC 重新下载。
    [[LCNPDesktopManager sharedManager] resignKeyToNativeWindow];
    [[LCNPDesktopManager sharedManager] hideDesktopToNativeInterface];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"InstallAppNotification"
                          object:@{@"url": fileURL}];
    });
    [_dispatchTimer invalidate];
    _dispatchTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                      target:self
                                                    selector:@selector(checkPendingDispatches)
                                                    userInfo:nil repeats:YES];
}

- (void)checkPendingDispatches {
    LCNPSBDownloadEngine *engine = [LCNPSBDownloadEngine sharedEngine];
    BOOL anyWaiting = NO;
    for (NSDictionary *job in [engine.jobs copy]) {
        if (![job[@"dispatchState"] isEqualToString:@"waitingResult"]) continue;
        anyWaiting = YES;
        NSString *bundleID = LCNPSBString(job[@"realBundleIdentifier"]) ?:
                             LCNPSBString(job[@"bundleIdentifier"]);
        LCNPAppModel *installed = _installedByBundleID[bundleID];
        if (installed == nil) {
            installed = _installedByNameKey[LCNPSBNormalizedName(job[@"appName"])];
        }
        NSString *targetVersion = LCNPSBString(job[@"version"]);
        if (installed != nil &&
            (targetVersion.length == 0 ||
             LCNPCompareVersions(installed.versionString, targetVersion) != NSOrderedAscending)) {
            [engine updateJob:job values:@{
                @"dispatchState": @"succeeded",
                @"dispatchMessage": [NSNull null],
            }];
            _dispatching = NO;
            [self refreshInstalled];
            [self pumpDispatchQueue];
            continue;
        }
        NSTimeInterval started = [job[@"dispatchStartedAt"] doubleValue];
        if (started > 0 && [[NSDate date] timeIntervalSince1970] - started > 15 * 60) {
            [engine updateJob:job values:@{
                @"dispatchState": @"failed",
                @"dispatchMessage": @"等待 LC 安装确认超时，点重试可重新发送安装",
            }];
            _dispatching = NO;
            [self pumpDispatchQueue];
        }
    }
    if (!anyWaiting) {
        [_dispatchTimer invalidate];
        _dispatchTimer = nil;
        if (_dispatchQueue.count > 0) {
            _dispatching = NO;
            [self pumpDispatchQueue];
        }
    }
}

#pragma mark GitHub 更新通道

- (BOOL)githubUpdatesEnabled {
    return LCNPSBBool([self storedObjectForKey:LCNPSBGitHubEnabledKey], NO);
}

- (void)setGithubUpdatesEnabled:(BOOL)enabled {
    [self storeObject:@(enabled) forKey:LCNPSBGitHubEnabledKey];
    LCNPSBPostChanged();
    if (enabled) [self startGitHubCheckForce:YES];
}

- (void)saveGitHubCache {
    [self storeObject:_githubCache forKey:LCNPSBGitHubCacheKey];
}

- (NSString *)githubRepoFromURLString:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString ?: @""];
    NSString *host = url.host.lowercaseString;
    NSArray<NSString *> *parts = [url.pathComponents filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"SELF != '/'"]];
    if ([host isEqualToString:@"github.com"] && parts.count >= 2) {
        return [NSString stringWithFormat:@"%@/%@", parts[0], parts[1]];
    }
    if ([host isEqualToString:@"raw.githubusercontent.com"] && parts.count >= 2) {
        return [NSString stringWithFormat:@"%@/%@", parts[0], parts[1]];
    }
    if ([host isEqualToString:@"objects.githubusercontent.com"]) return nil;
    if ([host hasSuffix:@"githubusercontent.com"] && parts.count >= 2) {
        return [NSString stringWithFormat:@"%@/%@", parts[0], parts[1]];
    }
    return nil;
}

- (NSDictionary<NSString *, NSString *> *)githubRepoHints {
    NSMutableDictionary<NSString *, NSString *> *hints = [NSMutableDictionary dictionary];
    for (NSDictionary *entry in _catalog) {
        NSDictionary *app = entry[@"app"];
        NSString *bundleID = [self realBundleIDForSourceBundleID:app[@"bundleIdentifier"]];
        if (bundleID.length == 0 || [bundleID hasPrefix:@"sb.store."]) continue;
        for (NSDictionary *member in [self membersForEntry:entry]) {
            for (NSDictionary *version in member[@"app"][@"versions"] ?: @[]) {
                NSString *repo = [self githubRepoFromURLString:version[@"downloadURL"]];
                if (repo.length > 0) {
                    hints[bundleID] = repo;
                    break;
                }
            }
            if (hints[bundleID] != nil) break;
        }
    }
    NSDictionary *confirmed = _githubCache[@"confirmedRepos"];
    if ([confirmed isKindOfClass:[NSDictionary class]]) {
        [hints addEntriesFromDictionary:confirmed];
    }
    return hints;
}

- (NSURLRequest *)githubRequest:(NSURL *)url accept:(NSString *)accept {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.timeoutInterval = 30.0;
    [request setValue:accept forHTTPHeaderField:@"Accept"];
    [request setValue:@"LC-iOSNative/1 SourceBox" forHTTPHeaderField:@"User-Agent"];
    NSString *token = LCNPSBGitHubToken();
    if (token.length > 0) {
        [request setValue:[@"Bearer " stringByAppendingString:token]
       forHTTPHeaderField:@"Authorization"];
    }
    return request;
}

- (void)githubFetch:(NSURL *)url
             accept:(NSString *)accept
         completion:(void (^)(NSData *data, NSInteger status, NSError *error))completion {
    [[[NSURLSession sharedSession] dataTaskWithRequest:
        [self githubRequest:url accept:accept]
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? ((NSHTTPURLResponse *)response).statusCode : 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion != nil) completion(data, status, error);
        });
    }] resume];
}

- (void)startGitHubCheckForce:(BOOL)force {
    if (![self githubUpdatesEnabled] || _githubChecking) return;
    if (!force && _githubLastChecked != nil &&
        [[NSDate date] timeIntervalSinceDate:_githubLastChecked] < 5 * 60) return;
    _githubChecking = YES;
    _githubLastChecked = [NSDate date];
    _githubStatusText = @"正在检查 GitHub 更新…";
    LCNPSBPostChanged();
    NSDictionary<NSString *, NSString *> *hints = [self githubRepoHints];
    NSArray<LCNPAppModel *> *installedApps = [_installedByBundleID allValues];
    if (installedApps.count == 0) {
        _githubChecking = NO;
        _githubStatusText = nil;
        LCNPSBPostChanged();
        return;
    }
    __block NSInteger remaining = installedApps.count;
    __block NSInteger searchBudget = 4;
    __weak typeof(self) weakSelf = self;
    void (^finishOne)(void) = ^{
        remaining--;
        if (remaining > 0) return;
        __strong typeof(weakSelf) strongSelf = weakSelf;
        strongSelf->_githubChecking = NO;
        if ([strongSelf->_githubStatusText hasPrefix:@"正在检查"]) {
            strongSelf->_githubStatusText = nil;
        }
        [strongSelf saveGitHubCache];
        [strongSelf rebuildCatalog];
    };
    for (LCNPAppModel *app in installedApps) {
        NSString *bundleID = app.bundleId;
        NSString *repo = hints[bundleID];
        if (repo.length > 0) {
            [self checkGitHubRepo:repo forApp:app completion:finishOne];
        } else if (searchBudget > 0 &&
                   ![_githubCache[@"negative"] containsObject:bundleID]) {
            searchBudget--;
            [self searchGitHubRepoForApp:app completion:finishOne];
        } else {
            finishOne();
        }
    }
}

- (void)checkGitHubRepo:(NSString *)repo
                 forApp:(LCNPAppModel *)app
             completion:(void (^)(void))completion {
    NSURL *atomURL = [NSURL URLWithString:[NSString stringWithFormat:
        @"https://github.com/%@/releases.atom", repo]];
    __weak typeof(self) weakSelf = self;
    [self githubFetch:atomURL accept:@"application/atom+xml"
           completion:^(NSData *data, NSInteger status, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (status == 403 || status == 429) {
            strongSelf->_githubStatusText = @"GitHub 请求受限，稍后再试或设置 Token";
            if (completion != nil) completion();
            return;
        }
        if (status == 401) {
            strongSelf->_githubStatusText = @"GitHub Token 无效，请在更新页重新设置";
            if (completion != nil) completion();
            return;
        }
        if (error != nil || status != 200 || data.length == 0) {
            if (completion != nil) completion();
            return;
        }
        NSString *xml = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (xml.length == 0) {
            if (completion != nil) completion();
            return;
        }
        // 解析最新发布条目：标题/版本、更新说明、发布时间。
        NSRegularExpression *entryRegex = [NSRegularExpression
            regularExpressionWithPattern:@"(?s)<entry>(.*?)</entry>"
                                 options:0 error:NULL];
        NSTextCheckingResult *entryMatch = [entryRegex firstMatchInString:xml
            options:0 range:NSMakeRange(0, xml.length)];
        if (entryMatch == nil) {
            if (completion != nil) completion();
            return;
        }
        NSString *entry = [xml substringWithRange:[entryMatch rangeAtIndex:1]];
        NSString *title = [strongSelf xmlValue:entry tag:@"title"] ?: @"";
        NSString *notes = [strongSelf xmlValue:entry tag:@"content"] ?: @"";
        notes = [strongSelf stripHTML:notes];
        NSString *updated = [strongSelf xmlValue:entry tag:@"updated"] ?: @"";
        NSRegularExpression *versionRegex = [NSRegularExpression
            regularExpressionWithPattern:@"\\d+(?:\\.\\d+){1,3}"
                                 options:0 error:NULL];
        NSTextCheckingResult *versionMatch = [versionRegex firstMatchInString:title
            options:0 range:NSMakeRange(0, title.length)];
        NSString *version = versionMatch != nil
            ? [title substringWithRange:versionMatch.range] : nil;
        if (version.length == 0 ||
            LCNPCompareVersions(version, app.versionString) != NSOrderedDescending) {
            if (completion != nil) completion();
            return;
        }
        [strongSelf fetchGitHubAssetsForRepo:repo
                                        title:title
                                      version:version
                                        notes:notes
                                      updated:updated
                                       forApp:app
                                   completion:completion];
    }];
}

- (NSString *)xmlValue:(NSString *)xml tag:(NSString *)tag {
    NSString *pattern = [NSString stringWithFormat:@"(?s)<%@[^>]*>(.*?)</%@>", tag, tag];
    NSRegularExpression *regex = [NSRegularExpression
        regularExpressionWithPattern:pattern options:0 error:NULL];
    NSTextCheckingResult *match = [regex firstMatchInString:xml
        options:0 range:NSMakeRange(0, xml.length)];
    if (match == nil) return nil;
    NSString *value = [xml substringWithRange:[match rangeAtIndex:1]];
    value = [value stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
    value = [value stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
    value = [value stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    value = [value stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"];
    value = [value stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    return LCNPSBTrim(value);
}

- (NSString *)stripHTML:(NSString *)html {
    NSString *text = [html stringByReplacingOccurrencesOfString:@"<br[^>]*>"
                                                      withString:@"\n"
                                                         options:NSRegularExpressionSearch
                                                           range:NSMakeRange(0, html.length)];
    text = [text stringByReplacingOccurrencesOfString:@"<[^>]+>"
                                           withString:@""
                                              options:NSRegularExpressionSearch
                                                range:NSMakeRange(0, text.length)];
    return LCNPSBTrim(text);
}

- (void)fetchGitHubAssetsForRepo:(NSString *)repo
                           title:(NSString *)title
                         version:(NSString *)version
                           notes:(NSString *)notes
                         updated:(NSString *)updated
                          forApp:(LCNPAppModel *)app
                      completion:(void (^)(void))completion {
    NSString *tag = [title stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray<NSString *> *candidateTags = @[tag,
        [@"v" stringByAppendingString:version], version];
    __block NSInteger index = 0;
    __weak typeof(self) weakSelf = self;
    __block void (^tryNext)(void);
    tryNext = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (index >= (NSInteger)candidateTags.count) {
            if (completion != nil) completion();
            return;
        }
        NSString *candidate = candidateTags[index++];
        NSString *encoded = [candidate stringByAddingPercentEncodingWithAllowedCharacters:
            [NSCharacterSet URLPathAllowedCharacterSet]];
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
            @"https://github.com/%@/releases/expanded_assets/%@", repo, encoded]];
        [strongSelf githubFetch:url accept:@"text/html"
                     completion:^(NSData *data, NSInteger status, NSError *error) {
            __strong typeof(weakSelf) strongSelf2 = weakSelf;
            NSString *html = data.length > 0
                ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
            NSRegularExpression *linkRegex = [NSRegularExpression
                regularExpressionWithPattern:
                    @"href=\"(/[^\" ]+?/releases/download/[^\" ]+?\\.(?:ipa|tipa)(?:\\?[^\" ]*)?)\""
                                     options:NSRegularExpressionCaseInsensitive error:NULL];
            NSArray<NSTextCheckingResult *> *matches = html.length > 0
                ? [linkRegex matchesInString:html options:0
                                       range:NSMakeRange(0, html.length)] : @[];
            if (matches.count == 0) {
                tryNext();
                return;
            }
            NSMutableArray<NSString *> *ipaLinks = [NSMutableArray array];
            for (NSTextCheckingResult *match in matches) {
                NSString *path = [html substringWithRange:[match rangeAtIndex:1]];
                NSString *full = [@"https://github.com" stringByAppendingString:path];
                if (![ipaLinks containsObject:full]) [ipaLinks addObject:full];
            }
            [strongSelf2 confirmGitHubIPA:ipaLinks
                                     repo:repo
                                  version:version
                                    notes:notes
                                  updated:updated
                                   forApp:app
                               completion:completion];
        }];
    };
    tryNext();
}

- (void)confirmGitHubIPA:(NSArray<NSString *> *)links
                    repo:(NSString *)repo
                 version:(NSString *)version
                   notes:(NSString *)notes
                 updated:(NSString *)updated
                  forApp:(LCNPAppModel *)app
              completion:(void (^)(void))completion {
    if (links.count == 0) {
        if (completion != nil) completion();
        return;
    }
    NSString *link = links.firstObject;
    NSURL *url = [NSURL URLWithString:link];
    NSMutableURLRequest *head = [NSMutableURLRequest requestWithURL:url];
    head.HTTPMethod = @"HEAD";
    head.timeoutInterval = 30.0;
    NSString *token = LCNPSBGitHubToken();
    if (token.length > 0) {
        [head setValue:[@"Bearer " stringByAppendingString:token]
    forHTTPHeaderField:@"Authorization"];
    }
    __weak typeof(self) weakSelf = self;
    [[[NSURLSession sharedSession] dataTaskWithRequest:head
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        long long total = response.expectedContentLength;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSDictionary *info = total > 0
                ? LCNPSBInspectRemoteIPA(url, total, token) : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (strongSelf == nil) {
                    if (completion != nil) completion();
                    return;
                }
                NSString *bundleID = info[@"bundleIdentifier"];
                if (![bundleID isEqualToString:app.bundleId]) {
                    // 远程核对包名对不上就不推这个更新，换下一个资产试。
                    [strongSelf confirmGitHubIPA:[links subarrayWithRange:
                        NSMakeRange(1, links.count - 1)]
                                            repo:repo version:version notes:notes
                                         updated:updated forApp:app
                                      completion:completion];
                    return;
                }
                NSString *realVersion = info[@"version"] ?: version;
                if (LCNPCompareVersions(realVersion, app.versionString) !=
                    NSOrderedDescending) {
                    if (completion != nil) completion();
                    return;
                }
                NSDictionary *githubApp = @{
                    @"name": app.displayName ?: @"",
                    @"bundleIdentifier": app.bundleId,
                    @"developerName": repo,
                    @"iconURL": @"",
                    @"tintColor": @"#24292F",
                    @"versions": @[@{
                        @"version": realVersion,
                        @"buildVersion": info[@"build"] ?: @"",
                        @"date": updated ?: @"",
                        @"downloadURL": link,
                        @"size": @(total),
                        @"localizedDescription": notes ?: @"",
                    }],
                    @"isStoreApp": @NO,
                };
                NSDictionary *entry = @{
                    @"key": [@"gh|" stringByAppendingString:app.bundleId],
                    @"app": githubApp,
                    @"sourceID": @"github",
                    @"sourceName": @"GitHub",
                    @"sourceTint": @"#24292F",
                    @"groupKey": [@"bid|" stringByAppendingString:app.bundleId],
                    @"nameKey": LCNPSBNormalizedName(app.displayName),
                    @"isGitHub": @YES,
                    @"githubRepo": repo,
                };
                NSMutableArray *updates = [strongSelf->_githubUpdates mutableCopy];
                [updates filterUsingPredicate:
                    [NSPredicate predicateWithFormat:@"key != %@", entry[@"key"]]];
                [updates addObject:entry];
                strongSelf->_githubUpdates = updates;
                NSMutableDictionary *confirmed =
                    [(strongSelf->_githubCache[@"confirmedRepos"] ?: @{}) mutableCopy];
                confirmed[app.bundleId] = repo;
                strongSelf->_githubCache[@"confirmedRepos"] = confirmed;
                LCNPSBPostChanged();
                if (completion != nil) completion();
            });
        });
    }] resume];
}

- (void)searchGitHubRepoForApp:(LCNPAppModel *)app
                    completion:(void (^)(void))completion {
    NSString *query = [app.bundleId stringByAddingPercentEncodingWithAllowedCharacters:
        [NSCharacterSet URLQueryAllowedCharacterSet]];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
        @"https://api.github.com/search/repositories?q=%@&per_page=3", query]];
    __weak typeof(self) weakSelf = self;
    [self githubFetch:url accept:@"application/vnd.github+json"
           completion:^(NSData *data, NSInteger status, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (status == 403 || status == 429) {
            strongSelf->_githubStatusText = @"GitHub 搜索受限，稍后再试或设置 Token";
            if (completion != nil) completion();
            return;
        }
        id json = data.length > 0
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        NSArray *items = [json isKindOfClass:[NSDictionary class]] ? json[@"items"] : nil;
        NSString *repo = nil;
        if ([items isKindOfClass:[NSArray class]] && items.count > 0 &&
            [items[0] isKindOfClass:[NSDictionary class]]) {
            repo = LCNPSBString(items[0][@"full_name"]);
        }
        if (repo.length == 0) {
            NSMutableArray *negative =
                [(strongSelf->_githubCache[@"negative"] ?: @[]) mutableCopy];
            if (![negative containsObject:app.bundleId]) [negative addObject:app.bundleId];
            strongSelf->_githubCache[@"negative"] = negative;
            if (completion != nil) completion();
            return;
        }
        [strongSelf checkGitHubRepo:repo forApp:app completion:completion];
    }];
}


- (NSInteger)layoutMode {
    return [LCNPSBNumber([self storedObjectForKey:LCNPSBLayoutKey]) integerValue];
}
- (void)setLayoutMode:(NSInteger)mode {
    [self storeObject:@(mode) forKey:LCNPSBLayoutKey];
    LCNPSBPostChanged();
}
- (NSInteger)sortMode {
    return [LCNPSBNumber([self storedObjectForKey:LCNPSBSortKey]) integerValue];
}
- (void)setSortMode:(NSInteger)mode {
    [self storeObject:@(mode) forKey:LCNPSBSortKey];
    LCNPSBPostChanged();
}
- (NSArray<NSDictionary *> *)catalogEntries {
    return [self sortMode] == 1 ? (_catalogNewest ?: @[]) : (_catalog ?: @[]);
}
- (NSArray<NSDictionary *> *)entriesForRecord:(NSDictionary *)record {
    return [self entriesForRecord:record newest:[self sortMode] == 1];
}

@end

#pragma mark - 界面组件（照 SourceBox Components）

static BOOL LCNPSBHasWallpaper(void) {
    return [LCNPSettings customWallpaperData].length > 0;
}

static UIColor *LCNPSBCardColor(UIView *view) {
    BOOL dark = view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    if (LCNPSBHasWallpaper()) {
        return dark ? [UIColor colorWithWhite:0.12 alpha:0.62]
                    : [UIColor colorWithWhite:1.0 alpha:0.66];
    }
    return [UIColor secondarySystemGroupedBackgroundColor];
}

static void LCNPSBStyleCard(UIView *card) {
    card.backgroundColor = LCNPSBCardColor(card);
    card.layer.cornerRadius = 22.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 0.5;
    card.layer.borderColor = [UIColor separatorColor].CGColor;
}

/// 状态胶囊：所有状态固定尺寸，进度填充在胶囊内，带百分比与速度。
@interface LCNPSBStatePill : UIControl
@property (nonatomic, strong) UIView *fillView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, copy) void (^onTap)(void);
@property (nonatomic, copy) void (^onLongPress)(void);
- (void)configureWithState:(NSDictionary *)state compact:(BOOL)compact;
@end

@implementation LCNPSBStatePill

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    self.layer.cornerRadius = 15.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    _fillView = [[UIView alloc] initWithFrame:CGRectZero];
    _fillView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.38];
    _fillView.userInteractionEnabled = NO;
    [self addSubview:_fillView];
    _titleLabel = LCNPSBLabel(@"", 13.0, UIFontWeightSemibold, [UIColor whiteColor]);
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_titleLabel];
    [self addTarget:self action:@selector(handleTap)
   forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.45;
    [self addGestureRecognizer:longPress];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.height / 2.0;
    _titleLabel.frame = self.bounds;
    CGFloat fraction = [(NSNumber *)objc_getAssociatedObject(self, @"fraction") doubleValue];
    _fillView.frame = CGRectMake(0, 0, self.bounds.size.width * fraction,
                                 self.bounds.size.height);
}

- (void)handleTap {
    if (self.onTap != nil) self.onTap();
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state == UIGestureRecognizerStateBegan && self.onLongPress != nil) {
        self.onLongPress();
    }
}

- (void)configureWithState:(NSDictionary *)state compact:(BOOL)compact {
    NSString *kind = state[@"kind"] ?: state[@"state"] ?: @"notInstalled";
    if ([kind isEqualToString:@"preparing"]) kind = @"connecting";
    NSDictionary *job = state[@"job"];
    double stateProgress = state[@"progress"] != nil
        ? [state[@"progress"] doubleValue] : [job[@"progress"] doubleValue];
    long long stateSpeed = state[@"speed"] != nil
        ? [state[@"speed"] longLongValue] : [job[@"speed"] longLongValue];
    NSString *title = @"安装";
    UIColor *color = [UIColor systemBlueColor];
    double fraction = 0;
    if ([kind isEqualToString:@"installed"]) {
        title = @"打开"; color = [UIColor systemGreenColor];
    } else if ([kind isEqualToString:@"updateAvailable"]) {
        title = @"更新";
    } else if ([kind isEqualToString:@"locked"]) {
        title = @"需解锁"; color = [UIColor systemOrangeColor];
    } else if ([kind isEqualToString:@"connecting"]) {
        title = @"连接中…"; color = [UIColor systemGrayColor];
    } else if ([kind isEqualToString:@"downloading"]) {
        fraction = stateProgress;
        long long speed = stateSpeed;
        title = speed > 0
            ? [NSString stringWithFormat:@"%ld%% · %@",
                (long)llround(fraction * 100), LCNPSBSpeed(speed)]
            : [NSString stringWithFormat:@"下载中 %ld%%", (long)llround(fraction * 100)];
        if (compact && speed > 0) {
            title = [NSString stringWithFormat:@"%ld%%", (long)llround(fraction * 100)];
        }
    } else if ([kind isEqualToString:@"paused"]) {
        title = @"已暂停"; color = [UIColor systemGrayColor];
        fraction = stateProgress;
    } else if ([kind isEqualToString:@"queued"]) {
        title = @"等待中"; color = [UIColor systemGrayColor];
    } else if ([kind isEqualToString:@"installing"]) {
        NSTimeInterval started = [job[@"dispatchStartedAt"] doubleValue];
        NSTimeInterval elapsed = started > 0
            ? [[NSDate date] timeIntervalSince1970] - started : 0;
        title = elapsed > 1
            ? [NSString stringWithFormat:@"安装中 %@",
                LCNPSBElapsed(elapsed)]
            : @"安装中…";
        fraction = MIN(0.92, 0.25 + elapsed / 180.0);
    } else if ([kind isEqualToString:@"downloadFailed"]) {
        title = @"失败 · 重试"; color = [UIColor systemRedColor];
    } else if ([kind isEqualToString:@"installFailed"]) {
        title = @"安装失败"; color = [UIColor systemRedColor];
    }
    self.backgroundColor = color;
    _titleLabel.text = title;
    _titleLabel.font = [UIFont systemFontOfSize:compact ? 12.0 : 13.0
                                         weight:UIFontWeightSemibold];
    objc_setAssociatedObject(self, @"fraction", @(fraction),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self setNeedsLayout];
}

@end

/// 图标下状态环：↓ 未装 / ↑ 有更新 / ✓ 已装 / 弧线进度 / ! 失败 / 锁 / 播放。
@interface LCNPSBStatusRing : UIView
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, assign) double fraction;
@end

@implementation LCNPSBStatusRing

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self != nil) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
    }
    return self;
}

- (void)setKind:(NSString *)kind {
    _kind = [kind copy];
    [self setNeedsDisplay];
}

- (void)setFraction:(double)fraction {
    _fraction = fraction;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGFloat line = 2.0;
    CGRect ring = CGRectInset(rect, line, line);
    UIColor *track = [UIColor tertiaryLabelColor];
    [track setStroke];
    CGContextSetLineWidth(context, line);
    CGContextStrokeEllipseInRect(context, ring);
    UIColor *color = [UIColor systemBlueColor];
    NSString *symbol = @"arrow.down";
    if ([_kind isEqualToString:@"installed"]) {
        color = [UIColor systemGreenColor]; symbol = @"checkmark";
    } else if ([_kind isEqualToString:@"updateAvailable"]) {
        symbol = @"arrow.up";
    } else if ([_kind isEqualToString:@"locked"]) {
        color = [UIColor systemOrangeColor]; symbol = @"lock.fill";
    } else if ([_kind isEqualToString:@"downloadFailed"] ||
               [_kind isEqualToString:@"installFailed"]) {
        color = [UIColor systemRedColor]; symbol = @"exclamationmark";
    } else if ([_kind isEqualToString:@"paused"]) {
        color = [UIColor systemGrayColor]; symbol = @"play.fill";
    } else if ([_kind isEqualToString:@"downloading"] ||
               [_kind isEqualToString:@"installing"] ||
               [_kind isEqualToString:@"preparing"] ||
               [_kind isEqualToString:@"connecting"] ||
               [_kind isEqualToString:@"queued"]) {
        symbol = nil;
        [color setStroke];
        CGContextSetLineCap(context, kCGLineCapRound);
        CGFloat start = -M_PI_2;
        CGFloat end = start + MAX(0.08, _fraction) * 2 * M_PI;
        CGContextAddArc(context, CGRectGetMidX(rect), CGRectGetMidY(rect),
                        ring.size.width / 2.0, start, end, NO);
        CGContextStrokePath(context);
    }
    if (symbol.length > 0) {
        UIImage *image = LCNPSBSymbol(symbol, 9.0, color);
        CGSize size = image.size;
        [image drawInRect:CGRectMake((rect.size.width - size.width) / 2.0,
                                     (rect.size.height - size.height) / 2.0,
                                     size.width, size.height)];
    }
}

@end

/// 应用图标：远程图标异步加载，失败显示首字母+源色。
@interface LCNPSBIconView : UIView
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UILabel *letterLabel;
@property (nonatomic, assign) NSInteger loadToken;
- (void)configureWithURLString:(NSString *)urlString
                          name:(NSString *)name
                          tint:(UIColor *)tint
                   localPath:(NSString *)localPath;
@end

@implementation LCNPSBIconView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    self.layer.cornerRadius = 14.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    _letterLabel = LCNPSBLabel(@"", 22.0, UIFontWeightBold, [UIColor whiteColor]);
    _letterLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_letterLabel];
    _imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _imageView.contentMode = UIViewContentModeScaleAspectFill;
    _imageView.clipsToBounds = YES;
    [self addSubview:_imageView];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _letterLabel.frame = self.bounds;
    _imageView.frame = self.bounds;
    self.layer.cornerRadius = MIN(14.0, self.bounds.size.width * 0.25);
}

- (void)configureWithURLString:(NSString *)urlString
                          name:(NSString *)name
                          tint:(UIColor *)tint
                   localPath:(NSString *)localPath {
    _loadToken++;
    NSInteger token = _loadToken;
    self.backgroundColor = tint ?: [UIColor systemBlueColor];
    _letterLabel.text = name.length > 0 ? [name substringToIndex:1] : @"?";
    _imageView.image = nil;
    if (localPath.length > 0) {
        UIImage *image = [UIImage imageWithContentsOfFile:localPath];
        if (image != nil) {
            _imageView.image = image;
            return;
        }
    }
    if (urlString.length == 0) return;
    UIImage *cached = [[LCNPSBIconCache sharedCache]
        cachedImageForURLString:urlString];
    if (cached != nil) {
        _imageView.image = cached;
        return;
    }
    __weak typeof(self) weakSelf = self;
    [[LCNPSBIconCache sharedCache] loadImageForURLString:urlString
                                              completion:^(UIImage *image) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.loadToken != token || image == nil) return;
        strongSelf.imageView.image = image;
    }];
}

@end

/// 通用卡片容器：点按 + 长按菜单 + 内部子视图由配置方填充。
@interface LCNPSBCardView : UIView <UIContextMenuInteractionDelegate>
@property (nonatomic, copy) void (^onTap)(void);
@property (nonatomic, copy) UIMenu * (^menuProvider)(void);
@end

@implementation LCNPSBCardView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self == nil) return nil;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(handleTap:)];
    [self addGestureRecognizer:tap];
    [self addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
    return self;
}

- (void)handleTap:(UITapGestureRecognizer *)recognizer {
    CGPoint point = [recognizer locationInView:self];
    UIView *hit = [self hitTest:point withEvent:nil];
    if ([hit isKindOfClass:[UIControl class]] && hit != self) return;
    if (self.onTap != nil) self.onTap();
}

- (UIContextMenuConfiguration *)contextMenuInteraction:
    (UIContextMenuInteraction *)interaction
    configurationForMenuAtLocation:(CGPoint)location {
    if (self.menuProvider == nil) return nil;
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil
        previewProvider:nil
        actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            return strongSelf.menuProvider != nil ? strongSelf.menuProvider() : nil;
        }];
}

@end

static UILabel *LCNPSBSourceChipLabel(NSString *text, UIColor *tint, BOOL compact) {
    UILabel *label = LCNPSBLabel([@"● " stringByAppendingString:text ?: @""],
                                 compact ? 10.5 : 11.5, UIFontWeightMedium,
                                 [UIColor secondaryLabelColor]);
    NSMutableAttributedString *attributed =
        [[NSMutableAttributedString alloc] initWithString:label.text];
    [attributed addAttribute:NSForegroundColorAttributeName
                       value:tint ?: [UIColor systemBlueColor]
                       range:NSMakeRange(0, 1)];
    label.attributedText = attributed;
    return label;
}

#pragma mark - 四页主界面（照 SourceBox RootView）

@class LCNPSBSourceDetailViewController;
@class LCNPSBAppDetailViewController;

@interface LCNPSourcesViewController (Sheets)
- (void)presentAddSource;
- (void)presentEditSource:(NSDictionary *)record;
- (void)presentSourceError:(NSDictionary *)record;
- (void)openSourceDetail:(NSDictionary *)record;
- (void)openAppDetail:(NSDictionary *)entry;
- (void)presentUnlockForRecord:(NSDictionary *)record;
- (void)presentTokenEditor;
- (void)presentLinkDownload;
- (void)presentLinkDownloadWithText:(NSString *)text;
@end

@interface LCNPSourcesViewController () <UITableViewDataSource, UITableViewDelegate,
    UITextFieldDelegate, UIDocumentPickerDelegate, UIImagePickerControllerDelegate,
    UINavigationControllerDelegate>
@property (nonatomic, strong) LCNPSBStore *store;
@property (nonatomic, assign) NSInteger page;
@property (nonatomic, strong) NSMutableArray<UIView *> *pageViews;
@property (nonatomic, strong) NSMutableArray<UITableView *> *tables;
@property (nonatomic, strong) NSMutableArray<NSArray *> *rowsByPage;
@property (nonatomic, strong) UIView *dockView;
@property (nonatomic, strong) NSMutableArray<UIButton *> *dockButtons;
@property (nonatomic, strong) UILabel *dockBadge;
@property (nonatomic, strong) UIImageView *wallpaperView;
@property (nonatomic, assign) BOOL editingSources;
@property (nonatomic, assign) BOOL selecting;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedKeys;
@property (nonatomic, copy) NSString *searchText;
@property (nonatomic, copy) NSString *sourceFilterID;
@property (nonatomic, assign) NSInteger revealLimit;
@property (nonatomic, assign) BOOL showUpToDate;
@property (nonatomic, assign) BOOL showIgnored;
@property (nonatomic, assign) BOOL clipboardDismissed;
@property (nonatomic, strong) UITextField *searchField;
@property (nonatomic, strong) UIScrollView *chipsScroll;
@property (nonatomic, strong) UIView *batchBar;
@property (nonatomic, strong) UILabel *batchLabel;
@property (nonatomic, strong) UILabel *tokenLabel;
@property (nonatomic, strong) UIButton *githubButton;
@property (nonatomic, strong) UIButton *editButton;
@property (nonatomic, strong) UIButton *selectButton;
@property (nonatomic, strong) NSMutableArray<UIButton *> *sortButtons;
@property (nonatomic, strong) NSMutableArray<UIButton *> *layoutButtons;
@property (nonatomic, strong) NSTimer *reloadTimer;
@property (nonatomic, assign) BOOL pickerForWallpaper;
- (LCNPSBCardView *)appCard:(NSDictionary *)entry
                      width:(CGFloat)width height:(CGFloat)height
                    compact:(BOOL)compact update:(BOOL)isUpdate;
- (void)handlePillTapForEntry:(NSDictionary *)entry;
- (void)showToast:(NSString *)text;
@end

@implementation LCNPSourcesViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    _store = [LCNPSBStore sharedStore];
    [_store loadIfNeeded];
    _page = 0;
    _selectedKeys = [NSMutableSet set];
    _searchText = @"";
    _revealLimit = 240;
    _pageViews = [NSMutableArray array];
    _tables = [NSMutableArray array];
    _rowsByPage = [@[@[], @[], @[], @[]] mutableCopy];
    _sortButtons = [NSMutableArray array];
    _layoutButtons = [NSMutableArray array];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    _wallpaperView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _wallpaperView.contentMode = UIViewContentModeScaleAspectFill;
    _wallpaperView.clipsToBounds = YES;
    [self.view addSubview:_wallpaperView];
    [self refreshWallpaper];
    NSArray<NSString *> *titles = @[@"软件源", @"软件", @"更新", @"下载"];
    for (NSInteger i = 0; i < 4; i++) {
        UIView *pageView = [self buildPage:i title:titles[i]];
        pageView.alpha = i == 0 ? 1.0 : 0.0;
        pageView.hidden = i != 0;
        [self.view addSubview:pageView];
        [_pageViews addObject:pageView];
    }
    [self buildDock];
    [self buildBatchBar];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(storeChanged)
            name:LCNPSBChangedNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(appDidBecomeActive)
            name:UIApplicationDidBecomeActiveNotification object:nil];
    [self reloadAll];
    [_store autoRefreshIfNeeded];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_reloadTimer invalidate];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
    self.navigationController.interactivePopGestureRecognizer.enabled = YES;
    [self refreshWallpaper];
    [_store refreshInstalled];
    [_store autoRefreshIfNeeded];
    [self reloadAll];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    BOOL popping = self.isMovingFromParentViewController;
    if (popping) {
        [self.navigationController setNavigationBarHidden:NO animated:animated];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _wallpaperView.frame = self.view.bounds;
    for (UIView *pageView in _pageViews) pageView.frame = self.view.bounds;
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    CGFloat dockWidth = MIN(width - 32.0, 420.0);
    CGFloat bottom = self.view.safeAreaInsets.bottom;
    _dockView.frame = CGRectMake((width - dockWidth) / 2.0,
                                 height - bottom - 24.0 - 64.0, dockWidth, 64.0);
    CGFloat itemWidth = dockWidth / 4.0;
    for (NSInteger i = 0; i < (NSInteger)_dockButtons.count; i++) {
        _dockButtons[i].frame = CGRectMake(i * itemWidth + 4.0, 6.0,
                                           itemWidth - 8.0, 52.0);
    }
    UIButton *updates = _dockButtons.count > 2 ? _dockButtons[2] : nil;
    if (updates != nil) {
        _dockBadge.frame = CGRectMake(CGRectGetMaxX(updates.frame) - 22.0,
                                      CGRectGetMinY(updates.frame) - 2.0, 20.0, 16.0);
    }
    _batchBar.frame = CGRectMake(16.0, CGRectGetMinY(_dockView.frame) - 62.0,
                                 width - 32.0, 52.0);
    [self layoutChips];
}

- (void)refreshWallpaper {
    NSData *data = [LCNPSettings customWallpaperData];
    _wallpaperView.image = data.length > 0 ? [UIImage imageWithData:data] : nil;
    _wallpaperView.hidden = _wallpaperView.image == nil;
}

- (void)appDidBecomeActive {
    [_store refreshInstalled];
    [_store autoRefreshIfNeeded];
    [_store checkPendingDispatches];
}

- (void)lcnp_refreshPage {
    [_store loadIfNeeded];
    [_store refreshInstalled];
    [self reloadAll];
}

- (void)refreshAllSourcesWithCompletion:
    (void (^)(BOOL, NSString *))completion {
    [_store loadIfNeeded];
    [_store refreshAllForce:YES completion:^{
        if (completion != nil) completion(YES, nil);
    }];
}

#pragma mark 页面骨架

- (UIButton *)glassCircleButton:(NSString *)symbol action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.backgroundColor = LCNPSBHasWallpaper()
        ? [UIColor colorWithWhite:1.0 alpha:0.55]
        : [UIColor secondarySystemGroupedBackgroundColor];
    button.layer.cornerRadius = 19.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    [button setImage:LCNPSBSymbol(symbol, 16.0, [UIColor labelColor])
            forState:UIControlStateNormal];
    if (action != NULL) {
        [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    }
    return button;
}

- (UIButton *)glassCapsuleButton:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.backgroundColor = LCNPSBHasWallpaper()
        ? [UIColor colorWithWhite:1.0 alpha:0.55]
        : [UIColor secondarySystemGroupedBackgroundColor];
    button.layer.cornerRadius = 19.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    if (action != NULL) {
        [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    }
    return button;
}

- (UIView *)buildPage:(NSInteger)page title:(NSString *)title {
    UIView *pageView = [[UIView alloc] initWithFrame:CGRectZero];
    pageView.backgroundColor = [UIColor clearColor];
    CGFloat top = 54.0;
    // 顶栏（固定 42 高，四页大标题基线对齐）
    UIButton *back = [self glassCircleButton:@"chevron.left"
                                      action:@selector(backToSettings)];
    back.frame = CGRectMake(16.0, top, 38.0, 38.0);
    [pageView addSubview:back];
    CGFloat titleY = top + 46.0;
    UILabel *titleLabel = LCNPSBLabel(title, 38.0, UIFontWeightBold,
                                      [UIColor labelColor]);
    titleLabel.frame = CGRectMake(20.0, titleY, 220.0, 46.0);
    [pageView addSubview:titleLabel];
    CGFloat extraY = titleY + 52.0;
    CGFloat tableY = extraY;
    if (page == 0) {
        _editButton = [self glassCapsuleButton:@"编辑" action:@selector(toggleEditSources)];
        _editButton.frame = CGRectMake(0, top, 64.0, 38.0);
        _editButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [pageView addSubview:_editButton];
        UIButton *plus = [self glassCircleButton:@"plus" action:NULL];
        plus.frame = CGRectMake(0, top, 38.0, 38.0);
        plus.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        plus.showsMenuAsPrimaryAction = YES;
        __weak typeof(self) weakSelf = self;
        plus.menu = [UIMenu menuWithTitle:@"" children:@[
            [UIAction actionWithTitle:@"添加软件源" image:LCNPSBSymbol(@"plus", 14, nil)
                           identifier:nil handler:^(__kindof UIAction *action) {
                [weakSelf presentAddSource];
            }],
            [UIAction actionWithTitle:@"导入已添加的源"
                                image:LCNPSBSymbol(@"square.and.arrow.down", 14, nil)
                           identifier:nil handler:^(__kindof UIAction *action) {
                [weakSelf importHostSources];
            }],
            [UIAction actionWithTitle:@"设置壁纸" image:LCNPSBSymbol(@"photo", 14, nil)
                           identifier:nil handler:^(__kindof UIAction *action) {
                [weakSelf pickWallpaper];
            }],
            [UIAction actionWithTitle:@"恢复默认壁纸"
                                image:LCNPSBSymbol(@"arrow.counterclockwise", 14, nil)
                           identifier:nil handler:^(__kindof UIAction *action) {
                [weakSelf clearWallpaper];
            }],
        ]];
        [pageView addSubview:plus];
        objc_setAssociatedObject(pageView, @"plusButton", plus,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (page == 1 || page == 2 || page == 3) {
        if (page == 1) {
            UIButton *sort = [self glassCapsuleButton:@"默认顺序"
                                               action:@selector(showSortMenu:)];
            sort.frame = CGRectMake(0, top, 96.0, 38.0);
            sort.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            [pageView addSubview:sort];
            [_sortButtons addObject:sort];
            _selectButton = [UIButton buttonWithType:UIButtonTypeCustom];
            [_selectButton setImage:LCNPSBSymbol(@"circle", 24.0,
                [UIColor secondaryLabelColor]) forState:UIControlStateNormal];
            _selectButton.frame = CGRectMake(0, titleY + 8.0, 36.0, 36.0);
            _selectButton.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            [_selectButton addTarget:self action:@selector(toggleSelecting)
                    forControlEvents:UIControlEventTouchUpInside];
            [pageView addSubview:_selectButton];
            // 搜索框 + 源筛选 chips
            UIView *searchBox = [[UIView alloc] initWithFrame:CGRectZero];
            searchBox.backgroundColor = LCNPSBCardColor(searchBox);
            searchBox.layer.cornerRadius = 14.0;
            searchBox.layer.cornerCurve = kCACornerCurveContinuous;
            searchBox.tag = 9001;
            [pageView addSubview:searchBox];
            UIImageView *magnifier = [[UIImageView alloc]
                initWithImage:LCNPSBSymbol(@"magnifyingglass", 15.0,
                                           [UIColor secondaryLabelColor])];
            magnifier.frame = CGRectMake(12.0, 14.0, 18.0, 18.0);
            [searchBox addSubview:magnifier];
            _searchField = [[UITextField alloc] initWithFrame:CGRectZero];
            _searchField.placeholder = @"搜索软件";
            _searchField.font = [UIFont systemFontOfSize:16.0];
            _searchField.clearButtonMode = UITextFieldViewModeWhileEditing;
            _searchField.returnKeyType = UIReturnKeySearch;
            _searchField.delegate = self;
            _searchField.tag = 9002;
            [_searchField addTarget:self action:@selector(searchChanged)
                   forControlEvents:UIControlEventEditingChanged];
            [searchBox addSubview:_searchField];
            _chipsScroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
            _chipsScroll.showsHorizontalScrollIndicator = NO;
            _chipsScroll.tag = 9003;
            [pageView addSubview:_chipsScroll];
            tableY = extraY + 46.0 + 8.0 + 42.0 + 6.0;
        }
        if (page == 2) {
            _githubButton = [self glassCapsuleButton:@"GitHub 更新"
                                               action:@selector(toggleGitHub)];
            _githubButton.frame = CGRectMake(62.0, top, 122.0, 38.0);
            [pageView addSubview:_githubButton];
            UIButton *tokenRow = [UIButton buttonWithType:UIButtonTypeCustom];
            tokenRow.tag = 9004;
            tokenRow.contentHorizontalAlignment =
                UIControlContentHorizontalAlignmentLeft;
            [tokenRow addTarget:self action:@selector(presentTokenEditor)
               forControlEvents:UIControlEventTouchUpInside];
            [pageView addSubview:tokenRow];
            _tokenLabel = LCNPSBLabel(@"", 13.0, UIFontWeightRegular,
                                      [UIColor secondaryLabelColor]);
            _tokenLabel.tag = 9005;
            [pageView addSubview:_tokenLabel];
            tableY = extraY + 30.0;
        }
        if (page == 3) {
            UIButton *importButton = LCNPSBBlueCapsule(@"导入安装", @"square.and.arrow.down");
            importButton.tag = 9006;
            [importButton addTarget:self action:@selector(importLocalFiles)
                   forControlEvents:UIControlEventTouchUpInside];
            [pageView addSubview:importButton];
            UIButton *linkButton = LCNPSBBlueCapsule(@"链接下载", @"link");
            linkButton.tag = 9007;
            [linkButton addTarget:self action:@selector(presentLinkDownload)
                 forControlEvents:UIControlEventTouchUpInside];
            [pageView addSubview:linkButton];
            UIButton *clearButton = [self glassCapsuleButton:@"清除已完成"
                                                      action:@selector(clearFinished)];
            clearButton.tag = 9008;
            [pageView addSubview:clearButton];
            tableY = extraY + 46.0;
        }
        UIButton *layout = [self glassCircleButton:@"square.grid.2x2"
                                            action:@selector(toggleLayout)];
        layout.frame = CGRectMake(0, top, 38.0, 38.0);
        layout.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [pageView addSubview:layout];
        [_layoutButtons addObject:layout];
    }
    UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero
                                                      style:UITableViewStylePlain];
    table.backgroundColor = [UIColor clearColor];
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.dataSource = self;
    table.delegate = self;
    table.tag = page;
    table.contentInset = UIEdgeInsetsMake(0, 0, 120.0, 0);
    table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(pullRefresh:)
      forControlEvents:UIControlEventValueChanged];
    table.refreshControl = refresh;
    table.frame = CGRectMake(0, tableY, 0, 0);
    table.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                             UIViewAutoresizingFlexibleHeight;
    [pageView addSubview:table];
    [_tables addObject:table];
    // 顶部按钮靠右定位（autoresizing 左边距配合初始 frame 在 layout 时修正）
    objc_setAssociatedObject(pageView, @"tableY", @(tableY),
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return pageView;
}

- (void)buildDock {
    _dockView = [[UIView alloc] initWithFrame:CGRectZero];
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    _dockView.backgroundColor = dark
        ? [UIColor colorWithWhite:0.16 alpha:0.82]
        : [UIColor colorWithWhite:1.0 alpha:0.82];
    _dockView.layer.cornerRadius = 32.0;
    _dockView.layer.cornerCurve = kCACornerCurveContinuous;
    _dockView.layer.borderWidth = 0.5;
    _dockView.layer.borderColor = [UIColor separatorColor].CGColor;
    _dockView.layer.shadowColor = [UIColor blackColor].CGColor;
    _dockView.layer.shadowOpacity = 0.14;
    _dockView.layer.shadowRadius = 16.0;
    _dockView.layer.shadowOffset = CGSizeMake(0, 6.0);
    [self.view addSubview:_dockView];
    NSArray<NSString *> *titles = @[@"软件源", @"软件", @"更新", @"下载"];
    NSArray<NSString *> *symbols = @[@"books.vertical", @"square.grid.3x3",
                                     @"arrow.up.circle", @"icloud.and.arrow.down"];
    _dockButtons = [NSMutableArray array];
    for (NSInteger i = 0; i < 4; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.tag = i;
        button.layer.cornerRadius = 26.0;
        button.layer.cornerCurve = kCACornerCurveContinuous;
        [button setTitle:titles[i] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
        [button setImage:LCNPSBSymbol(symbols[i], 20.0, nil)
                forState:UIControlStateNormal];
        button.imageEdgeInsets = UIEdgeInsetsMake(-14.0, 0, 0, -34.0);
        button.titleEdgeInsets = UIEdgeInsetsMake(22.0, -24.0, 0, 0);
        [button addTarget:self action:@selector(dockTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [_dockView addSubview:button];
        [_dockButtons addObject:button];
    }
    _dockBadge = LCNPSBLabel(@"", 10.0, UIFontWeightBold, [UIColor whiteColor]);
    _dockBadge.backgroundColor = [UIColor systemRedColor];
    _dockBadge.layer.cornerRadius = 8.0;
    _dockBadge.clipsToBounds = YES;
    _dockBadge.textAlignment = NSTextAlignmentCenter;
    _dockBadge.hidden = YES;
    [self.view addSubview:_dockBadge];
    [self refreshDock];
}

- (void)refreshDock {
    NSArray<NSString *> *symbols = @[@"books.vertical", @"square.grid.3x3",
                                     @"arrow.up.circle", @"icloud.and.arrow.down"];
    NSArray<NSString *> *filled = @[@"books.vertical.fill", @"square.grid.3x3.fill",
                                    @"arrow.up.circle.fill",
                                    @"icloud.and.arrow.down.fill"];
    for (NSInteger i = 0; i < (NSInteger)_dockButtons.count; i++) {
        UIButton *button = _dockButtons[i];
        BOOL selected = i == _page;
        button.backgroundColor = selected
            ? [UIColor colorWithWhite:0.12 alpha:1.0] : [UIColor clearColor];
        UIColor *color = selected ? [UIColor whiteColor] : [UIColor secondaryLabelColor];
        [button setTitleColor:color forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:11.0
            weight:selected ? UIFontWeightBold : UIFontWeightMedium];
        [button setImage:LCNPSBSymbol(selected ? filled[i] : symbols[i], 20.0, color)
                forState:UIControlStateNormal];
        button.tintColor = color;
    }
    NSInteger badge = [_store badgeUpdateCount];
    _dockBadge.hidden = badge <= 0;
    _dockBadge.text = badge > 99 ? @"99" : [NSString stringWithFormat:@"%ld", (long)badge];
}

- (void)dockTapped:(UIButton *)sender {
    NSInteger target = sender.tag;
    if (target == _page) {
        UITableView *table = _tables[_page];
        [table setContentOffset:CGPointMake(0, -table.adjustedContentInset.top)
                       animated:YES];
        return;
    }
    UIView *from = _pageViews[_page];
    UIView *to = _pageViews[target];
    _page = target;
    to.hidden = NO;
    to.alpha = 0.0;
    [UIView animateWithDuration:0.25 animations:^{
        from.alpha = 0.0;
        to.alpha = 1.0;
    } completion:^(BOOL finished) {
        from.hidden = YES;
    }];
    [self refreshDock];
    if (target == 1 || target == 2) [_store autoRefreshIfNeeded];
    [self reloadAll];
}

- (void)buildBatchBar {
    _batchBar = [[UIView alloc] initWithFrame:CGRectZero];
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    _batchBar.backgroundColor = dark
        ? [UIColor colorWithWhite:0.16 alpha:0.92]
        : [UIColor colorWithWhite:1.0 alpha:0.92];
    _batchBar.layer.cornerRadius = 26.0;
    _batchBar.layer.cornerCurve = kCACornerCurveContinuous;
    _batchBar.layer.borderWidth = 0.5;
    _batchBar.layer.borderColor = [UIColor separatorColor].CGColor;
    _batchBar.hidden = YES;
    UIButton *all = [UIButton buttonWithType:UIButtonTypeCustom];
    [all setTitle:@"全选" forState:UIControlStateNormal];
    [all setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    all.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightSemibold];
    all.frame = CGRectMake(8.0, 6.0, 56.0, 40.0);
    [all addTarget:self action:@selector(selectAllVisible)
  forControlEvents:UIControlEventTouchUpInside];
    [_batchBar addSubview:all];
    _batchLabel = LCNPSBLabel(@"已选 0 个", 15.0, UIFontWeightMedium,
                              [UIColor labelColor]);
    _batchLabel.textAlignment = NSTextAlignmentCenter;
    _batchLabel.frame = CGRectMake(70.0, 6.0, 120.0, 40.0);
    _batchLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [_batchBar addSubview:_batchLabel];
    UIButton *install = LCNPSBBlueCapsule(@"批量安装", nil);
    install.frame = CGRectMake(0, 7.0, 104.0, 38.0);
    install.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [install addTarget:self action:@selector(batchInstall)
      forControlEvents:UIControlEventTouchUpInside];
    [_batchBar addSubview:install];
    objc_setAssociatedObject(_batchBar, @"installButton", install,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self.view addSubview:_batchBar];
}

- (void)backToSettings {
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)layoutPages {
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    for (NSInteger i = 0; i < (NSInteger)_pageViews.count; i++) {
        UIView *pageView = _pageViews[i];
        CGFloat tableY = [objc_getAssociatedObject(pageView, @"tableY") doubleValue];
        UITableView *table = _tables[i];
        table.frame = CGRectMake(0, tableY, width, height - tableY);
    }
    if (_pageViews.count < 4) return;
    UIButton *plus = objc_getAssociatedObject(_pageViews[0], @"plusButton");
    plus.frame = CGRectMake(width - 16.0 - 38.0, 54.0, 38.0, 38.0);
    _editButton.frame = CGRectMake(width - 16.0 - 38.0 - 8.0 - 64.0, 54.0, 64.0, 38.0);
    for (UIButton *layout in _layoutButtons) {
        layout.frame = CGRectMake(width - 16.0 - 38.0, 54.0, 38.0, 38.0);
    }
    for (UIButton *sort in _sortButtons) {
        sort.frame = CGRectMake(width - 16.0 - 38.0 - 8.0 - 96.0, 54.0, 96.0, 38.0);
    }
    _selectButton.frame = CGRectMake(width - 16.0 - 36.0, 108.0, 36.0, 36.0);
    UIView *searchBox = [_pageViews[1] viewWithTag:9001];
    searchBox.frame = CGRectMake(16.0, 152.0, width - 32.0, 46.0);
    _searchField.frame = CGRectMake(38.0, 0, width - 32.0 - 48.0, 46.0);
    _chipsScroll.frame = CGRectMake(0, 206.0, width, 42.0);
    UIButton *tokenRow = [_pageViews[2] viewWithTag:9004];
    tokenRow.frame = CGRectMake(20.0, 152.0, width - 40.0, 26.0);
    _tokenLabel.frame = CGRectMake(20.0, 152.0, width - 40.0, 26.0);
    UIButton *importButton = [_pageViews[3] viewWithTag:9006];
    importButton.frame = CGRectMake(16.0, 152.0, 112.0, 38.0);
    UIButton *linkButton = [_pageViews[3] viewWithTag:9007];
    linkButton.frame = CGRectMake(136.0, 152.0, 112.0, 38.0);
    UIButton *clearButton = [_pageViews[3] viewWithTag:9008];
    clearButton.frame = CGRectMake(width - 16.0 - 104.0, 152.0, 104.0, 38.0);
    UIButton *batchInstall = objc_getAssociatedObject(_batchBar, @"installButton");
    batchInstall.frame = CGRectMake(_batchBar.bounds.size.width - 112.0, 7.0, 104.0, 38.0);
    _batchLabel.frame = CGRectMake(70.0, 6.0,
                                   _batchBar.bounds.size.width - 190.0, 40.0);
}

- (void)layoutChips {
    [self layoutPages];
}

#pragma mark 数据刷新与行构建

- (void)storeChanged {
    if (_reloadTimer != nil) return;
    _reloadTimer = [NSTimer scheduledTimerWithTimeInterval:0.25
                                                    target:self
                                                  selector:@selector(reloadTimerFired)
                                                  userInfo:nil repeats:NO];
}

- (void)reloadTimerFired {
    _reloadTimer = nil;
    [self reloadAll];
}

- (NSArray<NSDictionary *> *)groupedRows:(NSArray<NSDictionary *> *)entries
                                     kind:(NSString *)kind {
    NSMutableArray *rows = [NSMutableArray array];
    if ([_store layoutMode] == 1) {
        for (NSUInteger i = 0; i < entries.count; i += 2) {
            NSUInteger length = MIN((NSUInteger)2, entries.count - i);
            [rows addObject:@{@"kind": kind,
                              @"entries": [entries subarrayWithRange:
                                  NSMakeRange(i, length)]}];
        }
    } else {
        for (NSDictionary *entry in entries) {
            [rows addObject:@{@"kind": kind, @"entries": @[entry]}];
        }
    }
    return rows;
}

- (void)reloadAll {
    if (_tables.count < 4) return;
    // 软件源页
    NSMutableArray *sourceRows = [NSMutableArray array];
    if (_store.globalError.length > 0) {
        [sourceRows addObject:@{@"kind": @"banner", @"text": _store.globalError,
                                @"icon": @"exclamationmark.triangle.fill",
                                @"color": [UIColor systemRedColor]}];
    }
    if (_store.records.count == 0) {
        [sourceRows addObject:@{@"kind": @"empty", @"icon": @"books.vertical",
                                @"title": @"还没有软件源",
                                @"message": @"点右上角 + 添加一个 AltSource 源地址"}];
    } else {
        for (NSDictionary *record in _store.records) {
            [sourceRows addObject:@{@"kind": @"source", @"record": record}];
        }
        [sourceRows addObject:@{@"kind": @"footer",
            @"text": _editingSources
                ? @"拖动右侧手柄调整顺序 · 点「完成」保存"
                : @"点按源查看软件 · 开关可暂停使用该源 · 长按更多操作"}];
    }
    _rowsByPage[0] = sourceRows;
    // 软件页
    NSMutableArray *appRows = [NSMutableArray array];
    NSInteger refreshing = 0;
    for (NSDictionary *record in _store.records) {
        if ([_store.refreshing containsObject:record[@"id"]]) refreshing++;
    }
    if (refreshing > 0) {
        [appRows addObject:@{@"kind": @"banner",
            @"text": [NSString stringWithFormat:@"正在刷新 %ld 个软件源…", (long)refreshing],
            @"icon": @"arrow.triangle.2.circlepath",
            @"color": [UIColor systemBlueColor]}];
    }
    NSArray<NSDictionary *> *visible = [self visibleAppEntries];
    if (visible.count == 0) {
        NSString *message = @"添加软件源后，这里会汇总全部软件";
        if (_searchText.length > 0) {
            message = [NSString stringWithFormat:@"没有找到“%@”", _searchText];
        } else if (_sourceFilterID.length > 0) {
            message = @"这个源里暂时没有软件";
        }
        [appRows addObject:@{@"kind": @"empty", @"icon": @"square.grid.3x3",
                             @"title": @"没有软件", @"message": message}];
    } else {
        NSArray<NSDictionary *> *limited = visible.count > (NSUInteger)_revealLimit
            ? [visible subarrayWithRange:NSMakeRange(0, _revealLimit)] : visible;
        [appRows addObjectsFromArray:[self groupedRows:limited kind:@"app"]];
        if (visible.count > (NSUInteger)_revealLimit) {
            [appRows addObject:@{@"kind": @"more",
                @"text": [NSString stringWithFormat:@"显示更多（还剩 %lu 个）",
                    (unsigned long)(visible.count - _revealLimit)]}];
        }
    }
    _rowsByPage[1] = appRows;
    // 更新页
    NSMutableArray *updateRows = [NSMutableArray array];
    if (_store.githubStatusText.length > 0) {
        [updateRows addObject:@{@"kind": @"banner", @"text": _store.githubStatusText,
                                @"icon": @"arrow.triangle.2.circlepath",
                                @"color": [UIColor systemBlueColor]}];
    }
    if (refreshing > 0) {
        [updateRows addObject:@{@"kind": @"banner",
            @"text": [NSString stringWithFormat:@"正在刷新 %ld 个软件源…", (long)refreshing],
            @"icon": @"arrow.triangle.2.circlepath",
            @"color": [UIColor systemBlueColor]}];
    }
    NSArray<NSDictionary *> *updates = [_store visibleUpdates];
    NSArray<NSDictionary *> *upToDate = [_store upToDateEntries];
    NSArray<NSDictionary *> *ignored = [_store ignoredEntries];
    if (updates.count == 0) {
        [updateRows addObject:@{@"kind": @"empty", @"icon": @"checkmark.circle",
                                @"title": @"已是最新",
                                @"message": @"容器里已安装的软件没有可用更新"}];
    } else {
        [updateRows addObject:@{@"kind": @"allUpdate",
                                @"count": @(updates.count)}];
        [updateRows addObjectsFromArray:[self groupedRows:updates kind:@"update"]];
    }
    if (upToDate.count > 0) {
        [updateRows addObject:@{@"kind": @"disclosure",
            @"text": [NSString stringWithFormat:@"已是最新（%lu）",
                (unsigned long)upToDate.count],
            @"expanded": @(_showUpToDate), @"which": @"uptodate"}];
        if (_showUpToDate) {
            [updateRows addObjectsFromArray:[self groupedRows:upToDate kind:@"app"]];
        }
    }
    if (ignored.count > 0) {
        [updateRows addObject:@{@"kind": @"disclosure",
            @"text": [NSString stringWithFormat:@"已忽略（%lu）",
                (unsigned long)ignored.count],
            @"expanded": @(_showIgnored), @"which": @"ignored"}];
        if (_showIgnored) {
            [updateRows addObjectsFromArray:[self groupedRows:ignored kind:@"ignored"]];
        }
    }
    _rowsByPage[2] = updateRows;
    // 下载页
    NSMutableArray *downloadRows = [NSMutableArray array];
    if (!_clipboardDismissed && [self clipboardHasProbableLink]) {
        [downloadRows addObject:@{@"kind": @"clipboard"}];
    }
    NSDictionary *batch = [self batchSummary];
    if (batch != nil) [downloadRows addObject:@{@"kind": @"batch", @"batch": batch}];
    NSArray<NSDictionary *> *jobs = [LCNPSBDownloadEngine sharedEngine].jobs;
    NSMutableArray *active = [NSMutableArray array];
    NSMutableArray *failed = [NSMutableArray array];
    NSMutableArray *completed = [NSMutableArray array];
    for (NSDictionary *job in jobs) {
        NSString *state = job[@"state"];
        if ([state isEqualToString:@"failed"]) [failed addObject:job];
        else if ([state isEqualToString:@"completed"]) [completed addObject:job];
        else [active addObject:job];
    }
    if (jobs.count == 0) {
        [downloadRows addObject:@{@"kind": @"empty",
            @"icon": @"icloud.and.arrow.down", @"title": @"暂无下载",
            @"message": @"在软件页点安装，或点上方「链接下载」粘贴 IPA 链接"}];
    } else {
        if (active.count > 0) {
            [downloadRows addObject:@{@"kind": @"section", @"text": @"进行中"}];
            [downloadRows addObjectsFromArray:[self groupedRows:active kind:@"download"]];
        }
        if (failed.count > 0) {
            [downloadRows addObject:@{@"kind": @"section", @"text": @"失败"}];
            [downloadRows addObjectsFromArray:[self groupedRows:failed kind:@"download"]];
        }
        if (completed.count > 0) {
            [downloadRows addObject:@{@"kind": @"section", @"text": @"已完成"}];
            [downloadRows addObjectsFromArray:[self groupedRows:completed kind:@"download"]];
        }
    }
    _rowsByPage[3] = downloadRows;
    for (UITableView *table in _tables) [table reloadData];
    [self refreshHeaderState];
    [self refreshDock];
    [self rebuildChips];
    UIButton *clearButton = [_pageViews[3] viewWithTag:9008];
    clearButton.hidden = completed.count == 0;
}

- (void)refreshHeaderState {
    [_editButton setTitle:_editingSources ? @"完成" : @"编辑"
                 forState:UIControlStateNormal];
    NSString *sortTitle = [_store sortMode] == 1 ? @"最新发布" : @"默认顺序";
    for (UIButton *sort in _sortButtons) {
        [sort setTitle:sortTitle forState:UIControlStateNormal];
    }
    NSString *layoutSymbol = [_store layoutMode] == 1
        ? @"rectangle.grid.1x2" : @"square.grid.2x2";
    for (UIButton *layout in _layoutButtons) {
        [layout setImage:LCNPSBSymbol(layoutSymbol, 16.0, [UIColor labelColor])
                forState:UIControlStateNormal];
    }
    [_selectButton setImage:LCNPSBSymbol(
        _selecting ? @"checkmark.circle.fill" : @"circle", 24.0,
        _selecting ? [UIColor systemBlueColor] : [UIColor secondaryLabelColor])
                   forState:UIControlStateNormal];
    BOOL githubOn = [_store githubUpdatesEnabled];
    _githubButton.backgroundColor = githubOn
        ? [UIColor systemGreenColor]
        : (LCNPSBHasWallpaper() ? [UIColor colorWithWhite:1.0 alpha:0.55]
                                : [UIColor secondarySystemGroupedBackgroundColor]);
    [_githubButton setTitleColor:githubOn ? [UIColor whiteColor] : [UIColor labelColor]
                        forState:UIControlStateNormal];
    _tokenLabel.text = LCNPSBGitHubToken().length > 0
        ? @"Token 已设置 ••••（点按修改）"
        : @"Token 未设置（可选，点按设置）";
    _batchBar.hidden = !(_selecting && _page == 1);
    _batchLabel.text = [NSString stringWithFormat:@"已选 %lu 个",
        (unsigned long)_selectedKeys.count];
}

- (NSArray<NSDictionary *> *)visibleAppEntries {
    NSArray<NSDictionary *> *catalog = [_store catalogEntries];
    NSMutableArray *visible = [NSMutableArray array];
    NSString *query = [_searchText lowercaseString];
    for (NSDictionary *entry in catalog) {
        if (_sourceFilterID.length > 0) {
            BOOL inSource = NO;
            for (NSDictionary *member in [_store membersForEntry:entry]) {
                if ([member[@"sourceID"] isEqualToString:_sourceFilterID]) {
                    inSource = YES;
                    break;
                }
            }
            if (!inSource) continue;
        }
        if (query.length > 0) {
            NSDictionary *app = entry[@"app"];
            NSString *haystack = [[NSString stringWithFormat:@"%@ %@ %@ %@",
                app[@"name"] ?: @"", app[@"bundleIdentifier"] ?: @"",
                app[@"developerName"] ?: @"", app[@"subtitle"] ?: @""]
                lowercaseString];
            if (![haystack containsString:query]) continue;
        }
        [visible addObject:entry];
    }
    return visible;
}

- (void)rebuildChips {
    if (_chipsScroll == nil) return;
    for (UIView *subview in [_chipsScroll.subviews copy]) {
        [subview removeFromSuperview];
    }
    NSMutableArray<NSDictionary *> *chips = [NSMutableArray array];
    [chips addObject:@{@"id": @"", @"name": @"全部"}];
    for (NSDictionary *record in _store.records) {
        if (!LCNPSBBool(record[@"enabled"], YES)) continue;
        [chips addObject:@{@"id": record[@"id"],
                           @"name": [_store sourceNameForRecord:record]}];
    }
    CGFloat x = 16.0;
    for (NSDictionary *chip in chips) {
        BOOL selected = [_sourceFilterID ?: @"" isEqualToString:chip[@"id"]];
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        [button setTitle:chip[@"name"] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:14.0
            weight:selected ? UIFontWeightBold : UIFontWeightMedium];
        [button setTitleColor:selected ? [UIColor whiteColor] : [UIColor labelColor]
                     forState:UIControlStateNormal];
        button.backgroundColor = selected
            ? [UIColor colorWithWhite:0.12 alpha:1.0]
            : (LCNPSBHasWallpaper() ? [UIColor colorWithWhite:1.0 alpha:0.55]
                                    : [UIColor secondarySystemGroupedBackgroundColor]);
        button.layer.cornerRadius = 21.0;
        button.layer.cornerCurve = kCACornerCurveContinuous;
        CGSize size = [chip[@"name"] sizeWithAttributes:
            @{NSFontAttributeName: button.titleLabel.font}];
        CGFloat chipWidth = MIN(220.0, size.width + 30.0);
        button.frame = CGRectMake(x, 0, chipWidth, 42.0);
        objc_setAssociatedObject(button, @"chipID", chip[@"id"],
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [button addTarget:self action:@selector(chipTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [_chipsScroll addSubview:button];
        x += chipWidth + 8.0;
    }
    _chipsScroll.contentSize = CGSizeMake(x + 8.0, 42.0);
}

- (void)chipTapped:(UIButton *)sender {
    _sourceFilterID = objc_getAssociatedObject(sender, @"chipID");
    _revealLimit = 240;
    [self reloadAll];
}

- (BOOL)clipboardHasProbableLink {
    if (![UIPasteboard generalPasteboard].hasURLs &&
        ![UIPasteboard generalPasteboard].hasStrings) return NO;
    // 只看类型不读内容，点「查看」才真正读剪贴板（照 SourceBox 隐私口径）。
    return [UIPasteboard generalPasteboard].hasURLs;
}

- (NSDictionary *)batchSummary {
    NSMutableDictionary<NSString *, NSMutableArray *> *batches =
        [NSMutableDictionary dictionary];
    for (NSDictionary *job in [LCNPSBDownloadEngine sharedEngine].jobs) {
        NSString *batchID = job[@"batchID"];
        if (batchID.length == 0) continue;
        if (batches[batchID] == nil) batches[batchID] = [NSMutableArray array];
        [batches[batchID] addObject:job];
    }
    for (NSString *batchID in batches) {
        NSArray *jobs = batches[batchID];
        NSInteger done = 0, failedCount = 0;
        for (NSDictionary *job in jobs) {
            if ([job[@"state"] isEqualToString:@"completed"]) done++;
            if ([job[@"state"] isEqualToString:@"failed"]) failedCount++;
        }
        if (done + failedCount < (NSInteger)jobs.count) {
            return @{@"done": @(done), @"total": @(jobs.count),
                     @"failed": @(failedCount)};
        }
    }
    return nil;
}

#pragma mark 表格

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return [_rowsByPage[tableView.tag] count];
}

- (CGFloat)tableView:(UITableView *)tableView
heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = _rowsByPage[tableView.tag][indexPath.row];
    NSString *kind = row[@"kind"];
    BOOL grid = [_store layoutMode] == 1;
    if ([kind isEqualToString:@"source"]) return 106.0;
    if ([kind isEqualToString:@"app"]) return grid ? 112.0 : 88.0;
    if ([kind isEqualToString:@"update"]) return grid ? 126.0 : 104.0;
    if ([kind isEqualToString:@"ignored"]) return grid ? 112.0 : 88.0;
    if ([kind isEqualToString:@"download"]) return grid ? 126.0 : 100.0;
    if ([kind isEqualToString:@"empty"]) return 240.0;
    if ([kind isEqualToString:@"banner"]) return 52.0;
    if ([kind isEqualToString:@"clipboard"]) return 64.0;
    if ([kind isEqualToString:@"batch"]) return 64.0;
    if ([kind isEqualToString:@"allUpdate"]) return 64.0;
    if ([kind isEqualToString:@"disclosure"]) return 52.0;
    if ([kind isEqualToString:@"section"]) return 38.0;
    if ([kind isEqualToString:@"more"]) return 52.0;
    if ([kind isEqualToString:@"footer"]) return 44.0;
    return 60.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"LCNPSBCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
        cell.backgroundColor = [UIColor clearColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    for (UIView *subview in [cell.contentView.subviews copy]) {
        [subview removeFromSuperview];
    }
    NSDictionary *row = _rowsByPage[tableView.tag][indexPath.row];
    CGFloat width = tableView.bounds.size.width;
    CGFloat height = [self tableView:tableView heightForRowAtIndexPath:indexPath];
    [self buildRow:row inView:cell.contentView width:width height:height];
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = _rowsByPage[tableView.tag][indexPath.row];
    NSString *kind = row[@"kind"];
    if ([kind isEqualToString:@"disclosure"]) {
        if ([row[@"which"] isEqualToString:@"uptodate"]) _showUpToDate = !_showUpToDate;
        else _showIgnored = !_showIgnored;
        [self reloadAll];
    } else if ([kind isEqualToString:@"more"]) {
        _revealLimit += 240;
        [self reloadAll];
    } else if ([kind isEqualToString:@"allUpdate"]) {
        [self updateAll];
    }
}

- (BOOL)tableView:(UITableView *)tableView
canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView.tag != 0 || !_editingSources) return NO;
    return [_rowsByPage[0][indexPath.row][@"kind"] isEqualToString:@"source"];
}

- (BOOL)tableView:(UITableView *)tableView
canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self tableView:tableView canEditRowAtIndexPath:indexPath];
}

- (void)tableView:(UITableView *)tableView
commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle != UITableViewCellEditingStyleDelete) return;
    NSDictionary *record = _rowsByPage[0][indexPath.row][@"record"];
    [self confirmDeleteRecord:record];
}

- (void)tableView:(UITableView *)tableView
moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath
      toIndexPath:(NSIndexPath *)destinationIndexPath {
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    for (NSDictionary *record in _store.records) [ids addObject:record[@"id"]];
    NSInteger from = sourceIndexPath.row;
    NSInteger to = destinationIndexPath.row;
    if (from < 0 || from >= (NSInteger)ids.count) return;
    NSString *moved = ids[from];
    [ids removeObjectAtIndex:from];
    to = MAX(0, MIN(to, (NSInteger)ids.count));
    [ids insertObject:moved atIndex:to];
    [_store applyRecordOrder:ids];
}

- (void)buildRow:(NSDictionary *)row
          inView:(UIView *)container
           width:(CGFloat)width
          height:(CGFloat)height {
    NSString *kind = row[@"kind"];
    if ([kind isEqualToString:@"empty"]) {
        UIImageView *icon = [[UIImageView alloc]
            initWithImage:LCNPSBSymbol(row[@"icon"], 44.0,
                                       [UIColor tertiaryLabelColor])];
        icon.frame = CGRectMake((width - 52.0) / 2.0, 52.0, 52.0, 52.0);
        icon.contentMode = UIViewContentModeCenter;
        [container addSubview:icon];
        UILabel *title = LCNPSBLabel(row[@"title"], 19.0, UIFontWeightSemibold,
                                     [UIColor labelColor]);
        title.textAlignment = NSTextAlignmentCenter;
        title.frame = CGRectMake(24.0, 116.0, width - 48.0, 26.0);
        [container addSubview:title];
        UILabel *message = LCNPSBLabel(row[@"message"], 14.0, UIFontWeightRegular,
                                       [UIColor secondaryLabelColor]);
        message.textAlignment = NSTextAlignmentCenter;
        message.numberOfLines = 2;
        message.frame = CGRectMake(32.0, 146.0, width - 64.0, 40.0);
        [container addSubview:message];
        return;
    }
    if ([kind isEqualToString:@"banner"]) {
        UIView *banner = [[UIView alloc]
            initWithFrame:CGRectMake(16.0, 4.0, width - 32.0, height - 8.0)];
        banner.backgroundColor = LCNPSBCardColor(banner);
        banner.layer.cornerRadius = 16.0;
        banner.layer.cornerCurve = kCACornerCurveContinuous;
        UIImageView *icon = [[UIImageView alloc]
            initWithImage:LCNPSBSymbol(row[@"icon"], 16.0, row[@"color"])];
        icon.frame = CGRectMake(14.0, (height - 8.0 - 20.0) / 2.0, 20.0, 20.0);
        [banner addSubview:icon];
        UILabel *label = LCNPSBLabel(row[@"text"], 14.0, UIFontWeightMedium,
                                     [UIColor labelColor]);
        label.numberOfLines = 2;
        label.frame = CGRectMake(42.0, 4.0, width - 32.0 - 54.0, height - 16.0);
        [banner addSubview:label];
        [container addSubview:banner];
        return;
    }
    if ([kind isEqualToString:@"footer"]) {
        UILabel *label = LCNPSBLabel(row[@"text"], 12.5, UIFontWeightRegular,
                                     [UIColor secondaryLabelColor]);
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 2;
        label.frame = CGRectMake(24.0, 6.0, width - 48.0, height - 12.0);
        [container addSubview:label];
        return;
    }
    if ([kind isEqualToString:@"section"]) {
        UILabel *label = LCNPSBLabel(row[@"text"], 17.0, UIFontWeightBold,
                                     [UIColor labelColor]);
        label.frame = CGRectMake(20.0, 8.0, width - 40.0, 24.0);
        [container addSubview:label];
        return;
    }
    if ([kind isEqualToString:@"disclosure"] || [kind isEqualToString:@"more"]) {
        UIView *card = [[UIView alloc]
            initWithFrame:CGRectMake(16.0, 4.0, width - 32.0, height - 8.0)];
        LCNPSBStyleCard(card);
        UILabel *label = LCNPSBLabel(row[@"text"], 15.0, UIFontWeightSemibold,
                                     [UIColor labelColor]);
        label.frame = CGRectMake(16.0, 0, width - 90.0, height - 8.0);
        [card addSubview:label];
        if ([kind isEqualToString:@"disclosure"]) {
            UIImageView *chevron = [[UIImageView alloc] initWithImage:
                LCNPSBSymbol(LCNPSBBool(row[@"expanded"], NO)
                    ? @"chevron.down" : @"chevron.right", 13.0,
                    [UIColor tertiaryLabelColor])];
            chevron.frame = CGRectMake(width - 32.0 - 32.0,
                                       (height - 8.0 - 18.0) / 2.0, 18.0, 18.0);
            [card addSubview:chevron];
        }
        [container addSubview:card];
        return;
    }
    if ([kind isEqualToString:@"allUpdate"]) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        button.backgroundColor = [UIColor systemBlueColor];
        button.layer.cornerRadius = 18.0;
        button.layer.cornerCurve = kCACornerCurveContinuous;
        [button setTitle:[NSString stringWithFormat:@"全部更新（%@）", row[@"count"]]
                forState:UIControlStateNormal];
        [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
        button.frame = CGRectMake(16.0, 6.0, width - 32.0, height - 12.0);
        [button addTarget:self action:@selector(updateAll)
         forControlEvents:UIControlEventTouchUpInside];
        [container addSubview:button];
        return;
    }
    if ([kind isEqualToString:@"clipboard"]) {
        UIView *card = [[UIView alloc]
            initWithFrame:CGRectMake(16.0, 4.0, width - 32.0, height - 8.0)];
        LCNPSBStyleCard(card);
        UILabel *label = LCNPSBLabel(@"剪贴板里可能有下载链接", 15.0,
                                     UIFontWeightSemibold, [UIColor labelColor]);
        label.frame = CGRectMake(16.0, 0, width - 180.0, height - 8.0);
        [card addSubview:label];
        UIButton *view = LCNPSBBlueCapsule(@"查看", nil);
        view.frame = CGRectMake(width - 32.0 - 112.0, (height - 8.0 - 34.0) / 2.0,
                                64.0, 34.0);
        [view addTarget:self action:@selector(viewClipboardLink)
       forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:view];
        UIButton *dismiss = [UIButton buttonWithType:UIButtonTypeCustom];
        [dismiss setImage:LCNPSBSymbol(@"xmark", 12.0, [UIColor secondaryLabelColor])
                 forState:UIControlStateNormal];
        dismiss.frame = CGRectMake(width - 32.0 - 40.0, (height - 8.0 - 34.0) / 2.0,
                                   34.0, 34.0);
        [dismiss addTarget:self action:@selector(dismissClipboard)
          forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:dismiss];
        [container addSubview:card];
        return;
    }
    if ([kind isEqualToString:@"batch"]) {
        NSDictionary *batch = row[@"batch"];
        UIView *card = [[UIView alloc]
            initWithFrame:CGRectMake(16.0, 4.0, width - 32.0, height - 8.0)];
        LCNPSBStyleCard(card);
        NSString *text = [NSString stringWithFormat:@"批量安装：已完成 %@/%@",
            batch[@"done"], batch[@"total"]];
        if ([batch[@"failed"] integerValue] > 0) {
            text = [text stringByAppendingFormat:@" · 失败 %@ 个", batch[@"failed"]];
        }
        UILabel *label = LCNPSBLabel(text, 14.0, UIFontWeightSemibold,
                                     [UIColor labelColor]);
        label.frame = CGRectMake(16.0, 8.0, width - 64.0, 22.0);
        [card addSubview:label];
        UIProgressView *progress = [[UIProgressView alloc]
            initWithProgressViewStyle:UIProgressViewStyleDefault];
        progress.progress = [batch[@"total"] floatValue] > 0
            ? [batch[@"done"] floatValue] / [batch[@"total"] floatValue] : 0;
        progress.frame = CGRectMake(16.0, height - 24.0, width - 64.0, 4.0);
        [card addSubview:progress];
        [container addSubview:card];
        return;
    }
    if ([kind isEqualToString:@"source"]) {
        LCNPSBCardView *card = [self sourceCard:row[@"record"]
                                          width:width - 36.0 height:96.0];
        card.frame = CGRectMake(18.0, 5.0, width - 36.0, 96.0);
        [container addSubview:card];
        return;
    }
    NSArray *entries = row[@"entries"];
    BOOL grid = entries.count > 1 || [_store layoutMode] == 1;
    CGFloat cardWidth = grid ? (width - 32.0 - 10.0) / 2.0 : width - 32.0;
    for (NSUInteger i = 0; i < entries.count; i++) {
        CGFloat x = 16.0 + i * (cardWidth + 10.0);
        LCNPSBCardView *card = nil;
        if ([kind isEqualToString:@"app"]) {
            card = [self appCard:entries[i] width:cardWidth
                          height:height - 8.0 compact:grid update:NO];
        } else if ([kind isEqualToString:@"update"]) {
            card = [self appCard:entries[i] width:cardWidth
                          height:height - 8.0 compact:grid update:YES];
        } else if ([kind isEqualToString:@"ignored"]) {
            card = [self ignoredCard:entries[i] width:cardWidth
                              height:height - 8.0 compact:grid];
        } else if ([kind isEqualToString:@"download"]) {
            card = [self downloadCard:entries[i] width:cardWidth
                               height:height - 8.0 compact:grid];
        }
        if (card != nil) {
            card.frame = CGRectMake(x, 4.0, cardWidth, height - 8.0);
            [container addSubview:card];
        }
    }
}

#pragma mark 卡片

- (NSString *)sourceStatusText:(NSDictionary *)record {
    NSString *recordID = record[@"id"];
    if ([_store.refreshing containsObject:recordID]) {
        NSNumber *progress = _store.refreshProgress[recordID];
        if (progress != nil && progress.doubleValue > 0) {
            return [NSString stringWithFormat:@"正在刷新 %ld%%",
                (long)llround(progress.doubleValue * 100)];
        }
        return @"正在刷新…";
    }
    if (LCNPSBString(record[@"lastError"]).length > 0) {
        return [NSString stringWithFormat:@"刷新失败 · %@", record[@"lastError"]];
    }
    NSInteger locked = [_store lockedCountForRecord:record];
    NSInteger filtered = [_store filteredCountForRecord:record];
    NSMutableArray *parts = [NSMutableArray array];
    NSTimeInterval fetched = [record[@"lastFetchedAt"] doubleValue];
    if (fetched > 0) {
        [parts addObject:[NSString stringWithFormat:@"%@更新",
            LCNPSBRelativeDate([NSDate dateWithTimeIntervalSince1970:fetched])]];
    } else {
        [parts addObject:@"尚未刷新"];
    }
    if (locked > 0) [parts addObject:[NSString stringWithFormat:@"%ld 个待解锁", (long)locked]];
    if (filtered > 0) [parts addObject:[NSString stringWithFormat:@"已过滤 %ld 个", (long)filtered]];
    return [parts componentsJoinedByString:@" · "];
}

- (LCNPSBCardView *)sourceCard:(NSDictionary *)record
                         width:(CGFloat)width height:(CGFloat)height {
    LCNPSBCardView *card = [[LCNPSBCardView alloc]
        initWithFrame:CGRectMake(0, 0, width, height)];
    NSDictionary *payload = _store.payloads[record[@"id"]];
    UIColor *tint = LCNPSBColorFromHex(payload[@"tintColor"] ?:
        _store.metadata[record[@"id"]][@"tintColor"]);
    BOOL enabled = LCNPSBBool(record[@"enabled"], YES);
    card.backgroundColor = [tint colorWithAlphaComponent:
        LCNPSBHasWallpaper() ? 0.42 : 0.16];
    card.layer.cornerRadius = 28.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.alpha = enabled ? 1.0 : 0.55;
    LCNPSBIconView *icon = [[LCNPSBIconView alloc]
        initWithFrame:CGRectMake(16.0, (height - 56.0) / 2.0, 56.0, 56.0)];
    icon.layer.cornerRadius = 28.0;
    [icon configureWithURLString:payload[@"iconURL"] ?:
            _store.metadata[record[@"id"]][@"iconURL"]
                            name:[_store sourceNameForRecord:record]
                            tint:tint localPath:nil];
    [card addSubview:icon];
    CGFloat textX = 86.0;
    CGFloat textWidth = width - textX - 92.0;
    UILabel *name = LCNPSBLabel([_store sourceNameForRecord:record], 19.0,
                                UIFontWeightSemibold, [UIColor labelColor]);
    name.frame = CGRectMake(textX, 16.0, textWidth, 24.0);
    [card addSubview:name];
    UILabel *status = LCNPSBLabel([self sourceStatusText:record], 13.0,
                                  UIFontWeightRegular, [UIColor secondaryLabelColor]);
    status.frame = CGRectMake(textX, 42.0, textWidth, 18.0);
    [card addSubview:status];
    UILabel *url = LCNPSBLabel(record[@"urlString"], 11.0, UIFontWeightRegular,
                               [UIColor tertiaryLabelColor]);
    url.frame = CGRectMake(textX, 62.0, textWidth, 16.0);
    [card addSubview:url];
    NSNumber *count = [_store appCountForRecord:record];
    UILabel *countLabel = LCNPSBLabel(
        count != nil ? [NSString stringWithFormat:@"%@ 个软件", count] : @"—",
        12.0, UIFontWeightSemibold, [UIColor labelColor]);
    countLabel.textAlignment = NSTextAlignmentCenter;
    countLabel.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.55];
    countLabel.layer.cornerRadius = 12.0;
    countLabel.clipsToBounds = YES;
    countLabel.frame = CGRectMake(width - 86.0, 14.0, 70.0, 24.0);
    [card addSubview:countLabel];
    UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
    toggle.on = enabled;
    toggle.transform = CGAffineTransformMakeScale(0.78, 0.78);
    toggle.frame = CGRectMake(width - 70.0, 48.0, 51.0, 31.0);
    objc_setAssociatedObject(toggle, @"recordID", record[@"id"],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [toggle addTarget:self action:@selector(sourceToggleChanged:)
     forControlEvents:UIControlEventValueChanged];
    [card addSubview:toggle];
    __weak typeof(self) weakSelf = self;
    card.onTap = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf.editingSources) return;
        if (!LCNPSBBool(record[@"enabled"], YES)) {
            [strongSelf showToast:@"这个源已暂停，先打开开关"];
            return;
        }
        [strongSelf openSourceDetail:record];
    };
    card.menuProvider = ^UIMenu *{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        NSMutableArray *children = [NSMutableArray array];
        [children addObject:[UIAction actionWithTitle:@"复制地址"
            image:LCNPSBSymbol(@"doc.on.doc", 14, nil) identifier:nil
            handler:^(__kindof UIAction *action) {
                [UIPasteboard generalPasteboard].string = record[@"urlString"];
                [strongSelf showToast:@"已复制源地址"];
            }]];
        [children addObject:[UIAction actionWithTitle:@"编辑"
            image:LCNPSBSymbol(@"pencil", 14, nil) identifier:nil
            handler:^(__kindof UIAction *action) {
                [strongSelf presentEditSource:record];
            }]];
        [children addObject:[UIAction actionWithTitle:@"刷新"
            image:LCNPSBSymbol(@"arrow.clockwise", 14, nil) identifier:nil
            handler:^(__kindof UIAction *action) {
                [strongSelf.store refreshRecord:record force:YES completion:nil];
            }]];
        if (LCNPSBString(record[@"lastError"]).length > 0) {
            [children addObject:[UIAction actionWithTitle:@"查看刷新错误"
                image:LCNPSBSymbol(@"exclamationmark.triangle", 14, nil)
                identifier:nil handler:^(__kindof UIAction *action) {
                    [strongSelf presentSourceError:record];
                }]];
        }
        UIAction *delete = [UIAction actionWithTitle:@"删除"
            image:LCNPSBSymbol(@"trash", 14, nil) identifier:nil
            handler:^(__kindof UIAction *action) {
                [strongSelf confirmDeleteRecord:record];
            }];
        delete.attributes = UIMenuElementAttributesDestructive;
        [children addObject:delete];
        return [UIMenu menuWithTitle:[strongSelf.store sourceNameForRecord:record]
                            children:children];
    };
    return card;
}

- (void)sourceToggleChanged:(UISwitch *)sender {
    NSString *recordID = objc_getAssociatedObject(sender, @"recordID");
    for (NSDictionary *record in _store.records) {
        if ([record[@"id"] isEqualToString:recordID]) {
            [_store setRecord:record enabled:sender.on];
            break;
        }
    }
}

- (void)handlePillTapForEntry:(NSDictionary *)entry {
    NSDictionary *state = [_store installStateForEntry:entry];
    NSString *kind = state[@"kind"] ?: state[@"state"];
    NSDictionary *job = state[@"job"];
    LCNPSBDownloadEngine *engine = [LCNPSBDownloadEngine sharedEngine];
    if ([kind isEqualToString:@"notInstalled"] ||
        [kind isEqualToString:@"updateAvailable"]) {
        [_store enqueueEntry:entry version:nil];
        [self showToast:@"已加入下载"];
    } else if ([kind isEqualToString:@"installed"]) {
        [self openInstalledForEntry:entry];
    } else if ([kind isEqualToString:@"locked"]) {
        NSDictionary *best = [_store bestEntryForEntry:entry];
        for (NSDictionary *record in _store.records) {
            if ([record[@"id"] isEqualToString:best[@"sourceID"]]) {
                [self presentUnlockForRecord:record];
                return;
            }
        }
        [self showToast:@"这个软件需要解锁后才能下载"];
    } else if ([kind isEqualToString:@"downloading"] ||
               [kind isEqualToString:@"connecting"] ||
               [kind isEqualToString:@"preparing"]) {
        [engine pauseJob:job];
    } else if ([kind isEqualToString:@"paused"]) {
        [engine resumeJob:job];
    } else if ([kind isEqualToString:@"downloadFailed"]) {
        [engine resumeJob:job];
    } else if ([kind isEqualToString:@"installFailed"]) {
        [_store queueDispatchForJob:job];
        [self showToast:@"正在重新发送安装"];
    }
}

- (void)openInstalledForEntry:(NSDictionary *)entry {
    LCNPAppModel *installed = [_store installedAppForEntry:entry];
    if (installed == nil) {
        [self showToast:@"没找到已安装的应用，可能已被卸载"];
        [_store refreshInstalled];
        return;
    }
    [[LCNPDesktopManager sharedManager] launchAppFromFloatingDock:installed];
}

- (LCNPSBCardView *)appCard:(NSDictionary *)entry
                      width:(CGFloat)width height:(CGFloat)height
                    compact:(BOOL)compact update:(BOOL)isUpdate {
    NSDictionary *best = [_store bestEntryForEntry:entry];
    NSDictionary *app = best[@"app"];
    NSDictionary *latest = [app[@"versions"] firstObject];
    NSDictionary *state = [_store installStateForEntry:entry];
    LCNPAppModel *installed = [_store installedAppForEntry:entry];
    NSArray *members = [_store membersForEntry:entry];
    NSString *sourceText = members.count > 1
        ? [NSString stringWithFormat:@"%@ · %lu 个源",
            best[@"sourceName"], (unsigned long)members.count]
        : best[@"sourceName"];
    if (LCNPSBBool(entry[@"isGitHub"], NO)) sourceText = @"GitHub";
    UIColor *tint = LCNPSBColorFromHex(app[@"tintColor"] ?: best[@"sourceTint"]);
    NSString *versionText = nil;
    if (isUpdate && installed != nil) {
        versionText = [NSString stringWithFormat:@"%@ → %@ · %@",
            installed.versionString ?: @"?", latest[@"version"] ?: @"?",
            LCNPSBBytes([latest[@"size"] longLongValue])];
    } else {
        versionText = [NSString stringWithFormat:@"%@ · %@",
            latest[@"version"] ?: @"?",
            LCNPSBBytes([latest[@"size"] longLongValue])];
    }
    NSString *failure = state[@"message"];
    NSDictionary *job = state[@"job"];
    LCNPSBCardView *card = [[LCNPSBCardView alloc]
        initWithFrame:CGRectMake(0, 0, width, height)];
    LCNPSBStyleCard(card);
    __weak typeof(self) weakSelf = self;
    if (!compact) {
        LCNPSBIconView *icon = [[LCNPSBIconView alloc]
            initWithFrame:CGRectMake(12.0, (height - 56.0) / 2.0, 56.0, 56.0)];
        [icon configureWithURLString:app[@"iconURL"] name:app[@"name"]
                                tint:tint localPath:nil];
        [card addSubview:icon];
        CGFloat textX = 80.0;
        CGFloat textWidth = width - textX - 116.0;
        UILabel *name = LCNPSBLabel(app[@"name"], 16.0, UIFontWeightSemibold,
                                    [UIColor labelColor]);
        name.frame = CGRectMake(textX, 12.0, textWidth, 21.0);
        [card addSubview:name];
        UILabel *version = LCNPSBLabel(versionText, 12.0, UIFontWeightRegular,
                                       [UIColor secondaryLabelColor]);
        version.frame = CGRectMake(textX, 35.0, textWidth, 16.0);
        [card addSubview:version];
        UILabel *chip = LCNPSBSourceChipLabel(sourceText, tint, NO);
        chip.frame = CGRectMake(textX, 53.0, textWidth, 16.0);
        [card addSubview:chip];
        CGFloat extraY = 71.0;
        if (isUpdate && LCNPSBString(latest[@"localizedDescription"]).length > 0) {
            UILabel *notes = LCNPSBLabel(latest[@"localizedDescription"], 12.5,
                                         UIFontWeightRegular,
                                         [UIColor secondaryLabelColor]);
            notes.numberOfLines = 2;
            notes.frame = CGRectMake(textX, extraY, textWidth, 32.0);
            [card addSubview:notes];
            extraY += 34.0;
        }
        if (failure.length > 0) {
            UILabel *failureLabel = LCNPSBLabel(failure, 12.0, UIFontWeightMedium,
                                                [UIColor systemRedColor]);
            failureLabel.numberOfLines = 2;
            failureLabel.frame = CGRectMake(textX, extraY, textWidth, 30.0);
            [card addSubview:failureLabel];
        }
        if (_selecting && _page == 1) {
            BOOL selected = [_selectedKeys containsObject:entry[@"groupKey"]];
            UIImageView *check = [[UIImageView alloc] initWithImage:
                LCNPSBSymbol(selected ? @"checkmark.circle.fill" : @"circle",
                             26.0, selected ? [UIColor systemBlueColor]
                                            : [UIColor tertiaryLabelColor])];
            check.frame = CGRectMake(width - 46.0, (height - 30.0) / 2.0, 30.0, 30.0);
            [card addSubview:check];
        } else {
            LCNPSBStatePill *pill = [[LCNPSBStatePill alloc]
                initWithFrame:CGRectMake(width - 116.0, (height - 30.0) / 2.0,
                                         104.0, 30.0)];
            [pill configureWithState:state compact:NO];
            pill.onTap = ^{ [weakSelf handlePillTapForEntry:entry]; };
            pill.onLongPress = ^{
                NSDictionary *current = [weakSelf.store installStateForEntry:entry];
                if (current[@"job"] != nil) {
                    [[LCNPSBDownloadEngine sharedEngine] cancelJob:current[@"job"] deleteFiles:YES];
                    [weakSelf showToast:@"已取消下载"];
                }
            };
            [card addSubview:pill];
            if (isUpdate) {
                UIButton *ellipsis = [UIButton buttonWithType:UIButtonTypeCustom];
                [ellipsis setImage:LCNPSBSymbol(@"ellipsis", 15.0,
                    [UIColor secondaryLabelColor]) forState:UIControlStateNormal];
                ellipsis.frame = CGRectMake(width - 116.0, 4.0, 104.0, 24.0);
                ellipsis.showsMenuAsPrimaryAction = YES;
                ellipsis.menu = [self updateMenuForEntry:entry];
                [card addSubview:ellipsis];
            }
        }
    } else {
        LCNPSBIconView *icon = [[LCNPSBIconView alloc]
            initWithFrame:CGRectMake(10.0, 9.0, 56.0, 56.0)];
        [icon configureWithURLString:app[@"iconURL"] name:app[@"name"]
                                tint:tint localPath:nil];
        [card addSubview:icon];
        LCNPSBStatusRing *ring = [[LCNPSBStatusRing alloc]
            initWithFrame:CGRectMake(27.0, 69.0, 22.0, 22.0)];
        ring.kind = state[@"kind"] ?: state[@"state"];
        ring.fraction = [state[@"progress"] doubleValue];
        [card addSubview:ring];
        CGFloat textX = 74.0;
        CGFloat textWidth = width - textX - 10.0;
        UILabel *name = LCNPSBLabel(app[@"name"], 15.0, UIFontWeightSemibold,
                                    [UIColor labelColor]);
        name.frame = CGRectMake(textX, 10.0, textWidth, 20.0);
        [card addSubview:name];
        UILabel *version = LCNPSBLabel(versionText, 11.0, UIFontWeightRegular,
                                       [UIColor secondaryLabelColor]);
        version.frame = CGRectMake(textX, 31.0, textWidth, 15.0);
        [card addSubview:version];
        UILabel *chip = LCNPSBSourceChipLabel(sourceText, tint, YES);
        chip.frame = CGRectMake(textX, 47.0, textWidth, 14.0);
        [card addSubview:chip];
        if (failure.length > 0) {
            UILabel *failureLabel = LCNPSBLabel(failure, 10.5, UIFontWeightMedium,
                                                [UIColor systemRedColor]);
            failureLabel.frame = CGRectMake(textX, 62.0, textWidth, 14.0);
            [card addSubview:failureLabel];
        }
        if (_selecting && _page == 1) {
            BOOL selected = [_selectedKeys containsObject:entry[@"groupKey"]];
            UIImageView *check = [[UIImageView alloc] initWithImage:
                LCNPSBSymbol(selected ? @"checkmark.circle.fill" : @"circle",
                             24.0, selected ? [UIColor systemBlueColor]
                                            : [UIColor tertiaryLabelColor])];
            check.frame = CGRectMake(width - 40.0, height - 38.0, 28.0, 28.0);
            [card addSubview:check];
        } else {
            LCNPSBStatePill *pill = [[LCNPSBStatePill alloc]
                initWithFrame:CGRectMake(textX, height - 35.0, 92.0, 26.0)];
            [pill configureWithState:state compact:YES];
            pill.onTap = ^{ [weakSelf handlePillTapForEntry:entry]; };
            pill.onLongPress = ^{
                NSDictionary *current = [weakSelf.store installStateForEntry:entry];
                if (current[@"job"] != nil) {
                    [[LCNPSBDownloadEngine sharedEngine] cancelJob:current[@"job"] deleteFiles:YES];
                    [weakSelf showToast:@"已取消下载"];
                }
            };
            [card addSubview:pill];
            if (isUpdate) {
                UIButton *ellipsis = [UIButton buttonWithType:UIButtonTypeCustom];
                [ellipsis setImage:LCNPSBSymbol(@"ellipsis", 14.0,
                    [UIColor secondaryLabelColor]) forState:UIControlStateNormal];
                ellipsis.frame = CGRectMake(width - 42.0, 2.0, 36.0, 26.0);
                ellipsis.showsMenuAsPrimaryAction = YES;
                ellipsis.menu = [self updateMenuForEntry:entry];
                [card addSubview:ellipsis];
            }
        }
    }
    card.onTap = ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf.selecting && strongSelf.page == 1) {
            if ([strongSelf.selectedKeys containsObject:entry[@"groupKey"]]) {
                [strongSelf.selectedKeys removeObject:entry[@"groupKey"]];
            } else {
                [strongSelf.selectedKeys addObject:entry[@"groupKey"]];
            }
            [strongSelf reloadAll];
            return;
        }
        [strongSelf openAppDetail:entry];
    };
    card.menuProvider = ^UIMenu *{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        NSMutableArray *children = [NSMutableArray array];
        if (installed != nil) {
            [children addObject:[UIAction actionWithTitle:@"打开应用"
                image:LCNPSBSymbol(@"arrow.up.forward.app", 14, nil) identifier:nil
                handler:^(__kindof UIAction *action) {
                    [strongSelf openInstalledForEntry:entry];
                }]];
        }
        if (LCNPSBString(latest[@"downloadURL"]).length > 0) {
            [children addObject:[UIAction actionWithTitle:@"复制链接"
                image:LCNPSBSymbol(@"link", 14, nil) identifier:nil
                handler:^(__kindof UIAction *action) {
                    [UIPasteboard generalPasteboard].string = latest[@"downloadURL"];
                    [strongSelf showToast:@"已复制下载链接"];
                }]];
        }
        if (installed != nil) {
            UIAction *uninstall = [UIAction actionWithTitle:@"卸载应用"
                image:LCNPSBSymbol(@"trash", 14, nil) identifier:nil
                handler:^(__kindof UIAction *action) {
                    [strongSelf confirmUninstall:installed];
                }];
            uninstall.attributes = UIMenuElementAttributesDestructive;
            [children addObject:uninstall];
        }
        return children.count > 0
            ? [UIMenu menuWithTitle:app[@"name"] children:children] : nil;
    };
    return card;
}

- (UIMenu *)updateMenuForEntry:(NSDictionary *)entry {
    __weak typeof(self) weakSelf = self;
    return [UIMenu menuWithTitle:@"" children:@[
        [UIAction actionWithTitle:@"跳过此版本"
                            image:LCNPSBSymbol(@"forward.end", 14, nil)
                       identifier:nil handler:^(__kindof UIAction *action) {
            [weakSelf.store skipVersionForEntry:entry];
            [weakSelf showToast:@"已跳过此版本"];
        }],
        [UIAction actionWithTitle:@"忽略此应用"
                            image:LCNPSBSymbol(@"eye.slash", 14, nil)
                       identifier:nil handler:^(__kindof UIAction *action) {
            [weakSelf.store ignoreEntry:entry];
            [weakSelf showToast:@"已忽略此应用的更新"];
        }],
    ]];
}

- (LCNPSBCardView *)ignoredCard:(NSDictionary *)entry
                          width:(CGFloat)width height:(CGFloat)height
                        compact:(BOOL)compact {
    LCNPSBCardView *card = [self appCard:entry width:width height:height
                                 compact:compact update:NO];
    // 覆盖状态胶囊区域为「恢复」：在卡片右下加恢复按钮。
    UIButton *restore = [UIButton buttonWithType:UIButtonTypeCustom];
    [restore setTitle:@"恢复" forState:UIControlStateNormal];
    [restore setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    restore.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    restore.backgroundColor = [UIColor tertiarySystemFillColor];
    restore.layer.cornerRadius = 15.0;
    restore.frame = compact
        ? CGRectMake(width - 72.0, height - 38.0, 62.0, 30.0)
        : CGRectMake(width - 80.0, height - 42.0, 68.0, 30.0);
    __weak typeof(self) weakSelf = self;
    [restore addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        [weakSelf.store unignoreEntry:entry];
        [weakSelf showToast:@"已恢复更新提醒"];
    }] forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:restore];
    UILabel *reason = LCNPSBLabel(entry[@"ignoreReason"] ?: @"已忽略", 11.5,
                                  UIFontWeightRegular, [UIColor secondaryLabelColor]);
    reason.frame = compact
        ? CGRectMake(10.0, height - 20.0, width - 20.0, 14.0)
        : CGRectMake(80.0, height - 22.0, width - 170.0, 16.0);
    [card addSubview:reason];
    return card;
}

- (NSString *)dispatchTextForJob:(NSDictionary *)job {
    NSString *dispatch = job[@"dispatchState"];
    if ([dispatch isEqualToString:@"deferred"]) return @"待发送";
    if ([dispatch isEqualToString:@"waitingResult"]) {
        NSTimeInterval started = [job[@"dispatchStartedAt"] doubleValue];
        NSTimeInterval elapsed = started > 0
            ? [[NSDate date] timeIntervalSince1970] - started : 0;
        return [NSString stringWithFormat:@"等待 LC 安装确认 %@",
            LCNPSBElapsed(elapsed)];
    }
    if ([dispatch isEqualToString:@"succeeded"]) return @"已安装";
    if ([dispatch isEqualToString:@"failed"]) {
        return LCNPSBString(job[@"dispatchMessage"]) ?: @"安装失败";
    }
    return @"待发送";
}

- (LCNPSBCardView *)downloadCard:(NSDictionary *)job
                           width:(CGFloat)width height:(CGFloat)height
                         compact:(BOOL)compact {
    LCNPSBCardView *card = [[LCNPSBCardView alloc]
        initWithFrame:CGRectMake(0, 0, width, height)];
    LCNPSBStyleCard(card);
    NSString *state = job[@"state"];
    BOOL active = ![state isEqualToString:@"completed"] &&
                  ![state isEqualToString:@"failed"];
    LCNPSBIconView *icon = [[LCNPSBIconView alloc]
        initWithFrame:CGRectMake(12.0, 12.0, 56.0, 56.0)];
    [icon configureWithURLString:job[@"iconURL"] name:job[@"appName"]
                            tint:[UIColor systemBlueColor]
                       localPath:job[@"localIconPath"]];
    [card addSubview:icon];
    CGFloat textX = compact ? 12.0 : 80.0;
    CGFloat textY = compact ? 74.0 : 12.0;
    CGFloat textWidth = width - textX - 12.0;
    if (!compact) textWidth = width - textX - 116.0;
    UILabel *name = LCNPSBLabel(job[@"appName"], compact ? 15.0 : 16.0,
                                UIFontWeightSemibold, [UIColor labelColor]);
    name.frame = CGRectMake(textX, textY, textWidth, 21.0);
    [card addSubview:name];
    long long total = [job[@"totalBytes"] longLongValue];
    long long downloaded = [[LCNPSBDownloadEngine sharedEngine]
        downloadedBytesForJob:job];
    long long jobSpeed = [[LCNPSBDownloadEngine sharedEngine] speedForJob:job];
    NSString *detail = nil;
    if (active) {
        detail = [NSString stringWithFormat:@"%@ / %@%@",
            LCNPSBBytes(downloaded), LCNPSBBytes(total),
            jobSpeed > 0
                ? [NSString stringWithFormat:@" · %@", LCNPSBSpeed(jobSpeed)]
                : @""];
    } else if ([state isEqualToString:@"failed"]) {
        detail = LCNPSBString(job[@"errorMessage"]) ?: @"下载失败";
    } else {
        detail = [NSString stringWithFormat:@"%@ · %@ · %@",
            LCNPSBString(job[@"version"]).length > 0 ? job[@"version"] : @"本地文件",
            LCNPSBBytes(total), [self dispatchTextForJob:job]];
    }
    UILabel *detailLabel = LCNPSBLabel(detail, 12.0, UIFontWeightRegular,
        [state isEqualToString:@"failed"] ||
        [job[@"dispatchState"] isEqualToString:@"failed"]
            ? [UIColor systemRedColor] : [UIColor secondaryLabelColor]);
    detailLabel.numberOfLines = 2;
    detailLabel.frame = CGRectMake(textX, textY + 23.0, textWidth, 30.0);
    [card addSubview:detailLabel];
    __weak typeof(self) weakSelf = self;
    LCNPSBDownloadEngine *engine = [LCNPSBDownloadEngine sharedEngine];
    if (active) {
        NSDictionary *pillState = @{
            @"kind": [state isEqualToString:@"paused"] ? @"paused"
                : [state isEqualToString:@"queued"] ? @"queued"
                : [state isEqualToString:@"preparing"] ? @"connecting"
                : @"downloading",
            @"job": job,
            @"progress": @([engine progressForJob:job]),
            @"speed": @([engine speedForJob:job]),
        };
        LCNPSBStatePill *pill = [[LCNPSBStatePill alloc] initWithFrame:
            compact ? CGRectMake(12.0, height - 35.0, 92.0, 26.0)
                    : CGRectMake(width - 116.0, (height - 30.0) / 2.0, 104.0, 30.0)];
        [pill configureWithState:pillState compact:compact];
        pill.onTap = ^{
            if ([job[@"state"] isEqualToString:@"paused"]) [engine resumeJob:job];
            else [engine pauseJob:job];
        };
        pill.onLongPress = ^{
            [engine cancelJob:job deleteFiles:YES];
            [weakSelf showToast:@"已取消下载"];
        };
        [card addSubview:pill];
    } else {
        NSMutableArray<UIButton *> *buttons = [NSMutableArray array];
        if ([state isEqualToString:@"failed"]) {
            UIButton *retry = LCNPSBBlueCapsule(@"重试", nil);
            [retry addAction:[UIAction actionWithHandler:
                ^(__kindof UIAction *action) { [engine resumeJob:job]; }]
                forControlEvents:UIControlEventTouchUpInside];
            [buttons addObject:retry];
        } else {
            NSString *dispatch = job[@"dispatchState"];
            if (![dispatch isEqualToString:@"succeeded"] &&
                ![dispatch isEqualToString:@"waitingResult"]) {
                UIButton *send = LCNPSBBlueCapsule(
                    [dispatch isEqualToString:@"failed"] ? @"重新发送" : @"发送安装", nil);
                [send addAction:[UIAction actionWithHandler:
                    ^(__kindof UIAction *action) {
                        [weakSelf.store queueDispatchForJob:job];
                    }] forControlEvents:UIControlEventTouchUpInside];
                [buttons addObject:send];
            }
            UIButton *share = [UIButton buttonWithType:UIButtonTypeCustom];
            [share setImage:LCNPSBSymbol(@"square.and.arrow.up", 16.0,
                [UIColor systemBlueColor]) forState:UIControlStateNormal];
            [share addAction:[UIAction actionWithHandler:
                ^(__kindof UIAction *action) { [weakSelf shareJob:job]; }]
                forControlEvents:UIControlEventTouchUpInside];
            [buttons addObject:share];
        }
        UIButton *delete = [UIButton buttonWithType:UIButtonTypeCustom];
        [delete setImage:LCNPSBSymbol(@"trash", 15.0, [UIColor systemRedColor])
                forState:UIControlStateNormal];
        [delete addAction:[UIAction actionWithHandler:
            ^(__kindof UIAction *action) { [engine cancelJob:job deleteFiles:YES]; }]
            forControlEvents:UIControlEventTouchUpInside];
        [buttons addObject:delete];
        CGFloat buttonX = width - 12.0;
        for (UIButton *button in buttons) {
            CGFloat buttonWidth = button.titleLabel.text.length > 0 ? 84.0 : 36.0;
            buttonX -= buttonWidth;
            button.frame = CGRectMake(buttonX, height - 42.0, buttonWidth, 32.0);
            [card addSubview:button];
            buttonX -= 6.0;
        }
    }
    return card;
}

- (void)shareJob:(NSDictionary *)job {
    NSURL *fileURL = [[LCNPSBDownloadEngine sharedEngine] finalFileURLForJob:job];
    if (![[NSFileManager defaultManager] fileExistsAtPath:fileURL.path]) {
        [self showToast:@"安装包文件不见了"];
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc]
        initWithActivityItems:@[fileURL] applicationActivities:nil];
    activity.popoverPresentationController.sourceView = self.view;
    activity.popoverPresentationController.sourceRect =
        CGRectMake(self.view.bounds.size.width / 2.0,
                   self.view.bounds.size.height / 2.0, 1.0, 1.0);
    [self presentViewController:activity animated:YES completion:nil];
}

#pragma mark 动作

- (void)showToast:(NSString *)text {
    UILabel *toast = LCNPSBLabel(text, 14.0, UIFontWeightSemibold,
                                 [UIColor whiteColor]);
    toast.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.92];
    toast.layer.cornerRadius = 18.0;
    toast.clipsToBounds = YES;
    toast.textAlignment = NSTextAlignmentCenter;
    CGSize size = [text sizeWithAttributes:@{NSFontAttributeName: toast.font}];
    CGFloat toastWidth = MIN(self.view.bounds.size.width - 48.0, size.width + 36.0);
    toast.frame = CGRectMake((self.view.bounds.size.width - toastWidth) / 2.0,
                             CGRectGetMinY(_dockView.frame) - 56.0,
                             toastWidth, 38.0);
    toast.alpha = 0.0;
    [self.view addSubview:toast];
    [UIView animateWithDuration:0.22 animations:^{ toast.alpha = 1.0; }
                     completion:^(BOOL finished) {
        [UIView animateWithDuration:0.3 delay:1.6 options:0
                         animations:^{ toast.alpha = 0.0; }
                         completion:^(BOOL done) { [toast removeFromSuperview]; }];
    }];
}

- (void)toggleEditSources {
    _editingSources = !_editingSources;
    [_tables[0] setEditing:_editingSources animated:YES];
    if (!_editingSources) {
        NSMutableArray<NSString *> *ids = [NSMutableArray array];
        for (NSDictionary *record in _store.records) [ids addObject:record[@"id"]];
        [_store applyRecordOrder:ids];
    }
    [self reloadAll];
}

- (void)showSortMenu:(UIButton *)sender {
    __weak typeof(self) weakSelf = self;
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"排序" message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSInteger mode = 0; mode < 2; mode++) {
        NSString *title = mode == 0 ? @"默认顺序" : @"最新发布";
        if ([_store sortMode] == mode) title = [@"✓ " stringByAppendingString:title];
        [alert addAction:[UIAlertAction actionWithTitle:title
            style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [weakSelf.store setSortMode:mode];
            }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
        style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = sender;
    alert.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)toggleLayout {
    [_store setLayoutMode:[_store layoutMode] == 1 ? 0 : 1];
}

- (void)toggleSelecting {
    _selecting = !_selecting;
    if (!_selecting) [_selectedKeys removeAllObjects];
    [self reloadAll];
}

- (void)selectAllVisible {
    for (NSDictionary *entry in [self visibleAppEntries]) {
        [_selectedKeys addObject:entry[@"groupKey"]];
    }
    [self reloadAll];
}

- (void)batchInstall {
    NSMutableArray *entries = [NSMutableArray array];
    for (NSDictionary *entry in [_store catalogEntries]) {
        if ([_selectedKeys containsObject:entry[@"groupKey"]]) [entries addObject:entry];
    }
    NSInteger queued = [_store enqueueBatchEntries:entries];
    _selecting = NO;
    [_selectedKeys removeAllObjects];
    [self reloadAll];
    [self showToast:[NSString stringWithFormat:@"已加入 %ld 个批量安装", (long)queued]];
}

- (void)updateAll {
    NSInteger queued = [_store enqueueBatchEntries:[_store visibleUpdates]];
    [self showToast:[NSString stringWithFormat:@"已加入 %ld 个更新", (long)queued]];
}

- (void)toggleGitHub {
    BOOL enabled = ![_store githubUpdatesEnabled];
    [_store setGithubUpdatesEnabled:enabled];
    [self showToast:enabled ? @"GitHub 更新检查已开启" : @"GitHub 更新检查已关闭"];
}

- (void)searchChanged {
    _searchText = _searchField.text ?: @"";
    _revealLimit = 240;
    [self storeChanged];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)pullRefresh:(UIRefreshControl *)refresh {
    NSInteger page = 0;
    for (NSInteger i = 0; i < (NSInteger)_tables.count; i++) {
        if (_tables[i].refreshControl == refresh) page = i;
    }
    if (page == 3) {
        [_store refreshInstalled];
        [_store checkPendingDispatches];
        [refresh endRefreshing];
        [self reloadAll];
        return;
    }
    [_store refreshAllForce:YES completion:^{
        [refresh endRefreshing];
    }];
    if (page == 2 && [_store githubUpdatesEnabled]) {
        [_store startGitHubCheckForce:YES];
    }
}

- (void)confirmDeleteRecord:(NSDictionary *)record {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"删除这个软件源？"
                         message:[_store sourceNameForRecord:record]
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"删除"
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [weakSelf.store deleteRecord:record];
            [weakSelf showToast:@"已删除软件源"];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
        style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmUninstall:(LCNPAppModel *)installed {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"卸载 %@？", installed.displayName]
                         message:@"应用和它的数据会被删除"
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"卸载"
        style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            [[LCNPDesktopManager sharedManager]
                deleteInstalledAppFromSourceManager:installed];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf.store refreshInstalled];
                [weakSelf reloadAll];
            });
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消"
        style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)importHostSources {
    NSDictionary *result = [_store importHostSources];
    [self showToast:[NSString stringWithFormat:@"LC 已添加 %ld 个源 · 新导入 %ld · 已存在 %ld",
        (long)[result[@"hostCount"] integerValue],
        (long)[result[@"added"] integerValue],
        (long)[result[@"skippedExisting"] integerValue]]];
}

- (void)clearFinished {
    [[LCNPSBDownloadEngine sharedEngine] clearFinished];
    [self showToast:@"已清除已完成下载"];
}

- (void)dismissClipboard {
    _clipboardDismissed = YES;
    [self reloadAll];
}

- (void)viewClipboardLink {
    NSString *text = [UIPasteboard generalPasteboard].string ?: @"";
    NSString *parseError = nil;
    NSDictionary *parsed = LCNPSBParseDownloadLink(text, &parseError);
    if (parsed[@"url"] == nil) {
        [self showToast:parseError ?: @"剪贴板里没有可用链接"];
        _clipboardDismissed = YES;
        [self reloadAll];
        return;
    }
    [self presentLinkDownloadWithText:text];
}

- (void)pickWallpaper {
    _pickerForWallpaper = YES;
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)clearWallpaper {
    [LCNPSettings setCustomWallpaperData:nil];
    [self refreshWallpaper];
    [self reloadAll];
    [self showToast:@"已恢复默认壁纸"];
}

- (void)imagePickerController:(UIImagePickerController *)picker
didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (image == nil) return;
    CGFloat longEdge = MAX(image.size.width, image.size.height);
    CGFloat scale = longEdge > 2048.0 ? 2048.0 / longEdge : 1.0;
    CGSize size = CGSizeMake(image.size.width * scale, image.size.height * scale);
    UIGraphicsBeginImageContextWithOptions(size, YES, 1.0);
    [image drawInRect:CGRectMake(0, 0, size.width, size.height)];
    UIImage *scaled = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSData *data = UIImageJPEGRepresentation(scaled ?: image, 0.88);
    if (data.length > 8 * 1024 * 1024) {
        [self showToast:@"图片太大了，换一张小一点的"];
        return;
    }
    if ([LCNPSettings setCustomWallpaperData:data]) {
        [self refreshWallpaper];
        [self reloadAll];
        [self showToast:@"壁纸已设置"];
    } else {
        [self showToast:@"壁纸保存失败"];
    }
}

- (void)importLocalFiles {
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    UTType *ipa = [UTType typeWithFilenameExtension:@"ipa"];
    UTType *apk = [UTType typeWithFilenameExtension:@"apk"];
    if (ipa != nil) [types addObject:ipa];
    if (apk != nil) [types addObject:apk];
    [types addObject:UTTypeData];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:types asCopy:YES];
    picker.allowsMultipleSelection = YES;
    picker.delegate = self;
    objc_setAssociatedObject(picker, @"purpose", @"import",
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSString *purpose = objc_getAssociatedObject(controller, @"purpose");
    if ([purpose isEqualToString:@"sourceJSON"]) {
        NSURL *url = urls.firstObject;
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (scoped) [url stopAccessingSecurityScopedResource];
        if (data.length > 0) {
            [_store addLocalSourceData:data suggestedName:url.lastPathComponent];
            [self showToast:@"本地源已导入"];
        } else {
            [self showToast:@"读取源文件失败"];
        }
        return;
    }
    NSInteger queued = [_store enqueueLocalFiles:urls];
    [self showToast:[NSString stringWithFormat:@"已导入 %ld 个安装包", (long)queued]];
}

@end

#pragma mark - 弹窗与详情页

static UINavigationController *LCNPSBSheet(UIViewController *root) {
    UINavigationController *navigation =
        [[UINavigationController alloc] initWithRootViewController:root];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    return navigation;
}

static void LCNPSBAddCloseButton(UIViewController *viewController) {
    viewController.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
            target:viewController action:@selector(lcnpsb_close)];
}

@interface UIViewController (LCNPSBClose)
- (void)lcnpsb_close;
@end

@implementation UIViewController (LCNPSBClose)
- (void)lcnpsb_close {
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

/// 扫码添加源（AVFoundation）。
@interface LCNPSBQRScannerViewController : UIViewController
    <AVCaptureMetadataOutputObjectsDelegate>
@property (nonatomic, copy) void (^onScanned)(NSString *text);
@property (nonatomic, strong) AVCaptureSession *session;
@property (nonatomic, strong) AVCaptureVideoPreviewLayer *previewLayer;
@end

@implementation LCNPSBQRScannerViewController

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.previewLayer.frame = self.view.bounds;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"扫码添加";
    self.view.backgroundColor = [UIColor blackColor];
    LCNPSBAddCloseButton(self);
    AVCaptureDevice *device =
        [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    if (device == nil) {
        UILabel *label = LCNPSBLabel(@"这台设备没有可用摄像头", 16.0,
                                     UIFontWeightMedium, [UIColor whiteColor]);
        label.textAlignment = NSTextAlignmentCenter;
        label.frame = CGRectMake(24.0, 200.0, self.view.bounds.size.width - 48.0, 30.0);
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self.view addSubview:label];
        return;
    }
    NSError *error = nil;
    AVCaptureDeviceInput *input =
        [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    if (input == nil) return;
    _session = [[AVCaptureSession alloc] init];
    if ([_session canAddInput:input]) [_session addInput:input];
    AVCaptureMetadataOutput *output = [[AVCaptureMetadataOutput alloc] init];
    if ([_session canAddOutput:output]) {
        [_session addOutput:output];
        [output setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
        output.metadataObjectTypes = @[AVMetadataObjectTypeQRCode];
    }
    AVCaptureVideoPreviewLayer *preview =
        [AVCaptureVideoPreviewLayer layerWithSession:_session];
    preview.videoGravity = AVLayerVideoGravityResizeAspectFill;
    preview.frame = self.view.bounds;
    self.previewLayer = preview;
    [self.view.layer addSublayer:preview];
    UILabel *hint = LCNPSBLabel(@"把源地址二维码对准画面", 15.0,
                                UIFontWeightMedium, [UIColor whiteColor]);
    hint.textAlignment = NSTextAlignmentCenter;
    hint.frame = CGRectMake(24.0, 120.0, self.view.bounds.size.width - 48.0, 24.0);
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:hint];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self->_session startRunning];
    });
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (_session.isRunning) [_session stopRunning];
}

- (void)captureOutput:(AVCaptureOutput *)output
didOutputMetadataObjects:(NSArray<__kindof AVMetadataObject *> *)metadataObjects
       fromConnection:(AVCaptureConnection *)connection {
    for (AVMetadataObject *object in metadataObjects) {
        if ([object isKindOfClass:[AVMetadataMachineReadableCodeObject class]]) {
            NSString *text = ((AVMetadataMachineReadableCodeObject *)object).stringValue;
            if (text.length > 0) {
                [_session stopRunning];
                void (^callback)(NSString *) = self.onScanned;
                [self dismissViewControllerAnimated:YES completion:^{
                    if (callback != nil) callback(text);
                }];
                return;
            }
        }
    }
}

@end

/// 添加软件源：多行批量、粘贴、扫码、文件导入，结果逐条显示。
@interface LCNPSBAddSourceViewController : UIViewController
    <UITextViewDelegate, UIDocumentPickerDelegate>
@property (nonatomic, strong) LCNPSBStore *store;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UILabel *resultLabel;
@end

@implementation LCNPSBAddSourceViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"添加软件源";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    LCNPSBAddCloseButton(self);
    CGFloat width = self.view.bounds.size.width;
    UILabel *hint = LCNPSBLabel(@"粘贴一个或多个源链接（一行一个，或混在文字里）",
                                14.0, UIFontWeightRegular,
                                [UIColor secondaryLabelColor]);
    hint.numberOfLines = 2;
    hint.frame = CGRectMake(20.0, 96.0, width - 40.0, 40.0);
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:hint];
    _textView = [[UITextView alloc] initWithFrame:CGRectMake(16.0, 140.0,
                                                             width - 32.0, 140.0)];
    _textView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _textView.font = [UIFont systemFontOfSize:15.0];
    _textView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    _textView.layer.cornerRadius = 16.0;
    _textView.layer.cornerCurve = kCACornerCurveContinuous;
    _textView.delegate = self;
    [self.view addSubview:_textView];
    _countLabel = LCNPSBLabel(@"未检测到链接", 13.0, UIFontWeightRegular,
                              [UIColor secondaryLabelColor]);
    _countLabel.frame = CGRectMake(20.0, 288.0, width - 40.0, 20.0);
    _countLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:_countLabel];
    NSArray<NSString *> *titles = @[@"粘贴剪贴板", @"扫码添加", @"从文件导入 JSON"];
    NSArray<NSString *> *symbols = @[@"doc.on.clipboard", @"qrcode.viewfinder",
                                     @"folder"];
    for (NSInteger i = 0; i < 3; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        [button setTitle:titles[i] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        [button setImage:LCNPSBSymbol(symbols[i], 15.0, [UIColor systemBlueColor])
                forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        button.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        button.layer.cornerRadius = 14.0;
        button.layer.cornerCurve = kCACornerCurveContinuous;
        button.frame = CGRectMake(16.0, 320.0 + i * 56.0, width - 32.0, 48.0);
        button.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        button.tag = i;
        [button addTarget:self action:@selector(optionTapped:)
         forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:button];
    }
    UIButton *add = LCNPSBBlueCapsule(@"添加", nil);
    add.frame = CGRectMake(16.0, 496.0, width - 32.0, 50.0);
    add.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    add.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    [add addTarget:self action:@selector(addTapped)
  forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:add];
    _resultLabel = LCNPSBLabel(@"", 13.0, UIFontWeightRegular,
                               [UIColor secondaryLabelColor]);
    _resultLabel.numberOfLines = 0;
    _resultLabel.frame = CGRectMake(20.0, 558.0, width - 40.0, 120.0);
    _resultLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:_resultLabel];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_textView becomeFirstResponder];
}

- (void)textViewDidChange:(UITextView *)textView {
    NSArray *links = [_store extractSourceLinks:textView.text];
    _countLabel.text = links.count > 0
        ? [NSString stringWithFormat:@"检测到 %lu 个链接", (unsigned long)links.count]
        : @"未检测到链接";
}

- (void)optionTapped:(UIButton *)sender {
    if (sender.tag == 0) {
        NSString *text = [UIPasteboard generalPasteboard].string ?: @"";
        if (text.length > 0) {
            _textView.text = _textView.text.length > 0
                ? [_textView.text stringByAppendingFormat:@"\n%@", text] : text;
            [self textViewDidChange:_textView];
        }
    } else if (sender.tag == 1) {
        LCNPSBQRScannerViewController *scanner =
            [[LCNPSBQRScannerViewController alloc] init];
        __weak typeof(self) weakSelf = self;
        scanner.onScanned = ^(NSString *text) {
            weakSelf.textView.text = text;
            [weakSelf textViewDidChange:weakSelf.textView];
            [weakSelf addTapped];
        };
        [self presentViewController:LCNPSBSheet(scanner) animated:YES completion:nil];
    } else {
        UTType *json = [UTType typeWithFilenameExtension:@"json"] ?: UTTypeData;
        UIDocumentPickerViewController *picker =
            [[UIDocumentPickerViewController alloc]
                initForOpeningContentTypes:@[json, UTTypeData] asCopy:YES];
        picker.delegate = self;
        [self presentViewController:picker animated:YES completion:nil];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (data.length > 0) {
        [_store addLocalSourceData:data suggestedName:url.lastPathComponent];
        [self dismissViewControllerAnimated:YES completion:nil];
    } else {
        _resultLabel.text = @"读取源文件失败";
    }
}

- (void)addTapped {
    NSArray<NSDictionary *> *results = [_store addSourcesFromText:_textView.text];
    if (results.count == 0) {
        _resultLabel.text = @"没有检测到可添加的源链接";
        return;
    }
    NSInteger added = 0, existing = 0;
    NSMutableString *detail = [NSMutableString string];
    for (NSDictionary *result in results) {
        if ([result[@"outcome"] isEqualToString:@"added"]) added++;
        else existing++;
        [detail appendFormat:@"%@ — %@\n", result[@"label"], result[@"link"]];
    }
    if (results.count == 1 && added == 1) {
        [self dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    _resultLabel.text = [NSString stringWithFormat:
        @"成功添加 %ld · 跳过已存在 %ld\n%@", (long)added, (long)existing, detail];
    _textView.text = @"";
    [self textViewDidChange:_textView];
}

@end

/// 编辑软件源。
@interface LCNPSBEditSourceViewController : UIViewController
@property (nonatomic, strong) LCNPSBStore *store;
@property (nonatomic, strong) NSDictionary *record;
@property (nonatomic, strong) UITextField *nameField;
@property (nonatomic, strong) UITextField *urlField;
@end

@implementation LCNPSBEditSourceViewController

- (UITextField *)fieldWithPlaceholder:(NSString *)placeholder y:(CGFloat)y {
    UITextField *field = [[UITextField alloc]
        initWithFrame:CGRectMake(16.0, y, self.view.bounds.size.width - 32.0, 50.0)];
    field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    field.placeholder = placeholder;
    field.font = [UIFont systemFontOfSize:16.0];
    field.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    field.layer.cornerRadius = 14.0;
    field.layer.cornerCurve = kCACornerCurveContinuous;
    field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14.0, 1.0)];
    field.leftViewMode = UITextFieldViewModeAlways;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    [self.view addSubview:field];
    return field;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"编辑软件源";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    LCNPSBAddCloseButton(self);
    UILabel *nameLabel = LCNPSBLabel(@"显示名称（留空用源自己的名称）", 13.0,
                                     UIFontWeightRegular,
                                     [UIColor secondaryLabelColor]);
    nameLabel.frame = CGRectMake(20.0, 100.0, self.view.bounds.size.width - 40.0, 20.0);
    [self.view addSubview:nameLabel];
    _nameField = [self fieldWithPlaceholder:@"自定义名称" y:124.0];
    _nameField.text = _record[@"customName"];
    UILabel *urlLabel = LCNPSBLabel(
        LCNPSBBool(_record[@"isLocalFile"], NO)
            ? @"本地文件源，地址不能改" : @"源地址（改了会立即重新刷新）",
        13.0, UIFontWeightRegular, [UIColor secondaryLabelColor]);
    urlLabel.frame = CGRectMake(20.0, 190.0, self.view.bounds.size.width - 40.0, 20.0);
    [self.view addSubview:urlLabel];
    _urlField = [self fieldWithPlaceholder:@"https://…" y:214.0];
    _urlField.text = _record[@"urlString"];
    _urlField.enabled = !LCNPSBBool(_record[@"isLocalFile"], NO);
    _urlField.keyboardType = UIKeyboardTypeURL;
    UIButton *save = LCNPSBBlueCapsule(@"保存", nil);
    save.frame = CGRectMake(16.0, 292.0, self.view.bounds.size.width - 32.0, 50.0);
    save.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    save.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    [save addTarget:self action:@selector(saveTapped)
   forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:save];
}

- (void)saveTapped {
    [_store updateRecord:_record customName:_nameField.text urlString:_urlField.text];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

/// GitHub Token 编辑（只存钥匙串）。
@interface LCNPSBTokenViewController : UIViewController
@property (nonatomic, strong) UITextField *tokenField;
@property (nonatomic, copy) void (^onChanged)(void);
@end

@implementation LCNPSBTokenViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"GitHub Token";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    LCNPSBAddCloseButton(self);
    CGFloat width = self.view.bounds.size.width;
    UILabel *hint = LCNPSBLabel(
        @"公开仓库检查更新不需要 Token。设置 Token 可以提高 GitHub 请求额度，"
        @"创建时不需要勾任何权限。Token 只保存在这台设备的钥匙串里。",
        14.0, UIFontWeightRegular, [UIColor secondaryLabelColor]);
    hint.numberOfLines = 0;
    hint.frame = CGRectMake(20.0, 100.0, width - 40.0, 66.0);
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:hint];
    _tokenField = [[UITextField alloc]
        initWithFrame:CGRectMake(16.0, 178.0, width - 32.0, 50.0)];
    _tokenField.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _tokenField.placeholder = LCNPSBGitHubToken().length > 0
        ? @"已设置，输入新 Token 覆盖" : @"粘贴 Token（可选）";
    _tokenField.secureTextEntry = YES;
    _tokenField.font = [UIFont systemFontOfSize:16.0];
    _tokenField.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    _tokenField.layer.cornerRadius = 14.0;
    _tokenField.layer.cornerCurve = kCACornerCurveContinuous;
    _tokenField.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14.0, 1.0)];
    _tokenField.leftViewMode = UITextFieldViewModeAlways;
    _tokenField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _tokenField.autocorrectionType = UITextAutocorrectionTypeNo;
    [self.view addSubview:_tokenField];
    UIButton *save = LCNPSBBlueCapsule(@"保存", nil);
    save.frame = CGRectMake(16.0, 244.0, width - 32.0, 50.0);
    save.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    save.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    [save addTarget:self action:@selector(saveTapped)
   forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:save];
    UIButton *create = [UIButton buttonWithType:UIButtonTypeCustom];
    [create setTitle:@"去 GitHub 创建 Token" forState:UIControlStateNormal];
    [create setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    create.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    create.frame = CGRectMake(16.0, 306.0, width - 32.0, 44.0);
    create.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [create addTarget:self action:@selector(createTapped)
     forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:create];
    if (LCNPSBGitHubToken().length > 0) {
        UIButton *clear = [UIButton buttonWithType:UIButtonTypeCustom];
        [clear setTitle:@"清除已保存的 Token" forState:UIControlStateNormal];
        [clear setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        clear.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        clear.frame = CGRectMake(16.0, 354.0, width - 32.0, 44.0);
        clear.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [clear addTarget:self action:@selector(clearTapped)
        forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:clear];
    }
}

- (void)saveTapped {
    NSString *token = LCNPSBTrim(_tokenField.text ?: @"");
    if (token.length == 0) {
        [self dismissViewControllerAnimated:YES completion:nil];
        return;
    }
    LCNPSBSetGitHubToken(token);
    if (self.onChanged != nil) self.onChanged();
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)clearTapped {
    LCNPSBSetGitHubToken(nil);
    if (self.onChanged != nil) self.onChanged();
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)createTapped {
    NSURL *url = [NSURL URLWithString:
        @"https://github.com/settings/tokens/new?description=SourceBox"];
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

@end

/// UDID 商店源解锁。
@interface LCNPSBUnlockViewController : UIViewController
@property (nonatomic, strong) LCNPSBStore *store;
@property (nonatomic, strong) NSDictionary *record;
@property (nonatomic, strong) UITextField *udidField;
@property (nonatomic, strong) UITextField *codeField;
@property (nonatomic, strong) UILabel *statusLabel;
@end

@implementation LCNPSBUnlockViewController

- (UITextField *)field:(NSString *)placeholder y:(CGFloat)y {
    UITextField *field = [[UITextField alloc]
        initWithFrame:CGRectMake(16.0, y, self.view.bounds.size.width - 32.0, 50.0)];
    field.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    field.placeholder = placeholder;
    field.font = [UIFont systemFontOfSize:15.0];
    field.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    field.layer.cornerRadius = 14.0;
    field.layer.cornerCurve = kCACornerCurveContinuous;
    field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14.0, 1.0)];
    field.leftViewMode = UITextFieldViewModeAlways;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    [self.view addSubview:field];
    return field;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"解锁软件源";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    LCNPSBAddCloseButton(self);
    CGFloat width = self.view.bounds.size.width;
    UILabel *name = LCNPSBLabel([_store sourceNameForRecord:_record], 19.0,
                                UIFontWeightSemibold, [UIColor labelColor]);
    name.frame = CGRectMake(20.0, 96.0, width - 40.0, 26.0);
    [self.view addSubview:name];
    _statusLabel = LCNPSBLabel([_store unlockStateForRecord:_record], 14.0,
                               UIFontWeightRegular, [UIColor secondaryLabelColor]);
    _statusLabel.numberOfLines = 2;
    _statusLabel.frame = CGRectMake(20.0, 126.0, width - 40.0, 40.0);
    _statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:_statusLabel];
    UILabel *hint = LCNPSBLabel(
        @"LiveContainer 里拿不到设备 UDID，需要手动填写。填好 UDID 和解锁码后点绑定，"
        @"服务器回复会原样显示。只填 UDID 保存也可以先试刷新。",
        13.5, UIFontWeightRegular, [UIColor secondaryLabelColor]);
    hint.numberOfLines = 0;
    hint.frame = CGRectMake(20.0, 170.0, width - 40.0, 58.0);
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:hint];
    _udidField = [self field:@"设备 UDID" y:236.0];
    _udidField.text = [_store effectiveUDIDForRecord:_record];
    _codeField = [self field:@"解锁码" y:298.0];
    _codeField.text = _record[@"unlockCode"];
    UIButton *paste = [UIButton buttonWithType:UIButtonTypeCustom];
    [paste setTitle:@"粘贴剪贴板到 UDID" forState:UIControlStateNormal];
    [paste setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    paste.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    paste.frame = CGRectMake(16.0, 356.0, width - 32.0, 42.0);
    paste.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [paste addTarget:self action:@selector(pasteTapped)
    forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:paste];
    UIButton *bind = LCNPSBBlueCapsule(@"绑定解锁", nil);
    bind.frame = CGRectMake(16.0, 406.0, width - 32.0, 50.0);
    bind.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bind.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    [bind addTarget:self action:@selector(bindTapped)
   forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:bind];
    UIButton *saveOnly = [UIButton buttonWithType:UIButtonTypeCustom];
    [saveOnly setTitle:@"只保存 UDID 并刷新" forState:UIControlStateNormal];
    [saveOnly setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    saveOnly.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    saveOnly.frame = CGRectMake(16.0, 466.0, width - 32.0, 42.0);
    saveOnly.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [saveOnly addTarget:self action:@selector(saveOnlyTapped)
       forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:saveOnly];
    NSDictionary *payload = _store.payloads[_record[@"id"]];
    NSString *payURL = LCNPSBString(payload[@"payURL"]) ?:
                       LCNPSBString(payload[@"website"]);
    if (payURL.length > 0) {
        UIButton *pay = [UIButton buttonWithType:UIButtonTypeCustom];
        [pay setTitle:@"去源站购买/获取解锁码" forState:UIControlStateNormal];
        [pay setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        pay.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
        pay.frame = CGRectMake(16.0, 514.0, width - 32.0, 42.0);
        pay.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        objc_setAssociatedObject(pay, @"url", payURL, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [pay addTarget:self action:@selector(payTapped)
      forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:pay];
    }
}

- (void)pasteTapped {
    _udidField.text = LCNPSBTrim([UIPasteboard generalPasteboard].string ?: @"");
}

- (void)bindTapped {
    _statusLabel.text = @"正在绑定…";
    __weak typeof(self) weakSelf = self;
    [_store unlockRecord:_record udid:_udidField.text code:_codeField.text
              completion:^(BOOL success, NSString *message) {
        weakSelf.statusLabel.text = message;
        weakSelf.statusLabel.textColor = success
            ? [UIColor systemGreenColor] : [UIColor systemRedColor];
        if (success) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf dismissViewControllerAnimated:YES completion:nil];
            });
        }
    }];
}

- (void)saveOnlyTapped {
    [_store setUDID:_udidField.text forRecord:_record];
    _statusLabel.text = @"UDID 已保存，正在刷新源…";
    _statusLabel.textColor = [UIColor secondaryLabelColor];
}

- (void)payTapped:(UIButton *)sender {
    NSURL *url = [NSURL URLWithString:objc_getAssociatedObject(sender, @"url")];
    if (url != nil) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

@end

/// 链接下载：解析 IPA/APK/清单链接，确认后入队。
@interface LCNPSBLinkViewController : UIViewController
@property (nonatomic, strong) LCNPSBStore *store;
@property (nonatomic, copy) NSString *initialText;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UILabel *resultLabel;
@property (nonatomic, strong) UIButton *downloadButton;
@property (nonatomic, strong) NSDictionary *parsed;
@end

@implementation LCNPSBLinkViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"链接下载";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    LCNPSBAddCloseButton(self);
    CGFloat width = self.view.bounds.size.width;
    UILabel *hint = LCNPSBLabel(
        @"粘贴 IPA / APK 直链，或 altstore://、sidestore://、itms-services:// 链接，"
        @"混在文字里也可以。",
        14.0, UIFontWeightRegular, [UIColor secondaryLabelColor]);
    hint.numberOfLines = 2;
    hint.frame = CGRectMake(20.0, 96.0, width - 40.0, 42.0);
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:hint];
    _textView = [[UITextView alloc]
        initWithFrame:CGRectMake(16.0, 144.0, width - 32.0, 110.0)];
    _textView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _textView.font = [UIFont systemFontOfSize:15.0];
    _textView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    _textView.layer.cornerRadius = 16.0;
    _textView.layer.cornerCurve = kCACornerCurveContinuous;
    _textView.text = _initialText;
    [self.view addSubview:_textView];
    UIButton *paste = [UIButton buttonWithType:UIButtonTypeCustom];
    [paste setTitle:@"粘贴剪贴板" forState:UIControlStateNormal];
    [paste setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    paste.titleLabel.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium];
    paste.frame = CGRectMake(16.0, 262.0, width - 32.0, 42.0);
    paste.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [paste addTarget:self action:@selector(pasteTapped)
    forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:paste];
    UIButton *parse = LCNPSBBlueCapsule(@"解析链接", nil);
    parse.frame = CGRectMake(16.0, 312.0, width - 32.0, 50.0);
    parse.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    parse.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    [parse addTarget:self action:@selector(parseTapped)
    forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:parse];
    _resultLabel = LCNPSBLabel(@"", 14.0, UIFontWeightRegular,
                               [UIColor secondaryLabelColor]);
    _resultLabel.numberOfLines = 0;
    _resultLabel.frame = CGRectMake(20.0, 376.0, width - 40.0, 90.0);
    _resultLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:_resultLabel];
    _downloadButton = LCNPSBBlueCapsule(@"开始下载", nil);
    _downloadButton.frame = CGRectMake(16.0, 476.0, width - 32.0, 50.0);
    _downloadButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _downloadButton.titleLabel.font =
        [UIFont systemFontOfSize:17.0 weight:UIFontWeightBold];
    _downloadButton.hidden = YES;
    [_downloadButton addTarget:self action:@selector(downloadTapped)
              forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_downloadButton];
    if (_initialText.length > 0) [self parseTapped];
}

- (void)pasteTapped {
    _textView.text = [UIPasteboard generalPasteboard].string ?: @"";
    [self parseTapped];
}

- (void)parseTapped {
    _downloadButton.hidden = YES;
    NSString *parseError = nil;
    _parsed = LCNPSBParseDownloadLink(_textView.text, &parseError);
    if (_parsed[@"url"] == nil) {
        _resultLabel.text = parseError ?: @"没有解析到可用链接";
        _resultLabel.textColor = [UIColor systemRedColor];
        return;
    }
    if (LCNPSBBool(_parsed[@"isManifest"], NO)) {
        _resultLabel.text = @"正在解析安装清单…";
        _resultLabel.textColor = [UIColor secondaryLabelColor];
        NSURL *manifestURL = [NSURL URLWithString:_parsed[@"url"]];
        __weak typeof(self) weakSelf = self;
        [[[NSURLSession sharedSession] dataTaskWithURL:manifestURL
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                NSURL *ipaURL = nil;
                NSString *name = nil;
                if (data.length > 0) {
                    id plist = [NSPropertyListSerialization
                        propertyListWithData:data options:0 format:NULL error:NULL];
                    NSArray *items = [plist isKindOfClass:[NSDictionary class]]
                        ? plist[@"items"] : nil;
                    NSDictionary *item = [items.firstObject isKindOfClass:
                        [NSDictionary class]] ? items.firstObject : nil;
                    for (NSDictionary *asset in item[@"assets"] ?: @[]) {
                        if ([asset[@"kind"] isEqualToString:@"software-package"]) {
                            ipaURL = [NSURL URLWithString:asset[@"url"]];
                        }
                    }
                    name = item[@"metadata"][@"title"];
                }
                if (ipaURL == nil) {
                    strongSelf.resultLabel.text = @"安装清单里没有找到 IPA 地址";
                    strongSelf.resultLabel.textColor = [UIColor systemRedColor];
                    return;
                }
                strongSelf.parsed = @{
                    @"url": ipaURL.absoluteString,
                    @"name": name ?: @"链接下载",
                    @"version": @"",
                    @"isAPK": @NO,
                };
                [strongSelf showParsed];
            });
        }] resume];
        return;
    }
    [self showParsed];
}

- (void)showParsed {
    NSURL *url = [NSURL URLWithString:_parsed[@"url"]];
    _resultLabel.text = [NSString stringWithFormat:@"%@%@\n%@",
        _parsed[@"name"] ?: @"链接下载",
        LCNPSBString(_parsed[@"version"]).length > 0
            ? [NSString stringWithFormat:@" %@", _parsed[@"version"]] : @"",
        url.absoluteString];
    _resultLabel.textColor = [UIColor secondaryLabelColor];
    _downloadButton.hidden = NO;
}

- (void)downloadTapped {
    if (_parsed[@"url"] == nil) return;
    [_store enqueueLinkURL:[NSURL URLWithString:_parsed[@"url"]]
                      name:_parsed[@"name"]
                   version:_parsed[@"version"]
                     isAPK:LCNPSBBool(_parsed[@"isAPK"], NO)];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

/// 应用详情：来源选择、截图、简介、更新说明、版本历史、信息。
@interface LCNPSBAppDetailViewController : UIViewController
@property (nonatomic, strong) LCNPSBStore *store;
@property (nonatomic, strong) NSDictionary *entry;
@property (nonatomic, weak) LCNPSourcesViewController *presenter;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) NSString *selectedSourceID;
@end

@implementation LCNPSBAppDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    _scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                   UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_scrollView];
    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    back.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    back.layer.cornerRadius = 19.0;
    [back setImage:LCNPSBSymbol(@"chevron.left", 16.0, [UIColor labelColor])
          forState:UIControlStateNormal];
    back.frame = CGRectMake(16.0, 54.0, 38.0, 38.0);
    [back addTarget:self action:@selector(backTapped)
   forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:back];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(rebuild)
            name:LCNPSBChangedNotification object:nil];
    [self rebuild];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
}

- (void)backTapped {
    [self.navigationController popViewControllerAnimated:YES];
}

- (NSDictionary *)currentEntry {
    if (_selectedSourceID.length > 0) {
        for (NSDictionary *member in [_store membersForEntry:_entry]) {
            if ([member[@"sourceID"] isEqualToString:_selectedSourceID]) return member;
        }
    }
    return [_store bestEntryForEntry:_entry];
}

- (UILabel *)sectionTitle:(NSString *)text y:(CGFloat)y width:(CGFloat)width {
    UILabel *label = LCNPSBLabel(text, 19.0, UIFontWeightBold, [UIColor labelColor]);
    label.frame = CGRectMake(20.0, y, width - 40.0, 26.0);
    [_scrollView addSubview:label];
    return label;
}

- (CGFloat)bodyText:(NSString *)text y:(CGFloat)y width:(CGFloat)width {
    UILabel *label = LCNPSBLabel(text, 15.0, UIFontWeightRegular,
                                 [UIColor labelColor]);
    label.numberOfLines = 0;
    CGSize size = [text boundingRectWithSize:CGSizeMake(width - 40.0, CGFLOAT_MAX)
        options:NSStringDrawingUsesLineFragmentOrigin
        attributes:@{NSFontAttributeName: label.font} context:nil].size;
    label.frame = CGRectMake(20.0, y, width - 40.0, ceil(size.height) + 4.0);
    [_scrollView addSubview:label];
    return y + ceil(size.height) + 18.0;
}

- (void)rebuild {
    for (UIView *subview in [_scrollView.subviews copy]) {
        [subview removeFromSuperview];
    }
    CGFloat width = self.view.bounds.size.width;
    NSDictionary *current = [self currentEntry];
    NSDictionary *app = current[@"app"];
    NSDictionary *latest = [app[@"versions"] firstObject];
    NSDictionary *state = [_store installStateForEntry:current];
    LCNPAppModel *installed = [_store installedAppForEntry:current];
    UIColor *tint = LCNPSBColorFromHex(app[@"tintColor"] ?: current[@"sourceTint"]);
    CGFloat y = 104.0;
    LCNPSBIconView *icon = [[LCNPSBIconView alloc]
        initWithFrame:CGRectMake(20.0, y, 84.0, 84.0)];
    [icon configureWithURLString:app[@"iconURL"] name:app[@"name"]
                            tint:tint localPath:nil];
    [_scrollView addSubview:icon];
    UILabel *name = LCNPSBLabel(app[@"name"], 24.0, UIFontWeightBold,
                                [UIColor labelColor]);
    name.numberOfLines = 2;
    name.frame = CGRectMake(120.0, y, width - 140.0, 58.0);
    [_scrollView addSubview:name];
    UILabel *developer = LCNPSBLabel(app[@"developerName"] ?: @"", 14.0,
                                     UIFontWeightRegular,
                                     [UIColor secondaryLabelColor]);
    developer.frame = CGRectMake(120.0, y + 58.0, width - 140.0, 20.0);
    [_scrollView addSubview:developer];
    y += 96.0;
    UILabel *version = LCNPSBLabel([NSString stringWithFormat:@"%@ · %@",
        latest[@"version"] ?: @"?", LCNPSBBytes([latest[@"size"] longLongValue])],
        14.0, UIFontWeightRegular, [UIColor secondaryLabelColor]);
    version.frame = CGRectMake(20.0, y, width - 160.0, 20.0);
    [_scrollView addSubview:version];
    LCNPSBStatePill *pill = [[LCNPSBStatePill alloc]
        initWithFrame:CGRectMake(width - 124.0, y - 6.0, 104.0, 32.0)];
    [pill configureWithState:state compact:NO];
    __weak typeof(self) weakSelf = self;
    pill.onTap = ^{
        [weakSelf.presenter handlePillTapForEntry:[weakSelf currentEntry]];
    };
    pill.onLongPress = ^{
        NSDictionary *currentState =
            [weakSelf.store installStateForEntry:[weakSelf currentEntry]];
        if (currentState[@"job"] != nil) {
            [[LCNPSBDownloadEngine sharedEngine] cancelJob:currentState[@"job"] deleteFiles:YES];
        }
    };
    [_scrollView addSubview:pill];
    y += 38.0;
    NSString *failure = state[@"message"];
    if (failure.length > 0) {
        UIView *banner = [[UIView alloc]
            initWithFrame:CGRectMake(16.0, y, width - 32.0, 48.0)];
        banner.backgroundColor = [[UIColor systemRedColor] colorWithAlphaComponent:0.14];
        banner.layer.cornerRadius = 16.0;
        UILabel *label = LCNPSBLabel(failure, 14.0, UIFontWeightMedium,
                                     [UIColor systemRedColor]);
        label.numberOfLines = 2;
        label.frame = CGRectMake(14.0, 4.0, width - 60.0, 40.0);
        [banner addSubview:label];
        [_scrollView addSubview:banner];
        y += 60.0;
    }
    if ([state[@"kind"] isEqualToString:@"locked"]) {
        UIView *banner = [[UIView alloc]
            initWithFrame:CGRectMake(16.0, y, width - 32.0, 48.0)];
        banner.backgroundColor = [[UIColor systemOrangeColor] colorWithAlphaComponent:0.16];
        banner.layer.cornerRadius = 16.0;
        UILabel *label = LCNPSBLabel(@"这个软件需要解锁后才能下载", 14.0,
                                     UIFontWeightMedium, [UIColor systemOrangeColor]);
        label.frame = CGRectMake(14.0, 4.0, width - 140.0, 40.0);
        [banner addSubview:label];
        UIButton *unlock = LCNPSBBlueCapsule(@"去解锁", nil);
        unlock.frame = CGRectMake(width - 32.0 - 92.0, 7.0, 80.0, 34.0);
        [unlock addAction:[UIAction actionWithHandler:
            ^(__kindof UIAction *action) {
                [weakSelf.presenter handlePillTapForEntry:[weakSelf currentEntry]];
            }] forControlEvents:UIControlEventTouchUpInside];
        [banner addSubview:unlock];
        [_scrollView addSubview:banner];
        y += 60.0;
    }
    NSArray *members = [_store membersForEntry:_entry];
    if (members.count > 1) {
        [self sectionTitle:[NSString stringWithFormat:@"来源（%lu）",
            (unsigned long)members.count] y:y width:width];
        y += 34.0;
        for (NSDictionary *member in members) {
            BOOL selected = [member[@"sourceID"] isEqualToString:current[@"sourceID"]];
            NSDictionary *memberApp = member[@"app"];
            NSDictionary *memberLatest = [memberApp[@"versions"] firstObject];
            BOOL locked = LCNPSBBool(memberLatest[@"locked"], NO);
            UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
            row.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
            row.layer.cornerRadius = 16.0;
            row.layer.cornerCurve = kCACornerCurveContinuous;
            row.frame = CGRectMake(16.0, y, width - 32.0, 52.0);
            UIImageView *radio = [[UIImageView alloc] initWithImage:
                LCNPSBSymbol(selected ? @"largecircle.fill.circle" : @"circle",
                             20.0, selected ? [UIColor systemBlueColor]
                                            : [UIColor tertiaryLabelColor])];
            radio.frame = CGRectMake(14.0, 15.0, 22.0, 22.0);
            [row addSubview:radio];
            UILabel *label = LCNPSBLabel([NSString stringWithFormat:@"%@ · %@%@",
                member[@"sourceName"], memberLatest[@"version"] ?: @"?",
                locked ? @" · 需解锁" : @""],
                15.0, UIFontWeightMedium, [UIColor labelColor]);
            label.frame = CGRectMake(46.0, 0, width - 110.0, 52.0);
            [row addSubview:label];
            objc_setAssociatedObject(row, @"sourceID", member[@"sourceID"],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [row addTarget:self action:@selector(sourceRowTapped:)
          forControlEvents:UIControlEventTouchUpInside];
            [_scrollView addSubview:row];
            y += 60.0;
        }
        y += 8.0;
    }
    NSArray<NSString *> *screenshots = app[@"screenshotURLs"] ?: @[];
    if (screenshots.count > 0) {
        UIScrollView *shots = [[UIScrollView alloc]
            initWithFrame:CGRectMake(0, y, width, 312.0)];
        shots.showsHorizontalScrollIndicator = NO;
        CGFloat x = 16.0;
        for (NSString *shot in screenshots) {
            LCNPSBIconView *shotView = [[LCNPSBIconView alloc]
                initWithFrame:CGRectMake(x, 0, 150.0, 300.0)];
            shotView.layer.cornerRadius = 18.0;
            [shotView configureWithURLString:shot name:app[@"name"]
                                        tint:tint localPath:nil];
            [shots addSubview:shotView];
            x += 162.0;
        }
        shots.contentSize = CGSizeMake(x + 4.0, 300.0);
        [_scrollView addSubview:shots];
        y += 328.0;
    }
    NSString *description = LCNPSBString(app[@"localizedDescription"]) ?:
                            LCNPSBString(app[@"subtitle"]);
    if (description.length > 0) {
        [self sectionTitle:@"简介" y:y width:width];
        y = [self bodyText:description y:y + 34.0 width:width];
    }
    NSString *notes = LCNPSBString(latest[@"localizedDescription"]);
    if (notes.length > 0) {
        [self sectionTitle:@"更新说明" y:y width:width];
        y = [self bodyText:notes y:y + 34.0 width:width];
    }
    NSArray *versions = app[@"versions"] ?: @[];
    if (versions.count > 0) {
        [self sectionTitle:@"版本历史" y:y width:width];
        y += 34.0;
        for (NSDictionary *versionInfo in versions) {
            UIView *row = [[UIView alloc]
                initWithFrame:CGRectMake(16.0, y, width - 32.0, 56.0)];
            row.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
            row.layer.cornerRadius = 16.0;
            row.layer.cornerCurve = kCACornerCurveContinuous;
            UILabel *label = LCNPSBLabel([NSString stringWithFormat:@"%@ · %@%@",
                versionInfo[@"version"] ?: @"?",
                LCNPSBBytes([versionInfo[@"size"] longLongValue]),
                LCNPSBString(versionInfo[@"date"]).length > 0
                    ? [NSString stringWithFormat:@" · %@",
                        LCNPSBRelativeDate(LCNPSBParseDate(versionInfo[@"date"]))]
                    : @""],
                15.0, UIFontWeightMedium, [UIColor labelColor]);
            label.frame = CGRectMake(14.0, 0, width - 150.0, 56.0);
            [row addSubview:label];
            BOOL locked = LCNPSBBool(versionInfo[@"locked"], NO);
            UIButton *download = LCNPSBBlueCapsule(locked ? @"需解锁" : @"下载", nil);
            if (locked) download.backgroundColor = [UIColor systemOrangeColor];
            download.frame = CGRectMake(width - 32.0 - 88.0, 11.0, 76.0, 34.0);
            objc_setAssociatedObject(download, @"version", versionInfo,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [download addTarget:self action:@selector(versionDownloadTapped:)
               forControlEvents:UIControlEventTouchUpInside];
            [row addSubview:download];
            [_scrollView addSubview:row];
            y += 64.0;
        }
        y += 8.0;
    }
    [self sectionTitle:@"信息" y:y width:width];
    y += 34.0;
    NSMutableArray<NSArray<NSString *> *> *infoRows = [NSMutableArray array];
    [infoRows addObject:@[@"来源", current[@"sourceName"] ?: @""]];
    if (!LCNPSBBool(app[@"isStoreApp"], NO)) {
        [infoRows addObject:@[@"包名", app[@"bundleIdentifier"] ?: @""]];
    }
    if (LCNPSBString(app[@"category"]).length > 0) {
        [infoRows addObject:@[@"类别", app[@"category"]]];
    }
    if (LCNPSBString(latest[@"minOSVersion"]).length > 0) {
        [infoRows addObject:@[@"最低系统", [NSString stringWithFormat:@"iOS %@",
            latest[@"minOSVersion"]]]];
    }
    if (installed != nil) {
        [infoRows addObject:@[@"已安装", installed.versionString ?: @""]];
    }
    for (NSArray<NSString *> *infoRow in infoRows) {
        UILabel *key = LCNPSBLabel(infoRow[0], 14.0, UIFontWeightRegular,
                                   [UIColor secondaryLabelColor]);
        key.frame = CGRectMake(20.0, y, 90.0, 22.0);
        [_scrollView addSubview:key];
        UILabel *value = LCNPSBLabel(infoRow[1], 14.0, UIFontWeightMedium,
                                     [UIColor labelColor]);
        value.frame = CGRectMake(116.0, y, width - 136.0, 22.0);
        [_scrollView addSubview:value];
        y += 28.0;
    }
    _scrollView.contentSize = CGSizeMake(width, y + 60.0);
}

- (void)sourceRowTapped:(UIButton *)sender {
    _selectedSourceID = objc_getAssociatedObject(sender, @"sourceID");
    [self rebuild];
}

- (void)versionDownloadTapped:(UIButton *)sender {
    NSDictionary *version = objc_getAssociatedObject(sender, @"version");
    if (LCNPSBBool(version[@"locked"], NO)) {
        [_presenter handlePillTapForEntry:[self currentEntry]];
        return;
    }
    [_store enqueueEntry:[self currentEntry] version:version];
    [_presenter showToast:@"已加入下载"];
}

@end

/// 源详情：描述、过滤行、解锁/错误横幅、应用列表（横幅/网格）。
@interface LCNPSBSourceDetailViewController : UIViewController
    <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) LCNPSBStore *store;
@property (nonatomic, strong) NSDictionary *record;
@property (nonatomic, weak) LCNPSourcesViewController *presenter;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSArray *rows;
@property (nonatomic, assign) NSInteger revealLimit;
@end

@implementation LCNPSBSourceDetailViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    _revealLimit = 240;
    CGFloat width = self.view.bounds.size.width;
    UIButton *back = [UIButton buttonWithType:UIButtonTypeCustom];
    back.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    back.layer.cornerRadius = 19.0;
    [back setImage:LCNPSBSymbol(@"chevron.left", 16.0, [UIColor labelColor])
          forState:UIControlStateNormal];
    back.frame = CGRectMake(16.0, 54.0, 38.0, 38.0);
    [back addTarget:self action:@selector(backTapped)
   forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:back];
    UIButton *sort = [UIButton buttonWithType:UIButtonTypeCustom];
    sort.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    sort.layer.cornerRadius = 19.0;
    [sort setTitle:[_store sortMode] == 1 ? @"最新发布" : @"默认顺序"
          forState:UIControlStateNormal];
    [sort setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    sort.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    sort.frame = CGRectMake(width - 16.0 - 38.0 - 8.0 - 96.0, 54.0, 96.0, 38.0);
    sort.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [sort addTarget:self action:@selector(sortTapped:)
   forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:sort];
    UIButton *layout = [UIButton buttonWithType:UIButtonTypeCustom];
    layout.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    layout.layer.cornerRadius = 19.0;
    [layout setImage:LCNPSBSymbol([_store layoutMode] == 1
        ? @"rectangle.grid.1x2" : @"square.grid.2x2", 16.0, [UIColor labelColor])
            forState:UIControlStateNormal];
    layout.frame = CGRectMake(width - 54.0, 54.0, 38.0, 38.0);
    layout.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [layout addTarget:self action:@selector(layoutTapped:)
     forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:layout];
    UILabel *title = LCNPSBLabel([_store sourceNameForRecord:_record], 32.0,
                                 UIFontWeightBold, [UIColor labelColor]);
    title.frame = CGRectMake(20.0, 100.0, width - 40.0, 42.0);
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:title];
    _table = [[UITableView alloc]
        initWithFrame:CGRectMake(0, 148.0, width, self.view.bounds.size.height - 148.0)
                style:UITableViewStylePlain];
    _table.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                              UIViewAutoresizingFlexibleHeight;
    _table.backgroundColor = [UIColor clearColor];
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.dataSource = self;
    _table.delegate = self;
    _table.contentInset = UIEdgeInsetsMake(0, 0, 40.0, 0);
    UIRefreshControl *refresh = [[UIRefreshControl alloc] init];
    [refresh addTarget:self action:@selector(pullRefresh:)
      forControlEvents:UIControlEventValueChanged];
    _table.refreshControl = refresh;
    [self.view addSubview:_table];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(rebuild)
            name:LCNPSBChangedNotification object:nil];
    [self rebuild];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
    [self rebuild];
}

- (void)backTapped {
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)sortTapped:(UIButton *)sender {
    NSInteger next = [_store sortMode] == 1 ? 0 : 1;
    [_store setSortMode:next];
    [sender setTitle:next == 1 ? @"最新发布" : @"默认顺序"
            forState:UIControlStateNormal];
}

- (void)layoutTapped:(UIButton *)sender {
    NSInteger next = [_store layoutMode] == 1 ? 0 : 1;
    [_store setLayoutMode:next];
    [sender setImage:LCNPSBSymbol(next == 1
        ? @"rectangle.grid.1x2" : @"square.grid.2x2", 16.0, [UIColor labelColor])
            forState:UIControlStateNormal];
}

- (void)pullRefresh:(UIRefreshControl *)refresh {
    [_store refreshRecord:_record force:YES completion:^{
        [refresh endRefreshing];
    }];
}

- (void)rebuild {
    NSMutableArray *rows = [NSMutableArray array];
    NSDictionary *payload = _store.payloads[_record[@"id"]];
    if ([_store.refreshing containsObject:_record[@"id"]]) {
        NSNumber *progress = _store.refreshProgress[_record[@"id"]];
        [rows addObject:@{@"kind": @"banner",
            @"text": progress.doubleValue > 0
                ? [NSString stringWithFormat:@"正在刷新 %ld%%",
                    (long)llround(progress.doubleValue * 100)]
                : @"正在刷新…"}];
    }
    if (LCNPSBString(_record[@"lastError"]).length > 0) {
        [rows addObject:@{@"kind": @"error",
                          @"text": _record[@"lastError"]}];
    }
    if ([_store isStoreRecord:_record]) {
        NSInteger locked = [_store lockedCountForRecord:_record];
        NSInteger downloadable = [_store downloadableCountForRecord:_record];
        if (locked > 0 || downloadable == 0) {
            [rows addObject:@{@"kind": @"unlock",
                @"text": [_store unlockStateForRecord:_record]}];
        }
    }
    NSString *description = LCNPSBString(payload[@"description"]) ?:
                            LCNPSBString(payload[@"subtitle"]);
    if (description.length > 0) {
        [rows addObject:@{@"kind": @"description", @"text": description}];
    }
    NSInteger filtered = [_store filteredCountForRecord:_record];
    if (filtered > 0) {
        [rows addObject:@{@"kind": @"filtered", @"count": @(filtered)}];
    }
    NSArray *entries = [_store entriesForRecord:_record];
    if (entries.count == 0) {
        [rows addObject:@{@"kind": @"empty"}];
    } else {
        NSArray *limited = entries.count > (NSUInteger)_revealLimit
            ? [entries subarrayWithRange:NSMakeRange(0, _revealLimit)] : entries;
        if ([_store layoutMode] == 1) {
            for (NSUInteger i = 0; i < limited.count; i += 2) {
                NSUInteger length = MIN((NSUInteger)2, limited.count - i);
                [rows addObject:@{@"kind": @"app",
                    @"entries": [limited subarrayWithRange:NSMakeRange(i, length)]}];
            }
        } else {
            for (NSDictionary *entry in limited) {
                [rows addObject:@{@"kind": @"app", @"entries": @[entry]}];
            }
        }
        if (entries.count > (NSUInteger)_revealLimit) {
            [rows addObject:@{@"kind": @"more",
                @"text": [NSString stringWithFormat:@"显示更多（还剩 %lu 个）",
                    (unsigned long)(entries.count - _revealLimit)]}];
        }
    }
    _rows = rows;
    [_table reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView
 numberOfRowsInSection:(NSInteger)section {
    return _rows.count;
}

- (CGFloat)tableView:(UITableView *)tableView
heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *kind = _rows[indexPath.row][@"kind"];
    if ([kind isEqualToString:@"app"]) {
        return [_store layoutMode] == 1 ? 112.0 : 88.0;
    }
    if ([kind isEqualToString:@"description"]) return 54.0;
    if ([kind isEqualToString:@"empty"]) return 200.0;
    return 56.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView
         cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"LCNPSBDetailCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                      reuseIdentifier:identifier];
        cell.backgroundColor = [UIColor clearColor];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    for (UIView *subview in [cell.contentView.subviews copy]) {
        [subview removeFromSuperview];
    }
    NSDictionary *row = _rows[indexPath.row];
    CGFloat width = tableView.bounds.size.width;
    CGFloat height = [self tableView:tableView heightForRowAtIndexPath:indexPath];
    NSString *kind = row[@"kind"];
    if ([kind isEqualToString:@"app"]) {
        NSArray *entries = row[@"entries"];
        BOOL grid = entries.count > 1 || [_store layoutMode] == 1;
        CGFloat cardWidth = grid ? (width - 32.0 - 10.0) / 2.0 : width - 32.0;
        for (NSUInteger i = 0; i < entries.count; i++) {
            LCNPSBCardView *card = [_presenter appCard:entries[i]
                                                 width:cardWidth
                                                height:height - 8.0
                                               compact:grid update:NO];
            card.frame = CGRectMake(16.0 + i * (cardWidth + 10.0), 4.0,
                                    cardWidth, height - 8.0);
            [cell.contentView addSubview:card];
        }
        return cell;
    }
    UIView *banner = [[UIView alloc]
        initWithFrame:CGRectMake(16.0, 4.0, width - 32.0, height - 8.0)];
    banner.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    banner.layer.cornerRadius = 16.0;
    banner.layer.cornerCurve = kCACornerCurveContinuous;
    [cell.contentView addSubview:banner];
    if ([kind isEqualToString:@"empty"]) {
        UILabel *label = LCNPSBLabel(@"这个源里暂时没有软件", 16.0,
                                     UIFontWeightSemibold, [UIColor labelColor]);
        label.textAlignment = NSTextAlignmentCenter;
        label.frame = CGRectMake(16.0, 70.0, width - 64.0, 26.0);
        [banner addSubview:label];
        return cell;
    }
    UILabel *label = LCNPSBLabel(row[@"text"] ?: @"", 14.0, UIFontWeightMedium,
                                 [UIColor labelColor]);
    label.numberOfLines = 2;
    label.frame = CGRectMake(14.0, 4.0, width - 160.0, height - 16.0);
    [banner addSubview:label];
    __weak typeof(self) weakSelf = self;
    if ([kind isEqualToString:@"error"]) {
        UIButton *detail = [UIButton buttonWithType:UIButtonTypeCustom];
        [detail setTitle:@"详情" forState:UIControlStateNormal];
        [detail setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        detail.frame = CGRectMake(width - 32.0 - 104.0, 8.0, 48.0, 32.0);
        [detail addAction:[UIAction actionWithHandler:
            ^(__kindof UIAction *action) {
                [weakSelf.presenter presentSourceError:weakSelf.record];
            }] forControlEvents:UIControlEventTouchUpInside];
        [banner addSubview:detail];
        UIButton *retry = [UIButton buttonWithType:UIButtonTypeCustom];
        [retry setTitle:@"重试" forState:UIControlStateNormal];
        [retry setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
        retry.frame = CGRectMake(width - 32.0 - 56.0, 8.0, 48.0, 32.0);
        [retry addAction:[UIAction actionWithHandler:
            ^(__kindof UIAction *action) {
                [weakSelf.store refreshRecord:weakSelf.record
                                        force:YES completion:nil];
            }] forControlEvents:UIControlEventTouchUpInside];
        [banner addSubview:retry];
    } else if ([kind isEqualToString:@"unlock"]) {
        label.textColor = [UIColor systemOrangeColor];
        UIButton *unlock = LCNPSBBlueCapsule(@"去解锁", nil);
        unlock.frame = CGRectMake(width - 32.0 - 92.0, 7.0, 80.0, 34.0);
        [unlock addAction:[UIAction actionWithHandler:
            ^(__kindof UIAction *action) {
                [weakSelf.presenter presentUnlockForRecord:weakSelf.record];
            }] forControlEvents:UIControlEventTouchUpInside];
        [banner addSubview:unlock];
    } else if ([kind isEqualToString:@"filtered"]) {
        label.text = [NSString stringWithFormat:@"已过滤 %@ 个垃圾条目",
            row[@"count"]];
        UILabel *toggleLabel = LCNPSBLabel(@"显示已过滤", 13.0, UIFontWeightRegular,
                                           [UIColor secondaryLabelColor]);
        toggleLabel.frame = CGRectMake(width - 32.0 - 150.0, 12.0, 76.0, 24.0);
        [banner addSubview:toggleLabel];
        UISwitch *toggle = [[UISwitch alloc] initWithFrame:CGRectZero];
        toggle.on = [_store showFilteredEntries];
        toggle.transform = CGAffineTransformMakeScale(0.78, 0.78);
        toggle.frame = CGRectMake(width - 32.0 - 62.0, 8.0, 51.0, 31.0);
        [toggle addAction:[UIAction actionWithHandler:
            ^(__kindof UIAction *action) {
                [weakSelf.store setShowFilteredEntries:toggle.on];
            }] forControlEvents:UIControlEventValueChanged];
        [banner addSubview:toggle];
    } else if ([kind isEqualToString:@"description"]) {
        label.frame = CGRectMake(14.0, 4.0, width - 60.0, height - 16.0);
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView
didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = _rows[indexPath.row];
    if ([row[@"kind"] isEqualToString:@"more"]) {
        _revealLimit += 240;
        [self rebuild];
    } else if ([row[@"kind"] isEqualToString:@"description"]) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:[_store sourceNameForRecord:_record]
                             message:row[@"text"]
                      preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好"
            style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

@end

@implementation LCNPSourcesViewController (Sheets)

- (void)presentAddSource {
    LCNPSBAddSourceViewController *add = [[LCNPSBAddSourceViewController alloc] init];
    add.store = self.store;
    [self presentViewController:LCNPSBSheet(add) animated:YES completion:nil];
}

- (void)presentEditSource:(NSDictionary *)record {
    LCNPSBEditSourceViewController *edit =
        [[LCNPSBEditSourceViewController alloc] init];
    edit.store = self.store;
    edit.record = record;
    [self presentViewController:LCNPSBSheet(edit) animated:YES completion:nil];
}

- (void)presentSourceError:(NSDictionary *)record {
    NSString *detail = LCNPSBString(record[@"lastErrorDetail"]) ?:
                       LCNPSBString(record[@"lastError"]) ?: @"刷新失败";
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"刷新错误" message:detail
                  preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"复制错误"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [UIPasteboard generalPasteboard].string = detail;
            [weakSelf showToast:@"已复制"];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"重试"
        style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [weakSelf.store refreshRecord:record force:YES completion:nil];
        }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"好"
        style:UIAlertActionStyleCancel handler:nil]];
    UIViewController *presenter = self.navigationController.topViewController ?: self;
    [presenter presentViewController:alert animated:YES completion:nil];
}

- (void)openSourceDetail:(NSDictionary *)record {
    LCNPSBSourceDetailViewController *detail =
        [[LCNPSBSourceDetailViewController alloc] init];
    detail.store = self.store;
    detail.record = record;
    detail.presenter = self;
    [self.navigationController pushViewController:detail animated:YES];
}

- (void)openAppDetail:(NSDictionary *)entry {
    LCNPSBAppDetailViewController *detail =
        [[LCNPSBAppDetailViewController alloc] init];
    detail.store = self.store;
    detail.entry = entry;
    detail.presenter = self;
    [self.navigationController pushViewController:detail animated:YES];
}

- (void)presentUnlockForRecord:(NSDictionary *)record {
    LCNPSBUnlockViewController *unlock =
        [[LCNPSBUnlockViewController alloc] init];
    unlock.store = self.store;
    unlock.record = record;
    UIViewController *presenter = self.navigationController.topViewController ?: self;
    [presenter presentViewController:LCNPSBSheet(unlock) animated:YES completion:nil];
}

- (void)presentTokenEditor {
    LCNPSBTokenViewController *token = [[LCNPSBTokenViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    token.onChanged = ^{
        [weakSelf reloadAll];
        if ([weakSelf.store githubUpdatesEnabled]) {
            [weakSelf.store startGitHubCheckForce:YES];
        }
    };
    [self presentViewController:LCNPSBSheet(token) animated:YES completion:nil];
}

- (void)presentLinkDownload {
    [self presentLinkDownloadWithText:@""];
}

- (void)presentLinkDownloadWithText:(NSString *)text {
    LCNPSBLinkViewController *link = [[LCNPSBLinkViewController alloc] init];
    link.store = self.store;
    link.initialText = text;
    [self presentViewController:LCNPSBSheet(link) animated:YES completion:nil];
}

@end


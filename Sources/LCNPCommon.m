// LCNPCommon.m
// LC原生插件（LC-iOSNative）v1

#import "LCNPCommon.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString *const LCNPVersion = @"1";
NSString *const LCNPDisplayName = @"LC原生插件（LC-iOSNative）";
NSString *const LCNPDefaultsPrefix = @"LCNP.";

#pragma mark - 防御式私有调用工具

BOOL LCNPClassExists(NSString *className) {
    if (className.length == 0) {
        return NO;
    }
    return NSClassFromString(className) != Nil;
}

BOOL LCNPCallBoolClassMethod(NSString *className, NSString *selectorName, BOOL fallback) {
    @try {
        Class cls = NSClassFromString(className);
        if (cls == Nil || selectorName.length == 0) {
            return fallback;
        }
        SEL selector = NSSelectorFromString(selectorName);
        if (![cls respondsToSelector:selector]) {
            return fallback;
        }
        BOOL (*function)(id, SEL) = (BOOL (*)(id, SEL))objc_msgSend;
        return function((id)cls, selector);
    } @catch (NSException *exception) {
        return fallback;
    }
}

id LCNPCallObjectClassMethod(NSString *className, NSString *selectorName) {
    @try {
        Class cls = NSClassFromString(className);
        if (cls == Nil || selectorName.length == 0) {
            return nil;
        }
        SEL selector = NSSelectorFromString(selectorName);
        if (![cls respondsToSelector:selector]) {
            return nil;
        }
        id (*function)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
        return function((id)cls, selector);
    } @catch (NSException *exception) {
        return nil;
    }
}

id LCNPCallObjectInstanceMethod(id target, NSString *selectorName) {
    @try {
        if (target == nil || selectorName.length == 0) {
            return nil;
        }
        SEL selector = NSSelectorFromString(selectorName);
        if (![target respondsToSelector:selector]) {
            return nil;
        }
        id (*function)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
        return function(target, selector);
    } @catch (NSException *exception) {
        return nil;
    }
}

BOOL LCNPCallVoidInstanceMethod(id target, NSString *selectorName) {
    @try {
        if (target == nil || selectorName.length == 0) {
            return NO;
        }
        SEL selector = NSSelectorFromString(selectorName);
        if (![target respondsToSelector:selector]) {
            return NO;
        }
        void (*function)(id, SEL) = (void (*)(id, SEL))objc_msgSend;
        function(target, selector);
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

id LCNPValueForKeySafe(id target, NSString *key) {
    @try {
        if (target == nil || key.length == 0) {
            return nil;
        }
        return [target valueForKey:key];
    } @catch (NSException *exception) {
        return nil;
    }
}

NSString *LCNPStringFromObject(id object) {
    @try {
        if ([object isKindOfClass:[NSString class]]) {
            NSString *string = (NSString *)object;
            return string.length > 0 ? string : nil;
        }
        if ([object isKindOfClass:[NSURL class]]) {
            NSString *path = [(NSURL *)object path];
            return path.length > 0 ? path : nil;
        }
        return nil;
    } @catch (NSException *exception) {
        return nil;
    }
}

#pragma mark - 图标缓存

static NSCache<NSString *, UIImage *> *LCNPIconCache(void) {
    static NSCache<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 240;
    });
    return cache;
}

static NSInteger LCNPPreferredIconStyle(void) {
    // style 0 浅色、1 深色。桌面壁纸偏深，深色模式下用深色图标，其余浅色。
    // UIScreen/traitCollection 是 UIKit，只在主线程读并缓存；后台只用上次主线程取好的值，
    // 还没取过时按浅色 0 处理，绝不在后台碰 UIKit。
    static NSInteger cachedStyle = 0;
    static BOOL hasCachedStyle = NO;
    @synchronized ([LCNPAppModel class]) {
        if ([NSThread isMainThread]) {
            @try {
                UIUserInterfaceStyle style =
                    UIScreen.mainScreen.traitCollection.userInterfaceStyle;
                cachedStyle = style == UIUserInterfaceStyleDark ? 1 : 0;
                hasCachedStyle = YES;
            } @catch (NSException *exception) {
                if (!hasCachedStyle) {
                    cachedStyle = 0;
                }
            }
        }
        return cachedStyle;
    }
}

@interface LCNPAppModel ()
- (NSString *)iconCacheKey;
- (nullable UIImage *)loadIconImage;
- (nullable UIImage *)iconImageFromBundleFiles;
- (nullable UIImage *)generatePlaceholderIconImage;
@end

#pragma mark - LCNPAppModel

@implementation LCNPAppModel

- (NSString *)iconCacheKey {
    return [NSString stringWithFormat:@"%@|%ld", self.folderName ?: @"", (long)LCNPPreferredIconStyle()];
}

- (UIImage *)cachedIconImage {
    return [LCNPIconCache() objectForKey:[self iconCacheKey]];
}

- (UIImage *)iconImage {
    UIImage *cached = [self cachedIconImage];
    if (cached != nil) {
        return cached;
    }
    if (![NSThread isMainThread]) {
        // 私有图标生成与占位图绘制都是 UIKit，后台不加载，只给占位（未生成过则空图）。
        return [self placeholderIconImage];
    }
    UIImage *image = [self loadIconImage];
    if (image != nil) {
        [LCNPIconCache() setObject:image forKey:[self iconCacheKey]];
        return image;
    }
    UIImage *placeholder = [self placeholderIconImage];
    if (placeholder != nil) {
        [LCNPIconCache() setObject:placeholder forKey:[self iconCacheKey]];
    }
    return placeholder ?: [[UIImage alloc] init];
}

- (UIImage *)loadIconImage {
    // 第一级：私有类方法 generateIconForBundleURL:style:hasBorder:
    @try {
        SEL selector = NSSelectorFromString(@"generateIconForBundleURL:style:hasBorder:");
        if (self.appURL != nil && [UIImage respondsToSelector:selector]) {
            id (*function)(id, SEL, NSURL *, NSInteger, BOOL) =
                (id (*)(id, SEL, NSURL *, NSInteger, BOOL))objc_msgSend;
            id result = function((id)[UIImage class], selector, self.appURL,
                                 LCNPPreferredIconStyle(), NO);
            if ([result isKindOfClass:[UIImage class]]) {
                UIImage *image = (UIImage *)result;
                if (image.size.width > 0 && image.size.height > 0) {
                    return image;
                }
            }
        }
    } @catch (NSException *exception) {
        // 落到下一级兜底。
    }

    // 第二级：读包内 Info.plist 的图标文件。
    @try {
        UIImage *fromFiles = [self iconImageFromBundleFiles];
        if (fromFiles != nil) {
            return fromFiles;
        }
    } @catch (NSException *exception) {
        // 落到占位图。
    }
    return nil;
}

- (UIImage *)iconImageFromBundleFiles {
    if (self.appURL == nil) {
        return nil;
    }
    NSString *infoPath = [[self.appURL URLByAppendingPathComponent:@"Info.plist"] path];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    if (![info isKindOfClass:[NSDictionary class]]) {
        return nil;
    }

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSDictionary *icons = info[@"CFBundleIcons"];
    if ([icons isKindOfClass:[NSDictionary class]]) {
        NSDictionary *primary = icons[@"CFBundlePrimaryIcon"];
        if ([primary isKindOfClass:[NSDictionary class]]) {
            id files = primary[@"CFBundleIconFiles"];
            if ([files isKindOfClass:[NSArray class]]) {
                for (id item in (NSArray *)files) {
                    if ([item isKindOfClass:[NSString class]]) {
                        [names addObject:(NSString *)item];
                    }
                }
            }
        }
    }
    id topFiles = info[@"CFBundleIconFiles"];
    if ([topFiles isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)topFiles) {
            if ([item isKindOfClass:[NSString class]]) {
                [names addObject:(NSString *)item];
            }
        }
    }
    id singleFile = info[@"CFBundleIconFile"];
    if ([singleFile isKindOfClass:[NSString class]]) {
        [names addObject:(NSString *)singleFile];
    }

    UIImage *best = nil;
    CGFloat bestPixels = 0;
    NSFileManager *fileManager = [NSFileManager defaultManager];
    for (NSString *name in names) {
        if (name.length == 0) {
            continue;
        }
        NSString *base = [name stringByDeletingPathExtension];
        NSArray<NSString *> *candidates = @[
            [NSString stringWithFormat:@"%@@3x.png", base],
            [NSString stringWithFormat:@"%@@2x.png", base],
            [NSString stringWithFormat:@"%@.png", base],
            name,
        ];
        for (NSString *candidate in candidates) {
            NSString *path = [[self.appURL URLByAppendingPathComponent:candidate] path];
            if (![fileManager fileExistsAtPath:path]) {
                continue;
            }
            UIImage *image = [UIImage imageWithContentsOfFile:path];
            if (image == nil) {
                continue;
            }
            CGFloat pixels = image.size.width * image.scale;
            if (pixels > bestPixels) {
                bestPixels = pixels;
                best = image;
            }
            break;
        }
    }
    return best;
}

- (UIImage *)placeholderIconImage {
    // 占位图所有应用共用一份，主线程生成一次后缓存，避免桌面批量建格时逐个绘制。
    static UIImage *sharedPlaceholder = nil;
    @synchronized ([LCNPAppModel class]) {
        if (sharedPlaceholder != nil) {
            return sharedPlaceholder;
        }
        if (![NSThread isMainThread]) {
            return [[UIImage alloc] init];
        }
    }
    UIImage *generated = [self generatePlaceholderIconImage];
    if (generated != nil) {
        @synchronized ([LCNPAppModel class]) {
            if (sharedPlaceholder == nil) {
                sharedPlaceholder = generated;
            }
            return sharedPlaceholder;
        }
    }
    return [[UIImage alloc] init];
}

- (UIImage *)generatePlaceholderIconImage {
    @try {
        CGSize size = CGSizeMake(180.0, 180.0);
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
        UIImage *symbol = nil;
        if (@available(iOS 13.0, *)) {
            UIImageSymbolConfiguration *configuration =
                [UIImageSymbolConfiguration configurationWithPointSize:84.0
                                                                weight:UIImageSymbolWeightRegular];
            symbol = [UIImage systemImageNamed:@"app.fill" withConfiguration:configuration];
            symbol = [symbol imageWithTintColor:[UIColor whiteColor]
                                  renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
        UIImage *result = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
            CGRect rect = CGRectMake(0.0, 0.0, size.width, size.height);
            [[UIColor colorWithRed:0.30 green:0.36 blue:0.72 alpha:1.0] setFill];
            UIRectFill(rect);
            if (symbol != nil) {
                CGSize symbolSize = symbol.size;
                CGRect symbolRect = CGRectMake((size.width - symbolSize.width) / 2.0,
                                               (size.height - symbolSize.height) / 2.0,
                                               symbolSize.width, symbolSize.height);
                [symbol drawInRect:symbolRect];
            } else {
                // 占位图是共享的，兜底字母不取某个应用的名字。
                NSString *letter = @"?";
                NSDictionary *attributes = @{
                    NSFontAttributeName: [UIFont boldSystemFontOfSize:84.0],
                    NSForegroundColorAttributeName: [UIColor whiteColor],
                };
                CGSize letterSize = [letter sizeWithAttributes:attributes];
                [letter drawAtPoint:CGPointMake((size.width - letterSize.width) / 2.0,
                                                (size.height - letterSize.height) / 2.0)
                     withAttributes:attributes];
            }
        }];
        return result;
    } @catch (NSException *exception) {
        return nil;
    }
}

@end

@interface LCNPEnv ()
+ (id)guestAppIdObject;
+ (BOOL)hasGuestMarkerObject:(id)object;
+ (NSUserDefaults *)hostGroupDefaults;
+ (BOOL)boolValueFromObject:(id)object;
+ (nullable LCNPAppModel *)modelForAppURL:(NSURL *)appURL
                              fromPrivate:(BOOL)fromPrivate
                                 excluded:(BOOL *)excluded;
+ (void)collectAppsFromDirectory:(NSURL *)directoryURL
                     fromPrivate:(BOOL)fromPrivate
                            into:(NSMutableDictionary<NSString *, LCNPAppModel *> *)bucket
                            seen:(NSMutableSet<NSString *> *)seenFolderNames;
@end

#pragma mark - LCNPEnv

@implementation LCNPEnv

#pragma mark 进程判定

+ (BOOL)isLiveProcess {
    return LCNPCallBoolClassMethod(@"NSUserDefaults", @"isLiveProcess", NO);
}

+ (id)guestAppIdObject {
    return LCNPCallObjectClassMethod(@"NSUserDefaults", @"lcGuestAppId");
}

/// lcGuestAppId / guestAppInfo 的空值（nil、空字符串、空字典）都视为「没有客体标识」。
/// 宿主进程里这两个私有方法可能返回 @"" / @{} 而不是 nil，不能因此把宿主误判成客体。
+ (BOOL)hasGuestMarkerObject:(id)object {
    if (object == nil) {
        return NO;
    }
    if ([object isKindOfClass:[NSString class]]) {
        return [(NSString *)object length] > 0;
    }
    if ([object isKindOfClass:[NSDictionary class]]) {
        return [(NSDictionary *)object count] > 0;
    }
    return YES;
}

+ (BOOL)isClassicGuestProcess {
    @try {
        if ([self isLiveProcess]) {
            return NO;
        }
        return [self hasGuestMarkerObject:[self guestAppIdObject]];
    } @catch (NSException *exception) {
        return NO;
    }
}

+ (BOOL)isHostProcess {
    @try {
        // 任一条件不满足都不是宿主，宁可不装也不误装。
        if (!LCNPClassExists(@"LCUtils")) {
            return NO;
        }
        Class defaultsClass = [NSUserDefaults class];

        SEL liveSelector = NSSelectorFromString(@"isLiveProcess");
        if (![defaultsClass respondsToSelector:liveSelector] || [self isLiveProcess]) {
            return NO;
        }
        SEL guestIdSelector = NSSelectorFromString(@"lcGuestAppId");
        if (![defaultsClass respondsToSelector:guestIdSelector] ||
            [self hasGuestMarkerObject:[self guestAppIdObject]]) {
            return NO;
        }
        SEL guestInfoSelector = NSSelectorFromString(@"guestAppInfo");
        if (![defaultsClass respondsToSelector:guestInfoSelector] ||
            [self hasGuestMarkerObject:
                LCNPCallObjectClassMethod(@"NSUserDefaults", @"guestAppInfo")]) {
            return NO;
        }
        SEL sideStoreSelector = NSSelectorFromString(@"isSideStore");
        if (![defaultsClass respondsToSelector:sideStoreSelector] ||
            LCNPCallBoolClassMethod(@"NSUserDefaults", @"isSideStore", YES)) {
            return NO;
        }
        SEL mainBundleSelector = NSSelectorFromString(@"lcMainBundle");
        if (![defaultsClass respondsToSelector:mainBundleSelector]) {
            return NO;
        }
        id mainBundleObject = LCNPCallObjectClassMethod(@"NSUserDefaults", @"lcMainBundle");
        NSString *mainBundlePath = nil;
        if ([mainBundleObject isKindOfClass:[NSBundle class]]) {
            mainBundlePath = [(NSBundle *)mainBundleObject bundlePath];
        } else {
            mainBundlePath = LCNPStringFromObject(mainBundleObject);
        }
        NSString *currentPath = [[NSBundle mainBundle] bundlePath];
        if (mainBundlePath.length == 0 || currentPath.length == 0 ||
            ![mainBundlePath isEqualToString:currentPath]) {
            return NO;
        }
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}

+ (BOOL)isSanHeYiPresent {
    return LCNPClassExists(@"LCATEntry") || LCNPClassExists(@"LCOrbitCore");
}

#pragma mark scheme 与启动

+ (NSString *)currentAppURLScheme {
    @try {
        // 收集全部候选 scheme：二合一里 CFBundleURLTypes[0] 可能是 sidestore，
        // LCUtils appUrlScheme 只取第一个，拿 sidestore 拼 livecontainer-launch
        // 会被 LC 当 SideStore 入口处理（切走/报错），全部应用都开不了。
        NSMutableArray<NSString *> *candidates = [NSMutableArray array];
        NSString *scheme = LCNPStringFromObject(
            LCNPCallObjectClassMethod(@"LCUtils", @"appUrlScheme"));
        if (scheme.length > 0) {
            [candidates addObject:scheme];
        }
        scheme = LCNPStringFromObject(
            LCNPCallObjectClassMethod(@"NSUserDefaults", @"lcAppUrlScheme"));
        if (scheme.length > 0 && ![candidates containsObject:scheme]) {
            [candidates addObject:scheme];
        }
        NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
        id urlTypes = info[@"CFBundleURLTypes"];
        if ([urlTypes isKindOfClass:[NSArray class]]) {
            for (id entry in (NSArray *)urlTypes) {
                if (![entry isKindOfClass:[NSDictionary class]]) {
                    continue;
                }
                id schemes = [(NSDictionary *)entry objectForKey:@"CFBundleURLSchemes"];
                if (![schemes isKindOfClass:[NSArray class]]) {
                    continue;
                }
                for (id item in (NSArray *)schemes) {
                    if ([item isKindOfClass:[NSString class]] &&
                        [(NSString *)item length] > 0 &&
                        ![candidates containsObject:(NSString *)item]) {
                        [candidates addObject:(NSString *)item];
                    }
                }
            }
        }
        // 优先含 livecontainer 的；其次避开 sidestore/altstore 的第一个。
        for (NSString *candidate in candidates) {
            if ([candidate.lowercaseString containsString:@"livecontainer"]) {
                return candidate;
            }
        }
        for (NSString *candidate in candidates) {
            NSString *lower = candidate.lowercaseString;
            if (![lower isEqualToString:@"sidestore"] &&
                ![lower isEqualToString:@"altstore"]) {
                return candidate;
            }
        }
        return nil;
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (NSURL *)launchURLForFolderName:(NSString *)folderName {
    @try {
        if (folderName.length == 0) {
            return nil;
        }
        NSString *scheme = [self currentAppURLScheme];
        if (scheme.length == 0) {
            return nil;
        }
        NSURLComponents *components = [[NSURLComponents alloc] init];
        components.scheme = scheme;
        components.host = @"livecontainer-launch";
        NSMutableArray<NSURLQueryItem *> *queryItems = [NSMutableArray array];
        [queryItems addObject:[NSURLQueryItem queryItemWithName:@"bundle-name"
                                                          value:folderName]];
        NSString *container = [[self pluginDefaults] stringForKey:
            [LCNPDefaultsPrefix stringByAppendingFormat:
                @"selectedContainer.%@", folderName]];
        if (container.length > 0) {
            [queryItems addObject:[NSURLQueryItem
                queryItemWithName:@"container-folder-name" value:container]];
        }
        components.queryItems = queryItems;
        return components.URL;
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (void)launchAppWithFolderName:(NSString *)folderName
                     completion:(void (^ _Nullable)(BOOL success))completion {
    NSURL *url = [self launchURLForFolderName:folderName];
    if (url == nil) {
        if (completion != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO);
            });
        }
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            [[UIApplication sharedApplication] openURL:url
                                               options:@{}
                                     completionHandler:^(BOOL success) {
                if (completion != nil) {
                    completion(success);
                }
            }];
        } @catch (NSException *exception) {
            if (completion != nil) {
                completion(NO);
            }
        }
    });
}

#pragma mark 经典客体回首页

+ (BOOL)canReturnToHostHome {
    @try {
        Class cls = NSClassFromString(@"LCSharedUtils");
        if (cls == Nil) {
            return NO;
        }
        SEL selector = NSSelectorFromString(@"launchToGuestAppWithClassicMode:");
        return [cls respondsToSelector:selector];
    } @catch (NSException *exception) {
        return NO;
    }
}


+ (NSString *)lcAppInfoPathForApp:(LCNPAppModel *)app {
    if (app == nil || app.appURL == nil) {
        return nil;
    }
    return [[app.appURL URLByAppendingPathComponent:@"LCAppInfo.plist"] path];
}

+ (NSDictionary *)appInfoDictionaryForApp:(LCNPAppModel *)app {
    @try {
        NSString *path = [self lcAppInfoPathForApp:app];
        NSDictionary *info = path.length > 0
            ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
        return [info isKindOfClass:[NSDictionary class]] ? info : @{};
    } @catch (NSException *exception) {
        return @{};
    }
}

+ (BOOL)setAppInfoValue:(id)value forKey:(NSString *)key app:(LCNPAppModel *)app {
    @try {
        NSString *path = [self lcAppInfoPathForApp:app];
        if (path.length == 0 || key.length == 0) {
            return NO;
        }
        NSMutableDictionary *info =
            [NSMutableDictionary dictionaryWithContentsOfFile:path];
        if (![info isKindOfClass:[NSMutableDictionary class]]) {
            if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
                return NO; // 读不出不硬写，免得覆盖容器/签名等键
            }
            info = [NSMutableDictionary dictionary];
        }
        if (value == nil) {
            [info removeObjectForKey:key];
        } else {
            info[key] = value;
        }
        NSError *error = nil;
        NSData *data = [NSPropertyListSerialization
            dataWithPropertyList:info
                          format:NSPropertyListBinaryFormat_v1_0
                         options:0
                           error:&error];
        if (data.length == 0 || error != nil ||
            ![data writeToFile:path atomically:YES]) {
            return NO;
        }
        NSDictionary *verify = [NSDictionary dictionaryWithContentsOfFile:path];
        if (value == nil) {
            return verify[key] == nil;
        }
        return [verify[key] isEqual:value];
    } @catch (NSException *exception) {
        return NO;
    }
}

+ (NSArray<NSDictionary *> *)containersForApp:(LCNPAppModel *)app {
    @try {
        id raw = [self appInfoDictionaryForApp:app][@"LCContainers"];
        NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
        if ([raw isKindOfClass:[NSArray class]]) {
            for (id item in (NSArray *)raw) {
                if (![item isKindOfClass:[NSDictionary class]]) {
                    continue;
                }
                NSString *folder = LCNPStringFromObject(item[@"folderName"]);
                if (folder.length == 0) {
                    continue;
                }
                NSString *name = LCNPStringFromObject(item[@"name"]);
                [result addObject:@{@"folderName": folder,
                                    @"name": name.length > 0 ? name : folder}];
            }
        }
        if (result.count == 0 && app.dataUUID.length > 0) {
            [result addObject:@{@"folderName": app.dataUUID,
                                @"name": app.dataUUID}];
        }
        return result;
    } @catch (NSException *exception) {
        return @[];
    }
}

+ (NSString *)selectedContainerFolderNameForApp:(LCNPAppModel *)app {
    @try {
        if (app.folderName.length == 0) {
            return @"";
        }
        NSString *stored = [[self pluginDefaults] stringForKey:
            [LCNPDefaultsPrefix stringByAppendingFormat:
                @"selectedContainer.%@", app.folderName]];
        NSArray<NSDictionary *> *containers = [self containersForApp:app];
        for (NSDictionary *container in containers) {
            if ([container[@"folderName"] isEqualToString:stored]) {
                return stored;
            }
        }
        return app.dataUUID ?: @"";
    } @catch (NSException *exception) {
        return app.dataUUID ?: @"";
    }
}

+ (void)setSelectedContainerFolderName:(NSString *)folderName
                                forApp:(LCNPAppModel *)app {
    @try {
        if (app.folderName.length == 0) {
            return;
        }
        NSUserDefaults *defaults = [self pluginDefaults];
        NSString *key = [LCNPDefaultsPrefix stringByAppendingFormat:
            @"selectedContainer.%@", app.folderName];
        if (folderName.length > 0) {
            [defaults setObject:folderName forKey:key];
        } else {
            [defaults removeObjectForKey:key];
        }
        [defaults synchronize];
    } @catch (NSException *exception) {
    }
}

+ (BOOL)hideApp:(LCNPAppModel *)app {
    return [self setAppInfoValue:@YES forKey:@"isHidden" app:app];
}

+ (NSUserDefaults *)pluginDefaults {
    @try {
        NSUserDefaults *defaults = [self hostGroupDefaults];
        if (defaults != nil) {
            return defaults;
        }
    } @catch (NSException *exception) {
        // 落到 standard。
    }
    return [NSUserDefaults standardUserDefaults];
}

+ (NSUserDefaults *)hostGroupDefaults {
    @try {
        id defaults = LCNPCallObjectClassMethod(@"LCUtils", @"appGroupUserDefault");
        if ([defaults isKindOfClass:[NSUserDefaults class]]) {
            return (NSUserDefaults *)defaults;
        }
        NSString *groupId = LCNPStringFromObject(
            LCNPCallObjectClassMethod(@"LCSharedUtils", @"appGroupID"));
        if (groupId.length > 0) {
            NSUserDefaults *suiteDefaults =
                [[NSUserDefaults alloc] initWithSuiteName:groupId];
            if (suiteDefaults != nil) {
                return suiteDefaults;
            }
        }
        return [NSUserDefaults standardUserDefaults];
    } @catch (NSException *exception) {
        return [NSUserDefaults standardUserDefaults];
    }
}

+ (BOOL)returnToHostHome {
    @try {
        if (![self canReturnToHostHome]) {
            return NO;
        }
        NSUserDefaults *defaults = [self hostGroupDefaults];
        [defaults setObject:@"ui" forKey:@"selected"];
        [defaults removeObjectForKey:@"selectedContainer"];
        [defaults removeObjectForKey:@"launchAppUrlScheme"];
        [defaults synchronize];

        Class cls = NSClassFromString(@"LCSharedUtils");
        SEL selector = NSSelectorFromString(@"launchToGuestAppWithClassicMode:");
        BOOL (*function)(id, SEL, NSUInteger) =
            (BOOL (*)(id, SEL, NSUInteger))objc_msgSend;
        return function((id)cls, selector, (NSUInteger)0);
    } @catch (NSException *exception) {
        return NO;
    }
}

#pragma mark 应用扫描

+ (NSURL *)privateApplicationsURL {
    @try {
        // Live2/Live3 口径：scheme 不是 livecontainer 时跳过私有目录，只扫共享。
        NSString *scheme = [[self currentAppURLScheme] lowercaseString];
        if (![scheme isEqualToString:@"livecontainer"]) {
            return nil;
        }
        NSArray<NSURL *> *documents =
            [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory
                                                   inDomains:NSUserDomainMask];
        NSURL *documentsURL = documents.firstObject;
        if (documentsURL == nil) {
            return nil;
        }
        return [documentsURL URLByAppendingPathComponent:@"Applications" isDirectory:YES];
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (NSURL *)sharedApplicationsURL {
    @try {
        NSURL *groupURL = nil;
        id groupPath = LCNPCallObjectClassMethod(@"LCSharedUtils", @"appGroupPath");
        if ([groupPath isKindOfClass:[NSURL class]]) {
            groupURL = (NSURL *)groupPath;
        } else {
            NSString *path = LCNPStringFromObject(groupPath);
            if (path.length > 0) {
                groupURL = [NSURL fileURLWithPath:path isDirectory:YES];
            }
        }
        if (groupURL == nil) {
            NSString *path = LCNPStringFromObject(
                LCNPCallObjectClassMethod(@"NSUserDefaults", @"lcAppGroupPath"));
            if (path.length > 0) {
                groupURL = [NSURL fileURLWithPath:path isDirectory:YES];
            }
        }
        if (groupURL == nil) {
            groupURL = [[NSFileManager defaultManager]
                containerURLForSecurityApplicationGroupIdentifier:
                    @"group.com.SideStore.SideStore"];
        }
        if (groupURL == nil) {
            return nil;
        }
        NSURL *liveContainerURL =
            [groupURL URLByAppendingPathComponent:@"LiveContainer" isDirectory:YES];
        return [liveContainerURL URLByAppendingPathComponent:@"Applications" isDirectory:YES];
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (BOOL)boolValueFromObject:(id)object {
    if ([object isKindOfClass:[NSNumber class]]) {
        return [(NSNumber *)object boolValue];
    }
    return NO;
}

+ (LCNPAppModel *)modelForAppURL:(NSURL *)appURL
                     fromPrivate:(BOOL)fromPrivate
                        excluded:(BOOL *)excluded {
    if (excluded != NULL) {
        *excluded = NO;
    }
    @try {
        NSString *folderName = [appURL lastPathComponent];
        if (folderName.length == 0) {
            return nil;
        }
        NSString *infoPath = [[appURL URLByAppendingPathComponent:@"Info.plist"] path];
        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
        if (![info isKindOfClass:[NSDictionary class]]) {
            info = @{};
        }
        if ([self boolValueFromObject:info[@"LC32BitTranslationLayer"]]) {
            if (excluded != NULL) {
                *excluded = YES;
            }
            return nil;
        }
        NSString *lcInfoPath = [[appURL URLByAppendingPathComponent:@"LCAppInfo.plist"] path];
        NSDictionary *lcInfo = [NSDictionary dictionaryWithContentsOfFile:lcInfoPath];
        if (![lcInfo isKindOfClass:[NSDictionary class]]) {
            lcInfo = @{};
        }
        if ([self boolValueFromObject:lcInfo[@"isHidden"]]) {
            if (excluded != NULL) {
                *excluded = YES;
            }
            return nil;
        }

        NSString *displayName = LCNPStringFromObject(info[@"CFBundleDisplayName"]);
        if (displayName.length == 0) {
            displayName = LCNPStringFromObject(info[@"CFBundleName"]);
        }
        if (displayName.length == 0) {
            displayName = LCNPStringFromObject(info[@"CFBundleExecutable"]);
        }
        if (displayName.length == 0) {
            displayName = [folderName stringByDeletingPathExtension];
        }

        LCNPAppModel *model = [[LCNPAppModel alloc] init];
        model.folderName = folderName;
        model.displayName = displayName;
        model.bundleId = LCNPStringFromObject(info[@"CFBundleIdentifier"]) ?: @"";
        model.versionString =
            LCNPStringFromObject(info[@"CFBundleShortVersionString"]) ?: @"";
        model.appURL = appURL;
        model.dataUUID = LCNPStringFromObject(lcInfo[@"LCDataUUID"]) ?: @"";
        id lastLaunched = lcInfo[@"lastLaunched"];
        model.lastLaunched = [lastLaunched isKindOfClass:[NSDate class]]
            ? (NSDate *)lastLaunched : nil;
        model.isLocked = [self boolValueFromObject:lcInfo[@"isLocked"]];
        model.isJITNeeded = [self boolValueFromObject:lcInfo[@"isJITNeeded"]];
        model.isFromPrivateDirectory = fromPrivate;
        return model;
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (void)collectAppsFromDirectory:(NSURL *)directoryURL
                     fromPrivate:(BOOL)fromPrivate
                            into:(NSMutableDictionary<NSString *, LCNPAppModel *> *)bucket
                            seen:(NSMutableSet<NSString *> *)seenFolderNames {
    if (directoryURL == nil) {
        return;
    }
    @try {
        NSFileManager *fileManager = [NSFileManager defaultManager];
        NSArray<NSURL *> *entries =
            [fileManager contentsOfDirectoryAtURL:directoryURL
                       includingPropertiesForKeys:@[NSURLIsDirectoryKey]
                                          options:NSDirectoryEnumerationSkipsHiddenFiles
                                            error:NULL];
        for (NSURL *entry in entries) {
            @try {
                if ([[entry pathExtension] caseInsensitiveCompare:@"app"] != NSOrderedSame) {
                    continue;
                }
                NSNumber *isDirectory = nil;
                [entry getResourceValue:&isDirectory
                                 forKey:NSURLIsDirectoryKey
                                  error:NULL];
                if (isDirectory != nil && !isDirectory.boolValue) {
                    continue;
                }
                NSString *folderName = [entry lastPathComponent];
                if (folderName.length == 0 ||
                    [seenFolderNames containsObject:folderName]) {
                    // 同名私有优先：私有先扫，共享同名直接跳过。
                    continue;
                }
                BOOL excluded = NO;
                LCNPAppModel *model = [self modelForAppURL:entry
                                               fromPrivate:fromPrivate
                                                  excluded:&excluded];
                if (model != nil) {
                    bucket[folderName] = model;
                    [seenFolderNames addObject:folderName];
                } else if (excluded) {
                    // 隐藏/32 位也登记占位，阻止同名共享版冒出来显示。
                    [seenFolderNames addObject:folderName];
                }
            } @catch (NSException *exception) {
                continue;
            }
        }
    } @catch (NSException *exception) {
        // 目录不存在等情况直接跳过。
    }
}

+ (NSArray<LCNPAppModel *> *)scanAppsWithPrivateApplicationsURL:(NSURL *)privateURL
                                     sharedApplicationsURL:(NSURL *)sharedURL {
    // 本方法只做文件/plist 扫描建模，可在后台队列跑；目录解析（私有 API）由调用方在主线程先取好。
    NSMutableDictionary<NSString *, LCNPAppModel *> *bucket = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *seenFolderNames = [NSMutableSet set];
    [self collectAppsFromDirectory:privateURL
                       fromPrivate:YES
                              into:bucket
                              seen:seenFolderNames];
    [self collectAppsFromDirectory:sharedURL
                       fromPrivate:NO
                              into:bucket
                              seen:seenFolderNames];

    NSMutableArray<LCNPAppModel *> *apps = [NSMutableArray arrayWithArray:bucket.allValues];
    [apps sortUsingComparator:^NSComparisonResult(LCNPAppModel *left, LCNPAppModel *right) {
        NSDate *leftDate = left.lastLaunched;
        NSDate *rightDate = right.lastLaunched;
        if (leftDate != nil && rightDate != nil) {
            NSComparisonResult byDate = [rightDate compare:leftDate];
            if (byDate != NSOrderedSame) {
                return byDate;
            }
        } else if (leftDate != nil) {
            return NSOrderedAscending;
        } else if (rightDate != nil) {
            return NSOrderedDescending;
        }
        return [left.displayName localizedStandardCompare:right.displayName ?: @""];
    }];

    // 不在后台预热图标：图标生成涉及 UIKit 与私有方法，回主线程分片加载（见桌面刷新）。
    return [apps copy];
}

+ (NSArray<LCNPAppModel *> *)scanApps {
    return [self scanAppsWithPrivateApplicationsURL:[self privateApplicationsURL]
                                sharedApplicationsURL:[self sharedApplicationsURL]];
}

#pragma mark 场景与窗口

+ (UIWindowScene *)foregroundWindowScene {
    @try {
        UIWindowScene *inactiveScene = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            if (windowScene.activationState == UISceneActivationStateForegroundActive) {
                return windowScene;
            }
            if (windowScene.activationState == UISceneActivationStateForegroundInactive &&
                inactiveScene == nil) {
                inactiveScene = windowScene;
            }
        }
        return inactiveScene;
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (NSArray<UIWindow *> *)allWindows {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    @try {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            [windows addObjectsFromArray:((UIWindowScene *)scene).windows];
        }
    } @catch (NSException *exception) {
        // 返回已收集部分。
    }
    return windows;
}

+ (UIWindow *)currentKeyWindow {
    @try {
        for (UIWindow *window in [self allWindows]) {
            if (window.isKeyWindow) {
                return window;
            }
        }
        return nil;
    } @catch (NSException *exception) {
        return nil;
    }
}

@end

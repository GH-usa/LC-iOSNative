#import "LCNPNativeUninstall.h"
#import "LCNPCommon.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>
#import <stdlib.h>

static UIViewController *LCNPUNativeRootVC(NSInteger *outCount) {
    NSArray<UIWindow *> *windows = [LCNPEnv allWindows];
    if (outCount != NULL) {
        *outCount = (NSInteger)windows.count;
    }
    for (UIWindow *window in windows) {
        if (window.hidden || window.rootViewController == nil) {
            continue;
        }
        if (window.windowLevel > UIWindowLevelNormal) {
            continue;
        }
        if ([NSStringFromClass([window.rootViewController class]) hasPrefix:@"LCNP"]) {
            continue;
        }
        return window.rootViewController;
    }
    return nil;
}

static void LCNPUCollectVCs(UIViewController *vc, NSMutableArray *out) {
    if (vc == nil) {
        return;
    }
    [out addObject:vc];
    for (UIViewController *child in vc.childViewControllers) {
        LCNPUCollectVCs(child, out);
    }
    LCNPUCollectVCs(vc.presentedViewController, out);
}

static NSString *LCNPUTrim(NSString *text) {
    if (text.length == 0) {
        return @"";
    }
    return [text stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL LCNPUViewHasLabelText(UIView *view, NSString *text) {
    if (view == nil) {
        return NO;
    }
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *labelText = LCNPUTrim(((UILabel *)view).text);
        if (labelText.length > 0 && [labelText caseInsensitiveCompare:text] == NSOrderedSame) {
            return YES;
        }
    }
    for (UIView *subview in view.subviews) {
        if (LCNPUViewHasLabelText(subview, text)) {
            return YES;
        }
    }
    return NO;
}

static void LCNPUCollectLabelTexts(UIView *view, NSMutableArray<NSString *> *out, NSInteger limit) {
    if (view == nil || (NSInteger)out.count >= limit) {
        return;
    }
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *labelText = LCNPUTrim(((UILabel *)view).text);
        if (labelText.length > 0) {
            [out addObject:labelText];
        }
    }
    for (UIView *subview in view.subviews) {
        LCNPUCollectLabelTexts(subview, out, limit);
    }
}

static UIAction *LCNPUFindDestructiveAction(NSArray<UIMenuElement *> *elements) {
    for (UIMenuElement *element in elements) {
        if ([element isKindOfClass:[UIAction class]]) {
            UIAction *action = (UIAction *)element;
            if (action.attributes & UIMenuElementAttributesDestructive) {
                return action;
            }
        } else if ([element isKindOfClass:[UIMenu class]]) {
            UIAction *found = LCNPUFindDestructiveAction(((UIMenu *)element).children);
            if (found != nil) {
                return found;
            }
        }
    }
    return nil;
}

static id LCNPUActionHandlerBlock(UIAction *action) {
    @try {
        id handler = [action valueForKey:@"handler"];
        if (handler != nil) {
            return handler;
        }
    } @catch (NSException *exception) {
    }
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList([UIAction class], &count);
    id block = nil;
    for (unsigned int index = 0; index < count; index++) {
        const char *name = ivar_getName(ivars[index]);
        const char *type = ivar_getTypeEncoding(ivars[index]);
        if (name == NULL || strstr(name, "handler") == NULL) {
            continue;
        }
        if (type == NULL || type[0] != '@') {
            continue;
        }
        id value = object_getIvar(action, ivars[index]);
        if (value != nil) {
            block = value;
            break;
        }
    }
    if (ivars != NULL) {
        free(ivars);
    }
    return block;
}

static BOOL LCNPUViewHasLabelContaining(UIView *view, NSString *text) {
    if (view == nil || text.length == 0) {
        return NO;
    }
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *labelText = LCNPUTrim(((UILabel *)view).text);
        if (labelText.length > 0 &&
            [labelText rangeOfString:text options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if (LCNPUViewHasLabelContaining(sub, text)) {
            return YES;
        }
    }
    return NO;
}

/// 触发后用来确认「LC 真的把确认框弹出来了」；否则回退文字引导。
BOOL LCNPNativeAlertIsPresented(void) {
    for (UIWindow *window in [LCNPEnv allWindows]) {
        if (window.hidden || window.rootViewController == nil) {
            continue;
        }
        UIViewController *vc = window.rootViewController;
        while (vc != nil) {
            if ([vc isKindOfClass:[UIAlertController class]] && vc.view.window != nil) {
                return YES;
            }
            vc = vc.presentedViewController;
        }
    }
    return NO;
}

BOOL LCNPNativeUninstallTriggerForAppNameDetailed(NSString *displayName, NSString **outReason) {
    if (outReason != NULL) {
        *outReason = nil;
    }
    displayName = LCNPUTrim(displayName);
    if (displayName.length == 0) {
        if (outReason != NULL) {
            *outReason = @"no-name";
        }
        return NO;
    }
    NSInteger windowCount = 0;
    UIViewController *root = LCNPUNativeRootVC(&windowCount);
    if (root == nil) {
        if (outReason != NULL) {
            *outReason = [NSString stringWithFormat:@"no-window(%ld)", (long)windowCount];
        }
        return NO;
    }
    NSMutableArray *vcs = [NSMutableArray array];
    LCNPUCollectVCs(root, vcs);
    NSMutableArray<UIViewController *> *banners = [NSMutableArray array];
    NSMutableArray<NSString *> *bannerClasses = [NSMutableArray array];
    for (UIViewController *vc in vcs) {
        NSString *className = NSStringFromClass([vc class]);
        if (![className containsString:@"Banner"]) {
            continue;
        }
        [banners addObject:vc];
        if (![bannerClasses containsObject:className]) {
            [bannerClasses addObject:className];
        }
    }
    if (banners.count == 0) {
        if (outReason != NULL) {
            *outReason = [NSString stringWithFormat:@"no-banner(vc=%ld)", (long)vcs.count];
        }
        return NO;
    }
    SEL menuSelector = NSSelectorFromString(@"contextMenuInteraction:configurationForMenuAtLocation:");
    UIViewController *target = nil;
    for (UIViewController *vc in vcs) {
        if (![vc respondsToSelector:menuSelector]) {
            continue;
        }
        if (LCNPUViewHasLabelText(vc.view, displayName)) {
            target = vc;
            break;
        }
    }
    // 名字被 LC 加工过（后缀/空格）时退一步用包含匹配。
    if (target == nil) {
        for (UIViewController *vc in vcs) {
            if (![vc respondsToSelector:menuSelector]) {
                continue;
            }
            if (LCNPUViewHasLabelContaining(vc.view, displayName)) {
                target = vc;
                break;
            }
        }
    }
    if (target == nil) {
        NSMutableArray<NSString *> *labels = [NSMutableArray array];
        LCNPUCollectLabelTexts(banners.firstObject.view, labels, 3);
        if (outReason != NULL) {
            *outReason = [NSString stringWithFormat:@"no-label(%@ | want=%@)",
                          [labels componentsJoinedByString:@"/"], displayName];
        }
        return NO;
    }
    SEL selector = menuSelector;
    if (![target respondsToSelector:selector]) {
        if (outReason != NULL) {
            *outReason = [NSString stringWithFormat:@"no-selector(%@)",
                          NSStringFromClass([target class])];
        }
        return NO;
    }
    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 4 || signature.methodReturnType[0] != '@') {
        if (outReason != NULL) {
            *outReason = @"bad-signature";
        }
        return NO;
    }
    id config = nil;
    @try {
        id interaction = nil;
        for (id candidate in target.view.interactions) {
            if ([candidate isKindOfClass:[UIContextMenuInteraction class]]) {
                interaction = candidate;
                break;
            }
        }
        typedef id (*LCNPUConfigIMP)(id, SEL, id, CGPoint);
        config = ((LCNPUConfigIMP)(void *)objc_msgSend)(target, selector, interaction, CGPointZero);
    } @catch (NSException *exception) {
        config = nil;
    }
    if (config == nil) {
        if (outReason != NULL) {
            *outReason = @"no-config";
        }
        return NO;
    }
    id provider = nil;
    @try {
        provider = [config valueForKey:@"actionProvider"];
    } @catch (NSException *exception) {
        provider = nil;
    }
    if (provider == nil) {
        if (outReason != NULL) {
            *outReason = @"no-provider";
        }
        return NO;
    }
    UIMenu *menu = nil;
    @try {
        UIMenu *(^actionProvider)(NSArray<UIMenuElement *> *) = provider;
        menu = actionProvider(@[]);
    } @catch (NSException *exception) {
        menu = nil;
    }
    if (menu == nil) {
        if (outReason != NULL) {
            *outReason = @"no-menu";
        }
        return NO;
    }
    UIAction *uninstall = LCNPUFindDestructiveAction(menu.children);
    if (uninstall == nil) {
        if (outReason != NULL) {
            *outReason = [NSString stringWithFormat:@"no-action(menu=%lu)",
                          (unsigned long)menu.children.count];
        }
        return NO;
    }
    id handler = LCNPUActionHandlerBlock(uninstall);
    Class blockClass = NSClassFromString(@"NSBlock");
    if (handler == nil || blockClass == Nil || ![handler isKindOfClass:blockClass]) {
        if (outReason != NULL) {
            *outReason = @"no-handler";
        }
        return NO;
    }
    @try {
        void (^runAction)(UIAction *) = handler;
        runAction(uninstall);
    } @catch (NSException *exception) {
        if (outReason != NULL) {
            NSString *reason = exception.reason ?: @"?";
            if (reason.length > 60) {
                reason = [reason substringToIndex:60];
            }
            *outReason = [NSString stringWithFormat:@"handler-threw(%@)", reason];
        }
        return NO;
    }
    return YES;
}

BOOL LCNPNativeUninstallTriggerForAppName(NSString *displayName) {
    return LCNPNativeUninstallTriggerForAppNameDetailed(displayName, NULL);
}
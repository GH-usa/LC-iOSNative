#import "LCNPNativeUninstall.h"
#import "LCNPCommon.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <string.h>

static UIViewController *_Nullable LCNPUHostRootViewController(void) {
    for (UIWindow *window in [LCNPEnv allWindows]) {
        if (window.hidden || window.rootViewController == nil) {
            continue;
        }
        if (window.windowLevel > UIWindowLevelNormal) {
            continue;
        }
        NSString *rootClass = NSStringFromClass([window.rootViewController class]);
        if ([rootClass hasPrefix:@"LCNP"]) {
            continue;
        }
        return window.rootViewController;
    }
    return nil;
}

static void LCNPUCollectControllers(UIViewController *controller, NSMutableArray<UIViewController *> *out) {
    if (controller == nil) {
        return;
    }
    [out addObject:controller];
    NSArray<UIViewController *> *children = controller.childViewControllers;
    for (UIViewController *child in children) {
        LCNPUCollectControllers(child, out);
    }
    if (controller.presentedViewController != nil) {
        LCNPUCollectControllers(controller.presentedViewController, out);
    }
}

static BOOL LCNPUViewContainsLabelText(UIView *view, NSString *text) {
    if (view == nil) {
        return NO;
    }
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        NSString *labelText = [label.text stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (labelText.length > 0 && [labelText isEqualToString:text]) {
            return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if (LCNPUViewContainsLabelText(sub, text)) {
            return YES;
        }
    }
    return NO;
}

static UIAction *_Nullable LCNPUFindDestructiveAction(NSArray<UIMenuElement *> *elements) {
    for (UIMenuElement *element in elements) {
        if ([element isKindOfClass:[UIAction class]]) {
            UIAction *action = (UIAction *)element;
            if ((action.attributes & UIMenuElementAttributesDestructive) != 0) {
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

static id _Nullable LCNPUActionHandlerBlock(UIAction *action) {
    @try {
        id handler = [action valueForKey:@"handler"];
        if (handler != nil) {
            return handler;
        }
    } @catch (NSException *exception) {
    }
    unsigned int count = 0;
    Ivar *ivars = class_copyIvarList([UIAction class], &count);
    id handler = nil;
    for (unsigned int i = 0; i < count; i++) {
        const char *name = ivar_getName(ivars[i]);
        const char *type = ivar_getTypeEncoding(ivars[i]);
        if (name == NULL || strstr(name, "handler") == NULL) {
            continue;
        }
        if (type == NULL || type[0] != '@') {
            continue;
        }
        {
            id value = object_getIvar(action, ivars[i]);
            if (value != nil) {
                handler = value;
                break;
            }
        }
    }
    if (ivars != NULL) {
        free(ivars);
    }
    return handler;
}

BOOL LCNPNativeUninstallTriggerForAppName(NSString *displayName) {
    displayName = [displayName stringByTrimmingCharactersInSet:
        [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (displayName.length == 0) {
        return NO;
    }
    UIViewController *root = LCNPUHostRootViewController();
    if (root == nil) {
        return NO;
    }
    NSMutableArray<UIViewController *> *controllers = [NSMutableArray array];
    LCNPUCollectControllers(root, controllers);

    UIViewController *banner = nil;
    for (UIViewController *controller in controllers) {
        NSString *className = NSStringFromClass([controller class]);
        if ([className rangeOfString:@"LCAppBannerViewController"].location == NSNotFound) {
            continue;
        }
        if (!LCNPUViewContainsLabelText(controller.view, displayName)) {
            continue;
        }
        banner = controller;
        break;
    }
    if (banner == nil) {
        return NO;
    }

    SEL configSelector = NSSelectorFromString(@"contextMenuInteraction:configurationForMenuAtLocation:");
    if (![banner respondsToSelector:configSelector]) {
        return NO;
    }
    NSMethodSignature *signature = [banner methodSignatureForSelector:configSelector];
    if (signature == nil || signature.numberOfArguments < 4) {
        return NO;
    }
    const char *returnType = signature.methodReturnType;
    if (returnType == NULL || returnType[0] != '@') {
        return NO;
    }

    id interaction = nil;
    for (id candidate in banner.view.interactions) {
        if ([candidate isKindOfClass:[UIContextMenuInteraction class]]) {
            interaction = candidate;
            break;
        }
    }

    id config = nil;
    @try {
        typedef id (*LCNPUConfigIMP)(id, SEL, id, CGPoint);
        config = ((LCNPUConfigIMP)(void *)objc_msgSend)(banner, configSelector, interaction, CGPointZero);
    } @catch (NSException *exception) {
        config = nil;
    }
    if (config == nil) {
        return NO;
    }
    id provider = nil;
    @try {
        provider = [config valueForKey:@"actionProvider"];
    } @catch (NSException *exception) {
        provider = nil;
    }
    if (provider == nil) {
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
        return NO;
    }
    UIAction *uninstallAction = LCNPUFindDestructiveAction(menu.children);
    if (uninstallAction == nil) {
        return NO;
    }
    id handler = LCNPUActionHandlerBlock(uninstallAction);
    Class blockClass = NSClassFromString(@"NSBlock");
    if (handler == nil || blockClass == Nil || ![handler isKindOfClass:blockClass]) {
        return NO;
    }
    @try {
        void (^runAction)(UIAction *) = handler;
        runAction(uninstallAction);
    } @catch (NSException *exception) {
        return NO;
    }
    return YES;
}
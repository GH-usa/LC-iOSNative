#import "LCNPNativeUninstall.h"
#import "LCNPCommon.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import <string.h>
#import <math.h>
#import <stdlib.h>

static NSString *LCNPUTrim(NSString *text) {
    if (![text isKindOfClass:[NSString class]]) {
        return @"";
    }
    return [text stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static UIViewController *LCNPUNativeRootVC(NSInteger *outWindowCount) {
    NSArray<UIWindow *> *windows = [LCNPEnv allWindows];
    if (outWindowCount != NULL) {
        *outWindowCount = (NSInteger)windows.count;
    }
    for (UIWindow *window in windows) {
        if (window.hidden || window.rootViewController == nil) {
            continue;
        }
        if (window.windowLevel > UIWindowLevelNormal) {
            continue;
        }
        NSString *className = NSStringFromClass([window.rootViewController class]);
        if ([className hasPrefix:@"LCNP"]) {
            continue;
        }
        return window.rootViewController;
    }
    return nil;
}

static void LCNPUCollectVCs(UIViewController *vc, NSMutableArray<UIViewController *> *out) {
    if (vc == nil) {
        return;
    }
    [out addObject:vc];
    for (UIViewController *child in vc.childViewControllers) {
        LCNPUCollectVCs(child, out);
    }
    if (vc.presentedViewController != nil) {
        LCNPUCollectVCs(vc.presentedViewController, out);
    }
}

static BOOL LCNPUViewHasLabelText(UIView *view, NSString *text) {
    if (view == nil || text.length == 0) {
        return NO;
    }
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *labelText = LCNPUTrim(((UILabel *)view).text);
        if (labelText.length > 0 &&
            [labelText caseInsensitiveCompare:text] == NSOrderedSame) {
            return YES;
        }
    }
    for (UIView *sub in view.subviews) {
        if (LCNPUViewHasLabelText(sub, text)) {
            return YES;
        }
    }
    return NO;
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

static void LCNPUCollectLabelTexts(UIView *view, NSMutableArray<NSString *> *out, NSInteger limit) {
    if (view == nil || out.count >= (NSUInteger)limit) {
        return;
    }
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *text = LCNPUTrim(((UILabel *)view).text);
        if (text.length > 0 && text.length <= 60 && ![out containsObject:text]) {
            [out addObject:text];
        }
    }
    for (UIView *sub in view.subviews) {
        LCNPUCollectLabelTexts(sub, out, limit);
    }
}static UIViewController *LCNPUMatchTarget(NSArray<UIViewController *> *vcs,
                                          NSString *name,
                                          NSString *bundleId) {
    SEL menuSelector = NSSelectorFromString(@"contextMenuInteraction:configurationForMenuAtLocation:");
    for (UIViewController *vc in vcs) {
        if (![vc respondsToSelector:menuSelector]) {
            continue;
        }
        if (name.length > 0 && LCNPUViewHasLabelText(vc.view, name)) {
            return vc;
        }
    }
    if (bundleId.length > 0) {
        for (UIViewController *vc in vcs) {
            if (![vc respondsToSelector:menuSelector]) {
                continue;
            }
            if (LCNPUViewHasLabelContaining(vc.view, bundleId)) {
                return vc;
            }
        }
    }
    if (name.length >= 2) {
        for (UIViewController *vc in vcs) {
            if (![vc respondsToSelector:menuSelector]) {
                continue;
            }
            if (LCNPUViewHasLabelContaining(vc.view, name)) {
                return vc;
            }
        }
    }
    return nil;
}

/// 原生 App 列表不是 List，而是 SwiftUI 的 ScrollView + LazyVStack，
/// 所以要找的是页面里最大的 UIScrollView（UICollectionView 也是它的子类）。
static UIScrollView *LCNPUNativeList(void) {
    NSInteger windowCount = 0;
    UIViewController *root = LCNPUNativeRootVC(&windowCount);
    if (root == nil) {
        return nil;
    }
    UIScrollView *best = nil;
    CGFloat bestScore = 0;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root.view];
    while (stack.count > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view isKindOfClass:[UIScrollView class]] && view.window != nil) {
            UIScrollView *scrollView = (UIScrollView *)view;
            CGFloat height = CGRectGetHeight(scrollView.bounds);
            CGFloat scrollable = MAX(0, scrollView.contentSize.height - height);
            if (height >= 100 && scrollable >= 40) {
                CGFloat score = scrollView.bounds.size.width * height + scrollable;
                if (score > bestScore) {
                    bestScore = score;
                    best = scrollView;
                }
            }
        }
        for (UIView *sub in view.subviews) {
            [stack addObject:sub];
        }
    }
    return best;
}

static UIAction *LCNPUFindDestructiveAction(NSArray<UIMenuElement *> *elements) {
    for (UIMenuElement *element in elements) {
        if ([element isKindOfClass:[UIAction class]] &&
            ((UIAction *)element).attributes == UIMenuElementAttributesDestructive) {
            return (UIAction *)element;
        }
        if ([element isKindOfClass:[UIMenu class]]) {
            UIAction *nested = LCNPUFindDestructiveAction(((UIMenu *)element).children);
            if (nested != nil) {
                return nested;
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
}static BOOL LCNPUInvokeUninstall(UIViewController *target, NSString **outReason) {
    SEL selector = NSSelectorFromString(@"contextMenuInteraction:configurationForMenuAtLocation:");
    if (![target respondsToSelector:selector]) {
        if (outReason) *outReason = [NSString stringWithFormat:@"no-selector(%@)", NSStringFromClass([target class])];
        return NO;
    }
    NSMethodSignature *signature = [target methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 4 || signature.methodReturnType[0] != '@') {
        if (outReason) *outReason = @"bad-signature";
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
        if (outReason) *outReason = @"no-config";
        return NO;
    }
    id provider = nil;
    @try {
        provider = [config valueForKey:@"actionProvider"];
    } @catch (NSException *exception) {
        provider = nil;
    }
    if (provider == nil) {
        if (outReason) *outReason = @"no-provider";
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
        if (outReason) *outReason = @"no-menu";
        return NO;
    }
    UIAction *action = LCNPUFindDestructiveAction(menu.children);
    if (action == nil) {
        if (outReason) *outReason = [NSString stringWithFormat:@"no-action(menu=%lu)", (unsigned long)menu.children.count];
        return NO;
    }
    id handler = LCNPUActionHandlerBlock(action);
    Class blockClass = NSClassFromString(@"NSBlock");
    if (handler == nil || blockClass == Nil || ![handler isKindOfClass:blockClass]) {
        if (outReason) *outReason = @"no-handler";
        return NO;
    }
    @try {
        void (^runAction)(UIAction *) = handler;
        runAction(action);
    } @catch (NSException *exception) {
        if (outReason) *outReason = [NSString stringWithFormat:@"handler-threw(%@)", exception.reason ?: @"?"];
        return NO;
    }
    return YES;
}

static UIScrollView *gLCNPUScrollList = nil;
static NSInteger gLCNPUScrollStep = -1;
static CGFloat gLCNPUScrollStepSize = 0;
static NSInteger gLCNPUScrollMaxStep = -1;

static BOOL gLCNPUNativeSearchActive = NO;

/// 找到原生 .searchable 的搜索框（UISearchBar 及其内部 UITextField）。
static UISearchBar *LCNPUNativeSearchBar(UITextField **outField) {
    if (outField != NULL) {
        *outField = nil;
    }
    NSInteger windowCount = 0;
    UIViewController *root = LCNPUNativeRootVC(&windowCount);
    if (root == nil) {
        return nil;
    }
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root.view];
    while (stack.count > 0) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if ([view isKindOfClass:[UISearchBar class]]) {
            UISearchBar *bar = (UISearchBar *)view;
            if (bar.window == nil) {
                continue;
            }
            UITextField *field = nil;
            if ([bar respondsToSelector:@selector(searchTextField)]) {
                field = bar.searchTextField;
            }
            if (field == nil) {
                field = [bar valueForKey:@"searchField"];
            }
            if (field != nil) {
                if (outField != NULL) {
                    *outField = field;
                }
                return bar;
            }
        }
        for (UIView *sub in view.subviews) {
            [stack addObject:sub];
        }
    }
    return nil;
}

static void LCNPUNativeSearchApply(UISearchBar *bar, UITextField *field, NSString *text) {
    [bar setText:text];
    [field setText:text];
    id delegate = bar.delegate;
    if ([delegate respondsToSelector:@selector(searchBar:textDidChange:)]) {
        [delegate searchBar:bar textDidChange:text];
    }
    [field sendActionsForControlEvents:UIControlEventEditingChanged];
}

/// 原生列表是 SwiftUI 的 LazyVStack：目标 App 不在窗口里时不会被创建。
/// 用 .searchable 的搜索框按 bundleId 过滤（0.2s 防抖），让目标行立刻出现。
BOOL LCNPNativeSearchListForApp(NSString *displayName, NSString *bundleId) {
    NSString *query = bundleId.length > 0 ? bundleId : displayName;
    if (query.length == 0) {
        return NO;
    }
    UITextField *field = nil;
    UISearchBar *bar = LCNPUNativeSearchBar(&field);
    if (bar == nil || field == nil) {
        return NO;
    }
    LCNPUNativeSearchApply(bar, field, query);
    gLCNPUNativeSearchActive = YES;
    return YES;
}

/// 清掉搜索过滤，恢复原生列表的完整内容（确认框流程走完后才能调）。
void LCNPNativeSearchListClear(void) {
    if (!gLCNPUNativeSearchActive) {
        return;
    }
    gLCNPUNativeSearchActive = NO;
    UITextField *field = nil;
    UISearchBar *bar = LCNPUNativeSearchBar(&field);
    if (bar == nil || field == nil) {
        return;
    }
    LCNPUNativeSearchApply(bar, field, @"");
}

/// 卸载流程结束后把搜索框恢复，避免原生列表一直停在过滤状态。
void LCNPNativeScheduleSearchCleanup(NSString *bundlePath) {
    if (!gLCNPUNativeSearchActive) {
        return;
    }
    __block NSInteger ticks = 0;
    __block NSTimeInterval lastAlertSeen = 0;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
        ticks++;
        NSTimeInterval now = CACurrentMediaTime();
        if (LCNPNativeAlertIsPresented()) {
            lastAlertSeen = now;
            return;
        }
        BOOL appGone = bundlePath.length > 0
            && ![[NSFileManager defaultManager] fileExistsAtPath:bundlePath];
        BOOL cancelled = (lastAlertSeen > 0 && (now - lastAlertSeen) > 6.0);
        if (appGone || cancelled || ticks > 240) {
            [t invalidate];
            LCNPNativeSearchListClear();
        }
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
}

void LCNPNativeScrollListReset(void) {
    gLCNPUScrollList = nil;
    gLCNPUScrollStep = -1;
    gLCNPUScrollStepSize = 0;
    gLCNPUScrollMaxStep = -1;
}

BOOL LCNPNativeScrollListAdvance(void) {
    if (gLCNPUScrollList == nil || gLCNPUScrollList.window == nil) {
        gLCNPUScrollList = LCNPUNativeList();
        gLCNPUScrollStep = -1;
        if (gLCNPUScrollList == nil) {
            return NO;
        }
        CGFloat height = CGRectGetHeight(gLCNPUScrollList.bounds);
        if (height < 100) {
            height = 600;
        }
        gLCNPUScrollStepSize = MAX(140.0, height * 0.86);
        CGFloat maxY = MAX(0.0, gLCNPUScrollList.contentSize.height - height);
        gLCNPUScrollMaxStep = (NSInteger)floor(maxY / gLCNPUScrollStepSize);
    }
    // LazyVStack 的 contentSize 会随着行被实例化而变大，每次都要重算。
    CGFloat height = CGRectGetHeight(gLCNPUScrollList.bounds);
    CGFloat maxY = MAX(0.0, gLCNPUScrollList.contentSize.height - height);
    gLCNPUScrollStepSize = MAX(140.0, height * 0.86);
    gLCNPUScrollMaxStep = (NSInteger)floor(maxY / gLCNPUScrollStepSize);
    NSInteger next = gLCNPUScrollStep + 1;
    if (next > gLCNPUScrollMaxStep) {
        return NO;
    }
    CGPoint offset = CGPointMake(0, MIN(next * gLCNPUScrollStepSize, maxY));
    [gLCNPUScrollList setContentOffset:offset animated:NO];
    [gLCNPUScrollList layoutIfNeeded];
    gLCNPUScrollStep = next;
    return YES;
}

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
}BOOL LCNPNativeUninstallTriggerForAppIdentity(NSString *displayName,
                                              NSString *bundleId,
                                              NSString **outReason) {
    if (outReason) {
        *outReason = nil;
    }
    NSString *name = LCNPUTrim(displayName);
    NSInteger windowCount = 0;
    UIViewController *root = LCNPUNativeRootVC(&windowCount);
    if (root == nil) {
        if (outReason) *outReason = [NSString stringWithFormat:@"no-window(%ld)", (long)windowCount];
        return NO;
    }
    NSMutableArray<UIViewController *> *vcs = [NSMutableArray array];
    LCNPUCollectVCs(root, vcs);
    UIViewController *target = LCNPUMatchTarget(vcs, name, bundleId);
    if (target == nil) {
        SEL menuSelector = NSSelectorFromString(@"contextMenuInteraction:configurationForMenuAtLocation:");
        NSMutableArray<NSString *> *labels = [NSMutableArray array];
        for (UIViewController *vc in vcs) {
            if (![vc respondsToSelector:menuSelector]) {
                continue;
            }
            LCNPUCollectLabelTexts(vc.view, labels, 3);
            if (labels.count > 0) {
                break;
            }
        }
        NSString *shown = labels.count > 0 ? [labels componentsJoinedByString:@"/"] : @"-";
        if (outReason) {
            *outReason = [NSString stringWithFormat:@"no-label(%@ | want=%@ | id=%@ | vc=%ld)",
                          shown, name.length > 0 ? name : @"-",
                          bundleId.length > 0 ? bundleId : @"-", (long)vcs.count];
        }
        return NO;
    }
    return LCNPUInvokeUninstall(target, outReason);
}

BOOL LCNPNativeUninstallTriggerForAppNameDetailed(NSString *displayName, NSString **outReason) {
    return LCNPNativeUninstallTriggerForAppIdentity(displayName, nil, outReason);
}

BOOL LCNPNativeUninstallTriggerForAppName(NSString *displayName) {
    return LCNPNativeUninstallTriggerForAppIdentity(displayName, nil, NULL);
}
#import "LCNPBeadSettings.h"
#import "LCNPCommon.h"
#import "LCNPFloatingBall.h"
#import "LCNPSettings.h"
#import <float.h>

typedef NS_ENUM(NSInteger, LCNPBeadRow) {
    LCNPBeadRowTrigger = 0,   // 唤出方式：折叠微珠 / 边缘手势
    LCNPBeadRowEdge,          // 边缘条贴哪边
    LCNPBeadRowStyle,         // 微珠样式
    LCNPBeadRowSize,          // 微珠尺寸
    LCNPBeadRowStroke,        // 描边
    LCNPBeadRowOpacity,       // 透明度
    LCNPBeadRowCenterY,       // 垂直位置
    LCNPBeadRowPinned,        // 贴边自动收起
    LCNPBeadRowSwipeOpen,     // 左滑打开切换器
    LCNPBeadRowCount
};

#define LCNPBEAD_SECTION_TRIGGER 0
#define LCNPBEAD_SECTION_LOOK    1

static NSArray<NSString *> *LCNPBeadTriggerTitles(void) {
    return @[ @"折叠微珠", @"边缘手势" ];
}
static NSArray<NSString *> *LCNPBeadStyleTitles(void) {
    return @[ @"极细亮线", @"玻璃胶囊", @"霓虹辉光", @"曜石圆珠", @"极光长条" ];
}
static NSArray<NSString *> *LCNPBeadEdgeTitles(void) {
    return @[ @"右边缘", @"左边缘" ];
}

@implementation LCNPBeadSettingsViewController

- (instancetype)init {
    return [self initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"微珠 / 手势";
    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
}

- (UIUserInterfaceStyle)lcnp_rowStyle {
    return UIUserInterfaceStyleUnspecified;
}

#pragma mark - 数据源

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == LCNPBEAD_SECTION_TRIGGER ? 2 : (LCNPBeadRowCount - 2);
}

- (LCNPBeadRow)lcnp_rowForIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == LCNPBEAD_SECTION_TRIGGER) {
        return indexPath.row == 0 ? LCNPBeadRowTrigger : LCNPBeadRowEdge;
    }
    return (LCNPBeadRow)(indexPath.row + 2);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == LCNPBEAD_SECTION_TRIGGER ? @"唤出方式" : @"微珠外观";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section != LCNPBEAD_SECTION_TRIGGER) return nil;
    if ([LCNPSettings beadTriggerMode] == 0) {
        return @"折叠微珠：屏幕边上一颗小珠，点一下开切换器，长按回桌面。";
    }
    return @"边缘手势：不显示微珠，在 App 里从边缘向内滑唤出切换器。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                                   reuseIdentifier:nil];
    cell.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    cell.textLabel.textColor = [UIColor labelColor];
    LCNPBeadRow row = [self lcnp_rowForIndexPath:indexPath];

    BOOL beadMode = ([LCNPSettings beadTriggerMode] == 0);
    // 边缘手势模式下，微珠外观整组灰掉但仍可看数值
    BOOL dim = (!beadMode && indexPath.section == LCNPBEAD_SECTION_LOOK);
    cell.textLabel.textColor = dim ? [UIColor tertiaryLabelColor] : [UIColor labelColor];
    cell.detailTextLabel.textColor = dim ? [UIColor tertiaryLabelColor] : [UIColor secondaryLabelColor];
    cell.userInteractionEnabled = !dim;

    switch (row) {
        case LCNPBeadRowTrigger: {
            cell.textLabel.text = @"唤出方式";
            cell.detailTextLabel.text = beadMode ? @"折叠微珠" : @"边缘手势";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case LCNPBeadRowEdge: {
            cell.textLabel.text = @"边缘条位置";
            cell.detailTextLabel.text = [LCNPSettings beadEdge] == 1 ? @"左边缘" : @"右边缘";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case LCNPBeadRowStyle: {
            cell.textLabel.text = @"样式";
            cell.detailTextLabel.text = LCNPBeadStyleTitles()[[self lcnp_clampedStyle]];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case LCNPBeadRowSize: {
            cell.textLabel.text = @"尺寸";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f pt", [LCNPSettings beadSize]];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case LCNPBeadRowStroke: {
            cell.textLabel.text = @"描边";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1f pt", [LCNPSettings beadStroke]];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case LCNPBeadRowOpacity: {
            cell.textLabel.text = @"透明度";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f%%", [LCNPSettings beadOpacity] * 100.0];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case LCNPBeadRowCenterY: {
            cell.textLabel.text = @"垂直位置";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%.0f%%", [LCNPSettings beadCenterY] * 100.0];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case LCNPBeadRowPinned: {
            cell.textLabel.text = @"贴边收起";
            UISwitch *toggle = [[UISwitch alloc] init];
            toggle.on = [LCNPSettings beadPinnedRight];
            toggle.tag = row;
            [toggle addTarget:self action:@selector(lcnp_toggleChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            break;
        }
        case LCNPBeadRowSwipeOpen: {
            cell.textLabel.text = @"左滑打开切换器";
            UISwitch *toggle = [[UISwitch alloc] init];
            toggle.on = [LCNPSettings beadSwipeOpen];
            toggle.tag = row;
            [toggle addTarget:self action:@selector(lcnp_toggleChanged:) forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = toggle;
            break;
        }
        default:
            break;
    }
    return cell;
}

- (NSInteger)lcnp_clampedStyle {
    NSInteger style = [LCNPSettings beadStyle];
    NSInteger count = (NSInteger)LCNPBeadStyleTitles().count;
    if (style < 0 || style >= count) style = 0;
    return style;
}

#pragma mark - 交互

- (void)lcnp_toggleChanged:(UISwitch *)sender {
    BOOL on = sender.isOn;
    if (sender.tag == LCNPBeadRowPinned) {
        [LCNPSettings setBeadPinnedRight:on];
    } else {
        [LCNPSettings setBeadSwipeOpen:on];
    }
    [self lcnp_applyLiveChange];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    LCNPBeadRow row = [self lcnp_rowForIndexPath:indexPath];
    if (row == LCNPBeadRowPinned || row == LCNPBeadRowSwipeOpen) return;

    NSString *title = nil;
    NSArray<NSString *> *options = nil;
    NSInteger current = 0;

    switch (row) {
        case LCNPBeadRowTrigger:
            title = @"唤出方式";
            options = LCNPBeadTriggerTitles();
            current = [LCNPSettings beadTriggerMode] == 0 ? 0 : 1;
            break;
        case LCNPBeadRowEdge:
            title = @"边缘条位置";
            options = LCNPBeadEdgeTitles();
            current = [LCNPSettings beadEdge] == 1 ? 1 : 0;
            break;
        case LCNPBeadRowStyle:
            title = @"微珠样式";
            options = LCNPBeadStyleTitles();
            current = [self lcnp_clampedStyle];
            break;
        case LCNPBeadRowSize:
            title = @"微珠尺寸";
            options = @[ @"28 pt", @"34 pt", @"40 pt", @"46 pt", @"54 pt", @"64 pt" ];
            current = [self lcnp_indexForValue:[LCNPSettings beadSize]
                                       options:@[@28, @34, @40, @46, @54, @64]];
            break;
        case LCNPBeadRowStroke:
            title = @"描边粗细";
            options = @[ @"0（无）", @"0.5 pt", @"1 pt", @"1.5 pt", @"2 pt", @"3 pt" ];
            current = [self lcnp_indexForValue:[LCNPSettings beadStroke]
                                       options:@[@0, @0.5, @1, @1.5, @2, @3]];
            break;
        case LCNPBeadRowOpacity:
            title = @"透明度";
            options = @[ @"15%", @"25%", @"35%", @"45%", @"60%", @"80%", @"100%" ];
            current = [self lcnp_indexForValue:[LCNPSettings beadOpacity]
                                       options:@[@0.15, @0.25, @0.35, @0.45, @0.6, @0.8, @1.0]];
            break;
        case LCNPBeadRowCenterY:
            title = @"垂直位置";
            options = @[ @"15%", @"30%", @"40%", @"50%", @"60%", @"70%", @"85%" ];
            current = [self lcnp_indexForValue:[LCNPSettings beadCenterY]
                                       options:@[@0.15, @0.3, @0.4, @0.5, @0.6, @0.7, @0.85]];
            break;
        default:
            return;
    }

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    [options enumerateObjectsUsingBlock:^(NSString *option, NSUInteger idx, BOOL *stop) {
        UIAlertAction *action = [UIAlertAction actionWithTitle:option
                                                        style:UIAlertActionStyleDefault
                                                      handler:^(UIAlertAction *a) {
            if ((NSInteger)idx == current) return;
            [weakSelf lcnp_applySelectionForRow:row index:(NSInteger)idx];
        }];
        if ((NSInteger)idx == current) {
            [action setValue:@YES forKey:@"checked"];
        }
        [sheet addAction:action];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    sheet.popoverPresentationController.sourceView = [tableView cellForRowAtIndexPath:indexPath];
    sheet.popoverPresentationController.sourceRect = sheet.popoverPresentationController.sourceView.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (NSInteger)lcnp_indexForValue:(double)value options:(NSArray<NSNumber *> *)options {
    NSInteger best = 0;
    double bestDelta = DBL_MAX;
    for (NSInteger i = 0; i < (NSInteger)options.count; i++) {
        double delta = fabs([[options objectAtIndex:i] doubleValue] - value);
        if (delta < bestDelta - 0.0001) {
            bestDelta = delta;
            best = i;
        }
    }
    return best;
}

- (void)lcnp_applySelectionForRow:(LCNPBeadRow)row index:(NSInteger)idx {
    switch (row) {
        case LCNPBeadRowTrigger: [LCNPSettings setBeadTriggerMode:idx == 0 ? 0 : 1]; break;
        case LCNPBeadRowEdge: [LCNPSettings setBeadEdge:idx == 0 ? 0 : 1]; break;
        case LCNPBeadRowStyle: [LCNPSettings setBeadStyle:idx]; break;
        case LCNPBeadRowSize: { NSArray *v62 = @[@28, @34, @40, @46, @54, @64]; [LCNPSettings setBeadSize:[[v62 objectAtIndex:idx] doubleValue]]; }; break;
        case LCNPBeadRowStroke: { NSArray *v257 = @[@0, @0.5, @1, @1.5, @2, @3]; [LCNPSettings setBeadStroke:[[v257 objectAtIndex:idx] doubleValue]]; }; break;
        case LCNPBeadRowOpacity: { NSArray *v998 = @[@0.15, @0.25, @0.35, @0.45, @0.6, @0.8, @1.0]; [LCNPSettings setBeadOpacity:[[v998 objectAtIndex:idx] doubleValue]]; }; break;
        case LCNPBeadRowCenterY: { NSArray *v182 = @[@0.15, @0.3, @0.4, @0.5, @0.6, @0.7, @0.85]; [LCNPSettings setBeadCenterY:[[v182 objectAtIndex:idx] doubleValue]]; }; break;
        default: break;
    }
    [self lcnp_applyLiveChange];
}

/// 改完立刻套到当前进程的微珠/边缘条上，不必回桌面重启。
- (void)lcnp_applyLiveChange {
    [[LCNPFloatingBallManager sharedManager] applyEnabledSetting];
    [self.tableView reloadData];
}

@end
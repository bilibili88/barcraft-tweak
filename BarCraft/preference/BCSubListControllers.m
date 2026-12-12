// ============================================================
// 各子页面控制器实现
// 每个控制器负责一个同名 plist，页面内容由基类统一渲染
// ============================================================

#import "BCSubListControllers.h"

// 参数本身已经是 ObjC 字符串字面量（@"Time"），宏里不要再加 @
#define BC_DEFINE_PANE(CLASS_NAME, PANE_NAME, PANE_TITLE) \
@implementation CLASS_NAME \
- (NSString *)paneName { return PANE_NAME; } \
- (NSString *)paneTitle { return PANE_TITLE; } \
@end

BC_DEFINE_PANE(BCTimeListController,         @"Time",         @"时间显示设置")
BC_DEFINE_PANE(BCWeatherListController,       @"Weather",      @"天气显示设置")
BC_DEFINE_PANE(BCBatteryListController,       @"Battery",      @"电池显示设置")
BC_DEFINE_PANE(BCExtrasListController,        @"Extras",       @"网速显示设置")
BC_DEFINE_PANE(BCSystemStatusListController,  @"SystemStatus", @"系统图标显示设置")
BC_DEFINE_PANE(BCAppIconsListController,      @"AppIcons",     @"图标显示设置")
BC_DEFINE_PANE(BCEscapeListController,        @"Escape",       @"临退模式设置")
BC_DEFINE_PANE(BCGestureListController,       @"Gesture",      @"常用手势设置")
BC_DEFINE_PANE(BCUtilityListController,       @"Utility",      @"实用功能设置")
BC_DEFINE_PANE(BCFloatingListController,      @"Floating",     @"悬浮时间窗设置")
BC_DEFINE_PANE(BCCellularListController,      @"Cellular",     @"蜂窝网络设置")
BC_DEFINE_PANE(BCWiFiListController,          @"WiFi",         @"Wi-Fi 显示设置")
BC_DEFINE_PANE(BCIconsListController,         @"Icons",        @"图标显示设置")
BC_DEFINE_PANE(BCGlobalListController,        @"Global",       @"全局布局设置")
BC_DEFINE_PANE(BCAppearanceListController,    @"Appearance",   @"深浅色独立样式")

#undef BC_DEFINE_PANE

#import "BCPreferencesKit.h"
#import "BCSliderCell.h"
#import <CoreFoundation/CoreFoundation.h>

// Original NiceBarX mvalueforkey:(TMIndicatorItems), 0x1ae48 onward:
// location -> location.fill,location. Single-item size default14, range0..30;
// iconoffsetx/iconoffsety range -50..50. Root value is {enable,items}.
static NSArray *BCIndicatorCandidates(void) {
    // This build exposes only the item whose original UIKit source and update path
    // are both identified and hooked. Do not list unsupported candidates as working.
    return @[
        @{ @"id":@"location", @"display":@"定位图标", @"icon":@"location.fill,location",
           @"iconsize":@14, @"customsize":@NO, @"iconoffsetx":@0, @"iconoffsety":@0 }
    ];
}
static void BCIndicatorSave(NSDictionary *config) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite];
    [d setObject:config forKey:@"customtmindicator"];
    [d synchronize];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.research.barcraft.prefs.changed"), NULL, NULL, YES);
}

@interface BCIndicatorEditController : UITableViewController <UITextFieldDelegate>
@property(nonatomic,strong) NSMutableDictionary *item;
@property(nonatomic,copy) void (^changed)(NSDictionary *item);
@end
@implementation BCIndicatorEditController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.item[@"display"] ?: @"图标设置";
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.tableView registerClass:BCSliderCell.class forCellReuseIdentifier:@"indicatorSlider"];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 2 : ([self.item[@"customsize"] boolValue] ? 3 : 2);
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"开启自定义尺寸后显示大小滑块。关闭保留已设置的数值。图标仅在对应系统状态启用时显示。";
    return @"单项左右/上下位移叠加在时间显示页的系统图标坐标上。本版位移和尺寸写入后立即刷新。";
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)path { return path.section ? 78 : 48; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == 1) {
        NSArray *keys = [self.item[@"customsize"] boolValue] ? @[@"iconsize",@"iconoffsetx",@"iconoffsety"] : @[@"iconoffsetx",@"iconoffsety"];
        NSString *key = keys[path.row];
        BOOL size = [key isEqual:@"iconsize"];
        NSInteger tag = size ? 0 : ([key isEqual:@"iconoffsetx"] ? 1 : 2);
        BCSliderCell *cell = [tableView dequeueReusableCellWithIdentifier:@"indicatorSlider" forIndexPath:path];
        cell.unitSuffix = @"pt";
        [cell applyTitle:(size ? @"图标大小" : (tag == 1 ? @"左右位移" : @"上下位移"))
            value:[(self.item[key] ?: (size ? @14 : @0)) doubleValue]
            min:(size ? 0 : -50) max:(size ? 30 : 50) step:0.1
            leftSymbol:(size ? @"-" : (tag == 1 ? @"←" : @"↑"))
            rightSymbol:(size ? @"+" : (tag == 1 ? @"→" : @"↓"))
            target:self action:@selector(sliderChanged:) tag:tag];
        [cell setCardRoundsTop:path.row == 0 bottom:path.row == keys.count-1];
        [cell setShowsSeparator:path.row < keys.count-1];
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (path.row == 0) {
        cell.textLabel.text = @"图标名称";
        UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 190, 34)];
        field.text = self.item[@"fakeicon"] ?: self.item[@"icon"];
        field.font = [UIFont systemFontOfSize:13]; field.textAlignment = NSTextAlignmentRight;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.delegate = self;
        [field addTarget:self action:@selector(iconEdited:) forControlEvents:UIControlEventEditingChanged];
        cell.accessoryView = field;
    } else {
        cell.textLabel.text = @"自定义尺寸";
        UISwitch *toggle = [UISwitch new]; toggle.tag = 2;
        toggle.on = [self.item[@"customsize"] boolValue];
        [toggle addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = toggle;
    }
    return cell;
}
- (void)persist { if (self.changed) self.changed([self.item copy]); }
- (void)iconEdited:(UITextField *)field { self.item[@"fakeicon"] = field.text ?: @""; [self persist]; }
- (BOOL)textFieldShouldReturn:(UITextField *)field { [field resignFirstResponder]; return YES; }
- (void)toggleChanged:(UISwitch *)sender {
    self.item[sender.tag == 1 ? @"keepcolor" : @"customsize"] = @(sender.on);
    [self persist];
    if (sender.tag == 2) [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationFade];
}
- (void)sliderChanged:(BCSliderCell *)sender {
    NSString *key = @[@"iconsize",@"iconoffsetx",@"iconoffsety"][sender.tag];
    self.item[key] = @(sender.currentValue); [self persist];
}
@end

@interface BCIndicatorListController ()
@property(nonatomic,strong) NSMutableArray *selectedItems;
@property(nonatomic,assign) BOOL enabled;
@end
@implementation BCIndicatorListController
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"自定系统图标";
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    NSDictionary *stored = [[[NSUserDefaults alloc] initWithSuiteName:BCPreferenceSuite] dictionaryForKey:@"customtmindicator"];
    self.enabled = [stored[@"enable"] boolValue];
    self.selectedItems = [NSMutableArray array];
    id items = stored[@"items"];
    if ([items isKindOfClass:NSArray.class]) {
        for (id item in items) if ([item isKindOfClass:NSDictionary.class] && [item[@"id"] isKindOfClass:NSString.class])
            [self.selectedItems addObject:[item mutableCopy]];
    }
    [self.tableView setEditing:YES animated:NO]; self.tableView.allowsSelectionDuringEditing = YES;
}
- (NSArray *)candidates {
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary *item in BCIndicatorCandidates()) {
        BOOL found = NO;
        for (NSDictionary *selected in self.selectedItems) if ([selected[@"id"] isEqual:item[@"id"]]) { found = YES; break; }
        if (!found) [result addObject:item];
    }
    return result;
}
- (void)persist { BCIndicatorSave(@{@"enable":@(self.enabled),@"items":self.selectedItems}); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : (section == 1 ? self.selectedItems.count : [self candidates].count);
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 1 ? @"包含的指令" : (section == 2 ? @"更多指令" : nil);
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"启用后按系统实际状态显示选中的图标；没有定位活动时，定位图标不会常亮。";
    if (section == 1) return @"越靠前的图标，显示优先级越高。点选已包含的图标，调整大小、左右和上下位移。";
    return @"时间自定义开启时，先打开时间显示页的“显示系统图标”，再用该页X/Y和比例控制整体位置。此版先接入这些系统状态项；蓝牙设备及拦截记录尚未移植。";
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (path.section == 0) {
        cell.textLabel.text = @"启用";
        UISwitch *toggle = [UISwitch new]; toggle.on = self.enabled;
        [toggle addTarget:self action:@selector(enabledChanged:) forControlEvents:UIControlEventValueChanged]; cell.accessoryView = toggle;
    } else {
        NSDictionary *item = path.section == 1 ? self.selectedItems[path.row] : [self candidates][path.row];
        cell.textLabel.text = item[@"display"] ?: item[@"id"];
        NSString *name = [[item[@"icon"] componentsSeparatedByString:@","] firstObject];
        cell.imageView.image = [UIImage systemImageNamed:name];
        if (path.section == 1) { cell.detailTextLabel.text = @"点击编辑大小和位置"; cell.showsReorderControl = YES; }
    }
    return cell;
}
- (void)enabledChanged:(UISwitch *)sender { self.enabled = sender.on; [self persist]; }
- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)path { return path.section != 0; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)tableView editingStyleForRowAtIndexPath:(NSIndexPath *)path {
    return path.section == 1 ? UITableViewCellEditingStyleDelete : (path.section == 2 ? UITableViewCellEditingStyleInsert : UITableViewCellEditingStyleNone);
}
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)path { return path.section == 1; }
- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    return to.section == 1 ? to : from;
}
- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    id item = self.selectedItems[from.row]; [self.selectedItems removeObjectAtIndex:from.row];
    [self.selectedItems insertObject:item atIndex:to.row]; [self persist];
}
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)path {
    if (path.section == 1) [self.selectedItems removeObjectAtIndex:path.row];
    else if (path.section == 2) [self.selectedItems addObject:[[self candidates][path.row] mutableCopy]];
    [self persist]; [tableView reloadData];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (path.section == 2) { [self tableView:tableView commitEditingStyle:UITableViewCellEditingStyleInsert forRowAtIndexPath:path]; return; }
    if (path.section != 1) return;
    NSDictionary *selected = self.selectedItems[path.row]; NSString *identifier = selected[@"id"];
    BCIndicatorEditController *editor = [[BCIndicatorEditController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    editor.item = [selected mutableCopy];
    __weak BCIndicatorListController *weakSelf = self;
    editor.changed = ^(NSDictionary *item) {
        BCIndicatorListController *owner = weakSelf; if (!owner) return;
        for (NSUInteger i=0; i<owner.selectedItems.count; i++) {
            if ([owner.selectedItems[i][@"id"] isEqual:identifier]) { owner.selectedItems[i] = [item mutableCopy]; break; }
        }
        [owner persist];
    };
    [self.navigationController pushViewController:editor animated:YES];
}
@end

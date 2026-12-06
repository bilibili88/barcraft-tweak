#import "BCGenericTableViewController.h"
#import "BCSettingLoader.h"
#import <spawn.h>

static NSInteger const BCViewTagBase = 900000;

@interface BCGenericTableViewController () <UITextFieldDelegate>

@property (nonatomic, copy) NSString *plistName;
@property (nonatomic, copy) NSArray<BCSettingSection *> *sections;
@property (nonatomic, strong) NSBundle *resourceBundle;
@property (nonatomic, strong, readwrite) UITableView *tableView;

@end

@implementation BCGenericTableViewController

- (instancetype)initWithPlistName:(NSString *)plistName title:(NSString *)title {
    // 直接走父类 initWithNibName:bundle:，避免 UIViewController 的 -init 再回调本类覆盖造成递归。
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _plistName = [plistName copy];
        self.title = [title copy];
    }
    return self;
}

- (instancetype)init {
    return [self initWithPlistName:@"Root" title:@"BarCraft"];
}

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    return [self initWithPlistName:@"Root" title:@"BarCraft"];
}

- (instancetype)initForContentSize:(CGSize)size {
    return [self initWithPlistName:@"Root" title:@"BarCraft"];
}

/// PreferenceLoader 会向入口控制器注入这些宿主对象；本面板不需要使用。
- (void)setRootController:(id)rootController {
}

- (void)setParentController:(id)parentController {
}

- (void)setSpecifier:(id)specifier {
}

- (void)loadView {
    UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero
                                                       style:UITableViewStyleGrouped];
    table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    table.dataSource = self;
    table.delegate = self;
    self.view = table;
    self.tableView = table;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.navigationItem.title = self.title;
    self.resourceBundle = [NSBundle bundleForClass:[self class]];

    NSArray<BCSettingSection *> *loaded =
        [BCSettingLoader sectionsFromPlistName:self.plistName bundle:self.resourceBundle];

    if (loaded.count == 0) {
        BCSettingItem *item = [[BCSettingItem alloc] init];
        item.label = @"未读取到选项配置";
        item.cellName = @"PSGroupCell";
        item.type = BCSettingCellTypeDefault;

        BCSettingSection *section = [[BCSettingSection alloc] init];
        section.header = self.title ?: @"BarCraft";
        section.footer = @"请确认 BarCraftPreference.bundle 内存在对应 plist";
        section.items = @[item];
        loaded = @[section];
    }
    self.sections = loaded;

    self.tableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self.tableView.rowHeight = 52.0;

    if ([self.plistName isEqualToString:@"Root"]) {
        [self installHeaderView];
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = self.tableView.tableHeaderView;
    if (header != nil) {
        CGRect frame = header.frame;
        frame.size.width = self.tableView.bounds.size.width;
        header.frame = frame;
    }
}

- (void)installHeaderView {
    CGFloat width = self.tableView.bounds.size.width;
    if (width < 100) width = 390;

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 96)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(20, 18, width - 40, 30)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = @"BarCraft";
    title.font = [UIFont boldSystemFontOfSize:26];
    title.textColor = [UIColor labelColor];
    [header addSubview:title];

    UILabel *subtitle = [[UILabel alloc] initWithFrame:CGRectMake(20, 52, width - 40, 24)];
    subtitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    subtitle.text = @"原创状态栏增强面板 · 验证版";
    subtitle.font = [UIFont systemFontOfSize:14];
    subtitle.textColor = [UIColor secondaryLabelColor];
    [header addSubview:subtitle];

    self.tableView.tableHeaderView = header;
}

#pragma mark - Defaults

- (NSUserDefaults *)defaultsForItem:(BCSettingItem *)item {
    if (item.suite.length > 0) {
        return [[NSUserDefaults alloc] initWithSuiteName:item.suite];
    }
    return [NSUserDefaults standardUserDefaults];
}

- (id)objectForItem:(BCSettingItem *)item {
    if (item.key.length == 0) return item.defaultValue;
    id stored = [[self defaultsForItem:item] objectForKey:item.key];
    return stored ?: item.defaultValue;
}

- (BOOL)boolForItem:(BCSettingItem *)item {
    id value = [self objectForItem:item];
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value boolValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value boolValue];
    return NO;
}

- (NSString *)stringForItem:(BCSettingItem *)item {
    id value = [self objectForItem:item];
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value stringValue];
    return @"";
}

- (float)floatForItem:(BCSettingItem *)item {
    id value = [self objectForItem:item];
    if ([value isKindOfClass:[NSNumber class]]) return [(NSNumber *)value floatValue];
    if ([value isKindOfClass:[NSString class]]) return [(NSString *)value floatValue];
    return 0.0f;
}

- (void)storeValue:(id)value forItem:(BCSettingItem *)item {
    if (item.key.length == 0) return;
    [[self defaultsForItem:item] setObject:value forKey:item.key];
}

#pragma mark - Table data

- (BCSettingItem *)itemAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= self.sections.count) return nil;
    BCSettingSection *section = self.sections[indexPath.section];
    if (indexPath.row >= section.items.count) return nil;
    return section.items[indexPath.row];
}

- (NSInteger)tagForSection:(NSInteger)section row:(NSInteger)row {
    return BCViewTagBase + section * 1000 + row;
}

- (BCSettingItem *)itemForTag:(NSInteger)tag {
    NSInteger offset = tag - BCViewTagBase;
    if (offset < 0) return nil;
    NSInteger section = offset / 1000;
    NSInteger row = offset % 1000;
    return [self itemAtIndexPath:[NSIndexPath indexPathForRow:row inSection:section]];
}

- (UIImage *)iconForName:(NSString *)iconName {
    if (iconName.length == 0) return nil;
    NSString *name = [iconName stringByDeletingPathExtension];
    NSString *path = [self.resourceBundle pathForResource:name ofType:@"png"];
    if (path.length == 0) path = [self.resourceBundle pathForResource:name ofType:nil];
    if (path.length == 0) return nil;

    UIImage *image = [UIImage imageWithContentsOfFile:path];
    if (image == nil) return nil;

    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0, 0, 29, 29)];
    }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section >= self.sections.count) return 0;
    return self.sections[section].items.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section >= self.sections.count) return nil;
    NSString *header = self.sections[section].header;
    return header.length > 0 ? header : nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section >= self.sections.count) return nil;
    NSString *footer = self.sections[section].footer;
    return footer.length > 0 ? footer : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BCSettingItem *item = [self itemAtIndexPath:indexPath];
    if (item == nil) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BCEmptyCell"];
        if (cell == nil) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                          reuseIdentifier:@"BCEmptyCell"];
        }
        return cell;
    }

    NSString *identifier = [NSString stringWithFormat:@"BCItem-%ld", (long)item.type];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle
                                      reuseIdentifier:identifier];
    }

    for (UIView *view in [cell.contentView.subviews copy]) {
        if (view.tag >= BCViewTagBase) [view removeFromSuperview];
    }
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.textLabel.textAlignment = NSTextAlignmentNatural;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.detailTextLabel.text = nil;
    cell.imageView.image = [self iconForName:item.iconName];
    cell.textLabel.text = item.label;
    cell.textLabel.font = [UIFont systemFontOfSize:16];

    NSInteger tag = [self tagForSection:indexPath.section row:indexPath.row];

    switch (item.type) {
        case BCSettingCellTypeSwitch: {
            UISwitch *control = [[UISwitch alloc] init];
            control.tag = tag;
            control.on = [self boolForItem:item];
            [control addTarget:self
                        action:@selector(switchChanged:)
              forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = control;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }
        case BCSettingCellTypeLink: {
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
        }
        case BCSettingCellTypeButton: {
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.textColor = [UIColor systemBlueColor];
            break;
        }
        case BCSettingCellTypeText: {
            CGFloat width = cell.contentView.bounds.size.width;
            if (width < 160) width = 220;
            UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(width - 190, 8, 170, 32)];
            field.tag = tag;
            field.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            field.text = [self stringForItem:item];
            field.placeholder = [[self objectForItem:item] description] ?: @"";
            field.textAlignment = NSTextAlignmentRight;
            field.font = [UIFont systemFontOfSize:15];
            field.textColor = [UIColor secondaryLabelColor];
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
            field.delegate = self;
            [field addTarget:self
                      action:@selector(textFieldChanged:)
            forControlEvents:UIControlEventEditingChanged];
            [cell.contentView addSubview:field];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }
        case BCSettingCellTypeSlider: {
            UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 180, 32)];
            slider.tag = tag;
            slider.minimumValue = 0.0f;
            slider.maximumValue = 100.0f;
            slider.value = [self floatForItem:item];
            [slider addTarget:self
                       action:@selector(sliderChanged:)
             forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = slider;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }
        case BCSettingCellTypeSegment: {
            UISegmentedControl *segment =
                [[UISegmentedControl alloc] initWithItems:@[@"关", @"开"]];
            segment.tag = tag;
            segment.selectedSegmentIndex = [self boolForItem:item] ? 1 : 0;
            [segment addTarget:self
                        action:@selector(segmentChanged:)
              forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = segment;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }
        case BCSettingCellTypeDefault:
        default:
            break;
    }

    return cell;
}

#pragma mark - Actions

- (void)switchChanged:(UISwitch *)sender {
    BCSettingItem *item = [self itemForTag:sender.tag];
    if (item != nil) [self storeValue:@(sender.on) forItem:item];
}

- (void)textFieldChanged:(UITextField *)sender {
    BCSettingItem *item = [self itemForTag:sender.tag];
    if (item != nil) [self storeValue:(sender.text ?: @"") forItem:item];
}

- (void)sliderChanged:(UISlider *)sender {
    BCSettingItem *item = [self itemForTag:sender.tag];
    if (item != nil) [self storeValue:@(sender.value) forItem:item];
}

- (void)segmentChanged:(UISegmentedControl *)sender {
    BCSettingItem *item = [self itemForTag:sender.tag];
    if (item != nil) [self storeValue:@(sender.selectedSegmentIndex == 1) forItem:item];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    BCSettingItem *item = [self itemAtIndexPath:indexPath];
    if (item == nil) return;

    if (item.type == BCSettingCellTypeLink) {
        if (item.childPlist.length == 0) return;
        BCGenericTableViewController *next =
            [[BCGenericTableViewController alloc] initWithPlistName:item.childPlist
                                                              title:item.label];
        [self.navigationController pushViewController:next animated:YES];
        return;
    }

    if (item.type != BCSettingCellTypeButton) return;

    NSString *action = item.action ?: @"";
    if ([action isEqualToString:@"respring"]) {
        [self respring];
        return;
    }

    if ([action hasPrefix:@"reset"]) {
        for (BCSettingSection *section in self.sections) {
            for (BCSettingItem *candidate in section.items) {
                if (candidate.key.length == 0) continue;
                if (candidate.defaultValue != nil) {
                    [self storeValue:candidate.defaultValue forItem:candidate];
                } else {
                    [[self defaultsForItem:candidate] removeObjectForKey:candidate.key];
                }
            }
        }
        [self.tableView reloadData];
        [self showAlertWithTitle:@"已重置" message:@"当前页面设置已恢复默认值。"];
        return;
    }

    [self showAlertWithTitle:item.label
                     message:[NSString stringWithFormat:@"已触发动作：%@", action]];
}

- (void)respring {
    const char *argv[] = { "killall", "-9", "SpringBoard", NULL };
    pid_t pid = 0;
    posix_spawn(&pid, "/usr/bin/killall", NULL, NULL,
                (char *const *)argv, NULL);
}

- (void)showAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert =
        [UIAlertController alertControllerWithTitle:title
                                            message:message
                                     preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"知道了"
                                               style:UIAlertActionStyleDefault
                                             handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

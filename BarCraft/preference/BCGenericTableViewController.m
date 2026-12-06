#import "BCGenericTableViewController.h"
#import "BCSettingLoader.h"
#import "BCCardCell.h"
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
    // 必须走父类 initForContentSize:，让 PSViewController 完成内部状态初始化。
    self = [super initForContentSize:CGSizeZero];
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

/// PreferenceLoader 创建入口控制器时会走这里，必须由父类完成初始化。
- (instancetype)initForContentSize:(CGSize)size {
    self = [super initForContentSize:size];
    if (self) {
        _plistName = @"Root";
        self.title = @"BarCraft";
    }
    return self;
}

- (void)loadView {
    UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero
                                                       style:UITableViewStylePlain];
    table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    table.dataSource = self;
    table.delegate = self;
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.showsVerticalScrollIndicator = NO;
    self.view = table;
    self.tableView = table;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.navigationItem.title = self.title;
    self.resourceBundle = [NSBundle bundleForClass:[self class]];

    BOOL isRoot = [self.plistName isEqualToString:@"Root"];
    self.tableView.backgroundColor = [UIColor colorWithRed:0.94 green:0.94 blue:0.97 alpha:1.0];
    self.tableView.contentInset = UIEdgeInsetsMake(4, 0, 24, 0);
    self.tableView.rowHeight = isRoot ? 78.0 : 68.0;
    [self.tableView registerClass:[BCCardCell class]
           forCellReuseIdentifier:@"BCCardCell"];

    NSArray<BCSettingSection *> *loaded = nil;
    @try {
        loaded = [BCSettingLoader sectionsFromPlistName:self.plistName
                                                  bundle:self.resourceBundle];
    } @catch (__unused NSException *exception) {
        loaded = nil;
    }

    if (loaded.count == 0) {
        BCSettingItem *item = [[BCSettingItem alloc] init];
        item.label = @"未读取到选项配置";
        item.detail = @"请确认 BarCraftPreference.bundle 内存在对应 plist";
        item.cellName = @"PSGroupCell";
        item.type = BCSettingCellTypeDefault;

        BCSettingSection *section = [[BCSettingSection alloc] init];
        section.header = @"";
        section.footer = @"";
        section.items = @[item];
        loaded = @[section];
    }
    self.sections = loaded;

    if (isRoot) {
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

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 118)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    header.backgroundColor = [UIColor clearColor];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(16, 24, width - 32, 44)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.text = @"BarCraft";
    title.font = [UIFont systemFontOfSize:34 weight:UIFontWeightRegular];
    title.textColor = [UIColor colorWithWhite:0.48 alpha:1.0];
    title.textAlignment = NSTextAlignmentCenter;
    [header addSubview:title];

    UILabel *version = [[UILabel alloc] initWithFrame:CGRectMake(16, 74, width - 32, 20)];
    version.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    version.text = @"1.0.0";
    version.font = [UIFont systemFontOfSize:13];
    version.textColor = [UIColor colorWithWhite:0.55 alpha:1.0];
    version.textAlignment = NSTextAlignmentCenter;
    [header addSubview:version];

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
        [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(26, 26)];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0, 0, 26, 26)];
    }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section >= self.sections.count) return 0;
    return self.sections[section].items.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self.plistName isEqualToString:@"Root"] ? 78.0 : 68.0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if ([self.plistName isEqualToString:@"Root"]) return nil;
    if (section >= self.sections.count) return nil;
    NSString *header = self.sections[section].header;
    return header.length > 0 ? header : nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if ([self.plistName isEqualToString:@"Root"]) return nil;
    if (section >= self.sections.count) return nil;
    NSString *footer = self.sections[section].footer;
    return footer.length > 0 ? footer : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    BCSettingItem *item = [self itemAtIndexPath:indexPath];
    BCCardCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BCCardCell"
                                                      forIndexPath:indexPath];
    if (item == nil) {
        [cell setCardIcon:nil title:@"未读取到选项配置" detail:@"请确认 plist 文件存在"];
        [cell setShowsChevron:NO];
        return cell;
    }

    [cell setCardIcon:[self iconForName:item.iconName] title:item.label detail:item.detail];

    NSInteger tag = [self tagForSection:indexPath.section row:indexPath.row];

    switch (item.type) {
        case BCSettingCellTypeSwitch: {
            UISwitch *control = [[UISwitch alloc] init];
            control.tag = tag;
            control.on = [self boolForItem:item];
            [control addTarget:self
                        action:@selector(switchChanged:)
              forControlEvents:UIControlEventValueChanged];
            [cell setRightAccessoryView:control];
            break;
        }
        case BCSettingCellTypeLink: {
            [cell setShowsChevron:YES];
            break;
        }
        case BCSettingCellTypeButton: {
            [cell setCenteredButtonTitle:item.label];
            break;
        }
        case BCSettingCellTypeText: {
            UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 150, 30)];
            field.tag = tag;
            field.text = [self stringForItem:item];
            field.placeholder = [[self objectForItem:item] description] ?: @"";
            field.textAlignment = NSTextAlignmentRight;
            field.font = [UIFont systemFontOfSize:15];
            field.textColor = [UIColor colorWithWhite:0.45 alpha:1.0];
            field.autocapitalizationType = UITextAutocapitalizationTypeNone;
            field.autocorrectionType = UITextAutocorrectionTypeNo;
            field.delegate = self;
            [field addTarget:self
                      action:@selector(textFieldChanged:)
            forControlEvents:UIControlEventEditingChanged];
            [cell setRightAccessoryView:field];
            break;
        }
        case BCSettingCellTypeSlider: {
            UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 140, 30)];
            slider.tag = tag;
            slider.minimumValue = 0.0f;
            slider.maximumValue = 100.0f;
            slider.value = [self floatForItem:item];
            [slider addTarget:self
                       action:@selector(sliderChanged:)
             forControlEvents:UIControlEventValueChanged];
            [cell setRightAccessoryView:slider];
            break;
        }
        case BCSettingCellTypeSegment: {
            UISegmentedControl *segment =
                [[UISegmentedControl alloc] initWithItems:@[@"关", @"开"]];
            segment.tag = tag;
            segment.frame = CGRectMake(0, 0, 116, 30);
            segment.selectedSegmentIndex = [self boolForItem:item] ? 1 : 0;
            [segment addTarget:self
                        action:@selector(segmentChanged:)
              forControlEvents:UIControlEventValueChanged];
            [cell setRightAccessoryView:segment];
            break;
        }
        case BCSettingCellTypeDefault:
        default:
            [cell setShowsChevron:NO];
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

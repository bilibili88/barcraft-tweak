#import "BCSettingLoader.h"

@implementation BCSettingSection

@end

@implementation BCSettingLoader

+ (BCSettingCellType)typeFromCellName:(NSString *)cellName {
    if ([cellName isEqualToString:@"PSSwitchCell"]) return BCSettingCellTypeSwitch;
    if ([cellName isEqualToString:@"PSLinkCell"])   return BCSettingCellTypeLink;
    if ([cellName isEqualToString:@"PSButtonCell"]) return BCSettingCellTypeButton;
    if ([cellName isEqualToString:@"PSEditTextCell"]) return BCSettingCellTypeText;
    if ([cellName isEqualToString:@"PSSliderCell"]) return BCSettingCellTypeSlider;
    if ([cellName isEqualToString:@"PSSelectCell"] ||
        [cellName isEqualToString:@"PSSegmentCell"]) return BCSettingCellTypeSegment;
    return BCSettingCellTypeDefault;
}

+ (BCSettingSection *)newSectionWithHeader:(NSString *)header footer:(NSString *)footer {
    BCSettingSection *section = [[BCSettingSection alloc] init];
    section.header = header ?: @"";
    section.footer = footer ?: @"";
    section.items = @[];
    return section;
}

+ (NSArray<BCSettingSection *> *)sectionsFromPlistName:(NSString *)plistName bundle:(NSBundle *)bundle {
    if (plistName.length == 0 || bundle == nil) return @[];

    NSString *path = [bundle pathForResource:plistName ofType:@"plist"];
    if (path.length == 0) {
        path = [bundle pathForResource:plistName ofType:nil];
    }
    if (path.length == 0) return @[];

    NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:path];
    NSArray *items = root[@"items"];
    if (![items isKindOfClass:[NSArray class]]) {
        items = root[@"PreferenceSpecifiers"];
    }
    if (![items isKindOfClass:[NSArray class]]) return @[];

    NSMutableArray<BCSettingSection *> *sections = [NSMutableArray array];
    BCSettingSection *current = [self newSectionWithHeader:root[@"title"] ?: plistName
                                                    footer:@""];

    for (id rawItem in items) {
        if (![rawItem isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *dict = (NSDictionary *)rawItem;
        NSString *cellName = dict[@"cell"] ?: @"";

        if ([cellName isEqualToString:@"PSGroupCell"]) {
            current = [self newSectionWithHeader:dict[@"label"] footer:dict[@"footerText"]];
            [sections addObject:current];
            continue;
        }

        BCSettingItem *item = [[BCSettingItem alloc] init];
        item.label = dict[@"label"] ?: @"";
        item.detail = dict[@"detail"] ?: dict[@"footerText"] ?: @"";
        item.cellName = cellName;
        item.type = [self typeFromCellName:cellName];
        item.key = dict[@"key"];
        item.suite = dict[@"defaults"];
        item.defaultValue = dict[@"default"];
        item.action = dict[@"action"];
        item.childPlist = dict[@"file"];
        item.iconName = dict[@"icon"];

        NSMutableArray *mutableItems = [current.items mutableCopy];
        [mutableItems addObject:item];
        current.items = mutableItems;
    }

    if (current.items.count > 0 && ![sections containsObject:current]) {
        [sections addObject:current];
    }
    return sections;
}

@end

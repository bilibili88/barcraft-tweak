// ============================================================
// BCPaneModel - 把偏好 bundle 内的 plist 解析成 section / row 模型
// ============================================================

#import "BCPaneModel.h"

@implementation BCPaneRow
@end

@implementation BCPaneSection
@end

@implementation BCPaneModel

+ (BCPaneRowStyle)rowStyleFromDictionary:(NSDictionary *)dict {
    NSString *style = dict[@"bcStyle"];
    if ([style isEqualToString:@"info-center"]) return BCPaneRowStyleInfoCenter;
    if ([style isEqualToString:@"info-left"]) return BCPaneRowStyleInfoLeft;
    if ([style isEqualToString:@"button"]) return BCPaneRowStyleButton;
    if ([style isEqualToString:@"slider"]) return BCPaneRowStyleSlider;
    if ([style isEqualToString:@"code"]) return BCPaneRowStyleCode;
    // 纯按钮卡（时间代码板块拆分）：按钮组独立成行，复用 Code 行渲染，
    // 由 BCBaseListController 按 bcStyle==buttons 传 nil code 走 buttonsOnly 布局。
    if ([style isEqualToString:@"buttons"]) return BCPaneRowStyleCode;

    // 按钮行默认按居中蓝字渲染
    if ([dict[@"cell"] isEqualToString:@"PSButtonCell"]) return BCPaneRowStyleButton;

    return BCPaneRowStyleCard;
}

+ (BCPaneRow *)rowFromDictionary:(NSDictionary *)dict {
    BCPaneRow *row = [[BCPaneRow alloc] init];
    row.label = dict[@"label"] ?: @"";
    row.detail = dict[@"detail"] ?: dict[@"sub"] ?: @"";
    row.cellName = dict[@"cell"] ?: @"PSLinkCell";
    row.key = dict[@"key"];
    row.suite = dict[@"defaults"];
    row.defaultValue = dict[@"default"];
    row.action = dict[@"action"];
    row.childController = dict[@"bcChild"] ?: dict[@"controller"];
    row.iconName = dict[@"icon"];
    row.emoji = dict[@"bcEmoji"];
    row.titles = dict[@"titles"];
    row.values = dict[@"values"];
    row.pushesMultiValuePage = [dict[@"bcPushesMultiValuePage"] boolValue];
    row.multiSelect = [dict[@"bcMultiSelect"] boolValue];
    row.rowStyle = [self rowStyleFromDictionary:dict];

    NSMutableDictionary *extras = [NSMutableDictionary dictionary];
    for (NSString *key in dict) {
        if ([key isEqualToString:@"label"] || [key isEqualToString:@"detail"] ||
            [key isEqualToString:@"sub"] || [key isEqualToString:@"cell"] ||
            [key isEqualToString:@"key"] || [key isEqualToString:@"defaults"] ||
            [key isEqualToString:@"default"] || [key isEqualToString:@"action"] ||
            [key isEqualToString:@"bcChild"] || [key isEqualToString:@"controller"] ||
            [key isEqualToString:@"icon"] || [key isEqualToString:@"titles"] ||
            [key isEqualToString:@"values"] || [key isEqualToString:@"footerText"] ||
            [key isEqualToString:@"bcEmoji"]) {
            continue;
        }
        extras[key] = dict[key];
    }
    row.extras = extras;
    return row;
}

+ (NSArray<BCPaneSection *> *)sectionsFromPlistName:(NSString *)plistName
                                              bundle:(NSBundle *)bundle {
    if (plistName.length == 0 || bundle == nil) return @[];

    // 面板自己的 plist 统一加 BC 前缀：系统 PSListController 会自动去读 bundle 里的
    // Root.plist，我们的页面文件不叫这个名字，就不会和系统解析器抢同一份数据。
    NSString *resourceName = [@"BC" stringByAppendingString:plistName];
    NSString *path = [bundle pathForResource:resourceName ofType:@"plist"];
    if (path.length == 0) return @[];

    NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:path];
    if (root == nil) return @[];

    NSArray *items = root[@"PreferenceSpecifiers"];
    if (![items isKindOfClass:[NSArray class]]) {
        items = root[@"items"];
    }
    if (![items isKindOfClass:[NSArray class]]) return @[];

    NSMutableArray<BCPaneSection *> *sections = [NSMutableArray array];
    BCPaneSection *current = [[BCPaneSection alloc] init];
    current.header = @"";
    current.footer = @"";
    current.rows = @[];

    for (id raw in items) {
        if (![raw isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *dict = (NSDictionary *)raw;
        NSString *cellName = dict[@"cell"] ?: @"";

        if ([cellName isEqualToString:@"PSGroupCell"]) {
            current = [[BCPaneSection alloc] init];
            current.header = dict[@"label"] ?: @"";
            current.footer = dict[@"footerText"] ?: @"";
            current.rows = @[];
            [sections addObject:current];
            continue;
        }

        BCPaneRow *row = [self rowFromDictionary:dict];
        NSMutableArray *rows = [current.rows mutableCopy];
        [rows addObject:row];
        current.rows = rows;
    }

    return sections;
}

@end

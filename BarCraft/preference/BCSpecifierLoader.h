// ============================================================
// BCSpecifierLoader.h
// 自行解析 plist 构建 PSSpecifier，绕过 loadSpecifiersFromPlistName
// 的 bundle 定位与根键差异（RootHide 下系统方法可能返回空数组）
// 纯 C 静态函数，不引入新的 ObjC 类元数据
// ============================================================

#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>

static inline PSCellType BC_cellTypeFromString(NSString *s) {
    if ([s isEqualToString:@"PSSwitchCell"])    return PSSwitchCell;
    if ([s isEqualToString:@"PSLinkCell"])      return PSLinkCell;
    if ([s isEqualToString:@"PSButtonCell"])    return PSButtonCell;
    if ([s isEqualToString:@"PSEditTextCell"])  return PSEditTextCell;
    if ([s isEqualToString:@"PSSliderCell"])    return PSSliderCell;
    if ([s isEqualToString:@"PSSelectCell"])    return PSSegmentCell;
    return PSGroupCell;
}

/// 从偏好 bundle 读取 plistName.plist，逐项构建 specifier。
/// target 必须是 PSListController 子类（提供 set/getPreferenceValue）。
static inline NSArray *BC_buildSpecifiers(id target, NSString *plistName) {
    NSBundle *bundle = [NSBundle bundleForClass:[target class]];
    NSString *path = [bundle pathForResource:plistName ofType:@"plist"];
    if (path.length == 0) return @[];

    NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:path];
    NSArray *items = root[@"items"];
    if (!items) items = root[@"PreferenceSpecifiers"];
    if (![items isKindOfClass:[NSArray class]]) return @[];

    NSMutableArray *specs = [NSMutableArray arrayWithCapacity:items.count];
    for (NSDictionary *item in items) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;

        NSString *label = item[@"label"] ?: @"";
        NSString *cellName = item[@"cell"] ?: @"PSGroupCell";
        PSCellType type = BC_cellTypeFromString(cellName);

        PSSpecifier *spec = [PSSpecifier preferenceSpecifierNamed:label
                                                           target:target
                                                              set:@selector(setPreferenceValue:specifier:)
                                                              get:@selector(readPreferenceValue:)
                                                           detail:nil
                                                             cell:type
                                                             edit:nil];
        for (NSString *key in item) {
            if ([key isEqualToString:@"cell"] || [key isEqualToString:@"label"]) continue;
            id value = item[key];

            if ([key isEqualToString:@"icon"]) {
                NSString *imgName = [value stringByDeletingPathExtension];
                NSString *imgPath = [bundle pathForResource:imgName ofType:@"png"];
                if (imgPath.length > 0) {
                    UIImage *image = [UIImage imageWithContentsOfFile:imgPath];
                    if (image) [spec setProperty:image forKey:@"iconImage"];
                }
            } else if ([key isEqualToString:@"action"]) {
                spec->action = NSSelectorFromString(value);
            } else if ([key isEqualToString:@"controller"] || [key isEqualToString:@"bundle"] ||
                       [key isEqualToString:@"defaults"] || [key isEqualToString:@"key"] ||
                       [key isEqualToString:@"default"] || [key isEqualToString:@"file"] ||
                       [key isEqualToString:@"footerText"] || [key isEqualToString:@"title"]) {
                [spec setProperty:value forKey:key];
            } else {
                [spec setProperty:value forKey:key];
            }
        }
        [specs addObject:spec];
    }
    return specs;
}

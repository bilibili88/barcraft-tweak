#import <Foundation/Foundation.h>
#import "BCSettingItem.h"

@interface BCSettingSection : NSObject

@property (nonatomic, copy) NSString *header;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, copy) NSArray<BCSettingItem *> *items;

@end

@interface BCSettingLoader : NSObject

/// 读取偏好 bundle 内的 plistName.plist，按 PSGroupCell 切分 section。
/// 不依赖 Preferences 私有框架，返回纯 Foundation 模型。
+ (NSArray<BCSettingSection *> *)sectionsFromPlistName:(NSString *)plistName bundle:(NSBundle *)bundle;

@end

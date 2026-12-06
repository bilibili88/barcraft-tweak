#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, BCSettingCellType) {
    BCSettingCellTypeDefault = 0,
    BCSettingCellTypeSwitch,
    BCSettingCellTypeLink,
    BCSettingCellTypeButton,
    BCSettingCellTypeText,
    BCSettingCellTypeSlider,
    BCSettingCellTypeSegment
};

@interface BCSettingItem : NSObject

@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, copy) NSString *cellName;
@property (nonatomic, assign) BCSettingCellType type;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *suite;
@property (nonatomic, strong) id defaultValue;
@property (nonatomic, copy) NSString *action;
@property (nonatomic, copy) NSString *childPlist;
@property (nonatomic, copy) NSString *iconName;

@end

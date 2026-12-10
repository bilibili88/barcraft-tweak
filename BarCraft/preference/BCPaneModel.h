// ============================================================
// BCPaneModel - 把偏好 bundle 内的 plist 解析成 section / row 模型
//
// 兼容两种根键：Apple 标准的 PreferenceSpecifiers 与 Cephei 风格的 items。
// PSGroupCell 作为分节符：它后面的所有普通项都属于这一节，
// 它的 footerText 就是这一节在卡片下方显示的灰色说明文字。
// ============================================================

#import <Foundation/Foundation.h>

/// 行样式
typedef NS_ENUM(NSInteger, BCPaneRowStyle) {
    /// 普通卡片行：图标 + 标题 + 副标题 + 右侧箭头
    BCPaneRowStyleCard = 0,
    /// 纯文字行（居中）
    BCPaneRowStyleInfoCenter,
    /// 纯文字行（左对齐）
    BCPaneRowStyleInfoLeft,
    /// 纯文字按钮行（居中、蓝色）
    BCPaneRowStyleButton,
    /// 数值滑块行（标题 + 滑块 + 数值 + ±按钮）
    BCPaneRowStyleSlider,
    /// 代码编辑 + 工具按钮行
    BCPaneRowStyleCode,
};

@interface BCPaneRow : NSObject

@property (nonatomic, copy) NSString *label;
/// 卡片内标题下方的灰色副标题
@property (nonatomic, copy) NSString *detail;
/// 原始 cell 类型：PSSwitchCell / PSEditTextCell / PSButtonCell ...
@property (nonatomic, copy) NSString *cellName;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, copy) NSString *suite;
@property (nonatomic, strong) id defaultValue;
@property (nonatomic, copy) NSString *action;
/// 子页面控制器类名
@property (nonatomic, copy) NSString *childController;
/// 左侧图标资源名（png）
@property (nonatomic, copy) NSString *iconName;
/// 左侧彩色 emoji 字形：直接用系统字形渲染，不走位图，任意分辨率都清晰
@property (nonatomic, copy) NSString *emoji;
@property (nonatomic, copy) NSArray *titles;
@property (nonatomic, copy) NSArray *values;
/// YES：单击多值项进入原生风格的二级列表；NO：使用当前页 action sheet.
@property (nonatomic, assign) BOOL pushesMultiValuePage;
/// YES：多值行支持同时勾选多项（原包 cleanrecentlyappinway 就是 NSDictionary，
/// 子键 button / pulldown / AFTER_UI_LOCKED 可同时为真）。
@property (nonatomic, assign) BOOL multiSelect;
@property (nonatomic, assign) BCPaneRowStyle rowStyle;
@property (nonatomic, strong) NSDictionary *extras;

@end

@interface BCPaneSection : NSObject

/// 分组标题（子页面用；根页面为空字符串，只用作间距）
@property (nonatomic, copy) NSString *header;
/// 分组下方的灰色说明文字（根页面对应截图里卡片下面那行小字）
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, copy) NSArray<BCPaneRow *> *rows;

@end

@interface BCPaneModel : NSObject

/// 解析偏好 bundle 内的 plistName.plist，按 PSGroupCell 切分成 section。
+ (NSArray<BCPaneSection *> *)sectionsFromPlistName:(NSString *)plistName
                                              bundle:(NSBundle *)bundle;

@end

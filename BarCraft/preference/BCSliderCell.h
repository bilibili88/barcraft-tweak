// ============================================================
// BCSliderCell - 数值滑块行（对齐 NiceBarX 时间设置页）
//
// 排版：标题独占一行；下面一行是 [减号/方向按钮] [蓝色滑块] [数值] [加号/方向按钮]。
// 数值显示为一位小数（如 10.0），点 ± 按钮按 step 增减。
// ============================================================

#import <UIKit/UIKit.h>

@interface BCSliderCell : UITableViewCell

/// 数值后缀单位（如 "s" → 显示 0.0s；nil/空 = 无单位）
@property (nonatomic, copy) NSString *unitSuffix;

/// Use the reference time component, without restyling other plugin pages.
@property (nonatomic, assign) BOOL referenceTimeAppearance;

/// 配置一行滑块
/// @param title      标题
/// @param value       当前值
/// @param min         最小值
/// @param max         最大值
/// @param step        每次 ± 的步长
/// @param leftSymbol  左侧按钮文字（"-"/"←"/"↑"，传 nil 则隐藏）
/// @param rightSymbol 右侧按钮文字（"+"/"→"/"↓"，传 nil 则隐藏）
/// @param target      事件目标
/// @param action      事件动作（sender.tag 编码 section/row，取 UIControlEventValueChanged / TouchUpInside）
- (void)applyTitle:(NSString *)title
             value:(CGFloat)value
               min:(CGFloat)min
               max:(CGFloat)max
              step:(CGFloat)step
       leftSymbol:(NSString *)leftSymbol
      rightSymbol:(NSString *)rightSymbol
            target:(id)target
            action:(SEL)action
               tag:(NSInteger)tag;

/// 当前滑块值（读取用）
@property (nonatomic, assign, readonly) CGFloat currentValue;

/// 复合滑块行：componentIndex=1 表示第一行/X，=2 表示第二行/Y，=3 表示比例文本。
@property (nonatomic, assign, readonly) NSInteger componentIndex;
@property (nonatomic, assign, readonly) CGPoint currentPoint;
@property (nonatomic, copy, readonly) NSString *ratioText;

/// 原包双滑块复合控件（铃铛 X/Y、系统图标 X/Y）。两行同属一张卡片。
- (void)applyXYTitle:(NSString *)title
               point:(CGPoint)point
                 min:(CGFloat)min
                 max:(CGFloat)max
                step:(CGFloat)step
      leftSymbolOne:(NSString *)leftOne
     rightSymbolOne:(NSString *)rightOne
      leftSymbolTwo:(NSString *)leftTwo
     rightSymbolTwo:(NSString *)rightTwo
              target:(id)target
              action:(SEL)action
                 tag:(NSInteger)tag;

/// 原包比例复合控件：[比例文本] [-] [滑块] [50.0%] [+]，下方带原包说明。
- (void)applyRatioValue:(CGFloat)value
                   ratio:(NSString *)ratio
                     min:(CGFloat)min
                     max:(CGFloat)max
                    step:(CGFloat)step
                  detail:(NSString *)detail
                  target:(id)target
                  action:(SEL)action
             textAction:(SEL)textAction
                    tag:(NSInteger)tag;

/// 卡片首尾圆角衔接：多行滑块连成一张卡片时，首行只圆上两角、末行只圆下两角
- (void)setCardRoundsTop:(BOOL)roundsTop bottom:(BOOL)roundsBottom;

/// 是否显示行间细分隔线
- (void)setShowsSeparator:(BOOL)shows;

@end

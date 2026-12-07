// ============================================================
// BCCodeCell - 多行代码编辑 + 工具按钮行（对齐 NiceBarX 时间设置页底部）
//
// 卡片上半部是 UITextView（可编辑时间代码），下半部是 5 个工具按钮
// （命令及属性 / 常用颜色 / 填充颜色 / 视频教程 / 通用图标），3+2 排列。
// ============================================================

#import <UIKit/UIKit.h>

@interface BCCodeCell : UITableViewCell

- (void)applyCode:(NSString *)code
           titles:(NSArray<NSString *> *)titles
           actions:(NSArray<NSString *> *)actions
           target:(id)target
           action:(SEL)action
              tag:(NSInteger)tag;

@property (nonatomic, copy, readonly) NSString *currentCode;
/// 所属行的 tag，供控制器反查 row
@property (nonatomic, assign) NSInteger cellTag;

/// 按给定宽度算代码行需要的高度
+ (CGFloat)heightForCode:(NSString *)code width:(CGFloat)width;

@end

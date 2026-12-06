// ============================================================
// BCCardCell - 设置面板的卡片行
//
// 根页面：白色分组卡片里的「彩色图标 + 标题 + 右侧箭头」
// 子页面：同样的卡片，右侧可挂开关 / 输入框 / 分段控件
// 底部信息卡：整行纯文字（左对齐黑字 / 居中蓝字）
// ============================================================

#import <UIKit/UIKit.h>

@interface BCCardCell : UITableViewCell

/// 卡片行：图标（位图或彩色 emoji 二选一）+ 标题 + 副标题 + 右侧箭头 + 附件控件
- (void)applyIcon:(UIImage *)icon
             emoji:(NSString *)emoji
             title:(NSString *)title
          subtitle:(NSString *)subtitle
           chevron:(BOOL)chevron
      accessoryView:(UIView *)accessory;

/// 纯文字行：底部信息卡 / 按钮行
- (void)applyText:(NSString *)text centered:(BOOL)centered accent:(BOOL)accent;

@end

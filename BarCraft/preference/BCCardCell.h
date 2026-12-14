// ============================================================
// BCCardCell - 设置面板的卡片行
//
// 根页面：白色分组卡片里的「彩色图标 + 标题 + 右侧箭头」
// 子页面：同样的卡片，右侧可挂开关 / 输入框 / 分段控件
// 底部信息卡：整行纯文字（左对齐黑字 / 居中蓝字）
//
// 卡片外观完全自绘：
//   - 系统给的是 UITableViewStyleGrouped，整块白底，没有圆角没有边
//   - UITableViewStyleInsetGrouped 才有圆角卡片，但 UITableView.style 是
//     只读属性，运行时改不了
//   - 所以表格用 Plain，卡片自己画：白底 + 圆角 + 0.5pt 描边，
//     页面底色涂成浅灰，左右留 16pt，和系统「设置」App 完全一致。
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

/// 与实际副标题布局共用测量，说明独占控件下方整行。
+ (CGFloat)heightForSubtitle:(NSString *)subtitle width:(CGFloat)width hasIcon:(BOOL)hasIcon;

/// 纯文字行：底部信息卡 / 按钮行
- (void)applyText:(NSString *)text centered:(BOOL)centered accent:(BOOL)accent;

/// 是否显示卡片内的细分隔线（同一张卡片里除最后一行外都显示）
- (void)setShowsSeparator:(BOOL)showsSeparator;

/// 卡片上下圆角：同一 section 内第一行只圆上边，最后一行只圆下边，
/// 中间行四个角都是直角，看起来才是一整张连续的卡片。
- (void)setCardRoundsTop:(BOOL)roundsTop bottom:(BOOL)roundsBottom;

/// 原包时间开关行：副标题紧贴标题、系统字号，区别于普通两行卡片。
- (void)setTimeSwitchLayout:(BOOL)enabled;
+ (CGFloat)heightForTimeSwitchSubtitle:(NSString *)subtitle width:(CGFloat)width;

@end

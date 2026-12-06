#import <UIKit/UIKit.h>

@interface BCCardCell : UITableViewCell

- (void)setCardIcon:(UIImage *)image title:(NSString *)title detail:(NSString *)detail;
- (void)setShowsChevron:(BOOL)shows;
- (void)setRightAccessoryView:(UIView *)view;
- (void)setCenteredButtonTitle:(NSString *)title;

@end

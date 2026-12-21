#import <UIKit/UIKit.h>

/**
 * 防截屏/录屏保护
 *
 * 原理：iOS 对「安全输入框（secureTextEntry）」的内容在截屏、录屏、AirPlay 镜像时
 * 由系统直接裁掉。把网页视图挂进一个隐藏的安全输入框的绘制层里，即可让系统截图变黑。
 * iOS 10 ~ 16 均可用；若某版本内部结构变化导致接入失败，会退回普通显示（功能不受影响），
 * 仍保留「截屏后告警 + 上报」与「后台快照遮挡」能力。
 */
@interface ScreenGuard : NSObject

/** 尝试把 view 放进 host 的安全层，返回是否成功（失败时 view 仍保持可用） */
+ (BOOL)protectView:(UIView *)view inHost:(UIView *)host;

@end

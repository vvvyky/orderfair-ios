#import <UIKit/UIKit.h>

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
/** 截图后由 AppDelegate 发出，RootViewController 负责提示与上报 */
extern NSString *const OFDidDetectScreenshotNotification;
@end

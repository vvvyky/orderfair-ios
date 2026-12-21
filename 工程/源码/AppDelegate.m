#import "AppDelegate.h"
#import "RootViewController.h"

NSString *const OFDidDetectScreenshotNotification = @"OFDidDetectScreenshotNotification";

@interface AppDelegate ()
@property (nonatomic, strong) UIView *privacyCover;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.backgroundColor = [UIColor colorWithRed:0.078 green:0.075 blue:0.059 alpha:1.0];
    RootViewController *root = [[RootViewController alloc] init];
    self.window.rootViewController = root;
    [self.window makeKeyAndVisible];

    // iOS 7 起可用：用户在系统层面截屏时回调（无法阻止，但可立即告警并记录）
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(userDidTakeScreenshot:)
                                                 name:UIApplicationUserDidTakeScreenshotNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
    return YES;
}

- (void)userDidTakeScreenshot:(NSNotification *)note {
    [[NSNotificationCenter defaultCenter] postNotificationName:OFDidDetectScreenshotNotification object:nil];
}

/** 切到后台/进入任务切换器时盖住内容，避免系统快照泄露订货资料 */
- (void)appWillResignActive:(NSNotification *)note {
    if (!self.privacyCover) {
        UIView *cover = [[UIView alloc] initWithFrame:self.window.bounds];
        cover.backgroundColor = [UIColor colorWithRed:0.078 green:0.075 blue:0.059 alpha:1.0];
        UILabel *label = [[UILabel alloc] initWithFrame:cover.bounds];
        label.text = @"内容已隐藏";
        label.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
        label.font = [UIFont systemFontOfSize:22 weight:UIFontWeightMedium];
        label.textAlignment = NSTextAlignmentCenter;
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cover addSubview:label];
        self.privacyCover = cover;
    }
    [self.window addSubview:self.privacyCover];
    [self.window bringSubviewToFront:self.privacyCover];
}

- (void)appDidBecomeActive:(NSNotification *)note {
    if (self.privacyCover) {
        [self.privacyCover removeFromSuperview];
    }
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end

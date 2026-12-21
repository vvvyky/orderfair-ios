#import "ScreenGuard.h"

static const NSInteger kScreenGuardFieldTag = 872631;

@implementation ScreenGuard

+ (UIView *)canvasViewInField:(UITextField *)field {
    // 安全输入框内部是私有的 _UITextLayoutCanvasView / _UITextLayoutCanvasView 之类的绘制层，
    // 逐层查找类名包含 Canvas 的视图；不同系统版本层级略有差异，因此做两层兜底。
    for (UIView *sub in field.subviews) {
        NSString *name = NSStringFromClass([sub class]);
        if ([name rangeOfString:@"Canvas" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return sub;
        }
        for (UIView *deep in sub.subviews) {
            NSString *deepName = NSStringFromClass([deep class]);
            if ([deepName rangeOfString:@"Canvas" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                return deep;
            }
        }
    }
    return field.subviews.count ? field.subviews.firstObject : nil;
}

+ (BOOL)protectView:(UIView *)view inHost:(UIView *)host {
    if (!view || !host) return NO;

    UITextField *field = (UITextField *)[host viewWithTag:kScreenGuardFieldTag];
    if (!field) {
        field = [[UITextField alloc] initWithFrame:host.bounds];
        field.tag = kScreenGuardFieldTag;
        field.secureTextEntry = YES;
        field.userInteractionEnabled = NO;
        field.backgroundColor = [UIColor clearColor];
        field.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [host addSubview:field];
        [host sendSubviewToBack:field];
    }
    field.frame = host.bounds;
    [field setNeedsLayout];
    [field layoutIfNeeded];

    UIView *canvas = [self canvasViewInField:field];
    if (!canvas || canvas == view.superview) {
        if (!canvas) {
            // 兜底：直接放进 host，至少保证可用，并让上层知道未启用硬件级防截图
            if (view.superview != host) {
                view.frame = host.bounds;
                view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [host insertSubview:view atIndex:0];
            }
            return NO;
        }
        return YES;
    }

    view.frame = canvas.bounds;
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [canvas addSubview:view];
    return YES;
}

@end

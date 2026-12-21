#import "RootViewController.h"
#import <WebKit/WebKit.h>
#import "AppDelegate.h"
#import "ScreenGuard.h"

static NSString *const kServerURLKey = @"OFServerURL";
/* v1.8：最近 5 个「登录成功过」的服务器地址，点一下就回填输入框 */
static NSString *const kRecentServersKey = @"OFRecentServers";
/* v1.8：内置默认地址，第一次打开就在输入框里，不用手打 */
static NSString *const kDefaultServer = @"192.168.1.70:8080";

@interface RootViewController () <WKNavigationDelegate, WKUIDelegate>
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIView *container;
@property (nonatomic, strong) UIView *configView;
@property (nonatomic, strong) UITextField *urlField;
@property (nonatomic, strong) UIImageView *logoView;
@property (nonatomic, strong) UIStackView *recentStack;
@property (nonatomic, strong) UILabel *tipLabel;
@property (nonatomic, strong) UIButton *retryBtn;
@property (nonatomic, strong) NSTimer *loadTimer;
@property (nonatomic, strong) UIView *privacyMask;   /* 录屏 / 切后台时盖住内容 */
@property (nonatomic, assign) BOOL shielded;
@property (nonatomic, assign) NSInteger cornerTapCount;
@property (nonatomic, assign) NSTimeInterval lastTapTime;
- (void)nudgeRevCheck;
@end

@implementation RootViewController

@synthesize privacyMask = _privacyMask;

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.078 green:0.075 blue:0.059 alpha:1.0];

    self.container = [[UIView alloc] initWithFrame:self.view.bounds];
    self.container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.container];

    [self setupWebView];
    [self buildConfigView];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleScreenshot)
                                                 name:OFDidDetectScreenshotNotification
                                               object:nil];

    /* 录屏检测（iOS 11+）：一旦系统在录屏，直接盖住内容，避免被抓帧 */
    if (@available(iOS 11.0, *)) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleCaptureChange)
                                                     name:UIScreenCapturedDidChangeNotification
                                                   object:nil];
    }
    /* 切到后台 / 任务切换器：先盖一层，防止系统快照泄漏页面内容 */
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(showPrivacyMask)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleCaptureChange)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];

    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kServerURLKey];
    if (saved.length) {
        [self loadServer:saved];
    } else {
        self.configView.hidden = NO;
    }
}

#pragma mark - WebView

- (void)setupWebView {
    WKWebViewConfiguration *conf = [[WKWebViewConfiguration alloc] init];
    conf.allowsInlineMediaPlayback = YES;
    if ([conf respondsToSelector:@selector(setMediaTypesRequiringUserActionForPlayback:)]) {
        conf.mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeNone;
    }
    conf.suppressesIncrementalRendering = NO;

    // 关闭下拉回弹，避免整页被拖动产生空白截图
    /* 注意：不能对 documentElement 设 -webkit-user-select:none。
       user-select 是继承属性，一旦在 html 上设 none，input/textarea 会继承成不可选中，
       iOS 上表现为「点输入框不弹键盘、打不了字」。这里改成带输入框例外的样式注入。 */
    NSString *js = @"var m=document.querySelector('meta[name=viewport]');"
                    "if(!m){m=document.createElement('meta');m.name='viewport';document.head.appendChild(m);}"
                    "m.content='width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no';"
                    "document.documentElement.style.webkitTouchCallout='none';"
                    "var st=document.createElement('style');"
                    "st.textContent='html,body{-webkit-user-select:none;user-select:none}"
                    "input,textarea,select,[contenteditable]{-webkit-user-select:text !important;user-select:text !important}';"
                    "(document.head||document.documentElement).appendChild(st);"
                    "document.addEventListener('contextmenu',function(e){e.preventDefault();},false);";
    WKUserScript *script = [[WKUserScript alloc] initWithSource:js
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentEnd
                                               forMainFrameOnly:YES];
    [conf.userContentController addUserScript:script];

    self.webView = [[WKWebView alloc] initWithFrame:self.container.bounds configuration:conf];
    self.webView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.webView.navigationDelegate = self;
    self.webView.UIDelegate = self;
    self.webView.opaque = YES;
    self.webView.backgroundColor = [UIColor colorWithRed:0.965 green:0.961 blue:0.949 alpha:1.0];
    if ([self.webView respondsToSelector:@selector(setAllowsBackForwardNavigationGestures:)]) {
        self.webView.allowsBackForwardNavigationGestures = NO;
    }
    // 禁用手势缩放（页面是固定布局，缩放会破坏排版并便于局部放大拍照）
    self.webView.scrollView.maximumZoomScale = 1.0;
    self.webView.scrollView.minimumZoomScale = 1.0;

    /* 防截屏分两档：
       - 默认【软防护】：截图告警 + 录屏/后台遮罩 + 网页水印，不影响任何输入
       - 硬件级（把网页塞进安全输入框内部）：能挡真机截图，但会导致键盘弹不出、输入框点不动，
         因此默认关闭，只在三连击设置里手动开启 */
    BOOL hwGuard = [[NSUserDefaults standardUserDefaults] boolForKey:@"of_hw_guard"];
    self.shielded = hwGuard ? [ScreenGuard protectView:self.webView inHost:self.container] : NO;
    if (!self.shielded) {
        self.webView.frame = self.container.bounds;
        [self.container addSubview:self.webView];
    }

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleCornerTap:)];
    tap.numberOfTapsRequired = 1;
    // 不能吞掉网页里的点击事件
    tap.cancelsTouchesInView = NO;
    tap.delaysTouchesEnded = NO;
    [self.view addGestureRecognizer:tap];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    /* iPhone 刘海 / 底部手势条：留出安全区，避免顶栏和底部按钮被挡住 */
    CGRect safe = self.view.bounds;
    if (@available(iOS 11.0, *)) {
        safe = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
    }
    self.container.frame = safe;
    if (!self.shielded) {
        self.webView.frame = self.container.bounds;
    }
    self.configView.frame = self.view.bounds;
}

- (void)loadServer:(NSString *)urlString {
    NSString *trimmed = [urlString stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![trimmed hasPrefix:@"http"]) trimmed = [@"http://" stringByAppendingString:trimmed];
    NSURL *url = [NSURL URLWithString:trimmed];
    if (!url) { [self showTip:@"地址格式不正确，例如 192.168.1.70:8080"]; return; }
    [[NSUserDefaults standardUserDefaults] setObject:trimmed forKey:kServerURLKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    self.configView.hidden = YES;
    self.tipLabel.text = @"";
    [self.webView loadRequest:[NSURLRequest requestWithURL:url cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:20]];
    [self armLoadTimer:trimmed];
}

/** WebView 自身超时不可靠，这里自己掐表：15 秒还没加载完就提示超时 */
- (void)armLoadTimer:(NSString *)urlString {
    [self.loadTimer invalidate];
    self.loadTimer = [NSTimer scheduledTimerWithTimeInterval:15.0 target:self selector:@selector(onLoadTimeout:) userInfo:urlString repeats:NO];
}

- (void)cancelLoadTimer {
    [self.loadTimer invalidate];
    self.loadTimer = nil;
}

- (void)onLoadTimeout:(NSTimer *)timer {
    if (!self.configView.hidden) return;
    [self.webView stopLoading];
    self.configView.hidden = NO;
    self.urlField.text = [self shownServer:([[NSUserDefaults standardUserDefaults] stringForKey:kServerURLKey] ?: kDefaultServer)];
    [self showTip:@"连接服务器超时\n\n服务器 15 秒内没有响应。现场无线信号弱、服务器正忙或 IP 变了都可能这样。\n可点「重试」再连一次，或修改上面的服务器地址后再连。"];
}

- (void)retryLast {
    NSString *u = [[NSUserDefaults standardUserDefaults] stringForKey:kServerURLKey];
    if (u.length == 0) u = self.urlField.text;
    if (u.length == 0) { [self showTip:@"请先填写服务器地址，例如 192.168.1.70:8080"]; return; }
    [self showTip:@""];
    [self loadServer:u];
}

#pragma mark - 服务器地址设置页

- (void)buildConfigView {
    UIView *v = [[UIView alloc] initWithFrame:self.view.bounds];
    v.backgroundColor = [UIColor colorWithRed:0.078 green:0.075 blue:0.059 alpha:1.0];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    v.hidden = YES;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(40, 0, v.bounds.size.width - 80, 30)];
    title.text = @"订货会客户端";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:28 weight:UIFontWeightSemibold];
    title.textAlignment = NSTextAlignmentCenter;

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(40, 0, v.bounds.size.width - 80, 24)];
    sub.text = @"请输入局域网内服务端地址（如 192.168.1.70:8080）";
    sub.textColor = [UIColor colorWithWhite:0.62 alpha:1.0];
    sub.font = [UIFont systemFontOfSize:14];
    sub.textAlignment = NSTextAlignmentCenter;

    self.urlField = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 420, 52)];
    self.urlField.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.06];
    self.urlField.textColor = [UIColor whiteColor];
    self.urlField.tintColor = [UIColor colorWithRed:0.79 green:0.66 blue:0.45 alpha:1.0];
    self.urlField.layer.cornerRadius = 4;
    self.urlField.layer.borderWidth = 1;
    self.urlField.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.14].CGColor;
    self.urlField.textAlignment = NSTextAlignmentCenter;
    self.urlField.keyboardType = UIKeyboardTypeURL;
    self.urlField.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.urlField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.urlField.placeholder = @"http://192.168.1.70:8080";
    /* v1.8：内置服务器地址 —— 没存过就先把默认地址填进去，点「进入订货会」即可连 */
    NSString *savedURL = [[NSUserDefaults standardUserDefaults] stringForKey:kServerURLKey];
    self.urlField.text = [self shownServer:(savedURL.length ? savedURL : kDefaultServer)];

    /* v1.8：最近 5 个登录成功过的地址，输入框上面一行一个，点回填、点 ✕ 删除 */
    self.recentStack = [[UIStackView alloc] initWithFrame:CGRectZero];
    self.recentStack.axis = UILayoutConstraintAxisVertical;
    self.recentStack.spacing = 6;
    self.recentStack.alignment = UIStackViewAlignmentFill;
    self.recentStack.distribution = UIStackViewDistributionFill;
    self.recentStack.translatesAutoresizingMaskIntoConstraints = NO;

    /* v1.8：设置页顶部显示品牌 logo（工程内置 logo.png，与客户端左上角同一张） */
    self.logoView = [[UIImageView alloc] initWithFrame:CGRectZero];
    self.logoView.image = [UIImage imageNamed:@"logo"];
    self.logoView.contentMode = UIViewContentModeScaleAspectFit;
    self.logoView.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *go = [UIButton buttonWithType:UIButtonTypeSystem];
    go.frame = CGRectMake(0, 0, 420, 52);
    go.backgroundColor = [UIColor colorWithRed:0.79 green:0.66 blue:0.45 alpha:1.0];
    [go setTitle:@"进入订货会" forState:UIControlStateNormal];
    [go setTitleColor:[UIColor colorWithRed:0.1 green:0.08 blue:0.04 alpha:1.0] forState:UIControlStateNormal];
    go.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    go.layer.cornerRadius = 4;
    [go addTarget:self action:@selector(saveAndLoad) forControlEvents:UIControlEventTouchUpInside];

    self.tipLabel = [[UILabel alloc] initWithFrame:CGRectMake(40, 0, v.bounds.size.width - 80, 20)];
    self.tipLabel.textColor = [UIColor colorWithRed:0.85 green:0.45 blue:0.4 alpha:1.0];
    self.tipLabel.font = [UIFont systemFontOfSize:13];
    self.tipLabel.textAlignment = NSTextAlignmentCenter;
    self.tipLabel.numberOfLines = 0;
    self.tipLabel.lineBreakMode = NSLineBreakByWordWrapping;

    /* 重试：重新连上次保存的地址，不用重新输地址 */
    self.retryBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.retryBtn setTitle:@"重 试（重新连接）" forState:UIControlStateNormal];
    [self.retryBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.retryBtn.titleLabel.font = [UIFont systemFontOfSize:16];
    self.retryBtn.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    self.retryBtn.layer.cornerRadius = 4;
    self.retryBtn.layer.borderWidth = 1;
    self.retryBtn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.16].CGColor;
    [self.retryBtn addTarget:self action:@selector(retryLast) forControlEvents:UIControlEventTouchUpInside];

    // 用自动布局垂直排布
    UIView *stack = [[UIView alloc] initWithFrame:CGRectZero];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:stack];
    for (UIView *item in @[self.logoView, title, sub, self.recentStack, self.urlField, go, self.retryBtn, self.tipLabel]) {
        item.translatesAutoresizingMaskIntoConstraints = NO;
        [stack addSubview:item];
    }
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:v.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:v.centerYAnchor],
        /* 手机竖屏（375pt）也放得下：优先 420，屏幕窄时自动收窄到两侧各留 24 */
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:v.widthAnchor constant:-48],
        [self.logoView.topAnchor constraintEqualToAnchor:stack.topAnchor],
        [self.logoView.centerXAnchor constraintEqualToAnchor:stack.centerXAnchor],
        [self.logoView.heightAnchor constraintEqualToConstant:56],
        [self.logoView.widthAnchor constraintEqualToConstant:88],
        [title.topAnchor constraintEqualToAnchor:self.logoView.bottomAnchor constant:10],
        [title.heightAnchor constraintEqualToConstant:36],
        [sub.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:10],
        [sub.heightAnchor constraintEqualToConstant:24],
        [self.recentStack.topAnchor constraintEqualToAnchor:sub.bottomAnchor constant:14],
        [self.urlField.topAnchor constraintEqualToAnchor:self.recentStack.bottomAnchor constant:12],
        [self.urlField.heightAnchor constraintEqualToConstant:52],
        [go.topAnchor constraintEqualToAnchor:self.urlField.bottomAnchor constant:16],
        [go.heightAnchor constraintEqualToConstant:52],
        [self.retryBtn.topAnchor constraintEqualToAnchor:go.bottomAnchor constant:12],
        [self.retryBtn.heightAnchor constraintEqualToConstant:48],
        [self.tipLabel.topAnchor constraintEqualToAnchor:self.retryBtn.bottomAnchor constant:14],
        [self.tipLabel.heightAnchor constraintGreaterThanOrEqualToConstant:20],
        [self.tipLabel.bottomAnchor constraintEqualToAnchor:stack.bottomAnchor]
    ]];
    NSLayoutConstraint *stackW = [stack.widthAnchor constraintEqualToConstant:420];
    stackW.priority = 750;   // 有空间时保持 420，空间不足时让位给上面的 lessThanOrEqual
    stackW.active = YES;
    for (UIView *item in @[self.logoView, title, sub, self.recentStack, self.urlField, go, self.retryBtn, self.tipLabel]) {
        if (item == self.logoView) continue;
        [item.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    /* 最近地址列表建好（没记录时高度为 0，不占位） */
    [self rebuildRecentStack];

    [self.view addSubview:v];
    self.configView = v;
}

#pragma mark - 最近登录过的服务器地址（v1.8）

- (NSArray *)recentServers {
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:kRecentServersKey];
    return [a isKindOfClass:[NSArray class]] ? a : @[];
}

- (void)setRecentServers:(NSArray *)list {
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:kRecentServersKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

/** 统一成 scheme://host[:port]，去掉路径与末尾斜杠，避免同一个地址记成两条 */
- (NSString *)normalizedServer:(NSString *)raw {
    NSString *s = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!s.length) return @"";
    if (![s.lowercaseString hasPrefix:@"http"]) s = [@"http://" stringByAppendingString:s];
    NSURLComponents *c = [NSURLComponents componentsWithString:s];
    if (!c.host.length) return s;
    NSString *port = c.port ? [NSString stringWithFormat:@":%@", c.port] : @"";
    NSString *scheme = c.scheme.length ? c.scheme : @"http";
    return [NSString stringWithFormat:@"%@://%@%@", scheme, c.host, port];
}

/** 输入框 / 列表里只显示 ip:port，不带 http://，看着干净 */
- (NSString *)shownServer:(NSString *)raw {
    NSString *n = [self normalizedServer:raw];
    if ([n.lowercaseString hasPrefix:@"http://"]) return [n substringFromIndex:7];
    if ([n.lowercaseString hasPrefix:@"https://"]) return [n substringFromIndex:8];
    return n;
}

/** 页面真正加载成功时调用：把地址提到最前，最多留 5 条 */
- (void)rememberServer:(NSString *)raw {
    NSString *n = [self normalizedServer:raw];
    if (!n.length) return;
    NSMutableArray *list = [NSMutableArray arrayWithArray:[self recentServers]];
    NSString *shown = [self shownServer:n];
    NSInteger hit = -1;
    for (NSInteger i = 0; i < (NSInteger)list.count; i++) {
        if ([[self shownServer:list[i]] caseInsensitiveCompare:shown] == NSOrderedSame) { hit = i; break; }
    }
    if (hit >= 0) [list removeObjectAtIndex:(NSUInteger)hit];
    [list insertObject:n atIndex:0];
    while (list.count > 5) [list removeLastObject];
    [self setRecentServers:list];
    [self rebuildRecentStack];
}

- (void)rebuildRecentStack {
    if (!self.recentStack) return;
    for (UIView *sv in [self.recentStack.arrangedSubviews copy]) {
        [self.recentStack removeArrangedSubview:sv];
        [sv removeFromSuperview];
    }
    NSArray *list = [self recentServers];
    for (NSInteger i = 0; i < (NSInteger)list.count; i++) {
        NSString *shown = [self shownServer:list[i]];
        UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        row.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.05];
        row.layer.cornerRadius = 4;
        row.layer.borderWidth = 1;
        row.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.10].CGColor;

        UIButton *pick = [UIButton buttonWithType:UIButtonTypeSystem];
        [pick setTitle:shown forState:UIControlStateNormal];
        [pick setTitleColor:[UIColor colorWithWhite:0.92 alpha:1.0] forState:UIControlStateNormal];
        pick.titleLabel.font = [UIFont systemFontOfSize:14];
        pick.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        pick.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 0);
        pick.tag = 5000 + i;
        [pick addTarget:self action:@selector(tapRecentServer:) forControlEvents:UIControlEventTouchUpInside];
        pick.translatesAutoresizingMaskIntoConstraints = NO;
        [row addSubview:pick];

        UIButton *del = [UIButton buttonWithType:UIButtonTypeSystem];
        [del setTitle:@"✕" forState:UIControlStateNormal];
        [del setTitleColor:[UIColor colorWithWhite:0.55 alpha:1.0] forState:UIControlStateNormal];
        del.titleLabel.font = [UIFont systemFontOfSize:14];
        del.tag = 6000 + i;
        [del addTarget:self action:@selector(delRecentServer:) forControlEvents:UIControlEventTouchUpInside];
        del.translatesAutoresizingMaskIntoConstraints = NO;
        [row addSubview:del];

        [NSLayoutConstraint activateConstraints:@[
            [row.heightAnchor constraintEqualToConstant:32],
            [pick.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
            [pick.topAnchor constraintEqualToAnchor:row.topAnchor],
            [pick.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
            [pick.trailingAnchor constraintEqualToAnchor:del.leadingAnchor constant:-4],
            [del.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-4],
            [del.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [del.widthAnchor constraintEqualToConstant:32]
        ]];
        [self.recentStack addArrangedSubview:row];
    }
}

- (void)tapRecentServer:(UIButton *)sender {
    NSArray *list = [self recentServers];
    NSInteger i = sender.tag - 5000;
    if (i < 0 || i >= (NSInteger)list.count) return;
    self.urlField.text = [self shownServer:list[i]];
    [self showTip:@""];
}

- (void)delRecentServer:(UIButton *)sender {
    NSArray *list = [self recentServers];
    NSInteger i = sender.tag - 6000;
    if (i < 0 || i >= (NSInteger)list.count) return;
    NSMutableArray *m = [NSMutableArray arrayWithArray:list];
    [m removeObjectAtIndex:(NSUInteger)i];
    [self setRecentServers:m];
    [self rebuildRecentStack];
}

- (void)saveAndLoad {
    [self.urlField resignFirstResponder];
    [self loadServer:self.urlField.text];
}

- (void)showTip:(NSString *)text {
    self.configView.hidden = NO;
    self.tipLabel.text = text;
}

#pragma mark - 左上角三连击进入设置

- (void)handleCornerTap:(UITapGestureRecognizer *)tap {
    CGPoint p = [tap locationInView:self.view];
    if (p.x > 70 || p.y > 70) { self.cornerTapCount = 0; return; }
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now - self.lastTapTime > 1.2) self.cornerTapCount = 0;
    self.lastTapTime = now;
    self.cornerTapCount += 1;
    if (self.cornerTapCount >= 3) {
        self.cornerTapCount = 0;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"服务器设置"
                                                                      message:@"修改后需要重新进入订货会"
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = [[NSUserDefaults standardUserDefaults] stringForKey:kServerURLKey];
            tf.keyboardType = UIKeyboardTypeURL;
            tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"保存并重载" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [self loadServer:alert.textFields.firstObject.text];
        }]];
        /* 现场排查用：可在软/硬防截屏之间切换。硬件级能挡真机截图，但键盘可能弹不出，默认关闭 */
        BOOL hw = [[NSUserDefaults standardUserDefaults] boolForKey:@"of_hw_guard"];
        NSString *guardTitle = [NSString stringWithFormat:@"硬件防截屏：%@（重启生效）", hw ? @"开" : @"关"];
        [alert addAction:[UIAlertAction actionWithTitle:guardTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [[NSUserDefaults standardUserDefaults] setBool:!hw forKey:@"of_hw_guard"];
            [[NSUserDefaults standardUserDefaults] synchronize];
            [self showTip:(hw ? @"已关闭硬件级防截屏，从后台彻底关闭 App 再打开即可正常输入"
                             : @"已开启硬件级防截屏（键盘可能无法弹出），从后台彻底关闭 App 再打开生效")];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

#pragma mark - 截图告警

- (void)handleScreenshot {
    [self.webView evaluateJavaScript:@"window.__ofNativeScreenshot && window.__ofNativeScreenshot()" completionHandler:nil];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"已记录截屏行为"
                                                                  message:@"本页面含账号水印，截屏图片可通过水印追溯到操作账号。请勿外传订货资料。"
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"我知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 录屏 / 后台隐私遮罩

- (UIView *)privacyMask {
    if (!_privacyMask) {
        _privacyMask = [[UIView alloc] initWithFrame:self.view.bounds];
        _privacyMask.backgroundColor = [UIColor colorWithRed:0.078 green:0.075 blue:0.059 alpha:1.0];
        _privacyMask.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _privacyMask.hidden = YES;

        UILabel *lab = [[UILabel alloc] initWithFrame:_privacyMask.bounds];
        lab.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        lab.text = @"内容已隐藏\n（检测到录屏或应用不在前台）";
        lab.numberOfLines = 0;
        lab.textAlignment = NSTextAlignmentCenter;
        lab.textColor = [UIColor colorWithWhite:0.75 alpha:1.0];
        lab.font = [UIFont systemFontOfSize:18 weight:UIFontWeightMedium];
        [_privacyMask addSubview:lab];

        [self.view addSubview:_privacyMask];
    }
    return _privacyMask;
}

- (void)showPrivacyMask {
    self.privacyMask.hidden = NO;
    [self.view bringSubviewToFront:self.privacyMask];
}

- (void)handleCaptureChange {
    BOOL captured = NO;
    if (@available(iOS 11.0, *)) {
        captured = UIScreen.mainScreen.isCaptured;
    }
    BOOL active = (UIApplication.sharedApplication.applicationState == UIApplicationStateActive);
    if (!captured && active) {
        self.privacyMask.hidden = YES;
        /* 回到前台：让网页立刻查一次资料版本（后台改图/导入后不用等 30 秒） */
        [self nudgeRevCheck];
    } else {
        [self showPrivacyMask];
    }
}

/* 通知网页「回前台了」，触发一次 /api/rev 比对（v1.5） */
- (void)nudgeRevCheck {
    if (!self.webView) return;
    [self.webView evaluateJavaScript:@"window.__ofCheckRev && window.__ofCheckRev()" completionHandler:nil];
}

#pragma mark - WKNavigationDelegate

- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation {
    [self cancelLoadTimer];
    self.tipLabel.text = @"";
    /* v1.8：页面真的加载出来了 → 这个服务器地址算「连通过」，记进最近 5 条 */
    NSString *u = webView.URL.absoluteString;
    if (u.length && ![webView.URL.scheme isEqualToString:@"about"]) {
        [self rememberServer:u];
    }
    /* 页面加载完再补一次输入框可选中声明（部分页面 CSS 会全局关掉 user-select） */
    [webView evaluateJavaScript:@"(function(){var st=document.createElement('style');"
        "st.textContent='input,textarea,select,[contenteditable]{-webkit-user-select:text !important;user-select:text !important}';"
        "(document.head||document.documentElement).appendChild(st);})();"
              completionHandler:nil];
}

- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self cancelLoadTimer];
    [self showLoadError:error];
}

/** 把 NSURLError 翻成现场能看懂的中文，并给出对应操作 */
- (void)showLoadError:(NSError *)error {
    NSString *title = @"连接服务器失败";
    NSString *hint = @"请检查 iPad 是否连上现场 Wi-Fi，以及服务器电脑是否开机。";
    switch (error.code) {
        case NSURLErrorTimedOut:
            title = @"连接服务器超时";
            hint = @"服务器 15–20 秒内没有响应，可能是信号弱或服务器正忙。点「重试」再连一次。";
            break;
        case NSURLErrorCannotFindHost:
        case NSURLErrorDNSLookupFailed:
            title = @"找不到服务器";
            hint = @"这个地址在网络上不存在。请确认填的是服务器电脑的局域网 IP（如 192.168.1.70:8080），且 iPad 连的是现场 Wi-Fi。";
            break;
        case NSURLErrorCannotConnectToHost:
            title = @"服务器拒绝连接";
            hint = @"IP 能通但端口没有服务在跑。请管理员确认服务器上「启动服务.bat」已运行、防火墙放行 8080。";
            break;
        case NSURLErrorNotConnectedToInternet:
            title = @"网络已断开";
            hint = @"iPad 没有连上网络，请连回订货会现场 Wi-Fi 后点「重试」。";
            break;
        case NSURLErrorNetworkConnectionLost:
            title = @"网络连接中断";
            hint = @"连接过程中网络断了，请确认 Wi-Fi 稳定后重试。";
            break;
        default:
            break;
    }
    self.configView.hidden = NO;
    self.urlField.text = [self shownServer:([[NSUserDefaults standardUserDefaults] stringForKey:kServerURLKey] ?: kDefaultServer)];
    NSString *msg = [NSString stringWithFormat:@"%@\n\n%@\n\n技术信息：%@ (%ld)\n地址：%@",
                     title, hint, error.localizedDescription ?: @"", (long)error.code,
                     [[NSUserDefaults standardUserDefaults] stringForKey:kServerURLKey] ?: @""];
    [self showTip:msg];
}

- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    [webView reload];
}

@end

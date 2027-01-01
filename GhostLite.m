#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static NSString *const kRead = @"gl_read", *const kOnline = @"gl_online", *const kTyping = @"gl_typing", *const kButton = @"gl_button", *const kAds = @"gl_ads";
static BOOL On(NSString *k) { return [NSUserDefaults.standardUserDefaults boolForKey:k]; }

#pragma mark - Chặn request MTProto

static void (*origAdd)(id, SEL, id);
static NSUInteger gBlocked = 0;   // số lần đã chặn báo "đã đọc"
static void hookAdd(id self, SEL _cmd, id req) {
    NSData *p = [req valueForKey:@"payload"];
    if (p.length >= 4) {
        uint32_t c = 0; NSUInteger off = 0;
        [p getBytes:&c length:4];
        if (c == 0xcb9f372d && p.length >= 16) {           // invokeAfterMsg
            off = 12; [p getBytes:&c range:NSMakeRange(off, 4)];
        }
        // messages.getSponsoredMessages: chặn tải quảng cáo
        if (On(kAds) && c == 0x3d6ce850) return;
        // setTyping
        if (On(kTyping) && c == 0x58943ee2) return;
        // readHistory, channels.readHistory, readMessageContents (x2), readDiscussion
        if (On(kRead) && (c == 0x0e306d3a || c == 0xcc104937 || c == 0x36a73f77 ||
                          c == 0xeab5dc38 || c == 0xf731a9f4)) { gBlocked++; return; }
        // account.updateStatus: ép offline = true
        if (On(kOnline) && c == 0x6628562c && p.length >= off + 8) {
            NSMutableData *m = [p mutableCopy];
            uint32_t yes = 0x997275b5;
            [m replaceBytesInRange:NSMakeRange(m.length - 4, 4) withBytes:&yes];
            [req setValue:m forKey:@"payload"];
        }
    }
    origAdd(self, _cmd, req);
}

#pragma mark - Dịch clipboard

static UIViewController *TopVC(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) {
            if (!w.isKeyWindow) continue;
            UIViewController *v = w.rootViewController;
            while (v.presentedViewController) v = v.presentedViewController;
            return v;
        }
    }
    return nil;
}

static void Show(NSString *title, NSString *msg) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [TopVC() presentViewController:a animated:YES completion:nil];
}

static void Translate(NSString *text) {
    if (!text.length) { Show(@"Dịch", @"Không có chữ để dịch"); return; }
    NSURLComponents *u = [NSURLComponents componentsWithString:@"https://translate.googleapis.com/translate_a/single"];
    NSCharacterSet *ok = [NSCharacterSet alphanumericCharacterSet];
    u.percentEncodedQuery = [@"client=gtx&sl=auto&tl=vi&dt=t&q=" stringByAppendingString:
        [text stringByAddingPercentEncodingWithAllowedCharacters:ok]];
    [[NSURLSession.sharedSession dataTaskWithURL:u.URL completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSMutableString *out = [NSMutableString string];
        id j = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
        if ([j isKindOfClass:NSArray.class] && [[j firstObject] isKindOfClass:NSArray.class])
            for (NSArray *part in [j firstObject])
                if ([part.firstObject isKindOfClass:NSString.class]) [out appendString:part.firstObject];
        dispatch_async(dispatch_get_main_queue(), ^{ Show(@"Bản dịch", out.length ? out : @"Không dịch được"); });
    }] resume];
}

#pragma mark - Nút dịch cạnh tin nhắn

static BOOL IsNode(UIView *v, NSString *suffix) {
    SEL s = NSSelectorFromString(@"asyncdisplaykit_node");
    if (![v respondsToSelector:s]) return NO;
    id node = [v valueForKey:@"asyncdisplaykit_node"];
    return node && [NSStringFromClass([node class]) hasSuffix:suffix];
}
static UIView *FindNode(UIView *v, NSString *suffix) {
    if (IsNode(v, suffix)) return v;
    for (UIView *c in v.subviews) { UIView *f = FindNode(c, suffix); if (f) return f; }
    return nil;
}
// Lấy chữ từ nhãn trợ năng (VoiceOver) dài nhất trong tin nhắn
static NSString *TextOf(UIView *v) {
    NSString *best = v.accessibilityValue.length ? v.accessibilityValue : v.accessibilityLabel;
    for (UIView *c in v.subviews) {
        if (c.tag == 7777) continue;
        NSString *t = TextOf(c);
        if (t.length > best.length) best = t;
    }
    return best;
}

@interface GLEye : NSObject
+ (void)refresh:(UIWindow *)w;
@end

@interface GLButton : NSObject
@end
@implementation GLButton
+ (void)tap:(UIButton *)b { Translate(TextOf(b.superview)); }
+ (void)scan:(UIView *)v {
    if (!IsNode(v, @".ChatMessageBubbleItemNode")) {
        for (UIView *c in v.subviews) [self scan:c];
        return;
    }
    UIButton *b = (UIButton *)[v viewWithTag:7777];
    UIView *bg = On(kButton) ? FindNode(v, @".ChatMessageBackground") : nil;
    if (!bg) { [b removeFromSuperview]; return; }
    if (!b) {
        b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.tag = 7777;
        b.backgroundColor = UIColor.systemBackgroundColor;
        b.layer.cornerRadius = 15;
        [b setImage:[UIImage systemImageNamed:@"globe"] forState:UIControlStateNormal];
        [b addTarget:self action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [v addSubview:b];
    }
    CGRect f = [bg convertRect:bg.bounds toView:v];
    CGFloat x = CGRectGetMidX(f) < v.bounds.size.width / 2 ? CGRectGetMaxX(f) + 4 : CGRectGetMinX(f) - 34;
    x = MAX(2, MIN(x, v.bounds.size.width - 32));
    b.frame = CGRectMake(x, CGRectGetMaxY(f) - 32, 30, 30);
}
+ (void)tick {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if (s.activationState == UISceneActivationStateForegroundActive && [s isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)s).windows) {
                [self scan:w];
                if (w.isKeyWindow) [GLEye refresh:w];
            }
}
@end

#pragma mark - Menu

@interface GLMenu : UITableViewController
@end
@implementation GLMenu
- (NSArray *)rows { return @[@[@"Xem tin nhắn ẩn danh", kRead], @[@"Tắt trực tuyến", kOnline], @[@"Ẩn đang nhập", kTyping], @[@"Nút dịch cạnh tin nhắn", kButton], @[@"Chặn quảng cáo", kAds]]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"GhostLite";
    UILabel *f = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 0, 56)];
    f.text = @"JB×TS 🇻🇳";
    f.textAlignment = NSTextAlignmentCenter;
    f.textColor = UIColor.secondaryLabelColor;
    self.tableView.tableFooterView = f;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 6; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (i.row == 5) { c.textLabel.text = @"Dịch nội dung đã sao chép"; c.textLabel.textColor = UIColor.systemBlueColor; return c; }
    c.textLabel.text = self.rows[i.row][0];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    UISwitch *s = [UISwitch new]; s.tag = i.row; s.on = On(self.rows[i.row][1]);
    [s addTarget:self action:@selector(flip:) forControlEvents:UIControlEventValueChanged];
    c.accessoryView = s;
    return c;
}
- (void)flip:(UISwitch *)s { [NSUserDefaults.standardUserDefaults setBool:s.on forKey:self.rows[s.tag][1]]; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)i {
    [t deselectRowAtIndexPath:i animated:YES];
    if (i.row == 5) Translate(UIPasteboard.generalPasteboard.string);
}
@end

@interface GLOpener : NSObject <UIGestureRecognizerDelegate>
@end
@implementation GLOpener
// Điểm chạm có nằm trên tab tin nhắn ở đáy màn hình không
+ (BOOL)chatTab:(UIView *)v point:(CGPoint)p window:(UIWindow *)w {
    if (v.hidden || v.alpha < 0.01) return NO;
    NSString *l = v.accessibilityLabel;
    if (l.length) {
        CGRect f = [v convertRect:v.bounds toView:w];
        if (CGRectContainsPoint(f, p) && f.size.width < w.bounds.size.width / 2 &&
            CGRectGetMidY(f) > w.bounds.size.height - 110)
            for (NSString *name in @[@"Chats", @"Tin nhắn", @"Trò chuyện", @"Đoạn chat"])
                if ([l hasPrefix:name]) return YES;
    }
    for (UIView *c in v.subviews) if ([self chatTab:c point:p window:w]) return YES;
    return NO;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    UIWindow *w = (UIWindow *)g.view;
    return [GLOpener chatTab:w point:[t locationInView:w] window:w];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o { return YES; }
+ (void)open:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || TopVC().presentingViewController) return;
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:[[GLMenu alloc] initWithStyle:UITableViewStyleInsetGrouped]];
    [TopVC() presentViewController:n animated:YES completion:nil];
}
@end

#pragma mark - Nút con mắt

@implementation GLEye
+ (void)refresh:(UIWindow *)w {
    static UIButton *eye;
    if (!eye) {
        eye = [UIButton buttonWithType:UIButtonTypeSystem];
        eye.frame = CGRectMake(w.bounds.size.width - 52, w.bounds.size.height * 0.62, 44, 44);
        eye.layer.cornerRadius = 22;
        eye.backgroundColor = UIColor.systemBackgroundColor;
        eye.titleLabel.font = [UIFont systemFontOfSize:10];
        [eye addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
        [eye addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:GLOpener.class action:@selector(open:)]];
        [eye addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    }
    if (eye.superview != w) [w addSubview:eye];
    [w bringSubviewToFront:eye];
    BOOL on = On(kRead);
    [eye setImage:[UIImage systemImageNamed:on ? @"eye.slash.fill" : @"eye"] forState:UIControlStateNormal];
    eye.tintColor = on ? UIColor.systemGreenColor : UIColor.systemGrayColor;
    [eye setTitle:(on && gBlocked) ? [NSString stringWithFormat:@"%lu", (unsigned long)gBlocked] : nil forState:UIControlStateNormal];
}
+ (void)toggle {
    [NSUserDefaults.standardUserDefaults setBool:!On(kRead) forKey:kRead];
}
+ (void)drag:(UIPanGestureRecognizer *)g {
    g.view.center = [g locationInView:g.view.superview];
}
@end

__attribute__((constructor)) static void init(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t) { [GLButton tick]; }];
    });
    Method m = class_getInstanceMethod(NSClassFromString(@"MTRequestMessageService"), NSSelectorFromString(@"addRequest:"));
    if (m) origAdd = (void *)method_setImplementation(m, (IMP)hookAdd);
    [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeKeyNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
        UIWindow *w = n.object;
        static char key;
        if (objc_getAssociatedObject(w, &key)) return;
        UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:GLOpener.class action:@selector(open:)];
        g.numberOfTouchesRequired = 3;
        g.cancelsTouchesInView = NO;
        [w addGestureRecognizer:g];
        objc_setAssociatedObject(w, &key, g, OBJC_ASSOCIATION_RETAIN);
        static GLOpener *delegate;
        if (!delegate) delegate = [GLOpener new];
        UILongPressGestureRecognizer *tab = [[UILongPressGestureRecognizer alloc] initWithTarget:GLOpener.class action:@selector(open:)];
        tab.delegate = delegate;
        [w addGestureRecognizer:tab];
    }];
}

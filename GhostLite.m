#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static NSString *const kRead = @"gl_read", *const kOnline = @"gl_online", *const kTyping = @"gl_typing";
static BOOL On(NSString *k) { return [NSUserDefaults.standardUserDefaults boolForKey:k]; }

#pragma mark - Chặn request MTProto

static void (*origAdd)(id, SEL, id);
static void hookAdd(id self, SEL _cmd, id req) {
    NSData *p = [req valueForKey:@"payload"];
    if (p.length >= 4) {
        uint32_t c = 0; NSUInteger off = 0;
        [p getBytes:&c length:4];
        if (c == 0xcb9f372d && p.length >= 16) {           // invokeAfterMsg
            off = 12; [p getBytes:&c range:NSMakeRange(off, 4)];
        }
        // setTyping
        if (On(kTyping) && c == 0x58943ee2) return;
        // readHistory, channels.readHistory, readMessageContents (x2), readDiscussion
        if (On(kRead) && (c == 0x0e306d3a || c == 0xcc104937 || c == 0x36a73f77 ||
                          c == 0xeab5dc38 || c == 0xf731a9f4)) return;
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

static void Translate(void) {
    NSString *text = UIPasteboard.generalPasteboard.string;
    if (!text.length) { Show(@"Dịch", @"Clipboard trống"); return; }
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

#pragma mark - Menu

@interface GLMenu : UITableViewController
@end
@implementation GLMenu
- (NSArray *)rows { return @[@[@"Xem tin nhắn ẩn danh", kRead], @[@"Tắt trực tuyến", kOnline], @[@"Ẩn đang nhập", kTyping]]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"GhostLite"; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return 4; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)i {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (i.row == 3) { c.textLabel.text = @"Dịch nội dung đã sao chép"; c.textLabel.textColor = UIColor.systemBlueColor; return c; }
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
    if (i.row == 3) Translate();
}
@end

@interface GLOpener : NSObject
@end
@implementation GLOpener
+ (void)open:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:[[GLMenu alloc] initWithStyle:UITableViewStyleInsetGrouped]];
    [TopVC() presentViewController:n animated:YES completion:nil];
}
@end

__attribute__((constructor)) static void init(void) {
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
    }];
}

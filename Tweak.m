#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const kRead = @"JBTSGhostRead";
static NSString *const kOnline = @"JBTSGhostOnline";
static NSString *const kTyping = @"JBTSGhostTyping";

static BOOL on(NSString *k) { return [NSUserDefaults.standardUserDefaults boolForKey:k]; }

static NSUInteger nSeen, nRead, nTyping, nOnline, nMade, nHooked;
static NSMutableString *info;
static NSUInteger nPack;
static IMP ourAdd;
static Class svcClass;

// Trả về YES nếu yêu cầu cần bị bỏ
static BOOL filter(id request) {
    NSData *p = nil;
    if ([request respondsToSelector:@selector(payload)])
        p = ((NSData *(*)(id, SEL))objc_msgSend)(request, @selector(payload));
    if (p.length < 4) return NO;
    uint32_t c = 0;
    [p getBytes:&c length:4];
    // messages.readHistory, channels.readHistory
    if (on(kRead) && (c == 0x0e306d3a || c == 0xcc104937)) { nRead++; return YES; }
    // messages.setTyping
    if (on(kTyping) && c == 0x58943ee2) { nTyping++; return YES; }
    // account.updateStatus: ép offline = boolTrue
    if (on(kOnline) && c == 0x6628562c && p.length == 8) {
        uint32_t yes = 0x997275b5;
        NSMutableData *m = [p mutableCopy];
        [m replaceBytesInRange:NSMakeRange(4, 4) withBytes:&yes];
        if (![m isEqualToData:p]) { [request setValue:m forKey:@"payload"]; nOnline++; }
    }
    return NO;
}

static void hook_add(void (*orig)(id, SEL, id), id self, SEL _cmd, id request) {
    nSeen++;
    if (filter(request)) return;
    orig(self, _cmd, request);
}

// Điểm chặn dự phòng: lọc hàng đợi ngay trước khi đóng gói gửi đi
static void hookPack(void) {
    static BOOL done;
    SEL sel = NSSelectorFromString(@"mtProtoMessageTransaction:authInfoSelector:sessionInfo:scheme:");
    Method m = class_getInstanceMethod(objc_getClass("MTRequestMessageService"), sel);
    if (done || !m) return;
    done = YES;
    id (*orig)(id, SEL, id, NSInteger, id, id) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^id(id me, id proto, NSInteger auth, id session, id scheme) {
        nPack++;
        NSMutableArray *reqs = [me valueForKey:@"_requests"];
        for (id r in [reqs copy])
            if (filter(r)) [reqs removeObject:r];
        return orig(me, sel, proto, auth, session, scheme);
    }));
}

@interface JBTSMenu : NSObject
@end

static UIWindow *gPanel;

static UILabel *label(UIView *card, NSString *text, CGFloat y, CGFloat w, UIFont *font, UIColor *color) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w, 32)];
    l.text = text; l.font = font; l.textColor = color;
    l.adjustsFontSizeToFitWidth = YES;
    [card addSubview:l];
    return l;
}

@implementation JBTSMenu
+ (NSArray *)keys { return @[kRead, kOnline, kTyping]; }

+ (void)open:(UIWindow *)w {
    if (gPanel) return;
    CGFloat cw = MIN(w.bounds.size.width - 40, 350), sw = cw - 40;
    UIView *bg = [[UIView alloc] initWithFrame:w.bounds];
    bg.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    card.backgroundColor = UIColor.systemBackgroundColor;
    card.layer.cornerRadius = 24;

    UIFont *bold = [UIFont boldSystemFontOfSize:17], *normal = [UIFont systemFontOfSize:16];
    label(card, @"JBTSGhost", 14, sw - 40, bold, UIColor.labelColor);
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
    x.frame = CGRectMake(cw - 56, 10, 44, 40);
    x.titleLabel.font = [UIFont systemFontOfSize:24];
    [x setTitle:@"✕" forState:UIControlStateNormal];
    [x addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:x];

    CGFloat y = 56;
    NSArray *names = @[@"Xem tin nhắn ẩn danh", @"Tắt trực tuyến", @"Ẩn đang nhập",
        @"Lưu tin nhắn đã xoá", @"Lịch sử sửa tin nhắn", @"Dịch tin nhắn (clipboard)", @"Chạm 2 lần sao chép"];
    for (NSUInteger i = 0; i < names.count; i++) {
        if (i == 0) { label(card, @"Quyền riêng tư", y, sw, bold, UIColor.labelColor); y += 36; }
        if (i == 3) { label(card, @"Trò chuyện (chưa hỗ trợ)", y, sw, bold, UIColor.labelColor); y += 36; }
        BOOL ready = i < 3;
        label(card, names[i], y, sw - 62, normal, ready ? UIColor.labelColor : UIColor.secondaryLabelColor);
        UISwitch *s = [[UISwitch alloc] initWithFrame:CGRectMake(cw - 72, y, 51, 31)];
        s.tag = i; s.enabled = ready;
        s.on = ready && on([self keys][i]);
        [s addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
        [card addSubview:s];
        y += 42;
    }

    UIButton *credit = [UIButton buttonWithType:UIButtonTypeSystem];
    credit.frame = CGRectMake(20, y + 4, sw, 34);
    [credit setTitle:@"By Yuan ( JB×TS…) Tele @yuansii97" forState:UIControlStateNormal];
    [credit addTarget:self action:@selector(credit) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:credit];
    y += 42;

    UILabel *d = label(card, @"", y, sw, [UIFont systemFontOfSize:11], UIColor.secondaryLabelColor);
    d.numberOfLines = 0;
    Method am = class_getInstanceMethod(svcClass, NSSelectorFromString(@"addRequest:"));
    BOOL kept = am && method_getImplementation(am) == ourAdd;
    d.text = [NSString stringWithFormat:@"Hook: %lu (%@) | Tạo: %lu | Gửi: %lu | Gói: %lu\nChặn xem: %lu | nhập: %lu | online: %lu%@",
        (unsigned long)nHooked, kept ? @"còn" : @"bị ghi đè", (unsigned long)nMade, (unsigned long)nSeen, (unsigned long)nPack,
        (unsigned long)nRead, (unsigned long)nTyping, (unsigned long)nOnline, info];
    d.frame = CGRectMake(20, y, sw, 64);
    y += 76;

    card.frame = CGRectMake((w.bounds.size.width - cw) / 2, (w.bounds.size.height - y) / 2, cw, y);
    [bg addSubview:card];
    UIViewController *vc = [UIViewController new];
    [vc.view addSubview:bg];
    gPanel = [[UIWindow alloc] initWithWindowScene:w.windowScene];
    gPanel.windowLevel = UIWindowLevelAlert + 1;
    gPanel.rootViewController = vc;
    gPanel.hidden = NO;
}
+ (void)close { gPanel.hidden = YES; gPanel = nil; }
+ (void)toggle:(UISwitch *)s {
    [NSUserDefaults.standardUserDefaults setBool:s.on forKey:[self keys][s.tag]];
}
+ (void)credit {
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://t.me/yuansii97"] options:@{} completionHandler:nil];
}
+ (void)show:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) [self open:(UIWindow *)g.view];
}
// Cử chỉ 1 ngón chỉ nhận ở vị trí tab Chat (tab thứ 3 trong 4 tab)
+ (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    if (gPanel) return NO;
    UIView *w = g.view;
    CGPoint p = [t locationInView:w];
    CGFloat rx = p.x / w.bounds.size.width;
    if ([t.view isKindOfClass:UITextView.class] || [t.view isKindOfClass:UITextField.class]) return NO;
    return p.y > w.bounds.size.height - 95 && rx > 0.52 && rx < 0.70;
}
+ (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o {
    return YES;
}
+ (void)attach:(NSNotification *)n {
    UIWindow *w = n.object;
    static char key;
    if (objc_getAssociatedObject(w, &key)) return;
    UILongPressGestureRecognizer *tab = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(show:)];
    tab.minimumPressDuration = 0.5;
    tab.delegate = (id)self;
    [w addGestureRecognizer:tab];
    UILongPressGestureRecognizer *three = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(show:)];
    three.numberOfTouchesRequired = 3;
    three.cancelsTouchesInView = NO;
    [w addGestureRecognizer:three];
    objc_setAssociatedObject(w, &key, tab, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@end

static void install(void) {
    if (nHooked) return;
    SEL sel = NSSelectorFromString(@"addRequest:");
    unsigned int total = 0;
    Class *all = objc_copyClassList(&total);
    for (unsigned int i = 0; i < total; i++) {
        const char *name = class_getName(all[i]);
        if (!strstr(name, "RequestMessageService")) continue;
        unsigned int count = 0;
        Method *list = class_copyMethodList(all[i], &count);
        for (unsigned int j = 0; j < count; j++) {
            if (method_getName(list[j]) != sel) continue;
            void (*orig)(id, SEL, id) = (void *)method_getImplementation(list[j]);
            ourAdd = imp_implementationWithBlock(^(id me, id req) {
                hook_add(orig, me, sel, req);
            });
            svcClass = all[i];
            method_setImplementation(list[j], ourAdd);
            nHooked++;
            NSString *img = @(class_getImageName(all[i]) ?: "?");
            [info appendFormat:@"\n%s (%@)", name, img.lastPathComponent];
        }
        free(list);
    }
    free(all);
}

// Đếm số yêu cầu được tạo ra, để biết app có dùng MTRequest không
static void countMade(void) {
    static BOOL done;
    SEL sel = NSSelectorFromString(@"setPayload:metadata:shortMetadata:responseParser:");
    Method m = class_getInstanceMethod(objc_getClass("MTRequest"), sel);
    if (done || !m) return;
    done = YES;
    void (*orig)(id, SEL, id, id, id, id) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, id a, id b, id c, id d) {
        nMade++;
        orig(me, sel, a, b, c, d);
    }));
}

__attribute__((constructor)) static void boot(void) {
    info = [NSMutableString new];
    install();
    countMade();
    hookPack();
    [NSNotificationCenter.defaultCenter addObserver:JBTSMenu.class selector:@selector(attach:)
        name:UIWindowDidBecomeKeyNotification object:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ install(); countMade(); hookPack(); });
}

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const kRead = @"JBTSGhostRead";
static NSString *const kOnline = @"JBTSGhostOnline";
static NSString *const kTyping = @"JBTSGhostTyping";
static NSString *const kDeleted = @"JBTSChatDeleted";
static NSString *const kEdited = @"JBTSChatEdited";
static NSString *const kTranslate = @"JBTSChatTranslate";
static NSString *const kDoubleTap = @"JBTSChatDoubleTap";
static uint32_t recent[10];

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
    // thêm: readDiscussion (nhóm có chủ đề), readMessageContents
    if (on(kRead) && (c == 0x0e306d3a || c == 0xcc104937 || c == 0xf731a9f4 ||
                      c == 0x36a73f77 || c == 0xeab5dc38)) { nRead++; return YES; }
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
    NSData *p = [request respondsToSelector:@selector(payload)]
        ? ((NSData *(*)(id, SEL))objc_msgSend)(request, @selector(payload)) : nil;
    if (p.length >= 4) {
        memmove(recent + 1, recent, sizeof(recent) - sizeof(recent[0]));
        [p getBytes:recent length:4];
    }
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
+ (NSArray *)keys { return @[kRead, kOnline, kTyping, kDeleted, kEdited, kTranslate, kDoubleTap]; }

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
        if (i == 3) { label(card, @"Trò chuyện", y, sw, bold, UIColor.labelColor); y += 36; }
        BOOL ready = i != 3 && i != 4;
        label(card, names[i], y, sw - 62, normal, ready ? UIColor.labelColor : UIColor.secondaryLabelColor);
        UISwitch *s = [[UISwitch alloc] initWithFrame:CGRectMake(cw - 72, y, 51, 31)];
        s.tag = i; s.enabled = ready;
        s.on = ready && on([self keys][i]);
        [s addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
        [card addSubview:s];
        y += 42;
    }

    UIButton *tr = [UIButton buttonWithType:UIButtonTypeSystem];
    tr.frame = CGRectMake(20, y, sw, 34);
    [tr setTitle:@"Dịch nội dung đã sao chép" forState:UIControlStateNormal];
    [tr addTarget:self action:@selector(translate) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:tr];
    y += 36;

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
    NSMutableString *codes = [NSMutableString stringWithString:@"\nMã:"];
    for (int k = 0; k < 10; k++)
        if (recent[k]) [codes appendFormat:@" %08x", recent[k]];
    d.text = [d.text stringByAppendingString:codes];
    d.frame = CGRectMake(20, y, sw, 92);
    y += 100;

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
+ (void)alert:(NSString *)text {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"JBTSGhost" message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [gPanel.rootViewController presentViewController:a animated:YES completion:nil];
}
+ (void)translate {
    if (!on(kTranslate)) { [self alert:@"Hãy bật mục Dịch tin nhắn trước."]; return; }
    NSString *src = UIPasteboard.generalPasteboard.string;
    if (!src.length) { [self alert:@"Chưa có nội dung được sao chép."]; return; }
    NSURLComponents *u = [NSURLComponents componentsWithString:@"https://translate.googleapis.com/translate_a/single"];
    u.queryItems = @[[NSURLQueryItem queryItemWithName:@"client" value:@"gtx"],
        [NSURLQueryItem queryItemWithName:@"sl" value:@"auto"], [NSURLQueryItem queryItemWithName:@"tl" value:@"vi"],
        [NSURLQueryItem queryItemWithName:@"dt" value:@"t"], [NSURLQueryItem queryItemWithName:@"q" value:src]];
    [[NSURLSession.sharedSession dataTaskWithURL:u.URL completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
        id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSMutableString *out = [NSMutableString string];
        if ([json isKindOfClass:NSArray.class] && [json count] && [json[0] isKindOfClass:NSArray.class])
            for (NSArray *part in json[0])
                if ([part isKindOfClass:NSArray.class] && part.count && [part[0] isKindOfClass:NSString.class])
                    [out appendString:part[0]];
        dispatch_async(dispatch_get_main_queue(), ^{ [self alert:out.length ? out : @"Không dịch được."]; });
    }] resume];
}
// Chạm 2 lần: lấy nhãn trợ năng của bong bóng tin nhắn (thử nghiệm)
+ (void)copyFrom:(UIView *)v {
    for (int depth = 0; v && depth < 8; depth++, v = v.superview) {
        NSString *t = v.accessibilityValue.length ? v.accessibilityValue : v.accessibilityLabel;
        if (t.length) { UIPasteboard.generalPasteboard.string = t; return; }
    }
}
// Theo dõi chạm trực tiếp, không bị cử chỉ của Telegram huỷ
+ (void)handle:(UIEvent *)e {
    static NSUInteger token;
    static CGPoint start;
    UITouch *t = e.allTouches.anyObject;
    UIWindow *w = t.window;
    if (e.type != UIEventTypeTouches || gPanel || !w) return;
    CGPoint p = [t locationInView:w];
    if (t.phase == UITouchPhaseBegan) {
        NSUInteger mine = ++token;
        start = p;
        CGFloat rx = p.x / w.bounds.size.width;
        if (p.y > w.bounds.size.height - 100 && rx > 0.50 && rx < 0.72)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (mine == token) [self open:w];
            });
    } else if (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled) {
        if (t.phase == UITouchPhaseEnded) token++;
        if (t.phase == UITouchPhaseEnded && t.tapCount == 2 && on(kDoubleTap)) [self copyFrom:t.view];
    } else if (t.phase == UITouchPhaseMoved && hypot(p.x - start.x, p.y - start.y) > 20) {
        token++;
    }
}
+ (void)show:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) [self open:(UIWindow *)g.view];
}
+ (void)attach:(NSNotification *)n {
    UIWindow *w = n.object;
    static char key;
    if (objc_getAssociatedObject(w, &key)) return;
    UILongPressGestureRecognizer *three = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(show:)];
    three.numberOfTouchesRequired = 3;
    three.cancelsTouchesInView = NO;
    [w addGestureRecognizer:three];
    objc_setAssociatedObject(w, &key, three, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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

static void hookTouches(void) {
    SEL sel = @selector(sendEvent:);
    Method m = class_getInstanceMethod(UIApplication.class, sel);
    void (*orig)(id, SEL, UIEvent *) = (void *)method_getImplementation(m);
    method_setImplementation(m, imp_implementationWithBlock(^(id me, UIEvent *e) {
        [JBTSMenu handle:e];
        orig(me, sel, e);
    }));
}

__attribute__((constructor)) static void boot(void) {
    info = [NSMutableString new];
    install();
    countMade();
    hookPack();
    hookTouches();
    [NSNotificationCenter.defaultCenter addObserver:JBTSMenu.class selector:@selector(attach:)
        name:UIWindowDidBecomeKeyNotification object:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ install(); countMade(); hookPack(); });
}

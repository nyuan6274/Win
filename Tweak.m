#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

static NSString *const kRead = @"JBTSGhostRead";
static NSString *const kOnline = @"JBTSGhostOnline";
static NSString *const kTyping = @"JBTSGhostTyping";

static BOOL on(NSString *k) { return [NSUserDefaults.standardUserDefaults boolForKey:k]; }

static void (*orig_add)(id, SEL, id);
static NSUInteger nSeen, nRead, nTyping, nOnline;
static void hook_add(id self, SEL _cmd, id request) {
    nSeen++;
    NSData *p = nil;
    if ([request respondsToSelector:@selector(payload)])
        p = ((NSData *(*)(id, SEL))objc_msgSend)(request, @selector(payload));
    if (p.length >= 4) {
        uint32_t c = 0;
        [p getBytes:&c length:4];
        // messages.readHistory, channels.readHistory
        if (on(kRead) && (c == 0x0e306d3a || c == 0xcc104937)) { nRead++; return; }
        // messages.setTyping
        if (on(kTyping) && c == 0x58943ee2) { nTyping++; return; }
        // account.updateStatus: ép offline = boolTrue
        if (on(kOnline) && c == 0x6628562c && p.length == 8) {
            uint32_t yes = 0x997275b5;
            NSMutableData *m = [p mutableCopy];
            [m replaceBytesInRange:NSMakeRange(4, 4) withBytes:&yes];
            [request setValue:m forKey:@"payload"];
            nOnline++;
        }
    }
    orig_add(self, _cmd, request);
}

@interface JBTSMenu : NSObject
@end
@implementation JBTSMenu
+ (void)show:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIViewController *vc = ((UIWindow *)g.view).rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"JBTSGhost"
        message:[NSString stringWithFormat:@"Hook: %@\nYêu cầu: %lu\nChặn đã xem: %lu | đang nhập: %lu | trực tuyến: %lu",
            orig_add ? @"OK" : @"LỖI", (unsigned long)nSeen, (unsigned long)nRead, (unsigned long)nTyping, (unsigned long)nOnline] preferredStyle:UIAlertControllerStyleAlert];
    NSArray *items = @[@[kRead, @"Ẩn đã xem"], @[kOnline, @"Ẩn trực tuyến"], @[kTyping, @"Ẩn đang nhập"]];
    for (NSArray *i in items) {
        NSString *t = [NSString stringWithFormat:@"%@: %@", i[1], on(i[0]) ? @"BẬT" : @"TẮT"];
        [a addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [NSUserDefaults.standardUserDefaults setBool:!on(i[0]) forKey:i[0]];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}
+ (void)attach:(NSNotification *)n {
    UIWindow *w = n.object;
    static char key;
    if (objc_getAssociatedObject(w, &key)) return;
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(show:)];
    g.numberOfTouchesRequired = 3;
    g.cancelsTouchesInView = NO;
    [w addGestureRecognizer:g];
    objc_setAssociatedObject(w, &key, g, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@end

static void install(void) {
    if (orig_add) return;
    Method m = class_getInstanceMethod(objc_getClass("MTRequestMessageService"), NSSelectorFromString(@"addRequest:"));
    if (!m) { NSLog(@"[JBTSGhost] không thấy MTRequestMessageService"); return; }
    orig_add = (void *)method_getImplementation(m);
    method_setImplementation(m, (IMP)hook_add);
}

__attribute__((constructor)) static void boot(void) {
    install();
    [NSNotificationCenter.defaultCenter addObserver:JBTSMenu.class selector:@selector(attach:)
        name:UIWindowDidBecomeKeyNotification object:nil];
    dispatch_async(dispatch_get_main_queue(), ^{ install(); });
}

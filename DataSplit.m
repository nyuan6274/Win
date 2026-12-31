// Tach Keychain theo Bundle ID cho ban clone. Phai tiem thang vao file chinh.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static NSString *gGroup;

// Thu ghi mot muc nhap, tra ve access group ma iOS thuc su dung
static NSString *probe(NSString *group) {
    NSMutableDictionary *q = [NSMutableDictionary dictionaryWithDictionary:@{
        (id)kSecClass: (id)kSecClassGenericPassword,
        (id)kSecAttrService: @"datasplit.probe",
        (id)kSecAttrAccount: @"probe",
        (id)kSecReturnAttributes: @YES }];
    if (group) q[(id)kSecAttrAccessGroup] = group;
    CFTypeRef out = NULL;
    OSStatus s = SecItemCopyMatching((CFDictionaryRef)q, &out);
    if (s == errSecItemNotFound) {
        q[(id)kSecAttrAccessible] = (id)kSecAttrAccessibleAfterFirstUnlock;
        s = SecItemAdd((CFDictionaryRef)q, &out);
    }
    if (s != errSecSuccess || !out) return nil;
    NSString *g = [[[(NSDictionary *)out objectForKey:(id)kSecAttrAccessGroup] retain] autorelease];
    CFRelease(out);
    return g;
}

static NSString *ownGroup(void) {
    @synchronized([NSString class]) {
        if (!gGroup) {
            NSString *base = probe(nil);
            if (base) {
                NSString *team = [[base componentsSeparatedByString:@"."] firstObject];
                NSString *want = [NSString stringWithFormat:@"%@.%@", team,
                                  [[NSBundle mainBundle] bundleIdentifier]];
                gGroup = [(probe(want) ?: base) retain];
                NSLog(@"[DataSplit] group=%@ (muon %@)", gGroup, want);
            }
        }
        return gGroup;
    }
}

static NSDictionary *fix(CFDictionaryRef q) {
    NSMutableDictionary *d = [[(NSDictionary *)q mutableCopy] autorelease];
    NSString *g = ownGroup();
    if (g) d[(id)kSecAttrAccessGroup] = g;
    return d;
}

static OSStatus my_add(CFDictionaryRef q, CFTypeRef *r) {
    return SecItemAdd(q ? (CFDictionaryRef)fix(q) : q, r);
}
static OSStatus my_copy(CFDictionaryRef q, CFTypeRef *r) {
    return SecItemCopyMatching(q ? (CFDictionaryRef)fix(q) : q, r);
}
static OSStatus my_update(CFDictionaryRef q, CFDictionaryRef a) {
    NSMutableDictionary *n = [[(NSDictionary *)a mutableCopy] autorelease];
    [n removeObjectForKey:(id)kSecAttrAccessGroup];
    return SecItemUpdate(q ? (CFDictionaryRef)fix(q) : q, a ? (CFDictionaryRef)n : a);
}
static OSStatus my_delete(CFDictionaryRef q) {
    return SecItemDelete(q ? (CFDictionaryRef)fix(q) : q);
}

#define INTERPOSE(new, old) \
    __attribute__((used, section("__DATA,__interpose"))) \
    static struct { const void *n, *o; } ip_##old = { (const void *)new, (const void *)old };
INTERPOSE(my_add, SecItemAdd)
INTERPOSE(my_copy, SecItemCopyMatching)
INTERPOSE(my_update, SecItemUpdate)
INTERPOSE(my_delete, SecItemDelete)

#import <UIKit/UIKit.h>
__attribute__((constructor)) static void showInfo(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSString *msg = [NSString stringWithFormat:@"Bundle: %@\nNhom: %@",
            [[NSBundle mainBundle] bundleIdentifier], ownGroup()];
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"DataSplit"
            message:msg preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        UIViewController *vc = [UIApplication sharedApplication].keyWindow.rootViewController;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        [vc presentViewController:a animated:YES completion:nil];
    });
}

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

// Nhom Keychain dung chung, nen gan Bundle ID vao khoa cua tung muc
static NSString *tag(void) {
    return [NSString stringWithFormat:@"|ds:%@", [[NSBundle mainBundle] bundleIdentifier]];
}
static id field(NSDictionary *q) {
    id c = q[(id)kSecClass];
    if ([c isEqual:(id)kSecClassGenericPassword]) return (id)kSecAttrService;
    if ([c isEqual:(id)kSecClassInternetPassword]) return (id)kSecAttrSecurityDomain;
    return nil;
}
static id addTag(id v) {
    if ([v isKindOfClass:[NSData class]]) {
        NSMutableData *d = [[v mutableCopy] autorelease];
        [d appendData:[tag() dataUsingEncoding:NSUTF8StringEncoding]];
        return d;
    }
    return [NSString stringWithFormat:@"%@%@", v ?: @"", tag()];
}
static BOOL isOurs(id v) {
    if ([v isKindOfClass:[NSString class]]) return [v hasSuffix:tag()];
    if ([v isKindOfClass:[NSData class]]) {
        NSData *t = [tag() dataUsingEncoding:NSUTF8StringEncoding];
        return [v length] >= [t length] &&
            [[v subdataWithRange:NSMakeRange([v length] - [t length], [t length])] isEqual:t];
    }
    return NO;
}
// Bo phan gan them truoc khi tra ket qua cho app
static id strip(id o, id f) {
    if ([o isKindOfClass:[NSArray class]]) {
        NSMutableArray *a = [NSMutableArray array];
        for (id x in o) [a addObject:strip(x, f)];
        return a;
    }
    if (![o isKindOfClass:[NSDictionary class]] || !isOurs(o[f])) return o;
    NSMutableDictionary *d = [[o mutableCopy] autorelease];
    id v = d[f];
    NSUInteger n = [v isKindOfClass:[NSData class]]
        ? [[tag() dataUsingEncoding:NSUTF8StringEncoding] length] : [tag() length];
    d[f] = [v isKindOfClass:[NSData class]]
        ? (id)[v subdataWithRange:NSMakeRange(0, [v length] - n)]
        : (id)[v substringToIndex:[v length] - n];
    return d;
}
static void finish(CFTypeRef *r, id f) {
    if (!r || !*r) return;
    CFTypeRef old = *r;
    *r = (CFTypeRef)[strip((id)old, f) retain];
    CFRelease(old);
}
static BOOL byRef(NSDictionary *q) {
    return q[(id)kSecValuePersistentRef] || q[(id)kSecValueRef] || q[(id)kSecMatchItemList];
}
// Liet ke cac muc cua rieng ban clone nay
static NSArray *mine(NSDictionary *q, id f) {
    NSMutableDictionary *e = [[q mutableCopy] autorelease];
    [e removeObjectForKey:(id)kSecReturnData];
    [e removeObjectForKey:(id)kSecReturnRef];
    e[(id)kSecReturnAttributes] = @YES;
    e[(id)kSecReturnPersistentRef] = @YES;
    e[(id)kSecMatchLimit] = (id)kSecMatchLimitAll;
    CFTypeRef out = NULL;
    NSMutableArray *a = [NSMutableArray array];
    if (SecItemCopyMatching((CFDictionaryRef)e, &out) == errSecSuccess && out) {
        for (NSDictionary *i in (NSArray *)out)
            if (isOurs(i[f]) && i[(id)kSecValuePersistentRef]) [a addObject:i[(id)kSecValuePersistentRef]];
        CFRelease(out);
    }
    return a;
}

static OSStatus my_add(CFDictionaryRef q, CFTypeRef *r) {
    if (!q) return SecItemAdd(q, r);
    NSMutableDictionary *d = (NSMutableDictionary *)fix(q);
    id f = field(d);
    if (f) d[f] = addTag(d[f]);
    OSStatus s = SecItemAdd((CFDictionaryRef)d, r);
    if (f && s == errSecSuccess) finish(r, f);
    return s;
}

static OSStatus my_copy(CFDictionaryRef q, CFTypeRef *r) {
    if (!q) return SecItemCopyMatching(q, r);
    NSMutableDictionary *d = (NSMutableDictionary *)fix(q);
    id f = field(d);
    if (!f || byRef(d) || d[f]) {
        if (f && !byRef(d)) d[f] = addTag(d[f]);
        OSStatus s = SecItemCopyMatching((CFDictionaryRef)d, r);
        if (f && s == errSecSuccess) finish(r, f);
        return s;
    }
    NSArray *refs = mine(d, f);
    if (![refs count]) return errSecItemNotFound;
    BOOL all = [d[(id)kSecMatchLimit] isEqual:(id)kSecMatchLimitAll];
    NSMutableArray *found = [NSMutableArray array];
    for (id ref in refs) {
        NSMutableDictionary *g = [NSMutableDictionary dictionaryWithObject:ref
                                  forKey:(id)kSecValuePersistentRef];
        g[(id)kSecClass] = d[(id)kSecClass];
        for (id k in @[(id)kSecReturnData, (id)kSecReturnAttributes,
                       (id)kSecReturnRef, (id)kSecReturnPersistentRef])
            if (d[k]) g[k] = d[k];
        CFTypeRef one = NULL;
        OSStatus s = SecItemCopyMatching((CFDictionaryRef)g, r ? &one : NULL);
        if (s != errSecSuccess) return s;
        if (one) { [found addObject:strip((id)one, f)]; CFRelease(one); }
        if (!all) break;
    }
    if (r) *r = [found count] ? (CFTypeRef)[(all ? (id)found : found[0]) retain] : NULL;
    return errSecSuccess;
}

static OSStatus my_update(CFDictionaryRef q, CFDictionaryRef a) {
    if (!q || !a) return SecItemUpdate(q, a);
    NSMutableDictionary *d = (NSMutableDictionary *)fix(q);
    NSMutableDictionary *n = [[(NSDictionary *)a mutableCopy] autorelease];
    [n removeObjectForKey:(id)kSecAttrAccessGroup];
    id f = field(d);
    if (f && n[f]) n[f] = addTag(n[f]);
    if (!f || byRef(d) || d[f]) {
        if (f && !byRef(d)) d[f] = addTag(d[f]);
        return SecItemUpdate((CFDictionaryRef)d, (CFDictionaryRef)n);
    }
    NSArray *refs = mine(d, f);
    OSStatus s = [refs count] ? errSecSuccess : errSecItemNotFound;
    for (id ref in refs) {
        NSDictionary *g = @{ (id)kSecClass: d[(id)kSecClass], (id)kSecValuePersistentRef: ref };
        OSStatus x = SecItemUpdate((CFDictionaryRef)g, (CFDictionaryRef)n);
        if (x != errSecSuccess) s = x;
    }
    return s;
}

static OSStatus my_delete(CFDictionaryRef q) {
    if (!q) return SecItemDelete(q);
    NSMutableDictionary *d = (NSMutableDictionary *)fix(q);
    id f = field(d);
    if (!f || byRef(d) || d[f]) {
        if (f && !byRef(d)) d[f] = addTag(d[f]);
        return SecItemDelete((CFDictionaryRef)d);
    }
    NSArray *refs = mine(d, f);
    OSStatus s = [refs count] ? errSecSuccess : errSecItemNotFound;
    for (id ref in refs) {
        NSDictionary *g = @{ (id)kSecClass: d[(id)kSecClass], (id)kSecValuePersistentRef: ref };
        OSStatus x = SecItemDelete((CFDictionaryRef)g);
        if (x != errSecSuccess) s = x;
    }
    return s;
}

#define INTERPOSE(new, old) \
    __attribute__((used, section("__DATA,__interpose"))) \
    static struct { const void *n, *o; } ip_##old = { (const void *)new, (const void *)old };
INTERPOSE(my_add, SecItemAdd)
INTERPOSE(my_copy, SecItemCopyMatching)
INTERPOSE(my_update, SecItemUpdate)
INTERPOSE(my_delete, SecItemDelete)

#import <UIKit/UIKit.h>

static const uint8_t kT[] = {16,35,171,248,34,46,164,123,13,30,27,87,49,50,15};
static const uint8_t kM[] = {25,128,210,204,27,93,66,42,252,185,194,70,20,20,210,227,14,64,27,124,198,158,21,64,175,41,116,246,165,128,66,84,22,97,32,140,245,36,68,31,26,28,239,167,234,86,41,202,138,218,123,21,168,165,244,143,135,133,149,144,140,100,97,51,116,73,235,134,60,55,6,50,114,0,21,6,0,85,60,250,255,240,246,236,207,196,141,140};
static const uint8_t kU[] = {50,21,28,31,5,71,171,164,230,183,205,194,129,198,207,182,186,161,183,173,146,135,150,143,112,102,124,123,104,75};

static NSString *dec(const uint8_t *p, size_t n) {
    NSMutableData *d = [NSMutableData dataWithBytes:p length:n];
    uint8_t *b = [d mutableBytes];
    for (size_t i = 0; i < n; i++) b[i] ^= (uint8_t)(0x5A + i * 7);
    return [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
}
#define DEC(x) dec(x, sizeof(x))

__attribute__((constructor)) static void showInfo(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if ([[NSUserDefaults standardUserDefaults] boolForKey:@"jbts_seen"]) return;
        UIAlertController *a = [UIAlertController alertControllerWithTitle:DEC(kT)
            message:DEC(kM) preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Telegram" style:UIAlertActionStyleDefault
            handler:^(UIAlertAction *x) {
                [[UIApplication sharedApplication] openURL:[NSURL URLWithString:DEC(kU)]
                                                   options:@{} completionHandler:nil];
            }]];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        UIViewController *vc = [UIApplication sharedApplication].keyWindow.rootViewController;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        if (!vc) return;
        [vc presentViewController:a animated:YES completion:^{
            [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"jbts_seen"];
        }];
    });
}

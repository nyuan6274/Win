// Trỏ App Group về đúng nhóm có trong chứng chỉ, dùng chung cho app và extension thông báo
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static NSString *gGroup;
static NSURL *(*orig)(id, SEL, NSString *);
static NSURL *hook(id self, SEL _cmd, NSString *g) { return orig(self, _cmd, gGroup); }

__attribute__((constructor)) static void init(void) {
    NSString *path = [NSBundle.mainBundle pathForResource:@"embedded" ofType:@"mobileprovision"];
    NSData *d = path ? [NSData dataWithContentsOfFile:path] : nil;
    if (!d) return;
    NSString *s = [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
    NSRange a = [s rangeOfString:@"<?xml"], b = [s rangeOfString:@"</plist>"];
    if (a.location == NSNotFound || b.location == NSNotFound) return;
    NSString *x = [s substringWithRange:NSMakeRange(a.location, NSMaxRange(b) - a.location)];
    NSDictionary *p = [NSPropertyListSerialization propertyListWithData:[x dataUsingEncoding:NSISOLatin1StringEncoding]
                                                                options:0 format:NULL error:NULL];
    NSArray *groups = p[@"Entitlements"][@"com.apple.security.application-groups"];
    gGroup = [[groups sortedArrayUsingSelector:@selector(compare:)] firstObject];
    if (!gGroup) return;
    Method m = class_getInstanceMethod(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:));
    orig = (void *)method_setImplementation(m, (IMP)hook);
}

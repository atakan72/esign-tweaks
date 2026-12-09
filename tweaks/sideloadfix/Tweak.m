// Sideload-Fix: re-signed apps lose their keychain access groups and App Groups (the wildcard profile has none).
// Keychain: strip kSecAttrAccessGroup so items land in the app's own group. App Groups: fall back to a folder
// inside the app's container instead of returning nil (which crashes many apps).
#import "../es.h"
#import <Security/Security.h>
#import "fishhook.h"

static OSStatus (*o_add)(CFDictionaryRef, CFTypeRef *);
static OSStatus (*o_copy)(CFDictionaryRef, CFTypeRef *);
static OSStatus (*o_update)(CFDictionaryRef, CFDictionaryRef);
static OSStatus (*o_delete)(CFDictionaryRef);

static CFDictionaryRef strip(CFDictionaryRef q) {
    NSMutableDictionary *m = [(__bridge NSDictionary *)q mutableCopy];
    [m removeObjectForKey:(__bridge id)kSecAttrAccessGroup];
    return (__bridge_retained CFDictionaryRef)m;
}
#define WITH(q, call) ({ CFDictionaryRef s = strip(q); OSStatus r = call; CFRelease(s); r; })
static OSStatus h_add(CFDictionaryRef q, CFTypeRef *res) { return WITH(q, o_add(s, res)); }
static OSStatus h_copy(CFDictionaryRef q, CFTypeRef *res) { return WITH(q, o_copy(s, res)); }
static OSStatus h_update(CFDictionaryRef q, CFDictionaryRef a) { return WITH(q, o_update(s, a)); }
static OSStatus h_delete(CFDictionaryRef q) { return WITH(q, o_delete(s)); }

static IMP o_group;
static NSURL *h_group(id self, SEL _cmd, NSString *gid) {
    NSURL *u = ((NSURL *(*)(id, SEL, NSString *))o_group)(self, _cmd, gid);
    if (u || !gid) return u;
    NSURL *lib = [NSFileManager.defaultManager URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
    u = [[lib URLByAppendingPathComponent:@"AppGroups" isDirectory:YES] URLByAppendingPathComponent:gid isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:u withIntermediateDirectories:YES attributes:nil error:nil];
    return u;
}

__attribute__((constructor)) static void init(void) {
    rebind_symbols((struct rebinding[4]){
        {"SecItemAdd", (void *)h_add, (void **)&o_add},
        {"SecItemCopyMatching", (void *)h_copy, (void **)&o_copy},
        {"SecItemUpdate", (void *)h_update, (void **)&o_update},
        {"SecItemDelete", (void *)h_delete, (void **)&o_delete},
    }, 4);
    o_group = es_hook(NSFileManager.class, @selector(containerURLForSecurityApplicationGroupIdentifier:), (IMP)h_group, NO);
}

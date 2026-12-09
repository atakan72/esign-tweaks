// Schlüsselbund-Fix: re-signed apps still ask for the keychain group of the original team ID, which no longer exists.
// We read the app's real default group once (add a dummy item, read its group) and rewrite kSecAttrAccessGroup to it.
// Unlike sideloadfix (which strips the key) the group stays explicit; if the probe fails we strip like sideloadfix.
#import "../es.h"
#import <Security/Security.h>
#import "fishhook.h"

static OSStatus (*o_add)(CFDictionaryRef, CFTypeRef *);
static OSStatus (*o_copy)(CFDictionaryRef, CFTypeRef *);
static OSStatus (*o_update)(CFDictionaryRef, CFDictionaryRef);
static OSStatus (*o_delete)(CFDictionaryRef);
static NSString *realGroup;  // nil = probe failed -> strip

// Returns a retained copy with the access group fixed (caller releases).
static CFDictionaryRef fix(CFDictionaryRef q) {
    NSMutableDictionary *m = [(__bridge NSDictionary *)q mutableCopy];
    if (m[(__bridge id)kSecAttrAccessGroup]) {
        if (realGroup) m[(__bridge id)kSecAttrAccessGroup] = realGroup;
        else [m removeObjectForKey:(__bridge id)kSecAttrAccessGroup];
    }
    return (__bridge_retained CFDictionaryRef)m;
}
#define WITH(q, call) ({ CFDictionaryRef s = fix(q); OSStatus r = call; CFRelease(s); r; })
static OSStatus h_add(CFDictionaryRef q, CFTypeRef *res) { return WITH(q, o_add(s, res)); }
static OSStatus h_copy(CFDictionaryRef q, CFTypeRef *res) { return WITH(q, o_copy(s, res)); }
static OSStatus h_delete(CFDictionaryRef q) { return WITH(q, o_delete(s)); }
static OSStatus h_update(CFDictionaryRef q, CFDictionaryRef a) {
    CFDictionaryRef s = fix(q), t = fix(a);
    OSStatus r = o_update(s, t);
    CFRelease(s); CFRelease(t);
    return r;
}

static NSString *probeGroup(void) {
    NSDictionary *base = @{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
                           (__bridge id)kSecAttrService: @"de.esign.keychainfix.probe",
                           (__bridge id)kSecAttrAccount: @"probe"};
    SecItemDelete((__bridge CFDictionaryRef)base);
    NSMutableDictionary *add = [base mutableCopy];
    add[(__bridge id)kSecReturnAttributes] = @YES;
    CFTypeRef res = NULL;
    OSStatus st = SecItemAdd((__bridge CFDictionaryRef)add, &res);
    NSString *g = nil;
    if (st == errSecSuccess && res) g = ((__bridge NSDictionary *)res)[(__bridge id)kSecAttrAccessGroup];
    if (res) CFRelease(res);
    SecItemDelete((__bridge CFDictionaryRef)base);
    return g;
}

__attribute__((constructor)) static void init(void) {
    realGroup = probeGroup();  // before rebinding: calls the real functions
    rebind_symbols((struct rebinding[4]){
        {"SecItemAdd", (void *)h_add, (void **)&o_add},
        {"SecItemCopyMatching", (void *)h_copy, (void **)&o_copy},
        {"SecItemUpdate", (void *)h_update, (void **)&o_update},
        {"SecItemDelete", (void *)h_delete, (void **)&o_delete},
    }, 4);
}

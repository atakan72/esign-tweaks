// Dateiauswahl-Fix: picked files are copied into the app's tmp folder (security-scoped) and the app gets the copies.
#import "../es.h"

static NSMutableDictionary<NSString *, NSValue *> *orig;  // class name -> original IMP

static NSURL *localCopy(NSURL *u) {
    BOOL scoped = [u startAccessingSecurityScopedResource];
    NSURL *dir = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[@"ES-Picked-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSURL *dst = [dir URLByAppendingPathComponent:u.lastPathComponent];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *e = nil;
    NSURL *res = u;  // fall back to the original if copying fails
    if ([fm createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil] && [fm copyItemAtURL:u toURL:dst error:&e]) res = dst;
    if (scoped) [u stopAccessingSecurityScopedResource];
    return res;
}

static void h_pick(id self, SEL _cmd, UIDocumentPickerViewController *p, NSArray<NSURL *> *urls) {
    IMP o = NULL;
    for (Class c = [self class]; c && !o; c = class_getSuperclass(c)) o = [orig[NSStringFromClass(c)] pointerValue];
    NSMutableArray *copies = [NSMutableArray new];
    for (NSURL *u in urls) [copies addObject:localCopy(u)];
    if (o) ((void (*)(id, SEL, id, id))o)(self, _cmd, p, copies);
}

static IMP o_setDelegate;
static void h_setDelegate(UIDocumentPickerViewController *self, SEL _cmd, id d) {
    SEL s = @selector(documentPicker:didPickDocumentsAtURLs:);
    for (Class k = d ? [d class] : nil; k; k = class_getSuperclass(k)) {  // hook the class that implements it, once
        unsigned n = 0; Method *ms = class_copyMethodList(k, &n); BOOL own = NO;
        for (unsigned i = 0; i < n; i++) if (method_getName(ms[i]) == s) own = YES;
        free(ms);
        if (!own) continue;
        if (!orig[NSStringFromClass(k)]) {
            IMP i = es_hook(k, s, (IMP)h_pick, NO);
            if (i) orig[NSStringFromClass(k)] = [NSValue valueWithPointer:i];
        }
        break;
    }
    ((void (*)(id, SEL, id))o_setDelegate)(self, _cmd, d);
}

__attribute__((constructor)) static void init(void) {
    orig = [NSMutableDictionary new];
    o_setDelegate = es_hook(UIDocumentPickerViewController.class, @selector(setDelegate:), (IMP)h_setDelegate, NO);
}

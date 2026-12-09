// cleancache: shake the iPhone to empty the app's caches (Caches folder, tmp, URL cache). Logins and data stay.
#import "../es.h"

static void clean(UIWindow *w) {
    NSFileManager *fm = NSFileManager.defaultManager;
    unsigned long long bytes = 0;
    for (NSString *dir in @[NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject, NSTemporaryDirectory()]) {
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            NSString *p = [dir stringByAppendingPathComponent:f];
            NSDirectoryEnumerator *e = [fm enumeratorAtPath:p];
            bytes += [[fm attributesOfItemAtPath:p error:nil] fileSize];
            for (NSString *sub in e) bytes += [[e fileAttributes] fileSize];
            [fm removeItemAtPath:p error:nil];
        }
    }
    [NSURLCache.sharedURLCache removeAllCachedResponses];
    es_toast(w, [NSString stringWithFormat:@"Cache geleert: %.1f MB", bytes / 1048576.0]);
}

static IMP orig;
static void motion(UIWindow *self, SEL _cmd, UIEventSubtype type, UIEvent *event) {
    if (type == UIEventSubtypeMotionShake) clean(self);
    if (orig) ((void (*)(id, SEL, UIEventSubtype, UIEvent *))orig)(self, _cmd, type, event);
}

__attribute__((constructor)) static void init(void) {
    Method m = class_getInstanceMethod(UIWindow.class, @selector(motionEnded:withEvent:));
    // UIWindow inherits it from UIResponder: add our own on UIWindow so other responders stay untouched
    orig = method_getImplementation(m);
    if (!class_addMethod(UIWindow.class, @selector(motionEnded:withEvent:), (IMP)motion, method_getTypeEncoding(m)))
        orig = es_hook(UIWindow.class, @selector(motionEnded:withEvent:), (IMP)motion, NO);
}

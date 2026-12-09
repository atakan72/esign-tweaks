// rotate: every screen may turn to portrait and landscape, also in apps that lock the orientation.
#import "../es.h"

static UIInterfaceOrientationMask all(id self, SEL _cmd) { return UIInterfaceOrientationMaskAll; }
static UIInterfaceOrientationMask allForWindow(id self, SEL _cmd, UIWindow *w) { return UIInterfaceOrientationMaskAll; }
static BOOL yes(id self, SEL _cmd) { return YES; }

__attribute__((constructor)) static void init(void) {
    es_hook(UIViewController.class, @selector(supportedInterfaceOrientations), (IMP)all, NO);
    es_hook(UIViewController.class, @selector(shouldAutorotate), (IMP)yes, NO);
    es_hook(UIApplication.class, @selector(supportedInterfaceOrientationsForWindow:), (IMP)allForWindow, NO);
    // view controllers that override the getter in their own class
    unsigned n = 0;
    Class *classes = objc_copyClassList(&n);
    for (unsigned i = 0; i < n; i++) {
        Class c = classes[i], s = class_getSuperclass(c);  // superclass walk only: never messages a class (+initialize)
        while (s && s != UIViewController.class) s = class_getSuperclass(s);
        if (!s) continue;
        Method m = NULL;
        unsigned mc = 0;
        Method *ms = class_copyMethodList(c, &mc);  // only methods defined in this very class
        for (unsigned j = 0; j < mc; j++)
            if (method_getName(ms[j]) == @selector(supportedInterfaceOrientations)) m = ms[j];
        free(ms);
        if (m && strcmp(method_getTypeEncoding(m), method_getTypeEncoding(class_getInstanceMethod(UIViewController.class, @selector(supportedInterfaceOrientations)))) == 0)
            method_setImplementation(m, (IMP)all);
    }
    free(classes);
}

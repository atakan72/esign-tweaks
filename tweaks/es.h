// Shared helpers for all tweaks. Pure Objective-C runtime, no Substrate: works in any re-signed app.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// Replace an instance (or, with meta=YES, class) method and return the original IMP (NULL if missing).
static inline IMP es_hook(Class c, SEL s, IMP repl, BOOL meta) {
    if (meta) c = object_getClass(c);
    Method m = class_getInstanceMethod(c, s);
    return m ? method_setImplementation(m, repl) : NULL;
}

// Run a block on every window that becomes visible (covers scene-based and classic apps).
static inline void es_each_window(void (^fn)(UIWindow *w)) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (NSNotificationName n in @[UIWindowDidBecomeVisibleNotification, UIWindowDidBecomeKeyNotification])
        [nc addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:UIWindow.class]) fn(note.object);
        }];
}

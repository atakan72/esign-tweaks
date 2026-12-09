// Shared helpers for all tweaks. Pure Objective-C runtime, no Substrate: works in any re-signed app.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// Replace an instance (or, with meta=YES, class) method and return the original IMP (NULL if missing).
static inline IMP es_hook(Class c, SEL s, IMP repl, BOOL meta) {
    if (meta) c = object_getClass(c);
    Method m = class_getInstanceMethod(c, s);
    return m ? method_setImplementation(m, repl) : NULL;
}

// Short message at the bottom of a window that fades out by itself.
static inline void es_toast(UIWindow *w, NSString *text) {
    UILabel *l = [UILabel new];
    l.text = [NSString stringWithFormat:@"  %@  ", text];
    l.textColor = UIColor.whiteColor;
    l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    l.font = [UIFont boldSystemFontOfSize:15];
    l.layer.cornerRadius = 14;
    l.clipsToBounds = YES;
    [l sizeToFit];
    l.frame = CGRectMake((w.bounds.size.width - l.frame.size.width) / 2, w.bounds.size.height - 120, l.frame.size.width, 32);
    l.userInteractionEnabled = NO;
    [w addSubview:l];
    [UIView animateWithDuration:0.4 delay:1.4 options:0 animations:^{ l.alpha = 0; } completion:^(BOOL d) { [l removeFromSuperview]; }];
}

// Run a block on every window that becomes visible (covers scene-based and classic apps).
static inline void es_each_window(void (^fn)(UIWindow *w)) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    for (NSNotificationName n in @[UIWindowDidBecomeVisibleNotification, UIWindowDidBecomeKeyNotification])
        [nc addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            if ([note.object isKindOfClass:UIWindow.class]) fn(note.object);
        }];
}

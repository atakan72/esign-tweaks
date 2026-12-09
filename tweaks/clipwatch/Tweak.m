// clipwatch: a short notice whenever the app reads the clipboard (also the silent reads iOS doesn't announce).
#import "../es.h"

static CFAbsoluteTime last;

static void notice(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (now - last < 3) return;  // one notice per burst of reads
        last = now;
        UIWindow *w = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class])
                for (UIWindow *x in ((UIWindowScene *)s).windows) if (x.isKeyWindow) w = x;
        if (w) es_toast(w, @"App liest die Zwischenablage");
        NSLog(@"[clipwatch] clipboard read");
    });
}

#define WATCH(sel) { SEL s = @selector(sel); static IMP orig; \
    orig = es_hook(pb, s, imp_implementationWithBlock(^id(id self) { notice(); return ((id (*)(id, SEL))orig)(self, s); }), NO); }
#define WATCH1(sel) { SEL s = @selector(sel); static IMP orig; \
    orig = es_hook(pb, s, imp_implementationWithBlock(^id(id self, id a) { notice(); return ((id (*)(id, SEL, id))orig)(self, s, a); }), NO); }

static Class pb;

__attribute__((constructor)) static void init(void) {
    // hook the concrete class of the general pasteboard (may be a private subclass); after launch, UIKit is up then
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        if (pb) return;
        pb = object_getClass(UIPasteboard.generalPasteboard);
        WATCH(string) WATCH(strings) WATCH(URL) WATCH(URLs) WATCH(image) WATCH(images) WATCH(color) WATCH(colors) WATCH(items)
        WATCH1(dataForPasteboardType:) WATCH1(valueForPasteboardType:)
    }];
}

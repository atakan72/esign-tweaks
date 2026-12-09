// FLEX-Inspektor: long-press with three fingers anywhere opens FLEX (network, files, views, defaults).
#import "../es.h"
#import "FLEXManager.h"

@interface ESFlexTrigger : NSObject
@end
@implementation ESFlexTrigger
- (void)fire:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) [FLEXManager.sharedManager showExplorer];
}
@end

__attribute__((constructor)) static void init(void) {
    static ESFlexTrigger *trigger;
    trigger = [ESFlexTrigger new];
    es_each_window(^(UIWindow *w) {
        if ([w isKindOfClass:NSClassFromString(@"FLEXWindow")] || objc_getAssociatedObject(w, (__bridge void *)trigger)) return;
        UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:trigger action:@selector(fire:)];
        g.numberOfTouchesRequired = 3;
        g.cancelsTouchesInView = NO;
        [w addGestureRecognizer:g];
        objc_setAssociatedObject(w, (__bridge void *)trigger, g, OBJC_ASSOCIATION_RETAIN);
    });
}

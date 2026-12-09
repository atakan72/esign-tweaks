// copyall: long-press (1 s) on any text copies it, even where the app does not allow selecting.
#import "../es.h"

static UIView *es_text_at(UIView *v, CGPoint p) {  // deepest visible label / text view under the window point p
    if (v.hidden || v.alpha < 0.01 || ![v pointInside:[v convertPoint:p fromView:nil] withEvent:nil]) return nil;
    for (UIView *s in v.subviews.reverseObjectEnumerator) {
        UIView *hit = es_text_at(s, p);
        if (hit) return hit;
    }
    return [v isKindOfClass:UILabel.class] || [v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class] ? v : nil;
}

@interface ESCopy : NSObject <UIGestureRecognizerDelegate>
@end

@implementation ESCopy
- (void)press:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIWindow *w = (UIWindow *)g.view;
    UIView *v = es_text_at(w, [g locationInView:w]);
    NSString *t = [v respondsToSelector:@selector(text)] ? [(id)v text] : nil;
    if (!t.length) return;
    UIPasteboard.generalPasteboard.string = t;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    es_toast(w, @"Text kopiert");
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)b { return YES; }
@end

__attribute__((constructor)) static void init(void) {
    static ESCopy *target;
    target = [ESCopy new];
    es_each_window(^(UIWindow *w) {
        for (UIGestureRecognizer *g in w.gestureRecognizers) if (g.delegate == target) return;
        UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(press:)];
        g.minimumPressDuration = 1.0;
        g.cancelsTouchesInView = NO;
        g.delaysTouchesBegan = NO;
        g.delegate = target;
        [w addGestureRecognizer:g];
    });
}

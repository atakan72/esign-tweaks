// touches: shows a circle under every finger, handy for screen recordings.
#import "../es.h"

static void (*orig_send)(UIWindow *, SEL, UIEvent *);
static NSMapTable<UITouch *, UIView *> *dots;

static void send(UIWindow *self, SEL _cmd, UIEvent *e) {
    orig_send(self, _cmd, e);
    if (e.type != UIEventTypeTouches) return;
    for (UITouch *t in e.allTouches) {
        if (t.window != self) continue;
        UIView *d = [dots objectForKey:t];
        if (t.phase == UITouchPhaseBegan && !d) {
            d = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
            d.backgroundColor = [UIColor colorWithWhite:1 alpha:0.35];
            d.layer.cornerRadius = 22;
            d.layer.borderWidth = 2;
            d.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.8].CGColor;
            d.userInteractionEnabled = NO;
            [self addSubview:d];
            [dots setObject:d forKey:t];
        }
        d.center = [t locationInView:self];
        [self bringSubviewToFront:d];
        if (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled) {
            [dots removeObjectForKey:t];
            [UIView animateWithDuration:0.25 animations:^{ d.alpha = 0; } completion:^(BOOL f) { [d removeFromSuperview]; }];
        }
    }
}

__attribute__((constructor)) static void init(void) {
    dots = [NSMapTable weakToStrongObjectsMapTable];
    orig_send = (void *)es_hook(UIWindow.class, @selector(sendEvent:), (IMP)send, NO);
}

// videospeed: double tap with three fingers cycles video speed 1x -> 1.25x -> 1.5x -> 2x -> 0.75x (AVPlayer).
#import <AVFoundation/AVFoundation.h>
#import "../es.h"

static void (*orig_rate)(AVPlayer *, SEL, float);
static NSHashTable<AVPlayer *> *players;
static float speed = 1;

static void set_rate(AVPlayer *self, SEL _cmd, float r) {
    [players addObject:self];
    orig_rate(self, _cmd, r > 0 ? speed : r);  // playing = our speed, pause stays pause
}

@interface ESSpeed : NSObject
@end

@implementation ESSpeed
- (void)tap:(UITapGestureRecognizer *)g {
    float steps[] = {1, 1.25, 1.5, 2, 0.75};
    int i = 0;
    while (i < 5 && steps[i] != speed) i++;
    speed = steps[(i + 1) % 5];
    [NSUserDefaults.standardUserDefaults setFloat:speed forKey:@"es.videospeed"];
    for (AVPlayer *p in players) if (p.rate > 0) orig_rate(p, @selector(setRate:), speed);
    es_toast((UIWindow *)g.view, [NSString stringWithFormat:@"Video %gx", speed]);
}
@end

__attribute__((constructor)) static void init(void) {
    static ESSpeed *target;
    target = [ESSpeed new];
    players = [NSHashTable weakObjectsHashTable];
    float saved = [NSUserDefaults.standardUserDefaults floatForKey:@"es.videospeed"];
    if (saved > 0) speed = saved;
    orig_rate = (void *)es_hook(AVPlayer.class, @selector(setRate:), (IMP)set_rate, NO);
    static NSHashTable *done;
    done = [NSHashTable weakObjectsHashTable];
    es_each_window(^(UIWindow *w) {
        if ([done containsObject:w]) return;
        [done addObject:w];
        UITapGestureRecognizer *g = [[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(tap:)];
        g.numberOfTouchesRequired = 3;
        g.numberOfTapsRequired = 2;
        g.cancelsTouchesInView = NO;
        [w addGestureRecognizer:g];
    });
}

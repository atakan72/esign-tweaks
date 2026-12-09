// Schnellere Animationen: Core Animation in every window runs at double speed.
#import "../es.h"

__attribute__((constructor)) static void init(void) {
    es_each_window(^(UIWindow *w) { w.layer.speed = 2.0; });
}

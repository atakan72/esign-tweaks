// Dunkelmodus erzwingen: every window uses the dark interface style.
#import "../es.h"

__attribute__((constructor)) static void init(void) {
    es_each_window(^(UIWindow *w) { w.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; });
}

// Bewerte-uns-Popup weg: SKStoreReviewController requests do nothing.
#import "../es.h"

static void noop0(id self, SEL _cmd) {}
static void noop1(id self, SEL _cmd, id arg) {}

__attribute__((constructor)) static void init(void) {
    Class c = objc_getClass("SKStoreReviewController");  // StoreKit may load late; lookup by name avoids linking it
    if (!c) return;
    es_hook(c, sel_registerName("requestReview"), (IMP)noop0, YES);
    es_hook(c, sel_registerName("requestReviewInScene:"), (IMP)noop1, YES);
}

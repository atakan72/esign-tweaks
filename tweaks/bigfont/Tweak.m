// Größere Schrift: system fonts 15 % larger, also in apps without Dynamic Type.
#import "../es.h"

static const CGFloat SCALE = 1.15;
static IMP o_size, o_weight, o_bold, o_style;

static UIFont *h_size(id self, SEL _cmd, CGFloat s) { return ((UIFont *(*)(id, SEL, CGFloat))o_size)(self, _cmd, s * SCALE); }
static UIFont *h_weight(id self, SEL _cmd, CGFloat s, UIFontWeight w) { return ((UIFont *(*)(id, SEL, CGFloat, UIFontWeight))o_weight)(self, _cmd, s * SCALE, w); }
static UIFont *h_bold(id self, SEL _cmd, CGFloat s) { return ((UIFont *(*)(id, SEL, CGFloat))o_bold)(self, _cmd, s * SCALE); }
static UIFont *h_style(id self, SEL _cmd, UIFontTextStyle t) {
    UIFont *f = ((UIFont *(*)(id, SEL, UIFontTextStyle))o_style)(self, _cmd, t);
    return [f fontWithSize:f.pointSize * SCALE];
}

__attribute__((constructor)) static void init(void) {
    o_size = es_hook(UIFont.class, @selector(systemFontOfSize:), (IMP)h_size, YES);
    o_weight = es_hook(UIFont.class, @selector(systemFontOfSize:weight:), (IMP)h_weight, YES);
    o_bold = es_hook(UIFont.class, @selector(boldSystemFontOfSize:), (IMP)h_bold, YES);
    o_style = es_hook(UIFont.class, @selector(preferredFontForTextStyle:), (IMP)h_style, YES);
}

// OLED-Tastatur: text fields and text views ask for the dark keyboard. Only the system appearance, no private hooks.
#import "../es.h"

static UIKeyboardAppearance dark(id self, SEL _cmd) { return UIKeyboardAppearanceDark; }
static void force(Class c) {
    if (!c) return;
    // replace works whether the class implements it itself or inherits it
    class_replaceMethod(c, @selector(keyboardAppearance), (IMP)dark, "q16@0:8");
}

__attribute__((constructor)) static void init(void) {
    force(UITextField.class);
    force(UITextView.class);
    force(UISearchBar.class);
}

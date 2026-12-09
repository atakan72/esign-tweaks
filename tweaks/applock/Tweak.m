// applock: the app opens only after Face ID / Touch ID (or the device passcode); its content is hidden in the app switcher.
// The esign-server adds NSFaceIDUsageDescription to the app's Info.plist when this tweak is injected.
#import <LocalAuthentication/LocalAuthentication.h>
#import "../es.h"

static UIWindow *cover;
static BOOL unlocked, asking;

static void show_cover(void) {
    if (cover) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)s; break; }
    cover = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    cover.windowLevel = UIWindowLevelAlert + 100;
    UIViewController *vc = [UIViewController new];
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    blur.frame = cover.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    vc.view = blur;
    UIImageView *lock = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill"]];
    lock.tintColor = UIColor.whiteColor;
    lock.frame = CGRectMake(0, 0, 60, 60);
    lock.contentMode = UIViewContentModeScaleAspectFit;
    lock.center = CGPointMake(cover.bounds.size.width / 2, cover.bounds.size.height / 2);
    lock.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [blur.contentView addSubview:lock];
    cover.rootViewController = vc;
    cover.hidden = NO;
}

static void ask(void) {
    if (unlocked || asking) return;
    show_cover();
    asking = YES;
    [[LAContext new] evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:@"App entsperren"
                              reply:^(BOOL ok, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            asking = NO;
            if (!ok) return;  // stays covered; the next activation asks again
            unlocked = YES;
            cover.hidden = YES;
            cover = nil;
        });
    }];
}

__attribute__((constructor)) static void init(void) {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    NSOperationQueue *q = NSOperationQueue.mainQueue;
    [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:q usingBlock:^(NSNotification *n) { if (!asking) show_cover(); }];
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:q usingBlock:^(NSNotification *n) { unlocked = NO; show_cover(); }];
    [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:q usingBlock:^(NSNotification *n) {
        if (unlocked) { cover.hidden = YES; cover = nil; } else ask();
    }];
}

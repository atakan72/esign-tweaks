// timelimit: daily time limit for this app (minutes from the server). After that a screen blocks it until midnight;
// "Noch 5 Minuten" gives a little extra.
#import "../es.h"

static char PARAM[64] = "ESIGN_PARAM_PLACEHOLDER";
static double limit;  // seconds
static UIWindow *cover;

static NSString *key(NSString *k) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd";
    return [NSString stringWithFormat:@"es_tl_%@_%@", k, [f stringFromDate:NSDate.date]];
}
static double used(void) { return [NSUserDefaults.standardUserDefaults doubleForKey:key(@"used")]; }
static double extra(void) { return [NSUserDefaults.standardUserDefaults doubleForKey:key(@"extra")]; }

@interface ESLimit : NSObject
@end
@implementation ESLimit
+ (void)more {
    [NSUserDefaults.standardUserDefaults setDouble:extra() + 300 forKey:key(@"extra")];
    cover.hidden = YES;
    cover = nil;
}
@end

static void block(void) {
    if (cover) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)s; break; }
    if (!scene) return;
    cover = [[UIWindow alloc] initWithWindowScene:scene];
    cover.windowLevel = UIWindowLevelAlert + 90;
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1];
    UILabel *l = [UILabel new];
    l.numberOfLines = 0;
    l.textAlignment = NSTextAlignmentCenter;
    l.textColor = UIColor.whiteColor;
    l.font = [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
    l.text = [NSString stringWithFormat:@"Zeitlimit erreicht\n%.0f Minuten heute", used() / 60];
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:@"Noch 5 Minuten" forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:17];
    [b addTarget:ESLimit.class action:@selector(more) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[l, b]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 24;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:st];
    [NSLayoutConstraint activateConstraints:@[[st.centerXAnchor constraintEqualToAnchor:vc.view.centerXAnchor],
                                              [st.centerYAnchor constraintEqualToAnchor:vc.view.centerYAnchor]]];
    cover.rootViewController = vc;
    cover.hidden = NO;
}

__attribute__((constructor)) static void init(void) {
    limit = atof(PARAM) * 60;
    if (limit <= 0) return;  // not set
    __block CFAbsoluteTime last = 0;
    [NSTimer scheduledTimerWithTimeInterval:15 repeats:YES block:^(NSTimer *t) {
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        UIApplication *app = UIApplication.sharedApplication;  // nil before launch (state would read as active)
        BOOL active = app && app.applicationState == UIApplicationStateActive;
        if (active && last && !cover) [NSUserDefaults.standardUserDefaults setDouble:used() + MIN(now - last, 15) forKey:key(@"used")];
        last = active ? now : 0;
        if (active && used() >= limit + extra()) block();
    }];
}

// keepawake: the screen never dims or locks while the app is open.
#import "../es.h"

__attribute__((constructor)) static void init(void) {
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
        queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { UIApplication.sharedApplication.idleTimerDisabled = YES; }];
}

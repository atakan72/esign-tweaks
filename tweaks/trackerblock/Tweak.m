// Tracker-Blocker: requests to known ad/tracking hosts fail instantly.
#import "../es.h"

static NSArray<NSString *> *BLOCK;

static BOOL blocked(NSString *host) {
    host = host.lowercaseString;
    for (NSString *d in BLOCK)
        if ([host isEqualToString:d] || [host hasSuffix:[@"." stringByAppendingString:d]]) return YES;
    return NO;
}

@interface ESBlock : NSURLProtocol
@end
@implementation ESBlock
+ (BOOL)canInitWithRequest:(NSURLRequest *)r { return r.URL.host && blocked(r.URL.host); }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }
- (void)startLoading {
    [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotConnectToHost userInfo:nil]];
}
- (void)stopLoading {}
@end

static IMP o_default, o_ephemeral;

static NSURLSessionConfiguration *with_block(NSURLSessionConfiguration *c) {
    c.protocolClasses = [@[ESBlock.class] arrayByAddingObjectsFromArray:c.protocolClasses ?: @[]];
    return c;
}
static id h_default(id self, SEL _cmd) { return with_block(((id (*)(id, SEL))o_default)(self, _cmd)); }
static id h_ephemeral(id self, SEL _cmd) { return with_block(((id (*)(id, SEL))o_ephemeral)(self, _cmd)); }

__attribute__((constructor)) static void init(void) {
    BLOCK = @[@"doubleclick.net", @"googlesyndication.com", @"googleadservices.com", @"google-analytics.com",
              @"app-measurement.com", @"adservice.google.com", @"an.facebook.com", @"appsflyer.com", @"adjust.com",
              @"applovin.com", @"applvn.com", @"unityads.unity3d.com", @"inmobi.com", @"vungle.com", @"chartboost.com",
              @"segment.io", @"mixpanel.com", @"amplitude.com", @"flurry.com", @"adcolony.com", @"ironsrc.com",
              @"ironsrc.mobi", @"supersonicads.com", @"startappservice.com", @"tapjoy.com", @"criteo.com",
              @"taboola.com", @"outbrain.com", @"moatads.com", @"scorecardresearch.com", @"mopub.com",
              @"pangle.io", @"bytedance-ads.com", @"smaato.net", @"fyber.com", @"liftoff.io"];
    [NSURLProtocol registerClass:ESBlock.class];  // NSURLSession.sharedSession + legacy NSURLConnection
    o_default = es_hook(NSURLSessionConfiguration.class, @selector(defaultSessionConfiguration), (IMP)h_default, YES);
    o_ephemeral = es_hook(NSURLSessionConfiguration.class, @selector(ephemeralSessionConfiguration), (IMP)h_ephemeral, YES);
}

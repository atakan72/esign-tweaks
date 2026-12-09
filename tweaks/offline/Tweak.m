// offline: the app gets no internet at all (every http/https request fails as "offline"). Web views are not covered.
#import "../es.h"

@interface ESOffline : NSURLProtocol
@end
@implementation ESOffline
+ (BOOL)canInitWithRequest:(NSURLRequest *)r {
    NSString *s = r.URL.scheme.lowercaseString;
    return [s isEqualToString:@"http"] || [s isEqualToString:@"https"] || [s isEqualToString:@"ws"] || [s isEqualToString:@"wss"];
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)r { return r; }
- (void)startLoading {
    [self.client URLProtocol:self didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil]];
}
- (void)stopLoading {}
@end

static IMP o_default, o_ephemeral;

static NSURLSessionConfiguration *offline(NSURLSessionConfiguration *c) {
    c.protocolClasses = [@[ESOffline.class] arrayByAddingObjectsFromArray:c.protocolClasses ?: @[]];
    return c;
}
static id h_default(id self, SEL _cmd) { return offline(((id (*)(id, SEL))o_default)(self, _cmd)); }
static id h_ephemeral(id self, SEL _cmd) { return offline(((id (*)(id, SEL))o_ephemeral)(self, _cmd)); }

__attribute__((constructor)) static void init(void) {
    [NSURLProtocol registerClass:ESOffline.class];
    o_default = es_hook(NSURLSessionConfiguration.class, @selector(defaultSessionConfiguration), (IMP)h_default, YES);
    o_ephemeral = es_hook(NSURLSessionConfiguration.class, @selector(ephemeralSessionConfiguration), (IMP)h_ephemeral, YES);
}

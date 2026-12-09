// Netzwerk-Log: every request's method + host + path goes to the signing server (batched every 5 s).
// The server URL is patched into SERVER by the signing server before injection (same-length byte patch).
#import "../es.h"

__attribute__((used)) static char SERVER[160] = "ESIGN_SERVER_URL_PLACEHOLDER";

static NSMutableArray *queue;
static NSURLSession *session;  // own session, never logged (no ESLog in it)

@interface ESLog : NSURLProtocol
@end
@implementation ESLog
+ (BOOL)canInitWithRequest:(NSURLRequest *)r {
    NSURL *u = r.URL;
    if (u.host && ![u.absoluteString hasPrefix:@(SERVER)])
        @synchronized(queue) {
            if (queue.count < 500)
                [queue addObject:@{@"t": @((long)NSDate.date.timeIntervalSince1970), @"m": r.HTTPMethod ?: @"GET",
                                   @"h": u.host, @"p": u.path ?: @""}];
        }
    return NO;  // observe only, never handle
}
@end

static IMP o_default, o_ephemeral;
static NSURLSessionConfiguration *with_log(NSURLSessionConfiguration *c) {
    c.protocolClasses = [@[ESLog.class] arrayByAddingObjectsFromArray:c.protocolClasses ?: @[]];
    return c;
}
static id h_default(id self, SEL _cmd) { return with_log(((id (*)(id, SEL))o_default)(self, _cmd)); }
static id h_ephemeral(id self, SEL _cmd) { return with_log(((id (*)(id, SEL))o_ephemeral)(self, _cmd)); }

static void flush(void) {
    NSArray *batch;
    @synchronized(queue) { batch = [queue copy]; [queue removeAllObjects]; }
    if (!batch.count) return;
    NSString *url = [NSString stringWithFormat:@"%s/api/netlog/%@", SERVER, NSBundle.mainBundle.bundleIdentifier];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
    req.HTTPMethod = @"POST";
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:batch options:0 error:nil];
    [[session dataTaskWithRequest:req] resume];
}

__attribute__((constructor)) static void init(void) {
    if (!strncmp(SERVER, "ESIGN_SERVER", 12)) return;  // not patched: do nothing
    queue = [NSMutableArray new];
    session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    [NSURLProtocol registerClass:ESLog.class];
    o_default = es_hook(NSURLSessionConfiguration.class, @selector(defaultSessionConfiguration), (IMP)h_default, YES);
    o_ephemeral = es_hook(NSURLSessionConfiguration.class, @selector(ephemeralSessionConfiguration), (IMP)h_ephemeral, YES);
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(0, 0));
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 5 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(t, ^{ flush(); });
    dispatch_resume(t);
    static dispatch_source_t keep;
    keep = t;
}

// lang: the app runs in the language (and region) the server wrote in, e.g. "en", "en_US", "tr_TR"; the iPhone keeps its own.
#import "../es.h"

static char PARAM[64] = "ESIGN_PARAM_PLACEHOLDER";

__attribute__((constructor)) static void init(void) {
    NSString *p = [NSString stringWithUTF8String:PARAM];
    if (p.length < 2 || [p hasPrefix:@"ESIGN"]) return;  // not set
    NSMutableDictionary *d = [NSMutableDictionary dictionaryWithObject:@[[p stringByReplacingOccurrencesOfString:@"_" withString:@"-"]] forKey:@"AppleLanguages"];
    if ([p containsString:@"_"]) d[@"AppleLocale"] = p;
    // argument domain = highest priority and never written to disk; runs before main, so bundles localize with it
    NSMutableDictionary *arg = [[NSUserDefaults.standardUserDefaults volatileDomainForName:NSArgumentDomain] mutableCopy];
    [arg addEntriesFromDictionary:d];
    [NSUserDefaults.standardUserDefaults setVolatileDomain:arg forName:NSArgumentDomain];
}

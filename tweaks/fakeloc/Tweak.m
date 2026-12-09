// fakeloc: the app always sees the location the server wrote in (latitude,longitude), e.g. "48.137,11.575".
#import <CoreLocation/CoreLocation.h>
#import "../es.h"

// the esign-server overwrites these bytes with the coordinates chosen when the tweak was added
static char PARAM[64] = "ESIGN_PARAM_PLACEHOLDER";
static CLLocationCoordinate2D spot;

static CLLocationCoordinate2D coordinate(id self, SEL _cmd) { return spot; }

__attribute__((constructor)) static void init(void) {
    double lat, lon;
    if (sscanf(PARAM, "%lf,%lf", &lat, &lon) != 2 || fabs(lat) > 90 || fabs(lon) > 180) return;  // not set: do nothing
    spot = CLLocationCoordinate2DMake(lat, lon);
    es_hook(CLLocation.class, @selector(coordinate), (IMP)coordinate, NO);
}

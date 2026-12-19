#import "KamoRequestLoggerMiddleware.h"
#import "KamoLogger.h"

#include <time.h>

static double KamoMonotonicMilliseconds(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

@implementation KamoRequestLoggerMiddleware

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    double start = KamoMonotonicMilliseconds();
    next();
    double elapsed = KamoMonotonicMilliseconds() - start;

    KamoResponse *response = ctx.response;
    NSInteger status = response.statusCode;
    // An empty 200 becomes 204 when the application finalizes the response.
    if (!response.hasContent && status == 200) status = 204;
    KamoLogInfo(@"%@ %@ %ld %.1fms", KamoLogEscape(ctx.request.method),
                KamoLogEscape(ctx.request.rawPath), (long)status, elapsed);
}

@end

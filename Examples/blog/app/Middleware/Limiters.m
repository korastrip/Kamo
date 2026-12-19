#import "Limiters.h"

KamoLimiter *LoginLimiter(void) {
    static KamoLimiter *limiter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        limiter = [[[[KamoLimiter allowRequests:5] every:60] blockFor:20 * 60] named:@"login"];
    });
    return limiter;
}

NSString *LoginLimiterKey(KamoContext *ctx, NSString *email) {
    return [NSString stringWithFormat:@"%@_%@", ctx.request.ip ?: @"unknown", email.lowercaseString];
}

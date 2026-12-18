#import "KamoShieldMiddleware.h"

@implementation KamoShieldMiddleware

+ (instancetype)middleware {
    return [self new];
}

- (instancetype)init {
    if ((self = [super init])) {
        _frameOptions = @"SAMEORIGIN";
        _noSniff = YES;
        _referrerPolicy = @"strict-origin-when-cross-origin";
        _crossOriginOpenerPolicy = @"same-origin";
    }
    return self;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoResponse *res = ctx.response;
    if (_frameOptions.length) [res header:@"X-Frame-Options" value:_frameOptions];
    if (_noSniff) [res header:@"X-Content-Type-Options" value:@"nosniff"];
    if (_referrerPolicy.length) [res header:@"Referrer-Policy" value:_referrerPolicy];
    if (_crossOriginOpenerPolicy.length) [res header:@"Cross-Origin-Opener-Policy" value:_crossOriginOpenerPolicy];
    if (_hstsMaxAge > 0) {
        NSMutableString *hsts = [NSMutableString stringWithFormat:@"max-age=%lld", (long long)_hstsMaxAge];
        if (_hstsIncludeSubDomains) [hsts appendString:@"; includeSubDomains"];
        if (_hstsPreload) [hsts appendString:@"; preload"];
        [res header:@"Strict-Transport-Security" value:hsts];
    }
    if (_contentSecurityPolicy.length) {
        NSString *name = _contentSecurityPolicyReportOnly ? @"Content-Security-Policy-Report-Only"
                                                          : @"Content-Security-Policy";
        [res header:name value:_contentSecurityPolicy];
    }
    next();
}

@end

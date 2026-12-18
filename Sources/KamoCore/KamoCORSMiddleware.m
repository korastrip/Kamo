#import "KamoCORSMiddleware.h"

@implementation KamoCORSMiddleware

- (instancetype)init {
    return [self initWithAllowedOrigins:@[ @"*" ]];
}

- (instancetype)initWithAllowedOrigins:(NSArray<NSString *> *)origins {
    if ((self = [super init])) {
        _allowedOrigins = [origins copy] ?: @[];
        _allowedMethods = @[ @"GET", @"HEAD", @"POST", @"PUT", @"PATCH", @"DELETE" ];
        _maxAge = 86400;
    }
    return self;
}

- (BOOL)isOriginAllowed:(NSString *)origin {
    if (origin.length == 0) return NO;
    for (NSString *allowed in _allowedOrigins) {
        if ([allowed isEqualToString:@"*"]) return YES;
        if ([allowed caseInsensitiveCompare:origin] == NSOrderedSame) return YES;
    }
    return NO;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoRequest *request = ctx.request;
    KamoResponse *response = ctx.response;
    NSString *origin = [request header:@"origin"];
    if (origin.length == 0 || ![self isOriginAllowed:origin]) {
        next();
        return;
    }

    BOOL wildcard = [_allowedOrigins containsObject:@"*"] && !_allowCredentials;
    [response header:@"Access-Control-Allow-Origin" value:wildcard ? @"*" : origin];
    if (!wildcard) [response header:@"Vary" value:@"Origin"];
    if (_allowCredentials) [response header:@"Access-Control-Allow-Credentials" value:@"true"];

    NSString *requestedMethod = [request header:@"access-control-request-method"];
    if ([request.method isEqualToString:@"OPTIONS"] && requestedMethod.length) {
        [response header:@"Access-Control-Allow-Methods" value:[_allowedMethods componentsJoinedByString:@", "]];
        NSString *headers = _allowedHeaders ? [_allowedHeaders componentsJoinedByString:@", "]
                                            : [request header:@"access-control-request-headers"];
        if (headers.length) [response header:@"Access-Control-Allow-Headers" value:headers];
        if (_maxAge > 0) {
            [response header:@"Access-Control-Max-Age" value:[NSString stringWithFormat:@"%ld", (long)_maxAge]];
        }
        [response noContent];
        return;
    }

    if (_exposedHeaders.count) {
        [response header:@"Access-Control-Expose-Headers" value:[_exposedHeaders componentsJoinedByString:@", "]];
    }
    next();
}

@end

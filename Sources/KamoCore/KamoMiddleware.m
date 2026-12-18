#import "KamoMiddleware.h"

@implementation KamoBlockMiddleware {
    KamoMiddlewareBlock _block;
}

+ (instancetype)middlewareWithBlock:(KamoMiddlewareBlock)block {
    KamoBlockMiddleware *middleware = [self new];
    middleware->_block = [block copy];
    return middleware;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    if (_block) {
        _block(ctx, next);
    } else {
        next();
    }
}

@end

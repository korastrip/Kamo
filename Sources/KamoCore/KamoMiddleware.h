#import <Foundation/Foundation.h>
#import <KamoCore/KamoContext.h>

NS_ASSUME_NONNULL_BEGIN

/// Calls the next middleware (or the route handler at the end of the chain).
/// Not calling it short-circuits the request: the response is sent as is.
typedef void (^KamoNext)(void);

typedef void (^KamoMiddlewareBlock)(KamoContext *ctx, KamoNext next);

/// Class-based middleware. Instances are shared across requests and threads:
/// keep per-request state in the context, not in ivars.
@protocol KamoMiddleware <NSObject>
- (void)handle:(KamoContext *)ctx next:(KamoNext)next;
@end

/// Wraps a block as a middleware object.
@interface KamoBlockMiddleware : NSObject <KamoMiddleware>
+ (instancetype)middlewareWithBlock:(KamoMiddlewareBlock)block;
@end

NS_ASSUME_NONNULL_END

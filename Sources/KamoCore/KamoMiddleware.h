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
@optional
/// Called by -[KamoApplication listenOnHost:port:error:] before the server
/// starts, for every middleware the application knows (global, named and
/// route middleware). Return NO and fill `error` when the middleware cannot
/// work (missing configuration...): the server then refuses to start instead
/// of failing every request.
- (BOOL)prepareToServe:(KamoApplication *)application error:(NSError **)error;
@end

/// Wraps a block as a middleware object.
@interface KamoBlockMiddleware : NSObject <KamoMiddleware>
+ (instancetype)middlewareWithBlock:(KamoMiddlewareBlock)block;
@end

NS_ASSUME_NONNULL_END

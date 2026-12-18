#import <Foundation/Foundation.h>
#import <KamoCore/KamoContext.h>

NS_ASSUME_NONNULL_BEGIN

/// Base class for controllers. A new instance is created for every request,
/// so ivars are safe for per-request state. Actions look like:
///
///     - (id)show:(KamoContext *)ctx {
///         Post *post = [Post findOrFail:[ctx param:@"id"]];
///         return [ctx view:@"posts/show" with:@{@"post": post}];
///     }
@interface KamoController : NSObject

/// The current request's context (also passed to every action).
@property (nonatomic, strong, nullable) KamoContext *ctx;

/// Called before the action. Return NO to stop (the response is sent as is).
- (BOOL)beforeAction:(NSString *)action context:(KamoContext *)ctx;

@end

NS_ASSUME_NONNULL_END

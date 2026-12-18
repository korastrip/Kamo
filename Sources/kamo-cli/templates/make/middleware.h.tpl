#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

/// One instance is shared by every request and thread: keep per-request state
/// in ctx.locals, not in ivars.
@interface %{className} : NSObject <KamoMiddleware>
@end

NS_ASSUME_NONNULL_END

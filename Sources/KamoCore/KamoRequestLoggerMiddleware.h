#import <Foundation/Foundation.h>
#import <KamoCore/KamoMiddleware.h>

NS_ASSUME_NONNULL_BEGIN

/// Logs one line per request at info level once it has been handled:
///   2026-12-18T20:30:00Z INFO  GET /posts 200 1.2ms
/// Register it first so the duration covers the whole pipeline:
///     [app use:[KamoRequestLoggerMiddleware new]];
@interface KamoRequestLoggerMiddleware : NSObject <KamoMiddleware>
@end

NS_ASSUME_NONNULL_END

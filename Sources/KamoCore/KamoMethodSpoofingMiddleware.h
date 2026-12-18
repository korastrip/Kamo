#import <Foundation/Foundation.h>
#import <KamoCore/KamoMiddleware.h>

NS_ASSUME_NONNULL_BEGIN

/// HTML forms can only send GET and POST. For a POST request whose body (or
/// query string) has a `_method` field of PUT, PATCH or DELETE, this rewrites
/// request.method so the router sees the intended verb:
///     <form method="POST" action="/posts/1">
///       <input type="hidden" name="_method" value="DELETE">
/// Must run before routing, i.e. as global middleware:
///     [app use:[KamoMethodSpoofingMiddleware new]];
@interface KamoMethodSpoofingMiddleware : NSObject <KamoMiddleware>
@end

NS_ASSUME_NONNULL_END

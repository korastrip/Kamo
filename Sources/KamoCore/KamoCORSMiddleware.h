#import <Foundation/Foundation.h>
#import <KamoCore/KamoMiddleware.h>

NS_ASSUME_NONNULL_BEGIN

/// Cross-Origin Resource Sharing. Answers preflight (OPTIONS) requests itself
/// with 204 and adds Access-Control-* headers to actual requests from allowed
/// origins. Requests from other origins pass through without CORS headers.
///
///     KamoCORSMiddleware *cors = [[KamoCORSMiddleware alloc]
///         initWithAllowedOrigins:@[@"https://app.example.com"]];
///     cors.allowCredentials = YES;
///     [app use:cors];
///
/// Configure it at boot; it is read concurrently afterwards.
@interface KamoCORSMiddleware : NSObject <KamoMiddleware>

/// Exact origins ("https://example.com"), or @"*" for any origin.
- (instancetype)initWithAllowedOrigins:(NSArray<NSString *> *)origins NS_DESIGNATED_INITIALIZER;
/// Allows any origin.
- (instancetype)init;

@property (nonatomic, copy) NSArray<NSString *> *allowedOrigins;
/// Default: GET, HEAD, POST, PUT, PATCH, DELETE.
@property (nonatomic, copy) NSArray<NSString *> *allowedMethods;
/// nil (default) echoes the preflight's Access-Control-Request-Headers.
@property (nonatomic, copy, nullable) NSArray<NSString *> *allowedHeaders;
/// Response headers readable by the browser (Access-Control-Expose-Headers).
@property (nonatomic, copy, nullable) NSArray<NSString *> *exposedHeaders;
/// Sends Access-Control-Allow-Credentials: true. The origin is then echoed
/// instead of "*", as browsers require. Default NO.
@property (nonatomic) BOOL allowCredentials;
/// Preflight cache duration in seconds (Access-Control-Max-Age). 0 omits it. Default 86400.
@property (nonatomic) NSInteger maxAge;

- (BOOL)isOriginAllowed:(NSString *)origin;

@end

NS_ASSUME_NONNULL_END

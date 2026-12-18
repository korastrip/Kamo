#import <Foundation/Foundation.h>
#import <KamoCore/KamoCore.h>
#import <KamoSecurity/KamoAuth.h>

NS_ASSUME_NONNULL_BEGIN

/// Sets ctx.auth and silently authenticates the request (never rejects).
/// Puts ctx.locals[@"auth"] (KamoAuth) and, when logged in,
/// ctx.locals[@"user"] for views. Register globally, after the session
/// middleware:
///     [app use:[KamoAuthMiddleware middlewareWithProvider:users]];
@interface KamoAuthMiddleware : NSObject <KamoMiddleware>
+ (instancetype)middlewareWithProvider:(id<KamoUserProvider>)provider;
- (instancetype)initWithProvider:(id<KamoUserProvider>)provider NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, strong, readonly) id<KamoUserProvider> provider;
/// Default [KamoHash sharedHasher].
@property (nonatomic, strong) KamoHash *hasher;
/// Default "auth_user_id".
@property (nonatomic, copy) NSString *sessionKey;
/// Default @[KamoAuthGuardSession, KamoAuthGuardToken].
@property (nonatomic, copy) NSArray<NSString *> *guards;
@end

/// Rejects anonymous requests: 401 JSON {"error": "Unauthenticated"} for API
/// requests (wantsJSON, or an Authorization header), otherwise a redirect to
/// `loginPath` (the requested URL is remembered for GET requests, see
/// -[KamoAuth pullIntendedURL:]). Register as named middleware:
///     [app registerMiddleware:[KamoRequireAuthMiddleware middleware] named:@"auth"];
@interface KamoRequireAuthMiddleware : NSObject <KamoMiddleware>
/// loginPath "/login".
+ (instancetype)middleware;
+ (instancetype)middlewareWithLoginPath:(NSString *)loginPath;
@property (nonatomic, copy) NSString *loginPath;
/// Accepted guards (nil = any).
@property (nonatomic, copy, nullable) NSArray<NSString *> *guards;
@end

/// Only lets anonymous users through (login and register pages): logged-in
/// users are redirected to `redirectPath`, or get 403 JSON for API requests.
///     [app registerMiddleware:[KamoGuestMiddleware middleware] named:@"guest"];
@interface KamoGuestMiddleware : NSObject <KamoMiddleware>
/// redirectPath "/".
+ (instancetype)middleware;
+ (instancetype)middlewareWithRedirectPath:(NSString *)redirectPath;
@property (nonatomic, copy) NSString *redirectPath;
@end

NS_ASSUME_NONNULL_END

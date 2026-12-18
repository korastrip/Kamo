#import "KamoAuthMiddleware.h"
#import "KamoSecurityPrivate.h"
#import "KamoSession.h"

static NSString *const KamoAuthIntendedURLKey = @"auth_intended_url";

static BOOL KamoIsAPIRequest(KamoRequest *request) {
    return [request wantsJSON] || [request header:@"Authorization"].length > 0;
}

static KamoAuth *KamoRequireAuthObject(KamoContext *ctx, NSString *middleware) {
    if (!ctx.auth) {
        [NSException raise:NSInternalInconsistencyException
                    format:@"%@ needs ctx.auth: register KamoAuthMiddleware globally (app use:) first", middleware];
    }
    return ctx.auth;
}

@implementation KamoAuthMiddleware

KAMO_UNAVAILABLE_INIT

+ (instancetype)middlewareWithProvider:(id<KamoUserProvider>)provider {
    return [[self alloc] initWithProvider:provider];
}

- (instancetype)initWithProvider:(id<KamoUserProvider>)provider {
    if ((self = [super init])) {
        _provider = provider;
        _hasher = [KamoHash sharedHasher];
        _sessionKey = @"auth_user_id";
        _guards = @[KamoAuthGuardSession, KamoAuthGuardToken];
    }
    return self;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoAuth *auth = [[KamoAuth alloc] initWithContext:ctx provider:_provider hasher:_hasher];
    auth.sessionKey = _sessionKey;
    auth.guards = _guards;
    ctx.auth = auth;
    ctx.locals[@"auth"] = auth;
    [auth check];
    next();
}

@end

@implementation KamoRequireAuthMiddleware

+ (instancetype)middleware {
    return [self middlewareWithLoginPath:@"/login"];
}

+ (instancetype)middlewareWithLoginPath:(NSString *)loginPath {
    KamoRequireAuthMiddleware *middleware = [self new];
    middleware.loginPath = loginPath;
    return middleware;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoAuth *auth = KamoRequireAuthObject(ctx, @"KamoRequireAuthMiddleware");
    BOOL ok = [auth check] != nil && (!_guards || [_guards containsObject:auth.guard]);
    if (ok) {
        next();
        return;
    }
    if (KamoIsAPIRequest(ctx.request)) {
        [ctx.response header:@"WWW-Authenticate" value:@"Bearer"];
        [ctx.response unauthorized:@{@"error": @"Unauthenticated"}];
        return;
    }
    NSString *method = ctx.request.method;
    if (ctx.session && ([method isEqualToString:@"GET"] || [method isEqualToString:@"HEAD"])) {
        [ctx.session set:KamoAuthIntendedURLKey value:ctx.request.target];
    }
    [ctx.response redirect:_loginPath ?: @"/login"];
}

@end

@implementation KamoGuestMiddleware

+ (instancetype)middleware {
    return [self middlewareWithRedirectPath:@"/"];
}

+ (instancetype)middlewareWithRedirectPath:(NSString *)redirectPath {
    KamoGuestMiddleware *middleware = [self new];
    middleware.redirectPath = redirectPath;
    return middleware;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoAuth *auth = KamoRequireAuthObject(ctx, @"KamoGuestMiddleware");
    if ([auth check] == nil) {
        next();
        return;
    }
    if (KamoIsAPIRequest(ctx.request)) {
        [ctx.response forbidden:@{@"error": @"Already authenticated"}];
        return;
    }
    [ctx.response redirect:_redirectPath ?: @"/"];
}

@end

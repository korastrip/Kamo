#import <Kamo/Kamo.h>
#import "app/Models/AccessToken.h"
#import "app/Models/User.h"

// Where KamoAuth finds users (session logins) and API tokens (bearer requests).
static KamoBlockUserProvider *UserProvider(void) {
    KamoBlockUserProvider *users = [KamoBlockUserProvider
        providerWithFindById:^id(id identifier) { return [User find:identifier]; }
                   findByUID:^id(NSString *email) { return [User findBy:@"email" value:email.lowercaseString]; }];
    users.findAccessToken = ^KamoAccessToken *(NSString *tokenHash) { return [AccessToken findByHash:tokenHash]; };
    users.saveAccessToken = ^BOOL(KamoAccessToken *token) { return [AccessToken saveToken:token]; };
    users.deleteAccessToken = ^(NSString *tokenHash) { [AccessToken deleteByHash:tokenHash]; };
    return users;
}

void KamoRegisterMiddleware(KamoApplication *app) {
    // Global middleware, run in this order for every request.
    [app use:[KamoRequestLoggerMiddleware new]];
    [app use:[KamoShieldMiddleware middleware]];                         // security headers, static files included
    [app use:[KamoStaticFilesMiddleware middlewareForApplication:app]];  // public/
    [app use:[KamoMethodSpoofingMiddleware new]];                        // _method=PUT/DELETE in forms
    [app use:[KamoSessionMiddleware middleware]];                        // ctx.session, flash messages

    // Forms must send {{ csrfField }}. The JSON API has no forms: it is
    // exempt (bearer requests always are). That is only safe because no /api
    // route trusts the session cookie: writes need a bearer token ("api.auth"
    // below), so a cross-site form cannot post with the visitor's cookie.
    KamoCSRFMiddleware *csrf = [KamoCSRFMiddleware middleware];
    csrf.exceptPaths = @[@"/api/*"];
    [app use:csrf];

    [app use:[KamoAuthMiddleware middlewareWithProvider:UserProvider()]];  // ctx.auth, `user` in views

    // Named middleware, for routes and groups.
    [app registerMiddleware:[KamoRequireAuthMiddleware middleware] named:@"auth"];
    KamoRequireAuthMiddleware *apiAuth = [KamoRequireAuthMiddleware middleware];
    apiAuth.guards = @[KamoAuthGuardToken];   // bearer token only, never the session cookie
    [app registerMiddleware:apiAuth named:@"api.auth"];
    [app registerMiddleware:[KamoGuestMiddleware middleware] named:@"guest"];

    // Rate limits (429 + Retry-After once exceeded). The API counts per
    // token owner when there is one, else per client IP (TRUSTED_PROXIES
    // decides whether X-Forwarded-For is believed).
    [app registerMiddleware:[KamoLimiter define:@"api" block:^KamoLimiter *(KamoContext *ctx) {
        KamoLimiter *limiter = [[KamoLimiter allowRequests:60] every:60];
        id<KamoAuthenticatable> user = ctx.auth.user;
        return user ? [limiter usingKey:[NSString stringWithFormat:@"user_%@", user.identifier]] : limiter;
    }] named:@"throttle"];
    // Forms that create sessions, accounts or tokens: 10 posts a minute per
    // IP, then 5 minutes off. Failed logins are also limited per email
    // (LoginLimiter, in the controllers).
    [app registerMiddleware:[KamoLimiter define:@"auth" block:^KamoLimiter *(KamoContext *ctx) {
        return [[[KamoLimiter allowRequests:10] every:60] blockFor:5 * 60];
    }] named:@"throttle.auth"];
}

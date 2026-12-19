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
    [app use:[KamoStaticFilesMiddleware middlewareForApplication:app]];  // public/
    [app use:[KamoMethodSpoofingMiddleware new]];                        // _method=PUT/DELETE in forms
    [app use:[KamoShieldMiddleware middleware]];                         // security headers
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
}

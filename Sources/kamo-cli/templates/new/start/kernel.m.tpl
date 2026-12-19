#import <Kamo/Kamo.h>
#import "app/Models/User.h"

void KamoRegisterMiddleware(KamoApplication *app) {
    // Global middleware, run in this order for every request.
    [app use:[KamoRequestLoggerMiddleware new]];
    [app use:[KamoShieldMiddleware middleware]];                         // security headers, static files included
    [app use:[KamoStaticFilesMiddleware middlewareForApplication:app]];  // public/
    [app use:[KamoMethodSpoofingMiddleware new]];                        // <input name="_method" value="DELETE">
    [app use:[KamoSessionMiddleware middleware]];                        // ctx.session (SESSION_DRIVER)
    [app use:[KamoCSRFMiddleware middleware]];                           // forms need {{ csrfField }}

    // ctx.auth: resolves the logged-in user from the session or a bearer token.
    KamoBlockUserProvider *users = [KamoBlockUserProvider
        providerWithFindById:^id(id identifier) { return [User find:identifier]; }
                   findByUID:^id(NSString *email) { return [User findBy:@"email" value:email]; }];
    [app use:[KamoAuthMiddleware middlewareWithProvider:users]];

    // Named middleware, for routes and groups: [route middleware:@[@"auth"]].
    [app registerMiddleware:[KamoRequireAuthMiddleware middleware] named:@"auth"];
    [app registerMiddleware:[KamoGuestMiddleware middleware] named:@"guest"];
}

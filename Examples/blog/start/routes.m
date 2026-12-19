#import <Kamo/Kamo.h>
#import "app/Models/Post.h"
#import "app/Models/User.h"
#import "app/Views/AboutPage.h"

void KamoRegisterRoutes(KamoRouter *router) {
    [[router get:@"/" action:@"PostsController#index"] as:@"home"];

    // A page written with KamoHTML, straight from a handler block.
    [[router get:@"/about" handler:^id(KamoContext *ctx) {
        NSArray *authors = [[[[User query] preload:@"posts"] orderBy:@"name"] all];
        return AboutPage(authors, [[Post query] count]);
    }] as:@"about"];

    // Accounts. "guest" sends logged-in users back to /.
    [[router group:^{
        [[router get:@"/register" action:@"AuthController#registerForm"] as:@"register"];
        [[[router post:@"/register" action:@"AuthController#createAccount"] as:@"register.store"]
            middleware:@[@"throttle.auth"]];
        [[router get:@"/login" action:@"AuthController#loginForm"] as:@"login"];
        [[[router post:@"/login" action:@"AuthController#login"] as:@"login.store"] middleware:@[@"throttle.auth"]];
    }] middleware:@[@"guest"]];
    [[[router post:@"/logout" action:@"AuthController#logout"] as:@"logout"] middleware:@[@"auth"]];

    // Posts: anyone can read, writing needs an account ("auth" redirects to /login).
    [[[router get:@"/posts/:id" action:@"PostsController#show"] as:@"posts.show"] where:@"id" matches:@"[0-9]+"];
    [[[router resource:@"posts" controller:@"PostsController"]
        only:@[@"create", @"store", @"edit", @"update", @"destroy"]]
        middleware:@[@"auth"]];

    // JSON / plist API. Routes are named api.posts.index...; all are rate limited.
    [[[[router group:^{
        [[router get:@"/posts" action:@"ApiPostsController#index"] as:@"posts.index"];
        [[[router get:@"/posts/:id" action:@"ApiPostsController#show"] as:@"posts.show"] where:@"id" matches:@"[0-9]+"];
        [[[router post:@"/posts" action:@"ApiPostsController#store"] as:@"posts.store"] middleware:@[@"api.auth"]];
        [[[router post:@"/tokens" action:@"ApiTokensController#store"] as:@"tokens.store"]
            middleware:@[@"throttle.auth"]];
    }] prefix:@"/api"] as:@"api"] middleware:@[@"throttle"]];
}

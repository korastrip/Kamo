#import <Kamo/Kamo.h>
#import "app/Views/WelcomePage.h"

void KamoRegisterRoutes(KamoRouter *router) {
    // A controller action rendering a template from resources/views.
    [[router get:@"/" action:@"HomeController#index"] as:@"home"];

    // A page written in Objective-C with KamoHTML (app/Views/WelcomePage.m).
    [[router get:@"/html" handler:^id(KamoContext *ctx) {
        return WelcomePage(@[@"Routing", @"Controllers", @"Edge-like views", @"KamoHTML + Tailwind", @"SQLite ORM"]);
    }] as:@"html"];

    // Dictionaries are sent as JSON (or a property list when Accept asks for one).
    [router get:@"/health" handler:^id(KamoContext *ctx) {
        return @{@"status": @"ok"};
    }];

    // Resourceful routes for a controller (kamo make:controller post --resource):
    //     [router resource:@"posts" controller:@"PostsController"];
    // Routes reserved to logged-in users:
    //     [[router group:^{
    //         [router get:@"/dashboard" action:@"DashboardController#index"];
    //     }] middleware:@[@"auth"]];
}

#import "WelcomePage.h"
#import "FeatureCard.h"

KamoNode *WelcomePage(NSArray<NSString *> *features) {
    return Document(@"%{title}", ^{
        // The CDN compiles classes in the browser: fine in development. For
        // production, build public/css/tailwind.css with the Tailwind CLI (README).
        if ([KamoEnv sharedEnv].isProduction) {
            Stylesheet(@"/css/tailwind.css");
        } else {
            TailwindCDN();
        }
    }, ^{
        AddClass(@"min-h-screen bg-gray-50 text-gray-900");
        Main(@"mx-auto max-w-2xl p-8", ^{
            H1(@"text-3xl font-bold tracking-tight", @"Hello from KamoHTML");
            P(@"mt-2 text-gray-600", @"This page is Objective-C: edit app/Views/WelcomePage.m.");
            Div(@"mt-6 grid gap-4 sm:grid-cols-2", ^{
                for (NSString *feature in features) {
                    FeatureCard(feature, nil, nil);
                }
            });
            A(@"mt-8 inline-block text-blue-600 underline", @{@"href": @"/"}, @"Back to the template page");
        });
    });
}

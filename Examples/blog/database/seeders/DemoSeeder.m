#import <Kamo/Kamo.h>
#import "app/Models/Post.h"
#import "app/Models/User.h"

@interface DemoSeeder : KamoSeeder
@end

// `kamo db:seed`: a demo account (demo@example.com / password123) with a few
// posts. Running it twice does nothing the second time.
@implementation DemoSeeder

- (void)run:(KamoDatabase *)db {
    if ([User findBy:@"email" value:@"demo@example.com"]) return;

    NSError *error = nil;
    User *demo = [User create:@{@"name": @"Demo", @"email": @"demo@example.com", @"password": @"password123"}
                        error:&error];
    if (!demo) [NSException raise:NSGenericException format:@"%@", error.localizedDescription];

    NSArray *posts = @[
        @[@"Hello, Kamo", @"This blog is a Kamo application: Objective-C on macOS and Linux.\nRoutes live in start/routes.m."],
        @[@"Edge-like templates", @"Pages are .kamo templates with layouts, partials and components.\nThey reload without a rebuild."],
        @[@"A JSON and plist API", @"GET /api/posts answers JSON, or a property list when the client asks for one."],
    ];
    for (NSArray *post in posts) {
        Post *row = [[Post alloc] initWithAttributes:@{@"title": post[0], @"body": post[1]}];
        row.userId = demo.id;
        if (![row save:&error]) [NSException raise:NSGenericException format:@"%@", error.localizedDescription];
    }
}

@end

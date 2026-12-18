#import "HomeController.h"

@implementation HomeController

- (id)index:(KamoContext *)ctx {
    return [ctx view:@"home" with:@{
        @"features": @[
            @{@"title": @"Routes", @"path": @"start/routes.m"},
            @{@"title": @"Middleware", @"path": @"start/kernel.m"},
            @{@"title": @"Controllers", @"path": @"app/Controllers"},
            @{@"title": @"Views", @"path": @"resources/views"},
            @{@"title": @"Migrations", @"path": @"database/migrations"},
        ],
    }];
}

@end

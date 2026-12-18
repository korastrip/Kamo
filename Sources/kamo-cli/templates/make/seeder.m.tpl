#import <Kamo/Kamo.h>

@interface %{className} : KamoSeeder
@end

// `kamo db:seed` runs every seeder; `kamo db:seed %{className}` only this one.
@implementation %{className}

- (void)run:(KamoDatabase *)db {
    // [Post create:@{@"title": @"Hello"} error:NULL];
}

@end

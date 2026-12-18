#import "%{className}.h"

// Route it in start/routes.m:
//     [router get:@"/%{resourcePath}" action:@"%{className}#index"];
@implementation %{className}

- (id)index:(KamoContext *)ctx {
    return @{@"controller": @"%{className}"};
}

@end

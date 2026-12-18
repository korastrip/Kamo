#import "%{className}.h"

// Route it in start/routes.m:
//     [router resource:@"%{resourcePath}" controller:@"%{className}"];
@implementation %{className}

/// GET /%{resourcePath}
- (id)index:(KamoContext *)ctx {
    return @[];
}

/// GET /%{resourcePath}/create
- (id)create:(KamoContext *)ctx {
    return @"<h1>New %{resourceTitle}</h1>";
}

/// POST /%{resourcePath}
- (id)store:(KamoContext *)ctx {
    [ctx.response redirect:@"/%{resourcePath}"];
    return nil;
}

/// GET /%{resourcePath}/:id
- (id)show:(KamoContext *)ctx {
    return @{@"id": [ctx param:@"id"]};
}

/// GET /%{resourcePath}/:id/edit
- (id)edit:(KamoContext *)ctx {
    return [NSString stringWithFormat:@"<h1>Edit %{resourceTitle} %@</h1>", [ctx param:@"id"]];
}

/// PUT or PATCH /%{resourcePath}/:id
- (id)update:(KamoContext *)ctx {
    [ctx.response redirect:[NSString stringWithFormat:@"/%{resourcePath}/%@", [ctx param:@"id"]]];
    return nil;
}

/// DELETE /%{resourcePath}/:id
- (id)destroy:(KamoContext *)ctx {
    [ctx.response redirect:@"/%{resourcePath}"];
    return nil;
}

@end

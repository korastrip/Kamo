#import "%{className}.h"

// Register it in start/kernel.m, globally:
//     [app use:[%{className} new]];
// or by name, for routes and groups ([route middleware:@[@"%{middlewareName}"]]):
//     [app registerMiddleware:[%{className} new] named:@"%{middlewareName}"];
@implementation %{className}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    // Runs before the route handler. Not calling next() ends the request here.
    next();
    // Runs after the handler: ctx.response holds the response.
}

@end

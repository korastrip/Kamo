#import "%{className}.h"

// In a controller action:
//     NSDictionary *data = [ctx validate:[%{className} schema]];
// Invalid input answers 422 (JSON) or redirects back with errors (forms).
@implementation %{className}

+ (KamoObjectSchema *)schema {
    static KamoObjectSchema *schema;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        schema = KamoV.object(@{
            @"name": KamoV.string.trim.minLength(1).maxLength(255),
        });
    });
    return schema;
}

@end

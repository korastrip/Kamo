#import "LoginValidator.h"

@implementation LoginValidator

+ (KamoObjectSchema *)schema {
    static KamoObjectSchema *schema;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        schema = KamoV.object(@{
            @"email": KamoV.string.trim.toLowerCase.email,
            @"password": KamoV.string,
        });
    });
    return schema;
}

@end

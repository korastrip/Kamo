#import "PostValidator.h"

@implementation PostValidator

+ (KamoObjectSchema *)schema {
    static KamoObjectSchema *schema;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        schema = KamoV.object(@{
            @"title": KamoV.string.trim.minLength(3).maxLength(120),
            @"body": KamoV.string.trim.minLength(10).maxLength(20000),
        });
    });
    return schema;
}

@end

#import "RegisterValidator.h"
#import "app/Models/User.h"

@implementation RegisterValidator

+ (KamoObjectSchema *)schema {
    static KamoObjectSchema *schema;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        schema = KamoV.object(@{
            @"name": KamoV.string.trim.minLength(2).maxLength(50),
            @"email": KamoV.string.trim.toLowerCase.email.maxLength(255).unique(^BOOL(id value, KamoField *field) {
                return [User findBy:@"email" value:value] == nil;
            }),
            // Needs a matching password_confirmation field.
            @"password": KamoV.string.minLength(8).maxLength(200).confirmed,
        }).messages(@{@"email.unique": @"This email is already registered"});
    });
    return schema;
}

@end

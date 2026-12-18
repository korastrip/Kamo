#import <KamoValidation/KamoValidation.h>
#import "KamoTest.h"

/// Validates `data` and returns the errors (nil when valid). `output` receives
/// the validated data.
static inline KamoValidationErrors *KTValidate(KamoObjectSchema *schema, id data, NSDictionary **output) {
    NSError *error = nil;
    NSDictionary *result = [KamoValidator validate:data schema:schema error:&error];
    if (output) *output = result;
    return result ? nil : error.userInfo[KamoValidationErrorsKey];
}

/// Validates one value as field "v": returns the output value or nil; `rule`
/// receives the first failing rule (nil when valid).
static inline id KTCheck(KamoSchema *schema, id value, NSString **rule) {
    KamoValidationErrors *errors = nil;
    id output = [KamoValidator validateValue:value schema:schema field:@"v" errors:&errors];
    if (rule) *rule = errors.all.firstObject.rule;
    return output;
}

static inline NSString *KTRule(KamoSchema *schema, id value) {
    NSString *rule = nil;
    KTCheck(schema, value, &rule);
    return rule;
}

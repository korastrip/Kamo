#import <Foundation/Foundation.h>
#import <KamoValidation/KamoSchema.h>
#import <KamoValidation/KamoValidationErrors.h>

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const KamoValidationErrorDomain;
/// Code of the NSError returned when validation fails.
extern const NSInteger KamoValidationErrorFailed;
/// userInfo key holding the KamoValidationErrors of a failed validation.
extern NSString *const KamoValidationErrorsKey;

/// Runs schemas against untrusted data. Never raises because of the data
/// (wrong types become validation errors); exceptions raised by your own
/// custom rule blocks propagate.
///
///     NSError *error;
///     NSDictionary *data = [KamoValidator validate:request.all schema:schema error:&error];
///     if (!data) {
///         KamoValidationErrors *errors = error.userInfo[KamoValidationErrorsKey];
///     }
@interface KamoValidator : NSObject

/// Returns the validated, coerced data (declared keys only), or nil with
/// `error` set. `data` that is not a dictionary is treated as empty.
+ (nullable NSDictionary<NSString *, id> *)validate:(nullable id)data
                                             schema:(KamoObjectSchema *)schema
                                              error:(NSError **)error;

/// Same, with `meta` exposed to custom rules as `field.meta`.
+ (nullable NSDictionary<NSString *, id> *)validate:(nullable id)data
                                             schema:(KamoObjectSchema *)schema
                                               meta:(nullable NSDictionary<NSString *, id> *)meta
                                              error:(NSError **)error;

/// Validates a single value against any schema, reported under field `name`.
/// Returns the output value (NSNull for a nullable null; nil when the value
/// is missing and optional, or when invalid: check `errors`).
+ (nullable id)validateValue:(nullable id)value
                      schema:(KamoSchema *)schema
                       field:(NSString *)name
                      errors:(KamoValidationErrors *_Nullable *_Nullable)errors;

#pragma mark Global messages

/// Process-wide message table, consulted after schema overrides. Keys are
/// rule names ("required") or "<path>.<rule>". Values may use placeholders:
/// {{ field }} and the rule's arguments ({{ min }}, {{ max }}, {{ length }},
/// {{ places }}, {{ otherField }}, {{ choices }}, {{ date }}, {{ size }}...).
/// Thread-safe; meant to be configured at boot.
+ (void)setMessage:(NSString *)message forKey:(NSString *)key;
+ (void)setMessages:(NSDictionary<NSString *, NSString *> *)messages;
+ (NSDictionary<NSString *, NSString *> *)messages;
/// Removes every global override.
+ (void)resetMessages;

@end

NS_ASSUME_NONNULL_END

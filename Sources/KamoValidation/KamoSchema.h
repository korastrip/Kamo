#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@class KamoSchema;

/// Describes the value being validated. Passed to custom rules, `unique` /
/// `exists` lookups and transforms.
@interface KamoField : NSObject
/// Last path segment: "city" for "address.city", "0" for "tags.0".
@property (nonatomic, copy, readonly) NSString *name;
/// Dotted path from the root: "address.city", "tags.0".
@property (nonatomic, copy, readonly) NSString *path;
/// The raw container this value came from (NSDictionary or NSArray).
@property (nonatomic, strong, readonly, nullable) id parent;
/// The raw data handed to the validator.
@property (nonatomic, strong, readonly, nullable) id root;
/// Arbitrary data passed to the validator (current user id, tenant...).
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *meta;
/// Raw value of a sibling key when the parent is a dictionary.
- (nullable id)sibling:(NSString *)key;
@end

/// A custom rule. Return nil when the value is valid, otherwise an error
/// message (placeholders such as `{{ field }}` are replaced). Returning an
/// empty string uses the message configured for the rule name (schema
/// `messages`, then the global table, then a generic default).
typedef NSString *_Nullable (^KamoRuleBlock)(id value, KamoField *field);

/// A transform: returns the new value. Returning nil keeps the value.
typedef id _Nullable (^KamoTransformBlock)(id value, KamoField *field);

/// Database-style lookup used by `unique` and `exists`: return YES when the
/// value is unique (for `unique`) or when it exists (for `exists`).
typedef BOOL (^KamoLookupBlock)(id value, KamoField *field);

/// Modifiers shared by every schema type, redeclared on each subclass so that
/// chaining keeps the concrete type (`KamoV.number.optional.min(1)`).
#define KAMO_SCHEMA_COMMON_MODIFIERS(T)                                           \
    /** The field may be missing (absent, null or ""): it is then left out of the output. */ \
    @property (nonatomic, readonly) T *optional;                                  \
    /** null and "" are accepted and come out as NSNull. */                      \
    @property (nonatomic, readonly) T *nullable;                                  \
    /** Value used when the field is missing (implies optional). */             \
    @property (nonatomic, readonly) T *(^defaultTo)(id value);                    \
    /** Custom rule named `name` (used as the rule in errors and messages). */  \
    @property (nonatomic, readonly) T *(^rule)(NSString *name, KamoRuleBlock block); \
    /** Arbitrary transform, applied in declaration order with the rules. */    \
    @property (nonatomic, readonly) T *(^transform)(KamoTransformBlock block);    \
    /** Fails with rule "unique" when the block returns NO. */                   \
    @property (nonatomic, readonly) T *(^unique)(KamoLookupBlock block);          \
    /** Fails with rule "exists" when the block returns NO. */                   \
    @property (nonatomic, readonly) T *(^exists)(KamoLookupBlock block);

@class KamoObjectSchema;

/// Base class of every schema. Schemas are immutable: each modifier returns a
/// new schema, so one schema can be built once and used from any thread.
///
/// Rules and transforms run in the order they were declared; validation of a
/// field stops at its first failing rule.
@interface KamoSchema : NSObject
KAMO_SCHEMA_COMMON_MODIFIERS(KamoSchema)
@property (nonatomic, readonly, getter=isOptional) BOOL optionalField;
@property (nonatomic, readonly, getter=isNullable) BOOL nullableField;

/// Same as `KamoV.object(fields)`.
+ (KamoObjectSchema *)object:(NSDictionary<NSString *, KamoSchema *> *)fields;
@end

#pragma mark - Types

/// Strings. Accepts NSString only (numbers and booleans fail with rule "string").
@interface KamoStringSchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoStringSchema)
// Transforms
@property (nonatomic, readonly) KamoStringSchema *trim;
@property (nonatomic, readonly) KamoStringSchema *toLowerCase;
@property (nonatomic, readonly) KamoStringSchema *toUpperCase;
/// HTML-escapes & < > " '.
@property (nonatomic, readonly) KamoStringSchema *escape;
// Length (in user-perceived characters)
@property (nonatomic, readonly) KamoStringSchema *(^minLength)(NSUInteger min);
@property (nonatomic, readonly) KamoStringSchema *(^maxLength)(NSUInteger max);
@property (nonatomic, readonly) KamoStringSchema *(^fixedLength)(NSUInteger length);
// Formats
@property (nonatomic, readonly) KamoStringSchema *email;
/// Absolute URL with a host and an http, https, ftp or ftps scheme (any
/// case). Other schemes (javascript:, data:, mailto:...) are refused.
@property (nonatomic, readonly) KamoStringSchema *url;
@property (nonatomic, readonly) KamoStringSchema *uuid;
/// ICU regular expression that must match somewhere in the string (anchor it
/// with ^...$ to match the whole value). Raises NSInvalidArgumentException
/// when the schema is built if the pattern is invalid.
@property (nonatomic, readonly) KamoStringSchema *(^regex)(NSString *pattern);
/// Unicode letters only.
@property (nonatomic, readonly) KamoStringSchema *alpha;
/// Unicode letters and digits only.
@property (nonatomic, readonly) KamoStringSchema *alphaNumeric;
@property (nonatomic, readonly) KamoStringSchema *(^startsWith)(NSString *prefix);
@property (nonatomic, readonly) KamoStringSchema *(^endsWith)(NSString *suffix);
// Comparisons
/// Requires a sibling "<field>_confirmation" with the same value.
@property (nonatomic, readonly) KamoStringSchema *confirmed;
@property (nonatomic, readonly) KamoStringSchema *(^sameAs)(NSString *otherField);
@property (nonatomic, readonly) KamoStringSchema *(^notSameAs)(NSString *otherField);
@property (nonatomic, readonly) KamoStringSchema *(^in)(NSArray *values);
@property (nonatomic, readonly) KamoStringSchema *(^notIn)(NSArray *values);
@end

/// Numbers. Accepts NSNumber (not booleans) and numeric strings ("42",
/// "-3.5", "1e3"); outputs an NSNumber (integer when the value is integral).
@interface KamoNumberSchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoNumberSchema)
@property (nonatomic, readonly) KamoNumberSchema *(^min)(double min);
@property (nonatomic, readonly) KamoNumberSchema *(^max)(double max);
@property (nonatomic, readonly) KamoNumberSchema *(^between)(double min, double max);
@property (nonatomic, readonly) KamoNumberSchema *positive;
@property (nonatomic, readonly) KamoNumberSchema *negative;
/// No fractional part.
@property (nonatomic, readonly) KamoNumberSchema *integer;
/// At most `places` digits after the decimal point.
@property (nonatomic, readonly) KamoNumberSchema *(^decimal)(NSUInteger places);
@property (nonatomic, readonly) KamoNumberSchema *confirmed;
@property (nonatomic, readonly) KamoNumberSchema *(^sameAs)(NSString *otherField);
@property (nonatomic, readonly) KamoNumberSchema *(^notSameAs)(NSString *otherField);
@property (nonatomic, readonly) KamoNumberSchema *(^in)(NSArray<NSNumber *> *values);
@property (nonatomic, readonly) KamoNumberSchema *(^notIn)(NSArray<NSNumber *> *values);
@end

/// Booleans. Accepts NSNumber and the strings "true", "1", "on", "yes",
/// "false", "0", "off", "no" (any case); outputs @YES / @NO.
@interface KamoBooleanSchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoBooleanSchema)
/// Must be true (terms checkboxes). A missing value fails with "accepted".
@property (nonatomic, readonly) KamoBooleanSchema *accepted;
@end

/// Dates. Accepts NSDate and ISO-8601 strings ("2026-12-18",
/// "2026-12-18T10:30:00Z", "2026-12-18T10:30:00.250+01:00", "2026-12-18 10:30");
/// strings without a time zone are read as UTC. Outputs an NSDate.
@interface KamoDateSchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoDateSchema)
/// Accept strings in this NSDateFormatter pattern (en_US_POSIX, UTC unless
/// the pattern has a zone) instead of ISO-8601. Chain it to accept several.
@property (nonatomic, readonly) KamoDateSchema *(^format)(NSString *pattern);
@property (nonatomic, readonly) KamoDateSchema *(^after)(NSDate *date);
@property (nonatomic, readonly) KamoDateSchema *(^before)(NSDate *date);
@property (nonatomic, readonly) KamoDateSchema *(^afterOrEqual)(NSDate *date);
@property (nonatomic, readonly) KamoDateSchema *(^beforeOrEqual)(NSDate *date);
@end

/// One of a fixed set of values (strings and/or numbers). Strings from forms
/// match numeric choices ("2" matches @2); the output is the matching choice.
@interface KamoEnumSchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoEnumSchema)
@property (nonatomic, copy, readonly) NSArray *choices;
@end

/// Arrays whose items all match one schema. Accepts NSArray; a dictionary
/// with only integer keys ("tags[0]=a&tags[1]=b") is read as an array in
/// index order; a single scalar (one form value) is wrapped in an array.
@interface KamoArraySchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoArraySchema)
@property (nonatomic, readonly) KamoArraySchema *(^minLength)(NSUInteger min);
@property (nonatomic, readonly) KamoArraySchema *(^maxLength)(NSUInteger max);
@property (nonatomic, readonly) KamoArraySchema *(^fixedLength)(NSUInteger length);
@property (nonatomic, readonly) KamoArraySchema *notEmpty;
/// No duplicate items (compared after validation with -isEqual:).
@property (nonatomic, readonly) KamoArraySchema *distinct;
@property (nonatomic, strong, readonly) KamoSchema *items;
@end

/// Dictionaries with known keys. The output only contains declared keys
/// (unless `allowUnknown`). Errors are reported with dotted paths, fields in
/// alphabetical order.
@interface KamoObjectSchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoObjectSchema)
/// Keeps undeclared keys in the output, unvalidated.
@property (nonatomic, readonly) KamoObjectSchema *allowUnknown;
/// Message overrides, used when this schema is the one given to the
/// validator. Keys: "<path>.<rule>" ("email.required", "tags.*.minLength")
/// or "<rule>" ("required"). Merged with earlier calls.
@property (nonatomic, readonly) KamoObjectSchema *(^messages)(NSDictionary<NSString *, NSString *> *messages);
/// Display names for `{{ field }}`, by path: @{@"email": @"email address"}.
@property (nonatomic, readonly) KamoObjectSchema *(^fieldNames)(NSDictionary<NSString *, NSString *> *names);
/// Returns a new schema with these fields added (or replaced).
@property (nonatomic, readonly) KamoObjectSchema *(^extend)(NSDictionary<NSString *, KamoSchema *> *fields);
/// Returns a new schema keeping only these fields.
@property (nonatomic, readonly) KamoObjectSchema *(^pick)(NSArray<NSString *> *keys);
@property (nonatomic, copy, readonly) NSDictionary<NSString *, KamoSchema *> *fields;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *messageOverrides;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *fieldNameOverrides;
@end

/// Uploaded files (KamoUploadedFile, from multipart bodies).
@interface KamoFileSchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoFileSchema)
/// Maximum size in bytes.
@property (nonatomic, readonly) KamoFileSchema *(^maxSize)(NSUInteger bytes);
/// Allowed filename extensions, case-insensitive, without the dot: @[@"png", @"jpg"].
@property (nonatomic, readonly) KamoFileSchema *(^extensions)(NSArray<NSString *> *extensions);
@end

/// Anything (no type check). Useful with custom rules.
@interface KamoAnySchema : KamoSchema
KAMO_SCHEMA_COMMON_MODIFIERS(KamoAnySchema)
@end

#pragma mark - Entry point

/// Schema factory:
///
///     KamoObjectSchema *schema = KamoV.object(@{
///         @"email":    KamoV.string.trim.toLowerCase.email.maxLength(255),
///         @"password": KamoV.string.minLength(8).confirmed,
///         @"age":      KamoV.number.integer.min(18).optional,
///         @"role":     KamoV.enumOf(@[@"admin", @"editor"]).defaultTo(@"editor"),
///         @"tags":     KamoV.array(KamoV.string.trim.maxLength(20)).distinct.optional,
///     });
@interface KamoV : NSObject
@property (class, nonatomic, readonly) KamoStringSchema *string;
@property (class, nonatomic, readonly) KamoNumberSchema *number;
@property (class, nonatomic, readonly) KamoBooleanSchema *boolean;
@property (class, nonatomic, readonly) KamoDateSchema *date;
@property (class, nonatomic, readonly) KamoFileSchema *file;
@property (class, nonatomic, readonly) KamoAnySchema *any;
@property (class, nonatomic, readonly) KamoEnumSchema *(^enumOf)(NSArray *choices);
@property (class, nonatomic, readonly) KamoArraySchema *(^array)(KamoSchema *items);
@property (class, nonatomic, readonly) KamoObjectSchema *(^object)(NSDictionary<NSString *, KamoSchema *> *fields);
@end

NS_ASSUME_NONNULL_END

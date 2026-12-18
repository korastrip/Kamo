// Private to KamoValidation: shared between its implementation files. Not
// imported by the umbrella header; apps should not rely on it.

#import <KamoValidation/KamoSchema.h>
#import <KamoValidation/KamoValidationErrors.h>

NS_ASSUME_NONNULL_BEGIN

/// A failed rule, before its message is resolved.
@interface KamoFailure : NSObject
@property (nonatomic, copy, readonly) NSString *rule;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *args;
/// Message returned by a custom rule (takes precedence over every table).
@property (nonatomic, copy, readonly, nullable) NSString *message;
@property (nonatomic, copy, readonly) NSString *defaultMessage;
+ (instancetype)rule:(NSString *)rule args:(nullable NSDictionary<NSString *, id> *)args defaultMessage:(NSString *)defaultMessage;
+ (instancetype)rule:(NSString *)rule message:(nullable NSString *)message defaultMessage:(NSString *)defaultMessage;
/// Marker returned when nested values already reported their own errors.
+ (instancetype)alreadyReported;
@end

/// A rule or transform: returns the (possibly new) value, or a KamoFailure.
typedef id _Nonnull (^KamoStep)(id value, KamoField *field);

/// State of one validation call. Not shared between threads.
@interface KamoValidationRun : NSObject
- (instancetype)initWithRoot:(nullable id)root
                        meta:(nullable NSDictionary<NSString *, id> *)meta
                  rootSchema:(nullable KamoObjectSchema *)rootSchema;
@property (nonatomic, strong, readonly, nullable) id root;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *meta;
@property (nonatomic, readonly) NSUInteger errorCount;
- (void)reportFailure:(KamoFailure *)failure atPath:(NSString *)path;
- (KamoValidationErrors *)errors;
- (KamoField *)fieldNamed:(NSString *)name path:(NSString *)path parent:(nullable id)parent;
@end

@interface KamoSchema ()
@property (nonatomic, copy) NSArray<KamoStep> *steps;
@property (nonatomic, readwrite, getter=isOptional) BOOL optionalField;
@property (nonatomic, readwrite, getter=isNullable) BOOL nullableField;
@property (nonatomic) BOOL hasDefault;
@property (nonatomic, strong, nullable) id defaultValue;

/// A copy of the receiver (same class, same configuration).
- (instancetype)clone;
/// Subclasses copy their own configuration, then call super.
- (void)copyConfigurationTo:(KamoSchema *)other;
- (instancetype)withStep:(__unsafe_unretained KamoStep)step;

/// YES when the value counts as not provided (nil, NSNull, "").
- (BOOL)isMissing:(nullable id)value;
/// Type check and conversion. Returns the converted value, a KamoFailure, or
/// +[KamoFailure alreadyReported].
- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run;
/// The failure reported for a missing required value.
- (KamoFailure *)missingFailure;

/// Full validation of one value. Returns the output value, or nil when it
/// must be left out (missing optional value, or invalid: see run.errorCount).
- (nullable id)validate:(nullable id)value field:(KamoField *)field run:(KamoValidationRun *)run;
@end

@interface KamoObjectSchema ()
/// Validates the declared keys of `dict` (the object's own type check and
/// rules are not applied). Returns the output dictionary.
- (NSDictionary<NSString *, id> *)validateEntries:(NSDictionary *)dict
                                            field:(KamoField *)field
                                              run:(KamoValidationRun *)run;
@end

@interface KamoField ()
- (instancetype)initWithName:(NSString *)name
                        path:(NSString *)path
                      parent:(nullable id)parent
                        root:(nullable id)root
                        meta:(NSDictionary<NSString *, id> *)meta;
@end

/// Formats a rule argument for a message: 8, 2.5, "a, b", 2026-12-18.
NSString *KamoValidationFormatArgument(id value);

NS_ASSUME_NONNULL_END

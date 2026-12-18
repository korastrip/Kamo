#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One failed rule.
@interface KamoValidationError : NSObject
/// Dotted path: "email", "address.city", "tags.0".
@property (nonatomic, copy, readonly) NSString *field;
/// Rule name: "required", "minLength", or a custom rule name.
@property (nonatomic, copy, readonly) NSString *rule;
@property (nonatomic, copy, readonly) NSString *message;

- (instancetype)initWithField:(NSString *)field rule:(NSString *)rule message:(NSString *)message NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// @{@"field": ..., @"rule": ..., @"message": ...}
- (NSDictionary<NSString *, NSString *> *)JSONRepresentation;
@end

/// The errors of one validation run, in reporting order. Immutable.
@interface KamoValidationErrors : NSObject

- (instancetype)initWithErrors:(NSArray<KamoValidationError *> *)errors NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, copy, readonly) NSArray<KamoValidationError *> *all;
@property (nonatomic, readonly) NSUInteger count;

/// field -> messages, the shape flashed to the session and read by views.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSArray<NSString *> *> *dictionary;

- (BOOL)hasErrorForField:(NSString *)field;
- (NSArray<NSString *> *)messagesForField:(NSString *)field;
- (nullable NSString *)firstMessageForField:(NSString *)field;

/// [{"field", "rule", "message"}, ...] as sent in 422 JSON responses.
- (NSArray<NSDictionary<NSString *, NSString *> *> *)JSONRepresentation;

@end

NS_ASSUME_NONNULL_END

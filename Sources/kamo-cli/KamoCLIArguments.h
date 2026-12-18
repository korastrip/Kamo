#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const KamoCLIErrorDomain;

/// Builds an NSError in KamoCLIErrorDomain whose localizedDescription is `message`.
NSError *KamoCLIError(NSString *message);

/// An option a command accepts: `--name`, `--name value` or `--name=value`.
@interface KamoCLIOption : NSObject
@property (nonatomic, copy, readonly) NSString *name;
/// Single-letter alias (`-f`), or nil.
@property (nonatomic, copy, readonly, nullable) NSString *shortName;
/// Placeholder shown in help ("dir", "N"); nil for boolean flags.
@property (nonatomic, copy, readonly, nullable) NSString *valueName;
@property (nonatomic, copy, readonly) NSString *summary;
@property (nonatomic, readonly) BOOL takesValue;

+ (instancetype)flag:(NSString *)name summary:(NSString *)summary;
+ (instancetype)flag:(NSString *)name shortName:(nullable NSString *)shortName summary:(NSString *)summary;
+ (instancetype)option:(NSString *)name value:(NSString *)valueName summary:(NSString *)summary;
@end

/// The result of parsing a command's arguments against its options.
@interface KamoCLIArguments : NSObject

/// Parses `arguments` (everything after the command name). Unknown options,
/// missing values and values given to flags are errors. "--" ends options.
+ (nullable instancetype)parse:(NSArray<NSString *> *)arguments
                       options:(NSArray<KamoCLIOption *> *)options
                         error:(NSError **)error;

@property (nonatomic, copy, readonly) NSArray<NSString *> *positional;
/// Option name -> NSString value, or @YES for flags.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *options;

- (BOOL)flag:(NSString *)name;
- (nullable NSString *)value:(NSString *)name;

@end

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Environment variables with `.env` support. Real environment variables win
/// over the file. Format: KEY=value, # comments, optional quotes, `export`.
@interface KamoEnv : NSObject

/// Process-wide instance. Loads ".env" from the current directory on first use.
+ (instancetype)sharedEnv;

- (instancetype)initWithFile:(nullable NSString *)path;

/// Loads (or reloads) a .env file on top of the current values.
- (BOOL)loadFile:(NSString *)path error:(NSError **)error;

- (nullable NSString *)get:(NSString *)key;
- (NSString *)get:(NSString *)key default:(NSString *)defaultValue;
- (NSInteger)integer:(NSString *)key default:(NSInteger)defaultValue;
/// "1", "true", "yes", "on" (any case) are true.
- (BOOL)boolean:(NSString *)key default:(BOOL)defaultValue;
/// Raises if the variable is missing or empty. Use at boot for required config.
- (NSString *)require:(NSString *)key;
- (void)set:(NSString *)key value:(nullable NSString *)value;

/// NODE_ENV-style: KAMO_ENV (default "development").
@property (nonatomic, copy, readonly) NSString *environment;
@property (nonatomic, readonly, getter=isProduction) BOOL production;
@property (nonatomic, readonly, getter=isDevelopment) BOOL development;
@property (nonatomic, readonly, getter=isTest) BOOL test;

@end

/// Shortcut for [[KamoEnv sharedEnv] get:key default:defaultValue].
NSString *KamoEnvGet(NSString *key, NSString *defaultValue);

NS_ASSUME_NONNULL_END

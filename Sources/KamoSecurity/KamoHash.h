#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// OWASP 2023 recommendation for PBKDF2-HMAC-SHA256 (600000).
extern const NSUInteger KamoHashDefaultIterations;
/// Highest cost -verify:againstHash: accepts (10000000), so a tampered hash
/// cannot pin a CPU. Iterations are clamped to it.
extern const NSUInteger KamoHashMaxIterations;

/// Password hashing with PBKDF2-HMAC-SHA256 (OpenSSL PKCS5_PBKDF2_HMAC).
///
/// Hashes are self-describing PHC-style strings:
///     $pbkdf2-sha256$i=600000$<salt>$<hash>
/// salt (16 bytes) and hash (32 bytes) are base64url without padding. Verify
/// reads the parameters from the string, so changing `iterations` never breaks
/// existing hashes; use -needsRehash: after a successful login to upgrade them.
///
/// Thread-safe. Hashing is deliberately slow (~0.3-1 s at the default cost):
/// tests should use a low iteration count.
@interface KamoHash : NSObject

/// Shared hasher used by KamoAuth. Its iterations default to
/// KamoHashDefaultIterations, or HASH_ITERATIONS from the environment
/// (clamped to KamoHashMaxIterations, with a warning).
+ (instancetype)sharedHasher;

- (instancetype)init;
- (instancetype)initWithIterations:(NSUInteger)iterations NS_DESIGNATED_INITIALIZER;

/// Cost for new hashes, clamped to [1, KamoHashMaxIterations]: a higher cost
/// would make hashes -verify:againstHash: refuses. No other minimum, so
/// tests can go low.
@property (atomic) NSUInteger iterations;

/// A new salted hash of `password`.
- (NSString *)hash:(NSString *)password;
/// Constant-time check. NO for malformed hashes, never raises.
- (BOOL)verify:(NSString *)password againstHash:(nullable NSString *)hash;
/// YES if `hash` is malformed or was made with other parameters.
- (BOOL)needsRehash:(nullable NSString *)hash;

@end

NS_ASSUME_NONNULL_END

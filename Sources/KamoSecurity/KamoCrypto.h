#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const KamoSecurityErrorDomain;

typedef NS_ENUM(NSInteger, KamoSecurityError) {
    KamoSecurityErrorInvalidKey = 1,
    KamoSecurityErrorCryptoFailure,
    KamoSecurityErrorSessionTooLarge,
    KamoSecurityErrorSerialization,
    KamoSecurityErrorIO,
    KamoSecurityErrorMissingProvider,
};

/// Low-level primitives on top of OpenSSL libcrypto. Stateless and thread-safe.
/// Failures of the random generator raise (they are not recoverable).
@interface KamoCrypto : NSObject

/// `length` cryptographically secure random bytes (RAND_bytes).
+ (NSData *)randomBytes:(NSUInteger)length;
/// base64url (no padding) of `byteLength` random bytes. 32 bytes -> 43 chars.
+ (NSString *)randomTokenWithByteLength:(NSUInteger)byteLength;
/// 32 random bytes, base64url: suitable for session ids, CSRF and API tokens.
+ (NSString *)randomToken;

+ (NSData *)sha256:(NSData *)data;
/// Lowercase hex SHA-256 of the UTF-8 bytes of `string`.
+ (NSString *)sha256Hex:(NSString *)string;
+ (NSData *)hmacSHA256:(NSData *)data key:(NSData *)key;

/// HKDF-SHA256 (RFC 5869). Returns nil only if libcrypto fails.
+ (nullable NSData *)hkdfSHA256:(NSData *)inputKey
                           salt:(nullable NSData *)salt
                           info:(nullable NSData *)info
                         length:(NSUInteger)length;

/// Compares in time that depends only on the lengths (CRYPTO_memcmp).
+ (BOOL)constantTimeEqual:(nullable NSData *)a to:(nullable NSData *)b;
+ (BOOL)constantTimeEqualStrings:(nullable NSString *)a to:(nullable NSString *)b;

/// RFC 4648 section 5, without padding.
+ (NSString *)base64URLEncode:(NSData *)data;
/// Accepts input with or without padding. nil on any invalid character.
+ (nullable NSData *)base64URLDecode:(NSString *)string;
+ (NSString *)hexEncode:(NSData *)data;

/// AES-256-GCM with a 32-byte `key`. Output: 12-byte random IV || ciphertext
/// || 16-byte tag. `aad` is authenticated but not encrypted.
+ (nullable NSData *)encryptAES256GCM:(NSData *)plaintext
                                  key:(NSData *)key
                                  aad:(nullable NSData *)aad
                                error:(NSError **)error;
/// nil if the data was tampered with, the key or AAD differ, or it is malformed.
+ (nullable NSData *)decryptAES256GCM:(NSData *)box
                                  key:(NSData *)key
                                  aad:(nullable NSData *)aad;

@end

/// Encryption and signing bound to the application key (APP_KEY).
///
/// Two independent 32-byte keys are derived from the app key with
/// HKDF-SHA256 (salt "kamo", info "kamo:encrypt" / "kamo:sign"), so the same
/// secret is never used for two algorithms. Every operation takes a
/// `purpose` ("session", "csrf"...) that is mixed into the MAC / AAD: a value
/// produced for one purpose never verifies for another.
///
/// Formats (all URL- and cookie-safe):
///   encrypt: "v1." + base64url(IV || ciphertext || tag)
///   sign:    base64url(value) + "." + base64url(HMAC-SHA256(purpose \0 encodedValue))
@interface KamoEncrypter : NSObject

/// `appKey` is either "base64:<standard or url base64>" (decoded, at least 16
/// bytes) or any string of at least 32 characters. Returns nil and fills
/// `error` (KamoSecurityErrorInvalidKey) when it is too short.
- (nullable instancetype)initWithAppKey:(NSString *)appKey error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;

/// A random ephemeral key: for tests and development only.
+ (instancetype)ephemeralEncrypter;

/// Process-wide encrypter built from APP_KEY in [KamoEnv sharedEnv], created
/// on first use. Without APP_KEY: raises in production, otherwise logs a
/// warning and uses an ephemeral key (sessions do not survive restarts).
+ (instancetype)defaultEncrypter;
/// Replaces the default encrypter (nil resets it so it is re-read from env).
+ (void)setDefaultEncrypter:(nullable KamoEncrypter *)encrypter;

- (NSString *)encryptData:(NSData *)data purpose:(nullable NSString *)purpose;
- (nullable NSData *)decryptData:(NSString *)token purpose:(nullable NSString *)purpose;
- (NSString *)encryptString:(NSString *)string purpose:(nullable NSString *)purpose;
- (nullable NSString *)decryptString:(NSString *)token purpose:(nullable NSString *)purpose;

/// "<base64url(value)>.<mac>". The value is readable by the client but cannot
/// be modified.
- (NSString *)sign:(NSString *)value purpose:(nullable NSString *)purpose;
/// The original value, or nil if the signature does not match.
- (nullable NSString *)unsign:(NSString *)signedValue purpose:(nullable NSString *)purpose;

/// HMAC-SHA256 with the derived signing key.
- (NSData *)macForData:(NSData *)data purpose:(nullable NSString *)purpose;

@end

NS_ASSUME_NONNULL_END

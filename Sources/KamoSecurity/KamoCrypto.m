#import "KamoCrypto.h"
#import "KamoSecurityPrivate.h"
#import <KamoCore/KamoEnv.h>
#import <KamoCore/KamoLogger.h>

#include <stdint.h>
#include <stdlib.h>

#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/hmac.h>
#include <openssl/kdf.h>
#include <openssl/rand.h>

NSString *const KamoSecurityErrorDomain = @"KamoSecurityErrorDomain";

static const size_t KamoGCMIVLength = 12;
static const size_t KamoGCMTagLength = 16;

static NSError *KamoCryptoError(KamoSecurityError code, NSString *message) {
    return [NSError errorWithDomain:KamoSecurityErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation KamoCrypto

+ (NSData *)randomBytes:(NSUInteger)length {
    NSMutableData *data = [NSMutableData dataWithLength:length];
    if (length > 0 && RAND_bytes(data.mutableBytes, (int)length) != 1) {
        [NSException raise:NSInternalInconsistencyException
                    format:@"KamoCrypto: the system random generator failed"];
    }
    return data;
}

+ (NSString *)randomTokenWithByteLength:(NSUInteger)byteLength {
    return [self base64URLEncode:[self randomBytes:byteLength]];
}

+ (NSString *)randomToken {
    return [self randomTokenWithByteLength:32];
}

+ (NSData *)sha256:(NSData *)data {
    unsigned char digest[EVP_MAX_MD_SIZE];
    unsigned int length = 0;
    if (EVP_Digest(data.bytes, data.length, digest, &length, EVP_sha256(), NULL) != 1) {
        [NSException raise:NSInternalInconsistencyException format:@"KamoCrypto: SHA-256 failed"];
    }
    return [NSData dataWithBytes:digest length:length];
}

+ (NSString *)sha256Hex:(NSString *)string {
    return [self hexEncode:[self sha256:[string dataUsingEncoding:NSUTF8StringEncoding]]];
}

+ (NSData *)hmacSHA256:(NSData *)data key:(NSData *)key {
    unsigned char mac[EVP_MAX_MD_SIZE];
    unsigned int length = 0;
    // HMAC() rejects a NULL key pointer even with length 0.
    static const unsigned char empty = 0;
    const void *keyBytes = key.length ? key.bytes : &empty;
    const unsigned char *dataBytes = data.length ? data.bytes : &empty;
    if (!HMAC(EVP_sha256(), keyBytes, (int)key.length, dataBytes, data.length, mac, &length)) {
        [NSException raise:NSInternalInconsistencyException format:@"KamoCrypto: HMAC-SHA256 failed"];
    }
    return [NSData dataWithBytes:mac length:length];
}

+ (NSData *)hkdfSHA256:(NSData *)inputKey salt:(NSData *)salt info:(NSData *)info length:(NSUInteger)length {
    EVP_PKEY_CTX *pctx = EVP_PKEY_CTX_new_id(EVP_PKEY_HKDF, NULL);
    if (!pctx) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:length];
    size_t outLength = length;
    BOOL ok = EVP_PKEY_derive_init(pctx) == 1
        && EVP_PKEY_CTX_set_hkdf_md(pctx, EVP_sha256()) == 1
        && EVP_PKEY_CTX_set1_hkdf_key(pctx, inputKey.bytes, (int)inputKey.length) == 1;
    if (ok && salt.length) {
        ok = EVP_PKEY_CTX_set1_hkdf_salt(pctx, salt.bytes, (int)salt.length) == 1;
    }
    if (ok && info.length) {
        ok = EVP_PKEY_CTX_add1_hkdf_info(pctx, info.bytes, (int)info.length) == 1;
    }
    ok = ok && EVP_PKEY_derive(pctx, out.mutableBytes, &outLength) == 1 && outLength == length;
    EVP_PKEY_CTX_free(pctx);
    return ok ? out : nil;
}

+ (BOOL)constantTimeEqual:(NSData *)a to:(NSData *)b {
    if (!a || !b || a.length != b.length) return NO;
    if (a.length == 0) return YES;
    return CRYPTO_memcmp(a.bytes, b.bytes, a.length) == 0;
}

+ (BOOL)constantTimeEqualStrings:(NSString *)a to:(NSString *)b {
    if (![a isKindOfClass:[NSString class]] || ![b isKindOfClass:[NSString class]]) return NO;
    return [self constantTimeEqual:[a dataUsingEncoding:NSUTF8StringEncoding]
                                to:[b dataUsingEncoding:NSUTF8StringEncoding]];
}

#pragma mark Encoding

// Encoded directly: three -replaceOccurrencesOfString: passes over the
// standard encoding cost more than the encoding (session cookies, tokens).
+ (NSString *)base64URLEncode:(NSData *)data {
    static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    const unsigned char *in = data.bytes;
    NSUInteger length = data.length;
    char *out = malloc((length + 2) / 3 * 4 + 1);
    if (out == NULL) return @"";
    NSUInteger n = 0, i = 0;
    for (; i + 2 < length; i += 3) {
        uint32_t v = ((uint32_t)in[i] << 16) | ((uint32_t)in[i + 1] << 8) | in[i + 2];
        out[n++] = alphabet[(v >> 18) & 63];
        out[n++] = alphabet[(v >> 12) & 63];
        out[n++] = alphabet[(v >> 6) & 63];
        out[n++] = alphabet[v & 63];
    }
    if (i < length) {
        uint32_t v = (uint32_t)in[i] << 16;
        if (i + 1 < length) v |= (uint32_t)in[i + 1] << 8;
        out[n++] = alphabet[(v >> 18) & 63];
        out[n++] = alphabet[(v >> 12) & 63];
        if (i + 1 < length) out[n++] = alphabet[(v >> 6) & 63];
    }
    return [[NSString alloc] initWithBytesNoCopy:out length:n encoding:NSASCIIStringEncoding freeWhenDone:YES];
}

// Strict decoder for both alphabets; Foundation decoders differ in how
// lenient they are, so the input is validated here first.
static NSData *KamoDecodeBase64(NSString *string, BOOL urlAlphabet) {
    if (![string isKindOfClass:[NSString class]]) return nil;
    NSUInteger length = string.length;
    while (length > 0 && [string characterAtIndex:length - 1] == '=') length--;
    if (string.length - length > 2 || length % 4 == 1) return nil;

    if (length == 0) return [NSData data];
    // Translated into a byte buffer (not -appendFormat: per character).
    unichar *chars = malloc(length * sizeof(unichar));
    char *standard = malloc(length + 4);
    if (chars == NULL || standard == NULL) {
        free(chars);
        free(standard);
        return nil;
    }
    [string getCharacters:chars range:NSMakeRange(0, length)];
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = chars[i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
            standard[n++] = (char)c;
        } else if ((c == '-' || c == '+') && !(urlAlphabet ? c == '+' : c == '-')) {
            standard[n++] = '+';
        } else if ((c == '_' || c == '/') && !(urlAlphabet ? c == '/' : c == '_')) {
            standard[n++] = '/';
        } else {
            free(chars);
            free(standard);
            return nil;
        }
    }
    free(chars);
    while (n % 4) standard[n++] = '=';
    NSData *encoded = [[NSData alloc] initWithBytesNoCopy:standard length:n freeWhenDone:YES];
    return [[NSData alloc] initWithBase64EncodedData:encoded options:0];
}

+ (NSData *)base64URLDecode:(NSString *)string {
    return KamoDecodeBase64(string, YES);
}

+ (NSString *)hexEncode:(NSData *)data {
    static const char digits[] = "0123456789abcdef";
    const unsigned char *bytes = data.bytes;
    NSMutableString *hex = [NSMutableString stringWithCapacity:data.length * 2];
    for (NSUInteger i = 0; i < data.length; i++) {
        [hex appendFormat:@"%c%c", digits[bytes[i] >> 4], digits[bytes[i] & 0x0f]];
    }
    return hex;
}

#pragma mark AES-256-GCM

+ (NSData *)encryptAES256GCM:(NSData *)plaintext key:(NSData *)key aad:(NSData *)aad error:(NSError **)error {
    if (key.length != 32) {
        if (error) *error = KamoCryptoError(KamoSecurityErrorInvalidKey, @"AES-256-GCM needs a 32-byte key");
        return nil;
    }
    NSData *iv = [self randomBytes:KamoGCMIVLength];
    NSMutableData *out = [NSMutableData dataWithLength:KamoGCMIVLength + plaintext.length + KamoGCMTagLength];
    unsigned char *bytes = out.mutableBytes;
    memcpy(bytes, iv.bytes, KamoGCMIVLength);

    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int len = 0, total = 0;
    BOOL ok = ctx != NULL
        && EVP_EncryptInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL) == 1
        && EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, (int)KamoGCMIVLength, NULL) == 1
        && EVP_EncryptInit_ex(ctx, NULL, NULL, key.bytes, iv.bytes) == 1;
    if (ok && aad.length) {
        ok = EVP_EncryptUpdate(ctx, NULL, &len, aad.bytes, (int)aad.length) == 1;
    }
    if (ok && plaintext.length) {
        ok = EVP_EncryptUpdate(ctx, bytes + KamoGCMIVLength, &len, plaintext.bytes, (int)plaintext.length) == 1;
        total = len;
    }
    ok = ok && EVP_EncryptFinal_ex(ctx, bytes + KamoGCMIVLength + total, &len) == 1;
    ok = ok && EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, (int)KamoGCMTagLength,
                                   bytes + KamoGCMIVLength + plaintext.length) == 1;
    EVP_CIPHER_CTX_free(ctx);
    if (!ok) {
        if (error) *error = KamoCryptoError(KamoSecurityErrorCryptoFailure, @"AES-256-GCM encryption failed");
        return nil;
    }
    return out;
}

+ (NSData *)decryptAES256GCM:(NSData *)box key:(NSData *)key aad:(NSData *)aad {
    if (key.length != 32 || box.length < KamoGCMIVLength + KamoGCMTagLength) return nil;
    const unsigned char *bytes = box.bytes;
    size_t cipherLength = box.length - KamoGCMIVLength - KamoGCMTagLength;
    NSMutableData *plain = [NSMutableData dataWithLength:cipherLength];
    // The tag is checked in DecryptFinal; SET_TAG wants a writable buffer.
    unsigned char tag[16];
    memcpy(tag, bytes + KamoGCMIVLength + cipherLength, KamoGCMTagLength);
    unsigned char finalBlock[16];

    EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
    int len = 0;
    BOOL ok = ctx != NULL
        && EVP_DecryptInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL) == 1
        && EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, (int)KamoGCMIVLength, NULL) == 1
        && EVP_DecryptInit_ex(ctx, NULL, NULL, key.bytes, bytes) == 1;
    if (ok && aad.length) {
        ok = EVP_DecryptUpdate(ctx, NULL, &len, aad.bytes, (int)aad.length) == 1;
    }
    if (ok && cipherLength) {
        ok = EVP_DecryptUpdate(ctx, plain.mutableBytes, &len, bytes + KamoGCMIVLength, (int)cipherLength) == 1;
    }
    ok = ok && EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, (int)KamoGCMTagLength, tag) == 1;
    ok = ok && EVP_DecryptFinal_ex(ctx, finalBlock, &len) == 1;
    EVP_CIPHER_CTX_free(ctx);
    return ok ? plain : nil;
}

@end

#pragma mark - KamoEncrypter

@interface KamoEncrypter ()
- (instancetype)initWithKeyMaterial:(NSData *)material NS_DESIGNATED_INITIALIZER;
@end

@implementation KamoEncrypter {
    NSData *_encryptionKey;
    NSData *_signingKey;
}

KAMO_UNAVAILABLE_INIT

static KamoEncrypter *gDefaultEncrypter;
static NSLock *gDefaultEncrypterLock;

+ (void)initialize {
    if (self == [KamoEncrypter class]) {
        gDefaultEncrypterLock = [NSLock new];
    }
}

- (instancetype)initWithKeyMaterial:(NSData *)material {
    if ((self = [super init])) {
        NSData *salt = [@"kamo" dataUsingEncoding:NSUTF8StringEncoding];
        _encryptionKey = [KamoCrypto hkdfSHA256:material salt:salt
                                           info:[@"kamo:encrypt" dataUsingEncoding:NSUTF8StringEncoding]
                                         length:32];
        _signingKey = [KamoCrypto hkdfSHA256:material salt:salt
                                        info:[@"kamo:sign" dataUsingEncoding:NSUTF8StringEncoding]
                                      length:32];
        if (!_encryptionKey || !_signingKey) {
            [NSException raise:NSInternalInconsistencyException format:@"KamoEncrypter: key derivation failed"];
        }
    }
    return self;
}

- (instancetype)initWithAppKey:(NSString *)appKey error:(NSError **)error {
    NSData *material = nil;
    if ([appKey hasPrefix:@"base64:"]) {
        NSString *encoded = [appKey substringFromIndex:7];
        material = KamoDecodeBase64(encoded, NO) ?: KamoDecodeBase64(encoded, YES);
        if (material.length < 16) material = nil;
    } else if (appKey.length >= 32) {
        material = [appKey dataUsingEncoding:NSUTF8StringEncoding];
    }
    if (!material) {
        if (error) {
            *error = KamoCryptoError(KamoSecurityErrorInvalidKey,
                @"APP_KEY is invalid: use \"base64:\" followed by base64 of 32 random bytes "
                @"(kamo key:generate), or a random string of at least 32 characters");
        }
        return nil;
    }
    return [self initWithKeyMaterial:material];
}

+ (instancetype)ephemeralEncrypter {
    return [[self alloc] initWithKeyMaterial:[KamoCrypto randomBytes:32]];
}

+ (instancetype)defaultEncrypter {
    [gDefaultEncrypterLock lock];
    @try {
        if (!gDefaultEncrypter) {
            KamoEnv *env = [KamoEnv sharedEnv];
            NSString *appKey = [env get:@"APP_KEY"];
            if (appKey.length) {
                NSError *error = nil;
                KamoEncrypter *encrypter = [[KamoEncrypter alloc] initWithAppKey:appKey error:&error];
                if (!encrypter) {
                    [NSException raise:NSInternalInconsistencyException format:@"%@", error.localizedDescription];
                }
                gDefaultEncrypter = encrypter;
            } else if (env.production) {
                [NSException raise:NSInternalInconsistencyException
                            format:@"APP_KEY is not set. Sessions, CSRF tokens and encryption need it in "
                                   @"production: run `kamo key:generate` and set APP_KEY in the environment."];
            } else {
                KamoLogWarn(@"APP_KEY is not set: using a temporary key. Sessions and encrypted values "
                            @"will not survive a restart. Run `kamo key:generate` to create one.");
                gDefaultEncrypter = [KamoEncrypter ephemeralEncrypter];
            }
        }
        return gDefaultEncrypter;
    } @finally {
        [gDefaultEncrypterLock unlock];
    }
}

+ (void)setDefaultEncrypter:(KamoEncrypter *)encrypter {
    [gDefaultEncrypterLock lock];
    gDefaultEncrypter = encrypter;
    [gDefaultEncrypterLock unlock];
}

static NSData *KamoPurposeData(NSString *purpose) {
    return [[NSString stringWithFormat:@"kamo:%@", purpose ?: @""] dataUsingEncoding:NSUTF8StringEncoding];
}

- (NSString *)encryptData:(NSData *)data purpose:(NSString *)purpose {
    NSError *error = nil;
    NSData *box = [KamoCrypto encryptAES256GCM:data key:_encryptionKey aad:KamoPurposeData(purpose) error:&error];
    if (!box) {
        [NSException raise:NSInternalInconsistencyException format:@"%@", error.localizedDescription];
    }
    return [@"v1." stringByAppendingString:[KamoCrypto base64URLEncode:box]];
}

- (NSData *)decryptData:(NSString *)token purpose:(NSString *)purpose {
    if (![token isKindOfClass:[NSString class]] || ![token hasPrefix:@"v1."]) return nil;
    NSData *box = [KamoCrypto base64URLDecode:[token substringFromIndex:3]];
    if (!box) return nil;
    return [KamoCrypto decryptAES256GCM:box key:_encryptionKey aad:KamoPurposeData(purpose)];
}

- (NSString *)encryptString:(NSString *)string purpose:(NSString *)purpose {
    return [self encryptData:[string dataUsingEncoding:NSUTF8StringEncoding] purpose:purpose];
}

- (NSString *)decryptString:(NSString *)token purpose:(NSString *)purpose {
    NSData *data = [self decryptData:token purpose:purpose];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

- (NSData *)macForData:(NSData *)data purpose:(NSString *)purpose {
    NSMutableData *input = [KamoPurposeData(purpose) mutableCopy];
    [input appendBytes:"\0" length:1];
    [input appendData:data];
    return [KamoCrypto hmacSHA256:input key:_signingKey];
}

- (NSString *)sign:(NSString *)value purpose:(NSString *)purpose {
    NSString *encoded = [KamoCrypto base64URLEncode:[value dataUsingEncoding:NSUTF8StringEncoding]];
    NSData *mac = [self macForData:[encoded dataUsingEncoding:NSUTF8StringEncoding] purpose:purpose];
    return [NSString stringWithFormat:@"%@.%@", encoded, [KamoCrypto base64URLEncode:mac]];
}

- (NSString *)unsign:(NSString *)signedValue purpose:(NSString *)purpose {
    if (![signedValue isKindOfClass:[NSString class]]) return nil;
    NSRange dot = [signedValue rangeOfString:@"." options:NSBackwardsSearch];
    if (dot.location == NSNotFound) return nil;
    NSString *encoded = [signedValue substringToIndex:dot.location];
    NSData *mac = [KamoCrypto base64URLDecode:[signedValue substringFromIndex:NSMaxRange(dot)]];
    NSData *expected = [self macForData:[encoded dataUsingEncoding:NSUTF8StringEncoding] purpose:purpose];
    if (![KamoCrypto constantTimeEqual:mac to:expected]) return nil;
    NSData *raw = [KamoCrypto base64URLDecode:encoded];
    return raw ? [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding] : nil;
}

@end

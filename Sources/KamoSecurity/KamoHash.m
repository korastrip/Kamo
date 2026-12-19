#import "KamoHash.h"
#import "KamoCrypto.h"
#import <KamoCore/KamoEnv.h>
#import <KamoCore/KamoLogger.h>

#include <openssl/evp.h>

const NSUInteger KamoHashDefaultIterations = 600000;

static NSString *const KamoHashIdentifier = @"pbkdf2-sha256";
static const NSUInteger KamoHashSaltLength = 16;
static const NSUInteger KamoHashKeyLength = 32;
// A tampered hash must not be able to pin a CPU for minutes.
const NSUInteger KamoHashMaxIterations = 10000000;

static NSUInteger KamoClampIterations(NSUInteger iterations) {
    return MIN(MAX(iterations, (NSUInteger)1), KamoHashMaxIterations);
}

@implementation KamoHash {
    NSUInteger _iterations;
}

+ (instancetype)sharedHasher {
    static KamoHash *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSInteger iterations = [[KamoEnv sharedEnv] integer:@"HASH_ITERATIONS"
                                                    default:(NSInteger)KamoHashDefaultIterations];
        if (iterations > (NSInteger)KamoHashMaxIterations) {
            KamoLogWarn(@"HASH_ITERATIONS=%ld is above the maximum; using %lu", (long)iterations,
                        (unsigned long)KamoHashMaxIterations);
        }
        shared = [[KamoHash alloc] initWithIterations:iterations > 0 ? (NSUInteger)iterations
                                                                     : KamoHashDefaultIterations];
    });
    return shared;
}

- (instancetype)init {
    return [self initWithIterations:KamoHashDefaultIterations];
}

- (instancetype)initWithIterations:(NSUInteger)iterations {
    if ((self = [super init])) {
        _iterations = KamoClampIterations(iterations);
    }
    return self;
}

- (NSUInteger)iterations {
    @synchronized(self) { return _iterations; }
}

- (void)setIterations:(NSUInteger)iterations {
    @synchronized(self) { _iterations = KamoClampIterations(iterations); }
}

static NSData *KamoPBKDF2(NSString *password, NSData *salt, NSUInteger iterations, NSUInteger length) {
    NSData *pass = [password dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
    NSMutableData *out = [NSMutableData dataWithLength:length];
    if (PKCS5_PBKDF2_HMAC(pass.length ? pass.bytes : "", (int)pass.length,
                          salt.bytes, (int)salt.length, (int)iterations, EVP_sha256(),
                          (int)length, out.mutableBytes) != 1) {
        [NSException raise:NSInternalInconsistencyException format:@"KamoHash: PBKDF2 failed"];
    }
    return out;
}

- (NSString *)hash:(NSString *)password {
    NSUInteger iterations = self.iterations;
    NSData *salt = [KamoCrypto randomBytes:KamoHashSaltLength];
    NSData *key = KamoPBKDF2(password ?: @"", salt, iterations, KamoHashKeyLength);
    return [NSString stringWithFormat:@"$%@$i=%lu$%@$%@", KamoHashIdentifier, (unsigned long)iterations,
            [KamoCrypto base64URLEncode:salt], [KamoCrypto base64URLEncode:key]];
}

// Parses "$pbkdf2-sha256$i=N$salt$hash". NO for anything else.
static BOOL KamoParseHash(NSString *hash, NSUInteger *iterations, NSData **salt, NSData **key) {
    if (![hash isKindOfClass:[NSString class]]) return NO;
    NSArray<NSString *> *parts = [hash componentsSeparatedByString:@"$"];
    if (parts.count != 5 || parts[0].length != 0 || ![parts[1] isEqualToString:KamoHashIdentifier]) return NO;
    NSString *param = parts[2];
    if (![param hasPrefix:@"i="] || param.length < 3 || param.length > 12) return NO;
    NSString *digits = [param substringFromIndex:2];
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    if ([digits rangeOfCharacterFromSet:nonDigits].location != NSNotFound) return NO;
    long long count = digits.longLongValue;
    if (count < 1 || count > (long long)KamoHashMaxIterations) return NO;
    NSData *s = [KamoCrypto base64URLDecode:parts[3]];
    NSData *k = [KamoCrypto base64URLDecode:parts[4]];
    if (s.length < 4 || k.length < 16 || k.length > 64) return NO;
    *iterations = (NSUInteger)count;
    *salt = s;
    *key = k;
    return YES;
}

- (BOOL)verify:(NSString *)password againstHash:(NSString *)hash {
    NSUInteger iterations = 0;
    NSData *salt = nil, *key = nil;
    if (![password isKindOfClass:[NSString class]] || !KamoParseHash(hash, &iterations, &salt, &key)) {
        return NO;
    }
    NSData *computed = KamoPBKDF2(password, salt, iterations, key.length);
    return [KamoCrypto constantTimeEqual:computed to:key];
}

- (BOOL)needsRehash:(NSString *)hash {
    NSUInteger iterations = 0;
    NSData *salt = nil, *key = nil;
    if (!KamoParseHash(hash, &iterations, &salt, &key)) return YES;
    return iterations != self.iterations || salt.length != KamoHashSaltLength || key.length != KamoHashKeyLength;
}

@end

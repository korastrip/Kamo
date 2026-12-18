// Helpers shared by the KamoSecurity suites: a cookie jar that replays
// Set-Cookie headers like a browser, and a tiny in-memory user provider.
#import <KamoSecurity/KamoSecurity.h>
#import "KamoTest.h"

NS_ASSUME_NONNULL_BEGIN

@interface KSCookieJar : NSObject
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString *, NSString *> *cookies;
/// Applies the response's cookies (expired ones are removed).
- (void)storeFrom:(KamoResponse *)response;
- (nullable NSString *)cookieHeader;
@end

/// Sends a request through `app`, with the jar's cookies, and stores the new ones.
KamoResponse *KSSend(KamoApplication *app, KSCookieJar *_Nullable jar, NSString *method, NSString *target,
                     NSDictionary<NSString *, NSString *> *_Nullable headers, NSString *_Nullable formBody);

/// The Set-Cookie for `name` in a response, or nil.
KamoCookie *_Nullable KSResponseCookie(KamoResponse *response, NSString *name);
NSString *KSBody(KamoResponse *response);

/// Session config using a fresh ephemeral key and the given store (nil = cookie).
KamoSessionConfig *KSSessionConfig(id<KamoSessionStore> _Nullable store);

@interface KSUser : NSObject <KamoAuthenticatable>
@property (nonatomic, strong) NSNumber *uid;
@property (nonatomic, copy) NSString *email;
@property (nonatomic, copy, nullable) NSString *hash_;
@end

/// Users and tokens in dictionaries, protected by a lock.
@interface KSUserStore : NSObject <KamoUserProvider>
- (KSUser *)addUserWithEmail:(NSString *)email password:(NSString *)password hasher:(KamoHash *)hasher;
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString *, KamoAccessToken *> *tokens;
@property (nonatomic) NSUInteger rehashCount;
@end

/// Hasher with a low cost for tests.
KamoHash *KSFastHasher(void);

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>
#import <KamoCore/KamoCore.h>
#import <KamoSecurity/KamoHash.h>

NS_ASSUME_NONNULL_BEGIN

/// A user that can log in. ORM models adopt it (often in a category).
@protocol KamoAuthenticatable <NSObject>
/// Primary key stored in the session. Must be an NSString or NSNumber.
- (id)identifier;
/// A KamoHash string, or nil for users that cannot log in with a password.
- (nullable NSString *)passwordHash;
@end

/// An opaque API token. Only its SHA-256 hash is stored; the plain value is
/// available once, on the object returned by -createAccessTokenForUser:...
@interface KamoAccessToken : NSObject
- (instancetype)initWithHash:(NSString *)tokenHash
              userIdentifier:(id)userIdentifier
                        name:(nullable NSString *)name
                   expiresAt:(nullable NSDate *)expiresAt NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// "kamo_" + 43 base64url chars. nil except right after creation.
@property (nonatomic, copy, readonly, nullable) NSString *value;
/// Lowercase hex SHA-256 of the value: the only thing to persist.
@property (nonatomic, copy, readonly) NSString *tokenHash;
@property (nonatomic, strong, readonly) id userIdentifier;
@property (nonatomic, copy, readonly, nullable) NSString *name;
@property (nonatomic, strong, readonly, nullable) NSDate *expiresAt;
@property (nonatomic, readonly, getter=isExpired) BOOL expired;

/// The hash a token value is stored under.
+ (NSString *)hashForTokenValue:(NSString *)value;
@end

/// Where users (and their access tokens) come from. Shared between requests:
/// must be thread-safe.
@protocol KamoUserProvider <NSObject>
- (nullable id<KamoAuthenticatable>)findUserById:(id)identifier;
/// Lookup by login name (email, username...).
- (nullable id<KamoAuthenticatable>)findUserByUID:(NSString *)uid;
@optional
/// Needed for bearer tokens. Return the stored token, expired or not (KamoAuth
/// rejects and deletes expired ones).
- (nullable KamoAccessToken *)findAccessTokenByHash:(NSString *)tokenHash;
- (BOOL)saveAccessToken:(KamoAccessToken *)token error:(NSError **)error;
- (void)deleteAccessTokenWithHash:(NSString *)tokenHash;
/// Called after a successful login when the stored hash uses old parameters.
- (void)updatePasswordHash:(NSString *)passwordHash forUser:(id<KamoAuthenticatable>)user;
@end

/// A KamoUserProvider made of blocks, to wire any model layer in a few lines:
///     KamoBlockUserProvider *users = [KamoBlockUserProvider
///         providerWithFindById:^id(id uid) { return [User find:uid]; }
///                    findByUID:^id(NSString *email) { return [User findBy:@"email" value:email]; }];
@interface KamoBlockUserProvider : NSObject <KamoUserProvider>
+ (instancetype)providerWithFindById:(id<KamoAuthenticatable> _Nullable (^)(id identifier))findById
                           findByUID:(id<KamoAuthenticatable> _Nullable (^)(NSString *uid))findByUID;
@property (nonatomic, copy, nullable) KamoAccessToken *_Nullable (^findAccessToken)(NSString *tokenHash);
@property (nonatomic, copy, nullable) BOOL (^saveAccessToken)(KamoAccessToken *token);
@property (nonatomic, copy, nullable) void (^deleteAccessToken)(NSString *tokenHash);
@property (nonatomic, copy, nullable) void (^updatePasswordHash)(id<KamoAuthenticatable> user, NSString *passwordHash);
@end

extern NSString *const KamoAuthGuardSession;   // @"session"
extern NSString *const KamoAuthGuardToken;     // @"token"

/// Per-request authentication state (ctx.auth), set by KamoAuthMiddleware.
///
/// A request with "Authorization: Bearer <token>" is authenticated by the
/// token guard only (it never falls back to the session cookie); otherwise
/// the session guard reads the user id stored in ctx.session.
@interface KamoAuth : NSObject

- (instancetype)initWithContext:(KamoContext *)ctx
                       provider:(id<KamoUserProvider>)provider
                         hasher:(KamoHash *)hasher NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, weak, readonly, nullable) KamoContext *context;
@property (nonatomic, strong, readonly) id<KamoUserProvider> provider;
@property (nonatomic, strong, readonly) KamoHash *hasher;
/// Session key holding the user id (default "auth_user_id").
@property (nonatomic, copy) NSString *sessionKey;
/// Enabled guards (default both).
@property (nonatomic, copy) NSArray<NSString *> *guards;

/// Runs the guards once (cached) and returns the user, or nil.
- (nullable id<KamoAuthenticatable>)check;
/// Same as -check.
@property (nonatomic, strong, readonly, nullable) id<KamoAuthenticatable> user;
@property (nonatomic, readonly, getter=isAuthenticated) BOOL authenticated;
/// KamoAuthGuardSession or KamoAuthGuardToken once authenticated.
@property (nonatomic, copy, readonly, nullable) NSString *guard;
/// The token used by the current request (token guard only).
@property (nonatomic, strong, readonly, nullable) KamoAccessToken *currentAccessToken;

/// Logs `user` in on the session guard: regenerates the session id and the
/// CSRF token (session fixation) and stores the user id. Raises if sessions
/// are not enabled.
- (void)login:(id<KamoAuthenticatable>)user;
/// Forgets the user and regenerates the session id and the CSRF token.
- (void)logout;
/// Finds the user by uid, verifies the password (constant time, and the same
/// cost when the user does not exist) and logs in. nil on bad credentials.
/// Upgrades outdated hashes through -updatePasswordHash:forUser:.
- (nullable id<KamoAuthenticatable>)attemptWithUID:(NSString *)uid password:(NSString *)password;
/// Like -attemptWithUID:password: without logging in.
- (nullable id<KamoAuthenticatable>)verifyCredentialsWithUID:(NSString *)uid password:(NSString *)password;

/// Creates and saves a token for `user`. `lifetime` <= 0 means no expiry.
/// Read the plain value from the result once and hand it to the client.
- (nullable KamoAccessToken *)createAccessTokenForUser:(id<KamoAuthenticatable>)user
                                                  name:(nullable NSString *)name
                                              lifetime:(NSTimeInterval)lifetime
                                                 error:(NSError **)error;
/// Deletes the token that authenticated this request.
- (void)revokeCurrentAccessToken;

/// URL saved by KamoRequireAuthMiddleware before redirecting to the login
/// page (GET requests only), removed from the session. `fallback` if none.
- (NSString *)pullIntendedURL:(NSString *)fallback;

@end

NS_ASSUME_NONNULL_END

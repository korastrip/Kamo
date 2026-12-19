#import "KamoAuth.h"
#import "KamoSecurityPrivate.h"
#import "KamoCrypto.h"
#import "KamoSession.h"
#import "KamoCSRFMiddleware.h"

NSString *const KamoAuthGuardSession = @"session";
NSString *const KamoAuthGuardToken = @"token";

static NSString *const KamoAuthIntendedURLKey = @"auth_intended_url";

#pragma mark - KamoAccessToken

@interface KamoAccessToken ()
@property (nonatomic, copy, readwrite, nullable) NSString *value;
@end

@implementation KamoAccessToken

KAMO_UNAVAILABLE_INIT

- (instancetype)initWithHash:(NSString *)tokenHash userIdentifier:(id)userIdentifier
                        name:(NSString *)name expiresAt:(NSDate *)expiresAt {
    if ((self = [super init])) {
        _tokenHash = [tokenHash copy];
        _userIdentifier = userIdentifier;
        _name = [name copy];
        _expiresAt = expiresAt;
    }
    return self;
}

+ (NSString *)hashForTokenValue:(NSString *)value {
    return [KamoCrypto sha256Hex:value ?: @""];
}

- (BOOL)isExpired {
    return _expiresAt != nil && [_expiresAt timeIntervalSinceNow] <= 0;
}

- (NSString *)description {
    // Never print the plain value.
    return [NSString stringWithFormat:@"<KamoAccessToken %@ user=%@ name=%@>",
            [_tokenHash substringToIndex:MIN((NSUInteger)8, _tokenHash.length)], _userIdentifier, _name];
}

@end

#pragma mark - KamoBlockUserProvider

@implementation KamoBlockUserProvider {
    id<KamoAuthenticatable> _Nullable (^_findById)(id);
    id<KamoAuthenticatable> _Nullable (^_findByUID)(NSString *);
}

+ (instancetype)providerWithFindById:(id<KamoAuthenticatable> _Nullable (^)(id))findById
                           findByUID:(id<KamoAuthenticatable> _Nullable (^)(NSString *))findByUID {
    KamoBlockUserProvider *provider = [self new];
    provider->_findById = [findById copy];
    provider->_findByUID = [findByUID copy];
    return provider;
}

- (id<KamoAuthenticatable>)findUserById:(id)identifier {
    return _findById ? _findById(identifier) : nil;
}

- (id<KamoAuthenticatable>)findUserByUID:(NSString *)uid {
    return _findByUID ? _findByUID(uid) : nil;
}

- (KamoAccessToken *)findAccessTokenByHash:(NSString *)tokenHash {
    return _findAccessToken ? _findAccessToken(tokenHash) : nil;
}

- (BOOL)saveAccessToken:(KamoAccessToken *)token error:(NSError **)error {
    if (_saveAccessToken && _saveAccessToken(token)) return YES;
    if (error) {
        *error = [NSError errorWithDomain:KamoSecurityErrorDomain code:KamoSecurityErrorMissingProvider
                                 userInfo:@{NSLocalizedDescriptionKey: _saveAccessToken
                                            ? @"the provider failed to save the access token"
                                            : @"KamoBlockUserProvider.saveAccessToken is not set"}];
    }
    return NO;
}

- (void)deleteAccessTokenWithHash:(NSString *)tokenHash {
    if (_deleteAccessToken) _deleteAccessToken(tokenHash);
}

- (void)updatePasswordHash:(NSString *)passwordHash forUser:(id<KamoAuthenticatable>)user {
    if (_updatePasswordHash) _updatePasswordHash(user, passwordHash);
}

@end

#pragma mark - KamoAuth

@implementation KamoAuth {
    BOOL _checked;
}

KAMO_UNAVAILABLE_INIT

@synthesize user = _user;

- (instancetype)initWithContext:(KamoContext *)ctx provider:(id<KamoUserProvider>)provider hasher:(KamoHash *)hasher {
    if ((self = [super init])) {
        _context = ctx;
        _provider = provider;
        _hasher = hasher;
        _sessionKey = @"auth_user_id";
        _guards = @[KamoAuthGuardSession, KamoAuthGuardToken];
    }
    return self;
}

static NSString *KamoBearerToken(KamoRequest *request, BOOL *present) {
    NSString *header = [request header:@"Authorization"];
    *present = NO;
    if (header.length < 7 || [header rangeOfString:@"Bearer " options:NSCaseInsensitiveSearch | NSAnchoredSearch].location == NSNotFound) {
        return nil;
    }
    *present = YES;
    NSString *token = [[header substringFromIndex:7] stringByTrimmingCharactersInSet:
                       [NSCharacterSet whitespaceCharacterSet]];
    return token.length ? token : nil;
}

- (void)setUser:(id<KamoAuthenticatable>)user guard:(NSString *)guard {
    _user = user;
    _guard = user ? [guard copy] : nil;
    _checked = YES;
    KamoContext *ctx = _context;
    if (user) {
        ctx.locals[@"user"] = user;
    } else {
        [ctx.locals removeObjectForKey:@"user"];
    }
}

- (id<KamoAuthenticatable>)check {
    if (_checked) return _user;
    _checked = YES;
    KamoContext *ctx = _context;
    if (!ctx) return nil;

    BOOL bearer = NO;
    NSString *token = KamoBearerToken(ctx.request, &bearer);
    if (bearer) {
        // An Authorization header selects the token guard exclusively.
        if ([_guards containsObject:KamoAuthGuardToken] && token) {
            [self authenticateWithToken:token];
        }
        return _user;
    }
    if ([_guards containsObject:KamoAuthGuardSession] && ctx.session) {
        id identifier = [ctx.session get:_sessionKey];
        if (identifier) {
            id<KamoAuthenticatable> user = [_provider findUserById:identifier];
            if (user) {
                [self setUser:user guard:KamoAuthGuardSession];
            } else {
                // The user was deleted: forget the stale id.
                [ctx.session remove:_sessionKey];
            }
        }
    }
    return _user;
}

- (void)authenticateWithToken:(NSString *)value {
    if (![_provider respondsToSelector:@selector(findAccessTokenByHash:)]) return;
    NSString *hash = [KamoAccessToken hashForTokenValue:value];
    KamoAccessToken *token = [_provider findAccessTokenByHash:hash];
    // Defence in depth: the provider looked it up by hash, check it matches.
    if (!token || ![KamoCrypto constantTimeEqualStrings:token.tokenHash to:hash]) return;
    if (token.expired) {
        if ([_provider respondsToSelector:@selector(deleteAccessTokenWithHash:)]) {
            [_provider deleteAccessTokenWithHash:hash];
        }
        return;
    }
    id<KamoAuthenticatable> user = [_provider findUserById:token.userIdentifier];
    if (user) {
        _currentAccessToken = token;
        [self setUser:user guard:KamoAuthGuardToken];
    }
}

- (id<KamoAuthenticatable>)user {
    return [self check];
}

- (BOOL)isAuthenticated {
    return [self check] != nil;
}

- (void)login:(id<KamoAuthenticatable>)user {
    KamoSession *session = _context.session;
    if (!session) {
        [NSException raise:NSInternalInconsistencyException
                    format:@"KamoAuth login: needs sessions: register KamoSessionMiddleware before KamoAuthMiddleware"];
    }
    id identifier = [user identifier];
    if (![identifier isKindOfClass:[NSString class]] && ![identifier isKindOfClass:[NSNumber class]]) {
        [NSException raise:NSInvalidArgumentException
                    format:@"KamoAuthenticatable -identifier must be an NSString or NSNumber"];
    }
    [session regenerate];
    KamoCSRFRegenerateToken(_context);
    [session set:_sessionKey value:identifier];
    _currentAccessToken = nil;
    [self setUser:user guard:KamoAuthGuardSession];
}

- (void)logout {
    KamoSession *session = _context.session;
    if (session) {
        [session remove:_sessionKey];
        [session remove:KamoAuthIntendedURLKey];
        [session regenerate];
        KamoCSRFRegenerateToken(_context);
    }
    _currentAccessToken = nil;
    [self setUser:nil guard:nil];
}

- (id<KamoAuthenticatable>)verifyCredentialsWithUID:(NSString *)uid password:(NSString *)password {
    if (![uid isKindOfClass:[NSString class]] || ![password isKindOfClass:[NSString class]]) return nil;
    id<KamoAuthenticatable> user = uid.length ? [_provider findUserByUID:uid] : nil;
    NSString *hash = user ? [user passwordHash] : nil;
    if (!hash) {
        // Same cost whether or not the user exists, so timing does not reveal accounts.
        [_hasher verify:password againstHash:[self dummyHash]];
        return nil;
    }
    if (![_hasher verify:password againstHash:hash]) return nil;
    if ([_hasher needsRehash:hash] && [_provider respondsToSelector:@selector(updatePasswordHash:forUser:)]) {
        [_provider updatePasswordHash:[_hasher hash:password] forUser:user];
    }
    return user;
}

- (NSString *)dummyHash {
    static NSMutableDictionary<NSNumber *, NSString *> *cache;
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableDictionary dictionary];
        lock = [NSLock new];
    });
    NSNumber *key = @(_hasher.iterations);
    [lock lock];
    NSString *hash = cache[key];
    [lock unlock];
    if (!hash) {
        hash = [_hasher hash:[KamoCrypto randomToken]];
        [lock lock];
        cache[key] = hash;
        [lock unlock];
    }
    return hash;
}

- (id<KamoAuthenticatable>)attemptWithUID:(NSString *)uid password:(NSString *)password {
    id<KamoAuthenticatable> user = [self verifyCredentialsWithUID:uid password:password];
    if (user) [self login:user];
    return user;
}

- (KamoAccessToken *)createAccessTokenForUser:(id<KamoAuthenticatable>)user name:(NSString *)name
                                     lifetime:(NSTimeInterval)lifetime error:(NSError **)error {
    if (![_provider respondsToSelector:@selector(saveAccessToken:error:)]) {
        if (error) {
            *error = [NSError errorWithDomain:KamoSecurityErrorDomain code:KamoSecurityErrorMissingProvider
                                     userInfo:@{NSLocalizedDescriptionKey:
                                                @"the user provider does not implement saveAccessToken:error:"}];
        }
        return nil;
    }
    NSString *value = [@"kamo_" stringByAppendingString:[KamoCrypto randomToken]];
    NSDate *expires = lifetime > 0 ? [NSDate dateWithTimeIntervalSinceNow:lifetime] : nil;
    KamoAccessToken *token = [[KamoAccessToken alloc] initWithHash:[KamoAccessToken hashForTokenValue:value]
                                                    userIdentifier:[user identifier]
                                                              name:name
                                                         expiresAt:expires];
    if (![_provider saveAccessToken:token error:error]) return nil;
    token.value = value;
    return token;
}

- (void)revokeCurrentAccessToken {
    KamoAccessToken *token = _currentAccessToken;
    if (!token) return;
    if ([_provider respondsToSelector:@selector(deleteAccessTokenWithHash:)]) {
        [_provider deleteAccessTokenWithHash:token.tokenHash];
    }
    _currentAccessToken = nil;
    [self setUser:nil guard:nil];
}

- (NSString *)pullIntendedURL:(NSString *)fallback {
    id url = [_context.session pull:KamoAuthIntendedURLKey];
    // Only local paths: never redirect to another host ("//evil.com", "/\evil.com").
    if ([url isKindOfClass:[NSString class]] && [url hasPrefix:@"/"] && ![url hasPrefix:@"//"]
        && [url rangeOfString:@"\\"].location == NSNotFound) {
        return url;
    }
    return fallback;
}

@end

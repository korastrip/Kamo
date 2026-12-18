#import "SecurityTestSupport.h"

@implementation KSCookieJar

- (instancetype)init {
    if ((self = [super init])) {
        _cookies = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)storeFrom:(KamoResponse *)response {
    for (KamoCookie *cookie in response.cookies) {
        BOOL expired = (cookie.maxAge && cookie.maxAge.doubleValue <= 0)
            || (cookie.expires && cookie.expires.timeIntervalSinceNow <= 0);
        if (expired) {
            [_cookies removeObjectForKey:cookie.name];
        } else {
            _cookies[cookie.name] = cookie.value;
        }
    }
}

- (NSString *)cookieHeader {
    if (_cookies.count == 0) return nil;
    NSMutableArray *pairs = [NSMutableArray array];
    [_cookies enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) {
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", name, value]];
    }];
    return [pairs componentsJoinedByString:@"; "];
}

@end

KamoResponse *KSSend(KamoApplication *app, KSCookieJar *jar, NSString *method, NSString *target,
                     NSDictionary<NSString *, NSString *> *headers, NSString *formBody) {
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:headers ?: @{}];
    NSString *cookie = [jar cookieHeader];
    if (cookie) all[@"Cookie"] = cookie;
    NSData *body = nil;
    if (formBody) {
        body = [formBody dataUsingEncoding:NSUTF8StringEncoding];
        if (!all[@"Content-Type"]) all[@"Content-Type"] = @"application/x-www-form-urlencoded";
        all[@"Content-Length"] = [NSString stringWithFormat:@"%lu", (unsigned long)body.length];
    }
    KamoRequest *request = [[KamoRequest alloc] initWithMethod:method target:target headers:all body:body];
    KamoResponse *response = [app handleRequest:request];
    [jar storeFrom:response];
    return response;
}

KamoCookie *KSResponseCookie(KamoResponse *response, NSString *name) {
    for (KamoCookie *cookie in response.cookies) {
        if ([cookie.name isEqualToString:name]) return cookie;
    }
    return nil;
}

NSString *KSBody(KamoResponse *response) {
    return response.body ? [[NSString alloc] initWithData:response.body encoding:NSUTF8StringEncoding] : @"";
}

KamoSessionConfig *KSSessionConfig(id<KamoSessionStore> store) {
    KamoSessionConfig *config = [KamoSessionConfig new];
    config.encrypter = [KamoEncrypter ephemeralEncrypter];
    config.store = store;
    return config;
}

KamoHash *KSFastHasher(void) {
    return [[KamoHash alloc] initWithIterations:1000];
}

@implementation KSUser
- (id)identifier { return _uid; }
- (NSString *)passwordHash { return _hash_; }
@end

@implementation KSUserStore {
    NSMutableArray<KSUser *> *_users;
    NSLock *_lock;
}

- (instancetype)init {
    if ((self = [super init])) {
        _users = [NSMutableArray array];
        _tokens = [NSMutableDictionary dictionary];
        _lock = [NSLock new];
    }
    return self;
}

- (KSUser *)addUserWithEmail:(NSString *)email password:(NSString *)password hasher:(KamoHash *)hasher {
    KSUser *user = [KSUser new];
    [_lock lock];
    user.uid = @(_users.count + 1);
    [_lock unlock];
    user.email = email;
    user.hash_ = [hasher hash:password];
    [_lock lock];
    [_users addObject:user];
    [_lock unlock];
    return user;
}

- (id<KamoAuthenticatable>)findUserById:(id)identifier {
    [_lock lock];
    KSUser *found = nil;
    for (KSUser *user in _users) {
        if ([user.uid isEqual:identifier]) found = user;
    }
    [_lock unlock];
    return found;
}

- (id<KamoAuthenticatable>)findUserByUID:(NSString *)uid {
    [_lock lock];
    KSUser *found = nil;
    for (KSUser *user in _users) {
        if ([user.email isEqualToString:uid]) found = user;
    }
    [_lock unlock];
    return found;
}

- (KamoAccessToken *)findAccessTokenByHash:(NSString *)tokenHash {
    [_lock lock];
    KamoAccessToken *token = _tokens[tokenHash];
    [_lock unlock];
    return token;
}

- (BOOL)saveAccessToken:(KamoAccessToken *)token error:(NSError **)error {
    // Store a copy without the plain value, like a database would.
    KamoAccessToken *stored = [[KamoAccessToken alloc] initWithHash:token.tokenHash
                                                     userIdentifier:token.userIdentifier
                                                               name:token.name
                                                          expiresAt:token.expiresAt];
    [_lock lock];
    _tokens[token.tokenHash] = stored;
    [_lock unlock];
    return YES;
}

- (void)deleteAccessTokenWithHash:(NSString *)tokenHash {
    [_lock lock];
    [_tokens removeObjectForKey:tokenHash];
    [_lock unlock];
}

- (void)updatePasswordHash:(NSString *)passwordHash forUser:(id<KamoAuthenticatable>)user {
    ((KSUser *)user).hash_ = passwordHash;
    _rehashCount++;
}

@end

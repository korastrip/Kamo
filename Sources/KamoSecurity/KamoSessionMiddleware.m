#import "KamoSessionMiddleware.h"
#import "KamoSecurityPrivate.h"
#import "KamoSessionInternal.h"

static NSString *const KamoSessionIdPurpose = @"session-id";

@implementation KamoSessionConfig

- (instancetype)init {
    if ((self = [super init])) {
        _driver = @"cookie";
        _maxAge = 7200;
        _cookieName = @"kamo_session";
        _cookiePath = @"/";
        _cookieSameSite = @"Lax";
    }
    return self;
}

+ (instancetype)configWithEnv:(KamoEnv *)env {
    KamoSessionConfig *config = [self new];
    config.driver = [[env get:@"SESSION_DRIVER" default:@"cookie"] lowercaseString];
    NSString *cwd = [NSFileManager defaultManager].currentDirectoryPath;
    config.filePath = [env get:@"SESSION_FILE_PATH"
                       default:[cwd stringByAppendingPathComponent:@"tmp/sessions"]];
    NSInteger maxAge = [env integer:@"SESSION_MAX_AGE" default:7200];
    config.maxAge = maxAge > 0 ? maxAge : 7200;
    config.cookieSecure = [env boolean:@"SESSION_COOKIE_SECURE" default:env.production];
    return config;
}

- (id)copyWithZone:(NSZone *)zone {
    KamoSessionConfig *copy = [[KamoSessionConfig allocWithZone:zone] init];
    copy.driver = _driver;
    copy.store = _store;
    copy.filePath = _filePath;
    copy.encrypter = _encrypter;
    copy.maxAge = _maxAge;
    copy.expireOnClose = _expireOnClose;
    copy.cookieName = _cookieName;
    copy.cookiePath = _cookiePath;
    copy.cookieDomain = _cookieDomain;
    copy.cookieSecure = _cookieSecure;
    copy.cookieSameSite = _cookieSameSite;
    return copy;
}

@end

@implementation KamoSessionMiddleware {
    NSLock *_lock;
    BOOL _cookieBacked;
    // _encrypter and _store, published with an atomic store once set (they
    // never change afterwards), so requests read them without the lock.
    void *_publishedEncrypter;
    void *_publishedStore;
}

@synthesize encrypter = _encrypter;
@synthesize store = _store;

KAMO_UNAVAILABLE_INIT

+ (instancetype)middleware {
    return [[self alloc] initWithConfig:[KamoSessionConfig configWithEnv:[KamoEnv sharedEnv]]];
}

- (instancetype)initWithConfig:(KamoSessionConfig *)config {
    if ((self = [super init])) {
        _config = [config copy];
        _lock = [NSLock new];
        _encrypter = config.encrypter;
        if (config.store) {
            _store = config.store;
        } else if ([config.driver isEqualToString:@"cookie"]) {
            // Needs the encrypter: created on first use (see -store).
        } else if ([config.driver isEqualToString:@"memory"]) {
            _store = [KamoMemorySessionStore new];
        } else if ([config.driver isEqualToString:@"file"]) {
            if (!config.filePath.length) {
                [NSException raise:NSInvalidArgumentException format:@"SESSION_DRIVER=file needs SESSION_FILE_PATH"];
            }
            _store = [[KamoFileSessionStore alloc] initWithDirectory:config.filePath];
        } else {
            [NSException raise:NSInvalidArgumentException
                        format:@"Unknown SESSION_DRIVER \"%@\" (expected cookie, memory or file)", config.driver];
        }
        _cookieBacked = [_store conformsToProtocol:@protocol(KamoCookieBackedSessionStore)];
        if (_encrypter) _publishedEncrypter = (__bridge void *)_encrypter;
        if (_store) _publishedStore = (__bridge void *)_store;
    }
    return self;
}

// The APP_KEY is resolved when the server starts (-prepareToServe:error:) or
// on the first request, not at construction, so app commands that never serve
// HTTP (help, migration:run...) work without it.
- (KamoEncrypter *)encrypter {
    void *published = __atomic_load_n(&_publishedEncrypter, __ATOMIC_ACQUIRE);
    if (published) return (__bridge KamoEncrypter *)published;
    [_lock lock];
    @try {
        if (!_encrypter) _encrypter = [KamoEncrypter defaultEncrypter];
        __atomic_store_n(&_publishedEncrypter, (__bridge void *)_encrypter, __ATOMIC_RELEASE);
        return _encrypter;
    } @finally {
        [_lock unlock];
    }
}

- (id<KamoSessionStore>)store {
    void *published = __atomic_load_n(&_publishedStore, __ATOMIC_ACQUIRE);
    if (published) return (__bridge id<KamoSessionStore>)published;
    [_lock lock];
    BOOL missing = (_store == nil);
    [_lock unlock];
    KamoEncrypter *encrypter = missing ? self.encrypter : nil;
    [_lock lock];
    if (!_store) {
        _store = [[KamoCookieSessionStore alloc] initWithEncrypter:encrypter];
        _cookieBacked = YES;
    }
    __atomic_store_n(&_publishedStore, (__bridge void *)_store, __ATOMIC_RELEASE);
    id<KamoSessionStore> store = _store;
    [_lock unlock];
    return store;
}

// Without a valid APP_KEY in production the server refuses to start, instead
// of answering 500 to every request.
- (BOOL)prepareToServe:(KamoApplication *)application error:(NSError **)error {
    @try {
        (void)self.store;
        (void)self.encrypter;
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:KamoSecurityErrorDomain code:KamoSecurityErrorInvalidKey
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: exception.name}];
        }
        return NO;
    }
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    id<KamoSessionStore> store = self.store;
    KamoEncrypter *encrypter = self.encrypter;
    NSString *raw = [ctx.request cookie:_config.cookieName];
    NSString *sessionId = nil;
    NSDictionary *data = nil;

    if (raw.length) {
        if (_cookieBacked) {
            data = [(id<KamoCookieBackedSessionStore>)store decodeSessionFromCookie:raw sessionId:&sessionId];
        } else {
            sessionId = [encrypter unsign:raw purpose:KamoSessionIdPurpose];
            if (KamoSessionIdIsValid(sessionId)) data = [store readSession:sessionId];
        }
    }
    BOOL isNew = (data == nil);
    // Never adopt an id the server did not issue for live data (fixation).
    if (isNew) sessionId = [KamoCrypto randomToken];

    KamoSession *session = [[KamoSession alloc] initWithId:sessionId data:data isNew:isNew];
    session.request = ctx.request;
    ctx.session = session;

    NSDictionary *flash = session.flashMessages;
    NSDictionary *old = [flash[KamoSessionOldInputKey] isKindOfClass:[NSDictionary class]]
        ? flash[KamoSessionOldInputKey] : @{};
    ctx.locals[@"session"] = session;
    ctx.locals[@"flashMessages"] = flash;
    ctx.locals[@"flash"] = flash;
    ctx.locals[@"old"] = old;

    next();

    [self commitSession:session context:ctx hadCookie:raw.length > 0];
}

- (KamoCookie *)cookieWithValue:(NSString *)value maxAge:(nullable NSNumber *)maxAge {
    KamoCookie *cookie = [KamoCookie cookieWithName:_config.cookieName value:value];
    cookie.path = _config.cookiePath;
    cookie.domain = _config.cookieDomain;
    cookie.httpOnly = YES;
    cookie.secure = _config.cookieSecure;
    cookie.sameSite = _config.cookieSameSite;
    cookie.maxAge = maxAge;
    if (maxAge && maxAge.doubleValue <= 0) cookie.expires = [NSDate dateWithTimeIntervalSince1970:0];
    return cookie;
}

- (void)expireCookie:(KamoContext *)ctx {
    [ctx.response setCookie:[self cookieWithValue:@"" maxAge:@0]];
}

- (void)commitSession:(KamoSession *)session context:(KamoContext *)ctx hadCookie:(BOOL)hadCookie {
    NSString *previous = session.previousSessionId;

    if (session.destroyed) {
        if (!session.isNew && previous) [_store destroySession:previous];
        if (hadCookie) [self expireCookie:ctx];
        return;
    }
    if (previous && !session.isNew) [_store destroySession:previous];

    NSMutableDictionary *data = [[session serializableData] mutableCopy];
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    BOOL stale = !session.isNew && now - session.lastWrittenAt > _config.maxAge / 4;
    BOOL write = session.dirty || stale;
    // An empty brand-new session is not worth a cookie.
    if (session.isNew && data.count == 0) write = NO;

    if (!write) {
        if (session.isNew && hadCookie) [self expireCookie:ctx];
        return;
    }
    if (data.count == 0 && !session.isNew) {
        // Everything was removed: drop the session instead of storing nothing.
        [_store destroySession:session.sessionId];
        [self expireCookie:ctx];
        return;
    }

    data[KamoSessionTimestampKey] = @((long long)now);
    NSError *error = nil;
    NSString *value = nil;
    if (_cookieBacked) {
        id<KamoCookieBackedSessionStore> store = (id<KamoCookieBackedSessionStore>)_store;
        value = [store encodeSession:session.sessionId data:data maxAge:_config.maxAge error:&error];
        // Flashed form input (a long textarea after a validation error) is
        // what usually overflows a cookie: drop it rather than fail the request.
        NSDictionary *flash = data[KamoSessionFlashBagKey];
        if (!value && error.code == KamoSecurityErrorSessionTooLarge && [flash isKindOfClass:[NSDictionary class]]
            && flash[KamoSessionOldInputKey]) {
            NSMutableDictionary *smaller = [flash mutableCopy];
            [smaller removeObjectForKey:KamoSessionOldInputKey];
            data[KamoSessionFlashBagKey] = smaller.count ? smaller : nil;
            KamoLogWarn(@"Session too large for the cookie store: old form input was not flashed (%@)",
                        error.localizedDescription);
            error = nil;
            value = [store encodeSession:session.sessionId data:data maxAge:_config.maxAge error:&error];
        }
    } else if ([_store writeSession:session.sessionId data:data maxAge:_config.maxAge error:&error]) {
        value = [_encrypter sign:session.sessionId purpose:KamoSessionIdPurpose];
    }
    if (!value) {
        [NSException raise:NSInternalInconsistencyException
                    format:@"KamoSession could not be saved: %@", error.localizedDescription ?: @"unknown error"];
    }
    NSNumber *maxAge = _config.expireOnClose ? nil : @((long long)_config.maxAge);
    [ctx.response setCookie:[self cookieWithValue:value maxAge:maxAge]];
}

@end

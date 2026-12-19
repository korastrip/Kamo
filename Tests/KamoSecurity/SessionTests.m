#import "SecurityTestSupport.h"

#include <sys/stat.h>

#pragma mark KamoSession

KAMO_TEST(SessionValuesAndDirtyTracking) {
    KamoSession *s = [[KamoSession alloc] initWithId:[KamoCrypto randomToken] data:@{@"a": @1} isNew:NO];
    KTAssertFalse(s.isDirty);
    KTAssertEqualObjects([s get:@"a"], @1);
    KTAssertEqualObjects([s get:@"missing" default:@"d"], @"d");
    KTAssertTrue([s has:@"a"]);
    [s remove:@"missing"];
    KTAssertFalse(s.isDirty);

    [s set:@"b" value:@{@"nested": @[@"x", [NSNull null]]}];
    KTAssertTrue(s.isDirty);
    KTAssertEqualObjects([s pull:@"a"], @1);
    KTAssertFalse([s has:@"a"]);
    [s set:@"b" value:nil];
    KTAssertFalse([s has:@"b"]);
    KTAssertEqualObjects([s all], @{});
}

KAMO_TEST(SessionRejectsNonJSONValues) {
    KamoSession *s = [KamoSession session];
    KTAssertThrows([s set:@"date" value:[NSDate date]]);
    KTAssertThrows([s set:@"obj" value:[NSObject new]]);
    KTAssertThrows([s flash:@"bad" value:@[[NSDate date]]]);
    KTAssertThrows([s set:@"__flash" value:@"x"]);
    KTAssertFalse(s.isDirty);
}

KAMO_TEST(SessionFlashMovesToNextRequest) {
    KamoSession *first = [KamoSession session];
    [first flash:@"notification" value:@"Saved"];
    KTAssertEqualObjects(first.flashMessages, @{});
    KTAssertEqualObjects(first.pendingFlashMessages, @{@"notification": @"Saved"});

    KamoSession *second = [[KamoSession alloc] initWithId:first.sessionId data:[first serializableData] isNew:NO];
    KTAssertEqualObjects(second.flashMessages[@"notification"], @"Saved");
    KTAssertEqualObjects([second all], @{});
    KTAssertTrue(second.isDirty); // the consumed flash must be removed from storage
    KTAssertNil([second serializableData][@"__flash"]);

    [second reflashOnly:@[@"notification"]];
    KTAssertEqualObjects(second.pendingFlashMessages[@"notification"], @"Saved");
}

KAMO_TEST(SessionReflashExcept) {
    NSDictionary *data = @{@"__flash": @{@"a": @1, @"b": @2}};
    KamoSession *s = [[KamoSession alloc] initWithId:[KamoCrypto randomToken] data:data isNew:NO];
    [s reflashExcept:@[@"a"]];
    KTAssertEqualObjects(s.pendingFlashMessages, @{@"b": @2});
    [s reflash];
    KTAssertEqualObjects(s.pendingFlashMessages, (@{@"a": @1, @"b": @2}));
}

KAMO_TEST(SessionOldInput) {
    KamoSession *s = [KamoSession session];
    s.requestInput = @{@"email": @"a@b.c", @"password": @"secret", @"user": @{@"name": @"Ann"},
                       @"file": [NSObject new]};
    [s flashExcept:@[@"password"]];
    NSDictionary *old = s.pendingFlashMessages[KamoSessionOldInputKey];
    KTAssertEqualObjects(old[@"email"], @"a@b.c");
    KTAssertNil(old[@"password"]);
    KTAssertNil(old[@"file"]);

    KamoSession *next = [[KamoSession alloc] initWithId:s.sessionId data:[s serializableData] isNew:NO];
    KTAssertEqualObjects([next old:@"email"], @"a@b.c");
    KTAssertEqualObjects([next old:@"user.name"], @"Ann");
    KTAssertNil([next old:@"password"]);
    KTAssertNil([next old:@"email.deeper"]);

    [s flashOnly:@[@"email"]];
    KTAssertEqualObjects(s.pendingFlashMessages[KamoSessionOldInputKey], @{@"email": @"a@b.c"});
}

KAMO_TEST(SessionRegenerateAndDestroy) {
    NSString *sid = [KamoCrypto randomToken];
    KamoSession *s = [[KamoSession alloc] initWithId:sid data:@{@"k": @"v"} isNew:NO];
    [s regenerate];
    KTAssertFalse([s.sessionId isEqualToString:sid]);
    KTAssertEqualObjects(s.previousSessionId, sid);
    KTAssertEqualObjects([s get:@"k"], @"v");
    [s regenerate];
    KTAssertEqualObjects(s.previousSessionId, sid);

    [s destroy];
    KTAssertTrue(s.isDestroyed);
    KTAssertEqualObjects([s all], @{});
}

#pragma mark Stores

static void ExerciseServerStore(id<KamoSessionStore> store) {
    NSString *sid = [KamoCrypto randomToken];
    KTAssertNil([store readSession:sid]);
    NSError *error = nil;
    KTAssertTrue(([store writeSession:sid data:@{@"n": @1, @"s": @"é"} maxAge:60 error:&error]));
    KTAssertEqualObjects([store readSession:sid], (@{@"n": @1, @"s": @"é"}));
    KTAssertTrue([store writeSession:sid data:@{@"n": @2} maxAge:60 error:NULL]);
    KTAssertEqualObjects([store readSession:sid][@"n"], @2);
    [store destroySession:sid];
    KTAssertNil([store readSession:sid]);

    NSString *expired = [KamoCrypto randomToken];
    KTAssertTrue([store writeSession:expired data:@{@"n": @1} maxAge:-1 error:NULL]);
    KTAssertNil([store readSession:expired]);
}

KAMO_TEST(MemoryStoreReadWriteExpire) {
    KamoMemorySessionStore *store = [KamoMemorySessionStore new];
    ExerciseServerStore(store);
    [store writeSession:[KamoCrypto randomToken] data:@{} maxAge:-1 error:NULL];
    [store writeSession:[KamoCrypto randomToken] data:@{} maxAge:60 error:NULL];
    KTAssertEqual(store.count, 1);
}

KAMO_TEST(MemoryStoreIsBounded) {
    // Every cookieless visitor gets a session (CSRF token): a flood of them
    // must not grow the process without limit.
    KamoMemorySessionStore *store = [KamoMemorySessionStore new];
    KTAssertEqual(store.maxSessions, 100000);
    store.maxSessions = 10;
    NSString *keep = [KamoCrypto randomToken];
    [store writeSession:keep data:@{@"user": @1} maxAge:3600 error:NULL];
    NSString *last = nil;
    for (int i = 0; i < 200; i++) {
        last = [KamoCrypto randomToken];
        [store writeSession:last data:@{@"i": @(i)} maxAge:60 error:NULL];
        KTAssertTrue(store.count <= 10);
    }
    // The sessions closest to expiring go first.
    KTAssertEqualObjects([store readSession:keep][@"user"], @1);
    KTAssertEqualObjects([store readSession:last][@"i"], @199);
    // Rewriting an existing session never evicts anything.
    [store writeSession:keep data:@{@"user": @2} maxAge:3600 error:NULL];
    KTAssertEqualObjects([store readSession:last][@"i"], @199);
}

KAMO_TEST(MemoryStoreIsThreadSafe) {
    KamoMemorySessionStore *store = [KamoMemorySessionStore new];
    dispatch_apply(200, dispatch_get_global_queue(0, 0), ^(size_t i) {
        NSString *sid = [KamoCrypto randomToken];
        [store writeSession:sid data:@{@"i": @(i)} maxAge:60 error:NULL];
        if (![[store readSession:sid][@"i"] isEqual:@(i)]) KTFail(@"lost write %zu", i);
        if (i % 2) [store destroySession:sid];
    });
    KTAssertEqual(store.count, 100);
}

KAMO_TEST(FileStoreReadWriteExpire) {
    NSString *dir = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"sessions-basic"];
    KamoFileSessionStore *store = [[KamoFileSessionStore alloc] initWithDirectory:dir];
    ExerciseServerStore(store);

    NSString *sid = [KamoCrypto randomToken];
    [store writeSession:sid data:@{@"x": @1} maxAge:60 error:NULL];
    struct stat st;
    NSString *path = [dir stringByAppendingPathComponent:[sid stringByAppendingString:@".json"]];
    KTAssertEqual(stat(path.fileSystemRepresentation, &st), 0);
    KTAssertEqual(st.st_mode & 0777, 0600);
    KTAssertEqual(stat(dir.fileSystemRepresentation, &st), 0);
    KTAssertEqual(st.st_mode & 0777, 0700);

    // Corrupt file: treated as missing, no exception.
    [@"{not json" writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    KTAssertNil([store readSession:sid]);
}

KAMO_TEST(FileStoreRejectsPathTraversal) {
    NSString *dir = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"sessions-traversal"];
    KamoFileSessionStore *store = [[KamoFileSessionStore alloc] initWithDirectory:dir];
    NSError *error = nil;
    KTAssertFalse([store writeSession:@"../../etc/passwd" data:@{} maxAge:60 error:&error]);
    KTAssertNotNil(error);
    KTAssertNil([store readSession:@"../secret"]);
    KTAssertNoThrow([store destroySession:@"../../x"]);
}

KAMO_TEST(FileStorePurgesExpiredSessions) {
    NSString *dir = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"sessions-purge"];
    KamoFileSessionStore *store = [[KamoFileSessionStore alloc] initWithDirectory:dir];
    for (int i = 0; i < 5; i++) [store writeSession:[KamoCrypto randomToken] data:@{} maxAge:-1 error:NULL];
    NSString *live = [KamoCrypto randomToken];
    [store writeSession:live data:@{@"ok": @YES} maxAge:60 error:NULL];
    [store purgeExpiredSessions];
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL];
    KTAssertEqual(files.count, 1);
    KTAssertNotNil([store readSession:live]);
}

KAMO_TEST(CookieStoreEncodeDecode) {
    KamoEncrypter *enc = [KamoEncrypter ephemeralEncrypter];
    KamoCookieSessionStore *store = [[KamoCookieSessionStore alloc] initWithEncrypter:enc];
    NSString *sid = [KamoCrypto randomToken];
    NSString *value = [store encodeSession:sid data:@{@"cart": @[@1, @2]} maxAge:60 error:NULL];
    KTAssertNotNil(value);
    KTAssertTrue([value rangeOfString:@"cart"].location == NSNotFound); // encrypted, not just encoded

    NSString *decodedId = nil;
    KTAssertEqualObjects([store decodeSessionFromCookie:value sessionId:&decodedId], (@{@"cart": @[@1, @2]}));
    KTAssertEqualObjects(decodedId, sid);

    // Tampered, foreign-key and expired cookies are rejected.
    NSString *tampered = [[value substringToIndex:value.length - 2] stringByAppendingString:
                          [value hasSuffix:@"AA"] ? @"BB" : @"AA"];
    KTAssertNil([store decodeSessionFromCookie:tampered sessionId:&decodedId]);
    KamoCookieSessionStore *other = [[KamoCookieSessionStore alloc] initWithEncrypter:[KamoEncrypter ephemeralEncrypter]];
    KTAssertNil([other decodeSessionFromCookie:value sessionId:&decodedId]);
    NSString *expired = [store encodeSession:sid data:@{} maxAge:-10 error:NULL];
    KTAssertNil([store decodeSessionFromCookie:expired sessionId:&decodedId]);
    KTAssertNil([store decodeSessionFromCookie:@"" sessionId:&decodedId]);
    // A value encrypted for another purpose does not decode as a session.
    NSString *foreign = [enc encryptString:@"{\"i\":\"x\",\"e\":99999999999,\"d\":{}}" purpose:@"other"];
    KTAssertNil([store decodeSessionFromCookie:foreign sessionId:&decodedId]);
}

KAMO_TEST(CookieStoreSizeGuard) {
    KamoCookieSessionStore *store = [[KamoCookieSessionStore alloc] initWithEncrypter:[KamoEncrypter ephemeralEncrypter]];
    NSString *big = [@"" stringByPaddingToLength:5000 withString:@"x" startingAtIndex:0];
    NSError *error = nil;
    KTAssertNil([store encodeSession:[KamoCrypto randomToken] data:@{@"big": big} maxAge:60 error:&error]);
    KTAssertEqual(error.code, KamoSecurityErrorSessionTooLarge);
}

#pragma mark Middleware lifecycle

static KamoApplication *SessionApp(KamoSessionConfig *config) {
    KamoApplication *app = [KamoApplication new];
    [app use:[[KamoSessionMiddleware alloc] initWithConfig:config]];
    [app.router get:@"/count" handler:^id(KamoContext *ctx) {
        NSInteger n = [[ctx.session get:@"n" default:@0] integerValue] + 1;
        [ctx.session set:@"n" value:@(n)];
        return [NSString stringWithFormat:@"%ld", (long)n];
    }];
    [app.router get:@"/read" handler:^id(KamoContext *ctx) {
        return [NSString stringWithFormat:@"%@", [ctx.session get:@"n" default:@0]];
    }];
    [app.router post:@"/flash" handler:^id(KamoContext *ctx) {
        [ctx.session flash:@"notification" value:@"Saved"];
        [ctx.session flashExcept:@[@"password"]];
        [ctx.response redirect:@"/show"];
        return nil;
    }];
    [app.router get:@"/show" handler:^id(KamoContext *ctx) {
        NSDictionary *flash = ctx.locals[@"flashMessages"];
        return [NSString stringWithFormat:@"%@|%@|%@", flash[@"notification"] ?: @"-",
                ctx.locals[@"old"][@"email"] ?: @"-", ctx.locals[@"old"][@"password"] ?: @"-"];
    }];
    [app.router get:@"/regenerate" handler:^id(KamoContext *ctx) {
        [ctx.session regenerate];
        return @"ok";
    }];
    [app.router get:@"/destroy" handler:^id(KamoContext *ctx) {
        [ctx.session destroy];
        return @"bye";
    }];
    return app;
}

static void ExerciseLifecycle(KamoSessionConfig *config) {
    KamoApplication *app = SessionApp(config);
    KSCookieJar *jar = [KSCookieJar new];

    KamoResponse *res = KSSend(app, jar, @"GET", @"/read", nil, nil);
    KTAssertEqualObjects(KSBody(res), @"0");
    KTAssertNil(KSResponseCookie(res, @"kamo_session")); // nothing stored, no cookie

    res = KSSend(app, jar, @"GET", @"/count", nil, nil);
    KTAssertEqualObjects(KSBody(res), @"1");
    KamoCookie *cookie = KSResponseCookie(res, @"kamo_session");
    KTAssertNotNil(cookie);
    KTAssertTrue(cookie.httpOnly);
    KTAssertEqualObjects(cookie.sameSite, @"Lax");
    KTAssertEqualObjects(cookie.path, @"/");
    KTAssertEqualObjects(cookie.maxAge, @7200);
    KTAssertContains([cookie headerValue], @"HttpOnly");

    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/count", nil, nil)), @"2");
    res = KSSend(app, jar, @"GET", @"/read", nil, nil);
    KTAssertEqualObjects(KSBody(res), @"2");
    KTAssertNil(KSResponseCookie(res, @"kamo_session")); // unchanged: not rewritten

    // Flash survives exactly one redirect.
    res = KSSend(app, jar, @"POST", @"/flash", nil, @"email=a%40b.c&password=hunter2");
    KTAssertEqual(res.statusCode, 302);
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/show", nil, nil)), @"Saved|a@b.c|-");
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/show", nil, nil)), @"-|-|-");
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/read", nil, nil)), @"2");

    // Regenerate: new cookie value, same data.
    NSString *before = jar.cookies[@"kamo_session"];
    KSSend(app, jar, @"GET", @"/regenerate", nil, nil);
    KTAssertFalse([jar.cookies[@"kamo_session"] isEqualToString:before]);
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/read", nil, nil)), @"2");

    // Destroy: cookie expired, data gone.
    res = KSSend(app, jar, @"GET", @"/destroy", nil, nil);
    KamoCookie *expired = KSResponseCookie(res, @"kamo_session");
    KTAssertNotNil(expired);
    KTAssertEqualObjects(expired.maxAge, @0);
    KTAssertNil(jar.cookies[@"kamo_session"]);
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/read", nil, nil)), @"0");
}

KAMO_TEST(SessionLifecycleWithCookieStore) {
    ExerciseLifecycle(KSSessionConfig(nil));
}

KAMO_TEST(SessionLifecycleWithMemoryStore) {
    ExerciseLifecycle(KSSessionConfig([KamoMemorySessionStore new]));
}

KAMO_TEST(SessionLifecycleWithFileStore) {
    NSString *dir = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"sessions-lifecycle"];
    KamoSessionConfig *config = KSSessionConfig(nil);
    config.driver = @"file";
    config.filePath = dir;
    ExerciseLifecycle(config);
}

KAMO_TEST(SessionOldIdIsDeletedOnRegenerate) {
    KamoMemorySessionStore *store = [KamoMemorySessionStore new];
    KamoApplication *app = SessionApp(KSSessionConfig(store));
    KSCookieJar *jar = [KSCookieJar new];
    KSSend(app, jar, @"GET", @"/count", nil, nil);
    KTAssertEqual(store.count, 1);
    KSSend(app, jar, @"GET", @"/regenerate", nil, nil);
    KTAssertEqual(store.count, 1);
}

KAMO_TEST(SessionIgnoresForgedCookies) {
    KamoMemorySessionStore *store = [KamoMemorySessionStore new];
    KamoSessionConfig *config = KSSessionConfig(store);
    KamoApplication *app = SessionApp(config);

    // A valid id that is not signed with our key must not be adopted.
    NSString *sid = [KamoCrypto randomToken];
    [store writeSession:sid data:@{@"n": @41} maxAge:60 error:NULL];
    KSCookieJar *jar = [KSCookieJar new];
    jar.cookies[@"kamo_session"] = sid;
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/read", nil, nil)), @"0");

    jar.cookies[@"kamo_session"] = [[KamoEncrypter ephemeralEncrypter] sign:sid purpose:@"session-id"];
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/read", nil, nil)), @"0");

    // Correctly signed: accepted.
    jar.cookies[@"kamo_session"] = [config.encrypter sign:sid purpose:@"session-id"];
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/read", nil, nil)), @"41");

    // Garbage in a cookie-store cookie: a fresh session, no crash, stale cookie cleared.
    KamoApplication *cookieApp = SessionApp(KSSessionConfig(nil));
    KSCookieJar *bad = [KSCookieJar new];
    bad.cookies[@"kamo_session"] = @"v1.AAAA";
    KamoResponse *res = KSSend(cookieApp, bad, @"GET", @"/read", nil, nil);
    KTAssertEqual(res.statusCode, 200);
    KTAssertEqualObjects(KSBody(res), @"0");
    KTAssertNil(bad.cookies[@"kamo_session"]);
}

KAMO_TEST(SessionCookieOptions) {
    KamoSessionConfig *config = KSSessionConfig(nil);
    config.cookieSecure = YES;
    config.expireOnClose = YES;
    config.cookieName = @"sid";
    KamoApplication *app = SessionApp(config);
    KamoResponse *res = KSSend(app, [KSCookieJar new], @"GET", @"/count", nil, nil);
    KamoCookie *cookie = KSResponseCookie(res, @"sid");
    KTAssertNotNil(cookie);
    KTAssertTrue(cookie.secure);
    KTAssertNil(cookie.maxAge);
    KTAssertContains([cookie headerValue], @"Secure");
}

KAMO_TEST(SessionTooLargeForCookieFailsLoudly) {
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    [app use:[[KamoSessionMiddleware alloc] initWithConfig:KSSessionConfig(nil)]];
    [app.router get:@"/big" handler:^id(KamoContext *ctx) {
        [ctx.session set:@"big" value:[@"" stringByPaddingToLength:6000 withString:@"x" startingAtIndex:0]];
        return @"ok";
    }];
    KamoResponse *res = KSSend(app, [KSCookieJar new], @"GET", @"/big", nil, nil);
    KTAssertEqual(res.statusCode, 500);
}

KAMO_TEST(SessionMiddlewareRejectsUnknownDriver) {
    KamoSessionConfig *config = KSSessionConfig(nil);
    config.store = nil;
    config.driver = @"redis";
    KTAssertThrows([[KamoSessionMiddleware alloc] initWithConfig:config]);
}

KAMO_TEST(SessionConfigFromEnv) {
    KamoEnv *env = [[KamoEnv alloc] initWithFile:nil];
    [env set:@"SESSION_DRIVER" value:@"Memory"];
    [env set:@"SESSION_MAX_AGE" value:@"60"];
    [env set:@"KAMO_ENV" value:@"production"];
    KamoSessionConfig *config = [KamoSessionConfig configWithEnv:env];
    KTAssertEqualObjects(config.driver, @"memory");
    KTAssertEqual((long)config.maxAge, 60);
    KTAssertTrue(config.cookieSecure);
    KTAssertEqualObjects(config.cookieName, @"kamo_session");
}

KAMO_TEST(SessionConcurrentRequests) {
    KamoMemorySessionStore *store = [KamoMemorySessionStore new];
    KamoApplication *app = SessionApp(KSSessionConfig(store));
    dispatch_apply(32, dispatch_get_global_queue(0, 0), ^(size_t i) {
        KSCookieJar *jar = [KSCookieJar new];
        for (int n = 1; n <= 5; n++) {
            NSString *body = KSBody(KSSend(app, jar, @"GET", @"/count", nil, nil));
            if (body.integerValue != n) KTFail(@"client %zu expected %d got %@", i, n, body);
        }
    });
    KTAssertEqual(store.count, 32);
}

KAMO_TEST(SessionMissingAppKeyInProductionFailsOnFirstRequestOnly) {
    KamoEnv *env = [KamoEnv sharedEnv];
    NSString *savedEnv = [env get:@"KAMO_ENV"], *savedKey = [env get:@"APP_KEY"];
    [env set:@"KAMO_ENV" value:@"production"];
    [env set:@"APP_KEY" value:nil];
    [KamoEncrypter setDefaultEncrypter:nil];
    @try {
        // Booting (and running CLI commands) must not need the key.
        KamoSessionMiddleware *middleware = nil;
        KTAssertNoThrow(middleware = [KamoSessionMiddleware middleware]);
        KamoApplication *app = [KamoApplication new];
        app.debug = NO;
        [app use:middleware];
        [app.router get:@"/" handler:^id(KamoContext *ctx) { return @"x"; }];
        KTAssertEqual(KSSend(app, nil, @"GET", @"/", nil, nil).statusCode, 500);
        KTAssertThrows([KamoEncrypter defaultEncrypter]);
    } @finally {
        [env set:@"KAMO_ENV" value:savedEnv];
        [env set:@"APP_KEY" value:savedKey];
        [KamoEncrypter setDefaultEncrypter:nil];
    }
}

KAMO_TEST(SessionMissingAppKeyInProductionRefusesToServe) {
    KamoEnv *env = [KamoEnv sharedEnv];
    NSString *savedEnv = [env get:@"KAMO_ENV"], *savedKey = [env get:@"APP_KEY"];
    [env set:@"KAMO_ENV" value:@"production"];
    [env set:@"APP_KEY" value:nil];
    [KamoEncrypter setDefaultEncrypter:nil];
    @try {
        KamoApplication *app = [KamoApplication new];
        NSMutableString *errors = [NSMutableString string];
        app.terminal = [KamoTerminal terminalWithOutput:^(NSString *text) {}
                                                  error:^(NSString *text) { [errors appendString:text]; }];
        [app registerMiddleware:[KamoSessionMiddleware middleware] named:@"session"];
        [app.router get:@"/" handler:^id(KamoContext *ctx) { return @"x"; }];

        NSError *error = nil;
        KTAssertFalse([app listenOnHost:@"127.0.0.1" port:0 error:&error]);
        KTAssertContains(error.localizedDescription, @"APP_KEY is not set");
        KTAssertNil(app.server);
        // serve exits non-zero with the reason, without blocking.
        KTAssertEqual(([app runWithArguments:@[@"./app", @"serve", @"--host", @"127.0.0.1", @"--port", @"0"]]), 1);
        KTAssertContains(errors, @"APP_KEY is not set");

        // A valid key: the server starts.
        [env set:@"APP_KEY" value:@"base64:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="];
        KTAssertTrue([app listenOnHost:@"127.0.0.1" port:0 error:&error]);
        [app stop];
    } @finally {
        [env set:@"KAMO_ENV" value:savedEnv];
        [env set:@"APP_KEY" value:savedKey];
        [KamoEncrypter setDefaultEncrypter:nil];
    }
}

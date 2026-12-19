#import "SecurityTestSupport.h"

static NSString *JSONString(KamoResponse *res) { return KSBody(res); }

static KamoApplication *AuthApp(KSUserStore *users, KamoHash *hasher) {
    KamoApplication *app = [KamoApplication new];
    [app use:[[KamoSessionMiddleware alloc] initWithConfig:KSSessionConfig(nil)]];
    KamoAuthMiddleware *auth = [KamoAuthMiddleware middlewareWithProvider:users];
    auth.hasher = hasher;
    [app use:auth];
    [app registerMiddleware:[KamoRequireAuthMiddleware middleware] named:@"auth"];
    [app registerMiddleware:[KamoGuestMiddleware middleware] named:@"guest"];

    [[app.router post:@"/login" handler:^id(KamoContext *ctx) {
        id user = [ctx.auth attemptWithUID:[ctx.request input:@"email"] password:[ctx.request input:@"password"]];
        if (!user) {
            [ctx.response status:422];
            return @"bad credentials";
        }
        [ctx.response redirect:[ctx.auth pullIntendedURL:@"/home"]];
        return nil;
    }] middleware:@[@"guest"]];
    [[app.router get:@"/login" handler:^id(KamoContext *ctx) { return @"login page"; }] middleware:@[@"guest"]];
    [[app.router get:@"/me" handler:^id(KamoContext *ctx) {
        KSUser *user = (KSUser *)ctx.auth.user;
        return [NSString stringWithFormat:@"%@ via %@ locals=%@", user.email, ctx.auth.guard,
                [(KSUser *)ctx.locals[@"user"] email]];
    }] middleware:@[@"auth"]];
    [app.router get:@"/status" handler:^id(KamoContext *ctx) {
        return ctx.auth.isAuthenticated ? @"in" : @"out";
    }];
    [app.router post:@"/logout" handler:^id(KamoContext *ctx) {
        [ctx.auth logout];
        return @"bye";
    }];
    [[app.router post:@"/tokens" handler:^id(KamoContext *ctx) {
        KamoAccessToken *token = [ctx.auth createAccessTokenForUser:ctx.auth.user name:@"cli" lifetime:3600 error:NULL];
        return token.value;
    }] middleware:@[@"auth"]];
    [[app.router delete:@"/tokens/current" handler:^id(KamoContext *ctx) {
        [ctx.auth revokeCurrentAccessToken];
        return @"revoked";
    }] middleware:@[@"auth"]];
    return app;
}

KAMO_TEST(AuthLoginLogoutFlow) {
    KamoHash *hasher = KSFastHasher();
    KSUserStore *users = [KSUserStore new];
    [users addUserWithEmail:@"ann@example.com" password:@"s3cret!" hasher:hasher];
    KamoApplication *app = AuthApp(users, hasher);
    KSCookieJar *jar = [KSCookieJar new];

    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/status", nil, nil)), @"out");

    // Anonymous HTML request: redirected to /login, URL remembered.
    KamoResponse *res = KSSend(app, jar, @"GET", @"/me?tab=1", nil, nil);
    KTAssertEqual(res.statusCode, 302);
    KTAssertEqualObjects([res headerValue:@"Location"], @"/login");

    // Wrong password.
    res = KSSend(app, jar, @"POST", @"/login", nil, @"email=ann%40example.com&password=nope");
    KTAssertEqual(res.statusCode, 422);
    res = KSSend(app, jar, @"POST", @"/login", nil, @"email=bob%40example.com&password=s3cret!");
    KTAssertEqual(res.statusCode, 422);

    NSString *anonymousCookie = jar.cookies[@"kamo_session"];
    res = KSSend(app, jar, @"POST", @"/login", nil, @"email=ann%40example.com&password=s3cret!");
    KTAssertEqual(res.statusCode, 302);
    KTAssertEqualObjects([res headerValue:@"Location"], @"/me?tab=1");
    KTAssertFalse([jar.cookies[@"kamo_session"] isEqualToString:anonymousCookie]);

    res = KSSend(app, jar, @"GET", @"/me", nil, nil);
    KTAssertEqual(res.statusCode, 200);
    KTAssertEqualObjects(KSBody(res), @"ann@example.com via session locals=ann@example.com");

    // Guest-only pages bounce logged-in users.
    res = KSSend(app, jar, @"GET", @"/login", nil, nil);
    KTAssertEqual(res.statusCode, 302);
    KTAssertEqualObjects([res headerValue:@"Location"], @"/");

    KSSend(app, jar, @"POST", @"/logout", nil, nil);
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/status", nil, nil)), @"out");
    KTAssertEqual(KSSend(app, jar, @"GET", @"/me", nil, nil).statusCode, 302);
}

KAMO_TEST(AuthRequireAnswers401ForAPIs) {
    KamoHash *hasher = KSFastHasher();
    KamoApplication *app = AuthApp([KSUserStore new], hasher);
    KamoResponse *res = KSSend(app, nil, @"GET", @"/me", @{@"Accept": @"application/json"}, nil);
    KTAssertEqual(res.statusCode, 401);
    KTAssertContains(JSONString(res), @"Unauthenticated");
    res = KSSend(app, nil, @"GET", @"/me", @{@"Authorization": @"Bearer nope"}, nil);
    KTAssertEqual(res.statusCode, 401);
}

KAMO_TEST(AuthAttemptRehashesOutdatedHashes) {
    KamoHash *weak = [[KamoHash alloc] initWithIterations:500];
    KSUserStore *users = [KSUserStore new];
    KSUser *user = [users addUserWithEmail:@"a@b.c" password:@"pw" hasher:weak];
    KamoHash *current = KSFastHasher();
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:nil
                                                        request:[KamoRequest requestWithMethod:@"POST" target:@"/"]
                                                       response:[KamoResponse new]];
    ctx.session = [KamoSession session];
    KamoAuth *auth = [[KamoAuth alloc] initWithContext:ctx provider:users hasher:current];
    KTAssertNotNil([auth attemptWithUID:@"a@b.c" password:@"pw"]);
    KTAssertEqual(users.rehashCount, 1);
    KTAssertFalse([current needsRehash:user.passwordHash]);
    KTAssertEqualObjects([ctx.session get:@"auth_user_id"], @1);
    KTAssertTrue(auth.isAuthenticated);

    KTAssertNil([auth verifyCredentialsWithUID:@"a@b.c" password:@"wrong"]);
    KTAssertNil([auth verifyCredentialsWithUID:@"" password:@"pw"]);
    KTAssertNil([auth verifyCredentialsWithUID:(NSString *)(id)[NSNull null] password:@"pw"]);
}

KAMO_TEST(AuthLoginWithoutSessionRaises) {
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:nil
                                                        request:[KamoRequest requestWithMethod:@"GET" target:@"/"]
                                                       response:[KamoResponse new]];
    KSUserStore *users = [KSUserStore new];
    KSUser *user = [users addUserWithEmail:@"a@b.c" password:@"pw" hasher:KSFastHasher()];
    KamoAuth *auth = [[KamoAuth alloc] initWithContext:ctx provider:users hasher:KSFastHasher()];
    KTAssertThrows([auth login:user]);
}

KAMO_TEST(AuthDeletedUserIsLoggedOut) {
    KamoHash *hasher = KSFastHasher();
    KSUserStore *users = [KSUserStore new];
    // Session points at a user id that does not exist.
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:nil
                                                        request:[KamoRequest requestWithMethod:@"GET" target:@"/"]
                                                       response:[KamoResponse new]];
    ctx.session = [KamoSession session];
    [ctx.session set:@"auth_user_id" value:@99];
    KamoAuth *auth = [[KamoAuth alloc] initWithContext:ctx provider:users hasher:hasher];
    KTAssertFalse(auth.isAuthenticated);
    KTAssertFalse([ctx.session has:@"auth_user_id"]);
}

KAMO_TEST(AuthBearerTokens) {
    KamoHash *hasher = KSFastHasher();
    KSUserStore *users = [KSUserStore new];
    [users addUserWithEmail:@"ann@example.com" password:@"pw" hasher:hasher];
    KamoApplication *app = AuthApp(users, hasher);
    KSCookieJar *jar = [KSCookieJar new];
    KSSend(app, jar, @"POST", @"/login", nil, @"email=ann%40example.com&password=pw");
    NSString *token = KSBody(KSSend(app, jar, @"POST", @"/tokens", nil, nil));
    KTAssertTrue([token hasPrefix:@"kamo_"]);
    KTAssertEqual(token.length, 48);

    // Only the hash is stored.
    KTAssertEqual(users.tokens.count, 1);
    KTAssertNotNil(users.tokens[[KamoAccessToken hashForTokenValue:token]]);
    KTAssertNil(users.tokens.allValues.firstObject.value);

    NSDictionary *bearer = @{@"Authorization": [@"Bearer " stringByAppendingString:token]};
    KamoResponse *res = KSSend(app, nil, @"GET", @"/me", bearer, nil);
    KTAssertEqual(res.statusCode, 200);
    KTAssertEqualObjects(KSBody(res), @"ann@example.com via token locals=ann@example.com");

    // A bad bearer never falls back to the session cookie.
    res = KSSend(app, jar, @"GET", @"/me", @{@"Authorization": @"Bearer kamo_wrong"}, nil);
    KTAssertEqual(res.statusCode, 401);

    // Revoke.
    KTAssertEqualObjects(KSBody(KSSend(app, nil, @"DELETE", @"/tokens/current", bearer, nil)), @"revoked");
    KTAssertEqual(users.tokens.count, 0);
    KTAssertEqual(KSSend(app, nil, @"GET", @"/me", bearer, nil).statusCode, 401);
}

KAMO_TEST(AuthExpiredTokensAreRejectedAndDeleted) {
    KSUserStore *users = [KSUserStore new];
    [users addUserWithEmail:@"a@b.c" password:@"pw" hasher:KSFastHasher()];
    NSString *value = @"kamo_expired-token-value";
    NSString *hash = [KamoAccessToken hashForTokenValue:value];
    [users saveAccessToken:[[KamoAccessToken alloc] initWithHash:hash userIdentifier:@1 name:nil
                                                      expiresAt:[NSDate dateWithTimeIntervalSinceNow:-1]] error:NULL];
    KamoApplication *app = AuthApp(users, KSFastHasher());
    KamoResponse *res = KSSend(app, nil, @"GET", @"/me",
                               @{@"Authorization": [@"Bearer " stringByAppendingString:value]}, nil);
    KTAssertEqual(res.statusCode, 401);
    KTAssertEqual(users.tokens.count, 0);
}

KAMO_TEST(AuthIntendedURLIsLocalOnly) {
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:nil
                                                        request:[KamoRequest requestWithMethod:@"GET" target:@"/"]
                                                       response:[KamoResponse new]];
    ctx.session = [KamoSession session];
    KamoAuth *auth = [[KamoAuth alloc] initWithContext:ctx provider:[KSUserStore new] hasher:KSFastHasher()];
    for (NSString *bad in @[@"//evil.com/x", @"https://evil.com", @"/\\evil.com"]) {
        [ctx.session set:@"auth_intended_url" value:bad];
        KTAssertEqualObjects([auth pullIntendedURL:@"/home"], @"/home");
    }
    [ctx.session set:@"auth_intended_url" value:@"/posts?page=2"];
    KTAssertEqualObjects([auth pullIntendedURL:@"/home"], @"/posts?page=2");
    KTAssertEqualObjects([auth pullIntendedURL:@"/home"], @"/home");
}

KAMO_TEST(BlockUserProvider) {
    KSUser *ann = [KSUser new];
    ann.uid = @7;
    ann.email = @"ann@example.com";
    KamoBlockUserProvider *provider = [KamoBlockUserProvider
        providerWithFindById:^id<KamoAuthenticatable>(id identifier) {
            return [@7 isEqual:identifier] ? ann : nil;
        }
                   findByUID:^id<KamoAuthenticatable>(NSString *uid) {
            return [uid isEqualToString:ann.email] ? ann : nil;
        }];
    KTAssertTrue([provider findUserById:@7] == ann);
    KTAssertNil([provider findUserById:@8]);
    KTAssertTrue([provider findUserByUID:@"ann@example.com"] == ann);

    // Without token blocks: token creation fails cleanly.
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:nil
                                                        request:[KamoRequest requestWithMethod:@"GET" target:@"/"]
                                                       response:[KamoResponse new]];
    KamoAuth *auth = [[KamoAuth alloc] initWithContext:ctx provider:provider hasher:KSFastHasher()];
    NSError *error = nil;
    KTAssertNil([auth createAccessTokenForUser:ann name:nil lifetime:0 error:&error]);
    KTAssertEqual(error.code, KamoSecurityErrorMissingProvider);

    __block KamoAccessToken *saved = nil;
    provider.saveAccessToken = ^BOOL(KamoAccessToken *token) { saved = token; return YES; };
    provider.findAccessToken = ^KamoAccessToken *(NSString *hash) {
        return [hash isEqualToString:saved.tokenHash] ? saved : nil;
    };
    KamoAccessToken *token = [auth createAccessTokenForUser:ann name:@"ci" lifetime:0 error:&error];
    KTAssertNotNil(token.value);
    KTAssertNil(token.expiresAt);
    KTAssertFalse(token.expired);
    KTAssertEqualObjects(token.userIdentifier, @7);
}

// The example blog's /api setup: CSRF-exempt, so its routes must not accept
// the session cookie, or a cross-site form could post with it.
KAMO_TEST(AuthTokenOnlyRoutesIgnoreTheSessionCookie) {
    KamoHash *hasher = KSFastHasher();
    KSUserStore *users = [KSUserStore new];
    [users addUserWithEmail:@"ann@example.com" password:@"pw" hasher:hasher];
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    [app use:[[KamoSessionMiddleware alloc] initWithConfig:KSSessionConfig(nil)]];
    KamoCSRFMiddleware *csrf = [KamoCSRFMiddleware middleware];
    csrf.exceptPaths = @[@"/api/*"];
    [app use:csrf];
    KamoAuthMiddleware *auth = [KamoAuthMiddleware middlewareWithProvider:users];
    auth.hasher = hasher;
    [app use:auth];
    KamoRequireAuthMiddleware *apiAuth = [KamoRequireAuthMiddleware middleware];
    apiAuth.guards = @[KamoAuthGuardToken];
    [app registerMiddleware:apiAuth named:@"api.auth"];
    [app.router get:@"/form" handler:^id(KamoContext *ctx) { return ctx.locals[@"csrfToken"]; }];
    [app.router post:@"/login" handler:^id(KamoContext *ctx) {
        return [ctx.auth attemptWithUID:@"ann@example.com" password:@"pw"] ? @"in" : @"out";
    }];
    [app.router post:@"/tokens" handler:^id(KamoContext *ctx) {
        return [ctx.auth createAccessTokenForUser:ctx.auth.user name:@"api" lifetime:3600 error:NULL].value;
    }];
    [[app.router post:@"/api/posts" handler:^id(KamoContext *ctx) { return @"created"; }] middleware:@[@"api.auth"]];

    KSCookieJar *jar = [KSCookieJar new];
    NSString *csrfToken = KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil));
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"POST", @"/login", @{@"X-CSRF-Token": csrfToken}, nil)), @"in");
    csrfToken = KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil));
    NSString *token = KSBody(KSSend(app, jar, @"POST", @"/tokens", @{@"X-CSRF-Token": csrfToken}, nil));

    // A cross-site form: the browser sends the cookie, no CSRF token, no bearer.
    KamoResponse *res = KSSend(app, jar, @"POST", @"/api/posts", nil, @"title=pwned");
    KTAssertEqual(res.statusCode, 302);
    KTAssertEqualObjects([res headerValue:@"Location"], @"/login");
    res = KSSend(app, jar, @"POST", @"/api/posts", @{@"Accept": @"application/json"}, @"title=pwned");
    KTAssertEqual(res.statusCode, 401);
    res = KSSend(app, nil, @"POST", @"/api/posts", @{@"Authorization": [@"Bearer " stringByAppendingString:token]}, nil);
    KTAssertEqualObjects(KSBody(res), @"created");
}

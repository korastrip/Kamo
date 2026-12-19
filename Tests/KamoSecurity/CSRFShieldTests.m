#import "SecurityTestSupport.h"

static KamoApplication *CSRFApp(KamoCSRFMiddleware *csrf) {
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    [app use:[[KamoSessionMiddleware alloc] initWithConfig:KSSessionConfig(nil)]];
    [app use:csrf ?: [KamoCSRFMiddleware middleware]];
    [app.router get:@"/form" handler:^id(KamoContext *ctx) {
        return ctx.locals[@"csrfToken"];
    }];
    [app.router get:@"/field" handler:^id(KamoContext *ctx) {
        return [(id<KamoRenderable>)ctx.locals[@"csrfField"] renderHTML];
    }];
    [app.router post:@"/posts" handler:^id(KamoContext *ctx) { return @"created"; }];
    [app.router delete:@"/posts/1" handler:^id(KamoContext *ctx) { return @"deleted"; }];
    [app.router post:@"/webhooks/stripe" handler:^id(KamoContext *ctx) { return @"hook"; }];
    [app.router post:@"/api/things" handler:^id(KamoContext *ctx) { return @"api"; }];
    return app;
}

KAMO_TEST(CSRFAcceptsValidTokens) {
    KamoApplication *app = CSRFApp(nil);
    KSCookieJar *jar = [KSCookieJar new];
    NSString *token = KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil));
    KTAssertEqual(token.length, 43);
    // Stable for the whole session.
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil)), token);

    NSString *form = [NSString stringWithFormat:@"title=Hi&_csrf=%@", token];
    KamoResponse *res = KSSend(app, jar, @"POST", @"/posts", nil, form);
    KTAssertEqual(res.statusCode, 200);
    KTAssertEqualObjects(KSBody(res), @"created");

    res = KSSend(app, jar, @"DELETE", @"/posts/1", @{@"X-CSRF-Token": token}, nil);
    KTAssertEqualObjects(KSBody(res), @"deleted");

    // JSON body field works too.
    NSString *json = [NSString stringWithFormat:@"{\"_csrf\":\"%@\"}", token];
    res = KSSend(app, jar, @"POST", @"/posts", @{@"Content-Type": @"application/json"}, json);
    KTAssertEqual(res.statusCode, 200);
}

KAMO_TEST(CSRFRejectsMissingOrWrongTokens) {
    KamoApplication *app = CSRFApp(nil);
    KSCookieJar *jar = [KSCookieJar new];
    NSString *token = KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil));

    KTAssertEqual(KSSend(app, jar, @"POST", @"/posts", nil, @"title=Hi").statusCode, 403);
    KTAssertEqual(KSSend(app, jar, @"POST", @"/posts", nil, @"_csrf=wrong").statusCode, 403);
    KTAssertEqual(KSSend(app, jar, @"POST", @"/posts", @{@"X-CSRF-Token": [token lowercaseString]}, nil).statusCode, 403);
    KTAssertEqual(KSSend(app, jar, @"DELETE", @"/posts/1", nil, nil).statusCode, 403);
    // Array instead of string: rejected, not crashed.
    KTAssertEqual(KSSend(app, jar, @"POST", @"/posts", nil, @"_csrf[]=a&_csrf[]=b").statusCode, 403);

    // A token from another session does not work (no cookie = no session).
    KTAssertEqual(KSSend(app, [KSCookieJar new], @"POST", @"/posts", @{@"X-CSRF-Token": token}, nil).statusCode, 403);
    KTAssertEqual(KSSend(app, nil, @"POST", @"/posts", nil, nil).statusCode, 403);
}

KAMO_TEST(CSRFSkipsExceptedPathsAndBearerRequests) {
    KamoCSRFMiddleware *csrf = [KamoCSRFMiddleware middleware];
    csrf.exceptPaths = @[@"/webhooks/stripe", @"/api/*"];
    KamoApplication *app = CSRFApp(csrf);
    KTAssertEqualObjects(KSBody(KSSend(app, nil, @"POST", @"/webhooks/stripe", nil, nil)), @"hook");
    KTAssertEqualObjects(KSBody(KSSend(app, nil, @"POST", @"/api/things", nil, nil)), @"api");
    KTAssertEqual(KSSend(app, nil, @"POST", @"/posts", nil, nil).statusCode, 403);
    KamoResponse *res = KSSend(app, nil, @"POST", @"/posts", @{@"Authorization": @"Bearer kamo_x"}, nil);
    KTAssertEqualObjects(KSBody(res), @"created");
    // Basic auth is not a bearer token.
    KTAssertEqual(KSSend(app, nil, @"POST", @"/posts", @{@"Authorization": @"Basic eDp5"}, nil).statusCode, 403);
}

KAMO_TEST(CSRFExceptPathsMatchRoutedSegments) {
    KamoCSRFMiddleware *csrf = [KamoCSRFMiddleware middleware];
    csrf.exceptPaths = @[@"/api/*", @"/hooks/in"];
    KamoApplication *app = CSRFApp(csrf);
    [app.router post:@"/:locale/account/delete" handler:^id(KamoContext *ctx) { return @"deleted"; }];
    [app.router post:@"/hooks/:name" handler:^id(KamoContext *ctx) { return @"hook"; }];
    // The router sees one segment "api/x" (an encoded slash), not /api/...:
    // the exemption must not apply.
    KTAssertEqual(KSSend(app, nil, @"POST", @"/api%2Fx/account/delete", nil, nil).statusCode, 403);
    KTAssertEqual(KSSend(app, nil, @"POST", @"/hooks/in%2F", nil, nil).statusCode, 403);
    // Encoded letters and repeated slashes still match, as they route the same.
    KTAssertEqualObjects(KSBody(KSSend(app, nil, @"POST", @"/%61pi/things", nil, nil)), @"api");
    KTAssertEqualObjects(KSBody(KSSend(app, nil, @"POST", @"//api//things", nil, nil)), @"api");
    KTAssertEqualObjects(KSBody(KSSend(app, nil, @"POST", @"/hooks/in", nil, nil)), @"hook");
}

KAMO_TEST(CSRFFieldRendersHiddenInput) {
    KamoApplication *app = CSRFApp(nil);
    KSCookieJar *jar = [KSCookieJar new];
    NSString *html = KSBody(KSSend(app, jar, @"GET", @"/field", nil, nil));
    NSString *token = KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil));
    KTAssertEqualObjects(html, ([NSString stringWithFormat:@"<input type=\"hidden\" name=\"_csrf\" value=\"%@\">", token]));
    KamoCSRFField *field = [[KamoCSRFField alloc] initWithToken:@"\"><script>"];
    KTAssertEqualObjects([field renderHTML], @"<input type=\"hidden\" name=\"_csrf\" value=\"&quot;&gt;&lt;script&gt;\">");
}

KAMO_TEST(CSRFFieldUsesTheConfiguredFieldName) {
    KamoCSRFMiddleware *csrf = [KamoCSRFMiddleware middleware];
    csrf.fieldName = @"authenticity_token";
    KamoApplication *app = CSRFApp(csrf);
    KSCookieJar *jar = [KSCookieJar new];
    NSString *html = KSBody(KSSend(app, jar, @"GET", @"/field", nil, nil));
    NSString *token = KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil));
    KTAssertEqualObjects(html, ([NSString stringWithFormat:@"<input type=\"hidden\" name=\"authenticity_token\" value=\"%@\">", token]));
    NSString *form = [NSString stringWithFormat:@"authenticity_token=%@", token];
    KTAssertEqual(KSSend(app, jar, @"POST", @"/posts", nil, form).statusCode, 200);
}

KAMO_TEST(CSRFTokenRotatesOnLogin) {
    KamoHash *hasher = KSFastHasher();
    KSUserStore *users = [KSUserStore new];
    [users addUserWithEmail:@"ann@example.com" password:@"pw" hasher:hasher];
    KamoApplication *app = CSRFApp(nil);
    KamoAuthMiddleware *auth = [KamoAuthMiddleware middlewareWithProvider:users];
    auth.hasher = hasher;
    [app use:auth];
    [app.router post:@"/login" handler:^id(KamoContext *ctx) {
        [ctx.auth attemptWithUID:[ctx.request input:@"email"] password:[ctx.request input:@"password"]];
        return ctx.locals[@"csrfToken"];
    }];
    [app.router post:@"/logout" handler:^id(KamoContext *ctx) {
        [ctx.auth logout];
        return [(id<KamoRenderable>)ctx.locals[@"csrfField"] renderHTML];
    }];

    KSCookieJar *jar = [KSCookieJar new];
    NSString *before = KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil));
    NSString *form = [NSString stringWithFormat:@"email=ann%%40example.com&password=pw&_csrf=%@", before];
    KamoResponse *res = KSSend(app, jar, @"POST", @"/login", nil, form);
    KTAssertEqual(res.statusCode, 200);
    NSString *after = KSBody(res);
    KTAssertEqual(after.length, 43);
    KTAssertFalse([after isEqualToString:before]);
    // The page rendered by the login request and the next ones agree on the new token.
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/form", nil, nil)), after);
    KTAssertEqual(KSSend(app, jar, @"POST", @"/posts", @{@"X-CSRF-Token": before}, nil).statusCode, 403);
    KTAssertEqual(KSSend(app, jar, @"POST", @"/posts", @{@"X-CSRF-Token": after}, nil).statusCode, 200);

    NSString *field = KSBody(KSSend(app, jar, @"POST", @"/logout", @{@"X-CSRF-Token": after}, nil));
    KTAssertFalse([field rangeOfString:after].location != NSNotFound);
    KTAssertEqualObjects(KSBody(KSSend(app, jar, @"GET", @"/field", nil, nil)), field);
}

KAMO_TEST(CSRFWithoutSessionIsAConfigurationError) {
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    [app use:[KamoCSRFMiddleware middleware]];
    [app.router get:@"/" handler:^id(KamoContext *ctx) { return @"x"; }];
    KTAssertEqual(KSSend(app, nil, @"GET", @"/", nil, nil).statusCode, 500);
}

KAMO_TEST(ShieldDefaultHeaders) {
    KamoApplication *app = [KamoApplication new];
    [app use:[KamoShieldMiddleware middleware]];
    [app.router get:@"/" handler:^id(KamoContext *ctx) { return @"x"; }];
    [app.router get:@"/embed" handler:^id(KamoContext *ctx) {
        [ctx.response header:@"X-Frame-Options" value:nil];
        return @"x";
    }];
    KamoResponse *res = KSSend(app, nil, @"GET", @"/", nil, nil);
    KTAssertEqualObjects([res headerValue:@"X-Frame-Options"], @"SAMEORIGIN");
    KTAssertEqualObjects([res headerValue:@"X-Content-Type-Options"], @"nosniff");
    KTAssertEqualObjects([res headerValue:@"Referrer-Policy"], @"strict-origin-when-cross-origin");
    KTAssertEqualObjects([res headerValue:@"Cross-Origin-Opener-Policy"], @"same-origin");
    KTAssertNil([res headerValue:@"Strict-Transport-Security"]);
    KTAssertNil([res headerValue:@"Content-Security-Policy"]);
    // Headers also apply to 404s, and handlers can override them.
    KTAssertEqualObjects([KSSend(app, nil, @"GET", @"/missing", nil, nil) headerValue:@"X-Content-Type-Options"], @"nosniff");
    KTAssertNil([KSSend(app, nil, @"GET", @"/embed", nil, nil) headerValue:@"X-Frame-Options"]);
}

KAMO_TEST(ShieldOptionalHeaders) {
    KamoShieldMiddleware *shield = [KamoShieldMiddleware middleware];
    shield.hstsMaxAge = 31536000;
    shield.hstsIncludeSubDomains = YES;
    shield.hstsPreload = YES;
    shield.contentSecurityPolicy = @"default-src 'self'";
    shield.frameOptions = @"DENY";
    shield.referrerPolicy = nil;
    KamoApplication *app = [KamoApplication new];
    [app use:shield];
    [app.router get:@"/" handler:^id(KamoContext *ctx) { return @"x"; }];
    KamoResponse *res = KSSend(app, nil, @"GET", @"/", nil, nil);
    KTAssertEqualObjects([res headerValue:@"Strict-Transport-Security"], @"max-age=31536000; includeSubDomains; preload");
    KTAssertEqualObjects([res headerValue:@"Content-Security-Policy"], @"default-src 'self'");
    KTAssertEqualObjects([res headerValue:@"X-Frame-Options"], @"DENY");
    KTAssertNil([res headerValue:@"Referrer-Policy"]);

    shield.contentSecurityPolicyReportOnly = YES;
    res = KSSend(app, nil, @"GET", @"/", nil, nil);
    KTAssertEqualObjects([res headerValue:@"Content-Security-Policy-Report-Only"], @"default-src 'self'");
    KTAssertNil([res headerValue:@"Content-Security-Policy"]);
}

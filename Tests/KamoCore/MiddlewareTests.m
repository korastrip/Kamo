#import "KamoTest.h"
#import <KamoCore/KamoCore.h>

#include <unistd.h>

static KamoRequest *Req(NSString *method, NSString *target, NSDictionary *headers, NSString *body) {
    return [[KamoRequest alloc] initWithMethod:method
                                        target:target
                                       headers:headers
                                          body:[body dataUsingEncoding:NSUTF8StringEncoding]];
}

static NSString *BodyString(KamoResponse *response) {
    return response.body ? [[NSString alloc] initWithData:response.body encoding:NSUTF8StringEncoding] : @"";
}

/// rootPath with public/{index.html, css/app.css, .env, .well-known/x.txt}
/// and a secret file next to public/.
static NSString *MakeSite(void) {
    static NSString *root;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        root = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"site"];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *public = [root stringByAppendingPathComponent:@"public"];
        [fm createDirectoryAtPath:[public stringByAppendingPathComponent:@"css"] withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:[public stringByAppendingPathComponent:@".well-known"] withIntermediateDirectories:YES attributes:nil error:NULL];
        [fm createDirectoryAtPath:[public stringByAppendingPathComponent:@"empty"] withIntermediateDirectories:YES attributes:nil error:NULL];
        [@"<h1>index</h1>" writeToFile:[public stringByAppendingPathComponent:@"index.html"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"body{}" writeToFile:[public stringByAppendingPathComponent:@"css/app.css"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"SECRET=1" writeToFile:[public stringByAppendingPathComponent:@".env"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"ok" writeToFile:[public stringByAppendingPathComponent:@".well-known/x.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"top secret" writeToFile:[root stringByAppendingPathComponent:@"secret.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        symlink([root stringByAppendingPathComponent:@"secret.txt"].fileSystemRepresentation,
                [public stringByAppendingPathComponent:@"link.txt"].fileSystemRepresentation);
    });
    return root;
}

static KamoApplication *StaticApp(void) {
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    app.rootPath = MakeSite();
    [app use:[KamoStaticFilesMiddleware middlewareForApplication:app]];
    [app.router get:@"/*" handler:^id(KamoContext *ctx) { return @"router"; }];
    [app.router post:@"/css/app.css" handler:^id(KamoContext *ctx) { return @"posted"; }];
    return app;
}

KAMO_TEST(StaticServesFiles) {
    KamoApplication *app = StaticApp();
    KamoResponse *res = [app handleRequest:Req(@"GET", @"/css/app.css", nil, nil)];
    KTAssertEqual(res.statusCode, 200);
    KTAssertNotNil(res.filePath);
    KTAssertTrue([res.filePath hasSuffix:@"public/css/app.css"]);
    KTAssertContains([res headerValue:@"Content-Type"], @"text/css");
    KTAssertNotNil([res headerValue:@"Cache-Control"]);
    KTAssertNotNil([res headerValue:@"ETag"]);
    KTAssertNotNil([res headerValue:@"Last-Modified"]);

    res = [app handleRequest:Req(@"GET", @"/", nil, nil)];
    KTAssertTrue([res.filePath hasSuffix:@"public/index.html"]);

    res = [app handleRequest:Req(@"HEAD", @"/css/app.css", nil, nil)];
    KTAssertNotNil(res.filePath);

    res = [app handleRequest:Req(@"GET", @"/.well-known/x.txt", nil, nil)];
    KTAssertNotNil(res.filePath);
}

KAMO_TEST(StaticFallsThrough) {
    KamoApplication *app = StaticApp();
    for (NSString *target in @[ @"/missing.css", @"/empty", @"/.env", @"/../secret.txt", @"/css/../../secret.txt",
                                @"/%2e%2e/secret.txt", @"/link.txt", @"/css/app.css%00.png" ]) {
        KamoResponse *res = [app handleRequest:Req(@"GET", target, nil, nil)];
        KTAssertNil(res.filePath);
        if (res.filePath) KTFail(@"served %@ for %@", res.filePath, target);
        KTAssertEqualObjects(BodyString(res), @"router");
    }
    KamoResponse *res = [app handleRequest:Req(@"POST", @"/css/app.css", nil, nil)];
    KTAssertEqualObjects(BodyString(res), @"posted");
}

KAMO_TEST(StaticNotModified) {
    KamoApplication *app = StaticApp();
    KamoResponse *first = [app handleRequest:Req(@"GET", @"/css/app.css", nil, nil)];
    NSString *etag = [first headerValue:@"ETag"];
    KamoResponse *second = [app handleRequest:Req(@"GET", @"/css/app.css", @{@"If-None-Match": etag}, nil)];
    KTAssertEqual(second.statusCode, 304);
    KTAssertNil(second.filePath);
    KTAssertEqual(second.body.length, 0);
}

KAMO_TEST(StaticWithExplicitDirectory) {
    KamoStaticFilesMiddleware *middleware = [[KamoStaticFilesMiddleware alloc]
        initWithDirectory:[MakeSite() stringByAppendingPathComponent:@"public"]];
    middleware.cacheControl = @"public, max-age=31536000, immutable";
    KamoApplication *app = [KamoApplication new];
    [app use:middleware];
    KamoResponse *res = [app handleRequest:Req(@"GET", @"/css/app.css", nil, nil)];
    KTAssertEqualObjects([res headerValue:@"Cache-Control"], @"public, max-age=31536000, immutable");
    res = [app handleRequest:Req(@"GET", @"/nothing", nil, nil)];
    KTAssertEqual(res.statusCode, 404);
}

KAMO_TEST(MethodSpoofing) {
    KamoApplication *app = [KamoApplication new];
    [app use:[KamoMethodSpoofingMiddleware new]];
    [app.router delete:@"/posts/:id" handler:^id(KamoContext *ctx) { return @"deleted"; }];
    [app.router put:@"/posts/:id" handler:^id(KamoContext *ctx) { return @"updated"; }];
    [app.router post:@"/posts/:id" handler:^id(KamoContext *ctx) { return @"posted"; }];
    [app.router get:@"/posts/:id" handler:^id(KamoContext *ctx) { return @"shown"; }];
    NSDictionary *form = @{@"Content-Type": @"application/x-www-form-urlencoded"};

    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"POST", @"/posts/1", form, @"_method=DELETE&x=1")]), @"deleted");
    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"POST", @"/posts/1", form, @"_method=put")]), @"updated");
    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"POST", @"/posts/1?_method=DELETE", nil, nil)]), @"deleted");
    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"POST", @"/posts/1", form, @"_method=GET")]), @"posted");
    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"POST", @"/posts/1", form, @"title=x")]), @"posted");
    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"GET", @"/posts/1?_method=DELETE", nil, nil)]), @"shown");
}

KAMO_TEST(CORSPreflightAndSimpleRequests) {
    KamoApplication *app = [KamoApplication new];
    KamoCORSMiddleware *cors = [[KamoCORSMiddleware alloc] initWithAllowedOrigins:@[ @"https://app.example.com" ]];
    cors.allowCredentials = YES;
    cors.exposedHeaders = @[ @"X-Total" ];
    [app use:cors];
    [app.router get:@"/api" handler:^id(KamoContext *ctx) { return @{@"ok": @YES}; }];

    KamoResponse *res = [app handleRequest:Req(@"OPTIONS", @"/api", (@{@"Origin": @"https://app.example.com",
                                                                       @"Access-Control-Request-Method": @"POST",
                                                                       @"Access-Control-Request-Headers": @"content-type"}), nil)];
    KTAssertEqual(res.statusCode, 204);
    KTAssertEqualObjects([res headerValue:@"Access-Control-Allow-Origin"], @"https://app.example.com");
    KTAssertEqualObjects([res headerValue:@"Access-Control-Allow-Credentials"], @"true");
    KTAssertEqualObjects([res headerValue:@"Access-Control-Allow-Headers"], @"content-type");
    KTAssertContains([res headerValue:@"Access-Control-Allow-Methods"], @"POST");
    KTAssertEqualObjects([res headerValue:@"Access-Control-Max-Age"], @"86400");

    res = [app handleRequest:Req(@"GET", @"/api", @{@"Origin": @"https://app.example.com"}, nil)];
    KTAssertEqual(res.statusCode, 200);
    KTAssertEqualObjects([res headerValue:@"Access-Control-Allow-Origin"], @"https://app.example.com");
    KTAssertEqualObjects([res headerValue:@"Vary"], @"Origin");
    KTAssertEqualObjects([res headerValue:@"Access-Control-Expose-Headers"], @"X-Total");

    res = [app handleRequest:Req(@"GET", @"/api", @{@"Origin": @"https://evil.example"}, nil)];
    KTAssertEqual(res.statusCode, 200);
    KTAssertNil([res headerValue:@"Access-Control-Allow-Origin"]);

    KamoApplication *open = [KamoApplication new];
    [open use:[KamoCORSMiddleware new]];
    [open.router get:@"/api" handler:^id(KamoContext *ctx) { return @"x"; }];
    res = [open handleRequest:Req(@"GET", @"/api", @{@"Origin": @"https://any.example"}, nil)];
    KTAssertEqualObjects([res headerValue:@"Access-Control-Allow-Origin"], @"*");
}

KAMO_TEST(RequestLoggerLogsStatusAndDuration) {
    KamoLogger *logger = [KamoLogger sharedLogger];
    KamoLogLevel previous = logger.level;
    NSMutableArray *lines = [NSMutableArray array];
    logger.level = KamoLogLevelInfo;
    logger.outputHandler = ^(KamoLogLevel level, NSString *line) {
        @synchronized(lines) {
            [lines addObject:line];
        }
    };

    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    [app use:[KamoRequestLoggerMiddleware new]];
    [app.router get:@"/ok" handler:^id(KamoContext *ctx) { return @"fine"; }];
    [app.router get:@"/empty" handler:^id(KamoContext *ctx) { return nil; }];
    [app.router get:@"/fail" handler:^id(KamoContext *ctx) { KamoAbort(422, nil); }];
    [app handleRequest:Req(@"GET", @"/ok", nil, nil)];
    [app handleRequest:Req(@"GET", @"/empty", nil, nil)];
    [app handleRequest:Req(@"GET", @"/fail", nil, nil)];
    [app handleRequest:Req(@"GET", @"/missing", nil, nil)];

    logger.outputHandler = nil;
    logger.level = previous;

    KTAssertEqual(lines.count, 4);
    if (lines.count == 4) {
        KTAssertContains(lines[0], @"GET /ok 200 ");
        KTAssertTrue([lines[0] hasSuffix:@"ms"]);
        KTAssertContains(lines[1], @"GET /empty 204 ");
        KTAssertContains(lines[2], @"GET /fail 422 ");
        KTAssertContains(lines[3], @"GET /missing 404 ");
    }
}

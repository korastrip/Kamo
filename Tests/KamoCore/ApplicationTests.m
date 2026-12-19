#import "KamoTest.h"
#import <KamoCore/KamoCore.h>

#pragma mark Helpers

static KamoRequest *Req(NSString *method, NSString *target, NSDictionary *headers) {
    return [[KamoRequest alloc] initWithMethod:method target:target headers:headers body:nil];
}

static KamoRequest *JSONReq(NSString *method, NSString *target) {
    return Req(method, target, @{@"Accept": @"application/json"});
}

static NSString *BodyString(KamoResponse *response) {
    return response.body ? [[NSString alloc] initWithData:response.body encoding:NSUTF8StringEncoding] : @"";
}

static id BodyJSON(KamoResponse *response) {
    return response.body ? [NSJSONSerialization JSONObjectWithData:response.body options:0 error:NULL] : nil;
}

static KamoApplication *TestApp(void) {
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    return app;
}

#pragma mark Test controllers

@interface CoreTestPostsController : KamoController
@end

@implementation CoreTestPostsController
- (id)index:(KamoContext *)ctx {
    return @{@"posts": @[ @"a", @"b" ], @"sameCtx": @(self.ctx == ctx)};
}
- (id)show:(KamoContext *)ctx {
    return [NSString stringWithFormat:@"<p>post %@</p>", [ctx param:@"id"]];
}
- (void)destroy:(KamoContext *)ctx {
    [ctx.response status:202];
    [ctx.response text:@"deleted"];
}
- (id)boom:(KamoContext *)ctx {
    [NSException raise:NSRangeException format:@"secret details"];
    return nil;
}
- (NSInteger)weird:(KamoContext *)ctx {
    return 3;
}
@end

static int gGuardedInstances = 0;

@interface CoreTestGuardedController : KamoController
@property (nonatomic) int counter;
@end

@implementation CoreTestGuardedController
- (instancetype)init {
    if ((self = [super init])) gGuardedInstances++;
    return self;
}
- (BOOL)beforeAction:(NSString *)action context:(KamoContext *)ctx {
    if ([action isEqualToString:@"secret"]) {
        [ctx.response status:401];
        [ctx.response text:@"nope"];
        return NO;
    }
    self.counter = 41;
    return YES;
}
- (id)open:(KamoContext *)ctx {
    self.counter++;
    return [NSString stringWithFormat:@"counter=%d", self.counter];
}
- (id)secret:(KamoContext *)ctx {
    return @"should not run";
}
@end

/// Not a KamoController: plain objects work as controllers too.
@interface CoreTestPlainController : NSObject
@end

@implementation CoreTestPlainController
- (id)hello:(KamoContext *)ctx {
    return @"plain";
}
@end

@interface CoreTestRenderable : NSObject <KamoRenderable>
@end

@implementation CoreTestRenderable
- (NSString *)renderHTML {
    return @"<div>rendered</div>";
}
@end

@interface CoreTestSelfRendering : NSException <KamoSelfRenderingException>
@end

@implementation CoreTestSelfRendering
- (void)renderInContext:(KamoContext *)ctx {
    [ctx.response status:422];
    [ctx.response json:@{@"errors": @[ @"title is required" ]}];
}
@end

@interface CoreTestViewRenderer : NSObject <KamoViewRenderer>
@property (nonatomic, copy) NSDictionary *lastData;
@end

@implementation CoreTestViewRenderer
- (NSString *)renderView:(NSString *)name withData:(NSDictionary *)data error:(NSError **)error {
    self.lastData = data;
    if ([name isEqualToString:@"broken"]) {
        if (error) {
            *error = [NSError errorWithDomain:@"test" code:1 userInfo:@{NSLocalizedDescriptionKey: @"unexpected @end on line 3"}];
        }
        return nil;
    }
    return [NSString stringWithFormat:@"<h1>%@ %@ %@</h1>", data[@"site"], data[@"user"], data[@"title"]];
}
@end

#pragma mark Return values

KAMO_TEST(AppReturnValues) {
    KamoApplication *app = TestApp();
    [app.router get:@"/html" handler:^id(KamoContext *ctx) { return @"<h1>Hi</h1>"; }];
    [app.router get:@"/text" handler:^id(KamoContext *ctx) { return @"plain words"; }];
    [app.router get:@"/dict" handler:^id(KamoContext *ctx) { return @{@"ok": @YES}; }];
    [app.router get:@"/renderable" handler:^id(KamoContext *ctx) { return [CoreTestRenderable new]; }];
    [app.router get:@"/nil" handler:^id(KamoContext *ctx) { return nil; }];
    [app.router get:@"/written" handler:^id(KamoContext *ctx) {
        [[ctx.response status:201] json:@{@"id": @1}];
        return @"ignored";
    }];
    [app.router post:@"/status" handler:^id(KamoContext *ctx) {
        [ctx.response status:201];
        return @{@"created": @YES};
    }];

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/html", nil)];
    KTAssertEqual(res.statusCode, 200);
    KTAssertContains([res headerValue:@"Content-Type"], @"text/html");
    KTAssertEqualObjects(BodyString(res), @"<h1>Hi</h1>");

    res = [app handleRequest:Req(@"GET", @"/text", nil)];
    KTAssertContains([res headerValue:@"Content-Type"], @"text/plain");

    res = [app handleRequest:Req(@"GET", @"/dict", nil)];
    KTAssertContains([res headerValue:@"Content-Type"], @"application/json");
    KTAssertEqualObjects(BodyJSON(res), @{@"ok": @YES});

    res = [app handleRequest:Req(@"GET", @"/renderable", nil)];
    KTAssertEqualObjects(BodyString(res), @"<div>rendered</div>");
    KTAssertContains([res headerValue:@"Content-Type"], @"text/html");

    res = [app handleRequest:Req(@"GET", @"/nil", nil)];
    KTAssertEqual(res.statusCode, 204);

    res = [app handleRequest:Req(@"GET", @"/written", nil)];
    KTAssertEqual(res.statusCode, 201);
    KTAssertEqualObjects(BodyJSON(res), @{@"id": @1});

    res = [app handleRequest:Req(@"POST", @"/status", nil)];
    KTAssertEqual(res.statusCode, 201);
    KTAssertEqualObjects(BodyJSON(res), @{@"created": @YES});
}

KAMO_TEST(AppSetsResponseRequestAndParams) {
    KamoApplication *app = TestApp();
    __block KamoRoute *seen = nil;
    KamoRoute *route = [app.router get:@"/users/:id" handler:^id(KamoContext *ctx) {
        seen = ctx.route;
        KTAssertTrue(ctx.response.request == ctx.request);
        KTAssertTrue(ctx.app != nil);
        return [ctx param:@"id"];
    }];
    KamoRequest *request = Req(@"GET", @"/users/%C3%A9t%C3%A9", nil);
    KamoResponse *res = [app handleRequest:request];
    KTAssertTrue(res.request == request);
    KTAssertTrue(seen == route);
    KTAssertEqualObjects(BodyString(res), @"\u00e9t\u00e9");
}

KAMO_TEST(AppHeadRequestUsesGetRoute) {
    KamoApplication *app = TestApp();
    [app.router get:@"/page" handler:^id(KamoContext *ctx) { return @"<p>page</p>"; }];
    KamoResponse *res = [app handleRequest:Req(@"HEAD", @"/page", nil)];
    KTAssertEqual(res.statusCode, 200);
}

#pragma mark Controllers

KAMO_TEST(AppControllerDispatch) {
    KamoApplication *app = TestApp();
    [app.router resource:@"posts" controller:@"CoreTestPostsController"];
    [app.router get:@"/plain" action:@"CoreTestPlainController#hello"];

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/posts", nil)];
    KTAssertEqualObjects(BodyJSON(res), (@{@"posts": @[ @"a", @"b" ], @"sameCtx": @YES}));

    res = [app handleRequest:Req(@"GET", @"/posts/7", nil)];
    KTAssertEqualObjects(BodyString(res), @"<p>post 7</p>");

    res = [app handleRequest:Req(@"DELETE", @"/posts/7", nil)];
    KTAssertEqual(res.statusCode, 202);
    KTAssertEqualObjects(BodyString(res), @"deleted");

    res = [app handleRequest:Req(@"GET", @"/plain", nil)];
    KTAssertEqualObjects(BodyString(res), @"plain");
}

KAMO_TEST(AppControllerFreshInstanceAndBeforeAction) {
    KamoApplication *app = TestApp();
    [app.router get:@"/open" action:@"CoreTestGuardedController#open"];
    [app.router get:@"/secret" action:@"CoreTestGuardedController#secret"];
    gGuardedInstances = 0;

    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"GET", @"/open", nil)]), @"counter=42");
    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"GET", @"/open", nil)]), @"counter=42");
    KTAssertEqual(gGuardedInstances, 2);

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/secret", nil)];
    KTAssertEqual(res.statusCode, 401);
    KTAssertEqualObjects(BodyString(res), @"nope");
}

KAMO_TEST(AppControllerErrorsAreClear) {
    KamoApplication *app = TestApp();
    [app.router get:@"/missing-class" action:@"NoSuchController#index"];
    [app.router get:@"/missing-method" action:@"CoreTestPostsController#nothing"];
    [app.router get:@"/weird" action:@"CoreTestPostsController#weird"];

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/missing-class", nil)];
    KTAssertEqual(res.statusCode, 500);
    KTAssertFalse([BodyString(res) containsString:@"NoSuchController"]);

    app.debug = YES;
    res = [app handleRequest:Req(@"GET", @"/missing-class", nil)];
    KTAssertEqual(res.statusCode, 500);
    KTAssertContains(BodyString(res), @"NoSuchController");

    res = [app handleRequest:JSONReq(@"GET", @"/missing-method")];
    KTAssertEqual(res.statusCode, 500);
    KTAssertContains(BodyJSON(res)[@"error"][@"message"], @"-nothing:");

    res = [app handleRequest:Req(@"GET", @"/weird", nil)];
    KTAssertEqual(res.statusCode, 500);
}

#pragma mark Errors

KAMO_TEST(AppNotFoundAndMethodNotAllowed) {
    KamoApplication *app = TestApp();
    [app.router get:@"/posts" handler:^id(KamoContext *ctx) { return @"list"; }];
    [app.router post:@"/posts" handler:^id(KamoContext *ctx) { return @"created"; }];

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/nope", nil)];
    KTAssertEqual(res.statusCode, 404);
    KTAssertContains([res headerValue:@"Content-Type"], @"text/html");
    KTAssertContains(BodyString(res), @"404 Not Found");

    res = [app handleRequest:JSONReq(@"GET", @"/nope")];
    KTAssertEqual(res.statusCode, 404);
    KTAssertEqualObjects(BodyJSON(res)[@"error"][@"status"], @404);

    res = [app handleRequest:Req(@"DELETE", @"/posts", nil)];
    KTAssertEqual(res.statusCode, 405);
    KTAssertEqualObjects([res headerValue:@"Allow"], @"GET, HEAD, POST");
}

KAMO_TEST(AppHTTPExceptionRendering) {
    KamoApplication *app = TestApp();
    [app.router get:@"/abort" handler:^id(KamoContext *ctx) {
        KamoAbort(403, @"You <shall> not pass");
    }];
    [app.router get:@"/payload" handler:^id(KamoContext *ctx) {
        @throw [KamoHTTPException exceptionWithStatus:409 message:@"Conflict!" payload:@{@"code": @"E_DUP"}];
    }];

    KamoResponse *res = [app handleRequest:JSONReq(@"GET", @"/abort")];
    KTAssertEqual(res.statusCode, 403);
    KTAssertEqualObjects(BodyJSON(res), (@{@"error": @{@"status": @403, @"message": @"You <shall> not pass"}}));

    res = [app handleRequest:Req(@"GET", @"/abort", nil)];
    KTAssertEqual(res.statusCode, 403);
    KTAssertContains(BodyString(res), @"You &lt;shall&gt; not pass");
    KTAssertFalse([BodyString(res) containsString:@"<shall>"]);

    res = [app handleRequest:Req(@"GET", @"/payload", @{@"X-Requested-With": @"XMLHttpRequest"})];
    KTAssertEqual(res.statusCode, 409);
    KTAssertEqualObjects(BodyJSON(res)[@"error"][@"code"], @"E_DUP");
    KTAssertEqualObjects(BodyJSON(res)[@"error"][@"message"], @"Conflict!");
}

KAMO_TEST(AppHTTPExceptionHeadersAreSent) {
    KamoApplication *app = TestApp();
    [app.router get:@"/limited" handler:^id(KamoContext *ctx) {
        @throw [KamoHTTPException exceptionWithStatus:429 message:nil payload:nil
                                              headers:@{@"Retry-After": @"30"}];
    }];
    KamoResponse *res = [app handleRequest:JSONReq(@"GET", @"/limited")];
    KTAssertEqual(res.statusCode, 429);
    KTAssertEqualObjects([res headerValue:@"Retry-After"], @"30");
    KTAssertEqualObjects(BodyJSON(res)[@"error"][@"message"], @"Too Many Requests");
}

KAMO_TEST(AppUnknownExceptionsBecome500) {
    KamoApplication *app = TestApp();
    [app.router get:@"/boom" action:@"CoreTestPostsController#boom"];
    [app.router get:@"/throw-object" handler:^id(KamoContext *ctx) {
        @throw @"not an exception";
    }];

    KamoResponse *res = [app handleRequest:JSONReq(@"GET", @"/boom")];
    KTAssertEqual(res.statusCode, 500);
    KTAssertEqualObjects(BodyJSON(res), (@{@"error": @{@"status": @500, @"message": @"Internal Server Error"}}));

    res = [app handleRequest:Req(@"GET", @"/boom", nil)];
    KTAssertEqual(res.statusCode, 500);
    KTAssertFalse([BodyString(res) containsString:@"secret details"]);

    app.debug = YES;
    res = [app handleRequest:Req(@"GET", @"/boom", nil)];
    KTAssertContains(BodyString(res), @"secret details");
    KTAssertContains(BodyString(res), NSRangeException);

    res = [app handleRequest:JSONReq(@"GET", @"/boom")];
    KTAssertEqualObjects(BodyJSON(res)[@"error"][@"exception"], NSRangeException);

    res = [app handleRequest:Req(@"GET", @"/throw-object", nil)];
    KTAssertEqual(res.statusCode, 500);
}

KAMO_TEST(AppSelfRenderingExceptions) {
    KamoApplication *app = TestApp();
    __block BOOL handlerCalled = NO;
    app.errorHandler = ^BOOL(KamoContext *ctx, NSInteger status, id error) {
        handlerCalled = YES;
        return NO;
    };
    [app.router post:@"/posts" handler:^id(KamoContext *ctx) {
        @throw [[CoreTestSelfRendering alloc] initWithName:@"Validation" reason:@"invalid" userInfo:nil];
    }];
    KamoResponse *res = [app handleRequest:Req(@"POST", @"/posts", nil)];
    KTAssertEqual(res.statusCode, 422);
    KTAssertEqualObjects(BodyJSON(res), (@{@"errors": @[ @"title is required" ]}));
    KTAssertFalse(handlerCalled);
}

KAMO_TEST(AppErrorHandlerHook) {
    KamoApplication *app = TestApp();
    app.errorHandler = ^BOOL(KamoContext *ctx, NSInteger status, id error) {
        if (status != 404) return NO;
        [ctx.response text:[NSString stringWithFormat:@"custom %ld", (long)status]];
        return YES;
    };
    [app.router get:@"/fail" handler:^id(KamoContext *ctx) { KamoAbort(400, @"bad"); }];

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/missing", nil)];
    KTAssertEqual(res.statusCode, 404);
    KTAssertEqualObjects(BodyString(res), @"custom 404");

    res = [app handleRequest:JSONReq(@"GET", @"/fail")];
    KTAssertEqual(res.statusCode, 400);
    KTAssertEqualObjects(BodyJSON(res)[@"error"][@"message"], @"bad");

    app.errorHandler = ^BOOL(KamoContext *ctx, NSInteger status, id error) {
        [NSException raise:@"Oops" format:@"handler bug"];
        return YES;
    };
    res = [app handleRequest:Req(@"GET", @"/fail", nil)];
    KTAssertEqual(res.statusCode, 500);
}

#pragma mark Middleware

static KamoMiddlewareBlock Recorder(NSMutableArray *log, NSString *name) {
    return ^(KamoContext *ctx, KamoNext next) {
        [log addObject:[name stringByAppendingString:@">"]];
        next();
        [log addObject:[@"<" stringByAppendingString:name]];
    };
}

KAMO_TEST(AppMiddlewareOrder) {
    KamoApplication *app = TestApp();
    NSMutableArray *log = [NSMutableArray array];
    [app useBlock:Recorder(log, @"global1")];
    [app use:[KamoBlockMiddleware middlewareWithBlock:Recorder(log, @"global2")]];
    [app registerMiddleware:[KamoBlockMiddleware middlewareWithBlock:Recorder(log, @"group")] named:@"group"];
    [app registerMiddleware:[KamoBlockMiddleware middlewareWithBlock:Recorder(log, @"named")] named:@"named"];

    [[app.router group:^{
        [[app.router get:@"/x" handler:^id(KamoContext *ctx) {
            [log addObject:@"handler"];
            return @"ok";
        }] middleware:@[ @"named", [KamoBlockMiddleware middlewareWithBlock:Recorder(log, @"object")] ]];
    }] middleware:@[ @"group" ]];

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/x", nil)];
    KTAssertEqualObjects(BodyString(res), @"ok");
    KTAssertEqualObjects(log, (@[ @"global1>", @"global2>", @"group>", @"named>", @"object>", @"handler",
                                  @"<object", @"<named", @"<group", @"<global2", @"<global1" ]));

    // Global middleware runs even when nothing matches.
    [log removeAllObjects];
    res = [app handleRequest:Req(@"GET", @"/nothing", nil)];
    KTAssertEqual(res.statusCode, 404);
    KTAssertEqualObjects(log, (@[ @"global1>", @"global2>", @"<global2", @"<global1" ]));
}

KAMO_TEST(AppMiddlewareShortCircuit) {
    KamoApplication *app = TestApp();
    __block BOOL handlerRan = NO;
    [app registerMiddleware:[KamoBlockMiddleware middlewareWithBlock:^(KamoContext *ctx, KamoNext next) {
        if ([ctx.request header:@"authorization"] == nil) {
            [ctx.response unauthorized:@{@"error": @"login"}];
            return;
        }
        ctx.locals[@"user"] = @"bob";
        next();
    }] named:@"auth"];
    [[app.router get:@"/me" handler:^id(KamoContext *ctx) {
        handlerRan = YES;
        return ctx.locals[@"user"];
    }] middleware:@[ @"auth" ]];

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/me", nil)];
    KTAssertEqual(res.statusCode, 401);
    KTAssertFalse(handlerRan);

    res = [app handleRequest:Req(@"GET", @"/me", @{@"Authorization": @"Bearer x"})];
    KTAssertEqualObjects(BodyString(res), @"bob");
}

KAMO_TEST(AppMiddlewareSeesErrorResponsesAfterNext) {
    KamoApplication *app = TestApp();
    __block NSInteger statusAfterNext = 0;
    [app useBlock:^(KamoContext *ctx, KamoNext next) {
        next();
        statusAfterNext = ctx.response.statusCode;
        [ctx.response header:@"X-After" value:@"yes"];
    }];
    [app.router get:@"/fail" handler:^id(KamoContext *ctx) { KamoAbort(418, @"teapot"); }];
    KamoResponse *res = [app handleRequest:Req(@"GET", @"/fail", nil)];
    KTAssertEqual(statusAfterNext, 418);
    KTAssertEqual(res.statusCode, 418);
    KTAssertEqualObjects([res headerValue:@"X-After"], @"yes");
}

KAMO_TEST(AppMiddlewareExceptionsAndUnknownNames) {
    KamoApplication *app = TestApp();
    [app useBlock:^(KamoContext *ctx, KamoNext next) {
        if ([ctx.request.path isEqualToString:@"/blocked"]) KamoAbort(403, nil);
        next();
    }];
    [app.router get:@"/blocked" handler:^id(KamoContext *ctx) { return @"no"; }];
    [[app.router get:@"/typo" handler:^id(KamoContext *ctx) { return @"no"; }] middleware:@[ @"atuh" ]];

    KamoResponse *res = [app handleRequest:JSONReq(@"GET", @"/blocked")];
    KTAssertEqual(res.statusCode, 403);
    KTAssertEqualObjects(BodyJSON(res)[@"error"][@"message"], @"Forbidden");

    app.debug = YES;
    res = [app handleRequest:Req(@"GET", @"/typo", nil)];
    KTAssertEqual(res.statusCode, 500);
    KTAssertContains(BodyString(res), @"atuh");
}

KAMO_TEST(AppNextCalledTwiceIsIgnored) {
    KamoApplication *app = TestApp();
    __block int runs = 0;
    [app useBlock:^(KamoContext *ctx, KamoNext next) {
        next();
        next();
    }];
    [app.router get:@"/" handler:^id(KamoContext *ctx) {
        runs++;
        return @"once";
    }];
    [KamoLogger sharedLogger].level = KamoLogLevelSilent;
    [app handleRequest:Req(@"GET", @"/", nil)];
    [KamoLogger sharedLogger].level = KamoLogLevelInfo;
    KTAssertEqual(runs, 1);
}

#pragma mark Context helpers

KAMO_TEST(AppContextViewMergesData) {
    KamoApplication *app = TestApp();
    CoreTestViewRenderer *renderer = [CoreTestViewRenderer new];
    app.viewRenderer = renderer;
    app.viewGlobals[@"site"] = @"Kamo";
    app.viewGlobals[@"title"] = @"global title";
    [app useBlock:^(KamoContext *ctx, KamoNext next) {
        ctx.locals[@"user"] = @"ana";
        ctx.locals[@"title"] = @"local title";
        next();
    }];
    [app.router get:@"/" handler:^id(KamoContext *ctx) { return [ctx view:@"home" with:@{@"title": @"Home"}]; }];
    [app.router get:@"/plain" handler:^id(KamoContext *ctx) { return [ctx view:@"home"]; }];
    [app.router get:@"/broken" handler:^id(KamoContext *ctx) { return [ctx view:@"broken"]; }];

    KamoResponse *res = [app handleRequest:Req(@"GET", @"/", nil)];
    KTAssertEqualObjects(BodyString(res), @"<h1>Kamo ana Home</h1>");
    KTAssertContains([res headerValue:@"Content-Type"], @"text/html");
    res = [app handleRequest:Req(@"GET", @"/plain", nil)];
    KTAssertEqualObjects(BodyString(res), @"<h1>Kamo ana local title</h1>");

    app.debug = YES;
    res = [app handleRequest:JSONReq(@"GET", @"/broken")];
    KTAssertEqual(res.statusCode, 500);
    KTAssertContains(BodyJSON(res)[@"error"][@"message"], @"unexpected @end on line 3");

    app.viewRenderer = nil;
    res = [app handleRequest:Req(@"GET", @"/", nil)];
    KTAssertEqual(res.statusCode, 500);
}

KAMO_TEST(AppContextUrlForAndRedirect) {
    KamoApplication *app = TestApp();
    [[app.router get:@"/posts/:id" handler:^id(KamoContext *ctx) { return @"post"; }] as:@"posts.show"];
    [app.router post:@"/posts" handler:^id(KamoContext *ctx) {
        KTAssertEqualObjects([ctx urlFor:@"posts.show" params:@{@"id": @3}], @"/posts/3");
        [ctx redirectToRoute:@"posts.show" params:@{@"id": @3}];
        return nil;
    }];
    KamoResponse *res = [app handleRequest:Req(@"POST", @"/posts", nil)];
    KTAssertEqual(res.statusCode, 302);
    KTAssertEqualObjects([res headerValue:@"Location"], @"/posts/3");

    KamoContext *orphan = [[KamoContext alloc] initWithApplication:nil
                                                           request:Req(@"GET", @"/", nil)
                                                          response:[KamoResponse new]];
    KTAssertThrows([orphan urlFor:@"posts.show" params:@{@"id": @1}]);
    KTAssertNil([orphan param:@"id"]);
}

#pragma mark Services, commands

KAMO_TEST(AppServicesRegistry) {
    KamoApplication *app = TestApp();
    [app setService:@"db" forKey:@"database"];
    KTAssertEqualObjects([app serviceForKey:@"database"], @"db");
    [app setService:nil forKey:@"database"];
    KTAssertNil([app serviceForKey:@"database"]);
}

KAMO_TEST(AppRunsRegisteredCommands) {
    KamoApplication *app = TestApp();
    __block NSArray *received = nil;
    [app registerCommand:@"greet" summary:@"Say hi" handler:^int(KamoApplication *a, NSArray *args) {
        received = args;
        return 7;
    }];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"greet", @"--loud", @"bob" ]]), 7);
    KTAssertEqualObjects(received, (@[ @"--loud", @"bob" ]));
    // -h / --help (before --) show the command's help instead of running it.
    received = nil;
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"greet", @"--loud", @"--help" ]]), 0);
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"greet", @"-h" ]]), 0);
    KTAssertNil(received);
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"greet", @"--", @"-h" ]]), 7);
    KTAssertEqualObjects(received, (@[ @"--", @"-h" ]));
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"routes" ]]), 0);
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"help" ]]), 0);
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"unknown-command" ]]), 2);
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"serve", @"--port", @"99999" ]]), 1);
}

KAMO_TEST(AppCommandOutputUsesTheTerminal) {
    KamoApplication *app = TestApp();
    NSMutableString *output = [NSMutableString string], *errors = [NSMutableString string];
    app.terminal = [KamoTerminal terminalWithOutput:^(NSString *text) { [output appendString:text]; }
                                              error:^(NSString *text) { [errors appendString:text]; }];
    [[app.router get:@"/posts/:id" action:@"PostsController#show"] as:@"posts.show"];
    [app.router post:@"/posts" handler:^id(KamoContext *ctx) { return nil; }];
    [app registerCommand:@"cache:clear" summary:@"Clear the cache" handler:^int(KamoApplication *a, NSArray *args) {
        return 0;
    }];

    KTAssertEqual(([app runWithArguments:@[ @"./app", @"routes" ]]), 0);
    KTAssertContains(output, @"  GET|HEAD   /posts/:id ...");
    KTAssertContains(output, @"posts.show › PostsController#show\n");
    KTAssertContains(output, @"  POST       /posts ...");
    KTAssertContains(output, @"Showing [");

    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"routes", @"--help" ]]), 0);
    KTAssertContains(output, @"Usage:\n  ./app routes [-v|--verbose] [--json]\n");
    KTAssertTrue([output rangeOfString:@"Showing"].location == NSNotFound);
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"cache:clear", @"--help" ]]), 0);
    KTAssertEqualObjects(output, @"Description:\n  Clear the cache\n\nUsage:\n  ./app cache:clear [arguments...]\n");

    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"routes", @"--json" ]]), 0);
    NSArray *routes = [NSJSONSerialization JSONObjectWithData:[output dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    KTAssertTrue([routes isKindOfClass:[NSArray class]] && routes.count >= 2);
    KTAssertContains(output, @"\"pattern\": \"/posts/:id\"");
    KTAssertTrue([output hasPrefix:@"[\n  {\n    \"action\": \"PostsController#show\",\n    \"methods\": ["]);

    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"help", @"--raw" ]]), 0);
    KTAssertEqualObjects(output, @"cache:clear\tClear the cache\n");

    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"help" ]]), 0);
    KTAssertContains(output, @"Usage:\n  ./app <command> [arguments]\n");
    KTAssertContains(output, @" cache\n  cache:clear");

    KTAssertEqual(([app runWithArguments:@[ @"./app", @"cache:clera" ]]), 2);
    KTAssertContains(errors, @"ERROR  Command \"cache:clera\" is not defined. Did you mean \"cache:clear\"?");
    [errors setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"zzz" ]]), 2);
    KTAssertContains(errors, @"ERROR  Command \"zzz\" is not defined. Run `./app help` to see every command.");
    // Run by kamo: kamo's own list.
    setenv("KAMO_CLI", "1", 1);
    [errors setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"zzz" ]]), 2);
    KTAssertContains(errors, @"ERROR  Command \"zzz\" is not defined. Run `kamo list` to see every command.");
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"cache:clear", @"-h" ]]), 0);
    KTAssertContains(output, @"Usage:\n  kamo cache:clear [arguments...]\n");
    unsetenv("KAMO_CLI");

    // --ansi / --no-ansi are applied and removed before the command runs.
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"routes", @"--ansi" ]]), 0);
    KTAssertContains(output, @"\033[34mGET\033[0m");
}

KAMO_TEST(AppConcurrentRequests) {
    KamoApplication *app = TestApp();
    [app useBlock:^(KamoContext *ctx, KamoNext next) {
        ctx.locals[@"n"] = [ctx.request input:@"n"];
        next();
    }];
    [app.router get:@"/echo/:id" handler:^id(KamoContext *ctx) {
        return @{@"id": [ctx param:@"id"], @"n": ctx.locals[@"n"] ?: @""};
    }];
    __block int failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(500, dispatch_get_global_queue(0, 0), ^(size_t i) {
        @autoreleasepool {
            NSString *target = [NSString stringWithFormat:@"/echo/%zu?n=%zu", i, i * 2];
            KamoRequest *request = Req(@"GET", target, nil);
            KamoResponse *res = [app handleRequest:request];
            NSDictionary *json = BodyJSON(res);
            NSDictionary *expected = @{@"id": [NSString stringWithFormat:@"%zu", i],
                                       @"n": [NSString stringWithFormat:@"%zu", i * 2]};
            if (![json isEqual:expected]) {
                [lock lock];
                failures++;
                [lock unlock];
            }
        }
    });
    KTAssertEqual(failures, 0);
}

KAMO_TEST(AppCommandExceptionsReturnOne) {
    KamoApplication *app = TestApp();
    [app registerCommand:@"explode" summary:@"Raise" handler:^int(KamoApplication *a, NSArray *args) {
        [NSException raise:NSInvalidArgumentException format:@"bad config"];
        return 0;
    }];
    KTAssertEqual(([app runWithArguments:@[ @"./app", @"explode" ]]), 1);
}

KAMO_TEST(AppMiddlewareAddedAfterRequestsIsUsed) {
    KamoApplication *app = TestApp();
    NSMutableArray *log = [NSMutableArray array];
    [app.router get:@"/x" handler:^id(KamoContext *ctx) { return @"ok"; }];
    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"GET", @"/x", nil)]), @"ok");

    [app useBlock:Recorder(log, @"late")];
    [app.router get:@"/y" handler:^id(KamoContext *ctx) { return @"y"; }];
    [[app.router get:@"/z" handler:^id(KamoContext *ctx) { return @"z"; }] middleware:@[ @"named" ]];
    KTAssertEqual([app handleRequest:Req(@"GET", @"/z", nil)].statusCode, 500);
    [log removeAllObjects];
    [app registerMiddleware:[KamoBlockMiddleware middlewareWithBlock:Recorder(log, @"named")] named:@"named"];

    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"GET", @"/y", nil)]), @"y");
    KTAssertEqualObjects(log, (@[ @"late>", @"<late" ]));
    [log removeAllObjects];
    KTAssertEqualObjects(BodyString([app handleRequest:Req(@"GET", @"/z", nil)]), @"z");
    KTAssertEqualObjects(log, (@[ @"late>", @"named>", @"<named", @"<late" ]));
    KTAssertNotNil([app middlewareNamed:@"named"]);
    id<KamoMiddleware> none = nil;
    [app registerMiddleware:none named:@"named"];
    KTAssertNil([app middlewareNamed:@"named"]);
}

KAMO_TEST(AppContextKeepsItsApplication) {
    KamoApplication *app = TestApp();
    __block KamoContext *kept = nil;
    [app.router get:@"/" handler:^id(KamoContext *ctx) {
        kept = ctx;
        return @"ok";
    }];
    [app handleRequest:Req(@"GET", @"/", nil)];
    KTAssertTrue(kept.app == app);
    KTAssertTrue(kept.response.request == kept.request);
}

// Blocks handed down the middleware chain must not keep the request alive
// (on GNUstep, an optimized ARC callee that retains a stack block leaks it).
KAMO_TEST(AppRequestReleasesItsContext) {
    KamoApplication *app = TestApp();
    [app use:[KamoBlockMiddleware middlewareWithBlock:^(KamoContext *ctx, KamoNext next) { next(); }]];
    [app registerMiddleware:[KamoBlockMiddleware middlewareWithBlock:^(KamoContext *ctx, KamoNext next) { next(); }]
                      named:@"pass"];
    __block KamoContext *seen = nil;
    [[app.router get:@"/" handler:^id(KamoContext *ctx) {
        seen = ctx;
        return @"ok";
    }] middleware:@[ @"pass" ]];
    for (int i = 0; i < 3; i++) {
        __weak KamoContext *weakContext = nil;
        __weak KamoResponse *weakResponse = nil;
        @autoreleasepool {
            KamoResponse *response = [KamoResponse new];
            [app handleRequest:Req(@"GET", @"/", nil) response:response];
            KTAssertEqual(response.statusCode, 200);
            weakContext = seen;
            weakResponse = response;
            seen = nil;
        }
        KTAssertNil(weakContext);
        KTAssertNil(weakResponse);
    }
}

KAMO_TEST(AppLogsServerErrorAborts) {
    KamoLogger *logger = [KamoLogger sharedLogger];
    KamoLogLevel previous = logger.level;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    logger.level = KamoLogLevelInfo;
    logger.outputHandler = ^(KamoLogLevel level, NSString *line) {
        @synchronized(lines) {
            if (level == KamoLogLevelError) [lines addObject:line];
        }
    };
    KamoApplication *app = TestApp();
    [app.router get:@"/broken" handler:^id(KamoContext *ctx) { KamoAbort(503, @"template exploded"); }];
    [app.router get:@"/missing" handler:^id(KamoContext *ctx) { KamoAbort(404, @"nope"); }];
    KTAssertEqual([app handleRequest:Req(@"GET", @"/broken", nil)].statusCode, 503);
    KTAssertEqual([app handleRequest:Req(@"GET", @"/missing", nil)].statusCode, 404);
    logger.outputHandler = nil;
    logger.level = previous;
    KTAssertEqual(lines.count, 1);
    if (lines.count == 1) KTAssertContains(lines[0], @"GET /broken -> 503 template exploded");
}

KAMO_TEST(AppRoutesEncodedSlashesAndLogsRawPaths) {
    KamoLogger *logger = [KamoLogger sharedLogger];
    KamoLogLevel previous = logger.level;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    logger.level = KamoLogLevelInfo;
    logger.outputHandler = ^(KamoLogLevel level, NSString *line) {
        @synchronized(lines) { [lines addObject:line]; }
    };
    KamoApplication *app = TestApp();
    [app use:[KamoRequestLoggerMiddleware new]];
    [[app.router get:@"/files/:name" handler:^id(KamoContext *ctx) { return [ctx param:@"name"]; }] as:@"files"];
    [app.router get:@"/boom/:x" handler:^id(KamoContext *ctx) { KamoAbort(500, @"boom"); }];
    KamoResponse *res = [app handleRequest:Req(@"GET", [app.router urlFor:@"files" params:@{@"name": @"a/b"}], nil)];
    KTAssertEqual(res.statusCode, 200);
    KTAssertEqualObjects([[NSString alloc] initWithData:res.body encoding:NSUTF8StringEncoding], @"a/b");
    [app handleRequest:Req(@"GET", @"/boom/x%0A2026-01-01T00:00:00Z%20INFO%20%20GET%20/admin%20200", nil)];
    logger.outputHandler = nil;
    logger.level = previous;
    for (NSString *line in lines) {
        if ([line rangeOfString:@"\n"].location != NSNotFound) KTFail(@"forged log line: %@", line);
    }
    KTAssertTrue([[lines componentsJoinedByString:@"|"] rangeOfString:@"/boom/x%0A2026"].location != NSNotFound);
}

KAMO_TEST(AppServerLimitsComeFromTheEnvironment) {
    KamoEnv *env = [KamoEnv sharedEnv];
    KamoApplication *defaults = TestApp();
    KTAssertEqual(defaults.maxBodySize, 10 * 1024 * 1024);
    KTAssertEqual(defaults.maxHeaderSize, 64 * 1024);
    KTAssertEqual((long)defaults.keepAliveTimeout, 5);
    KTAssertEqual((long)defaults.readTimeout, 30);

    [env set:@"MAX_BODY_SIZE" value:@"1024"];
    [env set:@"MAX_HEADER_SIZE" value:@"4096"];
    [env set:@"KEEP_ALIVE_TIMEOUT" value:@"2"];
    [env set:@"READ_TIMEOUT" value:@"7"];
    KamoApplication *app = TestApp();
    [env set:@"MAX_BODY_SIZE" value:nil];
    [env set:@"MAX_HEADER_SIZE" value:nil];
    [env set:@"KEEP_ALIVE_TIMEOUT" value:nil];
    [env set:@"READ_TIMEOUT" value:nil];
    KTAssertEqual(app.maxBodySize, 1024);
    KTAssertEqual(app.maxHeaderSize, 4096);
    KTAssertEqual((long)app.keepAliveTimeout, 2);
    KTAssertEqual((long)app.readTimeout, 7);

    app.maxBodySize = 16;
    [app.router post:@"/" handler:^id(KamoContext *ctx) { return @"ok"; }];
    NSError *error = nil;
    KTAssertTrue([app listenOnHost:@"127.0.0.1" port:0 error:&error]);
    KTAssertEqual(app.server.maxBodySize, 16);
    KTAssertEqual(app.server.maxHeaderSize, 4096);
    KTAssertEqual((long)app.server.keepAliveTimeout, 2);
    KTAssertEqual((long)app.server.readTimeout, 7);
    [app stop];
}

@interface CoreTestUnreadyMiddleware : NSObject <KamoMiddleware>
@property (nonatomic) BOOL ready;
@property (nonatomic) NSInteger prepared;
@end

@implementation CoreTestUnreadyMiddleware
- (void)handle:(KamoContext *)ctx next:(KamoNext)next { next(); }
- (BOOL)prepareToServe:(KamoApplication *)application error:(NSError **)error {
    self.prepared++;
    if (!self.ready && error) {
        *error = [NSError errorWithDomain:@"test" code:1 userInfo:@{NSLocalizedDescriptionKey: @"SOMETHING is not set"}];
    }
    return self.ready;
}
@end

KAMO_TEST(AppRefusesToServeWhenMiddlewareIsNotReady) {
    KamoApplication *app = TestApp();
    NSMutableString *errors = [NSMutableString string];
    app.terminal = [KamoTerminal terminalWithOutput:^(NSString *text) {}
                                              error:^(NSString *text) { [errors appendString:text]; }];
    CoreTestUnreadyMiddleware *middleware = [CoreTestUnreadyMiddleware new];
    [app use:middleware];
    [app registerMiddleware:middleware named:@"again"];
    [[app.router get:@"/" handler:^id(KamoContext *ctx) { return @"x"; }] middleware:@[middleware, @"again"]];

    NSError *error = nil;
    KTAssertFalse([app listenOnHost:@"127.0.0.1" port:0 error:&error]);
    KTAssertEqualObjects(error.localizedDescription, @"SOMETHING is not set");
    KTAssertEqual(middleware.prepared, 1);
    KTAssertNil(app.server);
    KTAssertEqual(([app runWithArguments:@[@"./app", @"serve", @"--host", @"127.0.0.1", @"--port", @"0"]]), 1);
    KTAssertContains(errors, @"SOMETHING is not set");

    middleware.ready = YES;
    KTAssertTrue([app listenOnHost:@"127.0.0.1" port:0 error:&error]);
    [app stop];
}

KAMO_TEST(AppHelpForOneCommandAndProgramName) {
    KamoApplication *app = TestApp();
    NSMutableString *output = [NSMutableString string], *errors = [NSMutableString string];
    app.terminal = [KamoTerminal terminalWithOutput:^(NSString *text) { [output appendString:text]; }
                                              error:^(NSString *text) { [errors appendString:text]; }];
    [app registerCommand:@"db:wipe" summary:@"Wipe the database" usage:@"[--force]" handler:^int(KamoApplication *a, NSArray *args) {
        return 9;
    }];
    [app registerCommand:@"cache:warm" summary:@"Warm the cache" usage:@"" handler:^int(KamoApplication *a, NSArray *args) {
        return 0;
    }];

    KTAssertEqual(([app runWithArguments:@[@"./build/debug/app", @"help", @"db:wipe"]]), 0);
    KTAssertEqualObjects(output, @"Description:\n  Wipe the database\n\nUsage:\n  ./build/debug/app db:wipe [--force]\n");
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"./build/debug/app", @"db:wipe", @"--help"]]), 0);
    KTAssertEqualObjects(output, @"Description:\n  Wipe the database\n\nUsage:\n  ./build/debug/app db:wipe [--force]\n");
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"./app", @"help", @"cache:warm"]]), 0);
    KTAssertContains(output, @"Usage:\n  ./app cache:warm\n");
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"./app", @"help", @"routes"]]), 0);
    KTAssertContains(output, @"Usage:\n  ./app routes [-v|--verbose] [--json]\n");
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"/srv/blog/app", @"help"]]), 0);
    KTAssertContains(output, @"Usage:\n  /srv/blog/app <command> [arguments]\n");
    KTAssertEqual(([app runWithArguments:@[@"./app", @"help", @"db:wpie"]]), 2);
    KTAssertContains(errors, @"Command \"db:wpie\" is not defined. Did you mean \"db:wipe\"?");
}

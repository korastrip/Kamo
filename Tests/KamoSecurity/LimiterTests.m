#import "SecurityTestSupport.h"

@interface KSClockStore : KamoMemoryLimiterStore
@property (nonatomic) NSTimeInterval now;
@end

@implementation KSClockStore
- (NSTimeInterval)currentTime { return _now; }
@end

static KSClockStore *ClockStore(NSUInteger maxKeys) {
    KSClockStore *store = [[KSClockStore alloc] initWithMaxKeys:maxKeys];
    store.now = 1000;
    return store;
}

static KamoResponse *SendFrom(KamoApplication *app, NSString *ip, NSString *method, NSString *path,
                              NSDictionary<NSString *, NSString *> *headers) {
    KamoRequest *request = [[KamoRequest alloc] initWithMethod:method target:path headers:headers body:nil];
    request.remoteAddress = ip;
    return [app handleRequest:request];
}

static NSString *Header(KamoResponse *response, NSString *name) {
    return [response headerValue:name];
}

#pragma mark Store

KAMO_TEST(LimiterStoreCountsInAWindowThenResets) {
    KSClockStore *store = ClockStore(100);
    KamoLimiterRecord *r = [store incrementKey:@"k" amount:1 limit:2 duration:60 blockDuration:0];
    KTAssertEqual(r.consumed, 1);
    KTAssertEqual((long long)r.expiresIn, 60);
    store.now += 30;
    r = [store incrementKey:@"k" amount:2 limit:2 duration:60 blockDuration:0];
    KTAssertEqual(r.consumed, 3);
    KTAssertEqual((long long)r.expiresIn, 30);
    KTAssertEqual([store recordForKey:@"k"].consumed, 3);
    store.now += 30;
    KTAssertNil([store recordForKey:@"k"]);
    r = [store incrementKey:@"k" amount:1 limit:2 duration:60 blockDuration:0];
    KTAssertEqual(r.consumed, 1);
}

KAMO_TEST(LimiterStoreBlocksOnceWhenTheLimitIsCrossed) {
    KSClockStore *store = ClockStore(100);
    [store incrementKey:@"k" amount:2 limit:2 duration:60 blockDuration:600];
    KamoLimiterRecord *r = [store incrementKey:@"k" amount:1 limit:2 duration:60 blockDuration:600];
    KTAssertEqual(r.consumed, 3);
    KTAssertEqual((long long)r.expiresIn, 600);
    // More requests while blocked do not push the block further.
    store.now += 100;
    r = [store incrementKey:@"k" amount:1 limit:2 duration:60 blockDuration:600];
    KTAssertEqual((long long)r.expiresIn, 500);
    store.now += 500;
    KTAssertNil([store recordForKey:@"k"]);
}

KAMO_TEST(LimiterStoreDecrementsNeverBelowZero) {
    KSClockStore *store = ClockStore(100);
    [store incrementKey:@"k" amount:2 limit:5 duration:60 blockDuration:0];
    KTAssertEqual([store incrementKey:@"k" amount:-1 limit:5 duration:60 blockDuration:0].consumed, 1);
    KTAssertEqual([store incrementKey:@"k" amount:-10 limit:5 duration:60 blockDuration:0].consumed, 0);
    KTAssertEqual([store incrementKey:@"k" amount:NSIntegerMin limit:5 duration:60 blockDuration:0].consumed, 0);
    [store setKey:@"k" consumed:4 duration:10];
    KTAssertEqual([store recordForKey:@"k"].consumed, 4);
    [store deleteKey:@"k"];
    KTAssertNil([store recordForKey:@"k"]);
}

KAMO_TEST(LimiterStoreMemoryIsBounded) {
    KSClockStore *store = ClockStore(10);
    for (int i = 0; i < 10; i++) {
        [store incrementKey:[NSString stringWithFormat:@"short%d", i] amount:1 limit:5 duration:10 + i blockDuration:0];
    }
    KTAssertEqual(store.count, 10);
    // Full of live keys: the ones closest to expiring go first.
    [store incrementKey:@"blocked" amount:9 limit:5 duration:60 blockDuration:3600];
    KTAssertTrue(store.count <= 10);
    KTAssertNil([store recordForKey:@"short0"]);
    KTAssertNotNil([store recordForKey:@"short9"]);
    KTAssertNotNil([store recordForKey:@"blocked"]);
    for (int i = 0; i < 1000; i++) {
        [store incrementKey:[NSString stringWithFormat:@"flood%d", i] amount:1 limit:5 duration:60 blockDuration:0];
        KTAssertTrue(store.count <= 10);
    }
    KTAssertNotNil([store recordForKey:@"blocked"]);

    // Expired keys are swept.
    store.now += 4000;
    [store purgeExpiredKeys];
    KTAssertEqual(store.count, 0);
    [store incrementKey:@"a" amount:1 limit:5 duration:5 blockDuration:0];
    [store incrementKey:@"b" amount:1 limit:5 duration:500 blockDuration:0];
    store.now += 61;
    [store incrementKey:@"c" amount:1 limit:5 duration:5 blockDuration:0];
    KTAssertEqual(store.count, 2);
    [store clear];
    KTAssertEqual(store.count, 0);
}

KAMO_TEST(LimiterStoreIsThreadSafe) {
    KamoLimiter *limiter = [[[KamoLimiter allowRequests:100] every:60] usingStore:[KamoMemoryLimiterStore new]];
    __block int32_t accepted = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(1000, dispatch_get_global_queue(0, 0), ^(size_t i) {
        @autoreleasepool {
            KamoLimiterResponse *response = [limiter increment:(i % 2) ? @"a" : @"b"];
            if (!response.exceeded) {
                [lock lock];
                accepted++;
                [lock unlock];
            }
        }
    });
    KTAssertEqual(accepted, 200);
    KTAssertEqual([limiter responseForKey:@"a"].consumed, 500);
}

#pragma mark Limiter

KAMO_TEST(LimiterConsumeRaisesPastTheLimit) {
    KSClockStore *store = ClockStore(100);
    KamoLimiter *limiter = [[[KamoLimiter allowRequests:3] every:60] usingStore:store];
    KTAssertEqual(limiter.duration, 60);
    KamoLimiterResponse *r = [limiter consume:@"ip"];
    KTAssertEqual(r.limit, 3);
    KTAssertEqual(r.consumed, 1);
    KTAssertEqual(r.remaining, 2);
    KTAssertEqual(r.availableIn, 60);
    [limiter consume:@"ip"];
    KTAssertEqual([limiter consume:@"ip"].remaining, 0);
    KamoThrottleException *caught = nil;
    @try {
        [limiter consume:@"ip"];
    } @catch (KamoThrottleException *e) {
        caught = e;
    }
    KTAssertNotNil(caught);
    KTAssertTrue([caught isKindOfClass:[KamoHTTPException class]]);
    KTAssertEqual(caught.statusCode, 429);
    KTAssertEqualObjects(caught.reason, @"Too many requests");
    KTAssertEqualObjects(caught.headers[@"Retry-After"], @"60");
    KTAssertEqualObjects(caught.headers[@"X-RateLimit-Limit"], @"3");
    KTAssertEqualObjects(caught.headers[@"X-RateLimit-Remaining"], @"0");
    KTAssertEqualObjects(caught.payload[@"retryAfter"], @60);
    KTAssertEqual(caught.response.consumed, 4);
    // Other keys are independent.
    KTAssertEqual([limiter consume:@"other"].consumed, 1);
    store.now += 60;
    KTAssertEqual([limiter consume:@"ip"].consumed, 1);
}

KAMO_TEST(LimiterIncrementDecrementAttemptAndBlock) {
    KSClockStore *store = ClockStore(100);
    KamoLimiter *limiter = [[[KamoLimiter allowRequests:2] every:10] usingStore:store];
    KTAssertNil([limiter responseForKey:@"k"]);
    KTAssertEqual([limiter increment:@"k" amount:5].consumed, 5);
    KTAssertTrue([limiter responseForKey:@"k"].exceeded);
    KTAssertEqual([limiter decrement:@"k" amount:4].consumed, 1);
    __block int runs = 0;
    KTAssertEqualObjects([limiter attempt:@"k" block:^id { runs++; return @"ran"; }], @"ran");
    KTAssertNil([limiter attempt:@"k" block:^id { runs++; return @"ran"; }]);
    KTAssertEqual(runs, 1);
    [limiter deleteKey:@"k"];
    KTAssertNil([limiter responseForKey:@"k"]);

    [limiter block:@"k" duration:300];
    KamoLimiterResponse *blocked = [limiter responseForKey:@"k"];
    KTAssertEqual(blocked.remaining, 0);
    KTAssertEqual(blocked.availableIn, 300);
    KTAssertThrows([limiter consume:@"k"]);
    [limiter setKey:@"k" consumed:1];
    KTAssertEqual([limiter consume:@"k"].remaining, 0);

    KamoLimiter *custom = [[[[KamoLimiter allowRequests:0] usingStore:store] named:@"c"]
                           limitExceededStatus:400 message:@"Slow down"];
    @try {
        [custom consume:@"k"];
        KTFail(@"expected a throttle exception");
    } @catch (KamoThrottleException *e) {
        KTAssertEqual(e.statusCode, 400);
        KTAssertEqualObjects(e.reason, @"Slow down");
    }
    // A name namespaces the counters.
    KTAssertEqual([limiter responseForKey:@"k"].consumed, 2);
    KTAssertThrows([[KamoLimiter allowRequests:1] every:0]);

    // Long keys are stored hashed.
    NSString *longKey = [@"" stringByPaddingToLength:5000 withString:@"x" startingAtIndex:0];
    [limiter consume:longKey];
    KTAssertEqual([limiter responseForKey:longKey].consumed, 1);
    KTAssertNotNil([store recordForKey:[@"sha256:" stringByAppendingString:[KamoCrypto sha256Hex:longKey]]]);
}

KAMO_TEST(LimiterNoLimitNeverRefuses) {
    KamoLimiter *limiter = [KamoLimiter noLimit];
    KTAssertTrue(limiter.unlimited);
    for (int i = 0; i < 50; i++) KTAssertFalse([limiter consume:@"k"].exceeded);
    KTAssertNil([limiter responseForKey:@"k"]);
    KamoThrottleException *e = nil;
    KTAssertEqualObjects([limiter penalize:@"k" exception:&e block:^id { return nil; }], nil);
    KTAssertNil(e);
}

KAMO_TEST(LimiterPenalizeCountsFailuresOnly) {
    KSClockStore *store = ClockStore(100);
    KamoLimiter *limiter = [[[[KamoLimiter allowRequests:3] every:60] blockFor:1200] usingStore:store];
    KamoThrottleException *tooMany = nil;
    __block int runs = 0;

    KTAssertEqualObjects([limiter penalize:@"k" exception:&tooMany block:^id { runs++; return @"user"; }], @"user");
    KTAssertNil([limiter responseForKey:@"k"]);

    for (int i = 0; i < 2; i++) {
        KTAssertNil([limiter penalize:@"k" exception:&tooMany block:^id { runs++; return nil; }]);
        KTAssertNil(tooMany);
    }
    KTAssertEqual([limiter responseForKey:@"k"].consumed, 2);
    // The failure that uses the last request starts the block.
    KTAssertNil([limiter penalize:@"k" exception:&tooMany block:^id { runs++; return nil; }]);
    KTAssertNil(tooMany);
    KTAssertEqual([limiter responseForKey:@"k"].availableIn, 1200);
    KTAssertEqual(runs, 4);

    // Exhausted: the block does not run, even with the right password.
    KTAssertNil([limiter penalize:@"k" exception:&tooMany block:^id { runs++; return @"user"; }]);
    KTAssertEqual(runs, 4);
    KTAssertNotNil(tooMany);
    KTAssertEqual(tooMany.statusCode, 429);
    KTAssertEqual(tooMany.response.availableIn, 1200);

    store.now += 1200;
    KTAssertEqualObjects([limiter penalize:@"k" exception:&tooMany block:^id { return @"user"; }], @"user");
    KTAssertNil(tooMany);

    // An exception counts as a failure and is re-raised.
    KTAssertThrows([limiter penalize:@"x" exception:NULL block:^id {
        [NSException raise:@"Boom" format:@"boom"];
        return nil;
    }]);
    KTAssertEqual([limiter responseForKey:@"x"].consumed, 1);
}

#pragma mark Middleware

static KamoApplication *ThrottledApp(id<KamoLimiterStore> store) {
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    [app registerMiddleware:[KamoLimiter define:@"api" block:^KamoLimiter *(KamoContext *ctx) {
        return [[[KamoLimiter allowRequests:2] every:60] usingStore:store];
    }] named:@"throttle"];
    [app registerMiddleware:[KamoLimiter define:@"perUser" block:^KamoLimiter *(KamoContext *ctx) {
        NSString *user = [ctx.request header:@"X-User"];
        if ([user isEqualToString:@"admin"]) return nil;
        KamoLimiter *limiter = [[[KamoLimiter allowRequests:1] every:30] usingStore:store];
        return user ? [limiter usingKey:[@"user:" stringByAppendingString:user]] : limiter;
    }] named:@"perUser"];
    [[app.router get:@"/a" handler:^id(KamoContext *ctx) { return @"a"; }] middleware:@[@"throttle"]];
    [[app.router get:@"/b" handler:^id(KamoContext *ctx) { return @"b"; }] middleware:@[@"throttle"]];
    [[app.router group:^{
        [app.router get:@"/u/one" handler:^id(KamoContext *ctx) { return @"one"; }];
        [app.router get:@"/u/two" handler:^id(KamoContext *ctx) { return @"two"; }];
    }] middleware:@[@"perUser"]];
    [app.router get:@"/free" handler:^id(KamoContext *ctx) { return @"free"; }];
    return app;
}

KAMO_TEST(ThrottleMiddlewareLimitsPerIPAndAnswers429) {
    KSClockStore *store = ClockStore(100);
    KamoApplication *app = ThrottledApp(store);

    KamoResponse *res = SendFrom(app, @"198.51.100.1", @"GET", @"/a", nil);
    KTAssertEqual(res.statusCode, 200);
    KTAssertEqualObjects(Header(res, @"X-RateLimit-Limit"), @"2");
    KTAssertEqualObjects(Header(res, @"X-RateLimit-Remaining"), @"1");
    // Routes sharing the middleware share the counter.
    res = SendFrom(app, @"198.51.100.1", @"GET", @"/b", nil);
    KTAssertEqualObjects(Header(res, @"X-RateLimit-Remaining"), @"0");

    store.now += 15;
    res = SendFrom(app, @"198.51.100.1", @"GET", @"/a", @{@"Accept": @"application/json"});
    KTAssertEqual(res.statusCode, 429);
    KTAssertEqualObjects(Header(res, @"Retry-After"), @"45");
    KTAssertEqualObjects(Header(res, @"X-RateLimit-Limit"), @"2");
    KTAssertEqualObjects(Header(res, @"X-RateLimit-Remaining"), @"0");
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:res.body options:0 error:NULL];
    KTAssertEqualObjects(json[@"error"][@"status"], @429);
    KTAssertEqualObjects(json[@"error"][@"message"], @"Too many requests");
    KTAssertEqualObjects(json[@"error"][@"retryAfter"], @45);

    res = SendFrom(app, @"198.51.100.1", @"GET", @"/a", @{@"Accept": @"text/html"});
    KTAssertEqual(res.statusCode, 429);
    KTAssertContains(Header(res, @"Content-Type"), @"text/html");
    KTAssertContains(KSBody(res), @"429 Too Many Requests");
    KTAssertEqualObjects(Header(res, @"Retry-After"), @"45");

    // Another client is not affected, nor are routes without the middleware.
    KTAssertEqual(SendFrom(app, @"198.51.100.2", @"GET", @"/a", nil).statusCode, 200);
    res = SendFrom(app, @"198.51.100.1", @"GET", @"/free", nil);
    KTAssertEqual(res.statusCode, 200);
    KTAssertNil(Header(res, @"X-RateLimit-Limit"));

    store.now += 45;
    KTAssertEqual(SendFrom(app, @"198.51.100.1", @"GET", @"/a", nil).statusCode, 200);
}

KAMO_TEST(ThrottleMiddlewareUsesTheResolvedClientIP) {
    KSClockStore *store = ClockStore(100);
    KamoApplication *app = ThrottledApp(store);
    NSArray *saved = KamoRequest.trustedProxies;
    KamoRequest.trustedProxies = @[@"127.0.0.1"];
    // Behind the trusted proxy, each forwarded client has its own counter.
    for (int i = 0; i < 2; i++) {
        KTAssertEqual(SendFrom(app, @"127.0.0.1", @"GET", @"/a", @{@"X-Forwarded-For": @"203.0.113.5"}).statusCode, 200);
    }
    KTAssertEqual(SendFrom(app, @"127.0.0.1", @"GET", @"/a", @{@"X-Forwarded-For": @"203.0.113.5"}).statusCode, 429);
    KTAssertEqual(SendFrom(app, @"127.0.0.1", @"GET", @"/a", @{@"X-Forwarded-For": @"203.0.113.6"}).statusCode, 200);
    // A direct client cannot dodge its limit with a forged X-Forwarded-For.
    SendFrom(app, @"198.51.100.7", @"GET", @"/a", nil);
    SendFrom(app, @"198.51.100.7", @"GET", @"/a", @{@"X-Forwarded-For": @"1.1.1.1"});
    KTAssertEqual(SendFrom(app, @"198.51.100.7", @"GET", @"/a", @{@"X-Forwarded-For": @"1.1.1.2"}).statusCode, 429);
    KamoRequest.trustedProxies = saved;
}

KAMO_TEST(ThrottleMiddlewareCustomKeysGroupsAndNoLimit) {
    KSClockStore *store = ClockStore(100);
    KamoApplication *app = ThrottledApp(store);
    // Per user: the IP does not matter, the group shares the limit.
    KTAssertEqual(SendFrom(app, @"10.0.0.1", @"GET", @"/u/one", @{@"X-User": @"ann"}).statusCode, 200);
    KTAssertEqual(SendFrom(app, @"10.0.0.2", @"GET", @"/u/two", @{@"X-User": @"ann"}).statusCode, 429);
    KTAssertEqual(SendFrom(app, @"10.0.0.1", @"GET", @"/u/one", @{@"X-User": @"bob"}).statusCode, 200);
    // Different definitions keep separate counters for the same IP.
    KTAssertEqual(SendFrom(app, @"10.0.0.1", @"GET", @"/a", nil).statusCode, 200);
    KTAssertEqual(SendFrom(app, @"10.0.0.9", @"GET", @"/u/one", nil).statusCode, 200);
    KTAssertEqual(SendFrom(app, @"10.0.0.9", @"GET", @"/u/one", nil).statusCode, 429);
    // nil from the definition: no limit, no headers.
    for (int i = 0; i < 5; i++) {
        KamoResponse *res = SendFrom(app, @"10.0.0.1", @"GET", @"/u/one", @{@"X-User": @"admin"});
        KTAssertEqual(res.statusCode, 200);
        KTAssertNil(Header(res, @"X-RateLimit-Limit"));
    }
}

KAMO_TEST(ThrottleMiddlewareGlobalWithAFixedLimiter) {
    KSClockStore *store = ClockStore(100);
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    [app use:[KamoThrottleMiddleware middlewareWithLimiter:[[[KamoLimiter allowRequests:1] every:60] usingStore:store]]];
    [app.router get:@"/" handler:^id(KamoContext *ctx) { return @"home"; }];
    KTAssertEqual(SendFrom(app, @"10.1.1.1", @"GET", @"/", nil).statusCode, 200);
    // Global middleware also counts unmatched requests.
    KTAssertEqual(SendFrom(app, @"10.1.1.1", @"GET", @"/missing", nil).statusCode, 429);
    KTAssertEqual([store recordForKey:@"throttle:10.1.1.1"].consumed, 2);
}

KAMO_TEST(ThrottleCustomErrorHandlerSeesTheException) {
    KSClockStore *store = ClockStore(100);
    KamoApplication *app = [KamoApplication new];
    app.debug = NO;
    app.errorHandler = ^BOOL(KamoContext *ctx, NSInteger status, id exception) {
        if (![exception isKindOfClass:[KamoThrottleException class]]) return NO;
        [ctx.response text:[NSString stringWithFormat:@"wait %lus",
                            (unsigned long)[(KamoThrottleException *)exception response].availableIn]];
        return YES;
    };
    [app use:[KamoThrottleMiddleware middlewareWithLimiter:[[[KamoLimiter allowRequests:0] every:9] usingStore:store]]];
    KamoResponse *res = SendFrom(app, @"10.1.1.1", @"GET", @"/", nil);
    KTAssertEqual(res.statusCode, 429);
    KTAssertEqualObjects(KSBody(res), @"wait 9s");
    KTAssertEqualObjects(Header(res, @"Retry-After"), @"9");
}

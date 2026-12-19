#import "KamoTest.h"
#import <KamoCore/KamoCore.h>

static KamoHandler Noop(void) {
    return ^id(KamoContext *ctx) { return nil; };
}

static NSString *MatchedPattern(KamoRouter *router, NSString *method, NSString *path) {
    return [router match:method path:path methodNotAllowed:NULL].route.pattern;
}

KAMO_TEST(RouterMatchesStaticAndRoot) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/" handler:Noop()];
    [router get:@"/about" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/"), @"/");
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/about"), @"/about");
    KTAssertNil([router match:@"GET" path:@"/missing" methodNotAllowed:NULL]);
    KTAssertNil([router match:@"GET" path:@"/About" methodNotAllowed:NULL]);
}

KAMO_TEST(RouterIgnoresTrailingSlashes) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/posts/" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/posts"), @"/posts");
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/posts/"), @"/posts");
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"//posts//"), @"/posts");
}

KAMO_TEST(RouterCapturesParams) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/posts/:postId/comments/:id" handler:Noop()];
    KamoRouteMatch *match = [router match:@"GET" path:@"/posts/12/comments/caf\u00e9" methodNotAllowed:NULL];
    KTAssertEqualObjects(match.params, (@{@"postId": @"12", @"id": @"caf\u00e9"}));
}

KAMO_TEST(RouterStaticBeatsParamRegardlessOfOrder) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/posts/:id" handler:Noop()];
    [router get:@"/posts/create" handler:Noop()];
    [router get:@"/*" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/posts/create"), @"/posts/create");
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/posts/3"), @"/posts/:id");
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/other/thing"), @"/*");

    KamoRouter *reversed = [KamoRouter new];
    [reversed get:@"/*" handler:Noop()];
    [reversed get:@"/posts/create" handler:Noop()];
    [reversed get:@"/posts/:id" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(reversed, @"GET", @"/posts/create"), @"/posts/create");
    KTAssertEqualObjects(MatchedPattern(reversed, @"GET", @"/posts/3"), @"/posts/:id");
}

KAMO_TEST(RouterEarlierStaticSegmentWins) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/:a/b" handler:Noop()];
    [router get:@"/a/:b" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/a/b"), @"/a/:b");
}

KAMO_TEST(RouterOptionalParam) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/docs/:page?" handler:Noop()];
    KamoRouteMatch *without = [router match:@"GET" path:@"/docs" methodNotAllowed:NULL];
    KTAssertNotNil(without);
    KTAssertNil(without.params[@"page"]);
    KTAssertEqualObjects([router match:@"GET" path:@"/docs/intro" methodNotAllowed:NULL].params[@"page"], @"intro");
    KTAssertNil([router match:@"GET" path:@"/docs/a/b" methodNotAllowed:NULL]);
    KTAssertThrows([router get:@"/x/:opt?/y" handler:Noop()]);
}

KAMO_TEST(RouterWildcard) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/files/*" handler:Noop()];
    KTAssertEqualObjects([router match:@"GET" path:@"/files/a/b/c.txt" methodNotAllowed:NULL].params[@"*"], @"a/b/c.txt");
    KTAssertEqualObjects([router match:@"GET" path:@"/files" methodNotAllowed:NULL].params[@"*"], @"");
    KTAssertThrows([router get:@"/*/x" handler:Noop()]);
}

KAMO_TEST(RouterWhereConstraints) {
    KamoRouter *router = [KamoRouter new];
    [[router get:@"/users/:id" handler:Noop()] where:@"id" matches:@"[0-9]+"];
    [router get:@"/users/:slug" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/users/42"), @"/users/:id");
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/users/bob"), @"/users/:slug");
    // Anchored: "42abc" must not satisfy [0-9]+.
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/users/42abc"), @"/users/:slug");
    KTAssertThrows([[router get:@"/bad/:x" handler:Noop()] where:@"x" matches:@"(["]);
}

KAMO_TEST(RouterHeadMatchesGet) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/page" handler:Noop()];
    KTAssertNotNil([router match:@"HEAD" path:@"/page" methodNotAllowed:NULL]);
    KTAssertNotNil([router match:@"get" path:@"/page" methodNotAllowed:NULL]);
}

KAMO_TEST(RouterMethodNotAllowed) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/posts" handler:Noop()];
    [router post:@"/posts" handler:Noop()];
    BOOL notAllowed = NO;
    KTAssertNil([router match:@"DELETE" path:@"/posts" methodNotAllowed:&notAllowed]);
    KTAssertTrue(notAllowed);
    KTAssertEqualObjects([router allowedMethodsForPath:@"/posts"], (@[ @"GET", @"HEAD", @"POST" ]));

    notAllowed = YES;
    KTAssertNil([router match:@"GET" path:@"/nothing" methodNotAllowed:&notAllowed]);
    KTAssertFalse(notAllowed);
}

KAMO_TEST(RouterMethodFilteringBeforePriority) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/posts/create" handler:Noop()];
    [router post:@"/posts/:id" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(router, @"POST", @"/posts/create"), @"/posts/:id");
}

KAMO_TEST(RouterAnyMatchesEveryMethod) {
    KamoRouter *router = [KamoRouter new];
    [router any:@"/hook" handler:Noop()];
    for (NSString *method in @[ @"GET", @"POST", @"PUT", @"PATCH", @"DELETE", @"OPTIONS", @"HEAD" ]) {
        KTAssertNotNil([router match:method path:@"/hook" methodNotAllowed:NULL]);
    }
}

KAMO_TEST(RouterRejectsMalformedActions) {
    KamoRouter *router = [KamoRouter new];
    KTAssertThrows([router get:@"/" action:@"NoHash"]);
    KTAssertThrows([router get:@"/" action:@"#index"]);
    KTAssertThrows([router get:@"/" action:@"Posts#"]);
    KTAssertNoThrow([router get:@"/" action:@"PostsController#index"]);
}

KAMO_TEST(RouterGroupsApplyAfterTheFact) {
    KamoRouter *router = [KamoRouter new];
    id<KamoMiddleware> outer = [KamoBlockMiddleware middlewareWithBlock:^(KamoContext *c, KamoNext n) { n(); }];
    __block KamoRoute *inner = nil, *plain = nil;
    [[[[router group:^{
        plain = [[router get:@"/dashboard" handler:Noop()] as:@"dashboard"];
        [[[[router group:^{
            inner = [[[router get:@"/:id" handler:Noop()] as:@"show"] middleware:@[ @"route" ]];
        }] prefix:@"users"] as:@"users"] middleware:@[ @"inner" ]];
    }] prefix:@"/admin/"] as:@"admin"] middleware:@[ outer, @"outer2" ]];

    KTAssertEqualObjects(plain.pattern, @"/admin/dashboard");
    KTAssertEqualObjects(plain.name, @"admin.dashboard");
    KTAssertEqualObjects(inner.pattern, @"/admin/users/:id");
    KTAssertEqualObjects(inner.name, @"admin.users.show");
    KTAssertEqualObjects(inner.middleware, (@[ outer, @"outer2", @"inner", @"route" ]));
    KTAssertEqualObjects(plain.middleware, (@[ outer, @"outer2" ]));

    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/admin/users/5"), @"/admin/users/:id");
    KTAssertNil([router match:@"GET" path:@"/users/5" methodNotAllowed:NULL]);
    KTAssertEqualObjects([router urlFor:@"admin.users.show" params:@{@"id": @5}], @"/admin/users/5");
}

KAMO_TEST(RouterGroupRootRoute) {
    KamoRouter *router = [KamoRouter new];
    [[router group:^{
        [[router get:@"/" handler:Noop()] as:@"home"];
    }] prefix:@"/api"];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/api"), @"/api");
    KTAssertEqualObjects([router urlFor:@"home" params:nil], @"/api");
}

KAMO_TEST(RouterResourceRoutes) {
    KamoRouter *router = [KamoRouter new];
    [router resource:@"posts" controller:@"PostsController"];
    KTAssertEqual(router.routes.count, 7);

    NSDictionary *expected = @{
        @"GET /posts": @"PostsController#index",
        @"GET /posts/create": @"PostsController#create",
        @"POST /posts": @"PostsController#store",
        @"GET /posts/9": @"PostsController#show",
        @"GET /posts/9/edit": @"PostsController#edit",
        @"PUT /posts/9": @"PostsController#update",
        @"PATCH /posts/9": @"PostsController#update",
        @"DELETE /posts/9": @"PostsController#destroy",
    };
    for (NSString *key in expected) {
        NSArray *parts = [key componentsSeparatedByString:@" "];
        KamoRouteMatch *match = [router match:parts[0] path:parts[1] methodNotAllowed:NULL];
        KTAssertEqualObjects(match.route.action, expected[key]);
    }
    KTAssertEqualObjects([router urlFor:@"posts.edit" params:@{@"id": @9}], @"/posts/9/edit");
    KTAssertNotNil([router routeNamed:@"posts.destroy"]);
}

KAMO_TEST(RouterResourceOnlyExceptApiOnly) {
    KamoRouter *router = [KamoRouter new];
    [[router resource:@"photos" controller:@"PhotosController"] only:@[ @"index", @"show" ]];
    KTAssertEqual(router.routes.count, 2);
    KTAssertNil([router routeNamed:@"photos.store"]);

    KamoRouter *api = [KamoRouter new];
    [[[api resource:@"items" controller:@"ItemsController"] apiOnly] middleware:@[ @"auth" ]];
    KTAssertEqual(api.routes.count, 5);
    KTAssertNil([api routeNamed:@"items.create"]);
    KTAssertNil([api routeNamed:@"items.edit"]);
    KTAssertEqualObjects([api routeNamed:@"items.update"].middleware, (@[ @"auth" ]));
    // Without the create route, /items/create is just a show.
    KTAssertEqualObjects([api match:@"GET" path:@"/items/create" methodNotAllowed:NULL].route.action,
                         @"ItemsController#show");

    KamoRouter *except = [KamoRouter new];
    [[except resource:@"tags" controller:@"TagsController"] except:@[ @"destroy" ]];
    KTAssertEqual(except.routes.count, 6);
}

KAMO_TEST(RouterResourceInsideGroup) {
    KamoRouter *router = [KamoRouter new];
    [[[router group:^{
        [router resource:@"posts" controller:@"PostsController"];
    }] prefix:@"/admin"] as:@"admin"];
    KTAssertEqualObjects([router urlFor:@"admin.posts.show" params:@{@"id": @"1"}], @"/admin/posts/1");
}

KAMO_TEST(RouterUrlForEncodesAndAddsQuery) {
    KamoRouter *router = [KamoRouter new];
    [[router get:@"/search/:term" handler:Noop()] as:@"search"];
    [[router get:@"/docs/:page?" handler:Noop()] as:@"docs"];
    [[router get:@"/files/*" handler:Noop()] as:@"files"];

    KTAssertEqualObjects([router urlFor:@"search" params:@{@"term": @"a b/c\u00e9"}], @"/search/a%20b%2Fc%C3%A9");
    KTAssertEqualObjects([router urlFor:@"search" params:(@{@"term": @"x", @"page": @2, @"sort": @"new&old"})],
                         @"/search/x?page=2&sort=new%26old");
    KTAssertEqualObjects([router urlFor:@"docs" params:nil], @"/docs");
    KTAssertEqualObjects([router urlFor:@"docs" params:@{@"page": @"intro"}], @"/docs/intro");
    KTAssertEqualObjects([router urlFor:@"files" params:@{@"*": @"a/b c.txt"}], @"/files/a/b%20c.txt");
    KTAssertEqualObjects(([router urlFor:@"files" params:@{@"*": @[ @"x", @"y" ]}]), @"/files/x/y");
}

KAMO_TEST(RouterUrlForRaises) {
    KamoRouter *router = [KamoRouter new];
    [[router get:@"/posts/:id" handler:Noop()] as:@"posts.show"];
    KTAssertThrows([router urlFor:@"nope" params:nil]);
    KTAssertThrows([router urlFor:@"posts.show" params:nil]);
    KTAssertThrows([router urlFor:@"posts.show" params:@{@"id": @""}]);
}

KAMO_TEST(RouterConcurrentMatching) {
    KamoRouter *router = [KamoRouter new];
    for (int i = 0; i < 50; i++) {
        [router get:[NSString stringWithFormat:@"/r%d/:id", i] handler:Noop()];
    }
    __block int failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(2000, dispatch_get_global_queue(0, 0), ^(size_t i) {
        NSString *path = [NSString stringWithFormat:@"/r%zu/%zu", i % 50, i];
        KamoRouteMatch *match = [router match:@"GET" path:path methodNotAllowed:NULL];
        if (![match.params[@"id"] isEqualToString:[NSString stringWithFormat:@"%zu", i]]) {
            [lock lock];
            failures++;
            [lock unlock];
        }
    });
    KTAssertEqual(failures, 0);
}

KAMO_TEST(RouterSnapshotFollowsChanges) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/a" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/a"), @"/a");
    KTAssertNil(MatchedPattern(router, @"GET", @"/b"));

    // Routes, names, prefixes and constraints added after a match are seen.
    [[router get:@"/b/:id" handler:Noop()] as:@"b.show"];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/b/1"), @"/b/:id");
    KTAssertEqualObjects([router urlFor:@"b.show" params:@{ @"id": @7 }], @"/b/7");

    KamoRoute *c = [router get:@"/c/:n" handler:Noop()];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/c/x"), @"/c/:n");
    [c where:@"n" matches:@"[0-9]+"];
    KTAssertNil(MatchedPattern(router, @"GET", @"/c/x"));
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/c/12"), @"/c/:n");

    __block KamoRoute *inner = nil;
    KamoRouteGroup *group = [router group:^{ inner = [router get:@"/d" handler:Noop()]; }];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/d"), @"/d");
    [group prefix:@"/api"];
    KTAssertNil(MatchedPattern(router, @"GET", @"/d"));
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/api/d"), @"/api/d");

    [router resource:@"posts" controller:@"PostsController"];
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/posts/1/edit"), @"/posts/:id/edit");
    KTAssertNotNil([router routeNamed:@"posts.edit"]);
    KTAssertNil([router routeNamed:@"missing"]);
    KTAssertEqual(router.routes.count, 4u + 7u);
}

KAMO_TEST(RouterMatchingWhileRoutesAreAdded) {
    KamoRouter *router = [KamoRouter new];
    [router get:@"/stable/:id" handler:Noop()];
    __block int failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_async(group, dispatch_get_global_queue(0, 0), ^{
        for (int i = 0; i < 200; i++) {
            [router get:[NSString stringWithFormat:@"/added%d", i] handler:Noop()];
            usleep(100);
        }
    });
    dispatch_apply(4000, dispatch_get_global_queue(0, 0), ^(size_t i) {
        @autoreleasepool {
            KamoRouteMatch *match = [router match:@"GET" path:[NSString stringWithFormat:@"/stable/%zu", i]
                                 methodNotAllowed:NULL];
            if (![match.params[@"id"] isEqualToString:[NSString stringWithFormat:@"%zu", i]]) {
                [lock lock];
                failures++;
                [lock unlock];
            }
        }
    });
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    KTAssertEqual(failures, 0);
    KTAssertEqualObjects(MatchedPattern(router, @"GET", @"/added199"), @"/added199");
}

KAMO_TEST(RouterMatchesWhileRoutesAreAdded) {
    KamoRouter *router = [KamoRouter new];
    [[router get:@"/posts/:id" handler:^id(KamoContext *ctx) { return nil; }] where:@"id" matches:@"[0-9]+"];
    __block volatile BOOL done = NO;
    __block volatile long misses = 0;
    __block volatile int latest = 0;
    dispatch_group_t readers = dispatch_group_create();
    for (int r = 0; r < 4; r++) {
        dispatch_group_async(readers, dispatch_get_global_queue(0, 0), ^{
            while (!done) {
                @autoreleasepool {
                    if ([router match:@"GET" path:@"/posts/42" methodNotAllowed:NULL] == nil) misses++;
                    // Routes being configured right now: constraints, names and middleware change under us.
                    for (int i = latest; i >= 0 && i > latest - 3; i--) {
                        KamoRouteMatch *match = [router match:@"GET" path:[NSString stringWithFormat:@"/r%d/abc", i]
                                             methodNotAllowed:NULL];
                        (void)match.route.middleware;
                        (void)match.route.name;
                        [router allowedMethodsForPath:[NSString stringWithFormat:@"/r%d/123", i]];
                    }
                }
            }
        });
    }
    for (int i = 0; i < 400; i++) {
        @autoreleasepool {
            latest = i;
            KamoRoute *route = [router get:[NSString stringWithFormat:@"/r%d/:id", i] handler:^id(KamoContext *ctx) { return nil; }];
            for (int c = 0; c < 4; c++) [route where:@"id" matches:@"[a-z]+"];
            [route as:[NSString stringWithFormat:@"r%d", i]];
            for (int m = 0; m < 4; m++) [route middleware:@[ @"auth" ]];
            [[router group:^{
                [router get:[NSString stringWithFormat:@"/g%d", i] handler:^id(KamoContext *ctx) { return nil; }];
            }] prefix:@"/admin"];
        }
    }
    done = YES;
    dispatch_group_wait(readers, DISPATCH_TIME_FOREVER);
    KTAssertEqual(misses, 0);
    KTAssertNotNil([router match:@"GET" path:@"/r399/abc" methodNotAllowed:NULL]);
    KTAssertNil([router match:@"GET" path:@"/r399/123" methodNotAllowed:NULL]);
    KTAssertNotNil([router match:@"GET" path:@"/admin/g399" methodNotAllowed:NULL]);
    KTAssertEqual([router match:@"GET" path:@"/r7/x" methodNotAllowed:NULL].route.middleware.count, 4);
    KTAssertEqualObjects([router urlFor:@"r7" params:@{ @"id": @"x" }], @"/r7/x");
}

KAMO_TEST(RouterParamsKeepEncodedSlashes) {
    KamoRouter *router = [KamoRouter new];
    [[router get:@"/files/:name" handler:Noop()] as:@"files.show"];
    NSString *url = [router urlFor:@"files.show" params:@{@"name": @"a/b c"}];
    KTAssertEqualObjects(url, @"/files/a%2Fb%20c");
    KamoRouteMatch *match = [router match:@"GET" rawPath:url methodNotAllowed:NULL];
    KTAssertEqualObjects(match.params[@"name"], @"a/b c");
    KTAssertNil([router match:@"GET" rawPath:@"/files/a/b" methodNotAllowed:NULL]);
    KTAssertEqualObjects([router allowedMethodsForRawPath:url], (@[@"GET", @"HEAD"]));
}

KAMO_TEST(RouterUrlForStaticSegmentsDoNotEatParams) {
    KamoRouter *router = [KamoRouter new];
    [[router get:@"/posts/:id" handler:Noop()] as:@"posts.show"];
    KTAssertEqualObjects([router urlFor:@"posts.show" params:(@{@"id": @1, @"posts": @"x"})], @"/posts/1?posts=x");
}

#import "KamoViewTestSupport.h"

static NSString *Body(KamoResponse *response) {
    return [[NSString alloc] initWithData:response.body ?: [NSData data] encoding:NSUTF8StringEncoding];
}

static KamoApplication *MakeApp(BOOL debug) {
    NSString *root = KVMakeViewsDirectory();
    KVWriteViews([root stringByAppendingPathComponent:@"resources/views"], @{
        @"layouts/main": @"<title>{{ appName }}</title>@yield('content')",
        @"posts/index": @"@layout('layouts/main')\n"
                        @"@section('content')\n"
                        @"@each(post in posts)<a href=\"{{ route('posts.show', { id: post.id }) }}\">{{ post.title }}</a>@end"
                        @"[{{ requestLocal }}]\n"
                        @"@end\n",
        @"broken": @"\n{{ nope() }}",
    });
    KamoApplication *app = [KamoApplication new];
    app.rootPath = root;
    app.debug = debug;
    [app.viewGlobals setObject:@"Kamo" forKey:@"appName"];
    KamoViewEngine *engine = [app useViews];
    KTAssertTrue(app.viewEngine == engine);
    KTAssertTrue((id)app.viewRenderer == engine);
    KTAssertEqualObjects(engine.viewsPath, [root stringByAppendingPathComponent:@"resources/views"]);
    KTAssertEqual(engine.cacheEnabled, !debug);

    [[app.router get:@"/posts/:id" handler:^id(KamoContext *ctx) { return nil; }] as:@"posts.show"];
    [app.router get:@"/posts" handler:^id(KamoContext *ctx) {
        ctx.locals[@"requestLocal"] = @"local";
        return [ctx view:@"posts/index" with:@{@"posts": @[@{@"id": @1, @"title": @"<First>"}]}];
    }];
    [app.router get:@"/broken" handler:^id(KamoContext *ctx) {
        return [ctx view:@"broken"];
    }];
    return app;
}

KAMO_TEST(ApplicationRendersViewsThroughContext) {
    KamoApplication *app = MakeApp(NO);
    KamoResponse *response = [app handleRequest:[KamoRequest requestWithMethod:@"GET" target:@"/posts"]];
    KTAssertEqual(response.statusCode, 200);
    KTAssertContains([response headerValue:@"Content-Type"], @"text/html");
    KTAssertEqualObjects(Body(response), @"<title>Kamo</title><a href=\"/posts/1\">&lt;First&gt;</a>[local]\n");
}

KAMO_TEST(ApplicationReportsTemplateErrors) {
    KamoApplication *app = MakeApp(YES);
    KamoResponse *response = [app handleRequest:[KamoRequest requestWithMethod:@"GET" target:@"/broken"]];
    KTAssertEqual(response.statusCode, 500);
    KTAssertContains(Body(response), @"broken.kamo:2: unknown helper");
}

KAMO_TEST(UseViewsAtCustomPath) {
    KamoApplication *app = [KamoApplication new];
    app.rootPath = @"/srv/app";
    KTAssertEqualObjects([app useViewsAtPath:@"templates"].viewsPath, @"/srv/app/templates");
    KTAssertEqualObjects([app useViewsAtPath:@"/abs/views"].viewsPath, @"/abs/views");
    KTAssertNotNil(app.viewEngine.router);
}

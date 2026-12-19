#import "KamoViewTestSupport.h"

@interface KVTestJSONModel : NSObject <KamoJSONRepresentable>
@end

@implementation KVTestJSONModel
- (id)JSONRepresentation {
    return @{@"id": @7, @"name": @"model"};
}
@end

static KamoViewEngine *Engine(void) {
    return [[KamoViewEngine alloc] initWithViewsPath:KamoTestTemporaryDirectory()];
}

KAMO_TEST(StringHelpers) {
    KamoViewEngine *engine = Engine();
    KTAssertEqualObjects(KVRender(engine, @"{{ upper('abc') }} {{ lower('ÀBC') }} {{ capitalize('élan vital') }}", nil),
                         @"ABC àbc Élan vital");
    KTAssertEqualObjects(KVRender(engine, @"{{ truncate('Hello world', 5) }}|{{ truncate('Hi', 5) }}", nil),
                         @"Hello...|Hi");
    KTAssertEqualObjects(KVRender(engine, @"{{ truncate('abcdef', 3, '…') }}", nil), @"abc…");
    // Never splits a composed character.
    KTAssertEqualObjects(KVRender(engine, @"{{ truncate(s, 2, '') }}", @{@"s": @"a😀b"}), @"a");
    KTAssertEqualObjects(KVRender(engine, @"{{ join(['a', 1, '<b>'], ' / ') }}|{{ join(items) }}",
                                  (@{@"items": @[@"x", @"y"]})), @"a / 1 / &lt;b&gt;|x, y");
    KTAssertEqualObjects(KVRender(engine, @"{{ nl2br(text) }}", @{@"text": @"a <b>\nc\r\nd"}),
                         @"a &lt;b&gt;<br>\nc<br>\nd");
}

KAMO_TEST(DefaultAndLength) {
    KamoViewEngine *engine = Engine();
    KTAssertEqualObjects(KVRender(engine, @"{{ default(a, 'x') }}{{ default('', 'y') }}{{ default(0, 'z') }}{{ default(false, 'w') }}", nil),
                         @"xy0false");
    KTAssertEqualObjects(KVRender(engine, @"{{ length(items) }} {{ length('abc') }} {{ length(none) }} {{ length(d) }}",
                                  (@{@"items": @[@1, @2], @"d": @{@"a": @1}})), @"2 3 0 1");
}

KAMO_TEST(JsonHelper) {
    KamoViewEngine *engine = Engine();
    NSDictionary *data = @{@"v": @{@"b": @[@1, @2.5, @YES, [NSNull null]], @"a": @"</script><x>&'\"\n"},
                           @"model": [KVTestJSONModel new],
                           @"date": [NSDate dateWithTimeIntervalSince1970:0]};
    KTAssertEqualObjects(KVRender(engine, @"{{{ json(v) }}}", data),
                         @"{\"a\":\"\\u003c/script\\u003e\\u003cx\\u003e\\u0026\\u0027\\\"\\n\",\"b\":[1,2.5,true,null]}");
    KTAssertEqualObjects(KVRender(engine, @"{{{ json(model) }}}", data), @"{\"id\":7,\"name\":\"model\"}");
    KTAssertEqualObjects(KVRender(engine, @"{{{ json(date) }}}|{{{ json(missing) }}}|{{{ json('x') }}}", data),
                         @"\"1970-01-01T00:00:00.000Z\"|null|\"x\"");
    // The output parses back as JSON.
    NSString *json = KVRender(engine, @"{{{ json(v) }}}", data);
    id parsed = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    KTAssertEqualObjects(parsed[@"a"], @"</script><x>&'\"\n");
}

KAMO_TEST(DateHelper) {
    KamoViewEngine *engine = Engine();
    engine.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:1766059200];
    KTAssertEqualObjects(KVRender(engine, @"{{ date(d, 'dd/MM/yyyy') }}", @{@"d": date}), @"18/12/2025");
    KTAssertEqualObjects(KVRender(engine, @"{{ date(1766059200, 'yyyy-MM-dd HH:mm') }}", nil), @"2025-12-18 12:00");
    KTAssertEqualObjects(KVRender(engine, @"{{ date('2025-12-18T12:00:00Z', 'HH:mm') }}", nil), @"12:00");
    KTAssertEqualObjects(KVRender(engine, @"{{ date('2025-12-18', 'MMM d, yyyy') }}", nil), @"Dec 18, 2025");
    KTAssertEqualObjects(KVRender(engine, @"{{ date(d) }}", @{@"d": date}), @"2025-12-18 12:00:00");
    KTAssertEqualObjects(KVRender(engine, @"[{{ date(missing) }}]", nil), @"[]");
    NSError *error = KVRenderError(engine, @"{{ date('not a date') }}", nil);
    KTAssertContains(error.localizedDescription, @"helper 'date' failed");
}

KAMO_TEST(AssetSafeAndRange) {
    KamoViewEngine *engine = Engine();
    KTAssertEqualObjects(KVRender(engine, @"{{ asset('css/app.css') }} {{ asset('/js/a.js') }} {{ asset('https://cdn/x.js') }}", nil),
                         @"/css/app.css /js/a.js https://cdn/x.js");
    KTAssertEqualObjects(KVRender(engine, @"{{ join(range(3, 1), '') }}", nil), @"321");
    NSError *error = KVRenderError(engine, @"{{ range(0, 1000000) }}", nil);
    KTAssertContains(error.localizedDescription, @"limited");
}

KAMO_TEST(CustomHelpersAndContext) {
    KamoViewEngine *engine = Engine();
    [engine setGlobal:@"Kamo" forKey:@"appName"];
    [engine registerHelper:@"greet" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return [NSString stringWithFormat:@"%@ %@ from %@ in %@", args[0], args[1],
                [ctx valueForVariable:@"appName"], ctx.templateName];
    }];
    [engine registerHelper:@"bold" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return [KamoViewSafeString stringWithString:[NSString stringWithFormat:@"<b>%@</b>", args[0]]];
    }];
    [engine registerHelper:@"upper" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return @"overridden";
    }];
    KTAssertEqualObjects(KVRender(engine, @"{{ greet('Hi', missing) }}", nil), @"Hi &lt;null&gt; from Kamo in &lt;inline&gt;");
    KTAssertEqualObjects(KVRender(engine, @"{{ bold('x') }} {{ upper('a') }}", nil), @"<b>x</b> overridden");
    KTAssertNotNil([engine helperNamed:@"greet"]);
    KTAssertNil([engine helperNamed:@"nothing"]);
}

KAMO_TEST(HelperExceptionsBecomeRenderErrors) {
    KamoViewEngine *engine = Engine();
    [engine registerHelper:@"fail" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        [NSException raise:NSInvalidArgumentException format:@"nope: %@", args.firstObject];
        return nil;
    }];
    NSError *error = KVRenderError(engine, @"a\nb {{ fail('x') }}", nil);
    KTAssertEqual(error.code, KamoViewErrorRender);
    KTAssertContains(error.localizedDescription, @"<inline>:2: helper 'fail' failed: nope: x");
}

KAMO_TEST(ValidationAndFlashHelpers) {
    KamoViewEngine *engine = Engine();
    NSDictionary *data = @{
        @"flash": @{
            @"errors": @{@"title": @[@"Required"], @"address.city": @[@"Too short", @"Letters only"]},
            @"old": @{@"title": @"Draft", @"address": @{@"city": @"P"}, @"tags": @[@"a", @"b"]},
        },
    };
    KTAssertEqualObjects(KVRender(engine, @"{{ old('title') }}|{{ old('address.city') }}|{{ old('tags.1') }}|{{ old('none', 'dflt') }}|{{ old('none') }}", data),
                         @"Draft|P|b|dflt|");
    KTAssertEqualObjects(KVRender(engine, @"{{ hasError('title') }} {{ hasError('body') }} {{ error('address.city') }} {{ errors('address.city').length }}", data),
                         @"true false Too short 2");
    // The `old` / `errors` locals are used when there is no flash.
    KTAssertEqualObjects(KVRender(engine, @"{{ old('email') }} {{ error('email') }}",
                                  (@{@"old": @{@"email": @"a@b"}, @"errors": @{@"email": @[@"Bad"]}})), @"a@b Bad");
}

KAMO_TEST(CsrfFieldHelper) {
    KamoViewEngine *engine = Engine();
    KTAssertEqualObjects(KVRender(engine, @"{{ csrfField() }}", @{@"csrfToken": @"t<k>"}),
                         @"<input type=\"hidden\" name=\"_csrf\" value=\"t&lt;k&gt;\">");
    NSError *error = KVRenderError(engine, @"{{ csrfField() }}", nil);
    KTAssertContains(error.localizedDescription, @"no csrfToken");
}

KAMO_TEST(RouteHelper) {
    KamoViewEngine *engine = Engine();
    NSError *error = KVRenderError(engine, @"{{ route('home') }}", nil);
    KTAssertContains(error.localizedDescription, @"route() needs a router");

    KamoRouter *router = [KamoRouter new];
    [[router get:@"/" handler:^id(KamoContext *ctx) { return nil; }] as:@"home"];
    [[router get:@"/posts/:id" handler:^id(KamoContext *ctx) { return nil; }] as:@"posts.show"];
    engine.router = router;
    KTAssertEqualObjects(KVRender(engine, @"{{ route('home') }} {{ route('posts.show', { id: post.id }) }}",
                                  (@{@"post": @{@"id": @12}})), @"/ /posts/12");
    error = KVRenderError(engine, @"\n{{ route('nope') }}", nil);
    KTAssertContains(error.localizedDescription, @"<inline>:2: helper 'route' failed");
}

KAMO_TEST(RangeAndTruncateRejectBadArguments) {
    KamoViewEngine *engine = Engine();
    for (NSString *source in @[@"{{ range(-1e300, 1e300) }}", @"{{ range(-9223372036854775807, 9223372036854775807) }}",
                               @"{{ range(0, 1e19) }}", @"{{ range(x, 1) }}"]) {
        NSError *error = KVRenderError(engine, source, @{@"x": @(NAN)});
        KTAssertNotNil(error);
    }
    KTAssertEqualObjects(KVRender(engine, @"{{ join(range(-2, 2), ',') }}", nil), @"-2,-1,0,1,2");
    NSError *error = KVRenderError(engine, @"{{ truncate('Hello') }}", nil);
    KTAssertContains(error.localizedDescription, @"length");
}

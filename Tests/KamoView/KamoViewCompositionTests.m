#import "KamoViewTestSupport.h"

KAMO_TEST(IncludeSharesScope) {
    KamoViewEngine *engine = KVEngineWithViews(@{
        @"page": @"<body>\n  @include('partials/nav')\n  <main>{{ title }}</main>\n</body>\n",
        @"partials/nav": @"<nav>{{ user }}</nav>\n",
    });
    KTAssertEqualObjects(KVRenderView(engine, @"page", (@{@"title": @"Home", @"user": @"Ana"})),
                         @"<body>\n<nav>Ana</nav>\n  <main>Home</main>\n</body>\n");
}

KAMO_TEST(IncludeWithDataAndDynamicName) {
    KamoViewEngine *engine = KVEngineWithViews(@{
        @"list": @"@each(p in posts)@include('row', { post: p, n: $loop.index + 1 })@end[{{ post }}]",
        @"row": @"{{ n }}.{{ post.title }} ",
        @"a": @"A",
        @"b": @"B",
    });
    KTAssertEqualObjects(KVRenderView(engine, @"list", (@{@"posts": @[@{@"title": @"x"}, @{@"title": @"y"}]})),
                         @"1.x 2.y []");
    NSString *dynamic = KVRender(engine, @"@include(which)@include(which == 'a' ? 'b' : 'a')", @{@"which": @"a"});
    KTAssertEqualObjects(dynamic, @"AB");
}

KAMO_TEST(LayoutSectionsAndYield) {
    KamoViewEngine *engine = KVEngineWithViews(@{
        @"layouts/main": @"<title>@yield('title', 'Default <title>')</title>\n"
                         @"<body>\n"
                         @"  @yield('content')\n"
                         @"  @section('footer')\n"
                         @"  <footer>default footer</footer>\n"
                         @"  @end\n"
                         @"</body>\n",
        @"home": @"@layout('layouts/main')\n"
                 @"\n"
                 @"@section('content')\n"
                 @"  <h1>Hi {{ name }}</h1>\n"
                 @"@end\n",
        @"about": @"@layout('layouts/main')\n"
                  @"@set('who', 'us')\n"
                  @"ignored text\n"
                  @"@section('title')About {{ who }}@end\n"
                  @"@section('content')<p>About</p>\n@end\n"
                  @"@section('footer')<footer>custom</footer>\n@end\n",
    });
    KTAssertEqualObjects(KVRenderView(engine, @"home", @{@"name": @"Ana"}),
                         @"<title>Default &lt;title&gt;</title>\n<body>\n  <h1>Hi Ana</h1>\n  <footer>default footer</footer>\n</body>\n");
    KTAssertEqualObjects(KVRenderView(engine, @"about", nil),
                         @"<title>About us</title>\n<body>\n<p>About</p>\n<footer>custom</footer>\n</body>\n");
}

KAMO_TEST(LayoutsCanHaveLayouts) {
    KamoViewEngine *engine = KVEngineWithViews(@{
        @"layouts/base": @"<html>@yield('body')</html>",
        @"layouts/app": @"@layout('layouts/base')\n@section('body')<nav/>@yield('content')@end\n",
        @"page": @"@layout('layouts/app')\n@section('content')<p>{{ x }}</p>@end\n",
        @"override": @"@layout('layouts/app')\n@section('body')mine@end\n",
    });
    KTAssertEqualObjects(KVRenderView(engine, @"page", @{@"x": @1}), @"<html><nav/><p>1</p></html>");
    KTAssertEqualObjects(KVRenderView(engine, @"override", nil), @"<html>mine</html>");
}

KAMO_TEST(ComponentsWithPropsAndSlots) {
    KamoViewEngine *engine = KVEngineWithViews(@{
        @"components/card": @"<div class=\"card\"><h2>{{ title }}</h2>{{ $slot }}"
                            @"@if($slots.footer)<footer>{{ $slots.footer }}</footer>@end"
                            @"[{{ secret }}][{{ $props.title }}]</div>",
        @"page": @"@component('components/card', { title: post.title })\n"
                 @"  <p>{{ post.body }}</p>\n"
                 @"  @slot('footer')\n"
                 @"  by {{ post.author }}\n"
                 @"  @end\n"
                 @"@end\n",
        @"badge": @"@!component('components/card', { title: 'Plain' })",
    });
    NSDictionary *data = @{@"post": @{@"title": @"<T>", @"body": @"<b>body</b>", @"author": @"Ana"},
                           @"secret": @"caller data"};
    KTAssertEqualObjects(KVRenderView(engine, @"page", data),
                         @"<div class=\"card\"><h2>&lt;T&gt;</h2>  <p>&lt;b&gt;body&lt;/b&gt;</p>\n"
                         @"<footer>  by Ana\n</footer>[][&lt;T&gt;]</div>");
    KTAssertEqualObjects(KVRenderView(engine, @"badge", data),
                         @"<div class=\"card\"><h2>Plain</h2>[][Plain]</div>");
}

KAMO_TEST(ComponentSeesGlobalsButNotCallerScope) {
    KamoViewEngine *engine = KVEngineWithViews(@{
        @"c": @"{{ app }}|{{ local }}|{{ prop }}",
    });
    [engine setGlobal:@"Kamo" forKey:@"app"];
    KTAssertEqualObjects(KVRender(engine, @"@set('local', 1)@!component('c', { prop: 2 })", nil), @"Kamo||2");
}

KAMO_TEST(CompositionErrors) {
    KamoViewEngine *engine = KVEngineWithViews(@{
        @"loop": @"@include('loop')",
        @"broken": @"ok\n{{ 1 +* }}",
        @"bad-runtime": @"\n\n{{ nope() }}",
        @"wrapper": @"line1\n@include('bad-runtime')",
        @"child": @"@layout('layouts/missing')\n@section('a')x@end",
    });
    NSError *error = KVRenderError(engine, @"@include('missing/partial')", nil);
    KTAssertEqual(error.code, KamoViewErrorNotFound);
    KTAssertContains(error.localizedDescription, @"<inline>:1: view 'missing/partial' not found");

    error = KVRenderError(engine, @"@include('loop')", nil);
    KTAssertEqual(error.code, KamoViewErrorRender);
    KTAssertContains(error.localizedDescription, @"nested more than 64 levels");

    error = KVRenderError(engine, @"@include('broken')", nil);
    KTAssertEqual(error.code, KamoViewErrorSyntax);
    KTAssertContains(error.localizedDescription, @"broken.kamo:2:");
    KTAssertEqualObjects(error.userInfo[KamoViewErrorFileKey], @"broken.kamo");

    NSError *viewError = nil;
    KTAssertNil([engine renderView:@"wrapper" withData:nil error:&viewError]);
    KTAssertContains(viewError.localizedDescription, @"bad-runtime.kamo:3: unknown helper 'nope'\n  in wrapper.kamo:2");
    KTAssertEqualObjects(viewError.userInfo[KamoViewErrorLineKey], @3);

    viewError = nil;
    KTAssertNil([engine renderView:@"child" withData:nil error:&viewError]);
    KTAssertEqual(viewError.code, KamoViewErrorNotFound);
    KTAssertContains(viewError.localizedDescription, @"child.kamo:1: view 'layouts/missing' not found");

    error = KVRenderError(engine, @"@include(42)", nil);
    KTAssertContains(error.localizedDescription, @"@include expects a view name, got number");
    error = KVRenderError(engine, @"@!component('loop', [1])", nil);
    KTAssertContains(error.localizedDescription, @"props must be a dictionary");
}

KAMO_TEST(InvalidViewNamesAreRejected) {
    KamoViewEngine *engine = KVEngineWithViews(@{@"ok": @"fine"});
    for (NSString *name in @[@"../secret", @"/etc/passwd", @"a/../../b", @"", @"a//b", @"./ok"]) {
        NSError *error = nil;
        KTAssertNil([engine renderView:name withData:nil error:&error]);
        KTAssertEqual(error.code, KamoViewErrorNotFound);
    }
    KTAssertEqualObjects(KVRenderView(engine, @"ok.kamo", nil), @"fine");
    KTAssertTrue([engine viewExists:@"ok"]);
    KTAssertFalse([engine viewExists:@"nope"]);
    KTAssertFalse([engine viewExists:@"../ok"]);
}

@interface KVTestCSRFField : NSObject <KamoRenderable>
@end

@implementation KVTestCSRFField
- (NSString *)renderHTML {
    return @"<input type=\"hidden\" name=\"_csrf\" value=\"tok\">";
}
@end

// The example from docs/contracts/KamoView.md, end to end.
KAMO_TEST(DocumentationExampleRenders) {
    KamoViewEngine *engine = KVEngineWithViews(@{
        @"layouts/main": @"<!doctype html>\n"
                         @"<html>\n"
                         @"  <head>\n"
                         @"    <title>@yield('title', 'Kamo')</title>\n"
                         @"  </head>\n"
                         @"  <body>\n"
                         @"    @include('partials/nav')\n"
                         @"    @flashMessage('notification')\n"
                         @"      <p class=\"notice\">{{ $message }}</p>\n"
                         @"    @end\n"
                         @"    @yield('content')\n"
                         @"  </body>\n"
                         @"</html>\n",
        @"partials/nav": @"    <nav>{{ appName }}</nav>\n",
        @"posts/index": @"@layout('layouts/main')\n"
                        @"\n"
                        @"@section('title')Posts@end\n"
                        @"\n"
                        @"@section('content')\n"
                        @"  <h1>Posts</h1>\n"
                        @"  @each(post in posts)\n"
                        @"    @!component('components/post_card', { post, number: $loop.index + 1 })\n"
                        @"  @else\n"
                        @"    <p>No posts yet.</p>\n"
                        @"  @end\n"
                        @"\n"
                        @"  <form method=\"POST\" action=\"{{ route('posts.store') }}\">\n"
                        @"    {{ csrfField }}\n"
                        @"    <input name=\"title\" value=\"{{ old('title') }}\">\n"
                        @"    @error('title')\n"
                        @"      <p class=\"error\">{{ $message }}</p>\n"
                        @"    @end\n"
                        @"    <button>Create</button>\n"
                        @"  </form>\n"
                        @"@end\n",
        @"components/post_card": @"<article>\n"
                                 @"  <h2>{{ number }}. {{ post.title }}</h2>\n"
                                 @"  {{{ post.bodyHTML }}}\n"
                                 @"</article>\n",
    });
    KamoRouter *router = [KamoRouter new];
    [[router post:@"/posts" handler:^id(KamoContext *ctx) { return nil; }] as:@"posts.store"];
    engine.router = router;
    [engine setGlobal:@"Blog" forKey:@"appName"];

    NSDictionary *data = @{
        @"posts": @[@{@"title": @"A & B", @"bodyHTML": @"<p>body</p>"}],
        @"csrfField": [KVTestCSRFField new],
        @"flash": @{@"notification": @"Saved!", @"old": @{@"title": @"\"draft\""},
                    @"errors": @{@"title": @[@"Too short"]}},
    };
    NSString *expected = @"<!doctype html>\n"
                         @"<html>\n"
                         @"  <head>\n"
                         @"    <title>Posts</title>\n"
                         @"  </head>\n"
                         @"  <body>\n"
                         @"    <nav>Blog</nav>\n"
                         @"      <p class=\"notice\">Saved!</p>\n"
                         @"  <h1>Posts</h1>\n"
                         @"<article>\n"
                         @"  <h2>1. A &amp; B</h2>\n"
                         @"  <p>body</p>\n"
                         @"</article>\n"
                         @"\n"
                         @"  <form method=\"POST\" action=\"/posts\">\n"
                         @"    <input type=\"hidden\" name=\"_csrf\" value=\"tok\">\n"
                         @"    <input name=\"title\" value=\"&quot;draft&quot;\">\n"
                         @"      <p class=\"error\">Too short</p>\n"
                         @"    <button>Create</button>\n"
                         @"  </form>\n"
                         @"  </body>\n"
                         @"</html>\n";
    KTAssertEqualObjects(KVRenderView(engine, @"posts/index", data), expected);
    NSString *empty = KVRenderView(engine, @"posts/index", (@{@"posts": @[]}));
    KTAssertContains(empty, @"    <p>No posts yet.</p>\n");
}

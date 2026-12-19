#import "KamoTest.h"
#import <KamoHTML/KamoHTML.h>

@interface KamoTestPost : NSObject
@property (nonatomic, copy) NSString *title;
@end
@implementation KamoTestPost
@end

static KamoTestPost *KamoMakePost(NSString *title) {
    KamoTestPost *post = [KamoTestPost new];
    post.title = title;
    return post;
}

// A component as documented: a plain function returning a node, merging the
// caller's classes over its defaults.
static KamoNode *TestCard(NSString *title, NSString *_Nullable classes, KamoChildren body) {
    return Div(TwMerge(@"rounded-lg bg-white p-6 shadow", classes), ^{
        H2(@"text-lg font-semibold", title);
        Div(@"mt-2", body);
    });
}

#pragma mark Rendering

KAMO_TEST(TagShapesRender) {
    KTAssertEqualObjects(Div().renderHTML, @"<div></div>");
    KTAssertEqualObjects(Div(@"p-4").renderHTML, @"<div class=\"p-4\"></div>");
    KTAssertEqualObjects(P(@"text-sm", @"Hello").renderHTML, @"<p class=\"text-sm\">Hello</p>");
    KTAssertEqualObjects(Span(nil, @"bare").renderHTML, @"<span>bare</span>");
    KTAssertEqualObjects(A(@"underline", @{@"href": @"/x"}).renderHTML, @"<a class=\"underline\" href=\"/x\"></a>");
    KTAssertEqualObjects(A(@"underline", @{@"href": @"/x"}, @"Go").renderHTML,
                         @"<a class=\"underline\" href=\"/x\">Go</a>");
    KTAssertEqualObjects(Form(@"space-y-4", @{@"method": @"post"}, ^{ Button(nil, @"Save"); }).renderHTML,
                         @"<form class=\"space-y-4\" method=\"post\"><button>Save</button></form>");
    KTAssertEqualObjects(Section(^{ H1(nil, @"T"); }).renderHTML, @"<section><h1>T</h1></section>");
    KTAssertEqualObjects(Strong(@"", @"x").renderHTML, @"<strong>x</strong>");
}

KAMO_TEST(ReadmeExampleRenders) {
    NSArray *posts = @[KamoMakePost(@"First"), KamoMakePost(@"Second")];
    KamoNode *page = Div(@"min-h-screen bg-gray-50 p-8", ^{
        H1(@"text-3xl font-bold", @"Hello Kamo");
        Ul(@"mt-4 space-y-2", ^{
            for (KamoTestPost *post in posts) Li(@"text-gray-700", post.title);
        });
        A(@"text-blue-600 underline", @{@"href": @"/posts/new"}, @"New post");
    });
    KTAssertEqualObjects(page.renderHTML,
        @"<div class=\"min-h-screen bg-gray-50 p-8\">"
        @"<h1 class=\"text-3xl font-bold\">Hello Kamo</h1>"
        @"<ul class=\"mt-4 space-y-2\"><li class=\"text-gray-700\">First</li><li class=\"text-gray-700\">Second</li></ul>"
        @"<a class=\"text-blue-600 underline\" href=\"/posts/new\">New post</a>"
        @"</div>");
}

KAMO_TEST(NestingAndOrderArePreserved) {
    KamoNode *node = Div(@"a", ^{
        Text(@"1");
        Div(@"b", ^{
            Span(nil, @"2");
            Div(@"c", ^{ Text(@"3"); });
            Text(@"4");
        });
        Text(@"5");
    });
    KTAssertEqualObjects(node.renderHTML,
        @"<div class=\"a\">1<div class=\"b\"><span>2</span><div class=\"c\">3</div>4</div>5</div>");
    KTAssertEqual(node.children.count, 3);
    KTAssertNil(KamoCurrentElement());
}

KAMO_TEST(LoopsAndConditionsInsideBlocks) {
    NSArray *items = @[@"a", @"b", @"c"];
    KamoNode *list = Ol(nil, ^{
        for (NSUInteger i = 0; i < items.count; i++) {
            if (i == 1) continue;
            Li(nil, ^{ Textf(@"%lu: %@", (unsigned long)i, items[i]); });
        }
    });
    KTAssertEqualObjects(list.renderHTML, @"<ol><li>0: a</li><li>2: c</li></ol>");
    KTAssertEqualObjects(Ul(nil, ^{ for (NSString *x in @[]) Li(nil, x); }).renderHTML, @"<ul></ul>");
}

KAMO_TEST(VoidElementsHaveNoClosingTag) {
    KTAssertEqualObjects(Br().renderHTML, @"<br>");
    KTAssertEqualObjects(Hr(@"my-4").renderHTML, @"<hr class=\"my-4\">");
    KTAssertEqualObjects(Img(@"rounded", @{@"src": @"/a.png", @"alt": @"A"}).renderHTML,
                         @"<img class=\"rounded\" alt=\"A\" src=\"/a.png\">");
    KTAssertEqualObjects(Input(nil, @{@"type": @"checkbox", @"checked": @YES, @"disabled": @NO}).renderHTML,
                         @"<input checked type=\"checkbox\">");
    KTAssertTrue(Meta().isVoidElement);
    KTAssertFalse(Script().isVoidElement);
    KTAssertEqualObjects(Script(nil, @{@"src": @"/app.js"}).renderHTML, @"<script src=\"/app.js\"></script>");
    KTAssertThrows([Br() appendChild:[KamoNode textNode:@"x"]]);
    KTAssertThrows(Element(@"img", nil, ^{ Text(@"x"); }));
}

#pragma mark Escaping

KAMO_TEST(TextIsEscaped) {
    NSString *evil = @"<script>alert('x') & \"y\"</script>";
    NSString *escaped = @"&lt;script&gt;alert(&#39;x&#39;) &amp; &quot;y&quot;&lt;/script&gt;";
    KTAssertEqualObjects(P(nil, evil).renderHTML, ([NSString stringWithFormat:@"<p>%@</p>", escaped]));
    KTAssertEqualObjects(Div(^{ Text(evil); }).renderHTML, ([NSString stringWithFormat:@"<div>%@</div>", escaped]));
    KTAssertEqualObjects(Div(^{ Textf(@"%@!", evil); }).renderHTML,
                         ([NSString stringWithFormat:@"<div>%@!</div>", escaped]));
    KTAssertEqualObjects(KamoHTMLEscape(@"plain text é"), @"plain text é");
    KTAssertEqualObjects(KamoHTMLEscape(@""), @"");
    KTAssertEqualObjects(Span(nil, (NSString *)nil).renderHTML, @"<span></span>");
}

KAMO_TEST(AttributeValuesAndClassesAreEscaped) {
    NSString *html = A(@"x\" onclick=\"alert(1)", @{@"href": @"/a?b=1&c=\"2\"", @"title": @"<it's>"}).renderHTML;
    KTAssertEqualObjects(html,
        @"<a class=\"x&quot; onclick=&quot;alert(1)\" href=\"/a?b=1&amp;c=&quot;2&quot;\" title=\"&lt;it&#39;s&gt;\"></a>");
    KTAssertEqualObjects(Div(^{ Attr(@"data-json", @"{\"a\":1}"); }).renderHTML,
                         @"<div data-json=\"{&quot;a&quot;:1}\"></div>");
}

KAMO_TEST(InvalidNamesAreRejected) {
    KTAssertThrows(Div(nil, @{@"onclick=\"x\" a": @"1"}));
    KTAssertThrows(Div(nil, @{@"a>b": @"1"}));
    KTAssertThrows(Element(@"div onload=x", nil));
    KTAssertThrows(Element(@"", nil));
    KTAssertNoThrow(Div(nil, @{@"@click": @"open = true", @"x-on:keyup": @"go()", @"data-id": @"1"}));
    KTAssertEqualObjects(Element(@"my-widget", @"block", @"hi").renderHTML,
                         @"<my-widget class=\"block\">hi</my-widget>");
}

KAMO_TEST(RawIsNotEscaped) {
    KTAssertEqualObjects(Div(^{ Raw(@"<b>bold</b>"); }).renderHTML, @"<div><b>bold</b></div>");
    KTAssertEqualObjects(Raw(nil).renderHTML, @"");
    KTAssertEqualObjects(Doctype().renderHTML, @"<!DOCTYPE html>");
}

#pragma mark Attributes

KAMO_TEST(AttributeOrderIsDeterministic) {
    NSDictionary *attributes = @{@"z": @"1", @"href": @"/", @"id": @"x", @"aria-label": @"L", @"data-a": @"2"};
    NSString *expected = @"<a class=\"c\" aria-label=\"L\" data-a=\"2\" href=\"/\" id=\"x\" z=\"1\"></a>";
    for (int i = 0; i < 20; i++) {
        KTAssertEqualObjects(A(@"c", (NSDictionary *)[attributes mutableCopy]).renderHTML, expected);
    }
}

KAMO_TEST(AttributeHelpersInsideBlocks) {
    BOOL disabled = YES;
    KamoNode *button = Button(@"px-4", ^{
        Attr(@"type", @"submit");
        Attr(@"disabled", disabled);
        Attr(@"hidden", NO);
        Attr(@"autofocus");
        Data(@"post-id", @"42");
        Aria(@"label", @"Save post");
        AddClass(@"py-2 px-4");
        Attr(@"type", @"button");   // replaces in place
        Text(@"Save");
    });
    KTAssertEqualObjects(button.renderHTML,
        @"<button class=\"px-4 py-2\" type=\"button\" disabled autofocus data-post-id=\"42\" "
        @"aria-label=\"Save post\">Save</button>");
    KTAssertEqualObjects([button attribute:@"disabled"], @YES);
    KTAssertNil([button attribute:@"hidden"]);
    KTAssertThrows(Attr(@"id", @"outside"));
    KTAssertThrows(AddClass(@"outside"));
}

KAMO_TEST(AttributeValueTypes) {
    KamoNode *node = Div(nil, @{@"class": @"extra", @"tabindex": @0, @"rows": @3, @"open": [NSNull null],
                                @"hidden": @NO, @"data-tags": @[@"a", @"b"]});
    KTAssertEqualObjects(node.renderHTML,
        @"<div class=\"extra\" data-tags=\"a b\" open rows=\"3\" tabindex=\"0\"></div>");
    KTAssertEqualObjects(Div(@"p-4", @{@"class": @"m-2 p-4"}).renderHTML, @"<div class=\"p-4 m-2\"></div>");
    KTAssertEqualObjects(Div(@"  a\n b   a ").renderHTML, @"<div class=\"a b\"></div>");
    KTAssertThrows(Attrs(@{}));
    KTAssertEqualObjects(Div(^{ Attrs(@{@"id": @"main", @"role": @"region"}); }).renderHTML,
                         @"<div id=\"main\" role=\"region\"></div>");
}

KAMO_TEST(AttrNumbersAreValues) {
    int a = 1, b = 1, rows = 4;
    NSUInteger count = 12;
    NSInteger offset = -2;
    KamoNode *node = Textarea(^{
        Attr(@"rows", 3);
        Attr(@"cols", count);
        Attr(@"data-offset", offset);
        Attr(@"data-step", 0.5);
        Attr(@"tabindex", 0);
        Attr(@"data-rows", (NSInteger)rows);
        Attr(@"required", a == b);
        Attr(@"readonly", !a);
        Attr(@"disabled", YES);
    });
    KTAssertEqualObjects(node.renderHTML,
        @"<textarea rows=\"3\" cols=\"12\" data-offset=\"-2\" data-step=\"0.5\" tabindex=\"0\" "
        @"data-rows=\"4\" required disabled></textarea>");
}

KAMO_TEST(ScriptAndStyleTextIsNotEscaped) {
    NSString *js = @"if (a && b > 1) { say(\"it's ok\"); }";
    KTAssertEqualObjects(Script(nil, js).renderHTML, ([NSString stringWithFormat:@"<script>%@</script>", js]));
    KTAssertEqualObjects(StyleTag(nil, @"a > b { content: \"&\"; }").renderHTML,
                         @"<style>a > b { content: \"&\"; }</style>");
    // Only what would end the element early is changed.
    KTAssertEqualObjects(Script(nil, @"s = '</script><b>' + '</SCRIPT>'; x = '<!--';").renderHTML,
                         @"<script>s = '<\\/script><b>' + '<\\/SCRIPT>'; x = '<\\!--';</script>");
    KTAssertEqualObjects(StyleTag(nil, @"p::after { content: '</style>'; }").renderHTML,
                         @"<style>p::after { content: '<\\/style>'; }</style>");
    KTAssertEqualObjects(Script(^{ Text(@"a < b"); Text(@" && c"); }).renderHTML, @"<script>a < b && c</script>");
    KTAssertEqualObjects(Element(@"SCRIPT", nil, @"1 < 2").renderHTML, @"<SCRIPT>1 < 2</SCRIPT>");
    // Text elsewhere is still escaped, and so are attribute values of a script.
    KTAssertEqualObjects(Div(nil, @"a && b").renderHTML, @"<div>a &amp;&amp; b</div>");
    KTAssertEqualObjects(Script(nil, @{@"data-x": @"a&b"}).renderHTML, @"<script data-x=\"a&amp;b\"></script>");
    KTAssertContains(Div(^{ Script(nil, @"a && b"); }).renderPrettyHTML, @"<script>a && b</script>");
}

#pragma mark Fragments, components, documents

KAMO_TEST(FragmentsAndDetachedBuilds) {
    KTAssertEqualObjects(Div(^{ Fragment(^{ Span(nil, @"a"); Span(nil, @"b"); }); }).renderHTML,
                         @"<div><span>a</span><span>b</span></div>");

    KamoNode *icon = KamoBuild(^{ Svg(@"size-4", @{@"viewBox": @"0 0 24 24"}, ^{ Path(nil, @{@"d": @"M0 0h24"}); }); });
    KamoNode *page = Ul(^{
        Li(^{ Child(icon); Text(@"one"); });
        Li(^{ Child(icon); Text(@"two"); });
    });
    NSString *svg = @"<svg class=\"size-4\" viewBox=\"0 0 24 24\"><path d=\"M0 0h24\"></path></svg>";
    KTAssertEqualObjects(page.renderHTML,
        ([NSString stringWithFormat:@"<ul><li>%@one</li><li>%@two</li></ul>", svg, svg]));
    // KamoBuild did not attach to the element being built when it was called.
    __block KamoNode *detached = nil;
    KamoNode *outer = Div(^{ detached = KamoBuild(^{ Text(@"x"); }); });
    KTAssertEqualObjects(outer.renderHTML, @"<div></div>");
    KTAssertEqualObjects(detached.renderHTML, @"x");
}

KAMO_TEST(ComponentsComposeAndMergeClasses) {
    KamoNode *page = Main(@"p-8", ^{
        TestCard(@"Default", nil, ^{ Text(@"a"); });
        TestCard(@"Custom", @"p-2 shadow-none bg-gray-50", ^{ Text(@"b"); });
    });
    KTAssertEqualObjects(page.renderHTML,
        @"<main class=\"p-8\">"
        @"<div class=\"rounded-lg bg-white p-6 shadow\"><h2 class=\"text-lg font-semibold\">Default</h2><div class=\"mt-2\">a</div></div>"
        @"<div class=\"rounded-lg p-2 shadow-none bg-gray-50\"><h2 class=\"text-lg font-semibold\">Custom</h2><div class=\"mt-2\">b</div></div>"
        @"</main>");
}

KAMO_TEST(DocumentBuildsAFullPage) {
    KamoNode *doc = Document(@"Posts & co", ^{ TailwindCDN(); }, ^{
        AddClass(@"bg-gray-50");
        Main(@"p-8", @"Hi");
    });
    KTAssertEqualObjects(doc.renderHTML,
        @"<!DOCTYPE html><html lang=\"en\"><head><meta charset=\"utf-8\">"
        @"<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
        @"<title>Posts &amp; co</title>"
        @"<script src=\"https://cdn.jsdelivr.net/npm/@tailwindcss/browser@4\"></script></head>"
        @"<body class=\"bg-gray-50\"><main class=\"p-8\">Hi</main></body></html>");

    NSString *french = Document(@{@"lang": @"fr", @"class": @"h-full"}, nil, nil, ^{ Text(@"x"); }).renderHTML;
    KTAssertContains(french, @"<html class=\"h-full\" lang=\"fr\">");
    KTAssertContains(french, @"<body>x</body>");
    KTAssertFalse([french containsString:@"<title>"]);
    KTAssertEqualObjects(Document(@"T", ^{ Text(@"b"); }).renderHTML,
        @"<!DOCTYPE html><html lang=\"en\"><head><meta charset=\"utf-8\">"
        @"<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>T</title></head>"
        @"<body>b</body></html>");
    KTAssertEqualObjects(Stylesheet(@"/css/app.css").renderHTML, @"<link href=\"/css/app.css\" rel=\"stylesheet\">");
}

KAMO_TEST(PrettyPrinting) {
    KamoNode *node = Div(@"p-4", ^{
        H1(nil, @"Title");
        Ul(^{ Li(nil, @"a"); Li(nil, @"b"); });
        Br();
        Pre(nil, @"  keep\n  me");
    });
    NSString *expected =
        @"<div class=\"p-4\">\n"
        @"  <h1>Title</h1>\n"
        @"  <ul>\n"
        @"    <li>a</li>\n"
        @"    <li>b</li>\n"
        @"  </ul>\n"
        @"  <br>\n"
        @"  <pre>  keep\n  me</pre>\n"
        @"</div>\n";
    KTAssertEqualObjects(node.renderPrettyHTML, expected);
}

KAMO_TEST(NodesAreRenderable) {
    id<KamoRenderable> renderable = P(nil, @"x");
    KTAssertTrue([(id)renderable conformsToProtocol:@protocol(KamoRenderable)]);
    KTAssertEqualObjects([renderable renderHTML], @"<p>x</p>");
    NSMutableString *buffer = [NSMutableString stringWithString:@"<!-- a -->"];
    [P(nil, @"y") renderHTMLInto:buffer];
    KTAssertEqualObjects(buffer, @"<!-- a --><p>y</p>");
    KTAssertEqualObjects(P(nil, @"z").description, @"<p>z</p>");
}

KAMO_TEST(ExceptionInsideBlockRestoresBuilderState) {
    KTAssertThrows(Div(^{ Span(nil, @"a"); [NSException raise:@"Boom" format:@"inside"]; }));
    KTAssertNil(KamoCurrentElement());
    KTAssertEqualObjects(Div(^{ Text(@"ok"); }).renderHTML, @"<div>ok</div>");
}

#pragma mark Concurrency

KAMO_TEST(ConcurrentBuildingOnManyThreads) {
    KamoNode *(^buildPage)(NSUInteger) = ^KamoNode *(NSUInteger n) {
        return Div(@"page", ^{
            H1(nil, [NSString stringWithFormat:@"Page %lu", (unsigned long)n]);
            Ul(^{
                for (NSUInteger i = 0; i < 20; i++) {
                    Li(Tw(@"item", @{@"odd": @(i % 2 == 1)}), ^{ Textf(@"%lu-%lu", (unsigned long)n, (unsigned long)i); });
                }
            });
        });
    };
    NSUInteger count = 400;
    NSMutableArray *expected = [NSMutableArray array];
    for (NSUInteger n = 0; n < count; n++) [expected addObject:buildPage(n).renderHTML];

    // A shared, already built tree rendered concurrently too.
    KamoNode *shared = buildPage(7);
    NSString *sharedHTML = shared.renderHTML;

    __block NSUInteger failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(count, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t n) {
        @autoreleasepool {
            NSString *html = buildPage(n).renderHTML;
            BOOL ok = [html isEqualToString:expected[n]] && [shared.renderHTML isEqualToString:sharedHTML] &&
                      KamoCurrentElement() == nil;
            if (!ok) {
                [lock lock];
                failures++;
                [lock unlock];
            }
        }
    });
    KTAssertEqual(failures, 0);
}

KAMO_TEST(ClassListsAreNormalized) {
    KamoNode *node = [KamoNode elementWithTagName:@"div"];
    [node addClasses:@"a b a"];
    KTAssertEqualObjects([node attribute:@"class"], @"a b");
    [node addClasses:@"  b\tc\n\nd  a "];
    KTAssertEqualObjects([node attribute:@"class"], @"a b c d");
    [node addClasses:@" \t "];
    KTAssertEqualObjects([node attribute:@"class"], @"a b c d");

    // Unicode whitespace separates classes too.
    KamoNode *unicode = [KamoNode elementWithTagName:@"div"];
    [unicode addClasses:@"x\u00a0y\u2003x \u00e9t\u00e9"];
    KTAssertEqualObjects([unicode attribute:@"class"], @"x y \u00e9t\u00e9");

    KamoNode *blank = [KamoNode elementWithTagName:@"div"];
    [blank addClasses:@"   "];
    KTAssertNil([blank attribute:@"class"]);

    // Longer than the fast path handles.
    NSMutableArray *many = [NSMutableArray array];
    for (int i = 0; i < 300; i++) [many addObject:[NSString stringWithFormat:@"c%d", i % 200]];
    KamoNode *big = [KamoNode elementWithTagName:@"div"];
    [big addClasses:[many componentsJoinedByString:@" "]];
    KTAssertEqual([[[big attribute:@"class"] componentsSeparatedByString:@" "] count], 200);
}

KAMO_TEST(EscapingLongAndMixedText) {
    NSMutableString *input = [NSMutableString string];
    NSMutableString *expected = [NSMutableString string];
    for (int i = 0; i < 300; i++) {
        [input appendString:@"\u00e9<a href=\"x\">'&'</a> "];
        [expected appendString:@"\u00e9&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt; "];
    }
    KTAssertEqualObjects(KamoHTMLEscape(input), expected);
    KTAssertEqualObjects(KamoHTMLEscape(@"&"), @"&amp;");
    NSMutableString *mutable = [NSMutableString stringWithString:@"safe"];
    NSString *escaped = KamoHTMLEscape(mutable);
    [mutable appendString:@"!"];
    KTAssertEqualObjects(escaped, @"safe");
}

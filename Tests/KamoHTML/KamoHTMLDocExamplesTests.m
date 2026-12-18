// The examples from docs/contracts/KamoHTML.md, kept compiling and checked.
#import "KamoTest.h"
#import <KamoHTML/KamoHTML.h>

static KamoNode *Card(NSString *title, NSString *_Nullable classes, KamoChildren body) {
    return Article(TwMerge(@"rounded-xl bg-white p-6 shadow-sm", classes), ^{
        H2(@"text-lg font-semibold text-gray-900", title);
        Div(@"mt-2 text-gray-600", body);
    });
}

static KamoNode *Layout(NSString *title, KamoChildren content) {
    return Document(title, ^{
        TailwindCDN();
    }, ^{
        AddClass(@"min-h-full bg-gray-50 text-gray-900 antialiased");
        Nav(@"border-b bg-white px-6 py-3", ^{ A(@"font-bold", @{@"href": @"/"}, @"Kamo"); });
        Main(@"mx-auto max-w-3xl p-6", content);
    });
}

static KamoVariants *DocButtonStyles(void) {
    static KamoVariants *styles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        styles = [KamoVariants base:@"inline-flex items-center justify-center rounded-md font-medium transition-colors"
                           variants:@{
            @"intent": @{@"primary":   @"bg-blue-600 text-white hover:bg-blue-700",
                         @"secondary": @"bg-gray-100 text-gray-900 hover:bg-gray-200",
                         @"danger":    @"bg-red-600 text-white hover:bg-red-700"},
            @"size":   @{@"sm": @"h-8 px-3 text-sm", @"md": @"h-10 px-4", @"lg": @"h-12 px-6 text-lg"},
            @"block":  @{@"true": @"w-full"},
        }
                          compounds:@[@{@"intent": @"danger", @"size": @"lg", @"class": @"font-bold"}]
                           defaults:@{@"intent": @"primary", @"size": @"md"}];
    });
    return styles;
}

static KamoNode *PrimaryButton(NSString *label, NSDictionary *variant, NSString *_Nullable classes) {
    return Button([DocButtonStyles() classes:variant extra:classes], @{@"type": @"submit"}, label);
}

KAMO_TEST(DocCardsInALayout) {
    NSArray *posts = @[@"a", @"b"];
    NSString *html = Layout(@"Dashboard", ^{
        Div(@"grid gap-6 md:grid-cols-2", ^{
            Card(@"Posts", nil, ^{ Textf(@"%lu published", (unsigned long)posts.count); });
            Card(@"Drafts", @"bg-amber-50 shadow-none", ^{ Text(@"Nothing yet"); });
        });
    }).renderHTML;
    KTAssertContains(html, @"<title>Dashboard</title>");
    KTAssertContains(html, @"<body class=\"min-h-full bg-gray-50 text-gray-900 antialiased\"><nav");
    KTAssertContains(html, @"<article class=\"rounded-xl bg-white p-6 shadow-sm\"><h2 class=\"text-lg font-semibold "
                           @"text-gray-900\">Posts</h2><div class=\"mt-2 text-gray-600\">2 published</div></article>");
    KTAssertContains(html, @"<article class=\"rounded-xl p-6 bg-amber-50 shadow-none\">");
}

KAMO_TEST(DocButtonVariants) {
    KTAssertEqualObjects(PrimaryButton(@"Delete", @{@"intent": @"danger", @"block": @YES}, @"mt-4").renderHTML,
        @"<button class=\"inline-flex items-center justify-center rounded-md font-medium transition-colors w-full "
        @"bg-red-600 text-white hover:bg-red-700 h-10 px-4 mt-4\" type=\"submit\">Delete</button>");
    KTAssertEqualObjects(([DocButtonStyles() classes:@{@"intent": @"danger", @"size": @"lg"}]),
        @"inline-flex items-center justify-center rounded-md transition-colors bg-red-600 text-white "
        @"hover:bg-red-700 h-12 px-6 text-lg font-bold");
}

KAMO_TEST(DocTwExamples) {
    BOOL primary = NO, disabled = YES;
    KTAssertEqualObjects(Button(Tw(@"rounded px-4 py-2",
                                   primary ? @"bg-blue-600 text-white" : @"bg-gray-100 text-gray-900",
                                   @{@"opacity-50 cursor-not-allowed": @(disabled)}), @"Save").renderHTML,
        @"<button class=\"rounded px-4 py-2 bg-gray-100 text-gray-900 opacity-50 cursor-not-allowed\">Save</button>");
    KTAssertEqualObjects(TwMerge(@"px-4 py-2 bg-blue-600 hover:bg-blue-700", @"px-6 bg-red-600"),
                         @"py-2 hover:bg-blue-700 px-6 bg-red-600");
    NSDictionary *item = @{@"title": @"<x>"};
    KTAssertEqualObjects(Li(nil, (NSString *)item[@"title"]).renderHTML, @"<li>&lt;x&gt;</li>");
    KTAssertEqualObjects(Input(@"rounded border px-3 py-2",
                               @{@"type": @"email", @"name": @"email", @"required": @YES}).renderHTML,
        @"<input class=\"rounded border px-3 py-2\" name=\"email\" required type=\"email\">");
}

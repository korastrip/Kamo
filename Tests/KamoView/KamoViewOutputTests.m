#import "KamoViewTestSupport.h"

static KamoViewEngine *Engine(void) {
    return [[KamoViewEngine alloc] initWithViewsPath:KamoTestTemporaryDirectory()];
}

KAMO_TEST(PlainTextPassesThrough) {
    KTAssertEqualObjects(KVRender(Engine(), @"Hello, world!\n", nil), @"Hello, world!\n");
    KTAssertEqualObjects(KVRender(Engine(), @"", nil), @"");
}

KAMO_TEST(OutputIsEscaped) {
    NSString *out = KVRender(Engine(), @"<p>{{ name }}</p>", @{@"name": @"<b>\"Tom\" & 'Jerry'</b>"});
    KTAssertEqualObjects(out, @"<p>&lt;b&gt;&quot;Tom&quot; &amp; &#39;Jerry&#39;&lt;/b&gt;</p>");
}

KAMO_TEST(TripleBracesAreRaw) {
    KTAssertEqualObjects(KVRender(Engine(), @"{{{ html }}}", @{@"html": @"<b>hi</b>"}), @"<b>hi</b>");
}

KAMO_TEST(RenderablesAndSafeStringsPrintRaw) {
    KamoViewSafeString *safe = [KamoViewSafeString stringWithString:@"<i>x</i>"];
    KTAssertEqualObjects(KVRender(Engine(), @"{{ s }}", @{@"s": safe}), @"<i>x</i>");
    KTAssertEqualObjects(KVRender(Engine(), @"{{ safe('<b>') }}|{{ raw('<i>') }}", nil), @"<b>|<i>");
}

KAMO_TEST(EscapedMustachesAndTags) {
    KTAssertEqualObjects(KVRender(Engine(), @"@{{ name }} and {{ name }}", @{@"name": @"Ana"}),
                         @"{{ name }} and Ana");
    KTAssertEqualObjects(KVRender(Engine(), @"@{{{ raw }}}", nil), @"{{{ raw }}}");
    KTAssertEqualObjects(KVRender(Engine(), @"@@if(x) @@end", nil), @"@if(x) @end");
}

KAMO_TEST(CommentsAreRemoved) {
    KTAssertEqualObjects(KVRender(Engine(), @"a{{-- hidden {{ x }} --}}b", nil), @"ab");
    KTAssertEqualObjects(KVRender(Engine(), @"a\n  {{-- whole line --}}\nb\n", nil), @"a\nb\n");
}

KAMO_TEST(AtSignsThatAreNotTagsStayText) {
    NSString *source = @"mail me@example.com, @media print {}, @import url(x); @section of the page; @twitter";
    KTAssertEqualObjects(KVRender(Engine(), source, nil), source);
}

KAMO_TEST(NilAndNullPrintNothing) {
    KTAssertEqualObjects(KVRender(Engine(), @"[{{ missing }}][{{ n }}][{{ a.b.c }}]", @{@"n": [NSNull null]}),
                         @"[][][]");
}

KAMO_TEST(NumbersFormatCleanly) {
    NSDictionary *data = @{@"i": @42, @"d": @3.0, @"f": @0.5, @"neg": @(-7), @"big": @1234567890123LL,
                           @"t": @YES, @"no": @NO, @"third": @(1.0 / 3.0)};
    KTAssertEqualObjects(KVRender(Engine(), @"{{ i }} {{ d }} {{ f }} {{ neg }} {{ big }} {{ t }} {{ no }}", data),
                         @"42 3 0.5 -7 1234567890123 true false");
    KTAssertEqualObjects(KVRender(Engine(), @"{{ 0.1 + 0.2 }}", nil), @"0.30000000000000004");
    KTAssertEqualObjects(KVRender(Engine(), @"{{ third }}", data), @"0.3333333333333333");
}

KAMO_TEST(DatesFormatInEngineTimeZone) {
    KamoViewEngine *engine = Engine();
    engine.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:1766059200]; // 2025-12-18 12:00:00 UTC
    KTAssertEqualObjects(KVRender(engine, @"{{ d }}", @{@"d": date}), @"2025-12-18 12:00:00");
    engine.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:3600];
    KTAssertEqualObjects(KVRender(engine, @"{{ d }}", @{@"d": date}), @"2025-12-18 13:00:00");
}

KAMO_TEST(ArraysPrintJoined) {
    KTAssertEqualObjects(KVRender(Engine(), @"{{ items }}", (@{@"items": @[@1, @"<a>", @2]})), @"1,&lt;a&gt;,2");
}

KAMO_TEST(GlobalsAreUnderData) {
    KamoViewEngine *engine = Engine();
    [engine setGlobal:@"Kamo" forKey:@"appName"];
    [engine setGlobal:@"global" forKey:@"shadowed"];
    KTAssertEqualObjects(KVRender(engine, @"{{ appName }} {{ shadowed }}", @{@"shadowed": @"data"}), @"Kamo data");
    [engine setGlobal:nil forKey:@"appName"];
    KTAssertEqualObjects(KVRender(engine, @"[{{ appName }}]", nil), @"[]");
}

KAMO_TEST(OutputSpanningLinesAndBracesInside) {
    KTAssertEqualObjects(KVRender(Engine(), @"{{\n  name\n}}", @{@"name": @"x"}), @"x");
    KTAssertEqualObjects(KVRender(Engine(), @"{{ {a: {b: 1}}.a.b }}", nil), @"1");
    KTAssertEqualObjects(KVRender(Engine(), @"{{ '}}' }}", nil), @"}}");
}

#import "KamoViewTestSupport.h"

static KamoViewEngine *Engine(void) {
    return [[KamoViewEngine alloc] initWithViewsPath:KamoTestTemporaryDirectory()];
}

KAMO_TEST(IfElseIfElse) {
    NSString *source = @"@if(n > 10)\nbig\n@elseif(n > 0)\nsmall\n@else\nnone\n@end\n";
    KTAssertEqualObjects(KVRender(Engine(), source, @{@"n": @20}), @"big\n");
    KTAssertEqualObjects(KVRender(Engine(), source, @{@"n": @5}), @"small\n");
    KTAssertEqualObjects(KVRender(Engine(), source, @{@"n": @0}), @"none\n");
}

KAMO_TEST(InlineTagsKeepSurroundingText) {
    NSString *source = @"<li class=\"@if(active)on@else off@end\">x</li>";
    KTAssertEqualObjects(KVRender(Engine(), source, @{@"active": @YES}), @"<li class=\"on\">x</li>");
    KTAssertEqualObjects(KVRender(Engine(), source, nil), @"<li class=\" off\">x</li>");
    KTAssertEqualObjects(KVRender(Engine(), @"a @if (x) b @end c", @{@"x": @1}), @"a  b  c");
}

KAMO_TEST(UnlessAndEndAliases) {
    NSString *source = @"@unless(user)\nguest\n@else\nhi {{ user }}\n@endunless\n";
    KTAssertEqualObjects(KVRender(Engine(), source, nil), @"guest\n");
    KTAssertEqualObjects(KVRender(Engine(), source, @{@"user": @"Ana"}), @"hi Ana\n");
    KTAssertEqualObjects(KVRender(Engine(), @"@if(1)\nx\n@endif\n", nil), @"x\n");
}

KAMO_TEST(StandaloneTagLinesAreRemoved) {
    NSString *source = @"<ul>\n"
                       @"  @each(item in items)\n"
                       @"    <li>{{ item }}</li>\n"
                       @"  @end\n"
                       @"</ul>\n";
    KTAssertEqualObjects(KVRender(Engine(), source, (@{@"items": @[@"a", @"b"]})),
                         @"<ul>\n    <li>a</li>\n    <li>b</li>\n</ul>\n");
    // Trailing spaces and CRLF line endings are handled too.
    KTAssertEqualObjects(KVRender(Engine(), @"a\r\n  @if(1)  \r\nb\r\n@end\r\n", nil), @"a\r\nb\r\n");
    // Last line without newline.
    KTAssertEqualObjects(KVRender(Engine(), @"@if(1)\nx\n@end", nil), @"x\n");
}

KAMO_TEST(EachOverArraysWithLoop) {
    NSString *source = @"@each(item in items)"
                       @"{{ $loop.index }}:{{ item }}"
                       @"{{ $loop.first ? '(first)' : '' }}{{ $loop.last ? '(last)' : '' }}"
                       @"/{{ $loop.length }}{{ $loop.isOdd ? 'o' : 'e' }};"
                       @"@end";
    KTAssertEqualObjects(KVRender(Engine(), source, (@{@"items": @[@"a", @"b", @"c"]})),
                         @"0:a(first)/3o;1:b/3e;2:c(last)/3o;");
}

KAMO_TEST(EachWithKeysAndIndices) {
    NSString *source = @"@each((value, key) in dict){{ key }}={{ value }};@end";
    KTAssertEqualObjects(KVRender(Engine(), source, (@{@"dict": @{@"b": @2, @"a": @1, @"c": @3}})),
                         @"a=1;b=2;c=3;");
    KTAssertEqualObjects(KVRender(Engine(), @"@each((v, i) in list){{ i }}{{ v }}@end", (@{@"list": @[@"x", @"y"]})),
                         @"0x1y");
}

KAMO_TEST(EachElseForEmptyOrMissing) {
    NSString *source = @"@each(x in items){{ x }}@else empty@end";
    KTAssertEqualObjects(KVRender(Engine(), source, (@{@"items": @[]})), @" empty");
    KTAssertEqualObjects(KVRender(Engine(), source, nil), @" empty");
    KTAssertEqualObjects(KVRender(Engine(), source, (@{@"items": @[@1]})), @"1");
}

KAMO_TEST(EachOverOtherCollections) {
    NSOrderedSet *ordered = [NSOrderedSet orderedSetWithArray:@[@"x", @"y"]];
    KTAssertEqualObjects(KVRender(Engine(), @"@each(i in s){{ i }}@end", @{@"s": ordered}), @"xy");
    KTAssertEqualObjects(KVRender(Engine(), @"@each(i in s){{ i }}@end", @{@"s": [NSSet setWithObject:@"z"]}), @"z");
    KTAssertEqualObjects(KVRender(Engine(), @"@each(i in [3, 4]){{ i }}@end", nil), @"34");
    KTAssertEqualObjects(KVRender(Engine(), @"@each(i in range(1, 3)){{ i }}@end", nil), @"123");
}

KAMO_TEST(EachOverNonCollectionIsError) {
    NSError *error = KVRenderError(Engine(), @"\n\n@each(c in name){{ c }}@end", @{@"name": @"abc"});
    KTAssertEqual(error.code, KamoViewErrorRender);
    KTAssertContains(error.localizedDescription, @"<inline>:3: @each cannot iterate over string");
}

KAMO_TEST(NestedLoopsAndParent) {
    NSString *source = @"@each(row in rows)@each(cell in row)"
                       @"{{ $loop.parent.index }}{{ $loop.index }}={{ cell }} "
                       @"@end@end";
    KTAssertEqualObjects(KVRender(Engine(), source, (@{@"rows": @[@[@"a", @"b"], @[@"c"]]})),
                         @"00=a 01=b 10=c ");
}

KAMO_TEST(LoopVariablesDoNotLeak) {
    NSString *source = @"@each(item in items)@end[{{ item }}][{{ $loop }}]";
    KTAssertEqualObjects(KVRender(Engine(), source, (@{@"items": @[@1]})), @"[][]");
    KTAssertEqualObjects(KVRender(Engine(), @"@each(x in [1])@end{{ x }}", @{@"x": @"outer"}), @"outer");
}

KAMO_TEST(SetDefinesAndUpdates) {
    KTAssertEqualObjects(KVRender(Engine(), @"@set('greeting', 'Hi ' + name){{ greeting }}", @{@"name": @"Ana"}),
                         @"Hi Ana");
    NSString *counter = @"@set('total', 0)@each(n in [1, 2, 3])@set('total', total + n)@end{{ total }}";
    KTAssertEqualObjects(KVRender(Engine(), counter, nil), @"6");
    // Defined inside a loop: gone afterwards.
    KTAssertEqualObjects(KVRender(Engine(), @"@each(n in [1])@set('inner', n)@end[{{ inner }}]", nil), @"[]");
    // Bare identifier name is accepted too.
    KTAssertEqualObjects(KVRender(Engine(), @"@set(x, 5){{ x }}", nil), @"5");
}

KAMO_TEST(BlockStructureErrors) {
    struct { __unsafe_unretained NSString *source; __unsafe_unretained NSString *message; } cases[] = {
        { @"@if(x)\nopen", @"<inline>:1: @if is never closed" },
        { @"a\n@end", @"<inline>:2: unexpected @end" },
        { @"@else", @"@else must be inside" },
        { @"@if(1)@else@else@end", @"@else must be inside" },
        { @"@each(x in [1])@elseif(1)@end", @"@elseif without a matching @if" },
        { @"@if(1)\n@endeach", @"@endeach closes @if opened at line 1" },
        { @"@if(1", @"unclosed '(' after @if" },
        { @"@each(items)@end", @"expected 'in'" },
        { @"@set('x')", @"@set expects" },
        { @"@!if(x)", @"@!if is not allowed" },
        { @"@slot('x')@end", @"@slot must be directly inside a @component" },
        { @"@if(1)@layout('x')@end", @"@layout must be at the top level" },
        { @"@section(name)@end", @"@section expects" },
        { @"{{ x ", @"unterminated {{" },
        { @"{{-- x", @"unterminated comment" },
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        NSError *error = KVRenderError(Engine(), cases[i].source, nil);
        KTAssertEqual(error.code, KamoViewErrorSyntax);
        KTAssertContains(error.localizedDescription, cases[i].message);
    }
}

KAMO_TEST(TagArgumentsCanSpanLines) {
    NSString *source = @"@if(\n  a &&\n  b\n)\nyes\n@end\n";
    KTAssertEqualObjects(KVRender(Engine(), source, (@{@"a": @1, @"b": @1})), @"yes\n");
    NSError *error = KVRenderError(Engine(), @"@if(\n  a &&\n  )\n@end", nil);
    KTAssertContains(error.localizedDescription, @"<inline>:3:");
}

KAMO_TEST(ErrorTagAndFlashMessageTag) {
    NSDictionary *data = @{@"flash": @{@"notification": @{@"type": @"ok", @"text": @"Saved"},
                                       @"errors": @{@"title": @[@"Required", @"Too short"]}}};
    NSString *source = @"@error('title')<p>{{ $message }} ({{ $messages.length }})</p>@end"
                       @"@error('body')bad@else body ok@end"
                       @"@flashMessage('notification.text')[{{ $message }}]@end"
                       @"@flashMessage('missing')x@else none@end";
    KTAssertEqualObjects(KVRender(Engine(), source, data), @"<p>Required (2)</p> body ok[Saved] none");
    // Errors from the `errors` variable (rendering a form directly).
    KTAssertEqualObjects(KVRender(Engine(), @"@error('email'){{ $message }}@end",
                                  (@{@"errors": @{@"email": @"Invalid"}})), @"Invalid");
}

KAMO_TEST(EmailAddressesAreNotTags) {
    KTAssertEqualObjects(KVRender(Engine(), @"mail bob@else.org or ann@end-user.net", nil),
                         @"mail bob@else.org or ann@end-user.net");
    KTAssertEqualObjects(KVRender(Engine(), @"@if(1)a@else.b@end", nil), @"a@else.b");
    KTAssertEqualObjects(KVRender(Engine(), @"@if(x)on@else off@end", nil), @" off");
    KTAssertEqualObjects(KVRender(Engine(), @"@@else and @{{ x }}", nil), @"@else and {{ x }}");
}

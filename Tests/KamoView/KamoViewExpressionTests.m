#import "KamoViewTestSupport.h"

@interface KVTestAuthor : NSObject
@property (nonatomic, copy) NSString *name;
@end

@implementation KVTestAuthor
@end

@interface KVTestPost : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) KVTestAuthor *author;
@property (nonatomic, getter=isPublished) BOOL published;
@property (nonatomic) NSInteger views;
@property (nonatomic, readonly) NSString *fullTitle;
@property (nonatomic, readonly) NSString *explode;
@end

@implementation KVTestPost
- (NSString *)fullTitle {
    return [NSString stringWithFormat:@"%@ by %@", _title, _author.name];
}
- (NSString *)explode {
    [NSException raise:NSGenericException format:@"boom"];
    return nil;
}
@end

static KamoViewEngine *Engine(void) {
    return [[KamoViewEngine alloc] initWithViewsPath:KamoTestTemporaryDirectory()];
}

static NSString *Eval(NSString *expression, NSDictionary *data) {
    NSString *source = [NSString stringWithFormat:@"{{{ %@ }}}", expression];
    return KVRender(Engine(), source, data);
}

static KVTestPost *SamplePost(void) {
    KVTestPost *post = [KVTestPost new];
    post.title = @"Hello";
    post.author = [KVTestAuthor new];
    post.author.name = @"Ana";
    post.published = YES;
    post.views = 12;
    return post;
}

KAMO_TEST(ExpressionLiterals) {
    KTAssertEqualObjects(Eval(@"'it\\'s'", nil), @"it's");
    KTAssertEqualObjects(Eval(@"\"a\\n\\u0041\"", nil), @"a\nA");
    KTAssertEqualObjects(Eval(@"12", nil), @"12");
    KTAssertEqualObjects(Eval(@"1.5e2", nil), @"150");
    KTAssertEqualObjects(Eval(@"true", nil), @"true");
    KTAssertEqualObjects(Eval(@"null", nil), @"");
    KTAssertEqualObjects(Eval(@"[1, 'a', [2]][2][0]", nil), @"2");
    KTAssertEqualObjects(Eval(@"{ a: 1, 'b-c': 2, 3: 'x' }['b-c']", nil), @"2");
    KTAssertEqualObjects(Eval(@"{ name }.name", @{@"name": @"shorthand"}), @"shorthand");
    KTAssertEqualObjects(Eval(@"[1, 2, ].length", nil), @"2");
}

KAMO_TEST(ExpressionPathsOnDictionariesArraysAndObjects) {
    NSDictionary *data = @{@"user": @{@"name": @"Ana", @"tags": @[@"a", @"b"]}, @"post": SamplePost()};
    KTAssertEqualObjects(Eval(@"user.name", data), @"Ana");
    KTAssertEqualObjects(Eval(@"user['name']", data), @"Ana");
    KTAssertEqualObjects(Eval(@"user.tags[1]", data), @"b");
    KTAssertEqualObjects(Eval(@"user.tags.length", data), @"2");
    KTAssertEqualObjects(Eval(@"user.name.length", data), @"3");
    KTAssertEqualObjects(Eval(@"post.title", data), @"Hello");
    KTAssertEqualObjects(Eval(@"post.author.name", data), @"Ana");
    KTAssertEqualObjects(Eval(@"post.fullTitle", data), @"Hello by Ana");
    KTAssertEqualObjects(Eval(@"post.published", data), @"true");
    KTAssertEqualObjects(Eval(@"post.views + 1", data), @"13");
    KTAssertEqualObjects(Eval(@"post?.author?.name", data), @"Ana");
}

KAMO_TEST(MissingValuesAreNilNotExceptions) {
    NSDictionary *data = @{@"user": @{@"name": @"Ana"}, @"items": @[@1], @"post": SamplePost()};
    KTAssertEqualObjects(Eval(@"nothing.at.all", data), @"");
    KTAssertEqualObjects(Eval(@"user.missing.deeper", data), @"");
    KTAssertEqualObjects(Eval(@"items[5]", data), @"");
    KTAssertEqualObjects(Eval(@"items[-1]", data), @"");
    KTAssertEqualObjects(Eval(@"post.noSuchProperty", data), @"");
    KTAssertEqualObjects(Eval(@"post.title.foo", data), @"");
    KTAssertEqualObjects(Eval(@"post[0]", data), @"");
}

KAMO_TEST(MemoryManagementKeysAreRefused) {
    KVTestPost *post = SamplePost();
    NSDictionary *data = @{@"post": post};
    for (NSString *key in @[@"release", @"retain", @"autorelease", @"dealloc", @"copy", @"mutableCopy",
                            @"init", @"new", @"newPost", @"copyWithZone"]) {
        NSString *source = [NSString stringWithFormat:@"[{{ post.%@ }}]", key];
        KTAssertEqualObjects(KVRender(Engine(), source, data), @"[]");
    }
    // Words that merely start like a family are fine.
    KTAssertEqualObjects(Eval(@"{ newsletter: 1, copyright: 2, initials: 3 }.copyright", nil), @"2");
    KTAssertEqualObjects(post.title, @"Hello");
}

KAMO_TEST(GetterExceptionsBecomeRenderErrors) {
    NSError *error = KVRenderError(Engine(), @"line one\n{{ post.explode }}", @{@"post": SamplePost()});
    KTAssertEqual(error.code, KamoViewErrorRender);
    KTAssertContains(error.localizedDescription, @"<inline>:2:");
    KTAssertContains(error.localizedDescription, @"boom");
}

KAMO_TEST(ArithmeticAndConcatenation) {
    KTAssertEqualObjects(Eval(@"1 + 2 * 3", nil), @"7");
    KTAssertEqualObjects(Eval(@"(1 + 2) * 3", nil), @"9");
    KTAssertEqualObjects(Eval(@"7 / 2", nil), @"3.5");
    KTAssertEqualObjects(Eval(@"6 / 3", nil), @"2");
    KTAssertEqualObjects(Eval(@"7 % 3", nil), @"1");
    KTAssertEqualObjects(Eval(@"10 - 2 - 3", nil), @"5");
    KTAssertEqualObjects(Eval(@"-x + +'4'", @{@"x": @3}), @"1");
    KTAssertEqualObjects(Eval(@"'a' + 1 + 2", nil), @"a12");
    KTAssertEqualObjects(Eval(@"1 + 2 + 'a'", nil), @"3a");
    KTAssertEqualObjects(Eval(@"'n=' + missing", nil), @"n=");
    KTAssertEqualObjects(Eval(@"missing + 1", nil), @"1");
    KTAssertEqualObjects(Eval(@"'3' * 2", nil), @"6");
    KTAssertEqualObjects(Eval(@"9223372036854775807 + 1", nil), @"9223372036854775808");
    KTAssertEqualObjects(Eval(@"([1] + [2]).length", nil), @"2");
}

KAMO_TEST(ArithmeticErrors) {
    NSError *error = KVRenderError(Engine(), @"{{ 1 / 0 }}", nil);
    KTAssertContains(error.localizedDescription, @"division by zero");
    error = KVRenderError(Engine(), @"{{ 1 % 0 }}", nil);
    KTAssertContains(error.localizedDescription, @"division by zero");
    error = KVRenderError(Engine(), @"{{ 'abc' * 2 }}", nil);
    KTAssertContains(error.localizedDescription, @"cannot apply '*' to string and number");
    error = KVRenderError(Engine(), @"{{ -items }}", (@{@"items": @[]}));
    KTAssertContains(error.localizedDescription, @"unary '-'");
}

KAMO_TEST(ComparisonsAndEquality) {
    KTAssertEqualObjects(Eval(@"1 < 2 && 2 <= 2 && 3 > 2 && 3 >= 3", nil), @"true");
    KTAssertEqualObjects(Eval(@"'a' < 'b'", nil), @"true");
    KTAssertEqualObjects(Eval(@"'10' > 9", nil), @"true");
    KTAssertEqualObjects(Eval(@"missing < 1", nil), @"false");
    KTAssertEqualObjects(Eval(@"5 == '5'", nil), @"true");
    KTAssertEqualObjects(Eval(@"5 === '5'", nil), @"false");
    KTAssertEqualObjects(Eval(@"5 !== '5'", nil), @"true");
    KTAssertEqualObjects(Eval(@"'' == 0", nil), @"false");
    KTAssertEqualObjects(Eval(@"missing == null", nil), @"true");
    KTAssertEqualObjects(Eval(@"n == null", @{@"n": [NSNull null]}), @"true");
    KTAssertEqualObjects(Eval(@"'a' != 'b'", nil), @"true");
    KTAssertEqualObjects(Eval(@"[1, 2] == [1, 2]", nil), @"true");
    NSDate *now = [NSDate date];
    KTAssertEqualObjects(Eval(@"a < b", (@{@"a": now, @"b": [now dateByAddingTimeInterval:1]})), @"true");
}

KAMO_TEST(LogicalOperatorsReturnOperands) {
    KTAssertEqualObjects(Eval(@"title || 'Untitled'", nil), @"Untitled");
    KTAssertEqualObjects(Eval(@"title || 'Untitled'", @{@"title": @"Hi"}), @"Hi");
    KTAssertEqualObjects(Eval(@"user && user.name", @{@"user": @{@"name": @"Ana"}}), @"Ana");
    KTAssertEqualObjects(Eval(@"count ?? 'none'", @{@"count": @0}), @"0");
    KTAssertEqualObjects(Eval(@"count ?? 'none'", nil), @"none");
    KTAssertEqualObjects(Eval(@"true and not false", nil), @"true");
    KTAssertEqualObjects(Eval(@"false or !''", nil), @"true");
    KTAssertEqualObjects(Eval(@"!items", (@{@"items": @[]})), @"true");
    // && binds tighter than ||.
    KTAssertEqualObjects(Eval(@"true || false && false", nil), @"true");
    // Short-circuit: the helper call on the right is never evaluated.
    KTAssertEqualObjects(Eval(@"false && noSuchHelper()", nil), @"false");
}

KAMO_TEST(TernaryAndPrecedence) {
    KTAssertEqualObjects(Eval(@"n > 1 ? 'many' : n == 1 ? 'one' : 'none'", @{@"n": @1}), @"one");
    KTAssertEqualObjects(Eval(@"1 + 2 == 3 ? 'yes' : 'no'", nil), @"yes");
    KTAssertEqualObjects(Eval(@"a ?.5 : 1", @{@"a": @YES}), @"0.5");
    KTAssertEqualObjects(Eval(@"!true == false", nil), @"true");
    KTAssertEqualObjects(Eval(@"-2 * -3", nil), @"6");
}

KAMO_TEST(Truthiness) {
    NSString *source = @"@if(v)\nT\n@else\nF\n@end\n";
    NSArray *falsy = @[[NSNull null], @NO, @0, @0.0, @"", @[], @{}, [NSSet set]];
    for (id value in falsy) {
        KTAssertEqualObjects(KVRender(Engine(), source, @{@"v": value}), @"F\n");
    }
    KTAssertEqualObjects(KVRender(Engine(), source, nil), @"F\n");
    NSArray *truthy = @[@YES, @1, @(-1), @"0", @" ", @[@0], @{@"a": @1}, [NSDate date], SamplePost()];
    for (id value in truthy) {
        KTAssertEqualObjects(KVRender(Engine(), source, @{@"v": value}), @"T\n");
    }
}

KAMO_TEST(ExpressionSyntaxErrorsHaveLines) {
    NSArray *bad = @[@"{{ 1 + }}", @"{{ a = 1 }}", @"{{ 'open }}", @"{{ (1 }}", @"{{ }}", @"{{ a b }}",
                     @"{{ user.name() }}", @"{{ 1a }}", @"{{ {a 1} }}", @"{{ # }}"];
    for (NSString *source in bad) {
        NSString *full = [@"ok\n\n" stringByAppendingString:source];
        NSError *error = KVRenderError(Engine(), full, nil);
        KTAssertEqual(error.code, KamoViewErrorSyntax);
        KTAssertContains(error.localizedDescription, @"<inline>:3:");
        KTAssertEqualObjects(error.userInfo[KamoViewErrorLineKey], @3);
    }
    NSError *error = KVRenderError(Engine(), @"{{ a = 1 }}", nil);
    KTAssertContains(error.localizedDescription, @"use == to compare");
}

KAMO_TEST(UnknownHelperIsRenderError) {
    NSError *error = KVRenderError(Engine(), @"\n{{ nope(1) }}", nil);
    KTAssertEqual(error.code, KamoViewErrorRender);
    KTAssertContains(error.localizedDescription, @"<inline>:2: unknown helper 'nope'");
}

KAMO_TEST(NumericPathSegmentsAreIndices) {
    NSDictionary *data = @{@"m": @[@[@"a", @"b"], @[@"c", @"d"]]};
    KTAssertEqualObjects(Eval(@"m.0.1", data), @"b");
    KTAssertEqualObjects(Eval(@"m.1.0", data), @"c");
    KTAssertEqualObjects(Eval(@"0.5 + 1", data), @"1.5");
}

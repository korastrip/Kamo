#import "KamoValidationTestSupport.h"
#import <KamoHTTP/KamoRequest.h>
#include <math.h>
#include <string.h>

#pragma mark - Presence

KAMO_TEST(RequiredByDefault) {
    KTAssertEqualObjects(KTRule(KamoV.string, nil), @"required");
    KTAssertEqualObjects(KTRule(KamoV.string, [NSNull null]), @"required");
    KTAssertEqualObjects(KTRule(KamoV.string, @""), @"required");
    KTAssertEqualObjects(KTRule(KamoV.number, @""), @"required");
    KTAssertEqualObjects(KTRule(KamoV.string.trim, @"   "), @"required");
    KTAssertNil(KTRule(KamoV.string, @"   "));
    KamoValidationErrors *errors = nil;
    [KamoValidator validateValue:nil schema:KamoV.string field:@"email" errors:&errors];
    KTAssertEqualObjects([errors firstMessageForField:@"email"], @"The email field is required");
}

KAMO_TEST(OptionalNullableAndDefault) {
    KamoObjectSchema *schema = KamoV.object(@{
        @"a": KamoV.string.optional,
        @"b": KamoV.string.nullable,
        @"c": KamoV.number.defaultTo(@10),
        @"d": KamoV.string.optional,
    });
    NSDictionary *out = nil;
    KTAssertNil(KTValidate(schema, (@{@"a": @"", @"b": [NSNull null], @"d": @"x"}), &out));
    KTAssertEqualObjects(out, (@{@"b": [NSNull null], @"c": @10, @"d": @"x"}));
    KTAssertNil(KTValidate(schema, (@{@"b": @"", @"c": @"3"}), &out));
    KTAssertEqualObjects(out, (@{@"b": [NSNull null], @"c": @3}));
    // Present values are still validated.
    KTAssertEqualObjects(KTValidate(schema, (@{@"c": @"abc"}), nil).all.firstObject.rule, @"number");
}

KAMO_TEST(SchemasAreImmutable) {
    KamoStringSchema *base = KamoV.string;
    KamoStringSchema *optional = base.optional;
    KamoStringSchema *longer = base.minLength(5);
    KTAssertTrue(optional.isOptional);
    KTAssertFalse(base.isOptional);
    KTAssertTrue(base.nullable.isNullable);
    KTAssertNil(KTRule(base, @"abc"));
    KTAssertEqualObjects(KTRule(longer, @"abc"), @"minLength");
    KTAssertEqualObjects(KTRule(base, nil), @"required");
    KTAssertNil(KTRule(optional, nil));
    KTAssertNil(KTRule(longer.optional, nil));
}

#pragma mark - Strings

KAMO_TEST(StringTypeAndTransforms) {
    KTAssertEqualObjects(KTRule(KamoV.string, @42), @"string");
    KTAssertEqualObjects(KTRule(KamoV.string, @YES), @"string");
    KTAssertEqualObjects(KTRule(KamoV.string, @[@"a"]), @"string");
    KTAssertEqualObjects(KTCheck(KamoV.string.trim.toLowerCase, @"  HeLLo ", nil), @"hello");
    KTAssertEqualObjects(KTCheck(KamoV.string.toUpperCase, @"abc", nil), @"ABC");
    KTAssertEqualObjects(KTCheck(KamoV.string.escape, @"<a href=\"x\">Tom & 'Jerry'</a>", nil),
                         @"&lt;a href=&quot;x&quot;&gt;Tom &amp; &#39;Jerry&#39;&lt;/a&gt;");
    KTAssertEqualObjects(KTCheck(KamoV.string.escape, @"plain", nil), @"plain");
}

KAMO_TEST(StringLengthCountsCharacters) {
    KamoStringSchema *two = KamoV.string.fixedLength(2);
    KTAssertNil(KTRule(two, @"ab"));
    KTAssertNil(KTRule(two, @"e\u0301\u00e9"));        // decomposed + precomposed é
    KTAssertNil(KTRule(two, @"\U0001F600\U0001F680"));  // two emoji, 4 UTF-16 units
    KTAssertEqualObjects(KTRule(two, @"abc"), @"fixedLength");
    KTAssertEqualObjects(KTRule(KamoV.string.minLength(3), @"ab"), @"minLength");
    KTAssertNil(KTRule(KamoV.string.minLength(3), @"abc"));
    KTAssertEqualObjects(KTRule(KamoV.string.maxLength(3), @"abcd"), @"maxLength");
    KTAssertNil(KTRule(KamoV.string.maxLength(3), @"abc"));
    // trim runs first, so the length is checked on the trimmed value.
    KTAssertEqualObjects(KTRule(KamoV.string.trim.minLength(3), @"  ab  "), @"minLength");
}

KAMO_TEST(StringEmail) {
    KamoStringSchema *email = KamoV.string.email;
    for (NSString *ok in @[@"a@b.co", @"first.last+tag@sub.example.com", @"x_y-z@domain-name.io"]) {
        if (KTRule(email, ok)) KTFail(@"expected valid email: %@", ok);
    }
    for (NSString *bad in @[@"plain", @"a@b", @"@b.com", @"a@.com", @"a..b@c.com", @"a@b..com",
                            @"a b@c.com", @"a@-b.com", @".a@b.com", @"a@b.com.", @"a@b@c.com"]) {
        if (![KTRule(email, bad) isEqualToString:@"email"]) KTFail(@"expected invalid email: %@", bad);
    }
}

KAMO_TEST(StringFormats) {
    KTAssertNil(KTRule(KamoV.string.url, @"https://example.com/a?b=c"));
    KTAssertNil(KTRule(KamoV.string.url, @"http://localhost:3333"));
    KTAssertEqualObjects(KTRule(KamoV.string.url, @"example.com"), @"url");
    KTAssertEqualObjects(KTRule(KamoV.string.url, @"http://exa mple.com"), @"url");
    KTAssertEqualObjects(KTRule(KamoV.string.url, @"mailto:a@b.com"), @"url");
    KTAssertEqualObjects(KTRule(KamoV.string.url, @"javascript://example.com/%0Aalert(1)"), @"url");
    KTAssertEqualObjects(KTRule(KamoV.string.url, @"JAVASCRIPT://example.com/x"), @"url");
    KTAssertEqualObjects(KTRule(KamoV.string.url, @"data://example.com/x"), @"url");
    KTAssertEqualObjects(KTRule(KamoV.string.url, @"https:///nohost"), @"url");
    KTAssertNil(KTRule(KamoV.string.url, @"HTTPS://Example.com"));
    KTAssertNil(KTRule(KamoV.string.url, @"ftps://files.example.com/a.zip"));

    KTAssertNil(KTRule(KamoV.string.uuid, @"123e4567-e89b-12d3-a456-426614174000"));
    KTAssertEqualObjects(KTRule(KamoV.string.uuid, @"123e4567e89b12d3a456426614174000"), @"uuid");

    KTAssertNil(KTRule(KamoV.string.regex(@"^[a-z]+-[0-9]+$"), @"abc-12"));
    KTAssertEqualObjects(KTRule(KamoV.string.regex(@"^[a-z]+-[0-9]+$"), @"abc-x"), @"regex");
    KTAssertNil(KTRule(KamoV.string.regex(@"[0-9]"), @"abc1def"));
    KTAssertThrows(KamoV.string.regex(@"(unclosed"));

    KTAssertNil(KTRule(KamoV.string.alpha, @"Zo\u00eb"));
    KTAssertEqualObjects(KTRule(KamoV.string.alpha, @"abc1"), @"alpha");
    KTAssertNil(KTRule(KamoV.string.alphaNumeric, @"abc123"));
    KTAssertEqualObjects(KTRule(KamoV.string.alphaNumeric, @"abc 123"), @"alphaNumeric");

    KTAssertNil(KTRule(KamoV.string.startsWith(@"ka"), @"kamo"));
    KTAssertEqualObjects(KTRule(KamoV.string.startsWith(@"ka"), @"mako"), @"startsWith");
    KTAssertNil(KTRule(KamoV.string.endsWith(@"mo"), @"kamo"));
    KTAssertEqualObjects(KTRule(KamoV.string.endsWith(@"mo"), @"mako"), @"endsWith");
}

KAMO_TEST(StringComparisons) {
    KTAssertNil(KTRule(KamoV.string.in(@[@"a", @"b"]), @"a"));
    KTAssertEqualObjects(KTRule(KamoV.string.in(@[@"a", @"b"]), @"c"), @"in");
    KTAssertNil(KTRule(KamoV.string.notIn(@[@"admin"]), @"bob"));
    KTAssertEqualObjects(KTRule(KamoV.string.notIn(@[@"admin"]), @"admin"), @"notIn");

    KamoObjectSchema *schema = KamoV.object(@{
        @"password": KamoV.string.confirmed,
        @"email": KamoV.string,
        @"backup": KamoV.string.notSameAs(@"email").optional,
        @"repeat": KamoV.string.sameAs(@"email").optional,
    });
    NSDictionary *out = nil;
    KTAssertNil(KTValidate(schema, (@{@"password": @"s3cret!", @"password_confirmation": @"s3cret!",
                                     @"email": @"a@b.co", @"backup": @"c@d.co", @"repeat": @"a@b.co"}), &out));
    KTAssertEqualObjects(out, (@{@"password": @"s3cret!", @"email": @"a@b.co", @"backup": @"c@d.co", @"repeat": @"a@b.co"}));

    KamoValidationErrors *errors = KTValidate(schema, (@{@"password": @"s3cret!", @"password_confirmation": @"other",
                                                         @"email": @"a@b.co", @"backup": @"a@b.co", @"repeat": @"x"}), nil);
    KTAssertEqualObjects([errors.all valueForKey:@"rule"], (@[@"notSameAs", @"confirmed", @"sameAs"]));
    KTAssertEqualObjects([errors firstMessageForField:@"password"], @"The password field and its confirmation do not match");
    KTAssertEqualObjects([errors firstMessageForField:@"repeat"], @"The repeat field and email field must match");
    // A missing confirmation fails too.
    errors = KTValidate(schema, (@{@"password": @"s3cret!", @"email": @"a@b.co"}), nil);
    KTAssertEqualObjects(errors.all.firstObject.rule, @"confirmed");
}

#pragma mark - Numbers

KAMO_TEST(NumberCoercion) {
    KTAssertEqualObjects(KTCheck(KamoV.number, @"42", nil), @42);
    KTAssertEqualObjects(KTCheck(KamoV.number, @" -7 ", nil), @(-7));
    KTAssertEqualObjects(KTCheck(KamoV.number, @"3.5", nil), @3.5);
    KTAssertEqualObjects(KTCheck(KamoV.number, @".5", nil), @0.5);
    KTAssertEqualObjects(KTCheck(KamoV.number, @"+1e3", nil), @1000);
    KTAssertEqualObjects(KTCheck(KamoV.number, @"2.0", nil), @2);
    KTAssertEqualObjects(KTCheck(KamoV.number, @12, nil), @12);
    KTAssertEqualObjects(KTCheck(KamoV.number, @4.0, nil), @4);
    KTAssertEqualObjects(KTCheck(KamoV.number, @(9007199254740993LL), nil), @(9007199254740993LL));
    const char *type = [KTCheck(KamoV.number, @"42", nil) objCType];
    KTAssertTrue(type && type[0] != 'd' && type[0] != 'f');
    for (id bad in @[@"abc", @"0x10", @"inf", @"nan", @"1,5", @"1.2.3", @"-", @"1e", @"12abc", @YES, @NO,
                     @(NAN), @(INFINITY), @[@1], @{}, [NSDate date]]) {
        if (![KTRule(KamoV.number, bad) isEqualToString:@"number"]) KTFail(@"expected number failure for %@", bad);
    }
}

KAMO_TEST(NumberRules) {
    KTAssertNil(KTRule(KamoV.number.min(18), @"18"));
    KTAssertEqualObjects(KTRule(KamoV.number.min(18), @"17"), @"min");
    KTAssertNil(KTRule(KamoV.number.max(5), @5));
    KTAssertEqualObjects(KTRule(KamoV.number.max(5), @5.5), @"max");
    KTAssertNil(KTRule(KamoV.number.between(1, 10), @"10"));
    KTAssertEqualObjects(KTRule(KamoV.number.between(1, 10), @"0"), @"between");
    KTAssertNil(KTRule(KamoV.number.positive, @"0.1"));
    KTAssertEqualObjects(KTRule(KamoV.number.positive, @"0"), @"positive");
    KTAssertNil(KTRule(KamoV.number.negative, @"-1"));
    KTAssertEqualObjects(KTRule(KamoV.number.negative, @"0"), @"negative");
    KTAssertNil(KTRule(KamoV.number.integer, @"12"));
    KTAssertEqualObjects(KTRule(KamoV.number.integer, @"12.5"), @"integer");
    KTAssertNil(KTRule(KamoV.number.decimal(2), @"19.99"));
    KTAssertNil(KTRule(KamoV.number.decimal(2), @"19.9"));
    KTAssertNil(KTRule(KamoV.number.decimal(2), @0.1));
    KTAssertEqualObjects(KTRule(KamoV.number.decimal(2), @"19.999"), @"decimal");
    KTAssertNil(KTRule(KamoV.number.in(@[@1, @2]), @"2"));
    KTAssertEqualObjects(KTRule(KamoV.number.in(@[@1, @2]), @"3"), @"in");
    KTAssertEqualObjects(KTRule(KamoV.number.notIn(@[@0]), @"0"), @"notIn");

    KamoValidationErrors *errors = nil;
    [KamoValidator validateValue:@"2.5" schema:KamoV.number.between(3, 7.5) field:@"n" errors:&errors];
    KTAssertEqualObjects([errors firstMessageForField:@"n"], @"The n field must be between 3 and 7.5");

    KamoObjectSchema *schema = KamoV.object(@{@"pin": KamoV.number.confirmed, @"max": KamoV.number,
                                              @"min": KamoV.number.notSameAs(@"max")});
    KTAssertNil(KTValidate(schema, (@{@"pin": @"1234", @"pin_confirmation": @1234, @"min": @"1", @"max": @"2"}), nil));
    errors = KTValidate(schema, (@{@"pin": @"1234", @"pin_confirmation": @"1235", @"min": @"2", @"max": @2}), nil);
    KTAssertEqualObjects([errors.all valueForKey:@"rule"], (@[@"notSameAs", @"confirmed"]));
}

#pragma mark - Booleans

KAMO_TEST(BooleanCoercion) {
    for (id yes in @[@"true", @"TRUE", @"1", @"on", @"yes", @YES, @1]) {
        if (![KTCheck(KamoV.boolean, yes, nil) isEqual:@YES]) KTFail(@"expected YES for %@", yes);
    }
    for (id no in @[@"false", @"0", @"off", @"No", @NO, @0]) {
        if (![KTCheck(KamoV.boolean, no, nil) isEqual:@NO]) KTFail(@"expected NO for %@", no);
    }
    for (id bad in @[@"maybe", @2, @"2", @[], @{}]) {
        if (![KTRule(KamoV.boolean, bad) isEqualToString:@"boolean"]) KTFail(@"expected boolean failure for %@", bad);
    }
    KTAssertEqualObjects(KTRule(KamoV.boolean.accepted, @"off"), @"accepted");
    KTAssertEqualObjects(KTRule(KamoV.boolean.accepted, nil), @"accepted");
    KTAssertNil(KTRule(KamoV.boolean.accepted, @"on"));
}

#pragma mark - Dates

KAMO_TEST(DateISO) {
    NSDictionary *cases = @{
        @"2026-12-18": @1797552000,
        @"2026-12-18T10:30:00Z": @1797589800,
        @"2026-12-18T10:30Z": @1797589800,
        @"2026-12-18 10:30": @1797589800,
        @"2026-12-18T10:30:00+01:00": @1797586200,
        @"2026-12-18T10:30:00-0230": @1797598800,
        @"2026-12-18T10:30:00.250Z": @1797589800.25,
        @"2024-02-29": @1709164800,
        @"1969-12-31T23:59:59Z": @(-1),
    };
    for (NSString *input in cases) {
        NSDate *date = KTCheck(KamoV.date, input, nil);
        if (date == nil || fabs(date.timeIntervalSince1970 - [cases[input] doubleValue]) > 0.0005) {
            KTFail(@"%@ parsed as %@ (%f), expected %@", input, date, date.timeIntervalSince1970, cases[input]);
        }
    }
    for (id bad in @[@"2026-02-29", @"2026-13-01", @"2026-00-10", @"2026-04-31", @"2026-12-18T24:00",
                     @"2026-12-18T10:60", @"18/12/2026", @"yesterday", @"2026-12-18T10:30:00+25:00", @12345, @[]]) {
        if (![KTRule(KamoV.date, bad) isEqualToString:@"date"]) KTFail(@"expected date failure for %@", bad);
    }
    NSDate *now = [NSDate date];
    KTAssertEqualObjects(KTCheck(KamoV.date, now, nil), now);
}

KAMO_TEST(DateFormatsAndComparisons) {
    KamoDateSchema *custom = KamoV.date.format(@"dd/MM/yyyy").format(@"yyyy-MM-dd");
    KTAssertEqual([KTCheck(custom, @"18/12/2026", nil) timeIntervalSince1970], 1797552000);
    KTAssertEqual([KTCheck(custom, @"2026-12-18", nil) timeIntervalSince1970], 1797552000);
    KTAssertEqualObjects(KTRule(custom, @"31/02/2026"), @"date");
    KTAssertEqualObjects(KTRule(custom, @"18/12/2026 extra"), @"date");
    KTAssertEqualObjects(KTRule(custom, @"12/18/2026"), @"date");

    NSDate *ref = [NSDate dateWithTimeIntervalSince1970:1797552000]; // 2026-12-18
    KTAssertNil(KTRule(KamoV.date.after(ref), @"2026-12-19"));
    KTAssertEqualObjects(KTRule(KamoV.date.after(ref), @"2026-12-18"), @"after");
    KTAssertNil(KTRule(KamoV.date.afterOrEqual(ref), @"2026-12-18"));
    KTAssertNil(KTRule(KamoV.date.before(ref), @"2026-12-17"));
    KTAssertEqualObjects(KTRule(KamoV.date.before(ref), @"2026-12-18"), @"before");
    KTAssertNil(KTRule(KamoV.date.beforeOrEqual(ref), @"2026-12-18"));

    KamoValidationErrors *errors = nil;
    [KamoValidator validateValue:@"2026-12-01" schema:KamoV.date.after(ref) field:@"starts" errors:&errors];
    KTAssertEqualObjects([errors firstMessageForField:@"starts"], @"The starts field must be a date after 2026-12-18");
}

#pragma mark - Enums

KAMO_TEST(EnumChoices) {
    KamoEnumSchema *status = KamoV.enumOf(@[@"draft", @"published"]);
    KTAssertEqualObjects(KTCheck(status, @"draft", nil), @"draft");
    KTAssertEqualObjects(KTRule(status, @"archived"), @"enum");
    KTAssertEqualObjects(KTRule(status, @1), @"enum");
    KamoEnumSchema *level = KamoV.enumOf(@[@1, @2, @3]);
    KTAssertEqualObjects(KTCheck(level, @"2", nil), @2);
    KTAssertEqualObjects(KTCheck(level, @3, nil), @3);
    KTAssertEqualObjects(KTRule(level, @"4"), @"enum");
    KamoValidationErrors *errors = nil;
    [KamoValidator validateValue:@"x" schema:KamoV.enumOf(@[@"a", @"b"]) field:@"kind" errors:&errors];
    KTAssertEqualObjects([errors firstMessageForField:@"kind"], @"The selected kind is invalid");
}

#pragma mark - Arrays

KAMO_TEST(ArrayItemsAndRules) {
    KamoArraySchema *ids = KamoV.array(KamoV.number.integer);
    KTAssertEqualObjects(KTCheck(ids, (@[@"1", @2, @"3"]), nil), (@[@1, @2, @3]));
    KTAssertEqualObjects(KTCheck(ids, (@{@"1": @"20", @"0": @"10", @"10": @"30"}), nil), (@[@10, @20, @30]));
    KTAssertEqualObjects(KTCheck(ids, @"5", nil), @[@5]);
    KTAssertEqualObjects(KTRule(ids, (@{@"a": @"1"})), @"array");
    KTAssertEqualObjects(KTRule(ids, [NSDate date]), @"array");

    KTAssertEqualObjects(KTRule(KamoV.array(KamoV.string).minLength(2), @[@"a"]), @"minLength");
    KTAssertEqualObjects(KTRule(KamoV.array(KamoV.string).maxLength(1), (@[@"a", @"b"])), @"maxLength");
    KTAssertEqualObjects(KTRule(KamoV.array(KamoV.string).fixedLength(1), (@[@"a", @"b"])), @"fixedLength");
    KTAssertEqualObjects(KTRule(KamoV.array(KamoV.string.optional).notEmpty, @[@""]), @"notEmpty");
    KTAssertEqualObjects(KTRule(KamoV.array(KamoV.string.trim).distinct, (@[@"a", @" a "])), @"distinct");
    KTAssertNil(KTRule(KamoV.array(KamoV.number).distinct, (@[@"1", @"2"])));
    // An empty array is present, not missing.
    KTAssertEqualObjects(KTCheck(KamoV.array(KamoV.string), @[], nil), @[]);
    // Nullable items keep their position as NSNull.
    KTAssertEqualObjects(KTCheck(KamoV.array(KamoV.string.nullable), (@[@"a", [NSNull null]]), nil), (@[@"a", [NSNull null]]));

    KamoValidationErrors *errors = nil;
    [KamoValidator validateValue:@[@"a"] schema:KamoV.array(KamoV.string).minLength(2) field:@"tags" errors:&errors];
    KTAssertEqualObjects([errors firstMessageForField:@"tags"], @"The tags field must have at least 2 items");
}

#pragma mark - Objects

KAMO_TEST(ObjectsKeepOnlyDeclaredKeys) {
    KamoObjectSchema *schema = KamoV.object(@{
        @"name": KamoV.string,
        @"address": KamoV.object(@{@"city": KamoV.string}),
    });
    NSDictionary *out = nil;
    KTAssertNil(KTValidate(schema, (@{@"name": @"Ana", @"admin": @YES, @"_csrf": @"t",
                                     @"address": @{@"city": @"Lyon", @"secret": @"x"}}), &out));
    KTAssertEqualObjects(out, (@{@"name": @"Ana", @"address": @{@"city": @"Lyon"}}));

    KTAssertNil(KTValidate(schema.allowUnknown, (@{@"name": @"Ana", @"extra": @1, @"address": @{@"city": @"Lyon"}}), &out));
    KTAssertEqualObjects(out[@"extra"], @1);

    KTAssertNil(KTValidate(schema.pick(@[@"name"]), (@{@"name": @"Ana"}), &out));
    KTAssertEqualObjects(out, (@{@"name": @"Ana"}));
    KamoValidationErrors *errors = KTValidate(schema.extend(@{@"age": KamoV.number}),
                                              (@{@"name": @"Ana", @"address": @{@"city": @"Lyon"}}), nil);
    KTAssertEqualObjects(errors.all.firstObject.field, @"age");
    KTAssertThrows(KamoV.object((@{@"bad": (id)@"not a schema"})));
    KTAssertEqualObjects([KamoSchema object:@{@"a": KamoV.string}].fields.allKeys, @[@"a"]);
}

KAMO_TEST(NestedErrorsUseDottedPaths) {
    KamoObjectSchema *schema = KamoV.object(@{
        @"address": KamoV.object(@{@"city": KamoV.string.trim, @"zip": KamoV.string.fixedLength(5)}),
        @"tags": KamoV.array(KamoV.string.maxLength(3)),
        @"items": KamoV.array(KamoV.object(@{@"name": KamoV.string, @"qty": KamoV.number.min(1)})),
        @"meta": KamoV.object(@{@"x": KamoV.string}).optional,
    });
    KamoValidationErrors *errors = KTValidate(schema, (@{
        @"address": @{@"city": @"  ", @"zip": @"123"},
        @"tags": @[@"ok", @"toolong"],
        @"items": @[@{@"name": @"a", @"qty": @"2"}, @{@"qty": @"0"}],
        @"meta": @"nope",
    }), nil);
    KTAssertEqualObjects([errors.all valueForKey:@"field"],
                         (@[@"address.city", @"address.zip", @"items.1.name", @"items.1.qty", @"meta", @"tags.1"]));
    KTAssertEqualObjects([errors.all valueForKey:@"rule"],
                         (@[@"required", @"fixedLength", @"required", @"min", @"object", @"maxLength"]));
    KTAssertEqualObjects([errors firstMessageForField:@"items.1.qty"], @"The items.1.qty field must be at least 1");
    KTAssertEqualObjects(errors.dictionary[@"tags.1"], @[@"The tags.1 field must not be greater than 3 characters"]);
    KTAssertTrue([errors hasErrorForField:@"address.zip"]);
    KTAssertFalse([errors hasErrorForField:@"address"]);
    KTAssertEqualObjects([errors messagesForField:@"nope"], @[]);
    KTAssertEqual(errors.count, 6);

    NSDictionary *out = nil;
    KTAssertNil(KTValidate(schema, (@{@"address": @{@"city": @" Lyon ", @"zip": @"69001"}, @"tags": @[],
                                     @"items": @{@"0": @{@"name": @"a", @"qty": @"3", @"price": @"9"}}}), &out));
    KTAssertEqualObjects(out, (@{@"address": @{@"city": @"Lyon", @"zip": @"69001"}, @"tags": @[],
                                 @"items": @[@{@"name": @"a", @"qty": @3}]}));
}

#pragma mark - Files

KAMO_TEST(FileRules) {
    KamoUploadedFile *png = [[KamoUploadedFile alloc] initWithFieldName:@"avatar" filename:@"me.PNG"
                                                            contentType:@"image/png"
                                                                   data:[NSMutableData dataWithLength:100]];
    KTAssertEqualObjects(KTCheck(KamoV.file.maxSize(100).extensions(@[@"png", @".jpg"]), png, nil), png);
    KTAssertEqualObjects(KTRule(KamoV.file.maxSize(99), png), @"maxSize");
    KTAssertEqualObjects(KTRule(KamoV.file.extensions(@[@"jpg"]), png), @"extensions");
    KTAssertEqualObjects(KTRule(KamoV.file, @"me.png"), @"file");
}

#pragma mark - Robustness

KAMO_TEST(UnexpectedTypesNeverCrash) {
    NSArray *schemas = @[KamoV.string.trim.email.minLength(2).in(@[@"a"]).confirmed, KamoV.number.min(1).decimal(2),
                         KamoV.boolean.accepted, KamoV.date.after([NSDate date]), KamoV.date.format(@"yyyy"),
                         KamoV.enumOf(@[@"a", @1]), KamoV.array(KamoV.number).distinct,
                         KamoV.object(@{@"a": KamoV.string}), KamoV.file.maxSize(1), KamoV.any,
                         KamoV.array(KamoV.object(@{@"a": KamoV.array(KamoV.boolean)}))];
    NSArray *values = @[@"", @" ", @"x", @0, @(-1.5), @YES, [NSNull null], [NSData dataWithBytes:"ab" length:2],
                        [NSDate date], @[], @[[NSNull null], @{}], @{}, @{@"a": @[@{@"a": @"zz"}]},
                        @{@1: @"non-string key"}, @{@"0": @"x", @"1": @"y"}, [NSObject new], @(NAN)];
    for (KamoSchema *schema in schemas) {
        for (id value in values) {
            KTAssertNoThrow([KamoValidator validateValue:value schema:schema field:@"f" errors:NULL]);
            KTAssertNoThrow([KamoValidator validate:@{@"f": value} schema:KamoV.object(@{@"f": schema}) error:NULL]);
        }
    }
    // Non-dictionary roots validate as empty input.
    KamoObjectSchema *schema = KamoV.object(@{@"a": KamoV.string, @"b": KamoV.string.optional});
    for (id root in @[@"string", @[@1], [NSNull null], @42]) {
        KamoValidationErrors *errors = KTValidate(schema, root, nil);
        KTAssertEqualObjects([errors.all valueForKey:@"field"], @[@"a"]);
    }
    KTAssertEqualObjects([KTValidate(schema, nil, nil).all valueForKey:@"rule"], @[@"required"]);
    NSDictionary *out = nil;
    KTAssertNil(KTValidate(KamoV.object(@{}), nil, &out));
    KTAssertEqualObjects(out, @{});
}

// Steps must keep what they need and free it with the schema (a stack block
// retained by ARC leaks on GNUstep; an unretained capture would crash).
KAMO_TEST(SchemaStepsAreReleasedWithTheSchema) {
    __weak id weakCanary = nil;
    @autoreleasepool {
        NSObject *canary = [NSObject new];
        weakCanary = canary;
        KamoSchema *schema = KamoV.string.trim.minLength(2).maxLength(5)
            .rule(@"canary", ^NSString *(id value, KamoField *field) { return canary ? nil : @"gone"; })
            .transform(^id(id value, KamoField *field) { return [value stringByAppendingString:@"!"]; });
        KamoSchema *list = KamoV.array(KamoV.number.min(1)).minLength(1);
        KamoSchema *date = KamoV.date.after([NSDate dateWithTimeIntervalSince1970:0]);
        canary = nil;
        KTAssertNotNil(weakCanary);
        KamoValidationErrors *errors = nil;
        KTAssertEqualObjects([KamoValidator validateValue:@" abc " schema:schema field:@"f" errors:&errors], @"abc!");
        KTAssertNil([KamoValidator validateValue:@"a" schema:schema field:@"f" errors:&errors]);
        KTAssertEqualObjects([KamoValidator validateValue:@[ @2 ] schema:list field:@"l" errors:&errors], (@[ @2 ]));
        KTAssertNil([KamoValidator validateValue:@[ @0 ] schema:list field:@"l" errors:&errors]);
        KTAssertNotNil([KamoValidator validateValue:@"2020-01-01" schema:date field:@"d" errors:&errors]);
    }
    KTAssertNil(weakCanary);
}

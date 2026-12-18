#import "KamoValidationTestSupport.h"

#pragma mark - Custom rules and hooks

KAMO_TEST(CustomRulesReturnMessages) {
    KamoObjectSchema *schema = KamoV.object(@{
        @"slug": KamoV.string.rule(@"slug", ^NSString *(id value, KamoField *field) {
            return [value rangeOfString:@" "].location == NSNotFound ? nil : @"The {{ field }} must not contain spaces";
        }),
        @"even": KamoV.number.rule(@"even", ^NSString *(id value, KamoField *field) {
            return [value integerValue] % 2 == 0 ? nil : @"";
        }),
    });
    NSDictionary *out = nil;
    KTAssertNil(KTValidate(schema, (@{@"slug": @"hello-world", @"even": @"4"}), &out));
    KTAssertEqualObjects(out, (@{@"slug": @"hello-world", @"even": @4}));

    KamoValidationErrors *errors = KTValidate(schema, (@{@"slug": @"hello world", @"even": @"3"}), nil);
    KTAssertEqualObjects([errors firstMessageForField:@"slug"], @"The slug must not contain spaces");
    KTAssertEqualObjects(errors.all[0].rule, @"even");
    KTAssertEqualObjects([errors firstMessageForField:@"even"], @"The even field is invalid");

    // An empty message picks up the tables for the rule name.
    errors = KTValidate(schema.messages(@{@"even": @"{{ field }} must be even"}), (@{@"slug": @"a", @"even": @"3"}), nil);
    KTAssertEqualObjects([errors firstMessageForField:@"even"], @"even must be even");
}

KAMO_TEST(CustomRulesSeeFieldContextAndMeta) {
    __block NSString *seenPath = nil, *seenName = nil;
    __block id seenSibling = nil, seenMeta = nil, seenRoot = nil;
    KamoObjectSchema *schema = KamoV.object(@{
        @"user": KamoV.object(@{
            @"role": KamoV.string,
            @"email": KamoV.string.rule(@"probe", ^NSString *(id value, KamoField *field) {
                seenPath = field.path;
                seenName = field.name;
                seenSibling = [field sibling:@"role"];
                seenMeta = field.meta[@"userId"];
                seenRoot = field.root;
                return nil;
            }),
        }),
    });
    NSDictionary *input = @{@"user": @{@"email": @"a@b.co", @"role": @"admin"}};
    KTAssertNotNil([KamoValidator validate:input schema:schema meta:@{@"userId": @7} error:NULL]);
    KTAssertEqualObjects(seenPath, @"user.email");
    KTAssertEqualObjects(seenName, @"email");
    KTAssertEqualObjects(seenSibling, @"admin");
    KTAssertEqualObjects(seenMeta, @7);
    KTAssertEqualObjects(seenRoot, input);
}

KAMO_TEST(TransformsRunInOrder) {
    KamoStringSchema *schema = KamoV.string.trim.transform(^id(id value, KamoField *field) {
        return [value stringByReplacingOccurrencesOfString:@" " withString:@"-"];
    }).toLowerCase.maxLength(11);
    KTAssertEqualObjects(KTCheck(schema, @"  Hello World ", nil), @"hello-world");
    KTAssertEqualObjects(KTCheck(KamoV.any.transform(^id(id value, KamoField *field) { return nil; }), @5, nil), @5);
    // Rules after a failing one do not run.
    __block BOOL ran = NO;
    KamoStringSchema *bail = KamoV.string.minLength(5).rule(@"later", ^NSString *(id value, KamoField *field) {
        ran = YES;
        return nil;
    });
    KTAssertEqualObjects(KTRule(bail, @"abc"), @"minLength");
    KTAssertFalse(ran);
}

KAMO_TEST(UniqueAndExistsHooks) {
    NSSet *taken = [NSSet setWithObjects:@"taken@kamo.dev", nil];
    NSSet *categories = [NSSet setWithObjects:@1, @2, nil];
    KamoObjectSchema *schema = KamoV.object(@{
        @"email": KamoV.string.trim.toLowerCase.email.unique(^BOOL(id value, KamoField *field) {
            return ![taken containsObject:value];
        }),
        @"categoryId": KamoV.number.integer.exists(^BOOL(id value, KamoField *field) {
            return [categories containsObject:value];
        }),
    });
    KTAssertNil(KTValidate(schema, (@{@"email": @"New@Kamo.dev", @"categoryId": @"2"}), nil));
    KamoValidationErrors *errors = KTValidate(schema, (@{@"email": @" TAKEN@kamo.dev", @"categoryId": @"9"}), nil);
    KTAssertEqualObjects([errors.all valueForKey:@"rule"], (@[@"exists", @"unique"]));
    KTAssertEqualObjects([errors firstMessageForField:@"email"], @"The email has already been taken");
    KTAssertEqualObjects([errors firstMessageForField:@"categoryId"], @"The selected categoryId does not exist");
    // Lookups only run on values that passed the previous rules.
    __block NSUInteger calls = 0;
    KamoObjectSchema *counted = KamoV.object(@{@"email": KamoV.string.email.unique(^BOOL(id value, KamoField *field) {
        calls++;
        return YES;
    })});
    KTValidate(counted, @{@"email": @"not-an-email"}, nil);
    KTAssertEqual(calls, 0);
}

KAMO_TEST(RootRulesRunAfterFields) {
    KamoObjectSchema *schema = KamoV.object(@{@"start": KamoV.number, @"end": KamoV.number})
        .rule(@"range", ^NSString *(NSDictionary *value, KamoField *field) {
            return [value[@"start"] doubleValue] <= [value[@"end"] doubleValue] ? nil : @"start must be before end";
        });
    KTAssertNil(KTValidate(schema, (@{@"start": @"1", @"end": @"2"}), nil));
    KamoValidationErrors *errors = KTValidate(schema, (@{@"start": @"3", @"end": @"2"}), nil);
    KTAssertEqualObjects(errors.all.firstObject.field, @"");
    KTAssertEqualObjects(errors.all.firstObject.message, @"start must be before end");
    // Not run while fields are invalid.
    errors = KTValidate(schema, (@{@"start": @"x", @"end": @"2"}), nil);
    KTAssertEqualObjects([errors.all valueForKey:@"rule"], @[@"number"]);
}

#pragma mark - Messages

KAMO_TEST(SchemaMessageOverrides) {
    KamoObjectSchema *schema = KamoV.object(@{
        @"email": KamoV.string.email,
        @"name": KamoV.string.minLength(3),
        @"tags": KamoV.array(KamoV.string.maxLength(2)),
        @"password": KamoV.string.minLength(8),
    }).messages(@{
        @"email.required": @"We need your email",
        @"tags.*.maxLength": @"Tag {{ field }} is longer than {{ max }}",
        @"minLength": @"{{ field }} is too short (min {{ min }})",
    }).messages(@{@"password.minLength": @"Use at least {{min}} characters"})
      .fieldNames(@{@"name": @"full name", @"tags.*": @"tag"});

    KamoValidationErrors *errors = KTValidate(schema, (@{@"name": @"Al", @"tags": @[@"ok", @"long"], @"password": @"short"}), nil);
    KTAssertEqualObjects([errors firstMessageForField:@"email"], @"We need your email");
    KTAssertEqualObjects([errors firstMessageForField:@"name"], @"full name is too short (min 3)");
    KTAssertEqualObjects([errors firstMessageForField:@"tags.1"], @"Tag tag is longer than 2");
    KTAssertEqualObjects([errors firstMessageForField:@"password"], @"Use at least 8 characters");
    KTAssertEqual(schema.messageOverrides.count, 4);
}

KAMO_TEST(GlobalMessages) {
    [KamoValidator resetMessages];
    [KamoValidator setMessage:@"{{ field }} est obligatoire" forKey:@"required"];
    [KamoValidator setMessages:@{@"email.email": @"Adresse invalide", @"min": @"Au moins {{ min }} {{ unknown }}"}];
    KTAssertEqual([KamoValidator messages].count, 3);

    KamoObjectSchema *schema = KamoV.object(@{@"email": KamoV.string.email, @"name": KamoV.string, @"age": KamoV.number.min(18)});
    KamoValidationErrors *errors = KTValidate(schema, (@{@"email": @"nope", @"age": @"3"}), nil);
    KTAssertEqualObjects([errors firstMessageForField:@"name"], @"name est obligatoire");
    KTAssertEqualObjects([errors firstMessageForField:@"email"], @"Adresse invalide");
    KTAssertEqualObjects([errors firstMessageForField:@"age"], @"Au moins 18 {{ unknown }}");

    // Schema overrides win over the global table.
    errors = KTValidate(schema.messages(@{@"required": @"Missing!"}), (@{@"email": @"a@b.co", @"age": @"20"}), nil);
    KTAssertEqualObjects([errors firstMessageForField:@"name"], @"Missing!");

    [KamoValidator resetMessages];
    errors = KTValidate(schema, (@{@"email": @"a@b.co", @"age": @"20"}), nil);
    KTAssertEqualObjects([errors firstMessageForField:@"name"], @"The name field is required");
}

KAMO_TEST(ErrorsViews) {
    KamoObjectSchema *schema = KamoV.object(@{@"email": KamoV.string.email, @"name": KamoV.string});
    NSError *error = nil;
    KTAssertNil([KamoValidator validate:@{@"email": @"x"} schema:schema error:&error]);
    KTAssertEqualObjects(error.domain, KamoValidationErrorDomain);
    KTAssertEqual(error.code, KamoValidationErrorFailed);
    KTAssertEqualObjects(error.localizedDescription, @"The email field must be a valid email address");
    KamoValidationErrors *errors = error.userInfo[KamoValidationErrorsKey];
    KTAssertEqualObjects([errors JSONRepresentation], (@[
        @{@"field": @"email", @"rule": @"email", @"message": @"The email field must be a valid email address"},
        @{@"field": @"name", @"rule": @"required", @"message": @"The name field is required"},
    ]));
    KTAssertEqualObjects(errors.dictionary, (@{@"email": @[@"The email field must be a valid email address"],
                                               @"name": @[@"The name field is required"]}));
    KTAssertNotNil([NSJSONSerialization dataWithJSONObject:[errors JSONRepresentation] options:0 error:NULL]);
    // NULL error pointers are fine.
    KTAssertNil([KamoValidator validate:@{} schema:schema error:NULL]);
    KTAssertNil([KamoValidator validateValue:nil schema:KamoV.string field:@"x" errors:NULL]);
}

#pragma mark - Thread safety

KAMO_TEST(SchemasAreSafeToShareBetweenThreads) {
    KamoObjectSchema *schema = KamoV.object(@{
        @"email": KamoV.string.trim.toLowerCase.email.maxLength(255),
        @"code": KamoV.string.regex(@"^[A-Z]{3}-[0-9]{3}$"),
        @"age": KamoV.number.integer.min(18),
        @"born": KamoV.date,
        @"day": KamoV.date.format(@"dd/MM/yyyy"),
        @"tags": KamoV.array(KamoV.string.trim.minLength(2)).distinct,
        @"address": KamoV.object(@{@"city": KamoV.string.alpha}),
    }).messages(@{@"min": @"{{ field }} >= {{ min }}"});

    NSDictionary *valid = @{@"email": @" ME@Kamo.dev ", @"code": @"ABC-123", @"age": @"30", @"born": @"1990-05-01",
                            @"day": @"01/05/1990", @"tags": @[@"objc", @"web"], @"address": @{@"city": @"Paris"}};
    NSDictionary *invalid = @{@"email": @"me@", @"code": @"abc", @"age": @"12", @"born": @"1990-02-30",
                              @"day": @"31/02/1990", @"tags": @[@"x", @"x"], @"address": @{@"city": @"P4ris"}};
    NSDictionary *expected = nil;
    KTAssertNil(KTValidate(schema, valid, &expected));
    NSArray *expectedErrors = [KTValidate(schema, invalid, nil) JSONRepresentation];
    KTAssertEqual(expectedErrors.count, 8); // tags.0 and tags.1 both fail minLength

    __block NSInteger mismatches = 0;
    NSObject *lock = [NSObject new];
    dispatch_apply(4000, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t i) {
        @autoreleasepool {
            BOOL ok;
            if (i % 2 == 0) {
                NSDictionary *out = nil;
                ok = KTValidate(schema, valid, &out) == nil && [out isEqual:expected];
            } else {
                ok = [[KTValidate(schema, invalid, nil) JSONRepresentation] isEqual:expectedErrors];
            }
            if (!ok) {
                @synchronized (lock) { mismatches++; }
            }
        }
    });
    KTAssertEqual(mismatches, 0);
}

KAMO_TEST(BuildingSchemasConcurrently) {
    KamoStringSchema *base = KamoV.string.trim;
    __block NSInteger failures = 0;
    NSObject *lock = [NSObject new];
    dispatch_apply(1000, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t i) {
        KamoStringSchema *derived = base.minLength(i % 10).optional;
        NSString *value = [@"" stringByPaddingToLength:(i % 10) withString:@"a" startingAtIndex:0];
        BOOL ok = KTRule(derived, value) == nil && KTRule(base, nil) != nil;
        if (!ok) {
            @synchronized (lock) { failures++; }
        }
    });
    KTAssertEqual(failures, 0);
}

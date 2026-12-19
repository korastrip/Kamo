#import "KamoTest.h"
#import "ORMFixtures.h"

static KamoDatabase *SeededDatabase(void) {
    KamoDatabase *db = ORMSetUpDatabase();
    KamoQuery *users = [KamoQuery table:@"users"];
    [users insert:@{@"email": @"ada@example.com", @"name": @"Ada"}];
    [users insert:@{@"email": @"bob@example.com", @"name": @"Bob"}];
    NSArray *posts = @[
        @[@1, @"First", @10, @1],
        @[@1, @"Second", @5, @0],
        @[@2, @"Third", @50, @1],
        @[@2, @"Fourth", @0, @0],
        @[@1, @"Fifth", @7, @1],
    ];
    for (NSArray *p in posts) {
        [[KamoQuery table:@"posts"] insert:@{@"user_id": p[0], @"title": p[1], @"views": p[2], @"published": p[3]}];
    }
    return db;
}

KAMO_TEST(QueryCompilesSQLWithBindings) {
    ORMSetUpDatabase();
    KamoQuery *q = [[[[[[KamoQuery table:@"posts"] where:@"published" equals:@YES]
                        where:@"views" op:@">=" value:@10]
                       orWhereNull:@"slug"]
                      orderByDesc:@"created_at"]
                     limit:5];
    [q offset:10];
    KTAssertEqualObjects(q.SQL, @"SELECT \"posts\".* FROM \"posts\" WHERE \"published\" = ? AND \"views\" >= ? OR \"slug\" IS NULL ORDER BY \"created_at\" DESC LIMIT 5 OFFSET 10");
    KTAssertEqualObjects(q.bindings, (@[@YES, @10]));

    KamoQuery *grouped = [[[KamoQuery table:@"posts"] where:@"user_id" equals:@1] whereGroup:^(KamoQuery *g) {
        [[g where:@"title" op:@"like" value:@"F%"] orWhereIn:@"id" values:@[@3, @4]];
    }];
    KTAssertEqualObjects(grouped.SQL, @"SELECT \"posts\".* FROM \"posts\" WHERE \"user_id\" = ? AND (\"title\" LIKE ? OR \"id\" IN (?, ?))");
    KTAssertEqualObjects(grouped.bindings, (@[@1, @"F%", @3, @4]));

    KamoQuery *select = [[[KamoQuery table:@"posts"] select:@[@"posts.id", @"users.name as author"]]
                         join:@"users" on:@"users.id" equals:@"posts.user_id"];
    KTAssertEqualObjects(select.SQL, @"SELECT \"posts\".\"id\", \"users\".\"name\" AS \"author\" FROM \"posts\" INNER JOIN \"users\" ON \"users\".\"id\" = \"posts\".\"user_id\"");

    KamoQuery *offsetOnly = [[KamoQuery table:@"posts"] offset:3];
    KTAssertEqualObjects(offsetOnly.SQL, @"SELECT \"posts\".* FROM \"posts\" LIMIT -1 OFFSET 3");
}

KAMO_TEST(QueryRejectsUnsafeIdentifiersAndOperators) {
    ORMSetUpDatabase();
    KamoQuery *q = [KamoQuery table:@"posts"];
    KTAssertThrows([q where:@"title; DROP TABLE posts" equals:@1]);
    KTAssertThrows([q where:@"title\" = 1 --" equals:@1]);
    KTAssertThrows([q where:@"title" op:@"= 1 OR 1 =" value:@1]);
    KTAssertThrows([q orderBy:@"title" direction:@"asc; DROP TABLE posts"]);
    KTAssertThrows([q select:@[@"(SELECT 1)"]]);
    KTAssertThrows([KamoQuery table:@"posts p"]);
    KTAssertThrows([q join:@"users" on:@"1=1" equals:@"posts.id"]);

    // Values are bound, never interpolated.
    NSArray *rows = [[[KamoQuery table:@"posts"] where:@"title" equals:@"x' OR '1'='1"] all];
    KTAssertEqual(rows.count, 0);
    KTAssertTrue([[KamoDatabase defaultDatabase] tableExists:@"posts"]);
}

KAMO_TEST(QueryReturnsDictionariesForTables) {
    SeededDatabase();
    NSArray<NSDictionary *> *rows = [[[[KamoQuery table:@"posts"] where:@"published" equals:@YES] orderBy:@"views"] all];
    KTAssertEqualObjects([rows valueForKey:@"title"], (@[@"Fifth", @"First", @"Third"]));
    KTAssertTrue([rows.firstObject isKindOfClass:[NSDictionary class]]);

    KTAssertEqual([[[KamoQuery table:@"posts"] where:@"user_id" equals:@1] count], 3);
    KTAssertTrue([[[KamoQuery table:@"posts"] where:@"views" op:@">" value:@40] exists]);
    KTAssertFalse([[[KamoQuery table:@"posts"] where:@"views" op:@">" value:@400] exists]);
    KTAssertEqualObjects([[[KamoQuery table:@"posts"] orderByDesc:@"views"] pluck:@"title"],
                         (@[@"Third", @"First", @"Fifth", @"Second", @"Fourth"]));
    KTAssertEqualObjects([[KamoQuery table:@"posts"] where:@"title" equals:@"Third"].first[@"views"], @50);
    KTAssertNil([[KamoQuery table:@"posts"] where:@"title" equals:@"Nope"].first);

    KTAssertEqual([[[KamoQuery table:@"posts"] whereIn:@"id" values:@[]] count], 0);
    KTAssertEqual([[[KamoQuery table:@"posts"] whereNotIn:@"id" values:@[]] count], 5);
    KTAssertEqual(([[[KamoQuery table:@"posts"] whereNotIn:@"id" values:@[@1, @2]] count]), 3);
    KTAssertEqual([[[KamoQuery table:@"posts"] whereNull:@"slug"] count], 5);
    KTAssertEqual([[[KamoQuery table:@"posts"] where:@"slug" equals:nil] count], 5);
    KTAssertEqual([[[KamoQuery table:@"posts"] where:@"slug" op:@"!=" value:nil] count], 0);
    KTAssertEqual([[[KamoQuery table:@"posts"] whereRaw:@"length(title) > ?" params:@[@5]] count], 2);

    NSArray *joined = [[[[[[KamoQuery table:@"posts"] select:@[@"posts.title", @"users.name as author"]]
                         join:@"users" on:@"users.id" equals:@"posts.user_id"]
                        where:@"users.name" equals:@"Bob"] orderBy:@"posts.id"] all];
    KTAssertEqualObjects(joined.firstObject, (@{@"title": @"Third", @"author": @"Bob"}));

    NSArray *aggregate = [[[KamoQuery table:@"posts"] select:@[@"user_id"]] selectRaw:@"SUM(views) AS total"].all;
    KTAssertEqual(aggregate.count, 1); // SUM without GROUP BY: one row
}

KAMO_TEST(QueryPaginates) {
    SeededDatabase();
    KamoPaginator *page = [[[KamoQuery table:@"posts"] orderBy:@"id"] paginate:2 perPage:2];
    KTAssertEqual(page.total, 5);
    KTAssertEqual(page.perPage, 2);
    KTAssertEqual(page.currentPage, 2);
    KTAssertEqual(page.lastPage, 3);
    KTAssertEqual(page.firstPage, 1);
    KTAssertTrue(page.hasMorePages);
    KTAssertTrue(page.hasPages);
    KTAssertEqualObjects([page.items valueForKey:@"title"], (@[@"Third", @"Fourth"]));

    NSUInteger seen = 0;
    for (NSDictionary *row in page) { (void)row; seen++; }
    KTAssertEqual(seen, 2);

    NSDictionary *json = page.JSONRepresentation;
    KTAssertEqualObjects(json[@"meta"][@"lastPage"], @3);
    KTAssertEqualObjects(json[@"meta"][@"currentPage"], @2);
    KTAssertEqual([json[@"data"] count], 2);

    KamoPaginator *last = [[KamoQuery table:@"posts"] paginate:3 perPage:2];
    KTAssertFalse(last.hasMorePages);
    KTAssertEqual(last.items.count, 1);

    KamoPaginator *empty = [[[KamoQuery table:@"posts"] where:@"id" equals:@999] paginate:0 perPage:0];
    KTAssertEqual(empty.lastPage, 1);
    KTAssertEqual(empty.currentPage, 1);
    KTAssertTrue(empty.isEmpty);
}

KAMO_TEST(QueryUpdatesDeletesAndInserts) {
    SeededDatabase();
    NSInteger changed = [[[KamoQuery table:@"posts"] where:@"user_id" equals:@1] update:@{@"views": @100, @"slug": @"x"}];
    KTAssertEqual(changed, 3);
    KTAssertEqual([[[KamoQuery table:@"posts"] where:@"views" equals:@100] count], 3);

    KTAssertEqual([[[KamoQuery table:@"posts"] where:@"published" equals:@NO] delete], 2);
    KTAssertEqual([[KamoQuery table:@"posts"] count], 3);

    NSNumber *rowId = [[KamoQuery table:@"posts"] insert:@{@"title": @"New", @"published_at": [NSDate date]}];
    KTAssertEqual(rowId.integerValue, 6);
    KTAssertThrows([[KamoQuery table:@"posts"] insert:@{@"title": [NSNull null]}]); // NOT NULL
    KTAssertThrows([[KamoQuery table:@"posts"] update:@{@"nope": @1}]);
}

KAMO_TEST(QueryCopiesAreIndependent) {
    SeededDatabase();
    KamoQuery *base = [[KamoQuery table:@"posts"] where:@"user_id" equals:@1];
    KamoQuery *copy = [[base copy] where:@"published" equals:@YES];
    KTAssertEqual([base count], 3);
    KTAssertEqual([copy count], 2);
    KTAssertNotNil([base first]);
    KTAssertEqual([base all].count, 3); // first did not add a limit to base
}

KAMO_TEST(QuerySelectRawReplacesTheDefaultColumns) {
    SeededDatabase();
    KamoQuery *count = [[KamoQuery table:@"posts"] selectRaw:@"COUNT(*) AS n"];
    KTAssertEqualObjects(count.SQL, @"SELECT COUNT(*) AS n FROM \"posts\"");
    KTAssertEqualObjects(count.all, (@[@{@"n": @5}]));
    KamoQuery *both = [[[KamoQuery table:@"posts"] select:@[@"posts.*"]] selectRaw:@"length(title) AS size"];
    KTAssertEqualObjects(both.SQL, @"SELECT \"posts\".*, length(title) AS size FROM \"posts\"");
}

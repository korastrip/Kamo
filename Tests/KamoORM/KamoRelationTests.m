#import "KamoTest.h"
#import "ORMFixtures.h"

// Ada: 3 posts (2 published), a profile. Bob: 1 post. Cleo: nothing.
static void SeedBlog(void) {
    ORMSetUpDatabase();
    User *ada = [User create:@{@"email": @"ada@example.com", @"name": @"Ada"} error:NULL];
    User *bob = [User create:@{@"email": @"bob@example.com", @"name": @"Bob"} error:NULL];
    [User create:@{@"email": @"cleo@example.com", @"name": @"Cleo"} error:NULL];
    Post *p1 = [Post create:@{@"title": @"A1", @"user_id": ada.id, @"published": @YES} error:NULL];
    [Post create:@{@"title": @"A2", @"user_id": ada.id} error:NULL];
    [Post create:@{@"title": @"A3", @"user_id": ada.id, @"published": @YES} error:NULL];
    [Post create:@{@"title": @"B1", @"user_id": bob.id, @"published": @YES} error:NULL];
    [Post create:@{@"title": @"Orphan"} error:NULL];
    [Profile create:@{@"user_id": ada.id, @"bio": @"Mathematician"} error:NULL];
    [Reply create:@{@"post_id": p1.id, @"body": @"Nice"} error:NULL];
    [Reply create:@{@"post_id": p1.id, @"body": @"Great"} error:NULL];
}

KAMO_TEST(RelationsQueryRelatedRows) {
    SeedBlog();
    User *ada = [User findBy:@"name" value:@"Ada"];
    KTAssertEqualObjects([[[ada posts] orderBy:@"id"] pluck:@"title"], (@[@"A1", @"A2", @"A3"]));
    KTAssertEqual([[ada publishedPosts] count], 2);
    KTAssertEqualObjects([[ada profile] first].bio, @"Mathematician");

    Post *post = [Post findBy:@"title" value:@"B1"];
    KTAssertEqualObjects([[post author] first].name, @"Bob");
    KTAssertNil([[[Post findBy:@"title" value:@"Orphan"] author] first]);
    KTAssertEqual([[[Post findBy:@"title" value:@"A1"] replies] count], 2);
    KTAssertEqualObjects([[[Reply find:@1] post] first].title, @"A1");

    User *cleo = [User findBy:@"name" value:@"Cleo"];
    KTAssertEqual([[cleo posts] all].count, 0);
}

KAMO_TEST(RelationsPreloadWithoutNPlusOne) {
    SeedBlog();
    NSArray<User *> *users = [[[[User query] preload:@"posts"] preload:@"profile"] orderBy:@"id"].all;
    KTAssertEqual(users.count, 3);
    KTAssertEqualObjects([[users[0] preloaded:@"posts"] valueForKey:@"title"], (@[@"A1", @"A2", @"A3"]));
    KTAssertEqualObjects([[users[1] preloaded:@"posts"] valueForKey:@"title"], (@[@"B1"]));
    KTAssertEqualObjects([users[2] preloaded:@"posts"], @[]);
    KTAssertTrue([users[2] isPreloaded:@"posts"]);
    KTAssertEqualObjects([(Profile *)[users[0] preloaded:@"profile"] bio], @"Mathematician");
    KTAssertNil([users[1] preloaded:@"profile"]);
    KTAssertTrue([users[1] isPreloaded:@"profile"]);
    KTAssertFalse([users[1] isPreloaded:@"publishedPosts"]);

    NSArray<Post *> *posts = [[[Post query] preload:@"author"] orderBy:@"id"].all;
    KTAssertEqualObjects([(User *)[posts[0] preloaded:@"author"] name], @"Ada");
    KTAssertEqualObjects([(User *)[posts[3] preloaded:@"author"] name], @"Bob");
    KTAssertNil([posts[4] preloaded:@"author"]);
}

KAMO_TEST(RelationsPreloadKeepsConstraintsAndNests) {
    SeedBlog();
    User *ada = [[[[User query] preload:@"publishedPosts"] where:@"name" equals:@"Ada"] first];
    KTAssertEqualObjects([[ada preloaded:@"publishedPosts"] valueForKey:@"title"], (@[@"A1", @"A3"]));

    User *withQuery = [[[[User query] preload:@"posts" query:^(KamoQuery *q) {
        [[q where:@"title" op:@"!=" value:@"A2"] orderByDesc:@"id"];
    }] where:@"name" equals:@"Ada"] first];
    KTAssertEqualObjects([[withQuery preloaded:@"posts"] valueForKey:@"title"], (@[@"A3", @"A1"]));

    User *nested = [[[[User query] preload:@"posts.replies"] where:@"name" equals:@"Ada"] first];
    Post *first = [nested preloaded:@"posts"][0];
    KTAssertEqual([[first preloaded:@"replies"] count], 2);
    KTAssertEqual([[[nested preloaded:@"posts"][1] preloaded:@"replies"] count], 0);

    NSDictionary *json = nested.JSONRepresentation;
    KTAssertEqual([json[@"posts"] count], 3);
    KTAssertEqualObjects(json[@"posts"][0][@"replies"][0][@"body"], @"Nice");
    KTAssertNil(json[@"password_hash"]);
}

KAMO_TEST(RelationsLoadOnInstanceAndRejectBadNames) {
    SeedBlog();
    Post *post = [Post findBy:@"title" value:@"A1"];
    [post load:@"author"];
    KTAssertEqualObjects([(User *)[post preloaded:@"author"] email], @"ada@example.com");
    KTAssertEqualObjects(post.JSONRepresentation[@"author"][@"name"], @"Ada");

    KTAssertThrows([[[User query] preload:@"nope"] all]);
    KTAssertThrows([[[User query] preload:@"isDirty"] all]);      // not an object-returning method
    KTAssertThrows([[[User query] preload:@"displayName"] all]);  // returns a string, not a relation
    KTAssertThrows([[KamoQuery table:@"users"] preload:@"posts"]);
}

KAMO_TEST(RelationsCascadeThroughForeignKeys) {
    SeedBlog();
    User *ada = [User findBy:@"name" value:@"Ada"];
    KTAssertTrue([ada delete:NULL]);
    KTAssertEqual([[Post query] count], 2);     // B1 + Orphan
    KTAssertEqual([[Reply query] count], 0);  // cascaded from A1
    KTAssertEqual([[Profile query] count], 0);

    NSError *error = nil;
    KTAssertNil(([Reply create:@{@"post_id": @999, @"body": @"dangling"} error:&error]));
    KTAssertEqual(error.code & 0xff, 19); // FOREIGN KEY constraint failed
}

KAMO_TEST(RelationsOfAnUnsavedModelAreEmpty) {
    SeedBlog();
    User *fresh = [User new];
    KamoQuery *posts = [fresh posts];
    KTAssertTrue([posts.SQL rangeOfString:@"IS NULL"].location == NSNotFound);
    KTAssertEqual([posts all].count, 0);       // not the "Orphan" post, whose user_id is NULL
    KTAssertEqual([posts count], 0);
    KTAssertNil([[fresh profile] first]);
    KTAssertEqual([[fresh posts] delete], 0);
    KTAssertNotNil([Post findBy:@"title" value:@"Orphan"]);

    Post *orphan = [Post findBy:@"title" value:@"Orphan"];
    KTAssertTrue([[orphan author].SQL rangeOfString:@"IS NULL"].location == NSNotFound);
    KTAssertNil([[orphan author] first]);
    // Preloading still works from those parents.
    NSArray<Post *> *loaded = [[[Post query] preload:@"author"] orderBy:@"id"].all;
    KTAssertEqualObjects([(User *)[loaded[0] preloaded:@"author"] name], @"Ada");
}

KAMO_TEST(RelationsPreloadBlockAppliesToDottedNames) {
    SeedBlog();
    User *ada = [[[[User query] preload:@"posts.replies" query:^(KamoQuery *q) {
        [q where:@"body" equals:@"Nice"];
    }] where:@"name" equals:@"Ada"] first];
    NSArray<Post *> *posts = [ada preloaded:@"posts"];
    KTAssertEqual(posts.count, 3);
    KTAssertEqualObjects([[posts[0] preloaded:@"replies"] valueForKey:@"body"], @[@"Nice"]);
}

KAMO_TEST(RelationsPreloadLimitIsPerParent) {
    SeedBlog();
    NSArray<User *> *users = [[[[User query] preload:@"posts" query:^(KamoQuery *q) {
        [[q orderBy:@"id"] limit:2];
    }] orderBy:@"id"] all];
    KTAssertEqualObjects([[users[0] preloaded:@"posts"] valueForKey:@"title"], (@[@"A1", @"A2"]));
    KTAssertEqualObjects([[users[1] preloaded:@"posts"] valueForKey:@"title"], (@[@"B1"]));
    KTAssertEqualObjects([users[2] preloaded:@"posts"], @[]);
    Post *first = [users[0] preloaded:@"posts"][0];
    KTAssertNil([first attribute:@"kamo_row"]);
    KTAssertNil(first.extras[@"kamo_row"]);

    users = [[[[User query] preload:@"posts" query:^(KamoQuery *q) {
        [[[q orderByDesc:@"id"] limit:1] offset:1];
    }] orderBy:@"id"] all];
    KTAssertEqualObjects([[users[0] preloaded:@"posts"] valueForKey:@"title"], (@[@"A2"]));
    KTAssertEqualObjects([users[1] preloaded:@"posts"], @[]);

    // Nested preloads below a limited one still run.
    users = [[[[[User query] preload:@"posts" query:^(KamoQuery *q) { [q limit:1]; }]
              preload:@"posts.replies"] orderBy:@"id"] all];
    Post *a1 = [users[0] preloaded:@"posts"][0];
    KTAssertEqualObjects(a1.title, @"A1");
    KTAssertEqual([[a1 preloaded:@"replies"] count], 2);
}

KAMO_TEST(RelationsOrWhereStaysInsideTheRelation) {
    SeedBlog();
    User *ada = [User findBy:@"name" value:@"Ada"];
    KamoQuery *query = [[[ada posts] where:@"title" equals:@"A1"] orWhere:@"title" equals:@"B1"];
    KTAssertEqualObjects([query pluck:@"title"], (@[@"A1"]));
    KTAssertEqual([[[[ada posts] where:@"title" equals:@"A2"] orWhere:@"title" equals:@"B1"] delete], 1);
    KTAssertNotNil([Post findBy:@"title" value:@"B1"]);
    KTAssertNil([Post findBy:@"title" value:@"A2"]);
    KTAssertEqual([[[[ada posts] where:@"title" equals:@"A3"] orWhere:@"title" equals:@"B1"]
                   update:@{@"title": @"changed"}], 1);
    KTAssertNotNil([Post findBy:@"title" value:@"B1"]);
}

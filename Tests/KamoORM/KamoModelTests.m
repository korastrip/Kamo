#import "KamoTest.h"
#import "ORMFixtures.h"
#import <KamoCore/KamoHTTPException.h>

#include <math.h>

@interface Category : KamoModel
@end
@implementation Category
@end

@interface Person : KamoModel
@end
@implementation Person
@end

@interface BlogPost : KamoModel
@end
@implementation BlogPost
@end

@interface Address : KamoModel
@end
@implementation Address
@end

@interface CustomTable : KamoModel
@property (nonatomic, copy, nullable) NSString *code;
@property (nonatomic, copy, nullable) NSString *label;
@end
@implementation CustomTable
+ (NSString *)tableName { return @"custom_codes"; }
+ (NSString *)primaryKey { return @"code"; }
@end

KAMO_TEST(ModelDerivesTableNamesAndColumns) {
    KTAssertEqualObjects([Post tableName], @"posts");
    KTAssertEqualObjects([Category tableName], @"categories");
    KTAssertEqualObjects([Person tableName], @"people");
    KTAssertEqualObjects([BlogPost tableName], @"blog_posts");
    KTAssertEqualObjects([Address tableName], @"addresses");
    KTAssertEqualObjects([User tableName], @"users");
    KTAssertEqualObjects([CustomTable tableName], @"custom_codes");
    KTAssertEqualObjects([Post primaryKey], @"id");

    NSArray *columns = [Post columns];
    KTAssertEqualObjects(columns, (@[@"id", @"user_id", @"title", @"slug", @"body", @"views", @"rating", @"published",
                                     @"tags", @"attachment", @"published_at", @"created_at", @"updated_at"]));
    KTAssertFalse([[User columns] containsObject:@"display_name"]);
    KTAssertTrue([[User columns] containsObject:@"password_hash"]);
    KTAssertTrue([[User columns] containsObject:@"is_admin"]);
}

KAMO_TEST(ModelCreatesFindsUpdatesAndDeletes) {
    ORMSetUpDatabase();
    NSError *error = nil;
    User *user = [User create:@{@"email": @"ada@example.com", @"name": @"Ada"} error:&error];
    KTAssertNotNil(user);
    KTAssertNil(error);
    KTAssertEqualObjects(user.id, @1);
    KTAssertTrue(user.isPersisted);
    KTAssertFalse(user.isDirty);
    KTAssertFalse(user.isAdmin);

    User *found = [User find:@1];
    KTAssertEqualObjects(found.email, @"ada@example.com");
    KTAssertEqualObjects([User find:@"1"].name, @"Ada"); // route params are strings
    KTAssertNil([User find:@42]);
    KTAssertNil([User find:@"abc"]);
    KTAssertNil([User find:@"1.5"]);
    KTAssertNil([User find:@"1 OR 1=1"]);
    KTAssertEqualObjects([User findBy:@"email" value:@"ada@example.com"].id, @1);
    KTAssertEqualObjects([User findBy:@"isAdmin" value:@NO].id, @1); // property names work too

    found.name = @"Ada Lovelace";
    KTAssertTrue(found.isDirty);
    KTAssertTrue([found isDirty:@"name"]);
    KTAssertFalse([found isDirty:@"email"]);
    KTAssertEqualObjects(found.dirtyAttributes, @{@"name": @"Ada Lovelace"});
    KTAssertTrue([found save:&error]);
    KTAssertFalse(found.isDirty);
    KTAssertEqualObjects([User find:@1].name, @"Ada Lovelace");

    KTAssertTrue([user refresh:&error]);
    KTAssertEqualObjects(user.name, @"Ada Lovelace");

    KTAssertTrue([found delete:&error]);
    KTAssertFalse(found.isPersisted);
    KTAssertTrue(found.isDeleted);
    KTAssertNil([User find:@1]);
    KTAssertFalse([found delete:&error]);
    KTAssertFalse([found save:&error]);

    KTAssertFalse([user refresh:&error]);
    KTAssertEqual(error.code, KamoDatabaseErrorNotFound);
    user.name = @"Ghost";
    KTAssertFalse([user save:&error]);
    KTAssertEqual(error.code, KamoDatabaseErrorNotFound);
}

KAMO_TEST(ModelReloadsGeneratedValuesAfterInsert) {
    KamoDatabase *db = ORMSetUpDatabase();
    [db execute:@"CREATE TRIGGER posts_slug AFTER INSERT ON posts BEGIN "
                 "UPDATE posts SET body = 'generated' WHERE id = NEW.id; END" params:nil error:NULL];
    Post *post = [Post create:@{@"title": @"Defaults"} error:NULL];
    KTAssertEqualObjects(post.id, @1);
    KTAssertEqualObjects(post.body, @"generated");
    KTAssertFalse(post.isDirty);
}

KAMO_TEST(ModelReportsConstraintErrors) {
    ORMSetUpDatabase();
    KTAssertNotNil([User create:@{@"email": @"a@example.com"} error:NULL]);
    NSError *error = nil;
    KTAssertNil([User create:@{@"email": @"a@example.com"} error:&error]);
    KTAssertEqual(error.code & 0xff, 19); // SQLITE_CONSTRAINT
    KTAssertNil([Post create:@{} error:&error]); // title is NOT NULL
}

KAMO_TEST(ModelFindOrFailAborts404) {
    ORMSetUpDatabase();
    BOOL raised = NO;
    @try {
        [User findOrFail:@"99"];
    } @catch (KamoHTTPException *e) {
        raised = YES;
        KTAssertEqual(e.statusCode, 404);
        KTAssertContains(e.reason, @"User");
    }
    KTAssertTrue(raised);
    KTAssertThrows([User findByOrFail:@"email" value:@"none"]);
    KTAssertThrows([[[User query] where:@"id" equals:@5] firstOrFail]);
}

KAMO_TEST(ModelRoundTripsPropertyTypes) {
    ORMSetUpDatabase();
    NSDate *published = [NSDate dateWithTimeIntervalSince1970:1766059200.5];
    unsigned char bytes[] = {1, 2, 3};
    Post *post = [Post new];
    post.title = @"Types";
    post.views = 42;
    post.rating = 4.5;
    post.published = YES;
    post.tags = @[@"objc", @"sqlite"];
    post.attachment = [NSData dataWithBytes:bytes length:3];
    post.publishedAt = published;
    post.scratch = @"not stored";
    KTAssertTrue([post save:NULL]);

    Post *loaded = [Post find:post.id];
    KTAssertEqual(loaded.views, 42);
    KTAssertTrue(loaded.rating == 4.5);
    KTAssertTrue(loaded.published);
    KTAssertEqualObjects(loaded.tags, (@[@"objc", @"sqlite"]));
    KTAssertEqualObjects(loaded.attachment, [NSData dataWithBytes:bytes length:3]);
    KTAssertEqualObjects(loaded.publishedAt, published);
    KTAssertEqualObjects(loaded.slug, @"types");
    KTAssertNil(loaded.scratch);
    KTAssertFalse(loaded.isDirty);

    NSDictionary *raw = [[[KamoQuery table:@"posts"] where:@"id" equals:post.id] first];
    KTAssertEqualObjects(raw[@"published"], @1);
    NSData *tags = [raw[@"tags"] dataUsingEncoding:NSUTF8StringEncoding];
    KTAssertEqualObjects([NSJSONSerialization JSONObjectWithData:tags options:0 error:NULL], (@[@"objc", @"sqlite"]));
    KTAssertEqualObjects(raw[@"published_at"], @"2025-12-18T12:00:00.500Z");
}

KAMO_TEST(ModelSurvivesUnexpectedColumnValues) {
    ORMSetUpDatabase();
    [[KamoQuery table:@"posts"] insert:@{@"title": @12345, @"views": @"not a number", @"rating": @"2.5",
                                        @"published": @"yes", @"tags": @"{broken json", @"published_at": @"garbage",
                                        @"attachment": @"text in a blob column", @"created_at": @1766059200}];
    Post *post = [[Post query] first];
    KTAssertNotNil(post);
    KTAssertEqualObjects(post.title, @"12345");
    KTAssertEqual(post.views, 0);
    KTAssertTrue(post.rating == 2.5);
    KTAssertTrue(post.published);
    KTAssertNil(post.tags);
    KTAssertNil(post.publishedAt);
    KTAssertEqualObjects(post.attachment, [@"text in a blob column" dataUsingEncoding:NSUTF8StringEncoding]);
    KTAssertEqualObjects(post.createdAt, [NSDate dateWithTimeIntervalSince1970:1766059200]);
    KTAssertNoThrow(post.JSONRepresentation);
}

KAMO_TEST(ModelSetsTimestamps) {
    ORMSetUpDatabase();
    Post *post = [Post create:@{@"title": @"Timed"} error:NULL];
    KTAssertNotNil(post.createdAt);
    KTAssertNotNil(post.updatedAt);
    KTAssertTrue(fabs(post.createdAt.timeIntervalSinceNow) < 5);
    NSDate *created = post.createdAt;

    [NSThread sleepForTimeInterval:0.01];
    post.title = @"Timed again";
    KTAssertTrue([post save:NULL]);
    KTAssertEqualObjects(post.createdAt, created);
    KTAssertTrue([post.updatedAt compare:created] == NSOrderedDescending);

    // Saving without changes writes nothing (updatedAt untouched).
    Post *reloaded = [Post find:post.id];
    NSDate *updated = reloaded.updatedAt;
    KTAssertTrue([reloaded save:NULL]);
    KTAssertEqualObjects(reloaded.updatedAt, updated);
}

KAMO_TEST(ModelFillRespectsFillable) {
    ORMSetUpDatabase();
    User *user = [[User alloc] initWithAttributes:@{
        @"email": @"eve@example.com",
        @"name": @"Eve",
        @"is_admin": @YES,
        @"isAdmin": @"true",
        @"password_hash": @"x",
        @"id": @99,
        @"unknown": @"ignored",
        @"settings": @"{\"theme\":\"dark\"}",
    }];
    KTAssertEqualObjects(user.email, @"eve@example.com");
    KTAssertFalse(user.isAdmin);
    KTAssertNil(user.passwordHash);
    KTAssertNil(user.id);
    KTAssertEqualObjects(user.settings, @{@"theme": @"dark"});
    KTAssertFalse(user.isPersisted);
    KTAssertTrue(user.isDirty);

    // Default fillable (nil): every column except the key and timestamps,
    // with values converted from form strings.
    Post *post = [Post new];
    [post fill:@{@"title": @"Form", @"views": @"12", @"published": @"on", @"rating": @"3.5", @"id": @"7",
                 @"created_at": @"2020-01-01T00:00:00Z", @"user_id": @"2"}];
    KTAssertEqualObjects(post.title, @"Form");
    KTAssertEqual(post.views, 12);
    KTAssertTrue(post.published);
    KTAssertTrue(post.rating == 3.5);
    KTAssertNil(post.id);
    KTAssertNil(post.createdAt);
    KTAssertEqualObjects(post.userId, @2);
    [post fill:@{@"published": @"0", @"views": [NSNull null]}];
    KTAssertFalse(post.published);
    KTAssertEqual(post.views, 0);
}

KAMO_TEST(ModelJSONRepresentationHidesAndFormats) {
    ORMSetUpDatabase();
    User *user = [User create:@{@"email": @"json@example.com", @"settings": @{@"a": @1}} error:NULL];
    user.passwordHash = @"secret";
    [user save:NULL];
    NSDictionary *json = user.JSONRepresentation;
    KTAssertNil(json[@"password_hash"]);
    KTAssertEqualObjects(json[@"email"], @"json@example.com");
    KTAssertEqualObjects(json[@"name"], [NSNull null]);
    KTAssertEqualObjects(json[@"settings"], @{@"a": @1});
    KTAssertTrue([json[@"created_at"] isKindOfClass:[NSString class]]);
    KTAssertTrue([json[@"created_at"] hasSuffix:@"Z"]);

    // BOOL properties serialize as JSON booleans, not 0/1.
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:NULL];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    text = [text stringByReplacingOccurrencesOfString:@" " withString:@""];
    KTAssertContains(text, @"\"is_admin\":false");

    Post *post = [Post new];
    post.title = @"Bin";
    post.attachment = [@"hi" dataUsingEncoding:NSUTF8StringEncoding];
    KTAssertEqualObjects(post.JSONRepresentation[@"attachment"], @"aGk=");
}

KAMO_TEST(ModelRunsHooksInOrder) {
    ORMSetUpDatabase();
    Post *post = [Post create:@{@"title": @"Hooked"} error:NULL];
    KTAssertEqualObjects(ORMHookLog(), (@[@"beforeSave", @"beforeCreate", @"afterCreate", @"afterSave"]));
    [ORMHookLog() removeAllObjects];
    post.body = @"changed";
    [post save:NULL];
    KTAssertEqualObjects(ORMHookLog(), (@[@"beforeSave", @"beforeUpdate", @"afterUpdate", @"afterSave"]));
    [ORMHookLog() removeAllObjects];
    [post delete:NULL];
    KTAssertEqualObjects(ORMHookLog(), (@[@"beforeDelete", @"afterDelete"]));
}

KAMO_TEST(ModelKeepsExtraSelectedColumns) {
    ORMSetUpDatabase();
    User *user = [User create:@{@"email": @"x@example.com", @"name": @"X"} error:NULL];
    [Post create:@{@"title": @"A", @"user_id": user.id} error:NULL];
    Post *post = [[[[[Post query] select:@[@"posts.*", @"users.name as author_name"]]
                   join:@"users" on:@"users.id" equals:@"posts.user_id"] where:@"posts.id" equals:@1] first];
    KTAssertEqualObjects([post attribute:@"author_name"], @"X");
    KTAssertEqualObjects([post valueForKey:@"author_name"], @"X");
    KTAssertEqualObjects([post attribute:@"title"], @"A");
    KTAssertEqualObjects([post valueForKey:@"user_id"], user.id);
    // posts.subtitle has no property either (added by a later migration).
    KTAssertEqualObjects(post.extras, (@{@"author_name": @"X", @"subtitle": [NSNull null]}));
}

KAMO_TEST(ModelSupportsCustomPrimaryKeys) {
    KamoDatabase *db = ORMSetUpDatabase();
    [db execute:@"CREATE TABLE custom_codes (code TEXT PRIMARY KEY, label TEXT)" params:nil error:NULL];
    // `code` is the primary key, so it is not fillable by default.
    KTAssertNil(([[CustomTable alloc] initWithAttributes:@{@"code": @"FR", @"label": @"France"}].code));
    CustomTable *row = [CustomTable new];
    row.code = @"FR";
    row.label = @"France";
    KTAssertTrue([row save:NULL]);
    KTAssertEqualObjects([CustomTable find:@"FR"].label, @"France");
    row.label = @"République française";
    KTAssertTrue([row save:NULL]);
    KTAssertEqualObjects([CustomTable find:@"FR"].label, @"République française");
    KTAssertTrue([row delete:NULL]);
    KTAssertNil([CustomTable find:@"FR"]);
}

KAMO_TEST(ModelQueriesReturnModels) {
    ORMSetUpDatabase();
    for (int i = 1; i <= 5; i++) {
        [Post create:@{@"title": [NSString stringWithFormat:@"P%d", i], @"views": @(i * 10)} error:NULL];
    }
    NSArray<Post *> *posts = [[[[Post query] where:@"views" op:@">" value:@20] orderByDesc:@"views"] all];
    KTAssertEqual(posts.count, 3);
    KTAssertTrue([posts.firstObject isKindOfClass:[Post class]]);
    KTAssertEqualObjects(posts.firstObject.title, @"P5");
    KTAssertEqual([Post all].count, 5);
    KamoPaginator<Post *> *page = [[Post query] paginate:1 perPage:2];
    KTAssertTrue([page.items.firstObject isKindOfClass:[Post class]]);
    NSDictionary *json = page.JSONRepresentation;
    KTAssertEqualObjects(json[@"data"][0][@"title"], @"P1");
    KTAssertEqual([[[Post query] where:@"views" op:@"<" value:@30] update:@{@"published": @YES}], 2);
    KTAssertEqual([[[Post query] where:@"published" equals:@YES] count], 2);
}

KAMO_TEST(ModelsWorkFromManyThreads) {
    NSString *path = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"models.sqlite3"];
    KamoDatabase *db = [KamoDatabase databaseWithPath:path error:NULL];
    [KamoDatabase setDefaultDatabase:db];
    [[[KamoMigrator alloc] initWithDatabase:db] run:NULL];

    __block int failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(8, dispatch_get_global_queue(0, 0), ^(size_t worker) {
        for (int i = 0; i < 25; i++) {
            NSString *title = [NSString stringWithFormat:@"w%zu-%d", worker, i];
            Post *post = [Post create:@{@"title": title} error:NULL];
            Post *found = post ? [Post find:post.id] : nil;
            BOOL ok = [found.title isEqualToString:title];
            if (ok) {
                found.views = i;
                ok = [found save:NULL];
            }
            if (!ok) {
                [lock lock];
                failures++;
                [lock unlock];
            }
        }
    });
    KTAssertEqual(failures, 0);
    KTAssertEqual([[Post query] count], 200);
    KTAssertEqual([[NSSet setWithArray:[[Post query] pluck:@"id"]] count], 200);
}

@interface ORMStrictPost : Post
@end

@implementation ORMStrictPost
+ (NSString *)tableName { return @"posts"; }
- (void)beforeSave {
    [super beforeSave];
    if ([self.title isEqualToString:@"boom"]) [NSException raise:NSInvalidArgumentException format:@"title is reserved"];
    if ([self.title isEqualToString:@"abort"]) KamoAbort(422, @"nope");
}
- (void)afterDelete {
    [super afterDelete];
    [NSException raise:@"AuditFailed" format:@"audit log is down"];
}
@end

KAMO_TEST(ModelHookExceptionsBecomeErrors) {
    ORMSetUpDatabase();
    NSError *error = nil;
    KTAssertNil(([ORMStrictPost create:@{@"title": @"boom"} error:&error]));
    KTAssertEqualObjects(error.domain, KamoDatabaseErrorDomain);
    KTAssertEqual(error.code, KamoDatabaseErrorException);
    KTAssertContains(error.localizedDescription, @"ORMStrictPost beforeSave failed: title is reserved");
    KTAssertEqual([[Post query] count], 0);

    ORMStrictPost *post = [ORMStrictPost create:@{@"title": @"fine"} error:NULL];
    KTAssertNotNil(post);
    post.title = @"boom";
    error = nil;
    KTAssertFalse([post save:&error]);
    KTAssertContains(error.localizedDescription, @"title is reserved");
    KTAssertEqualObjects([[Post find:post.id] title], @"fine");

    error = nil;
    KTAssertFalse([post delete:&error]);   // the row is gone, the after hook failed
    KTAssertContains(error.localizedDescription, @"afterDelete failed: audit log is down");
    KTAssertEqual([[Post query] count], 0);

    // KamoAbort is request control flow: it is not swallowed.
    ORMStrictPost *aborting = [ORMStrictPost new];
    aborting.title = @"abort";
    KTAssertThrows([aborting save:NULL]);
}

KAMO_TEST(ModelSaveWithNothingToWriteRunsNoHook) {
    ORMSetUpDatabase();
    Post *post = [Post create:@{@"title": @"Clean"} error:NULL];
    [ORMHookLog() removeAllObjects];
    NSError *error = nil;
    KTAssertTrue([post save:&error]);
    KTAssertNil(error);
    KTAssertEqualObjects(ORMHookLog(), @[]);
    Post *loaded = [Post find:post.id];
    KTAssertTrue([loaded save:NULL]);
    KTAssertEqualObjects(ORMHookLog(), @[]);
    loaded.views = 3;
    KTAssertTrue([loaded save:NULL]);
    KTAssertEqualObjects(ORMHookLog(), (@[@"beforeSave", @"beforeUpdate", @"afterUpdate", @"afterSave"]));
}

KAMO_TEST(ModelWritesTargetTheLoadedRow) {
    ORMSetUpDatabase();
    User *ada = [User create:@{@"email": @"ada@example.com", @"name": @"Ada"} error:NULL];
    User *bob = [User create:@{@"email": @"bob@example.com", @"name": @"Bob"} error:NULL];
    NSNumber *adaId = ada.id;

    // Changing the key does not redirect the UPDATE to Bob's row.
    ada.id = bob.id;
    ada.name = @"Ada L.";
    NSError *error = nil;
    KTAssertFalse([ada save:&error]);   // UPDATE ... SET id = <bob> WHERE id = <ada>: unique key
    KTAssertEqualObjects([User find:bob.id].name, @"Bob");
    KTAssertEqualObjects([User find:adaId].name, @"Ada");

    // refresh: and delete: also use the loaded key.
    KTAssertTrue([ada refresh:NULL]);
    KTAssertEqualObjects(ada.id, adaId);
    ada.id = bob.id;
    KTAssertTrue([ada delete:NULL]);
    KTAssertNil([User find:adaId]);
    KTAssertNotNil([User find:bob.id]);
}

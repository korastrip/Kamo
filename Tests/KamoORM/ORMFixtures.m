#import "ORMFixtures.h"
#import "KamoTest.h"

BOOL ORMFailingMigrationEnabled = NO;

NSMutableArray<NSString *> *ORMHookLog(void) {
    static NSMutableArray *log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = [NSMutableArray new]; });
    return log;
}

// Hooks also run from the multi-threaded tests: NSMutableArray is not
// thread-safe, so appends are serialized.
static void ORMLogHook(NSString *name) {
    NSMutableArray *log = ORMHookLog();
    @synchronized (log) {
        [log addObject:name];
    }
}

@implementation User

+ (NSArray<NSString *> *)fillable {
    return @[@"email", @"name", @"settings"];
}

+ (NSArray<NSString *> *)hidden {
    return @[@"passwordHash"];
}

- (NSString *)displayName {
    return self.name ?: self.email ?: @"";
}

- (KamoQuery<Post *> *)posts {
    return [self hasMany:Post.class];
}

- (KamoQuery<Post *> *)publishedPosts {
    return [[self hasMany:Post.class] where:@"published" equals:@YES];
}

- (KamoQuery<Profile *> *)profile {
    return [self hasOne:Profile.class];
}

@end

@implementation Post

+ (NSArray<NSString *> *)ignoredProperties {
    return @[@"scratch"];
}

- (KamoQuery<User *> *)author {
    return [self belongsTo:User.class foreignKey:@"user_id"];
}

- (KamoQuery<Reply *> *)replies {
    return [self hasMany:Reply.class];
}

- (void)beforeSave {
    ORMLogHook(@"beforeSave");
    if (self.title && !self.slug) {
        self.slug = [[self.title lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@"-"];
    }
}
- (void)afterSave { ORMLogHook(@"afterSave"); }
- (void)beforeCreate { ORMLogHook(@"beforeCreate"); }
- (void)afterCreate { ORMLogHook(@"afterCreate"); }
- (void)beforeUpdate { ORMLogHook(@"beforeUpdate"); }
- (void)afterUpdate { ORMLogHook(@"afterUpdate"); }
- (void)beforeDelete { ORMLogHook(@"beforeDelete"); }
- (void)afterDelete { ORMLogHook(@"afterDelete"); }

@end

@implementation Reply

- (KamoQuery<Post *> *)post {
    return [self belongsTo:Post.class];
}

@end

@implementation Profile
@end

#pragma mark - Migrations

@interface Migration_20260101000000_CreateUsers : KamoMigration
@end

@implementation Migration_20260101000000_CreateUsers
- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"users" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[table string:@"email"] unique];
        [[table string:@"name"] nullable];
        [[table string:@"password_hash"] nullable];
        [[table boolean:@"is_admin"] defaultTo:@NO];
        [[table json:@"settings"] nullable];
        [table timestamps];
    }];
}
- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"users"];
}
@end

@interface Migration_20260101000001_CreatePosts : KamoMigration
@end

@implementation Migration_20260101000001_CreatePosts
- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"posts" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[[[[table integer:@"user_id"] nullable] references:@"users.id"] onDelete:@"cascade"] index];
        [table string:@"title"];
        [[table string:@"slug"] nullable];
        [[table text:@"body"] nullable];
        [[table integer:@"views"] defaultTo:@0];
        [[table double:@"rating"] defaultTo:@0];
        [[table boolean:@"published"] defaultTo:@NO];
        [[table json:@"tags"] nullable];
        [[table blob:@"attachment"] nullable];
        [[table datetime:@"published_at"] nullable];
        [table timestamps];
    }];
}
- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"posts"];
}
@end

@interface Migration_20260101000002_CreateReplies : KamoMigration
@end

@implementation Migration_20260101000002_CreateReplies
- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"replies" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[[table integer:@"post_id"] references:@"posts.id"] onDelete:@"cascade"];
        [table text:@"body"];
    }];
}
- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"replies"];
}
@end

@interface Migration_20260101000003_CreateProfiles : KamoMigration
@end

@implementation Migration_20260101000003_CreateProfiles
- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"profiles" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[[[table integer:@"user_id"] references:@"users.id"] onDelete:@"cascade"] unique];
        [[table text:@"bio"] nullable];
    }];
}
- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"profiles"];
}
@end

@interface Migration_20260101000004_AddSubtitleToPosts : KamoMigration
@end

@implementation Migration_20260101000004_AddSubtitleToPosts
- (void)up:(KamoSchemaBuilder *)schema {
    [schema alterTable:@"posts" with:^(KamoTableBuilder *table) {
        [[table string:@"subtitle"] nullable];
        [table index:@[@"published", @"created_at"]];
    }];
}
- (void)down:(KamoSchemaBuilder *)schema {
    [schema alterTable:@"posts" with:^(KamoTableBuilder *table) {
        [table dropIndex:@[@"published", @"created_at"]];
        [table dropColumn:@"subtitle"];
    }];
}
@end

@interface Migration_20260101000009_Failing : KamoMigration
@end

@implementation Migration_20260101000009_Failing
- (void)up:(KamoSchemaBuilder *)schema {
    if (!ORMFailingMigrationEnabled) return;
    [schema createTable:@"half_done" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
    }];
    [schema raw:@"THIS IS NOT SQL"];
}
- (void)down:(KamoSchemaBuilder *)schema {
}
@end

KamoDatabase *ORMSetUpDatabase(void) {
    NSError *error = nil;
    KamoDatabase *db = [KamoDatabase databaseWithPath:@":memory:" error:&error];
    if (!db) KTFail(@"cannot open database: %@", error);
    [KamoDatabase setDefaultDatabase:db];
    KamoMigrator *migrator = [[KamoMigrator alloc] initWithDatabase:db];
    if (![migrator run:&error]) KTFail(@"migrations failed: %@", error);
    [ORMHookLog() removeAllObjects];
    return db;
}

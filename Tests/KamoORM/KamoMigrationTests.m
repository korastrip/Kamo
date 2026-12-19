#import "KamoTest.h"
#import "ORMFixtures.h"
#import <KamoCore/KamoApplication.h>

@interface Migration_19990101000000_Alpha : KamoMigration
@end
@implementation Migration_19990101000000_Alpha
- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"alpha" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[table string:@"name"] defaultTo:@"it's"];
    }];
}
- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"alpha"];
}
@end

@interface Migration_19990101000001_Beta : KamoMigration
@end
@implementation Migration_19990101000001_Beta
- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"beta" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
    }];
}
- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"beta"];
}
@end

@interface UsersSeeder : KamoSeeder
@end
@implementation UsersSeeder
- (void)run:(KamoDatabase *)database {
    [User create:@{@"email": @"seed@example.com", @"name": @"Seed"} error:NULL];
}
@end

@interface ZBrokenSeeder : KamoSeeder
@end
@implementation ZBrokenSeeder
- (void)run:(KamoDatabase *)database {
    if (!ORMFailingMigrationEnabled) return;
    [User create:@{@"email": @"partial@example.com"} error:NULL];
    [NSException raise:@"SeedFailure" format:@"seeder exploded"];
}
@end

static KamoDatabase *EmptyDatabase(void) {
    KamoDatabase *db = [KamoDatabase databaseWithPath:@":memory:" error:NULL];
    [KamoDatabase setDefaultDatabase:db];
    return db;
}

KAMO_TEST(MigratorDiscoversSubclassesInOrder) {
    NSArray *names = [[KamoMigrator discoverMigrations] valueForKey:@"migrationName"];
    KTAssertTrue([names containsObject:@"Migration_20260101000000_CreateUsers"]);
    KTAssertTrue([names containsObject:@"Migration_19990101000000_Alpha"]);
    KTAssertFalse([names containsObject:@"KamoMigration"]);
    KTAssertEqualObjects(names, [names sortedArrayUsingSelector:@selector(compare:)]);
    KTAssertEqualObjects([[KamoSeeder discoverSeeders] valueForKey:@"description"], (@[@"UsersSeeder", @"ZBrokenSeeder"]));
}

KAMO_TEST(MigratorRunsRollsBackAndReportsStatus) {
    KamoDatabase *db = EmptyDatabase();
    KamoMigrator *migrator = [[KamoMigrator alloc] initWithDatabase:db
        migrations:@[Migration_19990101000001_Beta.class, Migration_19990101000000_Alpha.class]];
    NSError *error = nil;

    KTAssertEqualObjects([migrator run:&error], (@[@"Migration_19990101000000_Alpha", @"Migration_19990101000001_Beta"]));
    KTAssertTrue([db tableExists:@"alpha"]);
    KTAssertEqualObjects([migrator run:&error], @[]);

    [db execute:@"INSERT INTO alpha DEFAULT VALUES" params:nil error:NULL];
    KTAssertEqualObjects([[KamoQuery table:@"alpha"] first][@"name"], @"it's");

    NSArray<KamoMigrationStatus *> *status = [migrator status];
    KTAssertEqual(status.count, 2);
    KTAssertEqual(status[0].batch, 1);
    KTAssertFalse(status[0].pending);
    KTAssertNotNil(status[0].migratedAt);

    KTAssertEqualObjects([migrator rollback:&error], (@[@"Migration_19990101000001_Beta", @"Migration_19990101000000_Alpha"]));
    KTAssertFalse([db tableExists:@"alpha"]);
    KTAssertTrue([migrator status][0].pending);
    KTAssertEqualObjects([migrator rollback:&error], @[]);
}

KAMO_TEST(MigratorRollsBackOnlyTheLastBatch) {
    KamoDatabase *db = EmptyDatabase();
    NSError *error = nil;
    KamoMigrator *first = [[KamoMigrator alloc] initWithDatabase:db migrations:@[Migration_19990101000000_Alpha.class]];
    [first run:&error];
    KamoMigrator *both = [[KamoMigrator alloc] initWithDatabase:db
        migrations:@[Migration_19990101000000_Alpha.class, Migration_19990101000001_Beta.class]];
    KTAssertEqualObjects([both run:&error], @[@"Migration_19990101000001_Beta"]);
    KTAssertEqual([both status][1].batch, 2);

    KTAssertEqualObjects([both rollback:&error], @[@"Migration_19990101000001_Beta"]);
    KTAssertTrue([db tableExists:@"alpha"]);
    KTAssertFalse([db tableExists:@"beta"]);

    [both run:&error];
    KTAssertEqualObjects([both reset:&error], (@[@"Migration_19990101000001_Beta", @"Migration_19990101000000_Alpha"]));
    KTAssertFalse([db tableExists:@"alpha"]);
}

KAMO_TEST(MigratorRollsBackAFailingMigration) {
    KamoDatabase *db = EmptyDatabase();
    KamoMigrator *migrator = [[KamoMigrator alloc] initWithDatabase:db];
    ORMFailingMigrationEnabled = YES;
    NSError *error = nil;
    NSArray *names = [migrator run:&error];
    ORMFailingMigrationEnabled = NO;
    KTAssertNil(names);
    KTAssertContains(error.localizedDescription, @"Migration_20260101000009_Failing");
    KTAssertFalse([db tableExists:@"half_done"]);   // rolled back with its migration
    KTAssertTrue([db tableExists:@"users"]);        // earlier migrations stay
    KTAssertTrue([[migrator status].lastObject isPending]);

    KTAssertNotNil([migrator run:&error]);          // fixed: runs the rest
    KTAssertFalse([[migrator status].lastObject isPending]);
}

KAMO_TEST(MigratorFreshDropsEverything) {
    KamoDatabase *db = ORMSetUpDatabase();
    [User create:@{@"email": @"gone@example.com"} error:NULL];
    [db execute:@"CREATE TABLE stray (x)" params:nil error:NULL];
    NSError *error = nil;
    NSArray *names = [[[KamoMigrator alloc] initWithDatabase:db] fresh:&error];
    KTAssertTrue(names.count >= 5);
    KTAssertFalse([db tableExists:@"stray"]);
    KTAssertEqual([[User query] count], 0);
    NSDictionary *fk = [db query:@"PRAGMA foreign_keys" params:nil error:NULL].firstObject;
    KTAssertEqualObjects(fk[@"foreign_keys"], @1);
}

KAMO_TEST(MigratorReportsMissingClasses) {
    KamoDatabase *db = EmptyDatabase();
    KamoMigrator *migrator = [[KamoMigrator alloc] initWithDatabase:db migrations:@[Migration_19990101000000_Alpha.class]];
    [migrator run:NULL];
    [db execute:@"INSERT INTO kamo_migrations (name, batch, migrated_at) VALUES ('Migration_Gone', 2, '2026-01-01T00:00:00Z')"
         params:nil error:NULL];
    KamoMigrationStatus *gone = [migrator status].lastObject;
    KTAssertEqualObjects(gone.name, @"Migration_Gone");
    KTAssertTrue(gone.missing);
    NSError *error = nil;
    KTAssertNil([migrator rollback:&error]);
    KTAssertContains(error.localizedDescription, @"Migration_Gone");
}

KAMO_TEST(SchemaBuildsColumnsAndConstraints) {
    KamoDatabase *db = EmptyDatabase();
    KamoSchemaBuilder *schema = [[KamoSchemaBuilder alloc] initWithDatabase:db];
    [schema createTable:@"items" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[table string:@"sku" length:32] unique];
        [[table decimal:@"price" precision:10 scale:2] defaultTo:@0];
        [[table date:@"available_on"] nullable];
        [[table uuid:@"ref"] nullable];
        [[table timestamp:@"seen_at"] defaultToRaw:@"CURRENT_TIMESTAMP"];
        [[[table bigInteger:@"owner_id"] nullable] index];
        [[table float:@"ratio"] defaultTo:@0.5];
        [table unique:@[@"sku", @"ref"]];
    }];
    KTAssertTrue([schema hasTable:@"items"]);
    KTAssertTrue([schema hasColumn:@"sku" inTable:@"items"]);
    KTAssertFalse([schema hasColumn:@"nope" inTable:@"items"]);

    NSArray *indexes = [[db query:@"SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'items' AND sql IS NOT NULL ORDER BY name"
                           params:nil error:NULL] valueForKey:@"name"];
    KTAssertEqualObjects(indexes, (@[@"items_owner_id_index", @"items_sku_ref_unique"]));

    [db execute:@"INSERT INTO items (sku) VALUES ('A')" params:nil error:NULL];
    NSDictionary *row = [[KamoQuery table:@"items" database:db] first];
    KTAssertEqualObjects(row[@"price"], @0);
    KTAssertEqualObjects(row[@"ratio"], @0.5);
    KTAssertTrue([row[@"seen_at"] isKindOfClass:[NSString class]]);
    KTAssertFalse([db execute:@"INSERT INTO items (sku) VALUES ('A')" params:nil error:NULL]);

    [schema alterTable:@"items" with:^(KamoTableBuilder *table) {
        [[table string:@"color"] defaultTo:@"red"];
        [table renameColumn:@"ratio" to:@"share"];
    }];
    KTAssertTrue([schema hasColumn:@"color" inTable:@"items"]);
    KTAssertTrue([schema hasColumn:@"share" inTable:@"items"]);

    [schema renameTable:@"items" to:@"products"];
    KTAssertTrue([schema hasTable:@"products"]);
    [schema dropTableIfExists:@"items"];
    [schema dropTable:@"products"];
    KTAssertFalse([schema hasTable:@"products"]);
}

KAMO_TEST(SchemaBigIncrementsIsDistinctAndAutoIncrements) {
    KamoDatabase *db = EmptyDatabase();
    KamoSchemaBuilder *schema = [[KamoSchemaBuilder alloc] initWithDatabase:db];
    __block KamoColumnBuilder *big = nil, *small = nil;
    [schema createTable:@"events" with:^(KamoTableBuilder *table) {
        big = [table bigIncrements:@"id"];
        [table string:@"name"];
    }];
    [schema createTable:@"tags" with:^(KamoTableBuilder *table) {
        small = [table increments:@"id"];
    }];
    KTAssertEqualObjects(big.type, @"BIGINT");
    KTAssertEqualObjects(small.type, @"INTEGER");

    // Still SQLite's auto-incremented rowid: ids are never reused.
    [db execute:@"INSERT INTO events (name) VALUES ('a'), ('b')" params:nil error:NULL];
    [db execute:@"DELETE FROM events WHERE id = 2" params:nil error:NULL];
    NSNumber *rowId = [db insert:@"INSERT INTO events (name) VALUES ('c')" params:nil error:NULL];
    KTAssertEqualObjects(rowId, @3);
    NSDictionary *sequence = [db query:@"SELECT seq FROM sqlite_sequence WHERE name = 'events'" params:nil error:NULL].firstObject;
    KTAssertEqualObjects(sequence[@"seq"], @3);
    NSString *sql = [db query:@"SELECT sql FROM sqlite_master WHERE name = 'events'" params:nil error:NULL].firstObject[@"sql"];
    KTAssertContains(sql, @"\"id\" INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL");
}

KAMO_TEST(SchemaRejectsInvalidDefinitions) {
    KamoDatabase *db = EmptyDatabase();
    KamoSchemaBuilder *schema = [[KamoSchemaBuilder alloc] initWithDatabase:db];
    [schema createTable:@"things" with:^(KamoTableBuilder *table) { [table increments:@"id"]; }];

    KTAssertThrows([schema alterTable:@"things" with:^(KamoTableBuilder *table) { [table string:@"required"]; }]);
    KTAssertThrows([schema alterTable:@"things" with:^(KamoTableBuilder *table) { [[[table string:@"u"] nullable] unique]; }]);
    KTAssertThrows([schema createTable:@"bad name" with:^(KamoTableBuilder *table) { [table increments:@"id"]; }]);
    KTAssertThrows([schema createTable:@"x" with:^(KamoTableBuilder *table) { [table string:@"a;b"]; }]);
    KTAssertThrows([schema createTable:@"x" with:^(KamoTableBuilder *table) {
        [[[table integer:@"user_id"] references:@"users.id"] onDelete:@"explode"];
    }]);
    KTAssertThrows([schema createTable:@"x" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[table integer:@"other"] primary];
    }]);
    KTAssertThrows([schema createTable:@"things" with:^(KamoTableBuilder *table) { [table increments:@"id"]; }]);
    KTAssertNoThrow([schema createTableIfNotExists:@"things" with:^(KamoTableBuilder *table) { [table increments:@"id"]; }]);
    KTAssertThrows([schema raw:@"NOT SQL"]);
    KTAssertFalse([schema hasTable:@"x"]);

    // Composite primary key.
    [schema createTable:@"pairs" with:^(KamoTableBuilder *table) {
        [table integer:@"a"];
        [table integer:@"b"];
        [table primary:@[@"a", @"b"]];
    }];
    [db execute:@"INSERT INTO pairs VALUES (1, 2)" params:nil error:NULL];
    KTAssertFalse([db execute:@"INSERT INTO pairs VALUES (1, 2)" params:nil error:NULL]);
}

KAMO_TEST(SeedersRunInTransactions) {
    ORMSetUpDatabase();
    NSError *error = nil;
    NSArray *names = [KamoSeeder runSeeders:[KamoSeeder discoverSeeders] database:[KamoDatabase defaultDatabase] error:&error];
    KTAssertEqualObjects(names, (@[@"UsersSeeder", @"ZBrokenSeeder"]));
    KTAssertEqual([[User query] count], 1);

    ORMFailingMigrationEnabled = YES;
    names = [KamoSeeder runSeeders:@[ZBrokenSeeder.class] database:[KamoDatabase defaultDatabase] error:&error];
    ORMFailingMigrationEnabled = NO;
    KTAssertNil(names);
    KTAssertContains(error.localizedDescription, @"seeder exploded");
    KTAssertNil([User findBy:@"email" value:@"partial@example.com"]);
}

KAMO_TEST(CommandsRunAgainstTheAppDatabase) {
    NSString *root = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"cmdapp"];
    [[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:NULL];
    [KamoDatabase setDefaultDatabase:nil];
    [KamoDatabase setDefaultRootPath:nil];
    unsetenv("DB_PATH");

    KamoApplication *app = [KamoApplication new];
    app.rootPath = root;
    NSMutableString *output = [NSMutableString string], *errors = [NSMutableString string];
    app.terminal = [KamoTerminal terminalWithOutput:^(NSString *text) { [output appendString:text]; }
                                              error:^(NSString *text) { [errors appendString:text]; }];
    [KamoORM registerCommandsWithApplication:app];

    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:run"]]), 0);
    KTAssertContains(output, @"  INFO  Running migrations.\n\n");
    KTAssertContains(output, @"DONE\n");
    KTAssertTrue([output rangeOfString:@"\033["].location == NSNotFound);
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:run", @"--ansi"]]), 0);
    KTAssertContains(output, @"\033[1;37;44m INFO \033[0m Nothing to migrate.");
    app.terminal.colors = NO;
    [output setString:@""];
    NSString *file = [root stringByAppendingPathComponent:@"database/app.sqlite3"];
    KTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:file]);
    KamoDatabase *db = [KamoDatabase defaultDatabase];
    KTAssertEqualObjects(db.path, file);
    KTAssertTrue([db tableExists:@"posts"]);

    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:status"]]), 0);
    KTAssertContains(output, @"Batch / Status");
    KTAssertContains(output, @"[1] Ran");
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"app", @"db:seed", @"UsersSeeder"]]), 0);
    KTAssertContains(output, @"  INFO  Seeding database.");
    KTAssertContains(output, @"  UsersSeeder ...");
    KTAssertEqual([[User query] count], 1);
    KTAssertEqual(([app runWithArguments:@[@"app", @"db:seed", @"NoSuchSeeder"]]), 1);
    KTAssertContains(errors, @"  ERROR  No seeder named NoSuchSeeder.");
    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:rollback"]]), 0);
    KTAssertFalse([db tableExists:@"posts"]);
    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:fresh", @"--seed"]]), 0);
    KTAssertEqual([[User query] count], 1);
    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:reset"]]), 0);
    KTAssertFalse([db tableExists:@"users"]);

    // A failing statement is shown once, in the error line.
    [errors setString:@""];
    ORMFailingMigrationEnabled = YES;
    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:run"]]), 1);
    ORMFailingMigrationEnabled = NO;
    KTAssertContains(errors, @"(SQL: THIS IS NOT SQL)");
    KTAssertEqual([errors componentsSeparatedByString:@"THIS IS NOT SQL"].count, (NSUInteger)2);
    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:reset"]]), 0);

    // Production: db:seed needs --force like the destructive commands.
    KamoEnv *env = app.env;
    NSString *savedEnv = [env get:@"KAMO_ENV"];
    [env set:@"KAMO_ENV" value:@"production"];
    [errors setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:run"]]), 0);
    KTAssertEqual(([app runWithArguments:@[@"app", @"db:seed", @"UsersSeeder"]]), 1);
    KTAssertContains(errors, @"db:seed is destructive; pass --force to run it in production.");
    KTAssertEqual([[User query] count], 0);
    KTAssertEqual(([app runWithArguments:@[@"app", @"db:seed", @"UsersSeeder", @"--force"]]), 0);
    KTAssertEqual([[User query] count], 1);
    KTAssertEqual(([app runWithArguments:@[@"app", @"migration:reset", @"--force"]]), 0);
    [env set:@"KAMO_ENV" value:savedEnv];

    // Help shows each command's real options and the program as it was started.
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"./build/debug/app", @"migration:fresh", @"--help"]]), 0);
    KTAssertContains(output, @"Usage:\n  ./build/debug/app migration:fresh [--seed] [--force]\n");
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"./app", @"help", @"db:seed"]]), 0);
    KTAssertContains(output, @"Usage:\n  ./app db:seed [<SeederClass>...] [--force]\n");
    [output setString:@""];
    KTAssertEqual(([app runWithArguments:@[@"./app", @"migration:status", @"-h"]]), 0);
    KTAssertContains(output, @"Usage:\n  ./app migration:status\n");

    [KamoDatabase setDefaultDatabase:nil];
}

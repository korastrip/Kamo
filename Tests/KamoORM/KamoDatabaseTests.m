#import "KamoTest.h"
#import <KamoORM/KamoORM.h>

static KamoDatabase *MemoryDatabase(void) {
    NSError *error = nil;
    KamoDatabase *db = [KamoDatabase databaseWithPath:@":memory:" error:&error];
    if (!db) KTFail(@"open failed: %@", error);
    return db;
}

static NSString *TempPath(NSString *name) {
    return [KamoTestTemporaryDirectory() stringByAppendingPathComponent:name];
}

KAMO_TEST(DatabaseRoundTripsBoundTypes) {
    KamoDatabase *db = MemoryDatabase();
    KTAssert([db execute:@"CREATE TABLE t (a, b, c, d, e, f, g, h, i)" params:nil error:NULL]);

    NSDate *date = [NSDate dateWithTimeIntervalSince1970:1766059200.123];
    unsigned char bytes[] = {0, 1, 2, 255};
    NSData *blob = [NSData dataWithBytes:bytes length:sizeof bytes];
    NSError *error = nil;
    BOOL ok = [db execute:@"INSERT INTO t VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)"
                   params:@[@"héllo ✓", @(9007199254740993LL), @3.25, @YES, blob, [NSNull null], date,
                            @{@"k": @[@1, @2]}, [NSData data]]
                    error:&error];
    KTAssert(ok);
    KTAssertNil(error);

    NSDictionary *row = [db query:@"SELECT * FROM t" params:nil error:NULL].firstObject;
    KTAssertEqualObjects(row[@"a"], @"héllo ✓");
    KTAssertEqual([row[@"b"] longLongValue], 9007199254740993LL);
    KTAssertEqualObjects(row[@"c"], @3.25);
    KTAssertEqualObjects(row[@"d"], @1);
    KTAssertEqualObjects(row[@"e"], blob);
    KTAssertEqualObjects(row[@"f"], [NSNull null]);
    KTAssertEqualObjects(row[@"g"], @"2025-12-18T12:00:00.123Z");
    NSData *json = [row[@"h"] dataUsingEncoding:NSUTF8StringEncoding];
    KTAssertEqualObjects([NSJSONSerialization JSONObjectWithData:json options:0 error:NULL], (@{@"k": @[@1, @2]}));
    KTAssertEqualObjects(row[@"i"], [NSData data]);
}

KAMO_TEST(DatabaseDateHelpersParseCommonFormats) {
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:1766059200];
    KTAssertEqualObjects(KamoDateToString(date), @"2025-12-18T12:00:00.000Z");
    KTAssertEqualObjects(KamoDateFromString(@"2025-12-18T12:00:00Z"), date);
    KTAssertEqualObjects(KamoDateFromString(@"2025-12-18 12:00:00"), date);
    KTAssertEqualObjects(KamoDateFromString(@"2025-12-18T14:00:00+02:00"), date);
    KTAssertEqual((long long)([KamoDateFromString(@"2025-12-18T12:00:00.250Z") timeIntervalSince1970] * 1000), 1766059200250LL);
    KTAssertEqualObjects(KamoDateFromString(@"2025-12-18"), [NSDate dateWithTimeIntervalSince1970:1766016000]);
    KTAssertNil(KamoDateFromString(@"not a date"));
    KTAssertNil(KamoDateFromString(@"2025-13-01"));
    KTAssertNil(KamoDateFromString(@"2025-12-18T12:00:00Zjunk"));
}

KAMO_TEST(DatabaseReportsErrors) {
    KamoDatabase *db = MemoryDatabase();
    NSError *error = nil;
    KTAssertNil([db query:@"SELECT * FROM missing" params:nil error:&error]);
    KTAssertEqualObjects(error.domain, KamoDatabaseErrorDomain);
    KTAssertContains(error.localizedDescription, @"missing");
    KTAssertEqualObjects(error.userInfo[KamoDatabaseSQLKey], @"SELECT * FROM missing");

    error = nil;
    KTAssertFalse([db execute:@"SELECT ?" params:@[[NSObject new]] error:&error]);
    KTAssertEqual(error.code, KamoDatabaseErrorUnsupportedParameter);

    error = nil;
    KTAssertFalse([db execute:@"SELECT ?, ?" params:@[@1] error:&error]);
    KTAssertNotNil(error);

    [db execute:@"CREATE TABLE u (x UNIQUE)" params:nil error:NULL];
    [db execute:@"INSERT INTO u VALUES (1)" params:nil error:NULL];
    error = nil;
    KTAssertNil([db insert:@"INSERT INTO u VALUES (1)" params:nil error:&error]);
    KTAssertEqual(error.code & 0xff, 19); // SQLITE_CONSTRAINT

    [db close];
    error = nil;
    KTAssertFalse([db execute:@"SELECT 1" params:nil error:&error]);
    KTAssertEqual(error.code, KamoDatabaseErrorClosed);
}

KAMO_TEST(DatabaseInsertUpdateAndChanges) {
    KamoDatabase *db = MemoryDatabase();
    [db execute:@"CREATE TABLE t (id INTEGER PRIMARY KEY, v)" params:nil error:NULL];
    KTAssertEqualObjects([db insert:@"INSERT INTO t (v) VALUES (?)" params:@[@"a"] error:NULL], @1);
    KTAssertEqualObjects([db insert:@"INSERT INTO t (v) VALUES (?)" params:@[@"b"] error:NULL], @2);
    KTAssertEqual(db.lastInsertRowId, 2);
    KTAssertEqual([db update:@"UPDATE t SET v = 'c'" params:nil error:NULL], 2);
    KTAssertEqual(db.changes, 2);
    KTAssertTrue([db tableExists:@"t"]);
    KTAssertFalse([db tableExists:@"nope"]);
    KTAssertEqualObjects([db columnsOfTable:@"t"], (@[@"id", @"v"]));
    KTAssertEqualObjects([db tableNames], @[@"t"]);
}

KAMO_TEST(DatabaseTransactionsCommitAndRollBack) {
    KamoDatabase *db = MemoryDatabase();
    [db execute:@"CREATE TABLE t (v)" params:nil error:NULL];

    NSError *error = nil;
    BOOL ok = [db transaction:^BOOL(KamoDatabase *tx) {
        [tx execute:@"INSERT INTO t VALUES (1)" params:nil error:NULL];
        return YES;
    } error:&error];
    KTAssert(ok);

    ok = [db transaction:^BOOL(KamoDatabase *tx) {
        [tx execute:@"INSERT INTO t VALUES (2)" params:nil error:NULL];
        return NO;
    } error:&error];
    KTAssertFalse(ok);
    KTAssertEqual(error.code, KamoDatabaseErrorRolledBack);

    KTAssertThrows([db transaction:^BOOL(KamoDatabase *tx) {
        [tx execute:@"INSERT INTO t VALUES (3)" params:nil error:NULL];
        [NSException raise:@"Boom" format:@"boom"];
        return YES;
    } error:NULL]);
    KTAssertFalse(db.inTransaction);

    // Nested: the inner savepoint rolls back alone.
    ok = [db transaction:^BOOL(KamoDatabase *tx) {
        [tx execute:@"INSERT INTO t VALUES (4)" params:nil error:NULL];
        [tx transaction:^BOOL(KamoDatabase *inner) {
            [inner execute:@"INSERT INTO t VALUES (5)" params:nil error:NULL];
            return NO;
        } error:NULL];
        return YES;
    } error:NULL];
    KTAssert(ok);

    NSArray *rows = [db query:@"SELECT v FROM t ORDER BY v" params:nil error:NULL];
    KTAssertEqualObjects([rows valueForKey:@"v"], (@[@1, @4]));
}

KAMO_TEST(DatabaseOpensFileWithWALAndForeignKeys) {
    NSString *path = TempPath(@"nested/dir/wal.sqlite3");
    NSError *error = nil;
    KamoDatabase *db = [KamoDatabase databaseWithPath:path error:&error];
    KTAssertNotNil(db);
    KTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:path]);
    NSDictionary *mode = [db query:@"PRAGMA journal_mode" params:nil error:NULL].firstObject;
    KTAssertEqualObjects(mode[@"journal_mode"], @"wal");
    NSDictionary *fk = [db query:@"PRAGMA foreign_keys" params:nil error:NULL].firstObject;
    KTAssertEqualObjects(fk[@"foreign_keys"], @1);
}

KAMO_TEST(DatabaseDefaultUsesDBPathRelativeToRoot) {
    NSString *root = TempPath(@"approot");
    [KamoDatabase setDefaultDatabase:nil];
    [KamoDatabase setDefaultRootPath:root];
    unsetenv("DB_PATH");
    KTAssertEqualObjects([KamoDatabase defaultDatabasePath], [root stringByAppendingPathComponent:@"database/app.sqlite3"]);
    KamoDatabase *db = [KamoDatabase defaultDatabase];
    KTAssertTrue(db == [KamoDatabase defaultDatabase]);
    KTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[root stringByAppendingPathComponent:@"database/app.sqlite3"]]);
    [KamoDatabase setDefaultDatabase:nil];
    [KamoDatabase setDefaultRootPath:nil];
}

KAMO_TEST(DatabaseIsSafeFromManyThreads) {
    NSString *path = TempPath(@"concurrent.sqlite3");
    KamoDatabase *db = [KamoDatabase databaseWithPath:path error:NULL];
    [db execute:@"CREATE TABLE t (id INTEGER PRIMARY KEY, n INTEGER)" params:nil error:NULL];

    __block int failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(16, dispatch_get_global_queue(0, 0), ^(size_t worker) {
        for (int i = 0; i < 50; i++) {
            BOOL ok = [db transaction:^BOOL(KamoDatabase *tx) {
                NSNumber *rowId = [tx insert:@"INSERT INTO t (n) VALUES (?)" params:@[@(i)] error:NULL];
                // Inside the transaction no other thread can interleave.
                NSArray *rows = [tx query:@"SELECT n FROM t WHERE id = ?" params:@[rowId ?: @0] error:NULL];
                return rowId != nil && [rows.firstObject[@"n"] isEqual:@(i)];
            } error:NULL];
            NSArray *count = [db query:@"SELECT COUNT(*) AS c FROM t" params:nil error:NULL];
            if (!ok || count.count != 1) {
                [lock lock];
                failures++;
                [lock unlock];
            }
        }
    });
    KTAssertEqual(failures, 0);
    NSDictionary *row = [db query:@"SELECT COUNT(*) AS c FROM t" params:nil error:NULL].firstObject;
    KTAssertEqualObjects(row[@"c"], @800);
}

KAMO_TEST(DatabaseExecutesScripts) {
    KamoDatabase *db = MemoryDatabase();
    NSError *error = nil;
    KTAssert([db executeScript:@"CREATE TABLE a (x); INSERT INTO a VALUES (1); INSERT INTO a VALUES (2);" error:&error]);
    KTAssertEqual([[db query:@"SELECT * FROM a" params:nil error:NULL] count], 2);
    KTAssertFalse([db executeScript:@"INSERT INTO nope VALUES (1)" error:&error]);
    KTAssertContains(error.localizedDescription, @"nope");
}

KAMO_TEST(DatabaseTransactionBlockReportsItsOwnError) {
    KamoDatabase *db = MemoryDatabase();
    [db execute:@"CREATE TABLE t (v NOT NULL)" params:nil error:NULL];

    NSError *error = nil;
    BOOL ok = [db transactionWithErrorBlock:^BOOL(KamoDatabase *tx, NSError **blockError) {
        [tx execute:@"INSERT INTO t VALUES (1)" params:nil error:NULL];
        return [tx execute:@"INSERT INTO t VALUES (NULL)" params:nil error:blockError];
    } error:&error];
    KTAssertFalse(ok);
    KTAssertEqual(error.code & 0xff, 19); // the NOT NULL failure, not KamoDatabaseErrorRolledBack
    KTAssertContains(error.localizedDescription, @"NOT NULL");

    ok = [db transactionWithErrorBlock:^BOOL(KamoDatabase *tx, NSError **blockError) {
        [tx execute:@"INSERT INTO t VALUES (2)" params:nil error:NULL];
        return NO;
    } error:&error];
    KTAssertFalse(ok);
    KTAssertEqual(error.code, KamoDatabaseErrorRolledBack);

    error = nil;
    ok = [db transactionWithErrorBlock:^BOOL(KamoDatabase *tx, NSError **blockError) {
        return [tx execute:@"INSERT INTO t VALUES (3)" params:nil error:blockError];
    } error:&error];
    KTAssertTrue(ok);
    KTAssertNil(error);
    KTAssertEqualObjects([[db query:@"SELECT v FROM t" params:nil error:NULL] valueForKey:@"v"], @[@3]);
}

KAMO_TEST(DatabaseReadsDoNotWaitForTheWriter) {
    NSString *path = TempPath(@"readers.sqlite3");
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    KamoDatabase *db = [KamoDatabase databaseWithPath:path error:NULL];
    KTAssertEqual(db.readConnectionLimit, 4);
    [db execute:@"CREATE TABLE t (id INTEGER PRIMARY KEY, n INTEGER)" params:nil error:NULL];
    [db execute:@"INSERT INTO t (n) VALUES (1)" params:nil error:NULL];

    // Another thread reads while this one holds the writer inside a transaction:
    // it does not block, and does not see the uncommitted row.
    __block NSArray *seen = nil;
    __block long waited = -1;
    BOOL ok = [db transaction:^BOOL(KamoDatabase *tx) {
        [tx execute:@"INSERT INTO t (n) VALUES (2)" params:nil error:NULL];
        KTAssertEqual([[tx query:@"SELECT COUNT(*) AS c FROM t" params:nil error:NULL].firstObject[@"c"] integerValue], 2);
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            seen = [db query:@"SELECT n FROM t ORDER BY n" params:nil error:NULL];
            dispatch_semaphore_signal(done);
        });
        waited = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
        return YES;
    } error:NULL];
    KTAssertTrue(ok);
    KTAssertEqual(waited, 0);
    KTAssertEqualObjects([seen valueForKey:@"n"], @[@1]);
    KTAssertEqualObjects([[db query:@"SELECT n FROM t ORDER BY n" params:nil error:NULL] valueForKey:@"n"], (@[@1, @2]));

    // Writes through -query: still go to the writer.
    NSArray *returned = [db query:@"INSERT INTO t (n) VALUES (3) RETURNING n" params:nil error:NULL];
    KTAssertEqualObjects([returned valueForKey:@"n"], @[@3]);
    NSError *error = nil;
    KTAssertNil([db query:@"SELECT * FROM missing" params:nil error:&error]);
    KTAssertContains(error.localizedDescription, @"missing");

    // Many threads reading and writing at once.
    __block int failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(8, dispatch_get_global_queue(0, 0), ^(size_t worker) {
        for (int i = 0; i < 40; i++) {
            BOOL wrote = worker % 2 == 0
                ? [db execute:@"INSERT INTO t (n) VALUES (?)" params:@[@(i)] error:NULL]
                : [db query:@"SELECT COUNT(*) AS c FROM t" params:nil error:NULL].count == 1;
            if (!wrote) {
                [lock lock];
                failures++;
                [lock unlock];
            }
        }
    });
    KTAssertEqual(failures, 0);
    KTAssertEqual([[db query:@"SELECT COUNT(*) AS c FROM t" params:nil error:NULL].firstObject[@"c"] integerValue], 163);

    // No readers: everything waits for the writer, as before.
    db.readConnectionLimit = 0;
    KTAssertEqual([[db query:@"SELECT COUNT(*) AS c FROM t" params:nil error:NULL].firstObject[@"c"] integerValue], 163);
    [db close];
    KTAssertNil([db query:@"SELECT 1" params:nil error:&error]);
    KTAssertEqual(error.code, KamoDatabaseErrorClosed);
}

KAMO_TEST(DatabaseBindsStringsWithNULs) {
    KamoDatabase *db = MemoryDatabase();
    [db execute:@"CREATE TABLE t (v TEXT)" params:nil error:NULL];
    NSString *value = [NSString stringWithFormat:@"a%Cb é", (unichar)0];
    KTAssertTrue([db execute:@"INSERT INTO t VALUES (?)" params:@[value] error:NULL]);
    NSArray *rows = [db query:@"SELECT v, length(CAST(v AS BLOB)) AS n FROM t" params:nil error:NULL];
    KTAssertEqualObjects(rows[0][@"n"], @6);
    KTAssertEqualObjects(rows[0][@"v"], value);
    rows = [db query:@"SELECT count(*) AS c FROM t WHERE v = ?" params:@[@"a"] error:NULL];
    KTAssertEqualObjects(rows[0][@"c"], @0);
}

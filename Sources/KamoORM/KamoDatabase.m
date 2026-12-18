#import "KamoDatabase.h"
#import "KamoORMInternal.h"
#import <KamoCore/KamoEnv.h>

#include <sqlite3.h>
#include <time.h>
#include <stdio.h>
#include <string.h>

NSErrorDomain const KamoDatabaseErrorDomain = @"KamoDatabaseErrorDomain";
NSString *const KamoDatabaseSQLKey = @"KamoDatabaseSQL";
NSExceptionName const KamoDatabaseExceptionName = @"KamoDatabaseException";

static const NSUInteger KamoStatementCacheLimit = 64;

#pragma mark - Dates

NSString *KamoDateToString(NSDate *date) {
    double interval = date.timeIntervalSince1970;
    double whole = floor(interval);
    int millis = (int)llround((interval - whole) * 1000.0);
    if (millis >= 1000) { whole += 1; millis -= 1000; }
    time_t seconds = (time_t)whole;
    struct tm tm;
    gmtime_r(&seconds, &tm);
    char buffer[40];
    snprintf(buffer, sizeof buffer, "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
             tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday,
             tm.tm_hour, tm.tm_min, tm.tm_sec, millis);
    return [NSString stringWithUTF8String:buffer];
}

static BOOL KamoParseDigits(const char **cursor, int count, int *out) {
    int value = 0;
    for (int i = 0; i < count; i++) {
        char c = (*cursor)[i];
        if (c < '0' || c > '9') return NO;
        value = value * 10 + (c - '0');
    }
    *cursor += count;
    *out = value;
    return YES;
}

NSDate *KamoDateFromString(NSString *string) {
    const char *s = [string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].UTF8String;
    if (!s) return nil;
    int year, month, day, hour = 0, minute = 0, second = 0;
    double fraction = 0;
    if (!KamoParseDigits(&s, 4, &year) || *s++ != '-' ||
        !KamoParseDigits(&s, 2, &month) || *s++ != '-' ||
        !KamoParseDigits(&s, 2, &day)) {
        return nil;
    }
    long offset = 0;
    if (*s == 'T' || *s == 't' || *s == ' ') {
        s++;
        if (!KamoParseDigits(&s, 2, &hour) || *s++ != ':' || !KamoParseDigits(&s, 2, &minute)) return nil;
        if (*s == ':') {
            s++;
            if (!KamoParseDigits(&s, 2, &second)) return nil;
            if (*s == '.' || *s == ',') {
                s++;
                double scale = 0.1;
                if (*s < '0' || *s > '9') return nil;
                while (*s >= '0' && *s <= '9') {
                    fraction += (*s - '0') * scale;
                    scale /= 10;
                    s++;
                }
            }
        }
        if (*s == 'Z' || *s == 'z') {
            s++;
        } else if (*s == '+' || *s == '-') {
            int sign = *s == '-' ? -1 : 1;
            int oh, om = 0;
            s++;
            if (!KamoParseDigits(&s, 2, &oh)) return nil;
            if (*s == ':') s++;
            if (*s) { if (!KamoParseDigits(&s, 2, &om)) return nil; }
            offset = sign * (oh * 3600L + om * 60L);
        }
    }
    if (*s != '\0') return nil;
    if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || minute > 59 || second > 60) return nil;

    struct tm tm = {0};
    tm.tm_year = year - 1900;
    tm.tm_mon = month - 1;
    tm.tm_mday = day;
    tm.tm_hour = hour;
    tm.tm_min = minute;
    tm.tm_sec = second;
    time_t t = timegm(&tm);
    return [NSDate dateWithTimeIntervalSince1970:(double)t - offset + fraction];
}

void KamoRaiseDatabaseError(NSError *error) {
    NSString *reason = error.localizedDescription ?: @"database error";
    NSString *sql = error.userInfo[KamoDatabaseSQLKey];
    if (sql) reason = [NSString stringWithFormat:@"%@ (SQL: %@)", reason, sql];
    NSDictionary *info = error ? @{NSUnderlyingErrorKey: error} : nil;
    @throw [NSException exceptionWithName:KamoDatabaseExceptionName reason:reason userInfo:info];
}

#pragma mark - Default database configuration

static NSLock *gDefaultLock;
static KamoDatabase *gDefaultDatabase;
static NSString *gDefaultRootPath;
static NSString *(^gRootPathProvider)(void);

static void KamoDefaultsInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gDefaultLock = [NSLock new]; });
}

void KamoORMDatabaseSetRootPathProvider(NSString *_Nullable (^provider)(void)) {
    KamoDefaultsInit();
    [gDefaultLock lock];
    gRootPathProvider = [provider copy];
    [gDefaultLock unlock];
}

#pragma mark - KamoDatabase

@implementation KamoDatabase {
    sqlite3 *_db;
    NSRecursiveLock *_lock;
    NSMutableDictionary<NSString *, NSValue *> *_statements;
    NSInteger _transactionDepth;
}

+ (instancetype)databaseWithPath:(NSString *)path error:(NSError **)error {
    return [[self alloc] initWithPath:path error:error];
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
- (instancetype)init {
    // NS_UNAVAILABLE is a no-op with GNUstep, so also refuse at runtime.
    [NSException raise:NSInvalidArgumentException format:@"use -initWithPath:error:"];
    return nil;
}
#pragma clang diagnostic pop


- (instancetype)initWithPath:(NSString *)path error:(NSError **)error {
    self = [super init];
    if (!self) return nil;
    _path = [path copy];
    _lock = [NSRecursiveLock new];
    _statements = [NSMutableDictionary new];

    BOOL memory = [path isEqualToString:@":memory:"] || path.length == 0;
    if (!memory) {
        NSString *dir = path.stringByDeletingLastPathComponent;
        if (dir.length) {
            [[NSFileManager defaultManager] createDirectoryAtPath:dir
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:NULL];
        }
    }

    int flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX;
    int rc = sqlite3_open_v2(memory ? ":memory:" : path.fileSystemRepresentation, &_db, flags, NULL);
    if (rc != SQLITE_OK) {
        if (error) *error = [self errorWithCode:rc sql:nil];
        if (_db) sqlite3_close(_db);
        _db = NULL;
        return nil;
    }
    sqlite3_extended_result_codes(_db, 1);
    sqlite3_busy_timeout(_db, 5000);

    NSString *setup = memory
        ? @"PRAGMA foreign_keys = ON;"
        : @"PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;";
    if (![self executeScript:setup error:error]) {
        [self close];
        return nil;
    }
    return self;
}

- (void)dealloc {
    [self close];
}

- (void)close {
    [_lock lock];
    for (NSValue *value in _statements.allValues) {
        sqlite3_finalize((sqlite3_stmt *)value.pointerValue);
    }
    [_statements removeAllObjects];
    if (_db) {
        sqlite3_close_v2(_db);
        _db = NULL;
    }
    [_lock unlock];
}

#pragma mark Default database

+ (NSString *)defaultRootPath {
    KamoDefaultsInit();
    [gDefaultLock lock];
    NSString *root = gDefaultRootPath;
    NSString *(^provider)(void) = gRootPathProvider;
    [gDefaultLock unlock];
    if (!root && provider) root = provider();
    return root.length ? root : [NSFileManager defaultManager].currentDirectoryPath;
}

+ (void)setDefaultRootPath:(NSString *)rootPath {
    KamoDefaultsInit();
    [gDefaultLock lock];
    gDefaultRootPath = [rootPath copy];
    [gDefaultLock unlock];
}

+ (NSString *)defaultDatabasePath {
    NSString *path = KamoEnvGet(@"DB_PATH", @"database/app.sqlite3");
    if ([path isEqualToString:@":memory:"] || path.isAbsolutePath) return path;
    return [[self defaultRootPath] stringByAppendingPathComponent:path];
}

+ (KamoDatabase *)defaultDatabase {
    KamoDefaultsInit();
    [gDefaultLock lock];
    KamoDatabase *db = gDefaultDatabase;
    [gDefaultLock unlock];
    if (db) return db;

    NSString *path = [self defaultDatabasePath];
    NSError *error = nil;
    KamoDatabase *opened = [[KamoDatabase alloc] initWithPath:path error:&error];
    if (!opened) KamoRaiseDatabaseError(error);

    [gDefaultLock lock];
    if (!gDefaultDatabase) gDefaultDatabase = opened;
    db = gDefaultDatabase;
    [gDefaultLock unlock];
    return db;
}

+ (void)setDefaultDatabase:(KamoDatabase *)database {
    KamoDefaultsInit();
    [gDefaultLock lock];
    gDefaultDatabase = database;
    [gDefaultLock unlock];
}

#pragma mark Errors

- (NSError *)errorWithCode:(int)code sql:(NSString *)sql {
    NSString *message = _db ? @(sqlite3_errmsg(_db)) : @(sqlite3_errstr(code));
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:message ?: @"SQLite error"
                                                                   forKey:NSLocalizedDescriptionKey];
    if (sql) info[KamoDatabaseSQLKey] = sql;
    return [NSError errorWithDomain:KamoDatabaseErrorDomain code:code userInfo:info];
}

static NSError *KamoMakeError(NSInteger code, NSString *message, NSString *sql) {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey];
    if (sql) info[KamoDatabaseSQLKey] = sql;
    return [NSError errorWithDomain:KamoDatabaseErrorDomain code:code userInfo:info];
}

#pragma mark Statements

- (void)withLock:(NS_NOESCAPE void (^)(KamoDatabase *))block {
    [_lock lock];
    @try {
        block(self);
    } @finally {
        [_lock unlock];
    }
}

// Must be called with the lock held. The returned statement is reset and has
// its bindings applied.
- (sqlite3_stmt *)prepare:(NSString *)sql params:(NSArray *)params error:(NSError **)error {
    if (!_db) {
        if (error) *error = KamoMakeError(KamoDatabaseErrorClosed, @"database is closed", sql);
        return NULL;
    }
    sqlite3_stmt *stmt = (sqlite3_stmt *)_statements[sql].pointerValue;
    if (stmt) {
        sqlite3_reset(stmt);
        sqlite3_clear_bindings(stmt);
    } else {
        const char *tail = NULL;
        int rc = sqlite3_prepare_v2(_db, sql.UTF8String, -1, &stmt, &tail);
        if (rc != SQLITE_OK) {
            if (error) *error = [self errorWithCode:rc sql:sql];
            sqlite3_finalize(stmt);
            return NULL;
        }
        if (!stmt) {
            if (error) *error = KamoMakeError(SQLITE_MISUSE, @"empty statement", sql);
            return NULL;
        }
        if (_statements.count >= KamoStatementCacheLimit) {
            for (NSValue *value in _statements.allValues) sqlite3_finalize((sqlite3_stmt *)value.pointerValue);
            [_statements removeAllObjects];
        }
        _statements[sql] = [NSValue valueWithPointer:stmt];
    }

    int expected = sqlite3_bind_parameter_count(stmt);
    if ((int)params.count != expected) {
        if (error) {
            NSString *message = [NSString stringWithFormat:@"statement expects %d parameters, %lu given",
                                 expected, (unsigned long)params.count];
            *error = KamoMakeError(SQLITE_RANGE, message, sql);
        }
        return NULL;
    }
    for (int i = 0; i < expected; i++) {
        if (![self bind:params[i] to:stmt index:i + 1 sql:sql error:error]) {
            sqlite3_clear_bindings(stmt);
            return NULL;
        }
    }
    return stmt;
}

- (BOOL)bind:(id)value to:(sqlite3_stmt *)stmt index:(int)index sql:(NSString *)sql error:(NSError **)error {
    int rc;
    if (value == nil || value == (id)[NSNull null]) {
        rc = sqlite3_bind_null(stmt, index);
    } else if ([value isKindOfClass:[NSString class]]) {
        const char *text = [value UTF8String];
        rc = sqlite3_bind_text(stmt, index, text, -1, SQLITE_TRANSIENT);
    } else if ([value isKindOfClass:[NSNumber class]]) {
        const char *type = [value objCType];
        char t = type ? type[0] : 'q';
        if (t == 'f' || t == 'd') {
            rc = sqlite3_bind_double(stmt, index, [value doubleValue]);
        } else if ((t == 'Q' || t == 'L') && [value unsignedLongLongValue] > (unsigned long long)INT64_MAX) {
            rc = sqlite3_bind_double(stmt, index, [value doubleValue]);
        } else {
            rc = sqlite3_bind_int64(stmt, index, [value longLongValue]);
        }
    } else if ([value isKindOfClass:[NSData class]]) {
        NSData *data = value;
        // A zero-length blob must not be bound as NULL.
        rc = sqlite3_bind_blob(stmt, index, data.length ? data.bytes : "", (int)data.length, SQLITE_TRANSIENT);
    } else if ([value isKindOfClass:[NSDate class]]) {
        rc = sqlite3_bind_text(stmt, index, KamoDateToString(value).UTF8String, -1, SQLITE_TRANSIENT);
    } else if (([value isKindOfClass:[NSDictionary class]] || [value isKindOfClass:[NSArray class]]) &&
               [NSJSONSerialization isValidJSONObject:value]) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL];
        NSString *text = json ? [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] : nil;
        if (!text) goto unsupported;
        rc = sqlite3_bind_text(stmt, index, text.UTF8String, -1, SQLITE_TRANSIENT);
    } else {
        goto unsupported;
    }
    if (rc != SQLITE_OK) {
        if (error) *error = [self errorWithCode:rc sql:sql];
        return NO;
    }
    return YES;

unsupported:
    if (error) {
        NSString *message = [NSString stringWithFormat:@"cannot bind a value of class %@ (parameter %d)",
                             NSStringFromClass([value class]), index];
        *error = KamoMakeError(KamoDatabaseErrorUnsupportedParameter, message, sql);
    }
    return NO;
}

static id KamoColumnValue(sqlite3_stmt *stmt, int i) {
    switch (sqlite3_column_type(stmt, i)) {
        case SQLITE_INTEGER:
            return @(sqlite3_column_int64(stmt, i));
        case SQLITE_FLOAT:
            return @(sqlite3_column_double(stmt, i));
        case SQLITE_TEXT: {
            const unsigned char *text = sqlite3_column_text(stmt, i);
            int length = sqlite3_column_bytes(stmt, i);
            if (!text) return @"";
            NSString *string = [[NSString alloc] initWithBytes:text length:(NSUInteger)length encoding:NSUTF8StringEncoding];
            // Invalid UTF-8 stored as text: hand back the bytes rather than nothing.
            return string ?: [NSData dataWithBytes:text length:(NSUInteger)length];
        }
        case SQLITE_BLOB: {
            const void *bytes = sqlite3_column_blob(stmt, i);
            int length = sqlite3_column_bytes(stmt, i);
            return bytes ? [NSData dataWithBytes:bytes length:(NSUInteger)length] : [NSData data];
        }
        default:
            return [NSNull null];
    }
}

// Steps `stmt` to completion, collecting rows if `rows` is non-nil.
- (BOOL)run:(sqlite3_stmt *)stmt sql:(NSString *)sql rows:(NSMutableArray *)rows error:(NSError **)error {
    int columns = sqlite3_column_count(stmt);
    NSMutableArray<NSString *> *names = nil;
    if (rows && columns > 0) {
        names = [NSMutableArray arrayWithCapacity:(NSUInteger)columns];
        for (int i = 0; i < columns; i++) {
            const char *name = sqlite3_column_name(stmt, i);
            [names addObject:name ? @(name) : [NSString stringWithFormat:@"column%d", i]];
        }
    }
    int rc;
    while ((rc = sqlite3_step(stmt)) == SQLITE_ROW) {
        if (!rows) continue;
        NSMutableDictionary *row = [NSMutableDictionary dictionaryWithCapacity:(NSUInteger)columns];
        for (int i = 0; i < columns; i++) {
            row[names[(NSUInteger)i]] = KamoColumnValue(stmt, i);
        }
        [rows addObject:row];
    }
    BOOL ok = rc == SQLITE_DONE;
    if (!ok && error) *error = [self errorWithCode:rc sql:sql];
    sqlite3_reset(stmt);
    sqlite3_clear_bindings(stmt);
    return ok;
}

- (BOOL)execute:(NSString *)sql params:(NSArray *)params error:(NSError **)error {
    [_lock lock];
    @try {
        sqlite3_stmt *stmt = [self prepare:sql params:params error:error];
        return stmt ? [self run:stmt sql:sql rows:nil error:error] : NO;
    } @finally {
        [_lock unlock];
    }
}

- (NSArray<NSDictionary<NSString *, id> *> *)query:(NSString *)sql params:(NSArray *)params error:(NSError **)error {
    [_lock lock];
    @try {
        sqlite3_stmt *stmt = [self prepare:sql params:params error:error];
        if (!stmt) return nil;
        NSMutableArray *rows = [NSMutableArray new];
        return [self run:stmt sql:sql rows:rows error:error] ? rows : nil;
    } @finally {
        [_lock unlock];
    }
}

- (NSNumber *)insert:(NSString *)sql params:(NSArray *)params error:(NSError **)error {
    [_lock lock];
    @try {
        sqlite3_stmt *stmt = [self prepare:sql params:params error:error];
        if (!stmt || ![self run:stmt sql:sql rows:nil error:error]) return nil;
        return @(sqlite3_last_insert_rowid(_db));
    } @finally {
        [_lock unlock];
    }
}

- (NSInteger)update:(NSString *)sql params:(NSArray *)params error:(NSError **)error {
    [_lock lock];
    @try {
        sqlite3_stmt *stmt = [self prepare:sql params:params error:error];
        if (!stmt || ![self run:stmt sql:sql rows:nil error:error]) return -1;
        return sqlite3_changes(_db);
    } @finally {
        [_lock unlock];
    }
}

- (BOOL)executeScript:(NSString *)sql error:(NSError **)error {
    [_lock lock];
    @try {
        if (!_db) {
            if (error) *error = KamoMakeError(KamoDatabaseErrorClosed, @"database is closed", sql);
            return NO;
        }
        char *message = NULL;
        int rc = sqlite3_exec(_db, sql.UTF8String, NULL, NULL, &message);
        if (rc != SQLITE_OK) {
            if (error) {
                NSString *text = message ? @(message) : @(sqlite3_errstr(rc));
                *error = KamoMakeError(rc, text, sql);
            }
            sqlite3_free(message);
            return NO;
        }
        return YES;
    } @finally {
        [_lock unlock];
    }
}

#pragma mark Transactions

- (BOOL)inTransaction {
    [_lock lock];
    BOOL result = _transactionDepth > 0;
    [_lock unlock];
    return result;
}

- (BOOL)transaction:(NS_NOESCAPE BOOL (^)(KamoDatabase *))block error:(NSError **)error {
    [_lock lock];
    @try {
        NSInteger depth = _transactionDepth;
        NSString *savepoint = [NSString stringWithFormat:@"kamo_sp_%ld", (long)depth];
        NSString *begin = depth == 0 ? @"BEGIN IMMEDIATE" : [@"SAVEPOINT " stringByAppendingString:savepoint];
        if (![self executeScript:begin error:error]) return NO;
        _transactionDepth++;

        BOOL committed = NO;
        NSError *blockError = nil;
        @try {
            BOOL ok = block(self);
            if (ok) {
                NSString *commit = depth == 0 ? @"COMMIT" : [@"RELEASE " stringByAppendingString:savepoint];
                committed = [self executeScript:commit error:&blockError];
            } else {
                blockError = KamoMakeError(KamoDatabaseErrorRolledBack, @"transaction rolled back", nil);
            }
        } @finally {
            if (!committed) {
                NSString *rollback = depth == 0
                    ? @"ROLLBACK"
                    : [NSString stringWithFormat:@"ROLLBACK TO %@; RELEASE %@", savepoint, savepoint];
                [self executeScript:rollback error:NULL];
            }
            _transactionDepth = depth;
        }
        if (!committed && error) *error = blockError;
        return committed;
    } @finally {
        [_lock unlock];
    }
}

- (int64_t)lastInsertRowId {
    [_lock lock];
    int64_t result = _db ? sqlite3_last_insert_rowid(_db) : 0;
    [_lock unlock];
    return result;
}

- (NSInteger)changes {
    [_lock lock];
    NSInteger result = _db ? sqlite3_changes(_db) : 0;
    [_lock unlock];
    return result;
}

#pragma mark Introspection

- (BOOL)tableExists:(NSString *)table {
    NSArray *rows = [self query:@"SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?"
                         params:@[table] error:NULL];
    return rows.count > 0;
}

- (NSArray<NSString *> *)columnsOfTable:(NSString *)table {
    NSArray *rows = [self query:@"SELECT name FROM pragma_table_info(?)" params:@[table] error:NULL];
    NSMutableArray *names = [NSMutableArray new];
    for (NSDictionary *row in rows) {
        if ([row[@"name"] isKindOfClass:[NSString class]]) [names addObject:row[@"name"]];
    }
    return names;
}

- (NSArray<NSString *> *)tableNames {
    NSArray *rows = [self query:@"SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
                         params:nil error:NULL];
    NSMutableArray *names = [NSMutableArray new];
    for (NSDictionary *row in rows) {
        if ([row[@"name"] isKindOfClass:[NSString class]]) [names addObject:row[@"name"]];
    }
    return names;
}

@end

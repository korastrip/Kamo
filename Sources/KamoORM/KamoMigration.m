#import "KamoMigration.h"
#import "KamoORMInternal.h"
#import <objc/runtime.h>

#include <stdlib.h>

static NSString *const KamoMigrationsTable = @"kamo_migrations";

// Every loaded class inheriting (directly or not) from `base`, by name. Uses
// only runtime functions, so no class receives +initialize just for this.
static NSArray<Class> *KamoSubclassesOf(Class base) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return @[];
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    count = objc_getClassList(classes, count);
    NSMutableArray<Class> *result = [NSMutableArray new];
    for (int i = 0; i < count; i++) {
        for (Class ancestor = class_getSuperclass(classes[i]); ancestor; ancestor = class_getSuperclass(ancestor)) {
            if (ancestor == base) {
                [result addObject:classes[i]];
                break;
            }
        }
    }
    free(classes);
    [result sortUsingComparator:^NSComparisonResult(Class a, Class b) {
        return [@(class_getName(a)) compare:@(class_getName(b))];
    }];
    return result;
}

static NSError *KamoErrorFromException(NSException *exception, NSString *context) {
    NSError *underlying = exception.userInfo[NSUnderlyingErrorKey];
    NSString *message = [NSString stringWithFormat:@"%@: %@", context, exception.reason ?: exception.name];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey];
    if ([underlying isKindOfClass:[NSError class]]) info[NSUnderlyingErrorKey] = underlying;
    return [NSError errorWithDomain:KamoDatabaseErrorDomain code:KamoDatabaseErrorException userInfo:info];
}

static NSError *KamoContextError(NSError *error, NSString *context) {
    NSString *message = [NSString stringWithFormat:@"%@: %@", context, error.localizedDescription ?: @"failed"];
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey];
    if (error) info[NSUnderlyingErrorKey] = error;
    return [NSError errorWithDomain:KamoDatabaseErrorDomain code:error ? error.code : KamoDatabaseErrorException userInfo:info];
}

#pragma mark - KamoMigration

@implementation KamoMigration

+ (NSString *)migrationName {
    return NSStringFromClass(self);
}

- (void)up:(KamoSchemaBuilder *)schema {}
- (void)down:(KamoSchemaBuilder *)schema {}

@end

#pragma mark - KamoMigrationStatus

@implementation KamoMigrationStatus

- (instancetype)initWithName:(NSString *)name batch:(NSInteger)batch migratedAt:(NSDate *)migratedAt missing:(BOOL)missing {
    self = [super init];
    if (self) {
        _name = [name copy];
        _batch = batch;
        _migratedAt = migratedAt;
        _pending = batch == 0;
        _missing = missing;
    }
    return self;
}

@end

#pragma mark - KamoMigrator

@implementation KamoMigrator

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
- (instancetype)init {
    // NS_UNAVAILABLE is a no-op with GNUstep, so also refuse at runtime.
    [NSException raise:NSInvalidArgumentException format:@"use -initWithDatabase:"];
    return nil;
}
#pragma clang diagnostic pop


+ (NSArray<Class> *)discoverMigrations {
    return KamoSubclassesOf([KamoMigration class]);
}

- (instancetype)initWithDatabase:(KamoDatabase *)database {
    return [self initWithDatabase:database migrations:[KamoMigrator discoverMigrations]];
}

- (instancetype)initWithDatabase:(KamoDatabase *)database migrations:(NSArray<Class> *)migrations {
    self = [super init];
    if (self) {
        _database = database;
        _migrations = [migrations sortedArrayUsingComparator:^NSComparisonResult(Class a, Class b) {
            return [[a migrationName] compare:[b migrationName]];
        }];
    }
    return self;
}

- (BOOL)ensureTable:(NSError **)error {
    NSString *sql = @"CREATE TABLE IF NOT EXISTS \"kamo_migrations\" ("
                     "\"id\" INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, "
                     "\"name\" VARCHAR(255) NOT NULL UNIQUE, "
                     "\"batch\" INTEGER NOT NULL, "
                     "\"migrated_at\" DATETIME NOT NULL)";
    return [_database execute:sql params:nil error:error];
}

- (NSArray<NSDictionary *> *)records:(NSError **)error {
    if (![self ensureTable:error]) return nil;
    return [_database query:@"SELECT name, batch, migrated_at FROM \"kamo_migrations\" ORDER BY id"
                     params:nil error:error];
}

- (Class)migrationNamed:(NSString *)name {
    for (Class cls in _migrations) {
        if ([[cls migrationName] isEqualToString:name]) return cls;
    }
    return Nil;
}

// Runs up: or down: and the bookkeeping change in one transaction.
- (BOOL)apply:(Class)cls up:(BOOL)up batch:(NSInteger)batch error:(NSError **)error {
    NSString *name = [cls migrationName];
    if (self.progressHandler) self.progressHandler(name, NO, nil);
    NSError *failure = nil;
    BOOL ok = [self apply:cls name:name up:up batch:batch error:&failure];
    if (self.progressHandler) self.progressHandler(name, YES, ok ? nil : failure);
    if (!ok && error) *error = failure;
    return ok;
}

- (BOOL)apply:(Class)cls name:(NSString *)name up:(BOOL)up batch:(NSInteger)batch error:(NSError **)error {
    __block NSException *raised = nil;
    __block NSError *recordError = nil;
    NSError *transactionError = nil;
    BOOL ok = [_database transaction:^BOOL(KamoDatabase *db) {
        @try {
            KamoSchemaBuilder *schema = [[KamoSchemaBuilder alloc] initWithDatabase:db];
            KamoMigration *migration = [cls new];
            if (up) [migration up:schema];
            else [migration down:schema];
        } @catch (NSException *exception) {
            raised = exception;
            return NO;
        }
        BOOL recorded = up
            ? [db execute:@"INSERT INTO \"kamo_migrations\" (name, batch, migrated_at) VALUES (?, ?, ?)"
                   params:@[name, @(batch), [NSDate date]] error:&recordError]
            : [db execute:@"DELETE FROM \"kamo_migrations\" WHERE name = ?" params:@[name] error:&recordError];
        return recorded;
    } error:&transactionError];
    if (ok) return YES;
    if (error) {
        if (raised) *error = KamoErrorFromException(raised, name);
        else *error = KamoContextError(recordError ?: transactionError, name);
    }
    return NO;
}

- (NSArray<NSString *> *)run:(NSError **)error {
    NSArray<NSDictionary *> *records = [self records:error];
    if (!records) return nil;
    NSMutableSet<NSString *> *done = [NSMutableSet new];
    NSInteger lastBatch = 0;
    for (NSDictionary *record in records) {
        if ([record[@"name"] isKindOfClass:[NSString class]]) [done addObject:record[@"name"]];
        lastBatch = MAX(lastBatch, [record[@"batch"] integerValue]);
    }

    NSMutableArray<NSString *> *ran = [NSMutableArray new];
    for (Class cls in _migrations) {
        NSString *name = [cls migrationName];
        if ([done containsObject:name]) continue;
        if (![self apply:cls up:YES batch:lastBatch + 1 error:error]) return nil;
        [ran addObject:name];
    }
    return ran;
}

- (NSArray<NSString *> *)rollback:(NSError **)error {
    if (![self ensureTable:error]) return nil;
    NSArray<NSDictionary *> *rows = [_database query:
        @"SELECT name FROM \"kamo_migrations\" WHERE batch = (SELECT MAX(batch) FROM \"kamo_migrations\") ORDER BY name DESC"
                                              params:nil error:error];
    if (!rows) return nil;

    NSMutableArray<NSString *> *rolledBack = [NSMutableArray new];
    for (NSDictionary *row in rows) {
        NSString *name = row[@"name"];
        Class cls = [name isKindOfClass:[NSString class]] ? [self migrationNamed:name] : Nil;
        if (!cls) {
            if (error) {
                NSString *message = [NSString stringWithFormat:@"%@ is recorded as run but its class is not linked", name];
                *error = [NSError errorWithDomain:KamoDatabaseErrorDomain code:KamoDatabaseErrorNotFound
                                         userInfo:@{NSLocalizedDescriptionKey: message}];
            }
            return nil;
        }
        if (![self apply:cls up:NO batch:0 error:error]) return nil;
        [rolledBack addObject:name];
    }
    return rolledBack;
}

- (NSArray<NSString *> *)reset:(NSError **)error {
    NSMutableArray<NSString *> *all = [NSMutableArray new];
    while (YES) {
        NSArray<NSString *> *names = [self rollback:error];
        if (!names) return nil;
        if (names.count == 0) return all;
        [all addObjectsFromArray:names];
    }
}

- (BOOL)dropAllTables:(NSError **)error {
    __block BOOL dropped = YES;
    __block NSError *dropError = nil;
    [_database withLock:^(KamoDatabase *db) {
        // PRAGMA foreign_keys is a no-op inside a transaction, hence no transaction here.
        [db executeScript:@"PRAGMA foreign_keys = OFF" error:NULL];
        for (NSString *table in db.tableNames) {
            NSString *sql = [@"DROP TABLE IF EXISTS " stringByAppendingString:KamoORMQuoteName(table)];
            if (![db execute:sql params:nil error:&dropError]) {
                dropped = NO;
                break;
            }
        }
        [db executeScript:@"PRAGMA foreign_keys = ON" error:NULL];
    }];
    if (!dropped && error) *error = dropError;
    return dropped;
}

- (NSArray<NSString *> *)fresh:(NSError **)error {
    if (![self dropAllTables:error]) return nil;
    return [self run:error];
}

- (NSArray<KamoMigrationStatus *> *)status {
    NSArray<NSDictionary *> *records = [self records:NULL] ?: @[];
    NSMutableDictionary<NSString *, NSDictionary *> *byName = [NSMutableDictionary new];
    for (NSDictionary *record in records) {
        if ([record[@"name"] isKindOfClass:[NSString class]]) byName[record[@"name"]] = record;
    }
    NSMutableSet<NSString *> *names = [NSMutableSet setWithArray:byName.allKeys];
    for (Class cls in _migrations) [names addObject:[cls migrationName]];

    NSMutableArray<KamoMigrationStatus *> *result = [NSMutableArray new];
    for (NSString *name in [names.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *record = byName[name];
        id migratedAt = record[@"migrated_at"];
        NSDate *date = [migratedAt isKindOfClass:[NSString class]] ? KamoDateFromString(migratedAt) : nil;
        [result addObject:[[KamoMigrationStatus alloc] initWithName:name
                                                              batch:[record[@"batch"] integerValue]
                                                         migratedAt:date
                                                            missing:record && ![self migrationNamed:name]]];
    }
    return result;
}

@end

#pragma mark - KamoSeeder

@implementation KamoSeeder

- (void)run:(KamoDatabase *)database {}

+ (NSArray<Class> *)discoverSeeders {
    return KamoSubclassesOf([KamoSeeder class]);
}

+ (NSArray<NSString *> *)runSeeders:(NSArray<Class> *)seeders database:(KamoDatabase *)database error:(NSError **)error {
    NSMutableArray<NSString *> *ran = [NSMutableArray new];
    for (Class cls in seeders) {
        NSString *name = NSStringFromClass(cls);
        __block NSException *raised = nil;
        NSError *transactionError = nil;
        BOOL ok = [database transaction:^BOOL(KamoDatabase *db) {
            @try {
                [(KamoSeeder *)[cls new] run:db];
                return YES;
            } @catch (NSException *exception) {
                raised = exception;
                return NO;
            }
        } error:&transactionError];
        if (!ok) {
            if (error) *error = raised ? KamoErrorFromException(raised, name) : KamoContextError(transactionError, name);
            return nil;
        }
        [ran addObject:name];
    }
    return ran;
}

@end

#import <Foundation/Foundation.h>
#import <KamoORM/KamoDatabase.h>
#import <KamoORM/KamoSchemaBuilder.h>

NS_ASSUME_NONNULL_BEGIN

/// Base class for migrations. Convention: one file per migration,
/// database/migrations/Migration_<YYYYMMDDHHMMSS>_<Name>.m, declaring a class
/// with the same name. Migrations are discovered at runtime (every loaded
/// subclass) and run in class-name order, so the timestamp orders them.
///
///     @interface Migration_20261218120000_CreatePosts : KamoMigration
///     @end
///
///     @implementation Migration_20261218120000_CreatePosts
///     - (void)up:(KamoSchemaBuilder *)schema {
///         [schema createTable:@"posts" with:^(KamoTableBuilder *table) {
///             [table increments:@"id"];
///             [table string:@"title"];
///             [table timestamps];
///         }];
///     }
///     - (void)down:(KamoSchemaBuilder *)schema {
///         [schema dropTable:@"posts"];
///     }
///     @end
///
/// The class must be linked into the executable: compile the file into the
/// app target (a static library would need -ObjC / --whole-archive).
@interface KamoMigration : NSObject
/// The name recorded in kamo_migrations: the class name.
+ (NSString *)migrationName;
- (void)up:(KamoSchemaBuilder *)schema;
- (void)down:(KamoSchemaBuilder *)schema;
@end

@interface KamoMigrationStatus : NSObject
@property (nonatomic, copy, readonly) NSString *name;
/// 0 while pending.
@property (nonatomic, readonly) NSInteger batch;
@property (nonatomic, strong, readonly, nullable) NSDate *migratedAt;
@property (nonatomic, readonly, getter=isPending) BOOL pending;
/// Recorded as run, but no class with this name is linked.
@property (nonatomic, readonly, getter=isMissing) BOOL missing;
@end

/// Runs migrations and records them in the `kamo_migrations` table
/// (id, name, batch, migrated_at). Each migration runs in its own
/// transaction together with its bookkeeping row, so a failing migration
/// leaves nothing behind; the migrations before it stay applied.
@interface KamoMigrator : NSObject

/// Uses every linked KamoMigration subclass.
- (instancetype)initWithDatabase:(KamoDatabase *)database;
/// Uses the given classes only (tests, custom setups); sorted by name.
- (instancetype)initWithDatabase:(KamoDatabase *)database migrations:(NSArray<Class> *)migrations NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, strong, readonly) KamoDatabase *database;
@property (nonatomic, copy, readonly) NSArray<Class> *migrations;

/// Every linked KamoMigration subclass, sorted by class name.
+ (NSArray<Class> *)discoverMigrations;

/// Called on the calling thread before (`finished` NO) and after (`finished`
/// YES, `error` nil on success) each migration is applied or rolled back.
/// The migration commands use it to print one line per migration.
@property (nonatomic, copy, nullable) void (^progressHandler)(NSString *name, BOOL finished, NSError *_Nullable error);

/// Runs pending migrations as a new batch. Returns their names (empty when
/// nothing is pending), nil on failure.
- (nullable NSArray<NSString *> *)run:(NSError **)error;
/// Rolls back the last batch, newest first. Returns the names rolled back.
- (nullable NSArray<NSString *> *)rollback:(NSError **)error;
/// Rolls back every batch.
- (nullable NSArray<NSString *> *)reset:(NSError **)error;
/// Drops every table (foreign keys disabled meanwhile), then runs all
/// migrations. Returns the names run.
- (nullable NSArray<NSString *> *)fresh:(NSError **)error;
/// Drops every table, the migrations table included (what fresh: does first).
- (BOOL)dropAllTables:(NSError **)error;

/// Applied and pending migrations, sorted by name.
- (NSArray<KamoMigrationStatus *> *)status;

@end

/// Base class for seeders: database/seeders/<Name>Seeder.m declaring a
/// KamoSeeder subclass. `db:seed` runs all of them in class-name order, each
/// in a transaction.
@interface KamoSeeder : NSObject
- (void)run:(KamoDatabase *)database;

/// Every linked KamoSeeder subclass, sorted by class name.
+ (NSArray<Class> *)discoverSeeders;
/// Runs `seeders` in order, each in a transaction. Stops at the first
/// failure (an exception raised by -run:). Returns the names run.
+ (nullable NSArray<NSString *> *)runSeeders:(NSArray<Class> *)seeders
                                    database:(KamoDatabase *)database
                                       error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END

// Umbrella header: #import <KamoORM/KamoORM.h> and link Kamo::KamoORM.
#import <Foundation/Foundation.h>
#import <KamoORM/KamoDatabase.h>
#import <KamoORM/KamoQuery.h>
#import <KamoORM/KamoModel.h>
#import <KamoORM/KamoSchemaBuilder.h>
#import <KamoORM/KamoMigration.h>

NS_ASSUME_NONNULL_BEGIN

@class KamoApplication;

/// Wires KamoORM into an application.
@interface KamoORM : NSObject

/// Makes the default database resolve DB_PATH against app.rootPath (read
/// lazily, on first use) and registers the commands:
///
///     migration:run                     run pending migrations
///     migration:rollback [--force]      roll back the last batch
///     migration:status                  list migrations
///     migration:reset [--force]         roll back every batch
///     migration:fresh [--seed] [--force] drop all tables, migrate (and seed)
///     db:seed [SeederClass ...] [--force] run seeders
///
/// --force is required in production for the destructive commands and db:seed.
+ (void)registerCommandsWithApplication:(KamoApplication *)app;

@end

NS_ASSUME_NONNULL_END

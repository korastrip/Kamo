#import "KamoORM.h"
#import "KamoORMInternal.h"
#import <KamoCore/KamoApplication.h>

static int KamoFail(KamoTerminal *terminal, NSString *message) {
    [terminal error:message];
    return 1;
}

static NSString *KamoErrorMessage(NSError *error) {
    NSString *message = error.localizedDescription ?: @"unknown error";
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    NSString *sql = underlying.userInfo[KamoDatabaseSQLKey] ?: error.userInfo[KamoDatabaseSQLKey];
    // Errors raised by the schema builder already end with "(SQL: ...)".
    if (!sql || [message rangeOfString:sql].location != NSNotFound) return message;
    return [NSString stringWithFormat:@"%@\nSQL: %@", message, sql];
}

@implementation KamoORM

+ (BOOL)allowDestructive:(KamoApplication *)app arguments:(NSArray<NSString *> *)arguments command:(NSString *)command {
    if (!app.env.production || [arguments containsObject:@"--force"]) return YES;
    KamoFail(app.terminal, [NSString stringWithFormat:@"%@ is destructive; pass --force to run it in production.", command]);
    return NO;
}

+ (KamoMigrator *)migrator {
    return [[KamoMigrator alloc] initWithDatabase:[KamoDatabase defaultDatabase]];
}

// One line per migration ("  Migration_..._CreatePosts ...... 4ms DONE"),
// under an INFO heading printed before the first one.
+ (KamoMigrator *)migratorReportingTo:(KamoTerminal *)terminal heading:(NSString *)heading {
    KamoMigrator *migrator = [self migrator];
    __block KamoTerminalTask *task = nil;
    __block BOOL headed = NO;
    migrator.progressHandler = ^(NSString *name, BOOL finished, NSError *error) {
        if (!finished) {
            if (!headed) [terminal info:heading];
            headed = YES;
            task = [terminal beginTask:name];
        } else {
            [task finish:error ? KamoTaskFailed : KamoTaskDone];
            task = nil;
        }
    };
    return migrator;
}

+ (int)report:(NSArray<NSString *> *)names terminal:(KamoTerminal *)terminal empty:(NSString *)empty error:(NSError *)error {
    if (!names) return KamoFail(terminal, KamoErrorMessage(error));
    if (names.count == 0) [terminal info:empty];
    else [terminal newLine];
    return 0;
}

+ (int)seed:(NSArray<NSString *> *)arguments terminal:(KamoTerminal *)terminal {
    NSArray<Class> *available = [KamoSeeder discoverSeeders];
    NSMutableArray<Class> *selected = [NSMutableArray new];
    for (NSString *argument in arguments) {
        if ([argument hasPrefix:@"--"]) continue;
        Class match = Nil;
        for (Class cls in available) {
            if ([NSStringFromClass(cls) isEqualToString:argument]) match = cls;
        }
        if (!match) return KamoFail(terminal, [NSString stringWithFormat:@"No seeder named %@.", argument]);
        [selected addObject:match];
    }
    NSArray<Class> *seeders = selected.count ? selected : available;
    if (!seeders.count) {
        [terminal info:@"No seeders found."];
        return 0;
    }
    [terminal info:@"Seeding database."];
    for (Class cls in seeders) {
        __block NSError *error = nil;
        BOOL ok = [terminal task:NSStringFromClass(cls) run:^BOOL(KamoTerminalTask *task) {
            return [KamoSeeder runSeeders:@[cls] database:[KamoDatabase defaultDatabase] error:&error] != nil;
        }];
        if (!ok) return KamoFail(terminal, KamoErrorMessage(error));
    }
    [terminal newLine];
    return 0;
}

+ (void)registerCommandsWithApplication:(KamoApplication *)app {
    __weak KamoApplication *weakApp = app;
    KamoORMDatabaseSetRootPathProvider(^NSString *{
        return weakApp.rootPath;
    });

    [app registerCommand:@"migration:run" summary:@"Run pending migrations" usage:@"" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        NSError *error = nil;
        NSArray *names = [[self migratorReportingTo:a.terminal heading:@"Running migrations."] run:&error];
        return [self report:names terminal:a.terminal empty:@"Nothing to migrate." error:error];
    }];

    [app registerCommand:@"migration:rollback" summary:@"Roll back the last batch of migrations" usage:@"[--force]" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        if (![self allowDestructive:a arguments:args command:@"migration:rollback"]) return 1;
        NSError *error = nil;
        NSArray *names = [[self migratorReportingTo:a.terminal heading:@"Rolling back migrations."] rollback:&error];
        return [self report:names terminal:a.terminal empty:@"Nothing to roll back." error:error];
    }];

    [app registerCommand:@"migration:status" summary:@"Show which migrations have run" usage:@"" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        KamoTerminal *t = a.terminal;
        NSArray<KamoMigrationStatus *> *statuses = [[self migrator] status];
        if (statuses.count == 0) {
            [t info:@"No migrations found."];
            return 0;
        }
        [t newLine];
        [t row:[t gray:@"Migration name"] detail:[t gray:@"Batch / Status"]];
        for (KamoMigrationStatus *status in statuses) {
            NSString *state = status.pending ? [t style:@"Pending" codes:@"1;33"]
                : [NSString stringWithFormat:@"[%ld] %@", (long)status.batch,
                   status.missing ? [t style:@"Missing" codes:@"1;31"] : [t style:@"Ran" codes:@"1;32"]];
            [t row:status.name detail:state];
        }
        [t newLine];
        return 0;
    }];

    [app registerCommand:@"migration:reset" summary:@"Roll back every migration" usage:@"[--force]" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        if (![self allowDestructive:a arguments:args command:@"migration:reset"]) return 1;
        NSError *error = nil;
        NSArray *names = [[self migratorReportingTo:a.terminal heading:@"Rolling back migrations."] reset:&error];
        return [self report:names terminal:a.terminal empty:@"Nothing to roll back." error:error];
    }];

    [app registerCommand:@"migration:fresh" summary:@"Drop all tables and run every migration (--seed to seed)" usage:@"[--seed] [--force]" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        if (![self allowDestructive:a arguments:args command:@"migration:fresh"]) return 1;
        KamoTerminal *t = a.terminal;
        KamoMigrator *migrator = [self migratorReportingTo:t heading:@"Running migrations."];
        __block NSError *error = nil;
        [t info:@"Preparing database."];
        BOOL dropped = [t task:@"Dropping all tables" run:^BOOL(KamoTerminalTask *task) {
            return [migrator dropAllTables:&error];
        }];
        if (!dropped) return KamoFail(t, KamoErrorMessage(error));
        NSArray *names = [migrator run:&error];
        int status = [self report:names terminal:t empty:@"Nothing to migrate." error:error];
        if (status == 0 && [args containsObject:@"--seed"]) status = [self seed:@[] terminal:t];
        return status;
    }];

    [app registerCommand:@"db:seed" summary:@"Run database seeders (all, or the named classes)" usage:@"[<SeederClass>...] [--force]" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        if (![self allowDestructive:a arguments:args command:@"db:seed"]) return 1;
        return [self seed:args terminal:a.terminal];
    }];
}

@end

#import "KamoORM.h"
#import "KamoORMInternal.h"
#import <KamoCore/KamoApplication.h>

#include <stdio.h>

static void KamoPrint(NSString *line) {
    printf("%s\n", line.UTF8String);
    fflush(stdout);
}

static int KamoFail(NSString *message) {
    fprintf(stderr, "error: %s\n", message.UTF8String);
    return 1;
}

static NSString *KamoErrorMessage(NSError *error) {
    NSString *message = error.localizedDescription ?: @"unknown error";
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    NSString *sql = underlying.userInfo[KamoDatabaseSQLKey] ?: error.userInfo[KamoDatabaseSQLKey];
    return sql ? [NSString stringWithFormat:@"%@\n  SQL: %@", message, sql] : message;
}

@implementation KamoORM

+ (BOOL)allowDestructive:(KamoApplication *)app arguments:(NSArray<NSString *> *)arguments command:(NSString *)command {
    if (!app.env.production || [arguments containsObject:@"--force"]) return YES;
    KamoFail([NSString stringWithFormat:@"%@ is destructive; pass --force to run it in production", command]);
    return NO;
}

+ (KamoMigrator *)migrator {
    return [[KamoMigrator alloc] initWithDatabase:[KamoDatabase defaultDatabase]];
}

+ (int)printNames:(NSArray<NSString *> *)names verb:(NSString *)verb empty:(NSString *)empty error:(NSError *)error {
    if (!names) return KamoFail(KamoErrorMessage(error));
    if (names.count == 0) KamoPrint(empty);
    for (NSString *name in names) KamoPrint([NSString stringWithFormat:@"%@ %@", verb, name]);
    return 0;
}

+ (int)seed:(NSArray<NSString *> *)arguments {
    NSArray<Class> *available = [KamoSeeder discoverSeeders];
    NSMutableArray<Class> *selected = [NSMutableArray new];
    for (NSString *argument in arguments) {
        if ([argument hasPrefix:@"--"]) continue;
        Class match = Nil;
        for (Class cls in available) {
            if ([NSStringFromClass(cls) isEqualToString:argument]) match = cls;
        }
        if (!match) return KamoFail([NSString stringWithFormat:@"no seeder named %@", argument]);
        [selected addObject:match];
    }
    NSArray<Class> *seeders = selected.count ? selected : available;
    NSError *error = nil;
    NSArray<NSString *> *names = [KamoSeeder runSeeders:seeders database:[KamoDatabase defaultDatabase] error:&error];
    return [self printNames:names verb:@"Seeded" empty:@"No seeders found" error:error];
}

+ (void)registerCommandsWithApplication:(KamoApplication *)app {
    __weak KamoApplication *weakApp = app;
    KamoORMDatabaseSetRootPathProvider(^NSString *{
        return weakApp.rootPath;
    });

    [app registerCommand:@"migration:run" summary:@"Run pending migrations" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        NSError *error = nil;
        NSArray *names = [[self migrator] run:&error];
        return [self printNames:names verb:@"Migrated" empty:@"Nothing to migrate" error:error];
    }];

    [app registerCommand:@"migration:rollback" summary:@"Roll back the last batch of migrations" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        if (![self allowDestructive:a arguments:args command:@"migration:rollback"]) return 1;
        NSError *error = nil;
        NSArray *names = [[self migrator] rollback:&error];
        return [self printNames:names verb:@"Rolled back" empty:@"Nothing to roll back" error:error];
    }];

    [app registerCommand:@"migration:status" summary:@"Show which migrations have run" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        NSArray<KamoMigrationStatus *> *statuses = [[self migrator] status];
        if (statuses.count == 0) KamoPrint(@"No migrations");
        for (KamoMigrationStatus *status in statuses) {
            NSString *state = status.pending ? @"pending"
                : [NSString stringWithFormat:@"batch %ld%@", (long)status.batch, status.missing ? @", missing" : @""];
            KamoPrint([NSString stringWithFormat:@"%-16s %@", state.UTF8String, status.name]);
        }
        return 0;
    }];

    [app registerCommand:@"migration:reset" summary:@"Roll back every migration" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        if (![self allowDestructive:a arguments:args command:@"migration:reset"]) return 1;
        NSError *error = nil;
        NSArray *names = [[self migrator] reset:&error];
        return [self printNames:names verb:@"Rolled back" empty:@"Nothing to roll back" error:error];
    }];

    [app registerCommand:@"migration:fresh" summary:@"Drop all tables and run every migration (--seed to seed)" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        if (![self allowDestructive:a arguments:args command:@"migration:fresh"]) return 1;
        NSError *error = nil;
        NSArray *names = [[self migrator] fresh:&error];
        int status = [self printNames:names verb:@"Migrated" empty:@"Nothing to migrate" error:error];
        if (status == 0 && [args containsObject:@"--seed"]) status = [self seed:@[]];
        return status;
    }];

    [app registerCommand:@"db:seed" summary:@"Run database seeders (all, or the named classes)" handler:^int(KamoApplication *a, NSArray<NSString *> *args) {
        return [self seed:args];
    }];
}

@end

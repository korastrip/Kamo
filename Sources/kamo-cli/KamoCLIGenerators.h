#import <Foundation/Foundation.h>
#import "KamoCLIProject.h"

NS_ASSUME_NONNULL_BEGIN

/// File builders behind the make:* commands. They only compute paths and
/// contents (relative to the project root); the commands write them. Each
/// returns nil and sets `error` for an invalid name.

NSArray<KamoCLIFile *> *_Nullable KamoCLIControllerFiles(NSString *name, BOOL resource, NSError **error);
NSArray<KamoCLIFile *> *_Nullable KamoCLIModelFiles(NSString *name, NSError **error);
NSArray<KamoCLIFile *> *_Nullable KamoCLIMigrationFiles(NSString *name, NSDate *date, NSError **error);
NSArray<KamoCLIFile *> *_Nullable KamoCLIMiddlewareFiles(NSString *name, NSError **error);
NSArray<KamoCLIFile *> *_Nullable KamoCLIViewFiles(NSString *name, NSError **error);
NSArray<KamoCLIFile *> *_Nullable KamoCLIValidatorFiles(NSString *name, NSError **error);
NSArray<KamoCLIFile *> *_Nullable KamoCLISeederFiles(NSString *name, NSError **error);
NSArray<KamoCLIFile *> *_Nullable KamoCLIComponentFiles(NSString *name, NSError **error);

/// Existing migrations in `root` whose name part (after the timestamp) is
/// `migrationName`: "CreatePosts" matches Migration_20261218120000_CreatePosts.m.
NSArray<NSString *> *KamoCLIExistingMigrations(NSString *root, NSString *migrationName);

/// `now`, or one second after the newest migration in `root` when that one is
/// not older: migrations run in name order, so a new one must sort last even
/// when several are generated within the same second.
NSDate *KamoCLINextMigrationDate(NSString *root, NSDate *now);

/// The make:* commands.
NSArray<KamoCLICommand *> *KamoCLIGeneratorCommands(void);

NS_ASSUME_NONNULL_END

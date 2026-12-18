#import <Foundation/Foundation.h>
#import "KamoCLIArguments.h"

NS_ASSUME_NONNULL_BEGIN

/// Where a command runs and where its output goes. Tests swap the writers and
/// the clock; main.m uses the process defaults.
@interface KamoCLIContext : NSObject

/// The process's current directory, stdout/stderr, colors when stdout is a TTY
/// and NO_COLOR is unset.
+ (instancetype)processContext;

@property (nonatomic, copy) NSString *workingDirectory;
@property (nonatomic, copy) void (^standardOutput)(NSString *text);
@property (nonatomic, copy) void (^standardError)(NSString *text);
@property (nonatomic) BOOL colors;
/// Used for migration timestamps. Defaults to the current date at each read.
@property (nonatomic, strong, null_resettable) NSDate *now;

- (void)print:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
- (void)printError:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
/// "  create  app/Controllers/PostsController.m", with the verb colored.
- (void)printStatus:(NSString *)verb path:(NSString *)path;
/// Wraps text in an ANSI color when colors are on. `code` is e.g. "32" (green).
- (NSString *)color:(NSString *)code text:(NSString *)text;

/// Absolute path for a user-supplied path, relative to workingDirectory.
- (NSString *)resolvePath:(NSString *)path;

@end

typedef int (^KamoCLIHandler)(KamoCLIContext *context, KamoCLIArguments *arguments);

/// One `kamo` command.
@interface KamoCLICommand : NSObject
@property (nonatomic, copy) NSString *name;
/// "Generators", "Database"... used to group `kamo help`.
@property (nonatomic, copy) NSString *group;
@property (nonatomic, copy) NSString *summary;
/// Arguments shown after the name in usage ("<name> [--resource]").
@property (nonatomic, copy) NSString *usage;
/// Extra paragraphs for `kamo help <command>`.
@property (nonatomic, copy, nullable) NSString *details;
@property (nonatomic, copy) NSArray<KamoCLIOption *> *options;
/// YES: arguments are not parsed, they reach the handler as positional values
/// (used for commands forwarded to the application binary).
@property (nonatomic) BOOL passthrough;
@property (nonatomic, copy) KamoCLIHandler handler;
@end

/// Every built-in command, in help order.
NSArray<KamoCLICommand *> *KamoCLIAllCommands(void);
KamoCLICommand *_Nullable KamoCLICommandNamed(NSString *name);

/// Runs `kamo` with `arguments` (argv without the program name) and returns
/// the exit code. Exit codes: 0 success, 1 failure, 2 usage error.
int KamoCLIMain(NSArray<NSString *> *arguments, KamoCLIContext *context);

/// The CLI version ("0.1.0").
NSString *KamoCLIVersion(void);

NS_ASSUME_NONNULL_END

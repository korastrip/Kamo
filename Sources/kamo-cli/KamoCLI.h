#import <Foundation/Foundation.h>
#import "KamoCLIArguments.h"
#import "KamoTerminal.h"

NS_ASSUME_NONNULL_BEGIN

/// Where a command runs and where its output goes. Tests swap the writers,
/// the clock and the terminal's key reader; main.m uses the process defaults.
@interface KamoCLIContext : NSObject

/// The process's current directory and +[KamoTerminal processTerminal].
+ (instancetype)processContext;

@property (nonatomic, copy) NSString *workingDirectory;
/// Output, colors, verbosity and prompts. A plain context (+new) has a
/// non-interactive terminal without colors.
@property (nonatomic, strong) KamoTerminal *terminal;
/// Shortcuts for terminal.output / terminal.errorOutput / terminal.colors /
/// terminal.interactive.
@property (nonatomic, copy) void (^standardOutput)(NSString *text);
@property (nonatomic, copy) void (^standardError)(NSString *text);
@property (nonatomic) BOOL colors;
@property (nonatomic) BOOL interactive;
/// Used for migration timestamps. Defaults to the current date at each read.
@property (nonatomic, strong, null_resettable) NSDate *now;

- (void)print:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
/// An ERROR badge on stderr.
- (void)printError:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);
/// "  DONE:    create app/Controllers/PostsController.m". "exists" is shown
/// as skipped (on stdout), other verbs as done.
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
/// Non-empty for commands shown by `kamo list` (grouped by namespace, the
/// part before ':').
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

/// Built-in command names close to `name` (see KamoTerminalSuggestions).
NSArray<NSString *> *KamoCLISuggestions(NSString *name, NSArray<NSString *> *extraNames);

NS_ASSUME_NONNULL_END

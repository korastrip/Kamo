#import <Foundation/Foundation.h>
#import "KamoCLI.h"

NS_ASSUME_NONNULL_BEGIN

/// Build directory for a configuration: <root>/build/debug or build/release.
NSString *KamoCLIBuildDirectory(NSString *root, BOOL release);

/// cmake configure (only when the build directory is not configured yet;
/// Ninja when available) + cmake --build of the app target. With `quiet` (or
/// -q), the tool output goes to <build dir>/kamo-build.log and is printed
/// only on failure, and each step is a task line ("Building blog ... DONE").
/// Returns the path of the app binary, or nil on failure.
NSString *_Nullable KamoCLIBuildProject(KamoCLIContext *context, NSString *root, BOOL release, BOOL quiet);

/// Snapshot of the sources `serve --watch` watches: path -> modification date
/// for .m/.h files under app/, start/, database/ plus main.m and CMakeLists.txt.
NSDictionary<NSString *, NSDate *> *KamoCLISourceSnapshot(NSString *root);

/// Paths that differ between two snapshots (added, removed or modified), sorted.
NSArray<NSString *> *KamoCLIChangedPaths(NSDictionary<NSString *, NSDate *> *before,
                                         NSDictionary<NSString *, NSDate *> *after);

/// Commands run by the app binary itself, forwarded by `kamo`.
NSArray<NSString *> *KamoCLIForwardedCommandNames(void);

/// build, serve and the forwarded commands.
NSArray<KamoCLICommand *> *KamoCLIBuildCommands(void);

/// Builds the app and runs `<binary> arguments...` from the project root.
/// Builds build/release instead when KAMO_BUILD=release. The app gets kamo's
/// color, verbosity and interaction settings through the environment.
int KamoCLIForwardToApp(KamoCLIContext *context, NSArray<NSString *> *arguments);

/// YES when KAMO_BUILD=release: forwarded commands use build/release.
BOOL KamoCLIForwardsReleaseBuild(void);

/// <root>/build/debug/<name> (or build/release).
NSString *KamoCLIBinaryPath(NSString *root, BOOL release);

/// Commands registered by the app (name -> summary), read from an existing
/// build with `<binary> help --raw` (3 s at most). Empty when not built.
NSDictionary<NSString *, NSString *> *KamoCLIAppCommands(NSString *root);

/// A command the app registers, as a forwarded command (for help).
KamoCLICommand *KamoCLIAppCommand(NSString *name, NSString *summary);

NS_ASSUME_NONNULL_END

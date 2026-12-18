#import <Foundation/Foundation.h>
#import "KamoCLI.h"

NS_ASSUME_NONNULL_BEGIN

/// Build directory for a configuration: <root>/build/debug or build/release.
NSString *KamoCLIBuildDirectory(NSString *root, BOOL release);

/// cmake configure (only when the build directory is not configured yet;
/// Ninja when available) + cmake --build of the app target. With `quiet`, the
/// tool output goes to <build dir>/kamo-build.log and is printed only on
/// failure. Returns the path of the app binary, or nil on failure.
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
int KamoCLIForwardToApp(KamoCLIContext *context, NSArray<NSString *> *arguments);

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Absolute path of `name` found in PATH (or `name` itself if it contains a
/// slash and is executable), nil if not found.
NSString *_Nullable KamoCLIFindExecutable(NSString *name);

/// Starts `arguments[0]` (looked up in PATH) in `directory`. stdin is
/// inherited; stdout and stderr too, unless `logPath` is given, in which case
/// both go to that file. Returns the pid, or -1 with `error` set.
pid_t KamoCLISpawn(NSArray<NSString *> *arguments, NSString *directory,
                   NSString *_Nullable logPath, NSError **error);

/// Waits for `pid`. Returns its exit code, or 128 + signal number when it was
/// killed by a signal. With `timeout` >= 0, returns -1 if it is still running
/// after that many seconds (0 polls once).
int KamoCLIWait(pid_t pid, NSTimeInterval timeout);

/// Spawns and waits. Returns the exit code, or -1 if it could not start.
int KamoCLIRun(NSArray<NSString *> *arguments, NSString *directory,
               NSString *_Nullable logPath, NSError **error);

/// SIGTERM, then SIGKILL if `pid` is still alive after `grace` seconds.
/// Returns its exit status like KamoCLIWait.
int KamoCLIStop(pid_t pid, NSTimeInterval grace);

/// While installed, SIGINT/SIGTERM/SIGHUP received by kamo are forwarded to the
/// current child (if any) and recorded, instead of killing kamo.
void KamoCLIInstallSignalForwarding(void);
/// The child that receives forwarded signals (0 for none).
void KamoCLISetForegroundChild(pid_t pid);
/// The last forwarded signal number, or 0.
int KamoCLIReceivedSignal(void);

NS_ASSUME_NONNULL_END

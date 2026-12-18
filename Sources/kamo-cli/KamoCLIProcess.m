#import "KamoCLIProcess.h"
#import "KamoCLIArguments.h"

#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile sig_atomic_t gForegroundChild = 0;
static volatile sig_atomic_t gReceivedSignal = 0;

NSString *KamoCLIFindExecutable(NSString *name) {
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([name rangeOfString:@"/"].location != NSNotFound) {
        return [fm isExecutableFileAtPath:name] ? name : nil;
    }
    NSString *path = NSProcessInfo.processInfo.environment[@"PATH"] ?: @"/usr/local/bin:/usr/bin:/bin";
    for (NSString *dir in [path componentsSeparatedByString:@":"]) {
        if (!dir.length) continue;
        NSString *candidate = [dir stringByAppendingPathComponent:name];
        BOOL isDirectory = NO;
        if ([fm fileExistsAtPath:candidate isDirectory:&isDirectory] && !isDirectory
            && [fm isExecutableFileAtPath:candidate]) {
            return candidate;
        }
    }
    return nil;
}

pid_t KamoCLISpawn(NSArray<NSString *> *arguments, NSString *directory, NSString *logPath, NSError **error) {
    NSString *executable = arguments.count ? KamoCLIFindExecutable(arguments[0]) : nil;
    if (!executable) {
        if (error) *error = KamoCLIError([NSString stringWithFormat:@"'%@' was not found in PATH.", arguments.firstObject ?: @""]);
        return -1;
    }

    // Everything the child needs is prepared before fork(): only
    // async-signal-safe calls are allowed between fork() and exec().
    size_t count = arguments.count;
    char **argv = calloc(count + 1, sizeof(char *));
    argv[0] = strdup(executable.fileSystemRepresentation);
    for (size_t i = 1; i < count; i++) argv[i] = strdup(arguments[i].UTF8String);
    char *cwd = strdup(directory.fileSystemRepresentation);
    char *log = logPath ? strdup(logPath.fileSystemRepresentation) : NULL;

    pid_t pid = fork();
    if (pid == 0) {
        signal(SIGINT, SIG_DFL);
        signal(SIGTERM, SIG_DFL);
        signal(SIGHUP, SIG_DFL);
        if (log) {
            int fd = open(log, O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (fd >= 0) {
                dup2(fd, STDOUT_FILENO);
                dup2(fd, STDERR_FILENO);
                close(fd);
            }
        }
        if (chdir(cwd) != 0) _exit(126);
        execv(argv[0], argv);
        _exit(127);
    }
    int spawnErrno = errno;

    for (size_t i = 0; i < count; i++) free(argv[i]);
    free(argv);
    free(cwd);
    free(log);

    if (pid < 0) {
        if (error) *error = KamoCLIError([NSString stringWithFormat:@"Could not start %@: %s", arguments[0], strerror(spawnErrno)]);
        return -1;
    }
    return pid;
}

static int ExitCodeFromStatus(int status) {
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return 1;
}

int KamoCLIWait(pid_t pid, NSTimeInterval timeout) {
    NSDate *deadline = timeout >= 0 ? [NSDate dateWithTimeIntervalSinceNow:timeout] : nil;
    for (;;) {
        int status = 0;
        pid_t result = waitpid(pid, &status, deadline ? WNOHANG : 0);
        if (result == pid) return ExitCodeFromStatus(status);
        if (result < 0 && errno != EINTR) return errno == ECHILD ? 0 : 1;
        if (deadline) {
            if (deadline.timeIntervalSinceNow <= 0) return -1;
            usleep(20 * 1000);
        }
    }
}

int KamoCLIRun(NSArray<NSString *> *arguments, NSString *directory, NSString *logPath, NSError **error) {
    pid_t pid = KamoCLISpawn(arguments, directory, logPath, error);
    if (pid < 0) return -1;
    KamoCLISetForegroundChild(pid);
    int code = KamoCLIWait(pid, -1);
    KamoCLISetForegroundChild(0);
    return code;
}

int KamoCLIStop(pid_t pid, NSTimeInterval grace) {
    kill(pid, SIGTERM);
    int code = KamoCLIWait(pid, grace);
    if (code == -1) {
        kill(pid, SIGKILL);
        code = KamoCLIWait(pid, -1);
    }
    return code;
}

static void ForwardSignal(int signo) {
    gReceivedSignal = signo;
    pid_t child = (pid_t)gForegroundChild;
    if (child > 0) kill(child, signo);
}

void KamoCLIInstallSignalForwarding(void) {
    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_handler = ForwardSignal;
    sigemptyset(&action.sa_mask);
    // No SA_RESTART: waitpid/usleep return early so loops can react.
    sigaction(SIGINT, &action, NULL);
    sigaction(SIGTERM, &action, NULL);
    sigaction(SIGHUP, &action, NULL);
}

void KamoCLISetForegroundChild(pid_t pid) {
    gForegroundChild = (sig_atomic_t)pid;
}

int KamoCLIReceivedSignal(void) {
    return (int)gReceivedSignal;
}

#import "KamoCLIBuild.h"
#import "KamoCLIProcess.h"
#import "KamoCLIProject.h"

#include <stdlib.h>
#include <unistd.h>

NSString *KamoCLIBuildDirectory(NSString *root, BOOL release) {
    return [root stringByAppendingPathComponent:release ? @"build/release" : @"build/debug"];
}

static void PrintLog(KamoCLIContext *context, NSString *logPath) {
    NSString *log = [NSString stringWithContentsOfFile:logPath encoding:NSUTF8StringEncoding error:NULL];
    if (log.length) [context.terminal errorLine:[log stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
}

NSString *KamoCLIBuildProject(KamoCLIContext *context, NSString *root, BOOL release, BOOL quiet) {
    KamoTerminal *t = context.terminal;
    if (!KamoCLIFindExecutable(@"cmake")) {
        [t error:@"cmake was not found in PATH. Install CMake 3.24+ (macOS: brew install cmake ninja; "
                 @"Debian/Ubuntu: apt install cmake ninja-build)."];
        return nil;
    }

    NSString *buildDir = KamoCLIBuildDirectory(root, release);
    NSString *name = KamoCLIProjectName(root);
    NSString *configuration = release ? @"release" : @"debug";
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:buildDir withIntermediateDirectories:YES attributes:nil error:NULL];
    // A quiet build keeps the tool output for when it fails.
    if (t.verbosity == KamoVerbosityQuiet) quiet = YES;
    NSString *logPath = quiet ? [buildDir stringByAppendingPathComponent:@"kamo-build.log"] : nil;
    __block NSError *error = nil;
    __block int code = 0;

    if (![fm fileExistsAtPath:[buildDir stringByAppendingPathComponent:@"CMakeCache.txt"]]) {
        NSMutableArray *configure = [@[@"cmake", @"-S", root, @"-B", buildDir,
                                       [@"-DCMAKE_BUILD_TYPE=" stringByAppendingString:release ? @"Release" : @"Debug"]] mutableCopy];
        if (KamoCLIFindExecutable(@"ninja")) [configure addObjectsFromArray:@[@"-G", @"Ninja"]];
        NSString *title = [NSString stringWithFormat:@"Configuring %@ (%@)", name, configuration];
        BOOL ok;
        if (quiet) {
            ok = [t task:title run:^BOOL(KamoTerminalTask *task) {
                code = KamoCLIRun(configure, root, logPath, &error);
                return code == 0;
            }];
        } else {
            [t line:[t gray:[title stringByAppendingString:@"..."]]];
            code = KamoCLIRun(configure, root, logPath, &error);
            ok = code == 0;
        }
        if (!ok) {
            if (logPath) PrintLog(context, logPath);
            [t error:code < 0 ? error.localizedDescription : @"CMake configuration failed."];
            // A half-configured directory would be reused next time; start over instead.
            [fm removeItemAtPath:[buildDir stringByAppendingPathComponent:@"CMakeCache.txt"] error:NULL];
            return nil;
        }
    }

    NSArray *build = @[@"cmake", @"--build", buildDir, @"--target", name, @"--parallel"];
    BOOL ok;
    if (quiet) {
        NSString *title = release ? [NSString stringWithFormat:@"Building %@ (release)", name]
                                  : [NSString stringWithFormat:@"Building %@", name];
        KamoTerminalTask *task = [t beginTask:title];
        code = KamoCLIRun(build, root, logPath, &error);
        ok = code == 0;
        // An up-to-date build is not worth a line before the command's output.
        NSString *log = ok ? [NSString stringWithContentsOfFile:logPath encoding:NSUTF8StringEncoding error:NULL] : nil;
        if (ok && [log rangeOfString:@"ninja: no work to do"].location != NSNotFound && t.verbosity < KamoVerbosityVerbose) {
            [task discard];
        } else {
            [task finish:ok ? KamoTaskDone : KamoTaskFailed];
        }
    } else {
        code = KamoCLIRun(build, root, logPath, &error);
        ok = code == 0;
    }
    if (!ok) {
        if (logPath) PrintLog(context, logPath);
        [t error:code < 0 ? error.localizedDescription : @"Build failed."];
        return nil;
    }

    NSString *binary = [buildDir stringByAppendingPathComponent:name];
    if (![fm isExecutableFileAtPath:binary]) {
        [t error:[NSString stringWithFormat:@"The build succeeded but %@ was not produced. Does CMakeLists.txt still define "
                                            @"add_executable(${PROJECT_NAME} ...)?", binary]];
        return nil;
    }
    return binary;
}

NSString *KamoCLIBinaryPath(NSString *root, BOOL release) {
    return [KamoCLIBuildDirectory(root, release) stringByAppendingPathComponent:KamoCLIProjectName(root)];
}

NSDictionary<NSString *, NSString *> *KamoCLIAppCommands(NSString *root) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *binary = KamoCLIBinaryPath(root, NO);
    if (![fm isExecutableFileAtPath:binary]) binary = KamoCLIBinaryPath(root, YES);
    if (![fm isExecutableFileAtPath:binary]) return @{};

    NSString *log = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"kamo-commands-%d.txt", (int)getpid()]];
    pid_t pid = KamoCLISpawn(@[binary, @"help", @"--raw"], root, log, NULL);
    if (pid < 0) return @{};
    int code = KamoCLIWait(pid, 3);
    if (code == -1) code = KamoCLIStop(pid, 1);
    NSString *output = [NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:NULL];
    [fm removeItemAtPath:log error:NULL];
    if (code != 0 || !output) return @{};

    // Apps built against an older Kamo print their usual help: no tabs, nothing listed.
    NSMutableDictionary<NSString *, NSString *> *commands = [NSMutableDictionary dictionary];
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        NSRange tab = [line rangeOfString:@"\t"];
        if (tab.location == NSNotFound || tab.location == 0) continue;
        commands[[line substringToIndex:tab.location]] = [line substringFromIndex:NSMaxRange(tab)];
    }
    return commands;
}

#pragma mark Watching

static BOOL IsWatchedFile(NSString *relativePath) {
    NSString *extension = relativePath.pathExtension;
    return [extension isEqualToString:@"m"] || [extension isEqualToString:@"h"]
        || [extension isEqualToString:@"c"] || [relativePath.lastPathComponent isEqualToString:@"CMakeLists.txt"];
}

NSDictionary<NSString *, NSDate *> *KamoCLISourceSnapshot(NSString *root) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableDictionary<NSString *, NSDate *> *snapshot = [NSMutableDictionary dictionary];

    for (NSString *file in @[@"main.m", @"CMakeLists.txt"]) {
        NSDate *date = [fm attributesOfItemAtPath:[root stringByAppendingPathComponent:file] error:NULL].fileModificationDate;
        if (date) snapshot[file] = date;
    }
    for (NSString *dir in @[@"app", @"start", @"database"]) {
        NSString *base = [root stringByAppendingPathComponent:dir];
        NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:base];
        for (NSString *relative in enumerator) {
            if (!IsWatchedFile(relative)) continue;
            NSString *path = [base stringByAppendingPathComponent:relative];
            NSDate *date = [fm attributesOfItemAtPath:path error:NULL].fileModificationDate;
            if (date) snapshot[[dir stringByAppendingPathComponent:relative]] = date;
        }
    }
    return snapshot;
}

NSArray<NSString *> *KamoCLIChangedPaths(NSDictionary<NSString *, NSDate *> *before,
                                         NSDictionary<NSString *, NSDate *> *after) {
    NSMutableSet<NSString *> *changed = [NSMutableSet set];
    for (NSString *path in after) {
        if (![before[path] isEqualToDate:after[path]]) [changed addObject:path];
    }
    for (NSString *path in before) {
        if (!after[path]) [changed addObject:path];
    }
    return [changed.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

#pragma mark Commands

static int BuildCommand(KamoCLIContext *context, KamoCLIArguments *arguments) {
    if (arguments.positional.count) {
        [context printError:@"kamo build takes no arguments. See `kamo build --help`."];
        return 2;
    }
    NSString *root = KamoCLIRequireProjectRoot(context);
    if (!root) return 1;
    BOOL release = [arguments flag:@"release"];
    NSDate *start = [NSDate date];
    NSString *binary = KamoCLIBuildProject(context, root, release, NO);
    if (!binary) return 1;
    NSString *relative = [binary substringFromIndex:root.length + 1];
    NSString *message = [NSString stringWithFormat:@"Built [%@] in %@.", relative,
                         KamoTerminalFormatDuration(-[start timeIntervalSinceNow])];
    if (release) {
        message = [message stringByAppendingFormat:@"\nRun it from the project root: KAMO_ENV=production ./%@", relative];
    }
    [context.terminal info:message];
    return 0;
}

static NSArray<NSString *> *ServerArguments(NSString *binary, KamoCLIArguments *arguments) {
    NSMutableArray *args = [@[binary, @"serve"] mutableCopy];
    if ([arguments value:@"host"]) [args addObjectsFromArray:@[@"--host", [arguments value:@"host"]]];
    if ([arguments value:@"port"]) [args addObjectsFromArray:@[@"--port", [arguments value:@"port"]]];
    return args;
}

// The app run by kamo writes to the same terminal: give it kamo's settings.
static void ExportTerminalSettings(KamoTerminal *terminal) {
    if (terminal.colors) {
        setenv("FORCE_COLOR", "1", 1);
        unsetenv("NO_COLOR");
    } else {
        setenv("NO_COLOR", "1", 1);
        unsetenv("FORCE_COLOR");
    }
    setenv("KAMO_VERBOSITY", [NSString stringWithFormat:@"%ld", (long)terminal.verbosity].UTF8String, 1);
    // The app then names its commands `kamo <command>` in help and errors.
    setenv("KAMO_CLI", "1", 1);
    if (!terminal.interactive) setenv("KAMO_NO_INTERACTION", "1", 1);
}

static pid_t StartServer(KamoCLIContext *context, NSString *root, NSArray<NSString *> *args) {
    NSError *error = nil;
    pid_t pid = KamoCLISpawn(args, root, nil, &error);
    if (pid < 0) {
        [context printError:@"%@", error.localizedDescription];
        return -1;
    }
    KamoCLISetForegroundChild(pid);
    return pid;
}

static int ServeCommand(KamoCLIContext *context, KamoCLIArguments *arguments) {
    if (arguments.positional.count) {
        [context printError:@"kamo serve takes no positional arguments. See `kamo serve --help`."];
        return 2;
    }
    NSString *port = [arguments value:@"port"];
    if (port && (port.integerValue <= 0 || port.integerValue > 65535
                 || ![port isEqualToString:[NSString stringWithFormat:@"%ld", (long)port.integerValue]])) {
        [context printError:@"Invalid port '%@': expected a number between 1 and 65535.", port];
        return 2;
    }
    NSString *root = KamoCLIRequireProjectRoot(context);
    if (!root) return 1;

    KamoCLIInstallSignalForwarding();
    ExportTerminalSettings(context.terminal);
    BOOL watch = [arguments flag:@"watch"];
    NSDictionary *snapshot = KamoCLISourceSnapshot(root);
    NSString *binary = KamoCLIBuildProject(context, root, NO, context.terminal.verbosity < KamoVerbosityVerbose);

    if (!watch) {
        if (!binary) return 1;
        NSError *error = nil;
        int code = KamoCLIRun(ServerArguments(binary, arguments), root, nil, &error);
        if (code < 0) [context printError:@"%@", error.localizedDescription];
        // Ctrl-C ends the server: that is a normal way to stop, not a failure.
        if (KamoCLIReceivedSignal() && code == 128 + KamoCLIReceivedSignal()) return 0;
        return code < 0 ? 1 : code;
    }

    [context.terminal info:@"Watching app/, start/, database/, main.m and CMakeLists.txt.\nViews in resources/views reload by themselves."];
    pid_t server = binary ? StartServer(context, root, ServerArguments(binary, arguments)) : -1;
    if (!binary) [context.terminal warn:@"Fix the build errors above; kamo rebuilds on the next change."];

    while (!KamoCLIReceivedSignal()) {
        usleep(400 * 1000);

        if (server > 0) {
            int code = KamoCLIWait(server, 0);
            if (code != -1) {
                KamoCLISetForegroundChild(0);
                server = -1;
                if (KamoCLIReceivedSignal()) break;
                [context.terminal warn:[NSString stringWithFormat:@"The app exited with status %d. Waiting for changes...", code]];
            }
        }

        NSDictionary *current = KamoCLISourceSnapshot(root);
        NSArray *changed = KamoCLIChangedPaths(snapshot, current);
        if (!changed.count) continue;

        // Editors often write several files in a row: wait until it settles.
        for (int i = 0; i < 10; i++) {
            usleep(150 * 1000);
            NSDictionary *settled = KamoCLISourceSnapshot(root);
            if ([settled isEqualToDictionary:current]) break;
            current = settled;
        }
        changed = KamoCLIChangedPaths(snapshot, current);
        snapshot = current;

        NSString *list = changed.count > 3
            ? [NSString stringWithFormat:@"%@ and %lu more", [[changed subarrayWithRange:NSMakeRange(0, 3)] componentsJoinedByString:@", "], (unsigned long)(changed.count - 3)]
            : [changed componentsJoinedByString:@", "];
        [context.terminal info:[NSString stringWithFormat:@"Changed %@, restarting.", list]];

        if (server > 0) {
            KamoCLISetForegroundChild(0);
            KamoCLIStop(server, 5);
            server = -1;
        }
        binary = KamoCLIBuildProject(context, root, NO, context.terminal.verbosity < KamoVerbosityVerbose);
        if (KamoCLIReceivedSignal()) break;
        if (binary) {
            server = StartServer(context, root, ServerArguments(binary, arguments));
        } else {
            [context.terminal warn:@"Fix the build errors above; kamo rebuilds on the next change."];
        }
    }

    if (server > 0) {
        KamoCLISetForegroundChild(0);
        KamoCLIStop(server, 5);
    }
    return 0;
}

NSArray<NSString *> *KamoCLIForwardedCommandNames(void) {
    return @[@"migration:run", @"migration:rollback", @"migration:status", @"migration:reset",
             @"migration:fresh", @"db:seed", @"routes"];
}

BOOL KamoCLIForwardsReleaseBuild(void) {
    NSString *build = NSProcessInfo.processInfo.environment[@"KAMO_BUILD"];
    return [build.lowercaseString isEqualToString:@"release"];
}

int KamoCLIForwardToApp(KamoCLIContext *context, NSArray<NSString *> *arguments) {
    NSString *root = KamoCLIRequireProjectRoot(context);
    if (!root) return 1;
    BOOL verbose = context.terminal.verbosity >= KamoVerbosityVerbose;
    NSString *binary = KamoCLIBuildProject(context, root, KamoCLIForwardsReleaseBuild(), !verbose);
    if (!binary) return 1;

    KamoCLIInstallSignalForwarding();
    ExportTerminalSettings(context.terminal);
    NSError *error = nil;
    int code = KamoCLIRun([@[binary] arrayByAddingObjectsFromArray:arguments], root, nil, &error);
    if (code < 0) {
        [context printError:@"%@", error.localizedDescription];
        return 1;
    }
    return code;
}

// Options of forwarded commands are only shown in help: the app parses them.
static KamoCLICommand *Forwarded(NSString *name, NSString *group, NSString *summary, NSString *usage,
                                 NSArray<KamoCLIOption *> *options) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = name;
    command.group = group;
    command.summary = summary;
    command.usage = usage;
    command.details = [NSString stringWithFormat:
        @"Builds the app (build/debug, or build/release when KAMO_BUILD=release), then runs\n"
        @"`<app binary> %@` from the project root. Arguments are passed through unchanged.", name];
    command.passthrough = YES;
    command.options = options;
    command.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        return KamoCLIForwardToApp(context, [@[name] arrayByAddingObjectsFromArray:arguments.positional]);
    };
    return command;
}

KamoCLICommand *KamoCLIAppCommand(NSString *name, NSString *summary) {
    KamoCLICommand *command = Forwarded(name, @"Application", summary.length ? summary : @"Registered by the application",
                                        @"[arguments...]", @[]);
    command.details = [NSString stringWithFormat:
        @"Registered by the application (registerCommand:summary:handler:). kamo builds the app\n"
        @"(build/debug, or build/release when KAMO_BUILD=release), then runs `<app binary> %@`\n"
        @"from the project root. Arguments are passed through unchanged.", name];
    return command;
}

NSArray<KamoCLICommand *> *KamoCLIBuildCommands(void) {
    KamoCLICommand *serve = [KamoCLICommand new];
    serve.name = @"serve";
    serve.group = @"Development";
    serve.summary = @"Build the app and start the server";
    serve.usage = @"[--watch] [--port N] [--host H]";
    serve.details = @"Configures (once) and builds the app with CMake into build/debug, then runs it from the\n"
                    @"project root. With --watch, changes to .m/.h files under app/, start/, database/, main.m\n"
                    @"or CMakeLists.txt rebuild and restart the server. Templates in resources/views are\n"
                    @"reloaded by the view engine and need no restart. Ctrl-C stops everything.";
    serve.options = @[[KamoCLIOption flag:@"watch" shortName:@"w" summary:@"Rebuild and restart when sources change"],
                      [KamoCLIOption option:@"port" value:@"N" summary:@"Port to listen on (default: PORT from .env, then 3333)"],
                      [KamoCLIOption option:@"host" value:@"H" summary:@"Interface to bind (default: HOST from .env, then 0.0.0.0)"]];
    serve.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        return ServeCommand(context, arguments);
    };

    KamoCLICommand *build = [KamoCLICommand new];
    build.name = @"build";
    build.group = @"Development";
    build.summary = @"Compile the app (build/debug, or build/release)";
    build.usage = @"[--release]";
    build.details = @"Configures the build directory with CMake the first time (Ninja when installed),\n"
                    @"then builds the app. Delete build/ to start from scratch.";
    build.options = @[[KamoCLIOption flag:@"release" summary:@"Optimized build in build/release"]];
    build.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        return BuildCommand(context, arguments);
    };

    KamoCLIOption *force = [KamoCLIOption flag:@"force" summary:@"Run it even in production (KAMO_ENV=production)"];
    return @[
        serve,
        build,
        Forwarded(@"routes", @"Development", @"List the app's routes", @"[-v|--verbose] [--json]",
                  @[[KamoCLIOption flag:@"verbose" shortName:@"v" summary:@"Show each route's middleware"],
                    [KamoCLIOption flag:@"json" summary:@"Print the routes as JSON"]]),
        Forwarded(@"migration:run", @"Database", @"Run pending migrations", @"", @[]),
        Forwarded(@"migration:rollback", @"Database", @"Roll back the last batch of migrations", @"[--force]", @[force]),
        Forwarded(@"migration:status", @"Database", @"Show which migrations ran", @"", @[]),
        Forwarded(@"migration:reset", @"Database", @"Roll back every migration", @"[--force]", @[force]),
        Forwarded(@"migration:fresh", @"Database", @"Drop every table and run all migrations", @"[--seed] [--force]",
                  @[[KamoCLIOption flag:@"seed" summary:@"Run every seeder afterwards"], force]),
        Forwarded(@"db:seed", @"Database", @"Run seeders (all, or the classes given)", @"[<SeederClass>...] [--force]", @[force]),
    ];
}

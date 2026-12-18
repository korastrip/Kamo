#import "KamoCLIBuild.h"
#import "KamoCLIProcess.h"
#import "KamoCLIProject.h"

#include <unistd.h>

NSString *KamoCLIBuildDirectory(NSString *root, BOOL release) {
    return [root stringByAppendingPathComponent:release ? @"build/release" : @"build/debug"];
}

static void PrintLog(KamoCLIContext *context, NSString *logPath) {
    NSString *log = [NSString stringWithContentsOfFile:logPath encoding:NSUTF8StringEncoding error:NULL];
    if (log.length) [context printError:@"%@", [log stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
}

NSString *KamoCLIBuildProject(KamoCLIContext *context, NSString *root, BOOL release, BOOL quiet) {
    if (!KamoCLIFindExecutable(@"cmake")) {
        [context printError:@"cmake was not found in PATH. Install CMake 3.24+ (macOS: brew install cmake ninja; "
                            @"Debian/Ubuntu: apt install cmake ninja-build)."];
        return nil;
    }

    NSString *buildDir = KamoCLIBuildDirectory(root, release);
    NSString *name = KamoCLIProjectName(root);
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:buildDir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *logPath = quiet ? [buildDir stringByAppendingPathComponent:@"kamo-build.log"] : nil;
    NSError *error = nil;

    if (![fm fileExistsAtPath:[buildDir stringByAppendingPathComponent:@"CMakeCache.txt"]]) {
        NSMutableArray *configure = [@[@"cmake", @"-S", root, @"-B", buildDir,
                                       [@"-DCMAKE_BUILD_TYPE=" stringByAppendingString:release ? @"Release" : @"Debug"]] mutableCopy];
        if (KamoCLIFindExecutable(@"ninja")) [configure addObjectsFromArray:@[@"-G", @"Ninja"]];
        [context print:@"%@", [context color:@"2" text:[NSString stringWithFormat:@"Configuring %@ (%@)...", name, release ? @"release" : @"debug"]]];
        int code = KamoCLIRun(configure, root, logPath, &error);
        if (code != 0) {
            if (logPath) PrintLog(context, logPath);
            [context printError:@"%@", code < 0 ? error.localizedDescription : @"CMake configuration failed."];
            // A half-configured directory would be reused next time; start over instead.
            [fm removeItemAtPath:[buildDir stringByAppendingPathComponent:@"CMakeCache.txt"] error:NULL];
            return nil;
        }
    }

    if (quiet) [context print:@"%@", [context color:@"2" text:[NSString stringWithFormat:@"Building %@...", name]]];
    int code = KamoCLIRun(@[@"cmake", @"--build", buildDir, @"--target", name, @"--parallel"], root, logPath, &error);
    if (code != 0) {
        if (logPath) PrintLog(context, logPath);
        [context printError:@"%@", code < 0 ? error.localizedDescription : @"Build failed."];
        return nil;
    }

    NSString *binary = [buildDir stringByAppendingPathComponent:name];
    if (![fm isExecutableFileAtPath:binary]) {
        [context printError:@"The build succeeded but %@ was not produced. Does CMakeLists.txt still define "
                            @"add_executable(${PROJECT_NAME} ...)?", binary];
        return nil;
    }
    return binary;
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
    NSString *binary = KamoCLIBuildProject(context, root, release, NO);
    if (!binary) return 1;
    NSString *relative = [binary substringFromIndex:root.length + 1];
    [context print:@"\n%@ %@", [context color:@"32" text:@"Built"], relative];
    if (release) {
        [context print:@"Run it from the project root: KAMO_ENV=production ./%@", relative];
    }
    return 0;
}

static NSArray<NSString *> *ServerArguments(NSString *binary, KamoCLIArguments *arguments) {
    NSMutableArray *args = [@[binary, @"serve"] mutableCopy];
    if ([arguments value:@"host"]) [args addObjectsFromArray:@[@"--host", [arguments value:@"host"]]];
    if ([arguments value:@"port"]) [args addObjectsFromArray:@[@"--port", [arguments value:@"port"]]];
    return args;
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
    BOOL watch = [arguments flag:@"watch"];
    NSDictionary *snapshot = KamoCLISourceSnapshot(root);
    NSString *binary = KamoCLIBuildProject(context, root, NO, YES);

    if (!watch) {
        if (!binary) return 1;
        NSError *error = nil;
        int code = KamoCLIRun(ServerArguments(binary, arguments), root, nil, &error);
        if (code < 0) [context printError:@"%@", error.localizedDescription];
        // Ctrl-C ends the server: that is a normal way to stop, not a failure.
        if (KamoCLIReceivedSignal() && code == 128 + KamoCLIReceivedSignal()) return 0;
        return code < 0 ? 1 : code;
    }

    [context print:@"%@", [context color:@"2" text:@"Watching app/, start/, database/, main.m and CMakeLists.txt (views reload by themselves)."]];
    pid_t server = binary ? StartServer(context, root, ServerArguments(binary, arguments)) : -1;
    if (!binary) [context print:@"Fix the build errors above; kamo rebuilds on the next change."];

    while (!KamoCLIReceivedSignal()) {
        usleep(400 * 1000);

        if (server > 0) {
            int code = KamoCLIWait(server, 0);
            if (code != -1) {
                KamoCLISetForegroundChild(0);
                server = -1;
                if (KamoCLIReceivedSignal()) break;
                [context printError:@"The app exited with status %d. Waiting for changes...", code];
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
        [context print:@"\n%@ %@", [context color:@"33" text:@"Changed:"], list];

        if (server > 0) {
            KamoCLISetForegroundChild(0);
            KamoCLIStop(server, 5);
            server = -1;
        }
        binary = KamoCLIBuildProject(context, root, NO, YES);
        if (KamoCLIReceivedSignal()) break;
        if (binary) {
            server = StartServer(context, root, ServerArguments(binary, arguments));
        } else {
            [context print:@"Fix the build errors above; kamo rebuilds on the next change."];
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

int KamoCLIForwardToApp(KamoCLIContext *context, NSArray<NSString *> *arguments) {
    NSString *root = KamoCLIRequireProjectRoot(context);
    if (!root) return 1;
    NSString *binary = KamoCLIBuildProject(context, root, NO, YES);
    if (!binary) return 1;

    KamoCLIInstallSignalForwarding();
    NSError *error = nil;
    int code = KamoCLIRun([@[binary] arrayByAddingObjectsFromArray:arguments], root, nil, &error);
    if (code < 0) {
        [context printError:@"%@", error.localizedDescription];
        return 1;
    }
    return code;
}

static KamoCLICommand *Forwarded(NSString *name, NSString *group, NSString *summary, NSString *usage) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = name;
    command.group = group;
    command.summary = summary;
    command.usage = usage;
    command.details = [NSString stringWithFormat:
        @"Builds the app (debug), then runs `<app binary> %@` from the project root.\n"
        @"Arguments are passed through unchanged.", name];
    command.passthrough = YES;
    command.options = @[];
    command.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        return KamoCLIForwardToApp(context, [@[name] arrayByAddingObjectsFromArray:arguments.positional]);
    };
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

    return @[
        serve,
        build,
        Forwarded(@"routes", @"Development", @"List the app's routes", @""),
        Forwarded(@"migration:run", @"Database", @"Run pending migrations", @""),
        Forwarded(@"migration:rollback", @"Database", @"Roll back the last batch of migrations", @""),
        Forwarded(@"migration:status", @"Database", @"Show which migrations ran", @""),
        Forwarded(@"migration:reset", @"Database", @"Roll back every migration", @""),
        Forwarded(@"migration:fresh", @"Database", @"Drop every table and run all migrations", @"[--seed]"),
        Forwarded(@"db:seed", @"Database", @"Run seeders (all, or the classes given)", @"[SeederClass...]"),
    ];
}

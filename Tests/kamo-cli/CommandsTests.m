#import "KamoTest.h"
#import "KamoCLITestSupport.h"
#import "KamoCLIBuild.h"
#import "KamoCLIProcess.h"

KAMO_TEST(CommandsVersionAndHelp) {
    KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"--version"]]), 0);
    KTAssertContains(run.output, ([NSString stringWithFormat:@"kamo %@", KamoCLIVersion()]));

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"--help"]]), 0);
    for (KamoCLICommand *command in KamoCLIAllCommands()) {
        if (command.group.length) KTAssertContains(run.output, command.name);
    }

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"serve", @"--help"]]), 0);
    KTAssertContains(run.output, @"kamo serve [--watch]");
    KTAssertContains(run.output, @"-w, --watch");

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"help", @"make:model"]]), 0);
    KTAssertContains(run.output, @"--migration");

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[]]), 2);
    KTAssertContains(run.output, @"Usage:");
}

KAMO_TEST(CommandsUnknownSuggestsClosest) {
    KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"serv"]]), 2);
    KTAssertContains(run.errors, @"Command \"serv\" is not defined. Did you mean \"serve\"?");
    KTAssertEqual(([run kamo:@[@"make:modle", @"x"]]), 2);
    KTAssertContains(run.errors, @"Did you mean \"make:model\"?");
}

KAMO_TEST(CommandsEveryCommandHasHelp) {
    for (KamoCLICommand *command in KamoCLIAllCommands()) {
        KTAssertTrue(command.summary.length > 0);
        KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
        KTAssertEqual(([run kamo:@[command.name, @"--help"]]), 0);
        KTAssertContains(run.output, command.summary);
    }
}

KAMO_TEST(CommandsUsageListsEveryOption) {
    for (KamoCLICommand *command in KamoCLIAllCommands()) {
        for (KamoCLIOption *option in command.options) {
            NSString *flag = [@"--" stringByAppendingString:option.name];
            if ([command.usage rangeOfString:flag].location == NSNotFound) {
                KTFail(@"kamo %@: usage \"%@\" does not list %@", command.name, command.usage, flag);
            }
        }
    }
    KTAssertEqualObjects(KamoCLICommandNamed(@"routes").usage, @"[-v|--verbose] [--json]");
}

KAMO_TEST(CommandsForwardedShowHelpForAnyHelpFlag) {
    for (NSArray *arguments in @[@[@"routes", @"-h"], @[@"routes", @"--help"], @[@"routes", @"--json", @"-h"],
                                 @[@"--no-ansi", @"routes", @"--help"], @[@"migration:fresh", @"--seed", @"--help"]]) {
        KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
        KTAssertEqual([run kamo:arguments], 0);
        KTAssertContains(run.output, ([NSString stringWithFormat:@"Usage:\n  kamo %@", arguments[[arguments[0] hasPrefix:@"-"] ? 1 : 0]]));
    }
    KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"routes", @"--help"]]), 0);
    KTAssertContains(run.output, @"kamo routes [-v|--verbose] [--json]");
    KTAssertContains(run.output, @"  -v, --verbose  Show each route's middleware\n");
    KTAssertContains(run.output, @"      --json     Print the routes as JSON\n");
}

KAMO_TEST(CommandsForwardedListMatchesORMAndCore) {
    NSArray *names = KamoCLIForwardedCommandNames();
    for (NSString *name in @[@"migration:run", @"migration:rollback", @"migration:status", @"migration:reset",
                             @"migration:fresh", @"db:seed", @"routes"]) {
        KTAssertTrue([names containsObject:name]);
        KTAssertTrue(KamoCLICommandNamed(name).passthrough);
    }
}

KAMO_TEST(CommandsServeValidatesPort) {
    KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"serve", @"--port", @"http"]]), 2);
    KTAssertContains(run.errors, @"Invalid port 'http'");
    KTAssertEqual(([run kamo:@[@"serve", @"--port", @"70000"]]), 2);
}

KAMO_TEST(CommandsBuildOutsideProjectFails) {
    NSString *dir = KamoCLITestDirectory(@"build-outside");
    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([run kamo:@[@"build"]]), 1);
    KTAssertContains(run.errors, @"Not inside a Kamo application");
    KTAssertEqual(([run kamo:@[@"migration:run"]]), 1);
    KTAssertEqual([run kamo:@[@"cache:clear"]], 1); // app commands are forwarded too
}

KAMO_TEST(WatchSnapshotDetectsSourceChanges) {
    NSString *root = KamoCLITestDirectory(@"watch");
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in @[@"app/Controllers", @"start", @"resources/views"]) {
        [fm createDirectoryAtPath:[root stringByAppendingPathComponent:dir] withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    void (^write)(NSString *) = ^(NSString *path) {
        [@"x" writeToFile:[root stringByAppendingPathComponent:path] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    };
    write(@"main.m");
    write(@"app/Controllers/A.m");
    write(@"start/routes.m");
    write(@"resources/views/home.kamo");
    write(@"app/Controllers/notes.txt");

    NSDictionary *before = KamoCLISourceSnapshot(root);
    KTAssertEqualObjects([before.allKeys sortedArrayUsingSelector:@selector(compare:)],
                         (@[@"app/Controllers/A.m", @"main.m", @"start/routes.m"]));

    NSDate *later = [NSDate dateWithTimeIntervalSinceNow:10];
    [fm setAttributes:@{NSFileModificationDate: later} ofItemAtPath:[root stringByAppendingPathComponent:@"start/routes.m"] error:NULL];
    write(@"app/Controllers/B.h");
    [fm removeItemAtPath:[root stringByAppendingPathComponent:@"app/Controllers/A.m"] error:NULL];
    [fm setAttributes:@{NSFileModificationDate: later} ofItemAtPath:[root stringByAppendingPathComponent:@"resources/views/home.kamo"] error:NULL];

    NSArray *changed = KamoCLIChangedPaths(before, KamoCLISourceSnapshot(root));
    KTAssertEqualObjects(changed, (@[@"app/Controllers/A.m", @"app/Controllers/B.h", @"start/routes.m"]));
    KTAssertEqual(KamoCLIChangedPaths(before, before).count, 0);
}

KAMO_TEST(ProcessRunReportsExitCodesAndLogs) {
    NSString *dir = KamoCLITestDirectory(@"process");
    NSString *log = [dir stringByAppendingPathComponent:@"out.log"];
    KTAssertNotNil(KamoCLIFindExecutable(@"sh"));
    KTAssertNil(KamoCLIFindExecutable(@"definitely-not-a-kamo-tool"));

    KTAssertEqual((KamoCLIRun(@[@"sh", @"-c", @"pwd; echo oops >&2; exit 3"], dir, log, NULL)), 3);
    NSString *output = [NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:NULL];
    KTAssertContains(output, @"process");
    KTAssertContains(output, @"oops");

    NSError *error = nil;
    KTAssertEqual((KamoCLIRun(@[@"definitely-not-a-kamo-tool"], dir, nil, &error)), -1);
    KTAssertContains(error.localizedDescription, @"not found in PATH");
}

KAMO_TEST(ProcessStopTerminatesChild) {
    pid_t pid = KamoCLISpawn(@[@"sleep", @"30"], NSTemporaryDirectory(), nil, NULL);
    KTAssertTrue(pid > 0);
    KTAssertEqual(KamoCLIWait(pid, 0), -1); // still running
    KTAssertEqual(KamoCLIStop(pid, 5), 128 + 15);
}

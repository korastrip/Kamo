#import "KamoTest.h"
#import "KamoCLITestSupport.h"

#include <stdlib.h>

static NSArray<NSString *> *Lines(NSString *text) {
    return [text componentsSeparatedByString:@"\n"];
}

KAMO_TEST(TerminalStylesFollowColors) {
    NSMutableString *out = [NSMutableString string], *err = [NSMutableString string];
    KamoTerminal *t = KamoCLITestTerminal(out, err);
    KTAssertEqualObjects([t green:@"ok"], @"ok");
    t.colors = YES;
    KTAssertEqualObjects([t green:@"ok"], @"\033[32mok\033[0m");
    KTAssertEqualObjects([t style:@"x" codes:@"1;31"], @"\033[1;31mx\033[0m");
    KTAssertEqual(KamoTerminalVisibleLength([t green:@"héllo"]), 5);
    KTAssertEqualObjects(KamoTerminalStripStyles([t bold:[t red:@"a"]]), @"a");
}

KAMO_TEST(TerminalGlobalOptions) {
    KamoTerminal *t = KamoCLITestTerminal([NSMutableString string], [NSMutableString string]);
    t.interactive = YES;
    NSArray *rest = [t applyGlobalOptions:@[@"--ansi", @"post", @"-n", @"-vv", @"--", @"-q"]];
    KTAssertEqualObjects(rest, (@[@"post", @"--", @"-q"]));
    KTAssertTrue(t.colors);
    KTAssertFalse(t.interactive);
    KTAssertEqual(t.verbosity, KamoVerbosityVeryVerbose);
    rest = [t applyGlobalOptions:@[@"--no-ansi", @"-q"]];
    KTAssertEqual(rest.count, 0);
    KTAssertFalse(t.colors);
    KTAssertEqual(t.verbosity, KamoVerbosityQuiet);
    // The app only takes the color options: -q may mean something to its commands.
    KTAssertEqualObjects(([t applyColorOptions:@[@"-q", @"--ansi"]]), (@[@"-q"]));
}

KAMO_TEST(TerminalProcessSettingsFromEnvironment) {
    setenv("FORCE_COLOR", "1", 1);
    setenv("KAMO_VERBOSITY", "-1", 1);
    KamoTerminal *t = [KamoTerminal processTerminal];
    KTAssertTrue(t.colors);
    KTAssertEqual(t.verbosity, KamoVerbosityQuiet);
    setenv("FORCE_COLOR", "0", 1);
    setenv("KAMO_VERBOSITY", "2", 1);
    t = [KamoTerminal processTerminal];
    KTAssertFalse(t.colors);
    KTAssertEqual(t.verbosity, KamoVerbosityVeryVerbose);
    unsetenv("FORCE_COLOR");
    unsetenv("KAMO_VERBOSITY");
}

KAMO_TEST(TerminalBadgesRowsAndActions) {
    NSMutableString *out = [NSMutableString string], *err = [NSMutableString string];
    KamoTerminal *t = KamoCLITestTerminal(out, err);
    [t info:@"Running migrations."];
    [t info:@"Twice."];
    KTAssertEqualObjects(out, @"\n  INFO  Running migrations.\n\n  INFO  Twice.\n\n");

    [out setString:@""];
    [t row:@"Migration_1_CreateUsers" detail:@"3ms DONE"];
    NSString *row = Lines(out)[0];
    KTAssertTrue([row hasPrefix:@"  Migration_1_CreateUsers ..."]);
    KTAssertTrue([row hasSuffix:@"... 3ms DONE"]);
    KTAssertEqual(row.length, 78); // 80 columns, 2 for the right margin

    t.colors = YES;
    [out setString:@""];
    [t row:[t green:@"Name"] detail:[t yellow:@"blog"]];
    KTAssertEqual(KamoTerminalVisibleLength(Lines(out)[0]), 78);

    t.colors = NO;
    [out setString:@""];
    [t action:@"create" path:@"app/Models/Post.h" result:KamoTaskDone reason:nil];
    [t action:@"create" path:@"app/Models/Post.m" result:KamoTaskSkipped reason:@"already exists"];
    [t action:@"create" path:@"app/x" result:KamoTaskFailed reason:nil];
    KTAssertEqualObjects(out, @"  DONE:    create app/Models/Post.h\n  SKIPPED: create app/Models/Post.m (already exists)\n");
    KTAssertEqualObjects(err, @"  ERROR:   create app/x\n");

    [err setString:@""];
    [t error:@"Build failed.\nSee above."];
    KTAssertContains(err, @"  ERROR  Build failed.\n         See above.\n");
}

KAMO_TEST(TerminalQuietKeepsErrors) {
    NSMutableString *out = [NSMutableString string], *err = [NSMutableString string];
    KamoTerminal *t = KamoCLITestTerminal(out, err);
    t.verbosity = KamoVerbosityQuiet;
    [t line:@"hello"];
    [t info:@"hidden"];
    [t task:@"Work" run:^BOOL(KamoTerminalTask *task) { return YES; }];
    [t error:@"shown"];
    KTAssertEqualObjects(out, @"");
    KTAssertContains(err, @"ERROR  shown");
}

KAMO_TEST(TerminalTasks) {
    NSMutableString *out = [NSMutableString string], *err = [NSMutableString string];
    KamoTerminal *t = KamoCLITestTerminal(out, err);
    BOOL ok = [t task:@"Creating files" run:^BOOL(KamoTerminalTask *task) {
        task.detail = @"3 files";
        return YES;
    }];
    KTAssertTrue(ok);
    KTAssertFalse([t task:@"Building" run:^BOOL(KamoTerminalTask *task) { return NO; }]);
    KamoTerminalTask *skipped = [t beginTask:@"Git"];
    [skipped finish:KamoTaskSkipped];
    [[t beginTask:@"Nothing"] discard];
    NSArray *lines = Lines(out);
    KTAssertTrue([lines[0] hasPrefix:@"  Creating files ..."]);
    KTAssertTrue([lines[0] rangeOfString:@" 3 files "].location != NSNotFound && [lines[0] hasSuffix:@"ms DONE"]);
    KTAssertTrue([lines[1] hasSuffix:@"ms FAIL"]);
    KTAssertTrue([lines[2] hasSuffix:@"... SKIPPED"]);
    KTAssertEqual(lines.count, 4); // three lines and the final newline
    KTAssertEqualObjects(KamoTerminalFormatDuration(0.0123), @"12ms");
    KTAssertEqualObjects(KamoTerminalFormatDuration(4.25), @"4.2s");
    KTAssertEqualObjects(KamoTerminalFormatDuration(125), @"2m 05s");
}

KAMO_TEST(TerminalAnimatedTaskClearsItsSpinner) {
    NSMutableString *out = [NSMutableString string];
    NSLock *lock = [NSLock new];
    KamoTerminal *t = [KamoTerminal terminalWithOutput:^(NSString *text) {
        [lock lock];
        [out appendString:text];
        [lock unlock];
    } error:^(NSString *text) {}];
    t.animated = YES;
    [t task:@"Spinning" run:^BOOL(KamoTerminalTask *task) {
        [task update:@"halfway"];
        usleep(250 * 1000);
        [t line:@"in between"];
        return YES;
    }];
    KTAssertContains(out, @"\r\033[2Kin between\n");
    NSString *screen = KamoTerminalStripStyles(out);
    KTAssertContains(screen, @"⠋ Spinning halfway");
    KTAssertTrue([screen hasSuffix:@"ms DONE\n"]);
}

KAMO_TEST(TerminalTableAndSticker) {
    NSMutableString *out = [NSMutableString string];
    KamoTerminal *t = KamoCLITestTerminal(out, [NSMutableString string]);
    [t table:@[@"Name", @"Email"] rows:@[@[@"Ada", @"ada@example.com"], @[@"Bob"]]];
    KTAssertContains(out, @"  ┌──────┬─────────────────┐\n  │ Name │ Email           │\n");
    KTAssertContains(out, @"  │ Bob  │                 │\n");
    for (NSString *line in Lines(out)) {
        if (line.length) KTAssertEqual(KamoTerminalVisibleLength(line), 28);
    }

    [out setString:@""];
    t.unicode = NO;
    [t sticker:@[@"> cd blog"] title:@"Ready!"];
    KTAssertContains(out, @"  +-----------------+\n");
    KTAssertContains(out, @"  |    Ready!       |\n");
    KTAssertContains(out, @"  |    > cd blog    |\n");
}

KAMO_TEST(TerminalSuggestions) {
    NSArray *names = @[@"serve", @"build", @"make:model", @"make:migration", @"make:controller",
                       @"migration:run", @"migration:status", @"db:seed"];
    KTAssertEqualObjects(KamoTerminalSuggestions(@"serv", names), (@[@"serve"]));
    KTAssertEqualObjects(KamoTerminalSuggestions(@"make:modle", names), (@[@"make:model"]));
    KTAssertEqualObjects(KamoTerminalSuggestions(@"migrate", names), (@[@"migration:run", @"migration:status"]));
    KTAssertEqualObjects(KamoTerminalSuggestions(@"make", names)[0], @"make:controller");
    KTAssertEqual(KamoTerminalSuggestions(@"zzz", names).count, 0);

    // A namespace lists all of its commands, past the cap of 5.
    NSArray *makes = @[@"make:component", @"make:controller", @"make:middleware", @"make:migration",
                       @"make:model", @"make:seeder", @"make:validator", @"make:view"];
    NSArray *all = [makes arrayByAddingObjectsFromArray:@[@"serve", @"migration:run"]];
    KTAssertEqualObjects(KamoTerminalSuggestions(@"make", all), makes);
    KTAssertEqualObjects(KamoTerminalSuggestions(@"make:", all), makes);
    KTAssertEqual(KamoTerminalSuggestions(@"make:c", all).count, (NSUInteger)2);
}

KAMO_TEST(TerminalJSONIsSortedAndKeepsSlashes) {
    NSString *json = KamoTerminalJSON(@{@"pattern": @"/posts/:id", @"methods": @[@"GET", @"HEAD"],
                                        @"name": [NSNull null], @"middleware": @[], @"count": @2,
                                        @"nested": @{@"b": @"back\\slash/\"quote\"", @"a": @{}}});
    KTAssertEqualObjects(json, @"{\n"
                                @"  \"count\": 2,\n"
                                @"  \"methods\": [\n"
                                @"    \"GET\",\n"
                                @"    \"HEAD\"\n"
                                @"  ],\n"
                                @"  \"middleware\": [],\n"
                                @"  \"name\": null,\n"
                                @"  \"nested\": {\n"
                                @"    \"a\": {},\n"
                                @"    \"b\": \"back\\\\slash/\\\"quote\\\"\"\n"
                                @"  },\n"
                                @"  \"pattern\": \"/posts/:id\"\n"
                                @"}\n");
    id parsed = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    KTAssertEqualObjects(parsed[@"nested"][@"b"], @"back\\slash/\"quote\"");
}

KAMO_TEST(TerminalDecodesKeys) {
    NSArray<KamoKey *> *keys = [KamoKey keysFromString:@"a\r\033[A\033[B\177\003é\033[3~"];
    KTAssertEqual(keys.count, 8);
    KTAssertEqualObjects(keys[0].character, @"a");
    KTAssertEqual(keys[1].type, KamoKeyEnter);
    KTAssertEqual(keys[2].type, KamoKeyUp);
    KTAssertEqual(keys[3].type, KamoKeyDown);
    KTAssertEqual(keys[4].type, KamoKeyBackspace);
    KTAssertEqual(keys[5].type, KamoKeyCancel);
    KTAssertEqualObjects(keys[6].character, @"é");
    KTAssertEqual(keys[7].type, KamoKeyOther);
}

KAMO_TEST(TerminalPromptsReturnDefaultsWhenNotInteractive) {
    NSMutableString *out = [NSMutableString string];
    KamoTerminal *t = KamoCLITestTerminal(out, [NSMutableString string]);
    t.keyReader = ^KamoKey *{
        KTFail(@"a non-interactive prompt read a key");
        return [KamoKey key:KamoKeyCancel];
    };
    KTAssertEqualObjects([t text:@"Name?" placeholder:nil defaultValue:@"blog" hint:nil validate:nil], @"blog");
    KTAssertEqual(([t select:@"Pick" options:@[@"a", @"b"] defaultIndex:1]), 1);
    KTAssertEqualObjects([t confirm:@"Sure?" defaultValue:NO hint:nil], @NO);
    KTAssertEqualObjects(out, @"");
}

KAMO_TEST(TerminalTextPromptValidates) {
    NSMutableString *out = [NSMutableString string];
    KamoTerminal *t = KamoCLITestTerminal(out, [NSMutableString string]);
    t.interactive = YES;
    t.keyReader = KamoCLITestKeys(@"1\r\177blog\r");
    NSString *name = [t text:@"What is the name of your application?" placeholder:@"E.g. blog" defaultValue:nil hint:nil
                    validate:^NSString *(NSString *value) {
                        return [value hasPrefix:@"1"] ? @"Start with a letter." : nil;
                    }];
    KTAssertEqualObjects(name, @"blog");
    KTAssertContains(out, @" ┌ What is the name of your application? ");
    KTAssertContains(out, @"  ⚠ Start with a letter.");
    // The last frame is the submitted answer.
    NSString *last = [out componentsSeparatedByString:@"\033[J"].lastObject;
    KTAssertContains(last, @" │ blog ");
    KTAssertTrue([last rangeOfString:@"⚠"].location == NSNotFound);

    t.keyReader = KamoCLITestKeys(@"bl\003");
    KTAssertNil([t text:@"Name?" placeholder:nil defaultValue:nil hint:nil validate:nil]);
    KTAssertContains(out, @"⚠ Cancelled.");
}

KAMO_TEST(TerminalSelectAndConfirmPrompts) {
    NSMutableString *out = [NSMutableString string];
    KamoTerminal *t = KamoCLITestTerminal(out, [NSMutableString string]);
    t.interactive = YES;
    t.keyReader = KamoCLITestKeys(@"\033[B\033[Bj\033[A\r");
    KTAssertEqual(([t select:@"Database" options:@[@"SQLite", @"Memory", @"None"] defaultIndex:0]), 2);
    KTAssertContains(out, @"› ● SQLite");
    t.keyReader = KamoCLITestKeys(@"\003");
    KTAssertEqual([t select:@"Database" options:@[@"SQLite"] defaultIndex:0], -1);

    t.keyReader = KamoCLITestKeys(@"n");
    KTAssertEqualObjects([t confirm:@"Git?" defaultValue:YES hint:nil], @NO);
    t.keyReader = KamoCLITestKeys(@"\033[C\r");
    KTAssertEqualObjects([t confirm:@"Git?" defaultValue:NO hint:nil], @YES);
    t.keyReader = KamoCLITestKeys(@"\r");
    KTAssertEqualObjects([t confirm:@"Git?" defaultValue:YES hint:nil], @YES);
    t.keyReader = KamoCLITestKeys(@"");
    KTAssertNil([t confirm:@"Git?" defaultValue:YES hint:nil]);
}

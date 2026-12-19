#import "KamoTest.h"
#import "KamoCLITestSupport.h"
#import "KamoCLIEnvFile.h"
#import "KamoCLINew.h"
#import "KamoCLIProject.h"
#import "KamoCLIGenerators.h"

static NSString *RepositoryRoot(void) {
    NSString *root = [[@__FILE__ stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"../.."].stringByStandardizingPath;
    return [root hasSuffix:@"/"] ? [root substringToIndex:root.length - 1] : root;
}

KAMO_TEST(NewProjectKernelSendsSecurityHeadersWithStaticFiles) {
    // The static files middleware answers without calling next(): Shield
    // must come before it, or files in public/ get no security headers.
    KamoCLINewOptions *options = [KamoCLINewOptions new];
    options.name = @"blog";
    options.appKey = @"base64:test";
    options.date = KamoCLITestDate();
    NSString *kernel = nil;
    for (KamoCLIFile *file in KamoCLINewProjectFiles(options)) {
        if ([file.path isEqualToString:@"start/kernel.m"]) kernel = file.contents;
    }
    NSUInteger shield = [kernel rangeOfString:@"[KamoShieldMiddleware middleware]"].location;
    NSUInteger statics = [kernel rangeOfString:@"[KamoStaticFilesMiddleware"].location;
    KTAssertTrue(shield != NSNotFound && statics != NSNotFound);
    KTAssertTrue(shield < statics);
}

KAMO_TEST(NewProjectFilesFollowTheLayout) {
    KamoCLINewOptions *options = [KamoCLINewOptions new];
    options.name = @"my-blog";
    options.appKey = @"base64:test";
    options.date = KamoCLITestDate();
    NSArray<KamoCLIFile *> *files = KamoCLINewProjectFiles(options);
    NSMutableArray *paths = [NSMutableArray array];
    for (KamoCLIFile *file in files) [paths addObject:file.path];
    for (NSString *expected in @[@"CMakeLists.txt", @"main.m", @"start/routes.m", @"start/kernel.m",
                                 @"app/Controllers/HomeController.h", @"app/Controllers/HomeController.m",
                                 @"app/Models/User.h", @"app/Views/WelcomePage.m",
                                 @"database/migrations/Migration_20261218120000_CreateUsers.m",
                                 @"resources/views/home.kamo", @"resources/views/layouts/main.kamo",
                                 @"public/favicon.svg", @"public/robots.txt", @".env", @".env.example",
                                 @".gitignore", @".dockerignore", @".clangd", @"Dockerfile", @"Caddyfile", @"README.md"]) {
        if (![paths containsObject:expected]) KTFail(@"missing %@", expected);
    }
    // Editors (clangd) find the debug build's compile_commands.json.
    for (KamoCLIFile *file in files) {
        if ([file.path isEqualToString:@".clangd"]) {
            KTAssertEqualObjects(file.contents, @"CompileFlags:\n  CompilationDatabase: build/debug\n");
        } else if ([file.path isEqualToString:@".gitignore"]) {
            KTAssertContains(file.contents, @"\ncompile_commands.json\n");
        } else if ([file.path isEqualToString:@"CMakeLists.txt"]) {
            KTAssertContains(file.contents, @"set(CMAKE_EXPORT_COMPILE_COMMANDS ON)");
            KTAssertContains(file.contents, @"file(CREATE_LINK \"${compile_commands}\" \"${compile_commands_link}\" RESULT");
        }
    }
    for (KamoCLIFile *file in files) {
        if ([file.contents rangeOfString:@"%{"].location != NSNotFound) KTFail(@"%@ has a leftover placeholder", file.path);
        if ([file.path rangeOfString:@"TIMESTAMP"].location != NSNotFound) KTFail(@"%@ was not renamed", file.path);
    }
}

KAMO_TEST(NewCreatesApplication) {
    NSString *dir = KamoCLITestDirectory(@"new-app");
    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([run kamo:@[@"new", @"blog", @"--kamo-path", RepositoryRoot(), @"--kamo-ref", @"v1.2.0"]]), 0);
    NSString *root = [dir stringByAppendingPathComponent:@"blog"];

    NSString *cmake = KamoCLITestRead(root, @"CMakeLists.txt");
    KTAssertContains(cmake, @"project(blog LANGUAGES C OBJC)");
    KTAssertContains(cmake, ([NSString stringWithFormat:@"set(KAMO_PATH \"%@\"", RepositoryRoot()]));
    KTAssertContains(cmake, @"set(KAMO_GIT_REF \"v1.2.0\"");
    KTAssertContains(cmake, @"find_package(Kamo CONFIG");
    // An explicit checkout wins over an installed package.
    NSRange checkout = [cmake rangeOfString:@"add_subdirectory(\"${kamo_path}\""];
    NSRange package = [cmake rangeOfString:@"find_package(Kamo CONFIG"];
    KTAssertTrue(checkout.location != NSNotFound && checkout.location < package.location);
    KTAssertContains(cmake, @"target_link_libraries(${PROJECT_NAME} PRIVATE Kamo::Kamo)");
    KTAssertEqualObjects(KamoCLIProjectName(root), @"blog");
    KTAssertEqualObjects(KamoCLIFindProjectRoot([root stringByAppendingPathComponent:@"app/Controllers"]), root);

    NSString *key = KamoCLIEnvValue(KamoCLITestRead(root, @".env"), @"APP_KEY");
    KTAssertTrue([key hasPrefix:@"base64:"]);
    KTAssertEqual([[NSData alloc] initWithBase64EncodedString:[key substringFromIndex:7] options:0].length, 32);
    KTAssertEqualObjects(KamoCLIEnvValue(KamoCLITestRead(root, @".env.example"), @"APP_KEY"), @"");

    KTAssertContains(KamoCLITestRead(root, @"main.m"), @"[views setGlobal:@\"Blog\" forKey:@\"appName\"]");
    KTAssertContains(KamoCLITestRead(root, @"Dockerfile"), @"CMD [\"/app/blog\", \"serve\"]");
    KTAssertContains(KamoCLITestRead(root, @".gitignore"), @".env");
    KTAssertContains(run.output, @"kamo serve --watch");
}

KAMO_TEST(NewRefusesNonEmptyDirectoryWithoutForce) {
    NSString *dir = KamoCLITestDirectory(@"new-existing");
    NSString *root = [dir stringByAppendingPathComponent:@"blog"];
    [[NSFileManager defaultManager] createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:NULL];
    [@"keep me" writeToFile:[root stringByAppendingPathComponent:@"notes.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([run kamo:@[@"new", @"blog"]]), 1);
    KTAssertContains(run.errors, @"already exists and is not empty");
    KTAssertNil(KamoCLITestRead(root, @"main.m"));

    KamoCLITestRun *forced = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([forced kamo:@[@"new", @"blog", @"--force"]]), 0);
    KTAssertNotNil(KamoCLITestRead(root, @"main.m"));
    KTAssertEqualObjects(KamoCLITestRead(root, @"notes.txt"), @"keep me");
}

KAMO_TEST(NewValidatesArguments) {
    NSString *dir = KamoCLITestDirectory(@"new-invalid");
    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([run kamo:@[@"new", @"1blog"]]), 2);
    KTAssertContains(run.errors, @"Invalid application name '1blog'");
    KTAssertEqual(([run kamo:@[@"new", @"blog", @"--kamo-path", dir]]), 2);
    KTAssertContains(run.errors, @"is not a Kamo checkout");
    KTAssertEqual(([run kamo:@[@"new"]]), 2);
    KTAssertContains(run.errors, @"Usage: kamo new <name> [--kamo-path <dir>] [--kamo-ref <ref>] [--git|--no-git] "
                                 @"[--migrate|--no-migrate] [-f|--force]");
    KTAssertEqual(([run kamo:@[@"new", @"a", @"b"]]), 2);
    KTAssertContains(run.errors, @"kamo new takes one application name.");
    KTAssertNil(KamoCLITestRead(dir, @"blog/main.m"));
}

KAMO_TEST(NewBuildHintOnlyWhenKamoIsCompiled) {
    KTAssertNil(KamoCLINewBuildHint(nil, @"/usr/local"));
    KTAssertContains(KamoCLINewBuildHint(nil, nil), @"downloads and compiles Kamo");
    KTAssertContains(KamoCLINewBuildHint(@"~/src/Kamo", @"/usr/local"), @"compiles Kamo from ~/src/Kamo");
}

KAMO_TEST(NewAcceptsAPath) {
    NSString *dir = KamoCLITestDirectory(@"new-path");
    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([run kamo:@[@"new", @"apps/shop"]]), 0);
    KTAssertContains(KamoCLITestRead(dir, @"apps/shop/CMakeLists.txt"), @"project(shop ");
    KTAssertContains(KamoCLITestRead(dir, @"apps/shop/CMakeLists.txt"), @"set(KAMO_PATH \"\"");
}

KAMO_TEST(KeyGenerateWritesEnv) {
    NSString *dir = KamoCLITestDirectory(@"key-generate");
    KTAssertEqual(([[KamoCLITestRun runIn:dir] kamo:@[@"new", @"app"]]), 0);
    NSString *root = [dir stringByAppendingPathComponent:@"app"];
    NSString *original = KamoCLIEnvValue(KamoCLITestRead(root, @".env"), @"APP_KEY");

    KamoCLITestRun *refused = [KamoCLITestRun runIn:root];
    KTAssertEqual(([refused kamo:@[@"key:generate"]]), 1);
    KTAssertContains(refused.errors, @"APP_KEY is already set");
    KTAssertEqualObjects(KamoCLIEnvValue(KamoCLITestRead(root, @".env"), @"APP_KEY"), original);

    KamoCLITestRun *forced = [KamoCLITestRun runIn:root];
    KTAssertEqual(([forced kamo:@[@"key:generate", @"--force"]]), 0);
    NSString *env = KamoCLITestRead(root, @".env");
    NSString *replaced = KamoCLIEnvValue(env, @"APP_KEY");
    KTAssertTrue([replaced hasPrefix:@"base64:"]);
    KTAssertFalse([replaced isEqualToString:original]);
    KTAssertContains(env, @"DB_PATH=database/app.sqlite3");

    // No .env: created from .env.example.
    [[NSFileManager defaultManager] removeItemAtPath:[root stringByAppendingPathComponent:@".env"] error:NULL];
    KamoCLITestRun *created = [KamoCLITestRun runIn:root];
    KTAssertEqual(([created kamo:@[@"key:generate"]]), 0);
    KTAssertContains(created.output, @"DONE:    create .env");
    env = KamoCLITestRead(root, @".env");
    KTAssertTrue([KamoCLIEnvValue(env, @"APP_KEY") hasPrefix:@"base64:"]);
    KTAssertContains(env, @"SESSION_DRIVER=cookie");
}

KAMO_TEST(KeyGenerateShowPrintsOnly) {
    NSString *dir = KamoCLITestDirectory(@"key-show");
    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([run kamo:@[@"key:generate", @"--show"]]), 0);
    KTAssertTrue([run.output hasPrefix:@"base64:"]);
    KTAssertNil(KamoCLITestRead(dir, @".env"));
}

KAMO_TEST(NewForceOverAnAppKeepsOneUsersMigration) {
    NSString *dir = KamoCLITestDirectory(@"new-twice");
    KTAssertEqual(([[KamoCLITestRun runIn:dir] kamo:@[@"new", @"app"]]), 0);
    KamoCLITestRun *later = [KamoCLITestRun runIn:dir];
    later.context.now = [KamoCLITestDate() dateByAddingTimeInterval:3600];
    KTAssertEqual(([later kamo:@[@"new", @"app", @"--force"]]), 0);
    KTAssertEqual(KamoCLIExistingMigrations([dir stringByAppendingPathComponent:@"app"], @"CreateUsers").count, 1);
}

KAMO_TEST(NewKeepsRelativeKamoPathRelativeToTheApp) {
    KTAssertEqualObjects(KamoCLIRelativePath(@"/a/b/c", @"/a/d"), @"../../d");
    KTAssertEqualObjects(KamoCLIRelativePath(@"/a/b", @"/a/b"), @".");
    KTAssertEqualObjects(KamoCLIRelativePath(@"/a", @"/a/b/c"), @"b/c");
    KTAssertEqualObjects(KamoCLIRelativePath(@"/a/./b/../c/", @"/a/d"), @"../d");

    // A fake checkout next to the app's parent: <dir>/kamo and <dir>/examples/blog.
    NSString *dir = KamoCLITestDirectory(@"new-relative");
    NSString *kamo = [dir stringByAppendingPathComponent:@"kamo"];
    [[NSFileManager defaultManager] createDirectoryAtPath:[kamo stringByAppendingPathComponent:@"Sources/Kamo"]
                              withIntermediateDirectories:YES attributes:nil error:NULL];
    [@"" writeToFile:[kamo stringByAppendingPathComponent:@"Sources/Kamo/Kamo.h"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    NSString *examples = [dir stringByAppendingPathComponent:@"examples"];
    [[NSFileManager defaultManager] createDirectoryAtPath:examples withIntermediateDirectories:YES attributes:nil error:NULL];

    KamoCLITestRun *run = [KamoCLITestRun runIn:examples];
    KTAssertEqual(([run kamo:@[@"new", @"blog", @"--kamo-path", @"../kamo"]]), 0);
    KTAssertContains(KamoCLITestRead(examples, @"blog/CMakeLists.txt"), @"set(KAMO_PATH \"../../kamo\"");
    KTAssertContains(KamoCLITestRead(examples, @"blog/main.m"), @"return KamoApplicationMain(argc, argv, ^(KamoApplication *app) {");

    KamoCLITestRun *absolute = [KamoCLITestRun runIn:examples];
    KTAssertEqual(([absolute kamo:@[@"new", @"shop", @"--kamo-path", kamo]]), 0);
    KTAssertContains(KamoCLITestRead(examples, @"shop/CMakeLists.txt"), ([NSString stringWithFormat:@"set(KAMO_PATH \"%@\"", kamo]));
}

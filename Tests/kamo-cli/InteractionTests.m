#import "KamoTest.h"
#import "KamoCLITestSupport.h"
#import "KamoCLIAbout.h"
#import "KamoCLIProcess.h"

static NSString *MakeApp(NSString *name) {
    NSString *root = KamoCLITestDirectory(name);
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:[root stringByAppendingPathComponent:@"start"] withIntermediateDirectories:YES attributes:nil error:NULL];
    [@"project(blog LANGUAGES C OBJC)\nset(KAMO_GIT_REF \"v1.0.0\" CACHE STRING \"\")\n"
        writeToFile:[root stringByAppendingPathComponent:@"CMakeLists.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [@"" writeToFile:[root stringByAppendingPathComponent:@"start/routes.m"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [@"KAMO_ENV=production\nPORT=4000\nAPP_KEY=\n" writeToFile:[root stringByAppendingPathComponent:@".env"]
                                                    atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return root;
}

// A built app whose binary lists one command (posts:prune-drafts) for
// `help --raw` and otherwise prints its arguments.
static NSString *MakeBuiltApp(NSString *name) {
    NSString *root = MakeApp(name);
    NSString *dir = [root stringByAppendingPathComponent:@"build/debug"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *binary = [dir stringByAppendingPathComponent:@"blog"];
    [@"#!/bin/sh\nif [ \"$1\" = help ] && [ \"$2\" = --raw ]; then printf 'posts:prune-drafts\\tDelete old drafts\\n'; exit 0; fi\n"
        @"echo \"ran $*\"\n" writeToFile:binary atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0755} ofItemAtPath:binary error:NULL];
    return root;
}

KAMO_TEST(HelpShowsAppCommands) {
    NSString *root = MakeBuiltApp(@"help-app-command");
    KamoCLITestRun *run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"help", @"posts:prune-drafts"]]), 0);
    KTAssertContains(run.output, @"Description:\n  Delete old drafts\n\nUsage:\n  kamo posts:prune-drafts [arguments...]\n");
    KTAssertContains(run.output, @"Registered by the application");

    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"--help", @"posts:prune-drafts"]]), 0);
    KTAssertContains(run.output, @"kamo posts:prune-drafts [arguments...]");

    // --help after an app command's name shows its help instead of running it.
    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"posts:prune-drafts", @"--dry-run", @"-h"]]), 0);
    KTAssertContains(run.output, @"kamo posts:prune-drafts [arguments...]");
    KTAssertTrue([run.output rangeOfString:@"ran "].location == NSNotFound);

    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"help", @"posts:prune-draft"]]), 2);
    KTAssertContains(run.errors, @"Did you mean \"posts:prune-drafts\"?");
}

KAMO_TEST(ListGroupsCommandsByNamespace) {
    KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"list"]]), 0);
    KTAssertContains(run.output, ([NSString stringWithFormat:@"Kamo Framework %@\n", KamoCLIVersion()]));
    KTAssertContains(run.output, @"  -n, --no-interaction  Do not ask any interactive question\n");
    KTAssertContains(run.output, @"Available commands:\n  about ");
    KTAssertContains(run.output, @"\n make\n  make:component ");
    KTAssertContains(run.output, @"\n migration\n  migration:fresh ");

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"list", @"db"]]), 0);
    KTAssertContains(run.output, @"  db:seed ");
    KTAssertTrue([run.output rangeOfString:@"make:model"].location == NSNotFound);

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"list", @"--raw"]]), 0);
    KTAssertContains(run.output, @"make:model\tCreate a model in app/Models\n");
    KTAssertTrue([run.output rangeOfString:@"Usage"].location == NSNotFound);
}

KAMO_TEST(CommandHelpIsArtisanStyle) {
    KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"make:controller", @"-h"]]), 0);
    KTAssertContains(run.output, @"Description:\n  Create a controller in app/Controllers\n\nUsage:\n  kamo make:controller <name>");
    KTAssertContains(run.output, @"  -r, --resource ");
    KTAssertContains(run.output, @"  -q, --quiet ");
    KTAssertContains(run.output, @"Help:\n  The name is pluralized");

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    run.context.colors = YES;
    KTAssertEqual(([run kamo:@[@"--help", @"serve"]]), 0);
    KTAssertContains(run.output, @"\033[33mOptions:\033[0m");
    KTAssertContains(run.output, @"\033[32m-w, --watch\033[0m");
}

KAMO_TEST(GlobalOptionsWorkAnywhere) {
    KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"-V"]]), 0);
    KTAssertEqualObjects(run.output, ([NSString stringWithFormat:@"kamo %@\n", KamoCLIVersion()]));
    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"-v"]]), 0); // -v alone is still the version
    KTAssertContains(run.output, KamoCLIVersion());

    NSString *root = MakeApp(@"global-options");
    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"make:seeder", @"users", @"-q"]]), 0);
    KTAssertEqualObjects(run.output, @"");
    KTAssertNotNil(KamoCLITestRead(root, @"database/seeders/UserSeeder.m"));

    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"--ansi", @"make:view", @"posts/index"]]), 0);
    KTAssertContains(run.output, @"\033[32mDONE:    \033[0mcreate resources/views/posts/index.kamo");

    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"--bogus", @"list"]]), 2);
    KTAssertContains(run.errors, @"Unknown option \"--bogus\"");
}

KAMO_TEST(UnknownCommandsSuggestAndRunWhenInteractive) {
    KamoCLITestRun *run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    KTAssertEqual(([run kamo:@[@"make"]]), 2);
    KTAssertContains(run.errors, @"Did you mean one of these?\n\n         ⇂ make:component\n");

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    [run type:@"y"];
    KTAssertEqual(([run kamo:@[@"versio"]]), 0);
    KTAssertContains(run.output, @"Command \"versio\" is not defined. Run \"version\" instead?");
    KTAssertContains(run.output, ([NSString stringWithFormat:@"kamo %@\n", KamoCLIVersion()]));

    run = [KamoCLITestRun runIn:NSTemporaryDirectory()];
    [run type:@"\033[B\r"];
    KTAssertEqual(([run kamo:@[@"make", @"--help"]]), 0);
    KTAssertContains(run.output, @"Did you mean one of these?");
    KTAssertContains(run.output, @"Create a controller in app/Controllers"); // the second choice's help
}

KAMO_TEST(AppCommandsAreForwardedFromInsideAnApp) {
    // Outside an app, a name with a foreign namespace still goes to the app.
    KamoCLITestRun *run = [KamoCLITestRun runIn:KamoCLITestDirectory(@"forward-outside")];
    KTAssertEqual(([run kamo:@[@"cache:clear"]]), 1);
    KTAssertContains(run.errors, @"Not inside a Kamo application");

    // Inside an app, an unknown name without a colon is forwarded too (the
    // fake app has no cmake project, so the build fails).
    NSString *root = MakeApp(@"forward-inside");
    run = [KamoCLITestRun runIn:root];
    int code = [run kamo:@[@"greet"]];
    KTAssertEqual(code, 1);
    KTAssertTrue([run.errors rangeOfString:@"is not defined"].location == NSNotFound);
}

KAMO_TEST(AboutDescribesToolchainAndApp) {
    KamoCLITestRun *run = [KamoCLITestRun runIn:KamoCLITestDirectory(@"about-outside")];
    KTAssertEqual(([run kamo:@[@"about"]]), 0);
    KTAssertContains(run.output, @"  Environment ...");
    KTAssertContains(run.output, @"  Kamo CLI ...");
    KTAssertTrue([run.output rangeOfString:@"Application"].location == NSNotFound);

    NSString *root = MakeApp(@"about-app");
    [[NSFileManager defaultManager] createDirectoryAtPath:[root stringByAppendingPathComponent:@"app/Models"]
                              withIntermediateDirectories:YES attributes:nil error:NULL];
    [@"" writeToFile:[root stringByAppendingPathComponent:@"app/Models/Post.m"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"about", @"--json"]]), 0);
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:[run.output dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    KTAssertEqualObjects(json[@"environment"][@"kamo_cli"], KamoCLIVersion());
    KTAssertEqualObjects(json[@"application"][@"name"], @"blog");
    KTAssertEqualObjects(json[@"application"][@"environment"], @"production");
    KTAssertEqualObjects(json[@"application"][@"debug"], @"off");
    KTAssertEqualObjects(json[@"application"][@"app_key"], @"not set");
    KTAssertEqualObjects(json[@"application"][@"url"], @"http://localhost:4000");
    KTAssertEqualObjects(json[@"application"][@"debug_build"], @"not built");
    KTAssertEqualObjects(json[@"files"][@"models"], @"1");
    // Sorted keys, slashes as they are.
    KTAssertTrue([run.output hasPrefix:@"{\n  \"application\": {\n    \"app_key\": "]);
    KTAssertTrue([run.output rangeOfString:@"\\/"].location == NSNotFound);
    if (!KamoCLIInstalledKamoPrefix()) KTAssertEqualObjects(json[@"application"][@"kamo"], @"GitHub (v1.0.0)");

    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"about", @"--only=files"]]), 0);
    KTAssertContains(run.output, @"  Files ...");
    KTAssertTrue([run.output rangeOfString:@"Environment"].location == NSNotFound);
    KTAssertEqual(([run kamo:@[@"about", @"--only=nope"]]), 2);
}

KAMO_TEST(MakeModelAllCreatesEverything) {
    NSString *root = MakeApp(@"make-model-all");
    KamoCLITestRun *run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"make:model", @"post", @"--all"]]), 0);
    for (NSString *path in @[@"app/Models/Post.h", @"database/seeders/PostSeeder.m",
                             @"app/Controllers/PostsController.m",
                             @"database/migrations/Migration_20261218120000_CreatePosts.m"]) {
        if (!KamoCLITestRead(root, path)) KTFail(@"missing %@", path);
    }
    KTAssertContains(KamoCLITestRead(root, @"app/Controllers/PostsController.m"), @"- (id)destroy:(KamoContext *)ctx");
    KTAssertContains(run.output, @"  INFO  Add to start/routes.m:\n        [router resource:@\"posts\" controller:@\"PostsController\"];");

    run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"make:model", @"comment", @"-c"]]), 0);
    KTAssertContains(KamoCLITestRead(root, @"app/Controllers/CommentsController.m"), @"- (id)index:(KamoContext *)ctx");
    KTAssertNil(KamoCLITestRead(root, @"database/seeders/CommentSeeder.m"));
}

KAMO_TEST(NewAsksWhenInteractive) {
    NSString *dir = KamoCLITestDirectory(@"new-interactive");
    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    // Name, then "no" to git and "no" to building (when those tools exist).
    NSMutableString *keys = [NSMutableString stringWithString:@"9\r\177shop\r"];
    if (KamoCLIFindExecutable(@"git")) [keys appendString:@"n"];
    if (KamoCLIFindExecutable(@"cmake")) [keys appendString:@"n"];
    [run type:keys];
    KTAssertEqual(([run kamo:@[@"new"]]), 0);
    KTAssertNotNil(KamoCLITestRead(dir, @"shop/main.m"));
    KTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:@"shop/.git"]]);
    KTAssertContains(run.output, @"What is the name of your application?");
    KTAssertContains(run.output, @"Start with a letter");
    KTAssertContains(run.output, @"  Creating the application files ...");
    KTAssertContains(run.output, @"Your Kamo application shop is ready!");
    KTAssertContains(run.output, @"❯ kamo migration:run");

    // A non-empty directory: the confirmation replaces --force.
    run = [KamoCLITestRun runIn:dir];
    [run type:@"y"];
    KTAssertEqual(([run kamo:@[@"new", @"shop", @"--no-git", @"--no-migrate"]]), 0);
    KTAssertContains(run.output, @"shop is not empty. Create the application in it anyway?");

    run = [KamoCLITestRun runIn:dir];
    [run type:@"\003"];
    KTAssertEqual(([run kamo:@[@"new"]]), 1);
    KTAssertContains(run.output, @"Cancelled.");
}

KAMO_TEST(NewNonInteractiveAsksNothing) {
    NSString *dir = KamoCLITestDirectory(@"new-quiet");
    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    run.context.terminal.keyReader = ^KamoKey *{
        KTFail(@"kamo new prompted without a terminal");
        return [KamoKey key:KamoKeyCancel];
    };
    KTAssertEqual(([run kamo:@[@"new", @"blog"]]), 0);
    KTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:@"blog/.git"]]);
    KTAssertTrue([run.output rangeOfString:@"Running migrations"].location == NSNotFound);
    KTAssertContains(run.output, @"  Generating APP_KEY ...");

    if (KamoCLIFindExecutable(@"git")) {
        run = [KamoCLITestRun runIn:dir];
        KTAssertEqual(([run kamo:@[@"new", @"withgit", @"--git", @"-v"]]), 0);
        KTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:@"withgit/.git"]]
                     || [run.output rangeOfString:@"already in a repository"].location != NSNotFound);
        KTAssertContains(run.output, @"  Initializing a git repository ..");
        KTAssertContains(run.output, @"DONE:    create start/routes.m"); // -v lists the files
    }

    run = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([run kamo:@[@"new", @"quiet", @"-q"]]), 0);
    KTAssertEqualObjects(run.output, @"");
}

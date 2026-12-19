#import "KamoTest.h"
#import "KamoCLITestSupport.h"
#import "KamoCLIGenerators.h"
#import "KamoCLINames.h"
#import "KamoCLINew.h"
#import "KamoCLIReservedNames.h"

// A minimal application: what KamoCLIFindProjectRoot looks for.
static NSString *MakeProject(NSString *name) {
    NSString *root = KamoCLITestDirectory(name);
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:[root stringByAppendingPathComponent:@"start"] withIntermediateDirectories:YES attributes:nil error:NULL];
    [@"project(blog LANGUAGES C OBJC)\n" writeToFile:[root stringByAppendingPathComponent:@"CMakeLists.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [@"" writeToFile:[root stringByAppendingPathComponent:@"start/routes.m"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return root;
}

static NSArray<NSString *> *Paths(NSArray<KamoCLIFile *> *files) {
    NSMutableArray *paths = [NSMutableArray array];
    for (KamoCLIFile *file in files) [paths addObject:file.path];
    return paths;
}

static void AssertNoPlaceholders(NSArray<KamoCLIFile *> *files) {
    for (KamoCLIFile *file in files) {
        if ([file.contents rangeOfString:@"%{"].location != NSNotFound) {
            KTFail(@"%@ still contains a %%{placeholder}", file.path);
        }
    }
}

KAMO_TEST(GeneratorController) {
    NSArray<KamoCLIFile *> *files = KamoCLIControllerFiles(@"post", NO, NULL);
    KTAssertEqualObjects(Paths(files), (@[@"app/Controllers/PostsController.h", @"app/Controllers/PostsController.m"]));
    KTAssertContains(files[0].contents, @"@interface PostsController : KamoController");
    KTAssertContains(files[1].contents, @"#import \"PostsController.h\"");
    KTAssertContains(files[1].contents, @"- (id)index:(KamoContext *)ctx");
    AssertNoPlaceholders(files);
}

KAMO_TEST(GeneratorResourceControllerHasSevenActions) {
    NSArray<KamoCLIFile *> *files = KamoCLIControllerFiles(@"blog_posts", YES, NULL);
    NSString *m = files[1].contents;
    for (NSString *action in @[@"index", @"create", @"store", @"show", @"edit", @"update", @"destroy"]) {
        KTAssertContains(m, ([NSString stringWithFormat:@"- (id)%@:(KamoContext *)ctx", action]));
    }
    KTAssertContains(m, @"[router resource:@\"blog_posts\" controller:@\"BlogPostsController\"]");
    KTAssertContains(m, @"/// GET /blog_posts/:id/edit");
    AssertNoPlaceholders(files);
}

KAMO_TEST(GeneratorModel) {
    NSArray<KamoCLIFile *> *files = KamoCLIModelFiles(@"blog_posts", NULL);
    KTAssertEqualObjects(Paths(files), (@[@"app/Models/BlogPost.h", @"app/Models/BlogPost.m"]));
    KTAssertContains(files[0].contents, @"@interface BlogPost : KamoModel");
    KTAssertContains(files[0].contents, @"NSNumber *id;");
    KTAssertContains(files[1].contents, @"return @\"blog_posts\";");
    AssertNoPlaceholders(files);
}

KAMO_TEST(GeneratorCreateTableMigration) {
    NSArray<KamoCLIFile *> *files = KamoCLIMigrationFiles(@"create_posts_table", KamoCLITestDate(), NULL);
    KTAssertEqualObjects(Paths(files), (@[@"database/migrations/Migration_20261218120000_CreatePosts.m"]));
    NSString *m = files[0].contents;
    KTAssertContains(m, @"@interface Migration_20261218120000_CreatePosts : KamoMigration");
    KTAssertContains(m, @"[schema createTable:@\"posts\" with:^(KamoTableBuilder *table)");
    KTAssertContains(m, @"[schema dropTable:@\"posts\"];");
    AssertNoPlaceholders(files);
}

KAMO_TEST(GeneratorBlankMigration) {
    NSArray<KamoCLIFile *> *files = KamoCLIMigrationFiles(@"AddSlugToPosts", KamoCLITestDate(), NULL);
    KTAssertEqualObjects(Paths(files), (@[@"database/migrations/Migration_20261218120000_AddSlugToPosts.m"]));
    KTAssertContains(files[0].contents, @"- (void)up:(KamoSchemaBuilder *)schema");
    KTAssertTrue([files[0].contents rangeOfString:@"createTable"].location == NSNotFound);
}

KAMO_TEST(GeneratorMiddlewareValidatorSeeder) {
    NSArray<KamoCLIFile *> *middleware = KamoCLIMiddlewareFiles(@"rate_limit", NULL);
    KTAssertEqualObjects(Paths(middleware), (@[@"app/Middleware/RateLimitMiddleware.h", @"app/Middleware/RateLimitMiddleware.m"]));
    KTAssertContains(middleware[0].contents, @"@interface RateLimitMiddleware : NSObject <KamoMiddleware>");
    KTAssertContains(middleware[1].contents, @"named:@\"rateLimit\"");
    KTAssertContains(middleware[1].contents, @"- (void)handle:(KamoContext *)ctx next:(KamoNext)next");

    NSArray<KamoCLIFile *> *validator = KamoCLIValidatorFiles(@"create_post", NULL);
    KTAssertEqualObjects(Paths(validator), (@[@"app/Validators/CreatePostValidator.h", @"app/Validators/CreatePostValidator.m"]));
    KTAssertContains(validator[0].contents, @"+ (KamoObjectSchema *)schema;");
    KTAssertContains(validator[1].contents, @"KamoV.object(@{");

    NSArray<KamoCLIFile *> *seeder = KamoCLISeederFiles(@"users", NULL);
    KTAssertEqualObjects(Paths(seeder), (@[@"database/seeders/UserSeeder.m"]));
    KTAssertContains(seeder[0].contents, @"@interface UserSeeder : KamoSeeder");
    KTAssertContains(seeder[0].contents, @"- (void)run:(KamoDatabase *)db");

    AssertNoPlaceholders([[middleware arrayByAddingObjectsFromArray:validator] arrayByAddingObjectsFromArray:seeder]);
}

KAMO_TEST(GeneratorView) {
    NSArray<KamoCLIFile *> *files = KamoCLIViewFiles(@"posts.show_all", NULL);
    KTAssertEqualObjects(Paths(files), (@[@"resources/views/posts/show_all.kamo"]));
    KTAssertContains(files[0].contents, @"@layout('layouts/main')");
    KTAssertContains(files[0].contents, @"<h1>Show all</h1>");
    NSError *error = nil;
    KTAssertNil(KamoCLIViewFiles(@"../etc/passwd", &error));
    KTAssertContains(error.localizedDescription, @"Invalid view name");
}

KAMO_TEST(GeneratorComponentRefusesTagNames) {
    NSArray<KamoCLIFile *> *files = KamoCLIComponentFiles(@"user_card", NULL);
    KTAssertEqualObjects(Paths(files), (@[@"app/Views/UserCard.h", @"app/Views/UserCard.m"]));
    KTAssertContains(files[0].contents, @"KamoNode *UserCard(NSString *title");
    KTAssertContains(files[1].contents, @"TwMerge(");
    NSError *error = nil;
    KTAssertNil(KamoCLIComponentFiles(@"button", &error));
    KTAssertContains(error.localizedDescription, @"'Button' is already a KamoHTML function");
    KTAssertNil(KamoCLIComponentFiles(@"Header", NULL));
}

KAMO_TEST(ReservedNamesCoverRealClashes) {
    // Compile errors on macOS (CoreServices), Linux (libobjc2), or KamoHTML
    // tags a class silently fails to subclass KamoModel with.
    for (NSString *name in @[@"Comment", @"Handle", @"Point", @"Rect", @"Size", @"Style", @"Data", @"Class",
                             @"Method", @"Ivar", @"Protocol", @"Object", @"Article", @"Video", @"Text", @"Component",
                             @"KamoModel", @"KamoAnything", @"NSThing"]) {
        if (!KamoCLIIsReservedName(name)) KTFail(@"%@ should be reserved", name);
    }
    for (NSString *name in @[@"Post", @"PostComment", @"User", @"Kamo", @"Kamos", @"Nsfw", @"Image", @"Range"]) {
        if (KamoCLIIsReservedName(name)) KTFail(@"%@ should not be reserved", name);
    }
}

KAMO_TEST(GeneratorsRefuseReservedNames) {
    NSError *error = nil;
    KTAssertNil(KamoCLIModelFiles(@"comments", &error));
    KTAssertEqualObjects(error.localizedDescription,
        @"Comment is already used by Foundation, the system headers or Kamo: a class with this name would not "
        @"compile or would clash at runtime.\nPick another name, e.g. AppComment, or a more specific one "
        @"(PostComment rather than Comment).");
    KTAssertNotNil(KamoCLIModelFiles(@"post_comment", NULL));
    KTAssertNil(KamoCLIControllerFiles(@"kamo_things", NO, NULL));
    KTAssertNil(KamoCLIMiddlewareFiles(@"kamo", &error));
    KTAssertContains(error.localizedDescription, @"KamoMiddleware starts with a prefix reserved");
    KTAssertNil(KamoCLIValidatorFiles(@"kamo", NULL));
    KTAssertNil(KamoCLISeederFiles(@"kamo", NULL));
    KTAssertNil(KamoCLIComponentFiles(@"comment", &error));
    KTAssertContains(error.localizedDescription, @"a function with this name");

    NSString *root = MakeProject(@"make-reserved");
    KamoCLITestRun *run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"make:model", @"comment", @"-a"]]), 2);
    KTAssertContains(run.errors, @"Comment is already used by");
    KTAssertNil(KamoCLITestRead(root, @"app/Models/Comment.h"));
    KTAssertEqualObjects([[NSFileManager defaultManager] contentsOfDirectoryAtPath:[root stringByAppendingPathComponent:@"database"] error:NULL], nil);
}

KAMO_TEST(GeneratorsRefuseKamoHTMLNamesAndTypedPrefixes) {
    // Tags the generated reserved list misses (one letter, headings) only
    // warned: the class compiled without its superclass.
    NSError *error = nil;
    for (NSString *name in @[@"p", @"a", @"q", @"g", @"h1", @"article", @"textf", @"tw_merge"]) {
        error = nil;
        if (KamoCLIModelFiles(name, &error)) KTFail(@"make:model %@ should be refused", name);
        KTAssertContains(error.localizedDescription, @"is already a KamoHTML function");
    }
    KTAssertNotNil(KamoCLIModelFiles(@"map", NULL));
    KTAssertNotNil(KamoCLIModelFiles(@"paragraph", NULL));

    // The NS prefix is checked on the name as typed, before NSThing becomes NsThing.
    KTAssertNil(KamoCLIModelFiles(@"NSThing", &error));
    KTAssertContains(error.localizedDescription, @"NSThing starts with a prefix reserved");
    KTAssertNil(KamoCLIControllerFiles(@"NSPosts", NO, NULL));
    KTAssertNil(KamoCLIComponentFiles(@"NSCard", NULL));
    KTAssertNotNil(KamoCLIModelFiles(@"Nsfw", NULL));

    // Data stays Data (not Datum), and is then refused: Data() is a KamoHTML function.
    KTAssertEqualObjects(KamoCLIModelName(@"Data"), @"Data");
    KTAssertEqualObjects(KamoCLIModelName(@"media"), @"Media");
    KTAssertEqualObjects(KamoCLITableName(@"Media"), @"media");
    KTAssertNil(KamoCLIModelFiles(@"Data", &error));
    KTAssertContains(error.localizedDescription, @"Data is already a KamoHTML function");
    NSArray<KamoCLIFile *> *files = KamoCLIModelFiles(@"sensor_data", NULL);
    KTAssertEqualObjects(Paths(files), (@[@"app/Models/SensorData.h", @"app/Models/SensorData.m"]));
    KTAssertContains(files[1].contents, @"return @\"sensor_data\";");
}

KAMO_TEST(GeneratorRejectsInvalidNames) {
    NSError *error = nil;
    KTAssertNil(KamoCLIControllerFiles(@"9lives", NO, &error));
    KTAssertContains(error.localizedDescription, @"Invalid controller name '9lives'");
    KTAssertNil(KamoCLIModelFiles(@"a/b", NULL));
}

KAMO_TEST(MakeCommandWritesFilesInProjectFromSubdirectory) {
    NSString *root = MakeProject(@"make-subdir");
    NSString *sub = [root stringByAppendingPathComponent:@"start"];
    KamoCLITestRun *run = [KamoCLITestRun runIn:sub];
    KTAssertEqual(([run kamo:@[@"make:controller", @"posts", @"--resource"]]), 0);
    KTAssertContains(KamoCLITestRead(root, @"app/Controllers/PostsController.m"), @"- (id)destroy:");
    KTAssertContains(run.output, @"DONE:    create app/Controllers/PostsController.h");
    KTAssertContains(run.output, @"[router resource:@\"posts\" controller:@\"PostsController\"]");
}

KAMO_TEST(MakeCommandRefusesToOverwrite) {
    NSString *root = MakeProject(@"make-overwrite");
    KamoCLITestRun *run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"make:model", @"post"]]), 0);
    NSString *path = [root stringByAppendingPathComponent:@"app/Models/Post.m"];
    [@"// mine" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    // Post.h is missing: nothing at all must be written when one file conflicts.
    [[NSFileManager defaultManager] removeItemAtPath:[root stringByAppendingPathComponent:@"app/Models/Post.h"] error:NULL];

    KamoCLITestRun *again = [KamoCLITestRun runIn:root];
    KTAssertEqual(([again kamo:@[@"make:model", @"Posts"]]), 1);
    KTAssertContains(again.output, @"SKIPPED: create app/Models/Post.m (already exists)");
    KTAssertContains(again.errors, @"--force");
    KTAssertEqualObjects(KamoCLITestRead(root, @"app/Models/Post.m"), @"// mine");
    KTAssertNil(KamoCLITestRead(root, @"app/Models/Post.h"));

    KamoCLITestRun *forced = [KamoCLITestRun runIn:root];
    KTAssertEqual(([forced kamo:@[@"make:model", @"post", @"--force"]]), 0);
    KTAssertContains(forced.output, @"DONE:    overwrite app/Models/Post.m");
    KTAssertContains(KamoCLITestRead(root, @"app/Models/Post.m"), @"@implementation Post");
}

KAMO_TEST(MakeModelWithMigration) {
    NSString *root = MakeProject(@"make-model-migration");
    KamoCLITestRun *run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"make:model", @"category", @"-m"]]), 0);
    KTAssertNotNil(KamoCLITestRead(root, @"app/Models/Category.h"));
    NSString *migration = KamoCLITestRead(root, @"database/migrations/Migration_20261218120000_CreateCategories.m");
    KTAssertContains(migration, @"createTable:@\"categories\"");
}

KAMO_TEST(MakeMigrationKeepsOrderAndRefusesDuplicates) {
    NSString *root = MakeProject(@"make-migrations");
    KamoCLITestRun *run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"make:migration", @"create_posts"]]), 0);
    // Same second: the second migration must still sort after the first.
    KTAssertEqual(([run kamo:@[@"make:migration", @"add_slug_to_posts"]]), 0);
    KTAssertNotNil(KamoCLITestRead(root, @"database/migrations/Migration_20261218120000_CreatePosts.m"));
    KTAssertNotNil(KamoCLITestRead(root, @"database/migrations/Migration_20261218120001_AddSlugToPosts.m"));

    KamoCLITestRun *duplicate = [KamoCLITestRun runIn:root];
    KTAssertEqual(([duplicate kamo:@[@"make:migration", @"CreatePostsTable"]]), 1);
    KTAssertContains(duplicate.errors, @"A migration named CreatePosts already exists");
    KTAssertEqual(KamoCLIExistingMigrations(root, @"CreatePosts").count, 1);
}

KAMO_TEST(MakeCommandOutsideProjectFails) {
    NSString *dir = KamoCLITestDirectory(@"not-a-project");
    KamoCLITestRun *run = [KamoCLITestRun runIn:dir];
    KTAssertEqual(([run kamo:@[@"make:controller", @"posts"]]), 1);
    KTAssertContains(run.errors, @"Not inside a Kamo application");
}

KAMO_TEST(MakeCommandUsageErrors) {
    NSString *root = MakeProject(@"make-usage");
    KamoCLITestRun *run = [KamoCLITestRun runIn:root];
    KTAssertEqual(([run kamo:@[@"make:controller"]]), 2);
    KTAssertContains(run.errors, @"Usage: kamo make:controller <name>");
    KTAssertEqual(([run kamo:@[@"make:controller", @"posts", @"--resorce"]]), 2);
    KTAssertContains(run.errors, @"Unknown option '--resorce'");
    KTAssertEqual(([run kamo:@[@"make:component", @"div"]]), 2);
}

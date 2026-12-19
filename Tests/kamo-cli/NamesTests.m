#import "KamoTest.h"
#import "KamoCLINames.h"

KAMO_TEST(NamesSplitWords) {
    KTAssertEqualObjects(KamoCLIWords(@"BlogPost"), (@[@"blog", @"post"]));
    KTAssertEqualObjects(KamoCLIWords(@"blog_post"), (@[@"blog", @"post"]));
    KTAssertEqualObjects(KamoCLIWords(@"blog-post entry"), (@[@"blog", @"post", @"entry"]));
    KTAssertEqualObjects(KamoCLIWords(@"blogPost"), (@[@"blog", @"post"]));
    KTAssertEqualObjects(KamoCLIWords(@"HTMLPage"), (@[@"html", @"page"]));
    KTAssertEqualObjects(KamoCLIWords(@"Oauth2Token"), (@[@"oauth2", @"token"]));
}

KAMO_TEST(NamesCaseConversions) {
    KTAssertEqualObjects(KamoCLIPascalCase(@"blog_post"), @"BlogPost");
    KTAssertEqualObjects(KamoCLICamelCase(@"BlogPost"), @"blogPost");
    KTAssertEqualObjects(KamoCLISnakeCase(@"BlogPost"), @"blog_post");
    KTAssertEqualObjects(KamoCLIKebabCase(@"BlogPost"), @"blog-post");
}

KAMO_TEST(NamesPluralize) {
    KTAssertEqualObjects(KamoCLIPluralize(@"post"), @"posts");
    KTAssertEqualObjects(KamoCLIPluralize(@"Post"), @"Posts");
    KTAssertEqualObjects(KamoCLIPluralize(@"posts"), @"posts");
    KTAssertEqualObjects(KamoCLIPluralize(@"category"), @"categories");
    KTAssertEqualObjects(KamoCLIPluralize(@"day"), @"days");
    KTAssertEqualObjects(KamoCLIPluralize(@"box"), @"boxes");
    KTAssertEqualObjects(KamoCLIPluralize(@"address"), @"addresses");
    KTAssertEqualObjects(KamoCLIPluralize(@"Person"), @"People");
    KTAssertEqualObjects(KamoCLIPluralize(@"BlogPost"), @"BlogPosts");
    KTAssertEqualObjects(KamoCLIPluralize(@"blog_category"), @"blog_categories");
    KTAssertEqualObjects(KamoCLIPluralize(@"news"), @"news");
    KTAssertEqualObjects(KamoCLIPluralize(@"people"), @"people");
}

KAMO_TEST(NamesSingularize) {
    KTAssertEqualObjects(KamoCLISingularize(@"posts"), @"post");
    KTAssertEqualObjects(KamoCLISingularize(@"Categories"), @"Category");
    KTAssertEqualObjects(KamoCLISingularize(@"boxes"), @"box");
    KTAssertEqualObjects(KamoCLISingularize(@"addresses"), @"address");
    KTAssertEqualObjects(KamoCLISingularize(@"people"), @"person");
    KTAssertEqualObjects(KamoCLISingularize(@"status"), @"status");
    KTAssertEqualObjects(KamoCLISingularize(@"address"), @"address");
    KTAssertEqualObjects(KamoCLISingularize(@"BlogPosts"), @"BlogPost");
}

KAMO_TEST(NamesGeneratorClassNames) {
    KTAssertEqualObjects(KamoCLIControllerName(@"Posts"), @"PostsController");
    KTAssertEqualObjects(KamoCLIControllerName(@"post"), @"PostsController");
    KTAssertEqualObjects(KamoCLIControllerName(@"posts_controller"), @"PostsController");
    KTAssertEqualObjects(KamoCLIControllerName(@"PostsController"), @"PostsController");
    KTAssertEqualObjects(KamoCLIControllerName(@"blog-post"), @"BlogPostsController");

    KTAssertEqualObjects(KamoCLIModelName(@"post"), @"Post");
    KTAssertEqualObjects(KamoCLIModelName(@"posts"), @"Post");
    KTAssertEqualObjects(KamoCLIModelName(@"blog_posts"), @"BlogPost");
    KTAssertEqualObjects(KamoCLITableName(@"BlogPost"), @"blog_posts");
    KTAssertEqualObjects(KamoCLITableName(@"Category"), @"categories");
    KTAssertEqualObjects(KamoCLITableName(@"Person"), @"people");

    KTAssertEqualObjects(KamoCLIMiddlewareName(@"auth"), @"AuthMiddleware");
    KTAssertEqualObjects(KamoCLIMiddlewareName(@"AuthMiddleware"), @"AuthMiddleware");
    KTAssertEqualObjects(KamoCLIValidatorName(@"create_post"), @"CreatePostValidator");
    KTAssertEqualObjects(KamoCLIValidatorName(@"CreatePostValidator"), @"CreatePostValidator");
    KTAssertEqualObjects(KamoCLISeederName(@"users"), @"UserSeeder");
    KTAssertEqualObjects(KamoCLISeederName(@"UserSeeder"), @"UserSeeder");
    KTAssertEqualObjects(KamoCLIComponentName(@"user-card"), @"UserCard");
}

KAMO_TEST(NamesMigrations) {
    KTAssertEqualObjects(KamoCLIMigrationName(@"create_posts"), @"CreatePosts");
    KTAssertEqualObjects(KamoCLIMigrationName(@"CreatePostsTable"), @"CreatePosts");
    KTAssertEqualObjects(KamoCLIMigrationName(@"add_slug_to_posts"), @"AddSlugToPosts");
    KTAssertEqualObjects(KamoCLIMigrationCreatedTable(@"create_blog_posts"), @"blog_posts");
    KTAssertEqualObjects(KamoCLIMigrationCreatedTable(@"CreatePostsTable"), @"posts");
    KTAssertNil(KamoCLIMigrationCreatedTable(@"add_slug_to_posts"));
    KTAssertNil(KamoCLIMigrationCreatedTable(@"create"));
    KTAssertEqualObjects(KamoCLIMigrationTimestamp([NSDate dateWithTimeIntervalSince1970:1797595200]), @"20261218120000");
}

KAMO_TEST(NamesViewPaths) {
    KTAssertEqualObjects(KamoCLIViewPath(@"posts/index"), @"posts/index");
    KTAssertEqualObjects(KamoCLIViewPath(@"posts.index"), @"posts/index");
    KTAssertEqualObjects(KamoCLIViewPath(@"Posts/ShowAll.kamo"), @"posts/show_all");
    KTAssertEqualObjects(KamoCLIViewPath(@"/admin//users/"), @"admin/users");
    KTAssertNil(KamoCLIViewPath(@"../secrets"));
    KTAssertNil(KamoCLIViewPath(@""));
}

KAMO_TEST(NamesValidation) {
    KTAssertTrue(KamoCLIIsValidName(@"post"));
    KTAssertTrue(KamoCLIIsValidName(@"blog_post-2"));
    KTAssertFalse(KamoCLIIsValidName(@""));
    KTAssertFalse(KamoCLIIsValidName(@"2posts"));
    KTAssertFalse(KamoCLIIsValidName(@"admin/posts"));
    KTAssertFalse(KamoCLIIsValidName(@"post$"));
}

KAMO_TEST(NamesInflectTrickyEndings) {
    NSDictionary<NSString *, NSString *> *singulars = @{
        @"Movies": @"Movie", @"cookies": @"cookie", @"pies": @"pie", @"zombies": @"zombie", @"stories": @"story",
        @"sizes": @"size", @"prizes": @"prize", @"buzzes": @"buzz", @"quizzes": @"quiz", @"caches": @"cache", @"beaches": @"beach",
        @"campus": @"campus", @"campuses": @"campus", @"alias": @"alias", @"aliases": @"alias", @"houses": @"house",
        @"databases": @"database", @"ideas": @"idea", @"menus": @"menu", @"analysis": @"analysis",
        @"BlogMovies": @"BlogMovie",
    };
    for (NSString *plural in singulars) {
        if (![KamoCLISingularize(plural) isEqualToString:singulars[plural]]) {
            KTFail(@"singular of %@: %@, expected %@", plural, KamoCLISingularize(plural), singulars[plural]);
        }
    }
    NSDictionary<NSString *, NSString *> *plurals = @{
        @"movie": @"movies", @"size": @"sizes", @"cache": @"caches", @"campus": @"campuses", @"alias": @"aliases",
        @"ideas": @"ideas", @"menus": @"menus", @"menu": @"menus", @"basis": @"bases", @"movies": @"movies",
        @"campuses": @"campuses", @"virus": @"viruses",
    };
    for (NSString *singular in plurals) {
        if (![KamoCLIPluralize(singular) isEqualToString:plurals[singular]]) {
            KTFail(@"plural of %@: %@, expected %@", singular, KamoCLIPluralize(singular), plurals[singular]);
        }
    }
    KTAssertEqualObjects(KamoCLIModelName(@"movies"), @"Movie");
    KTAssertEqualObjects(KamoCLITableName(@"Campus"), @"campuses");
}

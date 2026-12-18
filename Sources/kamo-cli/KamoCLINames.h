#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Name conventions used by the generators. Inputs may be written in any of
/// "blog_post", "blog-post", "blog post", "blogPost" or "BlogPost".

/// Splits a name into lowercase words: "BlogPost" -> ["blog", "post"].
NSArray<NSString *> *KamoCLIWords(NSString *name);

/// "blog_post" -> "BlogPost".
NSString *KamoCLIPascalCase(NSString *name);
/// "BlogPost" -> "blogPost".
NSString *KamoCLICamelCase(NSString *name);
/// "BlogPost" -> "blog_post".
NSString *KamoCLISnakeCase(NSString *name);
/// "BlogPost" -> "blog-post".
NSString *KamoCLIKebabCase(NSString *name);

/// English inflection of the last word only: "BlogPost" -> "BlogPosts",
/// "category" -> "categories", "person" -> "people". Case is preserved.
NSString *KamoCLIPluralize(NSString *word);
NSString *KamoCLISingularize(NSString *word);

/// YES for a valid generator input: letters, digits, '_', '-' and spaces,
/// starting with a letter.
BOOL KamoCLIIsValidName(NSString *name);

/// PascalCase name without a trailing suffix: ("posts_controller", "Controller") -> "Posts".
NSString *KamoCLIStripSuffix(NSString *name, NSString *suffix);

/// "post", "Posts", "posts_controller" -> "PostsController".
NSString *KamoCLIControllerName(NSString *name);
/// "posts", "blog_posts" -> "Post", "BlogPost".
NSString *KamoCLIModelName(NSString *name);
/// "BlogPost" -> "blog_posts".
NSString *KamoCLITableName(NSString *modelName);
/// "auth", "AuthMiddleware" -> "AuthMiddleware".
NSString *KamoCLIMiddlewareName(NSString *name);
/// "create_post" -> "CreatePostValidator".
NSString *KamoCLIValidatorName(NSString *name);
/// "user", "users" -> "UserSeeder".
NSString *KamoCLISeederName(NSString *name);
/// "card", "user-card" -> "Card", "UserCard".
NSString *KamoCLIComponentName(NSString *name);
/// "create_posts", "CreatePostsTable" -> "CreatePosts".
NSString *KamoCLIMigrationName(NSString *name);
/// The table a migration creates, if its name follows "create_<table>[_table]":
/// "CreateBlogPosts" -> "blog_posts". nil otherwise.
NSString *_Nullable KamoCLIMigrationCreatedTable(NSString *migrationName);
/// UTC timestamp used in migration names: "20261218120000".
NSString *KamoCLIMigrationTimestamp(NSDate *date);
/// "Posts/Index", "posts.index" -> "posts/index" (view path without extension).
/// nil if the path is empty or contains "." / ".." segments.
NSString *_Nullable KamoCLIViewPath(NSString *name);

NS_ASSUME_NONNULL_END

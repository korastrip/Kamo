#import <Foundation/Foundation.h>
#import <KamoCore/KamoCore.h>

NS_ASSUME_NONNULL_BEGIN

@class KamoViewEngine;

extern NSString *const KamoViewErrorDomain;

typedef NS_ENUM(NSInteger, KamoViewErrorCode) {
    /// The view file does not exist, or its name is invalid ("..", absolute path).
    KamoViewErrorNotFound = 1,
    /// Template or expression syntax error.
    KamoViewErrorSyntax = 2,
    /// Runtime error: unknown helper, helper exception, bad iterable...
    KamoViewErrorRender = 3,
};

/// userInfo key: file of the innermost error location ("posts/index.kamo").
extern NSString *const KamoViewErrorFileKey;
/// userInfo key: NSNumber line of the innermost error location (1-based).
extern NSString *const KamoViewErrorLineKey;

/// A string that is already HTML: `{{ }}` prints it without escaping.
/// Return one from a helper to output markup.
@interface KamoViewSafeString : NSObject <KamoRenderable, NSCopying>
+ (instancetype)stringWithString:(NSString *)string;
- (instancetype)initWithString:(NSString *)string NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly) NSString *string;
@end

/// Passed to helpers: read-only access to the variables of the template
/// being rendered. Valid only during the helper call.
@interface KamoViewHelperContext : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, weak, readonly, nullable) KamoViewEngine *engine;
/// Name of the template being rendered ("posts/index", "<inline>").
@property (nonatomic, copy, readonly) NSString *templateName;
/// Looks a variable up like the template would (scopes, data, globals).
/// NSNull values come back as nil.
- (nullable id)valueForVariable:(NSString *)name;
@end

/// A helper callable from templates as `name(args...)`. nil arguments arrive
/// as NSNull. Raise an exception to report an error; it becomes a render
/// error at the calling line.
typedef id _Nullable (^KamoViewHelper)(NSArray *arguments, KamoViewHelperContext *context);

/// Edge-like template engine. See docs/contracts/KamoView.md for the syntax.
///
///     KamoViewEngine *engine = [[KamoViewEngine alloc] initWithViewsPath:path];
///     NSString *html = [engine renderView:@"posts/index"
///                                withData:@{@"posts": posts}
///                                   error:&error];
///
/// Rendering is thread-safe. Configure the engine (helpers, globals, router,
/// time zone) before rendering from several threads.
@interface KamoViewEngine : NSObject <KamoViewRenderer>

- (instancetype)initWithViewsPath:(NSString *)viewsPath NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Directory containing the templates.
@property (nonatomic, copy, readonly) NSString *viewsPath;
/// Template file extension, without the dot (default "kamo").
@property (nonatomic, copy) NSString *fileExtension;
/// YES (default): templates are compiled once. NO: every render checks the
/// file's modification time and size and recompiles changed templates.
@property (atomic) BOOL cacheEnabled;
/// Router used by the `route()` helper.
@property (nonatomic, strong, nullable) KamoRouter *router;
/// Time zone for date output and the `date()` helper (default: system zone).
@property (nonatomic, copy) NSTimeZone *timeZone;

#pragma mark Helpers and globals

/// Registers (or replaces) a helper. Built-ins can be overridden.
- (void)registerHelper:(NSString *)name block:(KamoViewHelper)block;
- (nullable KamoViewHelper)helperNamed:(NSString *)name;

/// Variables visible to every template, under the render data.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *globals;
/// nil removes the global.
- (void)setGlobal:(nullable id)value forKey:(NSString *)key;

#pragma mark Rendering

/// Renders "posts/index" (resolved to <viewsPath>/posts/index.kamo).
- (nullable NSString *)renderView:(NSString *)name
                         withData:(nullable NSDictionary<NSString *, id> *)data
                            error:(NSError **)error;

/// Renders template source directly (never cached). Includes, layouts and
/// components still resolve against viewsPath. Errors are reported as
/// "<inline>:line".
- (nullable NSString *)renderString:(NSString *)source
                           withData:(nullable NSDictionary<NSString *, id> *)data
                              error:(NSError **)error;

/// Compiles a view (or takes it from the cache) without rendering it.
/// Useful to check syntax at boot or in tests.
- (BOOL)compileView:(NSString *)name error:(NSError **)error;

/// YES if the view file exists.
- (BOOL)viewExists:(NSString *)name;

/// Forgets every compiled template.
- (void)clearCache;

@end

NS_ASSUME_NONNULL_END

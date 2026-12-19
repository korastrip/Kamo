#import <Foundation/Foundation.h>
#import <KamoCore/KamoContext.h>
#import <KamoCore/KamoMiddleware.h>

NS_ASSUME_NONNULL_BEGIN

/// A route handler. The return value becomes the response body through
/// -[KamoResponse send:] unless the handler already wrote the response:
///     return @"<h1>Hi</h1>";              // text/html
///     return @{@"ok": @YES};              // JSON (or plist if Accept asks)
///     return [ctx view:@"home" with:nil]; // rendered view
///     return nil;                         // keep what was written, 204 if nothing
typedef id _Nullable (^KamoHandler)(KamoContext *ctx);

/// One registered route. Configuration methods return self to chain:
///     [[router get:@"/posts/:id" action:@"PostsController#show"] as:@"posts.show"];
@interface KamoRoute : NSObject

@property (nonatomic, copy, readonly) NSArray<NSString *> *methods;
/// Full pattern including group prefixes: "/admin/posts/:id".
@property (nonatomic, copy, readonly) NSString *pattern;
@property (nonatomic, copy, readonly, nullable) NSString *name;
/// "PostsController#show" for controller routes, nil for block routes.
@property (nonatomic, copy, readonly, nullable) NSString *action;
@property (nonatomic, copy, readonly, nullable) KamoHandler handler;
/// id<KamoMiddleware> objects or NSString names registered on the application.
/// This is the effective list: group middleware (outermost group first), then
/// the route's own middleware, in the order they run.
@property (nonatomic, copy, readonly) NSArray *middleware;

- (instancetype)as:(NSString *)name;
/// Appends middleware (objects or registered names) to the route.
- (instancetype)middleware:(NSArray *)middleware;
/// Constrains a parameter with a regular expression: [route where:@"id" matches:@"[0-9]+"].
- (instancetype)where:(NSString *)param matches:(NSString *)regex;

@end

/// The result of a successful match.
@interface KamoRouteMatch : NSObject
@property (nonatomic, strong, readonly) KamoRoute *route;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *params;
@end

/// Applies a prefix, a name prefix and middleware to every route defined in a
/// group block (after the fact, like Adonis):
///     [[[router group:^{ ... }] prefix:@"/admin"] middleware:@[@"auth"]];
@interface KamoRouteGroup : NSObject
- (instancetype)prefix:(NSString *)prefix;
/// Prepends "admin." to route names.
- (instancetype)as:(NSString *)namePrefix;
- (instancetype)middleware:(NSArray *)middleware;
@end

/// Registers the 7 RESTful routes for a controller:
///   GET    /posts           index    posts.index
///   GET    /posts/create    create   posts.create
///   POST   /posts           store    posts.store
///   GET    /posts/:id       show     posts.show
///   GET    /posts/:id/edit  edit     posts.edit
///   PUT    /posts/:id       update   posts.update   (PATCH too)
///   DELETE /posts/:id       destroy  posts.destroy
@interface KamoRouteResource : NSObject
- (instancetype)only:(NSArray<NSString *> *)actions;
- (instancetype)except:(NSArray<NSString *> *)actions;
/// Drops create and edit (HTML form pages).
- (instancetype)apiOnly;
- (instancetype)middleware:(NSArray *)middleware;
@end

/// Patterns: static segments, ":param", optional ":param?" (last segment
/// only) and a trailing "*" wildcard (captured as param "*"). Static segments
/// win over params, regardless of registration order. Trailing slashes are
/// ignored. HEAD requests match GET routes.
@interface KamoRouter : NSObject

- (KamoRoute *)get:(NSString *)pattern handler:(KamoHandler)handler;
- (KamoRoute *)post:(NSString *)pattern handler:(KamoHandler)handler;
- (KamoRoute *)put:(NSString *)pattern handler:(KamoHandler)handler;
- (KamoRoute *)patch:(NSString *)pattern handler:(KamoHandler)handler;
- (KamoRoute *)delete:(NSString *)pattern handler:(KamoHandler)handler;
- (KamoRoute *)any:(NSString *)pattern handler:(KamoHandler)handler;
- (KamoRoute *)route:(NSString *)pattern methods:(NSArray<NSString *> *)methods handler:(KamoHandler)handler;

/// Controller routes. `action` is "ControllerClass#method"; the method is
/// called as `- (id)method:(KamoContext *)ctx` on a fresh controller instance.
/// The class is resolved lazily, at request time.
- (KamoRoute *)get:(NSString *)pattern action:(NSString *)action;
- (KamoRoute *)post:(NSString *)pattern action:(NSString *)action;
- (KamoRoute *)put:(NSString *)pattern action:(NSString *)action;
- (KamoRoute *)patch:(NSString *)pattern action:(NSString *)action;
- (KamoRoute *)delete:(NSString *)pattern action:(NSString *)action;
- (KamoRoute *)route:(NSString *)pattern methods:(NSArray<NSString *> *)methods action:(NSString *)action;

- (KamoRouteGroup *)group:(NS_NOESCAPE void (^)(void))block;
- (KamoRouteResource *)resource:(NSString *)name controller:(NSString *)controller;

/// nil if no route matches the path. `methodNotAllowed` is set to YES when
/// the path matches but the method does not (the app answers 405).
- (nullable KamoRouteMatch *)match:(NSString *)method
                              path:(NSString *)path
                  methodNotAllowed:(nullable BOOL *)methodNotAllowed;

/// Same, for a path still percent-encoded (KamoRequest.rawPath): it is split
/// on "/" first and each segment is decoded, so "/files/a%2Fb" matches
/// "/files/:name" with name = "a/b". What the application uses.
- (nullable KamoRouteMatch *)match:(NSString *)method
                           rawPath:(NSString *)rawPath
                  methodNotAllowed:(nullable BOOL *)methodNotAllowed;

/// Builds a URL from a named route; values are percent-encoded. Extra params
/// that are not in the pattern go to the query string. Raises
/// NSInvalidArgumentException for an unknown name or a missing param.
- (NSString *)urlFor:(NSString *)name params:(nullable NSDictionary<NSString *, id> *)params;

/// Methods accepted by the routes whose pattern matches `path`, sorted
/// ("GET", "HEAD", "POST"...). Empty if nothing matches. Used for 405 Allow.
- (NSArray<NSString *> *)allowedMethodsForPath:(NSString *)path;
- (NSArray<NSString *> *)allowedMethodsForRawPath:(NSString *)rawPath;

/// The route registered under `name` (after group name prefixes), or nil.
- (nullable KamoRoute *)routeNamed:(NSString *)name;

/// Registered routes, in registration order.
@property (nonatomic, copy, readonly) NSArray<KamoRoute *> *routes;

@end

NS_ASSUME_NONNULL_END

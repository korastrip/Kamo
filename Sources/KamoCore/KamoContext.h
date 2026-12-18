#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoHTTP.h>

NS_ASSUME_NONNULL_BEGIN

@class KamoApplication;
@class KamoRoute;
@class KamoSession;   // KamoSecurity
@class KamoAuth;      // KamoSecurity

/// Everything a handler, controller or middleware needs for one request.
/// A new context is created per request; it is not shared between threads.
@interface KamoContext : NSObject

- (instancetype)initWithApplication:(nullable KamoApplication *)app
                            request:(KamoRequest *)request
                           response:(KamoResponse *)response NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Strong: a context lives for one request and the application never keeps
/// it, so there is no cycle (and no weak-table lock per request).
@property (nonatomic, strong, readonly, nullable) KamoApplication *app;
@property (nonatomic, strong, readonly) KamoRequest *request;
@property (nonatomic, strong, readonly) KamoResponse *response;

/// The matched route (nil while global middleware runs before routing, or on 404).
@property (nonatomic, strong, nullable) KamoRoute *route;
/// Route parameters, percent-decoded: "/posts/:id" -> @{@"id": @"12"}.
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *params;
- (nullable NSString *)param:(NSString *)name;

/// Set by KamoSessionMiddleware (KamoSecurity). nil when sessions are not enabled.
@property (nonatomic, strong, nullable) KamoSession *session;
/// Set by KamoAuthMiddleware (KamoSecurity). nil when auth is not enabled.
@property (nonatomic, strong, nullable) KamoAuth *auth;

/// Per-request scratch space shared by middleware and handlers. Every entry
/// is also visible to views rendered with -view:with:.
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString *, id> *locals;

#pragma mark Helpers that need the application

/// Renders a view through app.viewRenderer. Data = app.viewGlobals + locals +
/// `data` (later wins). Returns an id<KamoRenderable>, so a handler can
/// `return [ctx view:@"posts/index" with:@{@"posts": posts}];`.
/// Raises KamoHTTPException 500 if rendering fails.
- (id<KamoRenderable>)view:(NSString *)name with:(nullable NSDictionary<NSString *, id> *)data;
- (id<KamoRenderable>)view:(NSString *)name;

/// URL for a named route (see -[KamoRouter urlFor:params:]).
- (NSString *)urlFor:(NSString *)routeName params:(nullable NSDictionary<NSString *, id> *)params;
/// Redirects to a named route.
- (void)redirectToRoute:(NSString *)routeName params:(nullable NSDictionary<NSString *, id> *)params;

@end

NS_ASSUME_NONNULL_END

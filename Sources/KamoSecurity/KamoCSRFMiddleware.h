#import <Foundation/Foundation.h>
#import <KamoCore/KamoCore.h>

NS_ASSUME_NONNULL_BEGIN

/// Hidden `<input type="hidden" name="_csrf" value="...">` (name and value
/// escaped). The middleware uses its `fieldName`. Renders raw in templates and
/// KamoHTML: `{{ csrfField }}`.
@interface KamoCSRFField : NSObject <KamoRenderable>
/// Field name "_csrf".
- (instancetype)initWithToken:(NSString *)token;
- (instancetype)initWithToken:(NSString *)token fieldName:(NSString *)fieldName NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly) NSString *token;
@property (nonatomic, copy, readonly) NSString *fieldName;
@end

/// Cross-site request forgery protection (synchronizer token pattern).
///
/// One random token per session (session key "_csrf_token"), replaced by a
/// new one whenever the session id is regenerated (login, logout). POST, PUT,
/// PATCH and DELETE must send it in the `_csrf` body field or the
/// `X-CSRF-Token` header (constant-time comparison), else 403. Requests that
/// carry "Authorization: Bearer" are skipped: browsers cannot attach that
/// header cross-site without a CORS preflight, and KamoAuth never falls back
/// to the session cookie for them.
///
/// For views: ctx.locals[@"csrfToken"] (NSString) and
/// ctx.locals[@"csrfField"] (KamoCSRFField). Needs KamoSessionMiddleware
/// before it:
///     [app use:[KamoCSRFMiddleware middleware]];
@interface KamoCSRFMiddleware : NSObject <KamoMiddleware>
+ (instancetype)middleware;
/// Paths not checked: exact ("/webhooks/stripe") or prefixes ending in "*"
/// ("/api/*"). Compared with the path as the router splits it (repeated
/// slashes ignored, an encoded "/" stays inside its segment), so
/// "/api%2Fx/account" is not under "/api/*".
@property (nonatomic, copy) NSArray<NSString *> *exceptPaths;
/// Default @"_csrf".
@property (nonatomic, copy) NSString *fieldName;
/// Default @"X-CSRF-Token".
@property (nonatomic, copy) NSString *headerName;
@end

/// The session's CSRF token, created on first use. nil without a session.
NSString *_Nullable KamoCSRFToken(KamoContext *ctx);

/// Gives the session a new CSRF token and updates ctx.locals (csrfToken,
/// csrfField) when the middleware set them. -[KamoAuth login:] and -logout
/// call it; call it after your own -[KamoSession regenerate].
void KamoCSRFRegenerateToken(KamoContext *ctx);

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>
#import <KamoCore/KamoCore.h>
#import <KamoSecurity/KamoCrypto.h>
#import <KamoSecurity/KamoSession.h>
#import <KamoSecurity/KamoSessionStore.h>

NS_ASSUME_NONNULL_BEGIN

/// Session settings. +configWithEnv: reads:
///   SESSION_DRIVER          cookie (default) | memory | file
///   SESSION_FILE_PATH       file driver directory (default <cwd>/tmp/sessions)
///   SESSION_MAX_AGE         seconds (default 7200)
///   SESSION_COOKIE_SECURE   default: YES in production
///   APP_KEY                 via +[KamoEncrypter defaultEncrypter]
@interface KamoSessionConfig : NSObject <NSCopying>

+ (instancetype)configWithEnv:(KamoEnv *)env;

/// "cookie", "memory" or "file". Ignored when `store` is set.
@property (nonatomic, copy) NSString *driver;
/// Explicit store (takes precedence over `driver`).
@property (nonatomic, strong, nullable) id<KamoSessionStore> store;
/// Directory for the file driver.
@property (nonatomic, copy, nullable) NSString *filePath;
/// Signs session ids and encrypts cookie sessions. nil = default encrypter.
@property (nonatomic, strong, nullable) KamoEncrypter *encrypter;

/// Lifetime since the last write, in seconds (default 7200). Active sessions
/// are refreshed (rewritten) once a quarter of it has elapsed.
@property (nonatomic) NSTimeInterval maxAge;
/// YES: no Max-Age on the cookie, it dies with the browser (server-side data
/// still expires after maxAge). Default NO.
@property (nonatomic) BOOL expireOnClose;

@property (nonatomic, copy) NSString *cookieName;          // "kamo_session"
@property (nonatomic, copy) NSString *cookiePath;          // "/"
@property (nonatomic, copy, nullable) NSString *cookieDomain;
@property (nonatomic) BOOL cookieSecure;                   // production
@property (nonatomic, copy) NSString *cookieSameSite;      // "Lax"

@end

/// Loads ctx.session before the rest of the pipeline and saves it afterwards
/// (only when something changed). Also sets, for views:
///   ctx.locals[@"flashMessages"]  previous request's flash (NSDictionary)
///   ctx.locals[@"old"]            previous request's old input (NSDictionary)
///   ctx.locals[@"session"]        the KamoSession
///
/// Register it globally, before CSRF and auth:
///     [app use:[KamoSessionMiddleware middleware]];
@interface KamoSessionMiddleware : NSObject <KamoMiddleware>

/// Config from [KamoEnv sharedEnv]. Raises if the driver is unknown. The
/// APP_KEY is only needed to serve: without a valid one in production,
/// -[KamoApplication listenOnHost:port:error:] refuses to start the server.
+ (instancetype)middleware;
- (instancetype)initWithConfig:(KamoSessionConfig *)config NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, copy, readonly) KamoSessionConfig *config;
@property (nonatomic, strong, readonly) id<KamoSessionStore> store;
@property (nonatomic, strong, readonly) KamoEncrypter *encrypter;

@end

NS_ASSUME_NONNULL_END

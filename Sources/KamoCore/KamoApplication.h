#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoHTTP.h>
#import <KamoCore/KamoContext.h>
#import <KamoCore/KamoMiddleware.h>
#import <KamoCore/KamoRouter.h>
#import <KamoCore/KamoEnv.h>
#import <KamoCore/KamoTerminal.h>

NS_ASSUME_NONNULL_BEGIN

/// Renders named views. KamoView's KamoViewEngine implements it; set it on
/// app.viewRenderer. `name` is a path without extension ("posts/index").
@protocol KamoViewRenderer <NSObject>
- (nullable NSString *)renderView:(NSString *)name
                         withData:(NSDictionary<NSString *, id> *)data
                            error:(NSError **)error;
@end

/// Custom error rendering. Return YES if the response was written; NO to fall
/// back to the default error page / JSON.
typedef BOOL (^KamoErrorHandler)(KamoContext *ctx, NSInteger statusCode, id exceptionOrError);

/// A command run by `./app <name> [args...]` instead of starting the server
/// (KamoORM registers "migration:run" and friends). Returns an exit code.
typedef int (^KamoCommandHandler)(KamoApplication *app, NSArray<NSString *> *arguments);

/// The application: router, middleware pipeline, error handling, commands and
/// the HTTP server. A typical main.m:
///
///     int main(int argc, const char *argv[]) {
///         @autoreleasepool {
///             KamoApplication *app = [KamoApplication new];
///             registerRoutes(app.router);
///             return [app runWithArguments:NSProcessInfo.processInfo.arguments];
///         }
///     }
///
/// Request pipeline: global middleware -> routing -> route/group middleware ->
/// controller or handler -> return value sent. Exceptions anywhere become
/// error responses; the process never crashes because of one request.
@interface KamoApplication : NSObject

@property (nonatomic, strong, readonly) KamoRouter *router;
@property (nonatomic, strong, readonly) KamoEnv *env;
/// Project root (default: current directory). Views, public/ and the database
/// are resolved relative to it.
@property (nonatomic, copy) NSString *rootPath;
/// Development mode shows exception details in error pages (default: !production).
@property (nonatomic) BOOL debug;

@property (nonatomic, strong, nullable) id<KamoViewRenderer> viewRenderer;
/// Values available to every view (app name, helpers...). Fill it at boot:
/// it is read concurrently by requests and must not change while serving.
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString *, id> *viewGlobals;

@property (nonatomic, copy, nullable) KamoErrorHandler errorHandler;
/// X-Powered-By header sent with every response that does not set its own
/// (default "Kamo"); nil or empty sends none. Given to the server by
/// -listenOnHost:port:error:, so set it at boot.
@property (nonatomic, copy, nullable) NSString *poweredBy;

/// Output for commands (colors, badges, dotted rows, tasks, prompts):
/// +[KamoTerminal processTerminal] by default. Tests can swap it to capture
/// output. --ansi / --no-ansi on the command line apply to it.
@property (nonatomic, strong) KamoTerminal *terminal;

#pragma mark Middleware

/// Global middleware, run for every request (even unmatched ones), in order.
- (void)use:(id<KamoMiddleware>)middleware;
- (void)useBlock:(KamoMiddlewareBlock)block;
/// Named middleware usable in routes and groups: [route middleware:@[@"auth"]].
- (void)registerMiddleware:(id<KamoMiddleware>)middleware named:(NSString *)name;
- (nullable id<KamoMiddleware>)middlewareNamed:(NSString *)name;

/// Arbitrary shared services (database, mailer...), keyed by name.
- (void)setService:(nullable id)service forKey:(NSString *)key;
- (nullable id)serviceForKey:(NSString *)key;

#pragma mark Handling requests

/// Runs the full pipeline synchronously and returns the response. This is
/// what the server calls, and what tests call to avoid sockets.
- (KamoResponse *)handleRequest:(KamoRequest *)request;

/// Same, filling an existing response (what the KamoServer handler does).
/// Thread-safe: called concurrently for different requests.
- (void)handleRequest:(KamoRequest *)request response:(KamoResponse *)response;

#pragma mark Running

/// Starts the HTTP server in the background (non-blocking).
- (BOOL)listenOnHost:(NSString *)host port:(uint16_t)port error:(NSError **)error;
/// Stops the server; also makes a blocking `serve` (runWithArguments:) return.
- (void)stop;
@property (nonatomic, strong, readonly, nullable) KamoServer *server;

- (void)registerCommand:(NSString *)name
                summary:(NSString *)summary
                handler:(KamoCommandHandler)handler;

/// Entry point for main(). arguments[0] is the executable path.
///   (none) | serve [--host h] [--port p]   start the server and block
///   routes [-v] [--json]                   print the route table
///   help [--raw]                           list commands
///   <registered command> [args...]         run it and return its exit code
/// HOST and PORT default to the HOST/PORT env vars, then 0.0.0.0:3333.
/// An exception escaping a command or the server start prints
/// "error: <name>: <reason>" on stderr and returns 1.
- (int)runWithArguments:(NSArray<NSString *> *)arguments;

@end

/// Recommended main(): creates the application, runs `boot` (middleware,
/// routes, module setup) and then -runWithArguments:. An exception raised by
/// `boot` prints "error: <name>: <reason>" on stderr and returns 1. This
/// matters on GNUstep, where an uncaught exception aborts silently.
///
///     int main(int argc, const char *argv[]) {
///         return KamoApplicationMain(argc, argv, ^(KamoApplication *app) {
///             KamoRegisterMiddleware(app);
///             KamoRegisterRoutes(app.router);
///         });
///     }
int KamoApplicationMain(int argc, const char *_Nonnull argv[_Nullable], void (^_Nullable boot)(KamoApplication *app));

NS_ASSUME_NONNULL_END

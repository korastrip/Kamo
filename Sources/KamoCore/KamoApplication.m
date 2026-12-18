#import "KamoApplication.h"
#import "KamoController.h"
#import "KamoHTTPException.h"
#import "KamoLogger.h"

#include <signal.h>
#include <stdio.h>

static NSExceptionName const KamoControllerExceptionName = @"KamoControllerException";
static NSExceptionName const KamoMiddlewareExceptionName = @"KamoMiddlewareException";

static NSString *KamoEscapeHTML(NSString *string) {
    NSMutableString *out = [NSMutableString stringWithCapacity:string.length];
    for (NSUInteger i = 0; i < string.length; i++) {
        unichar c = [string characterAtIndex:i];
        switch (c) {
            case '&': [out appendString:@"&amp;"]; break;
            case '<': [out appendString:@"&lt;"]; break;
            case '>': [out appendString:@"&gt;"]; break;
            case '"': [out appendString:@"&quot;"]; break;
            case '\'': [out appendString:@"&#39;"]; break;
            default: [out appendFormat:@"%C", c]; break;
        }
    }
    return out;
}

@interface KamoCommand : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *summary;
@property (nonatomic, copy) KamoCommandHandler handler;
@end

@implementation KamoCommand
@end

static void KamoPrintException(id exception) {
    NSString *message;
    if ([exception isKindOfClass:[NSException class]]) {
        message = [NSString stringWithFormat:@"%@: %@", [exception name], [exception reason]];
    } else {
        message = [exception description];
    }
    fprintf(stderr, "error: %s\n", message.UTF8String ?: "unknown exception");
    fflush(stderr);
}

@implementation KamoApplication {
    NSLock *_lock;
    NSMutableArray<id<KamoMiddleware>> *_globalMiddleware;
    NSMutableDictionary<NSString *, id<KamoMiddleware>> *_namedMiddleware;
    NSMutableDictionary<NSString *, id> *_services;
    NSMutableDictionary<NSString *, KamoCommand *> *_commands;
    dispatch_semaphore_t _serveSemaphore;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSLock new];
        _router = [KamoRouter new];
        _env = [KamoEnv sharedEnv];
        _rootPath = [[NSFileManager defaultManager] currentDirectoryPath] ?: @".";
        _debug = [_env boolean:@"APP_DEBUG" default:!_env.production];
        _viewGlobals = [NSMutableDictionary dictionary];
        _globalMiddleware = [NSMutableArray array];
        _namedMiddleware = [NSMutableDictionary dictionary];
        _services = [NSMutableDictionary dictionary];
        _commands = [NSMutableDictionary dictionary];
    }
    return self;
}

#pragma mark Middleware and services

- (void)use:(id<KamoMiddleware>)middleware {
    if (middleware == nil) return;
    [_lock lock];
    [_globalMiddleware addObject:middleware];
    [_lock unlock];
}

- (void)useBlock:(KamoMiddlewareBlock)block {
    if (block) [self use:[KamoBlockMiddleware middlewareWithBlock:block]];
}

- (void)registerMiddleware:(id<KamoMiddleware>)middleware named:(NSString *)name {
    if (name.length == 0) return;
    [_lock lock];
    if (middleware) {
        _namedMiddleware[name] = middleware;
    } else {
        [_namedMiddleware removeObjectForKey:name];
    }
    [_lock unlock];
}

- (id<KamoMiddleware>)middlewareNamed:(NSString *)name {
    if (name == nil) return nil;
    [_lock lock];
    id<KamoMiddleware> middleware = _namedMiddleware[name];
    [_lock unlock];
    return middleware;
}

- (void)setService:(id)service forKey:(NSString *)key {
    if (key == nil) return;
    [_lock lock];
    if (service) {
        _services[key] = service;
    } else {
        [_services removeObjectForKey:key];
    }
    [_lock unlock];
}

- (id)serviceForKey:(NSString *)key {
    if (key == nil) return nil;
    [_lock lock];
    id service = _services[key];
    [_lock unlock];
    return service;
}

#pragma mark Request pipeline

- (KamoResponse *)handleRequest:(KamoRequest *)request {
    KamoResponse *response = [KamoResponse new];
    [self handleRequest:request response:response];
    return response;
}

- (void)handleRequest:(KamoRequest *)request response:(KamoResponse *)response {
    response.request = request;
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:self request:request response:response];

    [_lock lock];
    NSArray *global = [_globalMiddleware copy];
    [_lock unlock];

    @try {
        [self runChain:global index:0 context:ctx final:^{
            [self dispatchRoute:ctx];
        }];
    } @catch (id exception) {
        [self renderException:exception context:ctx];
    }

    @try {
        if (!response.hasContent) [response send:nil];
    } @catch (id exception) {
        [self renderException:exception context:ctx];
    }
}

/// Runs chain[index] with a `next` that runs the rest. Exceptions raised
/// further down are rendered inside `next`, so a middleware always gets
/// control back after next() with the error response already written
/// (sessions can still be committed, headers added, timings logged).
- (void)runChain:(NSArray *)chain
           index:(NSUInteger)index
         context:(KamoContext *)ctx
           final:(void (^)(void))final {
    if (index >= chain.count) {
        final();
        return;
    }
    id<KamoMiddleware> middleware = chain[index];
    __block BOOL called = NO;
    KamoNext next = ^{
        if (called) {
            KamoLogWarn(@"%@ called next() more than once; ignoring", NSStringFromClass([(id)middleware class]));
            return;
        }
        called = YES;
        @try {
            [self runChain:chain index:index + 1 context:ctx final:final];
        } @catch (id exception) {
            [self renderException:exception context:ctx];
        }
    };
    [middleware handle:ctx next:next];
}

- (void)dispatchRoute:(KamoContext *)ctx {
    KamoRequest *request = ctx.request;
    BOOL notAllowed = NO;
    KamoRouteMatch *match = [_router match:request.method path:request.path methodNotAllowed:&notAllowed];
    if (match == nil) {
        if (notAllowed) {
            NSArray *allowed = [_router allowedMethodsForPath:request.path];
            [ctx.response header:@"Allow" value:[allowed componentsJoinedByString:@", "]];
            @throw [KamoHTTPException exceptionWithStatus:405
                                                  message:[NSString stringWithFormat:@"Method %@ is not allowed for %@", request.method, request.path]];
        }
        @throw [KamoHTTPException exceptionWithStatus:404
                                              message:[NSString stringWithFormat:@"Cannot %@ %@", request.method, request.path]];
    }

    ctx.route = match.route;
    ctx.params = match.params;

    NSMutableArray *chain = [NSMutableArray array];
    for (id entry in match.route.middleware) {
        if ([entry isKindOfClass:[NSString class]]) {
            id<KamoMiddleware> named = [self middlewareNamed:entry];
            if (named == nil) {
                [NSException raise:KamoMiddlewareExceptionName
                            format:@"Unknown middleware \"%@\" on route %@ (register it with registerMiddleware:named:)",
                                   entry, match.route.pattern];
            }
            [chain addObject:named];
        } else if ([entry conformsToProtocol:@protocol(KamoMiddleware)] ||
                   [entry respondsToSelector:@selector(handle:next:)]) {
            [chain addObject:entry];
        } else {
            [NSException raise:KamoMiddlewareExceptionName
                        format:@"Invalid middleware %@ on route %@", entry, match.route.pattern];
        }
    }

    [self runChain:chain index:0 context:ctx final:^{
        id result = [self invokeRoute:match.route context:ctx];
        KamoResponse *response = ctx.response;
        if (result != nil && result != response && !response.hasContent) {
            [response send:result];
        }
    }];
}

- (id)invokeRoute:(KamoRoute *)route context:(KamoContext *)ctx {
    if (route.handler) return route.handler(ctx);

    NSArray *parts = [route.action componentsSeparatedByString:@"#"];
    NSString *className = parts.firstObject;
    NSString *actionName = parts.count > 1 ? parts[1] : @"";

    Class cls = NSClassFromString(className);
    if (cls == Nil) {
        [NSException raise:KamoControllerExceptionName
                    format:@"Controller class %@ not found (route %@ -> %@). Is it compiled and linked into the app?",
                           className, route.pattern, route.action];
    }
    SEL selector = NSSelectorFromString([actionName stringByAppendingString:@":"]);
    if (![cls instancesRespondToSelector:selector]) {
        [NSException raise:KamoControllerExceptionName
                    format:@"%@ does not implement -%@: (route %@ -> %@)", className, actionName, route.pattern, route.action];
    }

    id controller = [[cls alloc] init];
    if ([controller isKindOfClass:[KamoController class]]) {
        KamoController *base = controller;
        base.ctx = ctx;
        if (![base beforeAction:actionName context:ctx]) return nil;
    }

    // The action may return an object or nothing: call it with the right
    // signature, ARC would otherwise retain garbage from a void method.
    NSMethodSignature *signature = [controller methodSignatureForSelector:selector];
    const char *type = signature.methodReturnType;
    while (type && *type && strchr("rnNoORV", *type)) type++;
    IMP imp = [controller methodForSelector:selector];
    if (type && *type == '@') {
        id (*action)(id, SEL, id) = (id (*)(id, SEL, id))imp;
        return action(controller, selector, ctx);
    }
    if (type && *type == 'v') {
        void (*action)(id, SEL, id) = (void (*)(id, SEL, id))imp;
        action(controller, selector, ctx);
        return nil;
    }
    [NSException raise:KamoControllerExceptionName
                format:@"%@ -%@: must return an object (id) or void", className, actionName];
    return nil;
}

#pragma mark Errors

- (void)renderException:(id)exception context:(KamoContext *)ctx {
    KamoResponse *response = ctx.response;
    @try {
        if ([exception conformsToProtocol:@protocol(KamoSelfRenderingException)]) {
            [(id<KamoSelfRenderingException>)exception renderInContext:ctx];
            return;
        }

        NSInteger status = 500;
        BOOL httpException = [exception isKindOfClass:[KamoHTTPException class]];
        if (httpException) {
            status = [(KamoHTTPException *)exception statusCode];
            if (status < 100 || status > 599) status = 500;
        }
        if (!httpException) {
            NSString *name = [exception isKindOfClass:[NSException class]] ? [exception name] : NSStringFromClass([exception class]);
            NSString *reason = [exception isKindOfClass:[NSException class]] ? [exception reason] : [exception description];
            KamoLogError(@"%@ %@ -> 500 %@: %@", ctx.request.method, ctx.request.path, name, reason);
            if ([exception isKindOfClass:[NSException class]]) {
                KamoLogDebug(@"%@", [[exception callStackSymbols] componentsJoinedByString:@"\n"]);
            }
        }

        response.body = nil;
        response.filePath = nil;
        [response header:@"Location" value:nil];
        [response status:status];

        KamoErrorHandler handler = self.errorHandler;
        if (handler && handler(ctx, status, exception)) return;

        [self renderDefaultError:exception status:status context:ctx];
    } @catch (id nested) {
        // The error page itself failed: answer something minimal, never crash.
        KamoLogError(@"Error while rendering an error response: %@",
                     [nested isKindOfClass:[NSException class]] ? [nested reason] : nested);
        @try {
            response.filePath = nil;
            [response status:500];
            [response text:@"Internal Server Error"];
        } @catch (id ignored) {
        }
    }
}

- (void)renderDefaultError:(id)exception status:(NSInteger)status context:(KamoContext *)ctx {
    KamoRequest *request = ctx.request;
    KamoResponse *response = ctx.response;
    BOOL isNSException = [exception isKindOfClass:[NSException class]];
    BOOL httpException = [exception isKindOfClass:[KamoHTTPException class]];

    NSString *name = isNSException ? [exception name] : NSStringFromClass([exception class]);
    NSString *reason = isNSException ? [exception reason] : [exception description];
    // 500s can leak internals (SQL, paths): only show their reason in debug.
    NSString *message;
    if (httpException && (status != 500 || self.debug)) {
        message = reason.length ? reason : KamoHTTPReasonPhrase(status);
    } else if (self.debug) {
        message = reason.length ? reason : name;
    } else {
        message = KamoHTTPReasonPhrase(status);
    }
    BOOL showDetails = self.debug && !httpException;
    NSArray *stack = (showDetails && isNSException) ? [exception callStackSymbols] : nil;

    if (request.wantsJSON || request.wantsPlist) {
        NSMutableDictionary *error = [NSMutableDictionary dictionary];
        if (httpException) {
            NSDictionary *payload = [(KamoHTTPException *)exception payload];
            if (payload) [error addEntriesFromDictionary:payload];
        }
        error[@"status"] = @(status);
        error[@"message"] = message ?: @"";
        if (showDetails) {
            error[@"exception"] = name ?: @"";
            if (stack.count) error[@"stack"] = stack;
        }
        [response negotiate:@{@"error": error}];
        return;
    }

    NSString *title = [NSString stringWithFormat:@"%ld %@", (long)status, KamoHTTPReasonPhrase(status)];
    NSMutableString *html = [NSMutableString string];
    [html appendFormat:@"<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n"
                        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
                        "<title>%@</title>\n<style>\n"
                        "body{margin:0;font-family:system-ui,-apple-system,sans-serif;background:#f8fafc;color:#0f172a}\n"
                        "main{max-width:56rem;margin:0 auto;padding:4rem 1.5rem}\n"
                        "h1{margin:0 0 .5rem;font-size:2rem}\n"
                        "p{margin:0 0 1rem;color:#475569;font-size:1.1rem}\n"
                        ".exception{margin-top:2rem;padding:1rem 1.25rem;background:#fff;border:1px solid #e2e8f0;border-radius:.5rem}\n"
                        ".exception h2{margin:0 0 .5rem;font-size:1rem;color:#b91c1c}\n"
                        "pre{margin:0;overflow-x:auto;font-size:.8rem;line-height:1.5;color:#334155}\n"
                        "</style>\n</head>\n<body>\n<main>\n",
                       KamoEscapeHTML(title)];
    [html appendFormat:@"<h1>%@</h1>\n", KamoEscapeHTML(title)];
    if (message.length && ![message isEqualToString:KamoHTTPReasonPhrase(status)]) {
        [html appendFormat:@"<p>%@</p>\n", KamoEscapeHTML(message)];
    }
    if (showDetails) {
        [html appendFormat:@"<section class=\"exception\">\n<h2>%@</h2>\n<p>%@ %@</p>\n",
                           KamoEscapeHTML(name ?: @"Exception"), KamoEscapeHTML(request.method ?: @""),
                           KamoEscapeHTML(request.path ?: @"")];
        if (stack.count) {
            [html appendFormat:@"<pre>%@</pre>\n", KamoEscapeHTML([stack componentsJoinedByString:@"\n"])];
        }
        [html appendString:@"</section>\n"];
    }
    [html appendString:@"</main>\n</body>\n</html>\n"];
    [response html:html];
}

#pragma mark Server

- (BOOL)listenOnHost:(NSString *)host port:(uint16_t)port error:(NSError **)error {
    __weak KamoApplication *weakSelf = self;
    KamoServer *server = [[KamoServer alloc] initWithHandler:^(KamoRequest *request, KamoResponse *response) {
        KamoApplication *app = weakSelf;
        if (app == nil) {
            [response status:503];
            [response text:@"Service Unavailable"];
            return;
        }
        [app handleRequest:request response:response];
    }];
    if (![server startOnHost:host port:port error:error]) return NO;
    [_lock lock];
    _server = server;
    [_lock unlock];
    return YES;
}

- (void)stop {
    [_lock lock];
    KamoServer *server = _server;
    dispatch_semaphore_t semaphore = _serveSemaphore;
    [_lock unlock];
    [server stop];
    if (semaphore) dispatch_semaphore_signal(semaphore);
}

#pragma mark Commands

- (void)registerCommand:(NSString *)name summary:(NSString *)summary handler:(KamoCommandHandler)handler {
    if (name.length == 0 || handler == nil) return;
    KamoCommand *command = [KamoCommand new];
    command.name = name;
    command.summary = summary ?: @"";
    command.handler = handler;
    [_lock lock];
    _commands[name] = command;
    [_lock unlock];
}

- (int)runWithArguments:(NSArray<NSString *> *)arguments {
    @try {
        return [self dispatchArguments:arguments];
    } @catch (id exception) {
        KamoPrintException(exception);
        return 1;
    }
}

- (int)dispatchArguments:(NSArray<NSString *> *)arguments {
    NSArray *args = arguments.count > 1 ? [arguments subarrayWithRange:NSMakeRange(1, arguments.count - 1)] : @[];
    NSString *name = args.firstObject;

    if (name == nil || [name hasPrefix:@"--"]) return [self serveWithOptions:args];
    NSArray *rest = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];

    if ([name isEqualToString:@"serve"]) return [self serveWithOptions:rest];
    if ([name isEqualToString:@"routes"]) {
        printf("%s", [self routesTable].UTF8String);
        return 0;
    }
    if ([name isEqualToString:@"help"] || [name isEqualToString:@"-h"]) {
        printf("%s", [self helpText].UTF8String);
        return 0;
    }

    [_lock lock];
    KamoCommand *command = _commands[name];
    [_lock unlock];
    if (command) {
        return command.handler(self, rest);
    }

    fprintf(stderr, "Unknown command \"%s\".\n\n%s", name.UTF8String, [self helpText].UTF8String);
    return 1;
}

- (NSString *)helpText {
    NSMutableArray *rows = [NSMutableArray arrayWithArray:@[
        @[ @"serve [--host h] [--port p]", @"Start the HTTP server (default)" ],
        @[ @"routes", @"List registered routes" ],
        @[ @"help", @"Show this help" ],
    ]];
    [_lock lock];
    NSArray *names = [_commands.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *name in names) [rows addObject:@[ name, _commands[name].summary ]];
    [_lock unlock];

    NSUInteger width = 0;
    for (NSArray *row in rows) width = MAX(width, [row[0] length]);
    NSMutableString *text = [NSMutableString stringWithString:@"Usage: <app> <command> [arguments]\n\nCommands:\n"];
    for (NSArray *row in rows) {
        [text appendFormat:@"  %@  %@\n", [row[0] stringByPaddingToLength:width withString:@" " startingAtIndex:0], row[1]];
    }
    return text;
}

- (NSString *)routesTable {
    NSMutableArray *rows = [NSMutableArray arrayWithObject:@[ @"METHOD", @"PATTERN", @"NAME", @"HANDLER" ]];
    for (KamoRoute *route in _router.routes) {
        NSMutableArray *methods = [route.methods mutableCopy];
        if ([methods containsObject:@"GET"] && ![methods containsObject:@"HEAD"]) {
            [methods insertObject:@"HEAD" atIndex:[methods indexOfObject:@"GET"] + 1];
        }
        [rows addObject:@[ [methods componentsJoinedByString:@"|"], route.pattern, route.name ?: @"",
                           route.action ?: @"closure" ]];
    }
    NSUInteger widths[4] = {0, 0, 0, 0};
    for (NSArray *row in rows) {
        for (NSUInteger i = 0; i < 4; i++) widths[i] = MAX(widths[i], [row[i] length]);
    }
    NSMutableString *table = [NSMutableString string];
    for (NSArray *row in rows) {
        NSMutableString *line = [NSMutableString string];
        for (NSUInteger i = 0; i < 4; i++) {
            [line appendString:i < 3 ? [row[i] stringByPaddingToLength:widths[i] + 2 withString:@" " startingAtIndex:0]
                                     : row[i]];
        }
        [table appendFormat:@"%@\n", [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
    }
    return table;
}

- (int)serveWithOptions:(NSArray<NSString *> *)options {
    NSString *host = [_env get:@"HOST" default:@"0.0.0.0"];
    NSString *portString = [_env get:@"PORT" default:@"3333"];
    NSString *trusted = [_env get:@"TRUSTED_PROXIES"];
    if (trusted != nil) {
        NSMutableArray<NSString *> *proxies = [NSMutableArray array];
        for (NSString *entry in [trusted componentsSeparatedByString:@","]) {
            NSString *value = [entry stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (value.length > 0) [proxies addObject:value];
        }
        KamoRequest.trustedProxies = proxies;
    }

    for (NSUInteger i = 0; i < options.count; i++) {
        NSString *option = options[i];
        NSString *value = nil;
        NSString *key = option;
        NSRange eq = [option rangeOfString:@"="];
        if (eq.location != NSNotFound) {
            key = [option substringToIndex:eq.location];
            value = [option substringFromIndex:eq.location + 1];
        } else if (i + 1 < options.count) {
            value = options[i + 1];
        }
        if ([key isEqualToString:@"--host"] || [key isEqualToString:@"--port"]) {
            if (value == nil) {
                fprintf(stderr, "Missing value for %s\n", key.UTF8String);
                return 1;
            }
            if (eq.location == NSNotFound) i++;
            if ([key isEqualToString:@"--host"]) host = value; else portString = value;
        } else {
            fprintf(stderr, "Unknown option %s\n\n%s", option.UTF8String, [self helpText].UTF8String);
            return 1;
        }
    }

    NSScanner *scanner = [NSScanner scannerWithString:portString];
    int port = -1;
    if (![scanner scanInt:&port] || !scanner.isAtEnd || port < 0 || port > 65535) {
        fprintf(stderr, "Invalid port \"%s\"\n", portString.UTF8String);
        return 1;
    }

    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [_lock lock];
    _serveSemaphore = semaphore;
    [_lock unlock];

    NSError *error = nil;
    if (![self listenOnHost:host port:(uint16_t)port error:&error]) {
        fprintf(stderr, "Cannot start the server on %s:%d: %s\n", host.UTF8String, port,
                error.localizedDescription.UTF8String ?: "unknown error");
        [_lock lock];
        _serveSemaphore = nil;
        [_lock unlock];
        return 1;
    }
    KamoLogInfo(@"Server listening on http://%@:%u (%@%@)", host, (unsigned)self.server.port, _env.environment,
                self.debug ? @", debug" : @"");

    // Signals are delivered through dispatch sources, so shutdown runs as
    // normal code rather than inside an async signal handler.
    void (*previousInt)(int) = signal(SIGINT, SIG_IGN);
    void (*previousTerm)(int) = signal(SIGTERM, SIG_IGN);
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0);
    dispatch_source_t intSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGINT, 0, queue);
    dispatch_source_t termSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, queue);
    dispatch_block_t wake = ^{
        dispatch_semaphore_signal(semaphore);
    };
    dispatch_source_set_event_handler(intSource, wake);
    dispatch_source_set_event_handler(termSource, wake);
    dispatch_resume(intSource);
    dispatch_resume(termSource);

    dispatch_semaphore_wait(semaphore, DISPATCH_TIME_FOREVER);

    KamoLogInfo(@"Shutting down");
    dispatch_source_cancel(intSource);
    dispatch_source_cancel(termSource);
#if !OS_OBJECT_USE_OBJC
    // Without ObjC dispatch objects (GNUstep), ARC does not manage them.
    dispatch_release(intSource);
    dispatch_release(termSource);
#endif
    signal(SIGINT, previousInt == SIG_ERR ? SIG_DFL : previousInt);
    signal(SIGTERM, previousTerm == SIG_ERR ? SIG_DFL : previousTerm);
    [_lock lock];
    KamoServer *server = _server;
    _serveSemaphore = nil;
    [_lock unlock];
    [server stop];
    return 0;
}

@end

int KamoApplicationMain(int argc, const char *_Nonnull argv[_Nullable], void (^boot)(KamoApplication *app)) {
    @autoreleasepool {
        NSMutableArray *arguments = [NSMutableArray array];
        for (int i = 0; i < argc; i++) {
            NSString *argument = argv[i] ? [NSString stringWithUTF8String:argv[i]] : nil;
            if (argument) [arguments addObject:argument];
        }
        KamoApplication *app = nil;
        @try {
            app = [KamoApplication new];
            if (boot) boot(app);
        } @catch (id exception) {
            KamoPrintException(exception);
            return 1;
        }
        return [app runWithArguments:arguments];
    }
}

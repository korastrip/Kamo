#import "KamoApplication.h"
#import "KamoController.h"
#import "KamoHTTPException.h"
#import "KamoLogger.h"
#import <KamoHTTP/KamoHTTPInternal.h>

#include <signal.h>
#include <stdio.h>
#include <stdlib.h>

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
@property (nonatomic, copy, nullable) NSString *usage;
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
    // Immutable copies of the two above, published after each change and read
    // with an atomic load (no lock) by every request. Unretained: every
    // published copy stays in _middlewareSnapshots until the application goes
    // away, since a request may still be using it. Middleware is registered
    // at boot, so there are only a few.
    void *_globalMiddlewareSnapshot;
    void *_namedMiddlewareSnapshot;
    NSMutableArray *_middlewareSnapshots;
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
        _middlewareSnapshots = [NSMutableArray array];
        [self publishMiddleware];
        _services = [NSMutableDictionary dictionary];
        _commands = [NSMutableDictionary dictionary];
        _terminal = [KamoTerminal processTerminal];
        _poweredBy = @"Kamo";
        NSInteger maxBody = [_env integer:@"MAX_BODY_SIZE" default:10 * 1024 * 1024];
        NSInteger maxHeader = [_env integer:@"MAX_HEADER_SIZE" default:64 * 1024];
        NSInteger keepAlive = [_env integer:@"KEEP_ALIVE_TIMEOUT" default:5];
        NSInteger readTimeout = [_env integer:@"READ_TIMEOUT" default:30];
        _maxBodySize = maxBody > 0 ? (NSUInteger)maxBody : 10 * 1024 * 1024;
        _maxHeaderSize = maxHeader > 0 ? (NSUInteger)maxHeader : 64 * 1024;
        _keepAliveTimeout = keepAlive > 0 ? keepAlive : 5;
        _readTimeout = readTimeout > 0 ? readTimeout : 30;
    }
    return self;
}

#pragma mark Middleware and services

// Call with _lock held (or from -init).
- (void)publishMiddleware {
    NSArray *global = [_globalMiddleware copy];
    NSDictionary *named = [_namedMiddleware copy];
    [_middlewareSnapshots addObject:global];
    [_middlewareSnapshots addObject:named];
    __atomic_store_n(&_globalMiddlewareSnapshot, (__bridge void *)global, __ATOMIC_RELEASE);
    __atomic_store_n(&_namedMiddlewareSnapshot, (__bridge void *)named, __ATOMIC_RELEASE);
}

- (void)use:(id<KamoMiddleware>)middleware {
    if (middleware == nil) return;
    [_lock lock];
    [_globalMiddleware addObject:middleware];
    [self publishMiddleware];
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
    [self publishMiddleware];
    [_lock unlock];
}

- (id<KamoMiddleware>)middlewareNamed:(NSString *)name {
    if (name == nil) return nil;
    __unsafe_unretained NSDictionary *named =
        (__bridge NSDictionary *)__atomic_load_n(&_namedMiddlewareSnapshot, __ATOMIC_ACQUIRE);
    return named[name];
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
    if (response.request != request) response.request = request;
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:self request:request response:response];

    __unsafe_unretained NSArray *global =
        (__bridge NSArray *)__atomic_load_n(&_globalMiddlewareSnapshot, __ATOMIC_ACQUIRE);

    @try {
        [self runChain:global index:0 context:ctx final:KAMO_HEAP_BLOCK(^{
            [self dispatchRoute:ctx];
        })];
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
    // A stack block on Apple platforms: it is only copied to the heap if the
    // middleware keeps it. A heap block per step costs a malloc, and its release
    // takes the runtime's global associated-objects lock there.
    [middleware handle:ctx next:KAMO_HEAP_BLOCK(^{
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
    })];
}

- (void)dispatchRoute:(KamoContext *)ctx {
    KamoRequest *request = ctx.request;
    BOOL notAllowed = NO;
    KamoRouteMatch *match = [_router match:request.method rawPath:request.rawPath methodNotAllowed:&notAllowed];
    if (match == nil) {
        if (notAllowed) {
            NSArray *allowed = [_router allowedMethodsForRawPath:request.rawPath];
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
        } else if (KamoConformsToProtocol(entry, @protocol(KamoMiddleware)) ||
                   [entry respondsToSelector:@selector(handle:next:)]) {
            [chain addObject:entry];
        } else {
            [NSException raise:KamoMiddlewareExceptionName
                        format:@"Invalid middleware %@ on route %@", entry, match.route.pattern];
        }
    }

    [self runChain:chain index:0 context:ctx final:KAMO_HEAP_BLOCK(^{
        id result = [self invokeRoute:match.route context:ctx];
        KamoResponse *response = ctx.response;
        if (result != nil && result != response && !response.hasContent) {
            [response send:result];
        }
    })];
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
        if (KamoConformsToProtocol(exception, @protocol(KamoSelfRenderingException))) {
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
            KamoLogError(@"%@ %@ -> 500 %@: %@", KamoLogEscape(ctx.request.method),
                         KamoLogEscape(ctx.request.rawPath), name, reason);
            if ([exception isKindOfClass:[NSException class]]) {
                KamoLogDebug(@"%@", [[exception callStackSymbols] componentsJoinedByString:@"\n"]);
            }
        } else if (status >= 500) {
            // A 5xx abort is a server fault too (a template error in production...).
            KamoLogError(@"%@ %@ -> %ld %@", KamoLogEscape(ctx.request.method), KamoLogEscape(ctx.request.rawPath), (long)status,
                         [(KamoHTTPException *)exception reason] ?: KamoHTTPReasonPhrase(status));
        }

        response.body = nil;
        response.filePath = nil;
        [response header:@"Location" value:nil];
        [response status:status];
        if (httpException) {
            NSDictionary<NSString *, NSString *> *headers = [(KamoHTTPException *)exception headers];
            for (NSString *name in headers) [response header:name value:headers[name]];
        }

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

// Global, named and route middleware objects, each once.
- (NSArray<id<KamoMiddleware>> *)allMiddleware {
    NSMutableArray *all = [NSMutableArray array];
    [_lock lock];
    [all addObjectsFromArray:_globalMiddleware];
    [all addObjectsFromArray:_namedMiddleware.allValues];
    [_lock unlock];
    for (KamoRoute *route in _router.routes) {
        for (id entry in route.middleware) {
            if (![entry isKindOfClass:[NSString class]]) [all addObject:entry];
        }
    }
    NSMutableArray *unique = [NSMutableArray array];
    for (id middleware in all) {
        if ([unique indexOfObjectIdenticalTo:middleware] == NSNotFound) [unique addObject:middleware];
    }
    return unique;
}

- (BOOL)prepareMiddlewareToServe:(NSError **)error {
    for (id middleware in [self allMiddleware]) {
        if (![middleware respondsToSelector:@selector(prepareToServe:error:)]) continue;
        NSError *failure = nil;
        BOOL ready = NO;
        @try {
            ready = [middleware prepareToServe:self error:&failure];
        } @catch (id exception) {
            NSString *reason = [exception isKindOfClass:[NSException class]] ? [exception reason] : [exception description];
            failure = [NSError errorWithDomain:@"KamoApplicationErrorDomain" code:1
                                      userInfo:@{NSLocalizedDescriptionKey: reason ?: @"middleware failed to start"}];
        }
        if (!ready) {
            if (error) {
                *error = failure ?: [NSError errorWithDomain:@"KamoApplicationErrorDomain" code:1
                                                    userInfo:@{NSLocalizedDescriptionKey:
                                                                   [NSString stringWithFormat:@"%@ cannot start",
                                                                    NSStringFromClass([middleware class])]}];
            }
            return NO;
        }
    }
    return YES;
}

- (BOOL)listenOnHost:(NSString *)host port:(uint16_t)port error:(NSError **)error {
    if (![self prepareMiddlewareToServe:error]) return NO;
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
    server.poweredBy = self.poweredBy;
    server.maxBodySize = self.maxBodySize;
    server.maxHeaderSize = self.maxHeaderSize;
    server.keepAliveTimeout = self.keepAliveTimeout;
    server.readTimeout = self.readTimeout;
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
    [self registerCommand:name summary:summary usage:nil handler:handler];
}

- (void)registerCommand:(NSString *)name summary:(NSString *)summary usage:(NSString *)usage
                handler:(KamoCommandHandler)handler {
    if (name.length == 0 || handler == nil) return;
    KamoCommand *command = [KamoCommand new];
    command.name = name;
    command.summary = summary ?: @"";
    command.usage = usage;
    command.handler = handler;
    [_lock lock];
    _commands[name] = command;
    [_lock unlock];
}

- (int)runWithArguments:(NSArray<NSString *> *)arguments {
    @try {
        if (arguments.count > 1) {
            NSArray *rest = [self.terminal applyColorOptions:[arguments subarrayWithRange:NSMakeRange(1, arguments.count - 1)]];
            arguments = [@[arguments[0]] arrayByAddingObjectsFromArray:rest];
        }
        return [self dispatchArguments:arguments];
    } @catch (id exception) {
        KamoPrintException(exception);
        return 1;
    }
}

static BOOL KamoWantsHelp(NSArray<NSString *> *arguments) {
    for (NSString *argument in arguments) {
        if ([argument isEqualToString:@"--"]) return NO;
        if ([argument isEqualToString:@"-h"] || [argument isEqualToString:@"--help"]) return YES;
    }
    return NO;
}

// "<command> --help": what the command does and how to call it.
- (void)printHelpForCommand:(NSString *)name summary:(NSString *)summary usage:(NSString *)usage program:(NSString *)program {
    KamoTerminal *t = self.terminal;
    NSMutableString *help = [NSMutableString string];
    [help appendFormat:@"%@\n  %@\n\n", [t yellow:@"Description:"], summary.length ? summary : name];
    [help appendFormat:@"%@\n  %@ %@%@%@\n", [t yellow:@"Usage:"], program, name, usage.length ? @" " : @"", usage];
    [t write:help];
}

// Built-in commands: summary and usage for `<command> --help`.
static NSDictionary<NSString *, NSArray<NSString *> *> *KamoBuiltinCommandHelp(void) {
    return @{
        @"serve": @[@"Start the HTTP server (the default command)", @"[--host <h>] [--port <p>]"],
        @"routes": @[@"List the registered routes (-v: with their middleware)", @"[-v|--verbose] [--json]"],
        @"help": @[@"List the commands, or show one command's help", @"[<command>] [--raw]"],
    };
}

// Prints `name`'s help. NO if there is no such command.
- (BOOL)printHelpForCommandNamed:(NSString *)name invocation:(NSString *)invocation {
    NSArray<NSString *> *builtin = KamoBuiltinCommandHelp()[name];
    if (builtin) {
        [self printHelpForCommand:name summary:builtin[0] usage:builtin[1] program:invocation];
        return YES;
    }
    [_lock lock];
    KamoCommand *command = _commands[name];
    [_lock unlock];
    if (command == nil) return NO;
    [self printHelpForCommand:name summary:command.summary
                        usage:command.usage ?: @"[arguments...]" program:invocation];
    return YES;
}

- (int)reportUnknownCommand:(NSString *)name invocation:(NSString *)invocation underKamo:(BOOL)underKamo {
    [_lock lock];
    NSArray *names = [_commands.allKeys arrayByAddingObjectsFromArray:@[@"serve", @"routes", @"help"]];
    [_lock unlock];
    NSArray<NSString *> *suggestions = KamoTerminalSuggestions(name, names);
    NSMutableString *message = [NSMutableString stringWithFormat:@"Command \"%@\" is not defined.", name];
    if (suggestions.count == 1) {
        [message appendFormat:@" Did you mean \"%@\"?", suggestions[0]];
    } else if (suggestions.count > 1) {
        [message appendString:@" Did you mean one of these?\n"];
        for (NSString *suggestion in suggestions) [message appendFormat:@"\n%@ %@", self.terminal.unicode ? @"⇂" : @"-", suggestion];
    } else {
        [message appendFormat:@" Run `%@` to see every command.",
                              underKamo ? @"kamo list" : [invocation stringByAppendingString:@" help"]];
    }
    [self.terminal error:message];
    return 2;
}

- (int)dispatchArguments:(NSArray<NSString *> *)arguments {
    NSArray *args = arguments.count > 1 ? [arguments subarrayWithRange:NSMakeRange(1, arguments.count - 1)] : @[];
    NSString *name = args.firstObject;
    // Run by kamo (forwarded commands): point to kamo's commands, not the binary.
    // Otherwise show the program as it was started (./build/debug/app...).
    BOOL underKamo = getenv("KAMO_CLI") != NULL;
    NSString *invocation = underKamo ? @"kamo" : (arguments.firstObject.length ? arguments.firstObject : @"./app");

    if ([name isEqualToString:@"--help"]) name = @"help";
    if (name == nil || [name hasPrefix:@"--"]) return [self serveWithOptions:args];
    NSArray *rest = [args subarrayWithRange:NSMakeRange(1, args.count - 1)];

    if ([name isEqualToString:@"serve"]) {
        if (KamoWantsHelp(rest)) {
            [self printHelpForCommandNamed:name invocation:invocation];
            return 0;
        }
        return [self serveWithOptions:rest];
    }
    if ([name isEqualToString:@"routes"]) {
        if (KamoWantsHelp(rest)) {
            [self printHelpForCommandNamed:name invocation:invocation];
            return 0;
        }
        return [self printRoutes:rest];
    }
    if ([name isEqualToString:@"help"] || [name isEqualToString:@"-h"] || [name isEqualToString:@"list"]) {
        NSString *topic = nil;
        for (NSString *argument in rest) {
            if (![argument hasPrefix:@"-"]) {
                topic = argument;
                break;
            }
        }
        if (topic) {
            if ([self printHelpForCommandNamed:topic invocation:invocation]) return 0;
            return [self reportUnknownCommand:topic invocation:invocation underKamo:underKamo];
        }
        [self printHelp:invocation raw:[rest containsObject:@"--raw"]];
        return 0;
    }

    [_lock lock];
    KamoCommand *command = _commands[name];
    [_lock unlock];
    if (command) {
        if (KamoWantsHelp(rest)) {
            [self printHelpForCommandNamed:name invocation:invocation];
            return 0;
        }
        return command.handler(self, rest);
    }
    return [self reportUnknownCommand:name invocation:invocation underKamo:underKamo];
}

static NSString *KamoCommandNamespace(NSString *name) {
    NSRange colon = [name rangeOfString:@":"];
    return colon.location == NSNotFound ? @"" : [name substringToIndex:colon.location];
}

// Artisan-style: commands without a namespace first, then one block per
// namespace. --raw prints "name<TAB>summary" for the registered commands
// only (what `kamo list` reads).
- (void)printHelp:(NSString *)invocation raw:(BOOL)raw {
    KamoTerminal *t = self.terminal;
    NSMutableDictionary<NSString *, NSString *> *summaries = [NSMutableDictionary dictionary];
    [_lock lock];
    for (NSString *name in _commands) summaries[name] = _commands[name].summary;
    [_lock unlock];
    if (raw) {
        for (NSString *name in [summaries.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            t.output([NSString stringWithFormat:@"%@\t%@\n", name, summaries[name]]);
        }
        return;
    }
    summaries[@"serve"] = @"Start the HTTP server (default) [--host h] [--port p]";
    summaries[@"routes"] = @"List the registered routes [-v] [--json]";
    summaries[@"help"] = @"Show this help, or a command's help [<command>]";

    NSArray<NSString *> *names = [summaries.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSUInteger width = 0;
    for (NSString *name in names) width = MAX(width, name.length);
    NSMutableArray<NSString *> *namespaces = [NSMutableArray arrayWithObject:@""];
    for (NSString *name in names) {
        if (![namespaces containsObject:KamoCommandNamespace(name)]) [namespaces addObject:KamoCommandNamespace(name)];
    }
    NSMutableString *help = [NSMutableString string];
    [help appendFormat:@"%@\n  %@ <command> [arguments]\n\n%@\n", [t yellow:@"Usage:"], invocation, [t yellow:@"Available commands:"]];
    for (NSString *ns in namespaces) {
        if (ns.length) [help appendFormat:@" %@\n", [t yellow:ns]];
        for (NSString *name in names) {
            if (![KamoCommandNamespace(name) isEqualToString:ns]) continue;
            NSString *padded = [name stringByPaddingToLength:width withString:@" " startingAtIndex:0];
            [help appendFormat:@"  %@  %@\n", [t green:padded], summaries[name]];
        }
    }
    [t write:help];
}

static NSString *KamoMiddlewareName(id middleware) {
    return [middleware isKindOfClass:[NSString class]] ? middleware : NSStringFromClass([middleware class]);
}

- (NSString *)styledMethod:(NSString *)method {
    KamoTerminal *t = self.terminal;
    if ([method isEqualToString:@"GET"]) return [t blue:method];
    if ([method isEqualToString:@"HEAD"]) return [t gray:method];
    if ([method isEqualToString:@"DELETE"]) return [t red:method];
    if ([@[@"POST", @"PUT", @"PATCH"] containsObject:method]) return [t yellow:method];
    return [t gray:method];
}

// Laravel route:list style:
//   GET|HEAD   /posts/:id ................ posts.show › PostsController#show
- (int)printRoutes:(NSArray<NSString *> *)arguments {
    KamoTerminal *t = self.terminal;
    BOOL verbose = [arguments containsObject:@"-v"] || [arguments containsObject:@"--verbose"]
        || t.verbosity >= KamoVerbosityVerbose;
    NSMutableArray<NSDictionary *> *routes = [NSMutableArray array];
    for (KamoRoute *route in _router.routes) {
        NSMutableArray *methods = [route.methods mutableCopy];
        if ([methods containsObject:@"GET"] && ![methods containsObject:@"HEAD"]) {
            [methods insertObject:@"HEAD" atIndex:[methods indexOfObject:@"GET"] + 1];
        }
        NSMutableArray *middleware = [NSMutableArray array];
        for (id item in route.middleware) [middleware addObject:KamoMiddlewareName(item)];
        [routes addObject:@{@"methods": methods, @"pattern": route.pattern, @"name": route.name ?: [NSNull null],
                            @"action": route.action ?: [NSNull null], @"middleware": middleware}];
    }

    if ([arguments containsObject:@"--json"]) {
        t.output(KamoTerminalJSON(routes));
        return 0;
    }
    if (!routes.count) {
        [t info:@"Your application doesn't have any routes."];
        return 0;
    }

    NSUInteger methodWidth = 0;
    for (NSDictionary *route in routes) methodWidth = MAX(methodWidth, [[route[@"methods"] componentsJoinedByString:@"|"] length]);
    NSRegularExpression *parameter = [NSRegularExpression regularExpressionWithPattern:@"[:*][A-Za-z0-9_]*" options:0 error:NULL];

    [t newLine];
    for (NSDictionary *route in routes) {
        NSMutableArray *styled = [NSMutableArray array];
        for (NSString *method in route[@"methods"]) [styled addObject:[self styledMethod:method]];
        NSString *methods = [styled componentsJoinedByString:[t gray:@"|"]];
        NSUInteger plainLength = [[route[@"methods"] componentsJoinedByString:@"|"] length];
        methods = [methods stringByPaddingToLength:methods.length + (methodWidth - plainLength) withString:@" " startingAtIndex:0];

        NSString *pattern = route[@"pattern"];
        NSMutableString *styledPattern = [NSMutableString string];
        __block NSUInteger last = 0;
        [parameter enumerateMatchesInString:pattern options:0 range:NSMakeRange(0, pattern.length)
                                 usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
            [styledPattern appendString:[pattern substringWithRange:NSMakeRange(last, match.range.location - last)]];
            [styledPattern appendString:[t yellow:[pattern substringWithRange:match.range]]];
            last = NSMaxRange(match.range);
        }];
        [styledPattern appendString:[pattern substringFromIndex:last]];

        NSString *name = route[@"name"] == [NSNull null] ? nil : route[@"name"];
        NSString *action = route[@"action"] == [NSNull null] ? nil : route[@"action"];
        NSString *detail = name && action ? [NSString stringWithFormat:@"%@ %@ %@", name, [t gray:t.unicode ? @"›" : @">"], action]
                         : (name ?: action ?: @"");
        [t row:[NSString stringWithFormat:@"%@   %@", methods, styledPattern] detail:detail];
        if (verbose) {
            NSString *pad = [@"" stringByPaddingToLength:methodWidth + 5 withString:@" " startingAtIndex:0];
            for (NSString *item in route[@"middleware"]) {
                [t line:[NSString stringWithFormat:@"%@%@ %@", pad, [t gray:t.unicode ? @"⇂" : @"-"], [t gray:item]]];
            }
        }
    }
    NSString *footer = [NSString stringWithFormat:@"Showing [%lu] routes", (unsigned long)routes.count];
    NSInteger indent = (NSInteger)t.width - 2 - (NSInteger)footer.length;
    [t newLine];
    [t line:[[@"" stringByPaddingToLength:(NSUInteger)MAX(indent, 2) withString:@" " startingAtIndex:0]
             stringByAppendingString:[t style:footer codes:@"1;34"]]];
    [t newLine];
    return 0;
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
                [self.terminal error:[NSString stringWithFormat:@"Missing value for %@.", key]];
                return 1;
            }
            if (eq.location == NSNotFound) i++;
            if ([key isEqualToString:@"--host"]) host = value; else portString = value;
        } else {
            [self.terminal error:[NSString stringWithFormat:@"Unknown option %@. Usage: serve [--host h] [--port p]", option]];
            return 1;
        }
    }

    NSScanner *scanner = [NSScanner scannerWithString:portString];
    int port = -1;
    if (![scanner scanInt:&port] || !scanner.isAtEnd || port < 0 || port > 65535) {
        [self.terminal error:[NSString stringWithFormat:@"Invalid port \"%@\".", portString]];
        return 1;
    }

    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    [_lock lock];
    _serveSemaphore = semaphore;
    [_lock unlock];

    NSError *error = nil;
    if (![self listenOnHost:host port:(uint16_t)port error:&error]) {
        [self.terminal error:[NSString stringWithFormat:@"Cannot start the server on %@:%d: %@", host, port,
                              error.localizedDescription ?: @"unknown error"]];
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

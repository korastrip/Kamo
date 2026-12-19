# KamoCore

`#import <KamoCore/KamoCore.h>` · link `Kamo::KamoCore` (depends on KamoHTTP).

Application, router, controllers, middleware pipeline, request context,
HTTP errors, `.env` and logging.

## Application

```objc
int main(int argc, const char *argv[]) {
    return KamoApplicationMain(argc, argv, ^(KamoApplication *app) {
        KamoRegisterMiddleware(app);       // start/kernel.m
        KamoRegisterRoutes(app.router);    // start/routes.m
    });
}
```

| API | Notes |
|-----|-------|
| `app.router` | The `KamoRouter`. Configure at boot, read concurrently afterwards. |
| `app.env` | `[KamoEnv sharedEnv]` (`.env` in the current directory). |
| `app.rootPath` | Default: current directory. `public/`, views and the database are relative to it. |
| `app.debug` | `APP_DEBUG`, else `YES` unless `KAMO_ENV=production`. Controls error details. |
| `app.viewRenderer` | `id<KamoViewRenderer>` (set by KamoView). |
| `app.viewGlobals` | Data merged into every view. Fill at boot only. |
| `app.errorHandler` | `BOOL (^)(ctx, status, exception)`: return YES if you wrote the response. |
| `app.maxBodySize` / `app.maxHeaderSize` / `app.keepAliveTimeout` / `app.readTimeout` | Server limits handed to KamoServer by `listenOnHost:`. Defaults from `MAX_BODY_SIZE` (10 MiB), `MAX_HEADER_SIZE` (64 KiB), `KEEP_ALIVE_TIMEOUT` (5 s), `READ_TIMEOUT` (30 s). Set at boot. |
| `app.poweredBy` | `X-Powered-By` value sent with every response (default `"Kamo"`); `nil` or `@""` sends none. Set at boot: `listenOnHost:` hands it to the server. A response can set its own `X-Powered-By` header. |
| `setService:forKey:` / `serviceForKey:` | Thread-safe registry for shared services. |
| `handleRequest:` / `handleRequest:response:` | Full pipeline, synchronous. Tests call it directly. Sets `response.request`. |
| `listenOnHost:port:error:` / `stop` / `server` | Non-blocking server (KamoServer). First calls `prepareToServe:error:` on every middleware that implements it (KamoMiddleware, optional); a NO is returned as is and nothing starts, so `serve` prints `Cannot start the server on host:port: <reason>` and exits 1 (KamoSessionMiddleware without `APP_KEY` in production). |
| `registerCommand:summary:handler:` | `./app <name> args...`; handler gets the args after the name, returns the exit code. |
| `registerCommand:summary:usage:handler:` | Same, with the arguments its help shows (`@"[--seed] [--force]"`, `@""` for none; `nil` shows `[arguments...]`). |
| `app.terminal` | `KamoTerminal` for command output (default `+processTerminal`); swap it in tests to capture output. |
| `runWithArguments:` | See commands below. |

### Commands

```
./app                              serve on HOST:PORT (env, default 0.0.0.0:3333)
./app serve [--host h] [--port p]  same (--host=h / --port=p work too)
./app routes [-v] [--json]         route list (Laravel route:list style)
./app help [--raw]                 built-ins + registered commands, by namespace
./app help <command>               that command's help (= ./app <command> --help)
./app <registered> [args...]       runs it; exit code returned (exception -> 1)
./app <command> --help             that command's description and usage
```

`-h` or `--help` among a command's arguments (before `--`) prints
`Description:` (its summary) and `Usage:` (`./app routes [-v|--verbose]
[--json]`, `./app serve [--host <h>] [--port <p>]`, `./app <registered>
<its usage>`) and returns 0 without running it. The program name is the one
it was started with (`./build/debug/app`, `./app`...). Run by `kamo`
(environment `KAMO_CLI=1`), the usage line says `kamo <command>`.
`./app --help` is `./app help`.

`--ansi` / `--no-ansi` anywhere in the arguments (before `--`) set
`app.terminal.colors` and are removed before the command sees its arguments.

`routes` prints one row per route, in registration order (matching does not
depend on it: see Priority below, so `GET /posts/create` from `resource:`
wins over `/posts/:id` either way): methods (GET blue, HEAD gray, POST/PUT/PATCH
yellow, DELETE red, GET implies HEAD), the pattern with `:params` in yellow,
dotted leaders, then `name › Controller#action` (or whichever exists), and a
right-aligned `Showing [N] routes`. `-v` lists each route's middleware under
it. `--json` prints `[{"action", "methods", "middleware", "name", "pattern"}]`
(`null` for a missing name/action; keys sorted, 2-space indent, slashes not
escaped: `"/posts/:id"`). No routes: an INFO line.

`help --raw` prints `name<TAB>summary` per registered command (what `kamo
list` reads); `help` (also `list`, `-h`) prints usage and every command,
those without a namespace first.

`serve` blocks until SIGINT/SIGTERM (handled with dispatch sources) or
`[app stop]`, then stops the server and returns 0. Unknown command:
`ERROR  Command "x" is not defined.` with suggestions (`Did you mean
"routes"?`, or a `⇂` list) or, without any, ``Run `./app help` to see every
command.`` (``Run `kamo list` ...`` when run by kamo, `KAMO_CLI=1`) on stderr,
exit 2 (a usage error, as in the CLI). Bad serve options print an ERROR and
return 1.

## KamoTerminal

`#import <KamoCore/KamoTerminal.h>` (Foundation only; the `kamo` CLI compiles
the same file). Output for commands, shared look with the CLI:

| API | |
|---|---|
| `+processTerminal` | stdout/stderr; colors on a TTY unless `NO_COLOR`/`TERM=dumb`, `FORCE_COLOR` forces; interactive when stdin+stdout are TTYs; animated on a TTY; width from the TTY / `COLUMNS` / 80 (max 150); `KAMO_VERBOSITY` and `KAMO_NO_INTERACTION` (set by `kamo`) apply. |
| `+terminalWithOutput:error:` | Writes to blocks: no colors, not interactive (tests). |
| `colors`, `interactive`, `animated`, `unicode`, `width`, `verbosity`, `keyReader` | Settings. `verbosity` Quiet (-1, also non-interactive) to VeryVerbose (2). |
| `applyColorOptions:` / `applyGlobalOptions:` | Apply and remove `--ansi`/`--no-ansi` (+ `-q`, `-n`, `-v`/`-vv`/`--verbose`). |
| `style:codes:`, `bold:`, `dim:`, `red:`, `green:`, `yellow:`, `blue:`, `magenta:`, `cyan:`, `gray:` | SGR when colors are on. |
| `write:`, `line:`, `newLine`, `verboseLine:`, `errorLine:` | stdout (nothing when quiet) / stderr. |
| `info:`, `success:`, `warn:`, `error:` | `  INFO  message` badges (INFO, DONE on stdout; WARN, ERROR on stderr), one blank line around. |
| `action:path:result:reason:` | `  DONE:    create app/Models/Post.h` / `SKIPPED:` / `ERROR:`. |
| `row:detail:`, `rowString:detail:`, `section:detail:` | `  left ......... right` across the width. |
| `table:rows:`, `sticker:title:` | Boxed table; rounded box with a title. |
| `beginTask:` / `task:run:` | Task row `  title ..... 12ms DONE` (FAIL, SKIPPED); spinner meanwhile when animated. `KamoTerminalTask`: `detail`, `update:`, `finish:`, `discard`. |
| `text:placeholder:defaultValue:hint:validate:`, `select:options:defaultIndex:`, `confirm:defaultValue:hint:` | Prompts. Not interactive: return the default. Cancelled (Ctrl-C): nil / -1. |
| `KamoKey +keysFromString:` | Decodes keys ("\r" Enter, "\033[B" Down, "\003" Cancel): set `keyReader` to script prompts in tests. |
| `KamoTerminalSuggestions(name, candidates)` | Up to 5 close names ("did you mean"); for a namespace (`make`, `make:`), every command in it. |
| `KamoTerminalVisibleLength`, `KamoTerminalStripStyles`, `KamoTerminalFormatDuration` | Helpers. |
| `KamoTerminalJSON(object)` | Pretty JSON with sorted keys and unescaped slashes, identical on macOS and Linux (`routes --json`, `kamo about --json`). |

An exception escaping `runWithArguments:` (a command, the server start)
prints `error: <name>: <reason>` on stderr and returns 1.

Boot code that runs before `runWithArguments:` (kernel.m, routes.m, module
setup) should go through `KamoApplicationMain`. On GNUstep an uncaught
exception aborts silently (SIGTRAP/SIGABRT, no message, and no uncaught
exception handler is called), so:

```objc
int main(int argc, const char *argv[]) {
    return KamoApplicationMain(argc, argv, ^(KamoApplication *app) {
        KamoRegisterMiddleware(app);
        KamoRegisterRoutes(app.router);
    });
}
```

An exception raised in the boot block prints `error: <name>: <reason>` and
exits 1.

## Request lifecycle

```
global middleware (app use:/useBlock:, in order)      runs for every request
  -> router match                                      404, or 405 + Allow header
  -> group middleware (outermost first) -> route middleware
  -> handler block or controller action
  -> return value -> [response send:]
  -> response still empty -> [response send:nil] (204 if status is 200)
```

Exceptions are caught **inside each `next()`**: when a handler or a middleware
raises, the error response is written into the same `KamoResponse` and `next()`
returns normally. Middleware can therefore always run code after `next()`
(commit a session, add headers, log). Headers and cookies already set are kept;
only the body, file and `Location` header are reset.

Error rendering order:

1. object conforming to `KamoSelfRenderingException` -> `[e renderInContext:ctx]`,
   nothing else touches the response.
2. `KamoHTTPException` -> status from the exception, plus its `headers` set on
   the response (`Retry-After`...); a 5xx one is logged with `KamoLogError`
   (`GET /path -> 500 <message>`).
3. anything else (any `NSException` or thrown object) -> 500, logged with `KamoLogError`.

Then `app.errorHandler` (if it returns YES, done), else the default:

- `request.wantsJSON` (or plist) -> `{"error": {"status": 404, "message": "..."}}`,
  plus the exception's `payload` keys merged into `"error"`. In debug, 500s add
  `"exception"` and `"stack"`.
- otherwise a small HTML page (`<h1>404 Not Found</h1>` + escaped message). In
  debug, 500s show exception name, reason and call stack.
- 500 messages are only shown in debug (`"Internal Server Error"` otherwise);
  other statuses always show their message.

## Routing

```objc
[router get:@"/" handler:^id(KamoContext *ctx) { return @"<h1>Hello</h1>"; }];
[[router get:@"/posts/:id" action:@"PostsController#show"] as:@"posts.show"];
[[router get:@"/users/:id" action:@"UsersController#show"] where:@"id" matches:@"[0-9]+"];
[router get:@"/docs/:page?" handler:...];          // optional, last segment only
[router get:@"/files/*" handler:...];              // ctx.params[@"*"] = "a/b/c.txt"
[router any:@"/hook" handler:...];                 // GET POST PUT PATCH DELETE OPTIONS
[router route:@"/x" methods:@[@"GET", @"POST"] handler:...];

[[[[router group:^{
    [router get:@"/dashboard" action:@"AdminController#dashboard"];
    [router resource:@"posts" controller:@"Admin_PostsController"];
}] prefix:@"/admin"] as:@"admin"] middleware:@[@"auth"]];

[[[router resource:@"photos" controller:@"PhotosController"] apiOnly] middleware:@[@"auth"]];
[[router resource:@"tags" controller:@"TagsController"] only:@[@"index", @"show"]];
```

- Priority: static segment > `:param` > `:param?` > `*`, segment by segment,
  regardless of registration order. Ties: first registered wins.
- Methods are filtered first: `POST /posts/create` matches `POST /posts/:id`
  even if `GET /posts/create` exists.
- Trailing and repeated slashes are ignored; paths are case-sensitive; HEAD
  matches GET routes.
- The application matches `request.rawPath`: it is split on `/` first, then
  each segment is percent-decoded, so a param can hold a slash
  (`urlFor` gives `/files/a%2Fb`, which matches `/files/:name` with `a/b`).
  `match:path:` (an already decoded path) is kept; `match:rawPath:` and
  `allowedMethodsForRawPath:` are what the application calls.
- Groups are applied after the fact and nest: prefixes and name prefixes
  compose outer -> inner, middleware runs outer -> inner -> route.
- `route.middleware` returns the effective list (group middleware first).
  Entries are `id<KamoMiddleware>` objects or names registered with
  `registerMiddleware:named:`; an unknown name gives a 500 that names it.
- Resources: `index create store show edit update(PUT+PATCH) destroy`, named
  `posts.index`..., param `:id`.
- `urlFor:params:` percent-encodes values, puts extra params (any key that is
  not a `:param` or `*` of the pattern, even one named like a static segment) in a sorted query
  string (`KamoBuildQueryString`), raises `NSInvalidArgumentException` for an
  unknown name or missing required param. `*` accepts a string or an array.
- Additive: `allowedMethodsForPath:`, `routeNamed:`, `routes`.
- Matching is thread-safe; register routes before serving.

## Handlers and return values

```objc
return @"<h1>Hi</h1>";                     // text/html ("<" first), else text/plain
return @{@"ok": @YES};                     // JSON, or plist if Accept asks
return post;                               // id<KamoJSONRepresentable> -> JSON
return [ctx view:@"home" with:nil];        // id<KamoRenderable> -> text/html
return nil;                                // keep what was written, 204 if nothing
```

If the handler already wrote the response (`hasContent`), a non-nil return
value is ignored. Setting only a status (`[ctx.response status:201]`) and
returning a value works.

## Controllers

```objc
@interface PostsController : KamoController
@end

@implementation PostsController
- (BOOL)beforeAction:(NSString *)action context:(KamoContext *)ctx {
    return YES;                             // NO: stop, response sent as is
}
- (id)show:(KamoContext *)ctx {
    return [ctx view:@"posts/show" with:@{@"id": [ctx param:@"id"]}];
}
- (void)destroy:(KamoContext *)ctx {        // void actions are fine too
    [ctx redirectToRoute:@"posts.index" params:nil];
}
@end
```

`"Class#method"` is resolved at request time with `NSClassFromString` and the
selector `method:`. A fresh instance per request; `self.ctx` is set for
`KamoController` subclasses (plain `NSObject` classes work too, without the
hook). Missing class/method -> 500 whose debug message names the class and
selector.

## Middleware

```objc
@interface AuthMiddleware : NSObject <KamoMiddleware>
@end
@implementation AuthMiddleware
- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    if (!loggedIn) { [ctx.response redirect:@"/login"]; return; }  // short-circuit
    next();
    // runs after the handler, even if it raised
}
@end

[app use:[KamoRequestLoggerMiddleware new]];
[app useBlock:^(KamoContext *ctx, KamoNext next) { next(); }];
[app registerMiddleware:[AuthMiddleware new] named:@"auth"];
```

Middleware objects are shared across threads: keep request state in `ctx`.
Calling `next()` twice is ignored (logged as a warning).

### Built-in middleware

| Class | Use |
|-------|-----|
| `KamoRequestLoggerMiddleware` | `[KamoRequestLoggerMiddleware new]`. Logs `GET /posts 200 1.2ms` at info. Register first. |
| `KamoStaticFilesMiddleware` | `[KamoStaticFilesMiddleware middlewareForApplication:app]` serves `rootPath/public` (or `initWithDirectory:`). GET/HEAD only, `index.html` for directories, Content-Type by extension, `cacheControl` (default `public, max-age=0, must-revalidate`), ETag/Last-Modified, 304 on If-None-Match. Rejects `..`, dotfiles (except `.well-known`) and symlinks escaping the directory; falls through to `next()` when no file matches. |
| `KamoMethodSpoofingMiddleware` | `[KamoMethodSpoofingMiddleware new]`. POST + `_method` (body field, or query) of PUT/PATCH/DELETE rewrites `request.method`. Must be global. |
| `KamoCORSMiddleware` | `[[KamoCORSMiddleware alloc] initWithAllowedOrigins:@[@"https://app.example.com"]]` (`init` = `*`). Preflight OPTIONS -> 204. Properties: `allowedMethods`, `allowedHeaders` (nil echoes the request), `exposedHeaders`, `allowCredentials` (echoes the origin: with `*`, any origin gets credentialed access, so list origins), `maxAge`. |

Recommended `start/kernel.m`:

```objc
void KamoRegisterMiddleware(KamoApplication *app) {
    [app use:[KamoRequestLoggerMiddleware new]];
    [app use:[KamoShieldMiddleware middleware]];          // KamoSecurity: headers, static files included
    [app use:[KamoStaticFilesMiddleware middlewareForApplication:app]];
    [app use:[KamoMethodSpoofingMiddleware new]];
    // sessions, CSRF, auth, rate limits: KamoSecurity
}
```

The static files middleware answers without calling `next()`, so only the
middleware registered before it applies to files in `public/`.

## KamoContext

| API | Notes |
|-----|-------|
| `app`, `request`, `response` | All strong: a context lives for one request and nothing long-lived keeps it. |
| `route`, `params`, `param:` | nil route / empty params during global middleware and on 404. |
| `locals` | Per-request scratch dictionary, visible to views. |
| `session`, `auth` | Set by KamoSecurity middleware. |
| `view:with:` / `view:` | Renders through `app.viewRenderer` with `viewGlobals + locals + data` (later wins). Eager. Returns `id<KamoRenderable>`. No renderer or a render error -> `KamoHTTPException` 500 `Cannot render view "name": <reason>`. |
| `urlFor:params:` | `app.router urlFor:params:`. |
| `redirectToRoute:params:` | 302 to the named route. |

## Errors

```objc
KamoAbort(404, @"Post not found");          // never returns
@throw [KamoHTTPException exceptionWithStatus:409 message:@"Duplicate" payload:@{@"code": @"E_DUP"}];
@throw [KamoHTTPException exceptionWithStatus:503 message:nil payload:nil
                                      headers:@{@"Retry-After": @"120"}];
```

`KamoHTTPException` (name `KamoHTTPExceptionName`) has `statusCode`,
`payload` (merged into the JSON error) and `headers` (set on the error
response before `app.errorHandler` runs); a nil message uses the reason
phrase. Adopt
`KamoSelfRenderingException` (`renderInContext:`) on any exception class to
render it yourself.

## KamoEnv

```objc
KamoEnv *env = [KamoEnv sharedEnv];          // loads ./.env once
[env get:@"DB_PATH" default:@"database/app.sqlite3"];
[env integer:@"PORT" default:3333];
[env boolean:@"APP_DEBUG" default:NO];       // 1/true/yes/on, 0/false/no/off
[env require:@"APP_KEY"];                    // raises if missing or empty
[env set:@"KEY" value:@"v"];                 // in-memory override (nil removes it)
env.environment; env.production; env.development; env.test;   // KAMO_ENV
KamoEnvGet(@"HOST", @"0.0.0.0");
```

Lookup order: `set:value:` overrides > real environment > `.env` file(s).
`.env` syntax: `KEY=value`, `# comments`, `export KEY=value`, `"double"`
quotes (with `\n \t \r \" \\` escapes, `#` kept), `'single'` quotes (literal),
unquoted values end at ` #`. `loadFile:error:` adds another file.

## KamoLogger

```objc
KamoLogInfo(@"Started %@", name);            // also Debug / Warn / Error
[KamoLogger sharedLogger].level = KamoLogLevelWarn;
[KamoLogger sharedLogger].outputHandler = ^(KamoLogLevel level, NSString *line) { ... };
```

One line per message on stderr: `2026-12-18T20:30:00Z INFO  message`. Level
from `LOG_LEVEL` (`debug|info|warn|error|silent`, default info). Thread-safe.
`outputHandler` (additive) redirects lines, e.g. in tests.

`KamoLogEscape(string)` writes control characters (CR, LF, ESC...) as `\xNN`
(`\u2028`, `\u2029` for the Unicode line separators):
wrap values that come from a request (`KamoLogInfo(@"%@", KamoLogEscape(ctx.request.rawPath))`)
so they cannot forge or break log lines. Kamo's own request and error lines
log `rawPath` through it.

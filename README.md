# Kamo

Kamo is a small web framework for Objective-C, inspired by [AdonisJS](https://adonisjs.com).
It has a router, controllers, middleware, Edge-like templates, a SQLite ORM
with migrations, sessions, auth, validation, and a module for writing HTML in
Objective-C with Tailwind classes. The `kamo` CLI scaffolds apps and runs them.

It is plain Foundation code. It runs on **macOS** (Apple Foundation) and
**Linux** (GNUstep Base on libobjc2), and is meant to run behind Caddy or nginx
on a small VPS.

**Documentation: [kamo.molly.moe](https://kamo.molly.moe)**

```objc
#import <Kamo/Kamo.h>

int main(int argc, const char *argv[]) {
    return KamoApplicationMain(argc, argv, ^(KamoApplication *app) {
        [KamoORM registerCommandsWithApplication:app];

        [app.router get:@"/" handler:^id(KamoContext *ctx) {
            return Div(@"p-8 text-center", ^{
                H1(@"text-3xl font-bold", @"Hello from Kamo");
            });
        }];

        [app.router get:@"/api/posts/:id" handler:^id(KamoContext *ctx) {
            return [Post findOrFail:[ctx param:@"id"]];   // JSON, or a plist if Accept asks
        }];
    });
}
```

## Features

- **HTTP/1.1 server**: keep-alive, pipelining, chunked uploads, multipart,
  limits and timeouts, file streaming. Connections are handled on GCD queues.
- **Responses**: HTML, text, JSON and property lists (XML or binary) in both
  directions, with content negotiation, redirects, files, downloads and cookies.
- **Router**: params, optional params, wildcards, regex constraints, named
  routes, `urlFor`, groups with prefixes and middleware, RESTful resources.
- **Controllers** resolved at runtime from `"PostsController#show"`, one
  instance per request.
- **Middleware**: global, named and per route. Built in: logging, static
  files, method spoofing, CORS, security headers.
- **Templates**: `{{ }}`, `@if`, `@each`, `@layout`/`@section`, `@include`,
  components with slots, helpers. Errors report `file:line`.
- **KamoHTML**: `Div(@"flex gap-4", ^{ ... })` builds escaped HTML in
  Objective-C. Includes a `Tw()` class combiner, a `TwMerge()` conflict
  resolver and cva-style `KamoVariants`.
- **ORM**: Active Record models from `@property` declarations, a query builder,
  relationships with preloading, pagination, migrations, seeders.
- **Security**: PBKDF2 password hashing, sessions (encrypted cookie, memory or
  file), flash messages, session and bearer-token auth, CSRF, security headers,
  rate limiting (429 + Retry-After, brute-force protection for logins).
  Uses OpenSSL.
- **Validation**: VineJS-style schemas (`KamoV.string.trim.email`). Failures
  answer 422 JSON or redirect back with errors and old input.
- **CLI**: `kamo new` (interactive), `kamo serve --watch`, `make:*` generators, migrations, `about`.

## Requirements

| | macOS | Linux (Debian 13 / Ubuntu 24.04) |
|---|---|---|
| Compiler | Xcode or Command Line Tools (clang) | clang |
| Foundation | built in | GNUstep Base on libobjc2 + libdispatch |
| Build | CMake 3.24+, Ninja (optional) | CMake 3.24+, Ninja (optional) |
| Libraries | `brew install openssl@3` (SQLite ships with macOS) | `libssl-dev`, `libsqlite3-dev` |

Debian and Ubuntu package GNUstep with GCC's runtime, which has neither ARC nor
blocks. Kamo needs the modern runtime, so on Linux the toolchain is built from
source:

```sh
sudo scripts/install-toolchain-debian.sh
```

That script uses the same recipe as `docker/toolchain.Dockerfile`, which you can
use instead:

```sh
docker build -f docker/toolchain.Dockerfile -t kamo-toolchain docker
```

## Installation

```sh
git clone https://github.com/korastrip/Kamo.git
cd Kamo
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build
sudo cmake --install build      # the framework (find_package(Kamo)) and bin/kamo
```

## Quick start

```sh
kamo new blog                   # on a terminal: asks about git and the first build
cd blog
kamo migration:run
kamo serve --watch              # http://localhost:3333
```

`kamo new` without a name asks for one. Flags answer the questions
(`--git`/`--no-git`, `--migrate`/`--no-migrate`); in scripts and CI (no
terminal, or `-n`) nothing is asked.

`kamo new` creates this layout:

```
blog/
  main.m                 creates the app, loads start/*, runs it
  start/routes.m         routes
  start/kernel.m         middleware
  app/Controllers/  app/Models/  app/Middleware/  app/Validators/  app/Views/
  database/migrations/   database/seeders/
  resources/views/       .kamo templates
  public/                static files
  .env                   APP_KEY, PORT, DB_PATH...
  Dockerfile  Caddyfile
```

Apps find Kamo in this order: a local checkout when one was given
(`kamo new blog --kamo-path ../Kamo`), an installed copy (`find_package`), or a
download from GitHub (`FetchContent`).

## A tour

### Routes and controllers

```objc
void KamoRegisterRoutes(KamoRouter *router) {
    [[router get:@"/" action:@"HomeController#index"] as:@"home"];
    [router resource:@"posts" controller:@"PostsController"];

    [[router group:^{
        [router get:@"/dashboard" action:@"DashboardController#index"];
    }] middleware:@[@"auth"]];

    [[router get:@"/users/:id" handler:^id(KamoContext *ctx) {
        return [User findOrFail:[ctx param:@"id"]];
    }] where:@"id" matches:@"[0-9]+"];
}
```

```objc
@implementation PostsController

- (id)index:(KamoContext *)ctx {
    NSArray *posts = [[[Post query] orderBy:@"created_at" direction:@"desc"] all];
    return [ctx view:@"posts/index" with:@{@"posts": posts}];
}

- (id)store:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:PostValidator.schema];   // 422 or redirect back on failure
    Post *post = [Post create:data error:NULL];
    [ctx redirectToRoute:@"posts.show" params:@{@"id": post.id}];
    return nil;
}

@end
```

A handler's return value becomes the response. A string starting with `<` is
sent as HTML. Dictionaries, arrays and models are sent as JSON, or as a
property list when the client asks for one. A `KamoNode` or a rendered view is
sent as HTML. `nil` keeps whatever the handler already wrote.

### Requests and responses

```objc
NSString *email = [ctx.request input:@"user.email"];     // query + JSON/plist/form body
KamoUploadedFile *avatar = ctx.request.files[@"avatar"];
if (ctx.request.wantsPlist) { ... }

[[ctx.response status:201] json:@{@"id": post.id}];
[ctx.response plist:@{@"ok": @YES}];
[ctx.response download:path filename:@"report.pdf"];
[ctx.response redirect:@"/login"];
KamoAbort(403, @"Not yours");
```

### Templates

```html
@layout('layouts/main')

@section('content')
  <h1>{{ post.title }}</h1>
  @each(comment in post.comments)
    <p class="{{ $loop.first ? 'font-bold' : '' }}">{{ comment.body }}</p>
  @else
    <p>No comments yet.</p>
  @end

  <form method="POST" action="{{ route('comments.store', { id: post.id }) }}">
    {{ csrfField }}
    <input name="body" value="{{ old('body') }}">
    @error('body') <span class="text-red-600">{{ $message }}</span> @end
  </form>
@end
```

### HTML in Objective-C, with Tailwind

```objc
static KamoVariants *ButtonStyle(void) {
    return [KamoVariants base:@"rounded-lg px-4 py-2 font-medium"
                     variants:@{@"intent": @{@"primary": @"bg-indigo-600 text-white",
                                             @"ghost":   @"text-gray-700 hover:bg-gray-100"}}
                     defaults:@{@"intent": @"primary"}];
}

KamoNode *PostCard(Post *post, NSString *classes) {
    return Article(TwMerge(@"rounded-xl bg-white p-6 shadow-sm", classes), ^{
        H2(@"text-xl font-semibold", post.title);
        P(Tw(@"mt-2 text-gray-600", post.isDraft ? @"italic" : nil), post.excerpt);
        A([ButtonStyle() classes:@{@"intent": @"ghost"}], @{@"href": post.url}, @"Read");
    });
}
```

Text and attribute values are escaped; `Raw()` is the explicit opt-out. Tag
functions are capitalized (`Div`, `Main`, `A`) so they don't collide with C's
`div()` and `main()`. For production CSS, the Tailwind v4 standalone CLI reads
the class strings directly from `.m` files. See
[docs/contracts/KamoHTML.md](docs/contracts/KamoHTML.md).

### Models and migrations

```objc
@interface Post : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic) BOOL published;
@property (nonatomic, strong, nullable) NSNumber *userId;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;
@end

KamoPaginator *page = [[[[Post query] where:@"published" equals:@YES]
                        orderBy:@"created_at" direction:@"desc"]
                       paginate:1 perPage:20];
```

```objc
- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"posts" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [table string:@"title"];
        [[table boolean:@"published"] defaultTo:@NO];
        [[[table integer:@"user_id"] references:@"users.id"] onDelete:@"cascade"];
        [table timestamps];
    }];
}
```

### Validation

```objc
KamoObjectSchema *schema = KamoV.object(@{
    @"email":    KamoV.string.trim.toLowerCase.email,
    @"password": KamoV.string.minLength(8).confirmed,
    @"age":      KamoV.number.integer.min(18).optional,
});
NSDictionary *data = [ctx validate:schema];
```

### Auth

```objc
id user = [ctx.auth attemptWithUID:email password:password];   // checks the hash, then logs in
if (!user) KamoAbort(401, @"Invalid credentials");
[ctx.auth logout];
```

### Rate limiting

Inspired by `@adonisjs/limiter`. A limiter allows N requests per window for
each key (the client IP by default); past that the request ends with a 429,
JSON or HTML like any error, with `Retry-After`, `X-RateLimit-Limit` and
`X-RateLimit-Remaining` headers.

```objc
// start/kernel.m: a named throttle middleware, for routes and groups
[app registerMiddleware:[KamoLimiter define:@"api" block:^KamoLimiter *(KamoContext *ctx) {
    return [[KamoLimiter allowRequests:60] every:60];          // nil = no limit for this request
}] named:@"throttle"];

// start/routes.m
[[[router group:^{ ... }] prefix:@"/api"] middleware:@[@"throttle"]];
```

For logins, count failures only, per IP and email, and lock out for a while:

```objc
KamoLimiter *logins = [[[[KamoLimiter allowRequests:5] every:60] blockFor:20 * 60] named:@"login"];  // keep it in a static
NSString *key = [NSString stringWithFormat:@"%@_%@", ctx.request.ip, email];
KamoThrottleException *tooMany = nil;
id user = [logins penalize:key exception:&tooMany block:^id {
    return [ctx.auth attemptWithUID:email password:password];   // nil counts as a failure
}];
if (tooMany) @throw tooMany;                                     // 429, Retry-After: seconds left
if (user) [logins deleteKey:key];
```

Counters live in memory (bounded, thread-safe) behind the `KamoLimiterStore`
protocol. See [docs/contracts/KamoSecurity.md](docs/contracts/KamoSecurity.md#rate-limiting-kamolimiterh).

## CLI

| Command | |
|---|---|
| `kamo new [name] [--git] [--migrate]` | create an application (interactive on a terminal) |
| `kamo serve [--watch] [--port N]` | build and run; `--watch` rebuilds and restarts on changes |
| `kamo build [--release]` | build only |
| `kamo make:controller Post --resource` | also `make:model` (`-m` migration, `-c`/`-r` controller, `-s` seeder, `-a` all), `make:migration`, `make:middleware`, `make:view`, `make:validator`, `make:seeder`, `make:component` |
| `kamo migration:run` | also `rollback`, `status`, `reset`, `fresh [--seed]`, `db:seed` |
| `kamo routes [-v] [--json]` | print the route table |
| `kamo key:generate` | write a new `APP_KEY` to `.env` |
| `kamo about [--json]` | versions, toolchain, the app's settings |
| `kamo list [namespace]` | every command, the app's included |

Global options: `-q` (errors only), `-v` (more output), `-n` (no questions),
`--ansi`/`--no-ansi`. A mistyped command gets a "did you mean" (on a terminal,
kamo offers to run it). Commands an app registers run as `kamo <name>`; set
`KAMO_BUILD=release` to run them from the release build. See
[docs/contracts/kamo-cli.md](docs/contracts/kamo-cli.md).

## Deploying

Every generated app includes a multi-stage `Dockerfile` and a `Caddyfile`.
Without Docker:

1. Install the toolchain (`scripts/install-toolchain-debian.sh`) and Kamo on the server.
2. `kamo build --release`, then run the binary with `KAMO_ENV=production`, an
   `APP_KEY` and a `PORT`, under systemd.
3. Put Caddy in front for TLS: `example.com { reverse_proxy 127.0.0.1:3333 }`.

Without an `APP_KEY`, a production app refuses to start (exit code 1) instead
of answering 500 to every request. Server limits come from the environment
(or `.env`), or from the matching `KamoApplication` properties set at boot:

| Variable | Default | Property |
|---|---|---|
| `MAX_BODY_SIZE` | `10485760` (10 MiB); larger bodies get 413 | `app.maxBodySize` |
| `MAX_HEADER_SIZE` | `65536`; larger request line + headers get 431 | `app.maxHeaderSize` |
| `KEEP_ALIVE_TIMEOUT` | `5` seconds an idle keep-alive connection stays open | `app.keepAliveTimeout` |
| `READ_TIMEOUT` | `30` seconds to receive a started request, else 408 | `app.readTimeout` |

### Production checklist

- **`APP_KEY`**: generate one per deployment (`kamo key:generate`) and keep
  it secret; it encrypts the cookie sessions and signs session ids and CSRF
  tokens. Changing it logs everyone out.
- **`KAMO_ENV=production`**: turns `app.debug` off (500 pages and JSON errors
  without exception names, messages or stack traces, unless `APP_DEBUG` is
  set), sets the `Secure` flag on the session cookie, and makes
  `migration:rollback|reset|fresh` and `db:seed` ask for `--force`. Never set
  `APP_DEBUG=true` in production.
- **HTTPS behind a proxy**: let Caddy or nginx terminate TLS, and when the
  proxy runs on the same host, listen on `HOST=127.0.0.1` only. `TRUSTED_PROXIES` (exact addresses, comma-separated,
  default `127.0.0.1,::1`) lists the peers whose `X-Forwarded-For` is
  believed for `ctx.request.ip`, which rate limits and logs use. Do not set it
  to `*` unless only the proxy can reach the app.
- **HSTS**: once HTTPS works, `shield.hstsMaxAge = 15552000;` on the
  `KamoShieldMiddleware` (and register it before the static files
  middleware). Consider a `contentSecurityPolicy`.
- **Rate limiting**: throttle logins, sign-ups, token creation and the API
  (see above); every password check costs a full PBKDF2 hash
  (`HASH_ITERATIONS`, 600000), so an unthrottled login form is also a way to
  burn CPU.
- **CORS**: with `allowCredentials`, give `KamoCORSMiddleware` the exact
  origins; with `*` it echoes whatever origin asks.
- **Sessions**: the default cookie driver keeps no server state, so a copied
  cookie stays valid until it expires even after logout; use
  `SESSION_DRIVER=file` when logouts must be final. Keep `SESSION_MAX_AGE`
  short enough for your users.
- **SQLite**: the database runs in WAL mode, so it lives in three files
  (`app.sqlite3`, `-wal`, `-shm`). Put `DB_PATH` on persistent storage outside
  `public/`, and back it up with `sqlite3 database/app.sqlite3 ".backup
  backup.sqlite3"` (safe while the app runs), not by copying the file.
- **Limits**: review `MAX_BODY_SIZE` (uploads), `MAX_HEADER_SIZE`,
  `KEEP_ALIVE_TIMEOUT` and `READ_TIMEOUT`, and set matching limits on the
  proxy.
- **Logs**: `KamoRequestLoggerMiddleware` writes method, path (without the
  query string, control characters escaped), status and time at
  `LOG_LEVEL=info`; nothing from headers or bodies.

## Documentation

- [Architecture and conventions](docs/ARCHITECTURE.md)
- Module references: [HTTP](docs/contracts/KamoHTTP.md) ·
  [Core](docs/contracts/KamoCore.md) · [Views](docs/contracts/KamoView.md) ·
  [HTML](docs/contracts/KamoHTML.md) · [ORM](docs/contracts/KamoORM.md) ·
  [Security](docs/contracts/KamoSecurity.md) ·
  [Validation](docs/contracts/KamoValidation.md) · [CLI](docs/contracts/kamo-cli.md)
- [Example blog](Examples/blog)

## Development

```sh
cmake -S . -B build -G Ninja && cmake --build build && ctest --test-dir build
scripts/check.sh dev KamoCoreTests linux    # one suite on Linux, inside Docker
```

The test suites use a small harness (`Tests/Support/KamoTest.h`) because
XCTest isn't available on GNUstep. CI runs every suite on macOS and Linux.

## License

[MIT](LICENSE)

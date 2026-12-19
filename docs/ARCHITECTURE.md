# Kamo architecture

Kamo is a small, Adonis-inspired web framework written in Objective-C on top of
Foundation. It builds and runs on macOS (Apple Foundation) and Linux (GNUstep
Base + libobjc2 + libdispatch). This document is the contract every module
follows.

## Modules

Each module is a static library built from `Sources/<Module>/*.m`. Public
headers sit next to the sources and are imported as `<Module/Header.h>`. Every
module has an umbrella header `<Module>/<Module>.h`.

| Module           | Depends on            | Contents |
|------------------|-----------------------|----------|
| `KamoHTTP`       | Foundation            | HTTP/1.1 server, parser, `KamoRequest`, `KamoResponse` and its helpers (JSON, plist, HTML, redirects, files, cookies) |
| `KamoCore`       | KamoHTTP              | `KamoApplication`, router, controllers, middleware pipeline, `KamoContext`, errors, env, logger |
| `KamoView`       | KamoCore              | Edge-like template engine (`{{ }}`, `@if`, `@each`, layouts, partials, components) |
| `KamoSecurity`   | KamoCore, libcrypto   | Crypto helpers, password hashing, sessions, flash messages, auth, CSRF, security headers, rate limiting |
| `KamoValidation` | KamoSecurity          | VineJS-like validation schemas, 422 / redirect-back with errors |
| `KamoORM`        | KamoCore, sqlite3     | SQLite connection, query builder, Active Record models, migrations |
| `KamoHTML`       | KamoHTTP              | HTML written in Objective-C with Tailwind class helpers |
| `Kamo`           | all of the above      | Umbrella: `#import <Kamo/Kamo.h>`, link `Kamo::Kamo` |
| `kamo` (CLI)     | Foundation            | `kamo new`, `serve`, `build`, `make:*`, `migration:*`, ... |

Dependencies are declared once, in the root `CMakeLists.txt`. A module must not
import a module it does not depend on.

## Request lifecycle

```
socket -> KamoServer -> KamoRequest
       -> KamoApplication handleRequest:
            global middleware (app use:)
            router match  -> 404 / 405
            route + group middleware (named or objects)
            controller action or handler block -> return value -> [response send:]
          exceptions -> KamoHTTPException / KamoSelfRenderingException / 500
       -> KamoResponse -> socket
```

Handlers run concurrently on a GCD queue. Anything shared between requests
(middleware objects, the router after boot, the database connection, caches)
must be thread-safe.

## Conventions

- **English** for code, comments, docs and commit messages.
- ARC everywhere. `NS_ASSUME_NONNULL_BEGIN/END` in every header, explicit
  `nullable` where it applies. Lightweight generics on collections.
- Class prefix `Kamo`. C functions `Kamo...` (except the HTML DSL tags).
- 4-space indentation, Cocoa naming, `@property (nonatomic, ...)`.
- Comments explain *why* or document public API; no noise.
- Errors: `NSError **` for recoverable failures in library APIs; raise
  `KamoHTTPException` (`KamoAbort`) to end a request with a status code.

## Portability rules (Linux / GNUstep)

- Only Foundation, libdispatch, POSIX, sqlite3 and OpenSSL's libcrypto.
  No CommonCrypto, Security.framework, os_log, `@import`, CoreFoundation-only
  APIs or Apple-only Foundation additions.
- When in doubt, try it on Linux: `scripts/check.sh <name> <target> linux`.
- Known GNUstep differences: prefer explicit `NSDateFormatter` with
  `en_US_POSIX` locale over newer formatter classes; don't rely on the exact
  text of `-description`; NSJSONSerialization and NSPropertyListSerialization
  both work.
- Two clang + libobjc2 pitfalls that only show in optimized (Release) builds,
  which CI therefore also tests on Linux:
  - libobjc2's `objc_retain` copies a stack block and returns the copy, but
    optimized ARC releases the original, so the copy and what it captures
    leak. A method or block that takes a block parameter and calls it
    synchronously declares it `NS_NOESCAPE`, or `__unsafe_unretained` when it
    copies it (keep it through a strong local, never capture the parameter
    itself). A block literal handed to code that may retain it, such as the
    `next` given to a middleware, goes through `KAMO_HEAP_BLOCK`
    (KamoHTTPInternal.h).
  - A bare `@throw;` in `@catch (T *e)` over-releases `e` at -O2. Write
    `@throw e;`.
- libdispatch on GNUstep has no autorelease pools: event handlers that create
  objects wrap their body in `@autoreleasepool`.

## Building and testing

```sh
# macOS
cmake -S . -B build/mac -G Ninja && cmake --build build/mac && ctest --test-dir build/mac

# Linux (Docker image with clang + libobjc2 + GNUstep + libdispatch)
docker build -f docker/toolchain.Dockerfile -t kamo-toolchain docker
scripts/check.sh dev KamoCoreTests linux
```

Tests use the tiny harness in `Tests/Support/KamoTest.h` (XCTest does not exist
on GNUstep). Each module has its own suite in `Tests/<Module>/`, built as
`<Module>Tests` and registered with CTest.

## Application layout

Every module and `kamo new` agree on this layout (paths relative to
`app.rootPath`):

```
my-app/
  CMakeLists.txt
  main.m                      creates KamoApplication, boots start/*, runs
  start/routes.m              void KamoRegisterRoutes(KamoRouter *router)
  start/kernel.m              void KamoRegisterMiddleware(KamoApplication *app)
  app/Controllers/            PostsController.{h,m}
  app/Models/                 Post.{h,m}
  app/Middleware/
  app/Validators/
  app/Views/                  KamoHTML components (Objective-C)
  database/migrations/        Migration_20261218120000_CreatePosts.m
  database/seeders/
  database/app.sqlite3        default SQLite file (DB_PATH)
  resources/views/            templates, extension .kamo (posts/index.kamo)
  resources/css/app.css       Tailwind entry (optional)
  public/                     static files served as-is
  .env
```

## Environment variables

| Variable          | Default                  | Used by |
|-------------------|--------------------------|---------|
| `KAMO_ENV`        | `development`            | KamoEnv (`production`, `development`, `test`) |
| `HOST` / `PORT`   | `0.0.0.0` / `3333`       | KamoApplication serve |
| `TRUSTED_PROXIES` | `127.0.0.1,::1`        | Peers whose X-Forwarded-For is believed (`*` = all) |
| `APP_KEY`         | none (required in prod)  | KamoSecurity: session signing/encryption, CSRF |
| `LOG_LEVEL`       | `info`                   | KamoLogger |
| `DB_PATH`         | `database/app.sqlite3`   | KamoORM |
| `SESSION_DRIVER`  | `cookie`                 | KamoSecurity (`cookie`, `memory`, `file`) |
| `APP_DEBUG`       | `true` unless production | KamoApplication error pages |
| `SESSION_FILE_PATH` | `tmp/sessions`         | KamoSecurity file session store |
| `SESSION_MAX_AGE` | see KamoSecurity docs    | KamoSecurity session lifetime (seconds) |
| `SESSION_COOKIE_SECURE` | `true` in production | KamoSecurity session cookie Secure flag |
| `HASH_ITERATIONS` | `600000`                 | KamoSecurity PBKDF2 cost |
| `MAX_BODY_SIZE`   | `10485760` (10 MiB)      | KamoApplication -> KamoServer (413 above) |
| `MAX_HEADER_SIZE` | `65536`                  | KamoApplication -> KamoServer (431 above) |
| `KEEP_ALIVE_TIMEOUT` | `5` (seconds)         | KamoApplication -> KamoServer idle keep-alive |
| `READ_TIMEOUT`    | `30` (seconds)           | KamoApplication -> KamoServer (408 after) |

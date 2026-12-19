# KamoSecurity contract

`#import <KamoSecurity/KamoSecurity.h>`, link `Kamo::KamoSecurity` (depends on
KamoCore and OpenSSL libcrypto). Headers in `Sources/KamoSecurity/` are the
reference; this page is the overview.

## APP_KEY

Everything that signs or encrypts derives its keys from `APP_KEY`:

- `base64:<base64 of 32 random bytes>` (what `kamo new` / `kamo key:generate`
  write; standard or URL-safe alphabet, at least 16 decoded bytes), or
- any string of at least 32 characters.

`+[KamoEncrypter defaultEncrypter]` reads it from `[KamoEnv sharedEnv]` on
first use. Missing key: **raises in production**; in development/test it logs a
warning and uses an ephemeral random key (sessions die on restart).
KamoSessionMiddleware resolves the key when the server starts, not when it is
created, so app commands (`help`, `migration:run`...) run without APP_KEY; in
production without a valid key the server refuses to start: `serve` prints
`Cannot start the server on <host>:<port>: APP_KEY is not set...` and exits 1
(`-listenOnHost:port:error:` returns NO with that error).

Two keys are derived with HKDF-SHA256 (salt `kamo`, info `kamo:encrypt` /
`kamo:sign`). Every encrypt/sign call takes a `purpose` string mixed into the
AAD/MAC, so a value made for one purpose never verifies for another.

## Environment variables

| Variable                | Default            | Meaning |
|-------------------------|--------------------|---------|
| `APP_KEY`               | none (required in production) | key material, see above |
| `SESSION_DRIVER`        | `cookie`           | `cookie`, `memory` or `file` |
| `SESSION_FILE_PATH`     | `<cwd>/tmp/sessions` | file driver directory |
| `SESSION_MAX_AGE`       | `7200`             | seconds since last write |
| `SESSION_COOKIE_SECURE` | `true` in production | `Secure` flag on the session cookie |
| `HASH_ITERATIONS`       | `600000`           | PBKDF2 cost of `[KamoHash sharedHasher]` |

## Middleware order (start/kernel.m)

```objc
#import <KamoSecurity/KamoSecurity.h>

void KamoRegisterMiddleware(KamoApplication *app) {
    [app use:[KamoShieldMiddleware middleware]];          // security headers (before static files)
    [app use:[KamoStaticFilesMiddleware middlewareForApplication:app]];
    [app use:[KamoSessionMiddleware middleware]];         // ctx.session (SESSION_DRIVER)
    [app use:[KamoCSRFMiddleware middleware]];            // needs the session
    [app use:[KamoAuthMiddleware middlewareWithProvider:UserProvider()]]; // ctx.auth, silent

    [app registerMiddleware:[KamoRequireAuthMiddleware middleware] named:@"auth"];   // -> /login
    [app registerMiddleware:[KamoGuestMiddleware middleware] named:@"guest"];        // -> /
    [app registerMiddleware:[KamoLimiter define:@"api" block:^KamoLimiter *(KamoContext *ctx) {
        return [[KamoLimiter allowRequests:60] every:60];
    }] named:@"throttle"];                                                           // 429 past 60/min per IP
}
```

Constraints: session before CSRF and auth; auth (global) before the named
`auth`/`guest` middleware (and before a throttle whose key uses
`ctx.auth.user`). CSRF and Auth work without a session only for
bearer-token requests. Shield goes before the static files middleware, which
answers without calling `next()`: files in `public/` then get the headers too.

## Crypto (`KamoCrypto.h`)

```objc
NSData   *bytes = [KamoCrypto randomBytes:32];
NSString *token = [KamoCrypto randomToken];                 // 43 chars base64url
NSString *hex   = [KamoCrypto sha256Hex:@"abc"];
NSData   *mac   = [KamoCrypto hmacSHA256:data key:key];
BOOL same       = [KamoCrypto constantTimeEqualStrings:a to:b];
NSString *b64   = [KamoCrypto base64URLEncode:data];        // no padding
NSData *box     = [KamoCrypto encryptAES256GCM:plain key:key32 aad:nil error:&err];
NSData *plain2  = [KamoCrypto decryptAES256GCM:box key:key32 aad:nil];   // nil if tampered

KamoEncrypter *enc = [KamoEncrypter defaultEncrypter];      // or initWithAppKey:error:
NSString *secret = [enc encryptString:@"hi" purpose:@"reset"];   // "v1.<base64url>"
NSString *clear  = [enc decryptString:secret purpose:@"reset"];  // nil if tampered
NSString *signed_ = [enc sign:@"42" purpose:@"unsubscribe"];      // readable, tamper-proof
NSString *value  = [enc unsign:signed_ purpose:@"unsubscribe"];   // nil if tampered
```

## Password hashing (`KamoHash.h`)

PBKDF2-HMAC-SHA256, format `$pbkdf2-sha256$i=600000$<salt>$<hash>` (base64url,
16-byte salt, 32-byte hash). Cost from `HASH_ITERATIONS`, default 600000,
clamped to `KamoHashMaxIterations` (10000000, with a warning): `verify` refuses
a hash claiming more, so a tampered hash cannot pin a CPU.

```objc
KamoHash *hasher = [KamoHash sharedHasher];
NSString *h = [hasher hash:@"secret"];
BOOL ok     = [hasher verify:@"secret" againstHash:h];   // never raises
BOOL old    = [hasher needsRehash:h];
// tests: [KamoHash sharedHasher].iterations = 1000;  or [[KamoHash alloc] initWithIterations:1000]
```

## Sessions (`KamoSession.h`, `KamoSessionStore.h`, `KamoSessionMiddleware.h`)

`SESSION_DRIVER`: `cookie` (default: whole session AES-256-GCM encrypted in the
cookie, max ~4 KB), `memory` (in-process, TTL, at most `maxSessions` = 100000:
past that, expired sessions and then those closest to expiring are dropped) or
`file` (`SESSION_FILE_PATH`, default `tmp/sessions`, one file per session,
expired files removed on read and by `purgeExpiredSessions`). Cookie `kamo_session`: HttpOnly, SameSite=Lax, Secure in
production (`SESSION_COOKIE_SECURE`), Max-Age `SESSION_MAX_AGE` (7200 s).
Server-side stores get a signed session id in the cookie.

Values must be JSON-compatible (NSString, NSNumber, NSNull, NSArray, NSDictionary
with string keys); anything else raises NSInvalidArgumentException. Sessions
that were only read are not rewritten.

```objc
[ctx.session set:@"cart" value:@[@1, @2]];
id cart = [ctx.session get:@"cart"];
[ctx.session has:@"cart"]; [ctx.session remove:@"cart"]; [ctx.session pull:@"cart"];
[ctx.session all]; [ctx.session clear];

[ctx.session flash:@"notification" value:@"Saved!"];     // next request only
[ctx.session flashAll:@{@"errors": errors}];
ctx.session.flashMessages;                               // previous request's flash
[ctx.session reflash];                                   // keep them one more request
[ctx.session flashExcept:@[@"password"]];                // request input -> flash "old"
[ctx.session flashOnly:@[@"email"]];
[ctx.session flashInput:dict];                           // explicit input -> flash "old"
[ctx.session old:@"email"];                              // flashMessages[@"old"][@"email"]

[ctx.session regenerate];                                // new id, same data (login)
[ctx.session destroy];                                   // delete + expire cookie
```

Constants: `KamoSessionOldInputKey` = `@"old"`, `KamoSessionErrorsKey` = `@"errors"`.

Tests without middleware: `KamoSession *s = [KamoSession session]; ctx.session = s;`
(or `initWithId:data:isNew:` with `@{@"__flash": @{...}}` to simulate a previous
request's flash; prefer going through `app handleRequest:` and feeding the
Set-Cookie back as Cookie).

### View locals set by the middleware

| key             | value |
|-----------------|-------|
| `session`       | the KamoSession |
| `flashMessages` | previous request's flash (NSDictionary, empty if none) |
| `flash`         | same dictionary as `flashMessages` |
| `old`           | `flashMessages[@"old"]` (NSDictionary, empty if none) |

Behaviour worth knowing: a session that was only read is not saved again; an
active one is refreshed once a quarter of `maxAge` has passed. A cookie that is
forged, expired or points to unknown data starts a fresh session with a new id.
A session that no longer fits in the cookie makes the request fail with a 500
and a clear log line, so data is never dropped silently (flashed old input is
the one thing dropped first, with a warning).

With the cookie driver the server keeps nothing: logout gives the browser a
new cookie, but a copy of the old one (stolen, or kept by a proxy) stays valid
until it expires (`SESSION_MAX_AGE` after its last write). Use the `file` or
`memory` driver when a logout must end the session everywhere at once.

Every visitor that goes through the CSRF middleware gets a session (it holds
the token), so with the `file` driver a flood of cookieless requests creates
files: rate limit public routes and keep `SESSION_MAX_AGE` reasonable.

Custom store: adopt `KamoSessionStore` (`readSession:`, `writeSession:data:maxAge:error:`,
`destroySession:`, thread-safe) and set `config.store`.

## Auth (`KamoAuth.h`, `KamoAuthMiddleware.h`)

```objc
@interface User (Auth) <KamoAuthenticatable> @end   // - (id)identifier; - (NSString *)passwordHash;

KamoBlockUserProvider *users = [KamoBlockUserProvider
    providerWithFindById:^id(id uid) { return [User find:uid]; }
               findByUID:^id(NSString *email) { return [User findBy:@"email" value:email]; }];
// bearer tokens (optional): users.findAccessToken / saveAccessToken / deleteAccessToken blocks

// in a controller
id user = [ctx.auth attemptWithUID:email password:password];   // verifies + login (regenerates session)
if (!user) { [ctx.session flash:@"error" value:@"Invalid credentials"]; ... }
[ctx.response redirect:[ctx.auth pullIntendedURL:@"/dashboard"]];

ctx.auth.user; ctx.auth.isAuthenticated; ctx.auth.guard;   // "session" | "token"
[ctx.auth login:user]; [ctx.auth logout];

KamoAccessToken *t = [ctx.auth createAccessTokenForUser:user name:@"cli" lifetime:30*86400 error:&err];
return @{@"token": t.value};          // plain value shown once; only t.tokenHash is stored
// clients send:  Authorization: Bearer kamo_xxx
```

Rules: a request with `Authorization: Bearer` uses the token guard only (no
fallback to the session). Unknown uid still costs one full hash (no user
enumeration by timing). Outdated hashes are upgraded via
`updatePasswordHash:forUser:` when the provider implements it.

`KamoRequireAuthMiddleware` (named `auth`): anonymous -> 401 JSON
`{"error":"Unauthenticated"}` for API requests (wantsJSON or an Authorization
header), otherwise 302 to `loginPath` (`/login`), remembering the URL for GET.
`KamoGuestMiddleware` (named `guest`): logged in -> 302 to `/` (403 JSON for APIs).

View locals: `auth` (KamoAuth), `user` (only when logged in).

## CSRF (`KamoCSRFMiddleware.h`)

Per-session token (session key `_csrf_token`). POST/PUT/PATCH/DELETE must send
it as the `_csrf` form/JSON field or the `X-CSRF-Token` header; mismatch -> 403
(raised as KamoHTTPException). Skipped: `exceptPaths` (exact or `/prefix/*`) and
requests with an `Authorization: Bearer` header. `exceptPaths` are compared
with the path as the router sees it: split on `/` before percent-decoding,
repeated slashes ignored, so `/api%2Fx/account` (one segment `api/x`) is not
under `/api/*`, while `//api//things` and `/%61pi/things` are.

The token is created on the first request that goes through the middleware,
so every visitor gets a session cookie once CSRF protection is on. It is
replaced on login and logout (with the session id); after your own
`[ctx.session regenerate]`, call `KamoCSRFRegenerateToken(ctx)`.

View locals: `csrfToken` (NSString) and `csrfField` (KamoCSRFField, a
KamoRenderable rendering `<input type="hidden" name="_csrf" value="...">` with
the middleware's `fieldName`, so `{{ csrfField }}` prints it raw).
`KamoCSRFToken(ctx)` returns the token in code.

## Rate limiting (`KamoLimiter.h`)

Modelled on AdonisJS's `@adonisjs/limiter`: a limiter allows `requests` per
`duration` seconds for each key and refuses the rest with
`KamoThrottleException`, a `KamoHTTPException` (429 "Too many requests")
rendered like any other error (JSON `{"error": {"status": 429, "message":
"Too many requests", "retryAfter": 42}}` or the HTML error page, per Accept)
with the headers `Retry-After`, `X-RateLimit-Limit` and
`X-RateLimit-Remaining: 0`.

```objc
KamoLimiter *limiter = [[[[KamoLimiter allowRequests:10]   // requests per window
                          every:60]                        // window, seconds (default 60)
                         blockFor:15 * 60]                 // optional: refused this long once over
                        usingKey:@"user_42"];              // optional: default the client IP
```

| Builder (returns the limiter) | |
|---|---|
| `+allowRequests:` | requests per window |
| `-every:` | window length in seconds, > 0 (raises otherwise) |
| `-blockFor:` | once a key goes over the limit, it is refused for this many seconds (not extended by further requests) |
| `-usingKey:` | key for the throttle middleware (default `ctx.request.ip`, see TRUSTED_PROXIES) |
| `-usingStore:` | a `KamoLimiterStore` (default `KamoLimiter.defaultStore`) |
| `-named:` | prefix of this limiter's keys in the store (`define:block:` uses its name) |
| `-limitExceededStatus:message:` | status and message of the exception (default 429, "Too many requests") |
| `+noLimit` | never refuses; the middleware skips it |

### Throttle middleware

`+[KamoLimiter define:name block:]` (like Adonis's `limiter.define`) returns a
`KamoThrottleMiddleware`. The block runs for each request and returns the
limiter, or nil / `[KamoLimiter noLimit]` for none. Counters are namespaced by
`name`, so two definitions never share a counter for the same IP. Each request
counts one; while under the limit the response gets `X-RateLimit-Limit` and
`X-RateLimit-Remaining`. Use it like any middleware: globally (`app use:`, which
also counts unmatched requests), or by name on routes and groups.

```objc
[app registerMiddleware:[KamoLimiter define:@"api" block:^KamoLimiter *(KamoContext *ctx) {
    KamoLimiter *limiter = [[KamoLimiter allowRequests:60] every:60];
    id<KamoAuthenticatable> user = ctx.auth.user;
    return user ? [limiter usingKey:[NSString stringWithFormat:@"user_%@", user.identifier]] : limiter;
}] named:@"throttle"];

[[[router group:^{ ... }] prefix:@"/api"] middleware:@[@"throttle"]];
[[router post:@"/register" action:@"AuthController#store"] middleware:@[@"throttle"]];
[app use:[KamoThrottleMiddleware middlewareWithLimiter:[[KamoLimiter allowRequests:300] every:60]]];  // fixed, named "throttle"
```

### Manual use

Keys are used as given (prefixed with `name` when set); keys longer than 128
characters are stored as their SHA-256.

| Method | |
|---|---|
| `consume:` / `consume:amount:` | counts; raises `KamoThrottleException` when that goes over the limit |
| `increment:` / `increment:amount:` | counts, never raises; returns the `KamoLimiterResponse` |
| `decrement:` / `decrement:amount:` | gives requests back (never below 0) |
| `attempt:block:` | counts one and runs the block unless over the limit (then returns nil) |
| `penalize:exception:block:` | see below |
| `block:duration:` | refuses the key for `duration` seconds |
| `responseForKey:` | the key's state, nil when it has no live counter |
| `setKey:consumed:` | sets the count, new window |
| `deleteKey:` | forgets the key |

`KamoLimiterResponse`: `limit`, `consumed`, `remaining` (never below 0),
`availableIn` (whole seconds until the count resets) and `exceeded`
(`consumed > limit`).

`penalize:exception:block:` counts failures only (Adonis's `penalize`): when
the key has no request left it sets `*exception` and returns nil without
running the block; otherwise it runs the block, and a nil result (or an
exception, re-raised) counts one failure. The failure that uses the last
request starts the `blockFor:` period. Success does not reset the count; call
`deleteKey:` for that. Login brute force, keyed on IP + email so a guesser
cannot lock the owner out from elsewhere:

```objc
static KamoLimiter *LoginLimiter(void) {    // 5 failures a minute, then 20 minutes off
    static KamoLimiter *limiter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        limiter = [[[[KamoLimiter allowRequests:5] every:60] blockFor:20 * 60] named:@"login"];
    });
    return limiter;
}

- (id)login:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:LoginValidator.schema];
    NSString *key = [NSString stringWithFormat:@"%@_%@", ctx.request.ip, data[@"email"]];
    KamoThrottleException *tooMany = nil;
    id user = [LoginLimiter() penalize:key exception:&tooMany block:^id {
        return [ctx.auth attemptWithUID:data[@"email"] password:data[@"password"]];
    }];
    if (tooMany) { /* flash "try again in tooMany.response.availableIn seconds", or @throw tooMany; */ }
    if (!user) { /* wrong credentials */ }
    [LoginLimiter() deleteKey:key];
    ...
}
```

`app.errorHandler` receives the `KamoThrottleException` (its `response` has
the numbers) to render a custom 429; the headers are already set.

### Stores

`KamoLimiterStore` is the protocol (thread-safe, each method atomic):
`incrementKey:amount:limit:duration:blockDuration:`, `recordForKey:`,
`setKey:consumed:duration:`, `deleteKey:`, `clear`. The default,
`KamoMemoryLimiterStore` (`+sharedStore`), keeps counters in the process:
they are lost on restart and not shared between processes, which fits one
Kamo process per app. Its memory is bounded: `maxKeys` (default 100000), expired
keys swept every minute and when full, then the keys closest to expiring
evicted first (blocked keys expire last, so they stay). Replace the default at
boot with `KamoLimiter.defaultStore = myStore;`, or per limiter with
`usingStore:`. There is no SQL store: KamoSecurity does not depend on KamoORM.
An app that runs several processes behind one proxy can adopt the protocol
over its own database (one table `key`, `consumed`, `expires_at`, each method
in a transaction).

## Shield (`KamoShieldMiddleware.h`)

Defaults: `X-Frame-Options: SAMEORIGIN`, `X-Content-Type-Options: nosniff`,
`Referrer-Policy: strict-origin-when-cross-origin`,
`Cross-Origin-Opener-Policy: same-origin`. Opt-in: HSTS (`hstsMaxAge`,
`hstsIncludeSubDomains`, `hstsPreload`), CSP (`contentSecurityPolicy`, optional
report-only). Set before the handler, so handlers can override.

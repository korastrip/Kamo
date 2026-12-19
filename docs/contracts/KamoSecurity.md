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
    [app use:[KamoShieldMiddleware middleware]];          // security headers
    [app use:[KamoSessionMiddleware middleware]];         // ctx.session (SESSION_DRIVER)
    [app use:[KamoCSRFMiddleware middleware]];            // needs the session
    [app use:[KamoAuthMiddleware middlewareWithProvider:UserProvider()]]; // ctx.auth, silent

    [app registerMiddleware:[KamoRequireAuthMiddleware middleware] named:@"auth"];   // -> /login
    [app registerMiddleware:[KamoGuestMiddleware middleware] named:@"guest"];        // -> /
}
```

Constraints: session before CSRF and auth; auth (global) before the named
`auth`/`guest` middleware. CSRF and Auth work without a session only for
bearer-token requests.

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
16-byte salt, 32-byte hash). Cost from `HASH_ITERATIONS`, default 600000.

```objc
KamoHash *hasher = [KamoHash sharedHasher];
NSString *h = [hasher hash:@"secret"];
BOOL ok     = [hasher verify:@"secret" againstHash:h];   // never raises
BOOL old    = [hasher needsRehash:h];
// tests: [KamoHash sharedHasher].iterations = 1000;  or [[KamoHash alloc] initWithIterations:1000]
```

## Sessions (`KamoSession.h`, `KamoSessionStore.h`, `KamoSessionMiddleware.h`)

`SESSION_DRIVER`: `cookie` (default: whole session AES-256-GCM encrypted in the
cookie, max ~4 KB), `memory` (in-process, TTL) or `file` (`SESSION_FILE_PATH`,
default `tmp/sessions`). Cookie `kamo_session`: HttpOnly, SameSite=Lax, Secure in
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
and a clear log line, so data is never dropped silently.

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
requests with an `Authorization: Bearer` header.

The token is created on the first request that goes through the middleware,
so every visitor gets a session cookie once CSRF protection is on. It is
replaced on login and logout (with the session id); after your own
`[ctx.session regenerate]`, call `KamoCSRFRegenerateToken(ctx)`.

View locals: `csrfToken` (NSString) and `csrfField` (KamoCSRFField, a
KamoRenderable rendering `<input type="hidden" name="_csrf" value="...">` with
the middleware's `fieldName`, so `{{ csrfField }}` prints it raw).
`KamoCSRFToken(ctx)` returns the token in code.

## Shield (`KamoShieldMiddleware.h`)

Defaults: `X-Frame-Options: SAMEORIGIN`, `X-Content-Type-Options: nosniff`,
`Referrer-Policy: strict-origin-when-cross-origin`,
`Cross-Origin-Opener-Policy: same-origin`. Opt-in: HSTS (`hstsMaxAge`,
`hstsIncludeSubDomains`, `hstsPreload`), CSP (`contentSecurityPolicy`, optional
report-only). Set before the handler, so handlers can override.

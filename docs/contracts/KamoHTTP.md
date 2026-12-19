# KamoHTTP

The HTTP layer: request parsing, responses and their helpers, and a small
HTTP/1.1 server. It depends only on Foundation, libdispatch and POSIX.

```objc
#import <KamoHTTP/KamoHTTP.h>
```

| Header | Contents |
|--------|----------|
| `KamoRequest.h` | `KamoRequest`, `KamoUploadedFile` |
| `KamoResponse.h` | `KamoResponse`, `KamoHTTPReasonPhrase()` |
| `KamoCookie.h` | `KamoCookie` (Set-Cookie building, Cookie header parsing) |
| `KamoRenderable.h` | `KamoRenderable` (`-renderHTML`), `KamoJSONRepresentable` (`-JSONRepresentation`) |
| `KamoServer.h` | `KamoServer` |
| `KamoHTTPParser.h` | `KamoHTTPParser`, an incremental request parser you can test without sockets |
| `KamoMultipart.h` | `KamoParseMultipart()` |
| `KamoHTTPUtilities.h` | percent-encoding, query strings, HTTP/ISO dates, MIME types, header parameters |

## KamoRequest

```objc
KamoRequest *req = [[KamoRequest alloc] initWithMethod:@"POST"
                                                target:@"/posts?draft=1"
                                               headers:@{ @"Content-Type": @"application/json" }
                                                  body:data];
req.method;        // "POST" (uppercased, writable for method spoofing)
req.path;          // "/posts", percent-decoded, always starts with "/"
req.rawPath;       // as received ("/files/a%2Fb"): what routing and logs use
req.queryString;   // "draft=1"
req.query;         // @{ @"draft": @"1" }
[req header:@"content-type"];  // case-insensitive
req.contentType;   // "application/json" (no parameters, lowercased)
req.keepAlive;     // HTTP/1.1: yes unless "Connection: close"; HTTP/1.0: only with "keep-alive"
req.ip;            // remoteAddress, or X-Forwarded-For when the peer is in KamoRequest.trustedProxies
```

**Query strings and form bodies** follow `qs` (Adonis) rules:

| Input | Result |
|-------|--------|
| `a=1&a=2` | `a: ["1", "2"]` |
| `tags[]=x&tags[]=y` | `tags: ["x", "y"]` |
| `user[name]=Jo&user[address][city]=Paris` | nested dictionaries |
| `items[0][name]=a&items[1][name]=b` | array of dictionaries (indices up to 1000) |
| `q=a+b%21` | `q: "a b!"` |

Values are always `NSString`. Nesting stops at depth 5, and only the first
1000 pairs are read.

**Body** (`parsedBody`), parsed lazily and thread-safely according to
Content-Type:

| Content-Type | parsedBody |
|--------------|------------|
| `application/json`, `*+json`, `text/json` | `NSJSONSerialization` (fragments allowed) |
| `application/x-plist`, `application/plist`, `text/x-plist` | `NSPropertyListSerialization`, XML or binary |
| `application/x-www-form-urlencoded` | dictionary, same rules as the query |
| `multipart/form-data` | dictionary of text fields; files in `files` / `allFiles` |
| anything else, or an empty body | `nil` |

If parsing fails, `parsedBody` is nil and `bodyParseError` is set; this layer
never throws. JSON and XML plist bodies nested deeper than 256 arrays or
objects are refused before parsing ("Request body is nested too deeply"):
GNUstep's recursive parsers would overflow the stack and crash the process.

```objc
[req all];                         // query merged with a dictionary body (body wins)
[req input:@"user.email"];         // dotted paths, array indices: "items.0.name"
[req input:@"page" default:@"1"];
[req only:@[ @"title", @"body" ]];
[req except:@[ @"_csrf", @"user.password" ]];   // dotted keys, like only:
[req cookie:@"sid"];               // values are percent-decoded

KamoUploadedFile *avatar = [req file:@"avatar"];
avatar.filename;      // client name reduced to its last path component
avatar.extensionName; // "png"
avatar.size;
[avatar moveToPath:@"public/uploads/a.png" error:&error];
[req filesForField:@"photos[]"];   // every file sent under one name
```

An untouched file input (empty filename, no content) is skipped.

**Negotiation**

- `accepts:` honours wildcards and `q=0`. With no Accept header, everything is
  accepted. The shortcuts `json`, `html`, `text`, `plist` and `xml` work.
- `wantsJSON` is YES when Accept prefers `application/json` over `text/html`
  (compared by q-value, then specificity, then order), or when
  `X-Requested-With: XMLHttpRequest` is present. `*/*` alone gives NO.
- `wantsPlist` is YES when a plist type is listed explicitly and preferred
  over both JSON and HTML.

## KamoResponse

```objc
[[[res status:201] header:@"X-Id" value:@"7"] json:post];
```

`res.request` (used by `negotiate:` and `back:`) is a strong reference: a
request never references its response, and a weak one would take the runtime's
weak-table locks on every request.

`send:` picks the representation from the value:

- `NSData` becomes `application/octet-stream`, unless a Content-Type was already set.
- `NSString` becomes `text/html` if it starts with `<` (leading whitespace ignored), otherwise `text/plain`. An existing Content-Type is kept.
- `id<KamoRenderable>` becomes `text/html`.
- `NSDictionary`, `NSArray`, `NSNumber`, `NSDate` and `id<KamoJSONRepresentable>` go through `negotiate:`, which sends JSON by default and a plist if the request `wantsPlist`.
- `nil` or `NSNull` sends an empty body; the status becomes 204 if it was still 200.
- Any other object is sent as its `-description`, as text.

`json:` converts values recursively, including inside collections:

- `KamoJSONRepresentable` objects are converted.
- `NSDate` becomes `"2026-12-18T20:30:00.000Z"` (UTC, milliseconds).
- `NSData` becomes base64.
- NaN and Infinity become `null`.
- `NSSet` becomes an array.
- Keys that are not strings are converted with `-description`.

It never raises, and it accepts top-level scalars. Slashes are not escaped
(`"/posts"`, also on GNUstep). A JSON `Content-Type` set before `json:`
(`application/json` or `+json`, e.g. `application/problem+json`) is kept;
any other is replaced by `application/json; charset=utf-8`. Never compare raw JSON
strings in tests: GNUstep writes `{"a": 1}`, Apple writes `{"a":1}`.

`plist:` (XML) and `binaryPlist:` both set `application/x-plist`. `NSNull`
entries are dropped, because property lists have no null.

Other helpers:

- `text:`, `html:` and `type:`. `type:` accepts the shortcuts `json`, `html`, `text` and `plist`, or a file extension such as `css`.
- `redirect:` sends 302 unless a 3xx status is already set. `redirect:status:` takes an explicit status.
- `back:` redirects to the Referer only when it is same-origin: a relative path (not `//...`), or an http(s) URL whose host and port match the request's `Host` header (default ports ignored, no userinfo). Otherwise it goes to the fallback, or `/` when the fallback is empty.
- `file:` streams the file with a MIME type guessed from its extension. It answers 404 if the path is missing or is a directory.
- `download:filename:` adds `Content-Disposition: attachment` with ASCII and RFC 5987 filenames.
- `noContent`, `notFound:`, `badRequest:`, `unauthorized:`, `forbidden:` and `unprocessableEntity:`.
- `cookie:value:`, `setCookie:` (replaces a cookie with the same name, path and domain) and `clearCookie:` (sets `Max-Age=0` and an epoch `Expires`).

`serializedHeadWithContentLength:keepAlive:` writes:

- the status line;
- the headers, with CR/LF removed and invalid names dropped;
- one Set-Cookie line per cookie;
- `Date` (RFC 7231 GMT);
- `Content-Length` (left out for 1xx, 204 and 304);
- `Connection`.

The server manages `Content-Length`, `Connection` and `Transfer-Encoding`; a
handler that sets them is ignored. To close the connection after a response,
set `Connection: close`.

## KamoCookie

The defaults are `Path=/`, `HttpOnly` and `SameSite=Lax`. Set `maxAge` (in
seconds; an `Expires` is derived from it), `expires`, `domain`, `secure` and
`sameSite` as needed.

Values are percent-encoded outside the RFC 6265 cookie-octet set (and `%`).
`parseCookieHeader:` decodes them, so any string round-trips. When the same
name appears twice in a Cookie header, the first one wins.

## KamoServer

```objc
KamoServer *server = [[KamoServer alloc] initWithHandler:^(KamoRequest *req, KamoResponse *res) {
    [res json:@{ @"hello": req.path }];
}];
server.maxBodySize = 10 * 1024 * 1024;  // 413 above
server.maxHeaderSize = 64 * 1024;       // 431 above
server.keepAliveTimeout = 5;            // idle keep-alive connections are closed
server.readTimeout = 30;                // a started request must finish in time, or 408
server.poweredBy = @"Kamo";             // X-Powered-By value (default); nil or @"" sends none
if (![server startOnHost:@"0.0.0.0" port:3333 error:&error]) { ... }
server.port;    // the real port, useful with port 0
[server stop];  // closes the listener (the port is free on return); in-flight requests finish
```

- `"::"` listens on IPv6 and IPv4 at once. `"0.0.0.0"` is IPv4 only. `""` or `"*"` means any address.
- Each connection has its own serial GCD queue targeting the global concurrent queue. The handler runs on it, so handlers run concurrently and must be thread-safe. An idle keep-alive connection holds no thread.
- The handler fills the response synchronously. If it raises, the server answers 500 and logs to stderr; the process keeps running.
- Protocol support:
  - HTTP/1.1 keep-alive and pipelining, and HTTP/1.0 (keep-alive only on request).
  - `Expect: 100-continue`.
  - Chunked request bodies.
  - HEAD returns the real Content-Length with no body.
  - Files are streamed in 64 KiB chunks.
- Malformed requests get 400. The other errors are 413, 417, 431, 501 (unknown Transfer-Encoding) and 505. After an error the connection is closed gracefully.
- Writes never raise SIGPIPE.
- Every response the server writes carries `X-Powered-By: Kamo` (the
  `poweredBy` value), error responses it builds itself (400, 408, 413, 500...),
  files and HEAD answers included, unless the response already has an
  X-Powered-By header: set one per response to override it. `poweredBy` is
  read when a connection is accepted, so set it before starting. The header is
  added by `-serializedHeadWithContentLength:keepAlive:poweredBy:`; the shorter
  `-serializedHeadWithContentLength:keepAlive:` adds none.

## KamoHTTPParser

```objc
KamoHTTPParser *parser = [KamoHTTPParser new];
[parser appendData:bytes];
while ([parser parse] == KamoHTTPParserStateComplete) {
    KamoRequest *req = [parser takeRequest];
}
if (parser.state == KamoHTTPParserStateError) { parser.errorStatusCode; }

// One-shot, for tests:
KamoRequest *req = [KamoHTTPParser parseRequest:data statusCode:&status];
```

The parser rejects a request with 400 in these cases:

- both Transfer-Encoding and Content-Length are present;
- Content-Length values conflict;
- an obs-fold continuation line is used;
- a bare CR or a NUL appears in the head;
- header names contain whitespace.

Empty lines before the request line and bare-LF line endings are tolerated.

## Utilities (`KamoHTTPUtilities.h`)

```objc
KamoPercentEncode(@"a b/c");             // "a%20b%2Fc" (only unreserved characters kept)
KamoPercentDecode(@"a+b%21", YES);        // "a b!" (never fails)
KamoParseQueryString(@"a[]=1&u[n]=x");    // same rules as req.query
KamoBuildQueryString(@{ @"page": @2, @"tags": @[ @"a" ] });  // "page=2&tags%5B%5D=a" (sorted keys)
KamoHTTPDateString(date);                 // "Sun, 06 Nov 1994 08:49:37 GMT" (no gmtime, no lock)
KamoISO8601String(date);                  // "1994-11-06T08:49:37.000Z"
KamoMIMETypeForPath(@"app.css");          // "text/css; charset=utf-8"
KamoParseHeaderParameters(@"form-data; name=\"x\"", &params);
KamoJSONUnescapeSlashes(data);            // "\/" -> "/" in JSON from NSJSONSerialization (GNUstep escapes them)
```

`KamoConformsToProtocol(object, @protocol(P))` answers like
`[object conformsToProtocol:@protocol(P)]` but caches the answer per class in a
lock-free table: `-conformsToProtocol:` takes the Objective-C runtime lock on
every call, which serializes concurrent requests. Kamo uses it on the request
path (`send:`, `json:`, templates). Classes that override `-conformsToProtocol:`
(proxies) are always asked; a protocol added with `class_addProtocol` after the
first question about that class is not seen.

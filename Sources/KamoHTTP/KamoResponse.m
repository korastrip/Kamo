#import "KamoResponse.h"
#import "KamoRequest.h"
#import "KamoHTTPUtilities.h"
#import "KamoHTTPInternal.h"

#include <math.h>
#include <string.h>
#include <strings.h>
#include <time.h>

static NSString *const KamoJSONType = @"application/json; charset=utf-8";
static NSString *const KamoHTMLType = @"text/html; charset=utf-8";
static NSString *const KamoTextType = @"text/plain; charset=utf-8";
static NSString *const KamoPlistType = @"application/x-plist";

#pragma mark - Value conversion

static BOOL KamoIsFloatingNumber(NSNumber *number) {
    const char *type = number.objCType;
    return type && (type[0] == 'd' || type[0] == 'f');
}

// Turns anything into something NSJSONSerialization accepts, so -json: never
// raises: models via KamoJSONRepresentable, NSDate as ISO-8601, NSData as
// base64, NaN/Infinity as null, other objects via -description.
static id KamoJSONSafe(id value, NSUInteger depth) {
    if (value == nil || depth > 64) return [NSNull null];
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNull class]]) return value;
    if ([value isKindOfClass:[NSNumber class]]) {
        if (KamoIsFloatingNumber(value)) {
            double d = [value doubleValue];
            if (isnan(d) || isinf(d)) return [NSNull null];
        }
        return value;
    }
    if (KamoConformsToProtocol(value, @protocol(KamoJSONRepresentable))) {
        return KamoJSONSafe([value JSONRepresentation], depth + 1);
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:[value count]];
        for (id key in value) {
            NSString *k = [key isKindOfClass:[NSString class]] ? key : [key description];
            out[k] = KamoJSONSafe([value objectForKey:key], depth + 1);
        }
        return out;
    }
    if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSSet class]] ||
        [value isKindOfClass:[NSOrderedSet class]]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id item in value) [out addObject:KamoJSONSafe(item, depth + 1)];
        return out;
    }
    if ([value isKindOfClass:[NSDate class]]) return KamoISO8601String(value);
    if ([value isKindOfClass:[NSData class]]) return [value base64EncodedStringWithOptions:0];
    if ([value isKindOfClass:[NSURL class]]) return [value absoluteString];
    return [value description];
}

// Property lists have no null: NSNull entries are dropped.
static id KamoPlistSafe(id value, NSUInteger depth) {
    if (value == nil || [value isKindOfClass:[NSNull class]] || depth > 64) return nil;
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSDate class]] ||
        [value isKindOfClass:[NSData class]]) return value;
    if ([value isKindOfClass:[NSNumber class]]) {
        if (KamoIsFloatingNumber(value)) {
            double d = [value doubleValue];
            if (isnan(d) || isinf(d)) return nil;
        }
        return value;
    }
    if (KamoConformsToProtocol(value, @protocol(KamoJSONRepresentable))) {
        return KamoPlistSafe([value JSONRepresentation], depth + 1);
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:[value count]];
        for (id key in value) {
            id v = KamoPlistSafe([value objectForKey:key], depth + 1);
            if (v) out[[key isKindOfClass:[NSString class]] ? key : [key description]] = v;
        }
        return out;
    }
    if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSSet class]] ||
        [value isKindOfClass:[NSOrderedSet class]]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id item in value) {
            id v = KamoPlistSafe(item, depth + 1);
            if (v) [out addObject:v];
        }
        return out;
    }
    if ([value isKindOfClass:[NSURL class]]) return [value absoluteString];
    return [value description];
}

NSData *KamoJSONUnescapeSlashes(NSData *json) {
    const char *bytes = json.bytes;
    NSUInteger length = json.length;
    NSUInteger first = 0;
    while (first + 1 < length && !(bytes[first] == '\\' && bytes[first + 1] == '/')) first++;
    if (first + 1 >= length) return json;
    NSMutableData *out = [NSMutableData dataWithLength:length];
    char *dst = out.mutableBytes;
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < length; i++) {
        if (bytes[i] == '\\' && i + 1 < length) {
            // An escape is two bytes; only "\/" loses its backslash, so "\\/" stays intact.
            if (bytes[i + 1] != '/') dst[n++] = bytes[i];
            dst[n++] = bytes[++i];
        } else {
            dst[n++] = bytes[i];
        }
    }
    out.length = n;
    return out;
}

static NSData *KamoJSONData(id object) {
    id safe = KamoJSONSafe(object, 0);
    NSJSONWritingOptions options = 0;
#if defined(__APPLE__)
    options |= NSJSONWritingWithoutEscapingSlashes;
#endif
    // Wrapping in an array lets top-level scalars through on every platform.
    NSData *wrapped = [NSJSONSerialization dataWithJSONObject:@[ safe ] options:options error:NULL];
    if (wrapped.length < 2) return [@"null" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *json = [wrapped subdataWithRange:NSMakeRange(1, wrapped.length - 2)];
#if !defined(__APPLE__)
    // GNUstep has no WithoutEscapingSlashes and always writes "\/".
    json = KamoJSONUnescapeSlashes(json);
#endif
    return json;
}

static BOOL KamoIsJSONMediaType(NSString *contentType) {
    if (contentType == nil) return NO;
    NSString *media = [[contentType componentsSeparatedByString:@";"].firstObject
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].lowercaseString;
    return [media isEqualToString:@"application/json"] || [media hasSuffix:@"+json"];
}

#pragma mark - KamoResponse

@implementation KamoResponse {
    NSMutableArray<KamoCookie *> *_cookies;
}

- (instancetype)init {
    if ((self = [super init])) {
        _statusCode = 200;
        _headers = [NSMutableDictionary dictionary];
        _cookies = [NSMutableArray array];
    }
    return self;
}

- (void)setBody:(NSData *)body {
    _body = [body copy];
    if (body != nil) _hasContent = YES;
}

- (void)setFilePath:(NSString *)filePath {
    _filePath = [filePath copy];
    if (filePath != nil) _hasContent = YES;
}

- (NSArray<KamoCookie *> *)cookies {
    return [_cookies copy];
}

#pragma mark Chainable configuration

- (instancetype)status:(NSInteger)statusCode {
    self.statusCode = statusCode;
    return self;
}

- (NSString *)existingHeaderKey:(NSString *)name {
    for (NSString *key in _headers) {
        if ([key caseInsensitiveCompare:name] == NSOrderedSame) return key;
    }
    return nil;
}

- (instancetype)header:(NSString *)name value:(NSString *)value {
    NSString *existing = [self existingHeaderKey:name];
    if (existing) [_headers removeObjectForKey:existing];
    if (value != nil) _headers[name] = value;
    return self;
}

- (NSString *)headerValue:(NSString *)name {
    NSString *key = [self existingHeaderKey:name];
    return key ? _headers[key] : nil;
}

- (instancetype)type:(NSString *)contentType {
    NSString *lower = contentType.lowercaseString;
    NSString *resolved = contentType;
    if ([lower isEqualToString:@"json"]) resolved = KamoJSONType;
    else if ([lower isEqualToString:@"html"]) resolved = KamoHTMLType;
    else if ([lower isEqualToString:@"text"]) resolved = KamoTextType;
    else if ([lower isEqualToString:@"plist"]) resolved = KamoPlistType;
    else if ([contentType rangeOfString:@"/"].location == NSNotFound) {
        NSString *guess = KamoMIMETypeForExtension(contentType);
        if (![guess isEqualToString:@"application/octet-stream"] || [lower isEqualToString:@"bin"]) resolved = guess;
    }
    return [self header:@"Content-Type" value:resolved];
}

#pragma mark Bodies

- (void)setBodyData:(NSData *)data type:(NSString *)type {
    self.filePath = nil;
    self.body = data ?: [NSData data];
    _hasContent = YES;
    if (type) [self header:@"Content-Type" value:type];
}

- (void)send:(id)value {
    if (value == nil || value == [NSNull null]) {
        self.filePath = nil;
        _body = nil;
        _hasContent = YES;
        if (self.statusCode == 200) self.statusCode = 204;
        return;
    }
    BOOL hasType = [self headerValue:@"Content-Type"] != nil;
    if ([value isKindOfClass:[NSData class]]) {
        [self setBodyData:value type:hasType ? nil : @"application/octet-stream"];
    } else if ([value isKindOfClass:[NSString class]]) {
        NSString *trimmed = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *type = hasType ? nil : ([trimmed hasPrefix:@"<"] ? KamoHTMLType : KamoTextType);
        [self setBodyData:[value dataUsingEncoding:NSUTF8StringEncoding] type:type];
    } else if (KamoConformsToProtocol(value, @protocol(KamoRenderable))) {
        [self html:value];
    } else if ([value isKindOfClass:[NSDictionary class]] || [value isKindOfClass:[NSArray class]] ||
               [value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSDate class]] ||
               KamoConformsToProtocol(value, @protocol(KamoJSONRepresentable))) {
        [self negotiate:value];
    } else {
        [self setBodyData:[[value description] dataUsingEncoding:NSUTF8StringEncoding]
                     type:hasType ? nil : KamoTextType];
    }
}

- (void)text:(NSString *)text {
    [self setBodyData:[text ?: @"" dataUsingEncoding:NSUTF8StringEncoding] type:KamoTextType];
}

- (void)html:(id)html {
    NSString *string;
    if (KamoConformsToProtocol(html, @protocol(KamoRenderable))) string = [html renderHTML];
    else if ([html isKindOfClass:[NSString class]]) string = html;
    else string = [html description];
    [self setBodyData:[string ?: @"" dataUsingEncoding:NSUTF8StringEncoding] type:KamoHTMLType];
}

- (void)json:(id)object {
    BOOL keepType = KamoIsJSONMediaType([self headerValue:@"Content-Type"]);
    [self setBodyData:KamoJSONData(object) type:keepType ? nil : KamoJSONType];
}

- (void)writePlist:(id)object format:(NSPropertyListFormat)format {
    id safe = KamoPlistSafe(object, 0) ?: @"";
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:safe format:format options:0 error:&error];
    if (data == nil) {
        self.statusCode = 500;
        [self text:@"Could not serialize the response as a property list"];
        return;
    }
    [self setBodyData:data type:KamoPlistType];
}

- (void)plist:(id)object {
    [self writePlist:object format:NSPropertyListXMLFormat_v1_0];
}

- (void)binaryPlist:(id)object {
    [self writePlist:object format:NSPropertyListBinaryFormat_v1_0];
}

- (void)negotiate:(id)object {
    if (self.request != nil && [self.request wantsPlist]) {
        [self plist:object];
    } else {
        [self json:object];
    }
}

#pragma mark Redirects and files

- (void)redirect:(NSString *)location {
    NSInteger status = (self.statusCode >= 300 && self.statusCode < 400) ? self.statusCode : 302;
    [self redirect:location status:status];
}

- (void)redirect:(NSString *)location status:(NSInteger)statusCode {
    self.statusCode = statusCode;
    [self header:@"Location" value:location ?: @"/"];
    self.filePath = nil;
    _body = nil;
    _hasContent = YES;
}

// "host[:port]" of an http(s) URL, lowercased; nil for anything else or with userinfo.
static NSString *KamoURLAuthority(NSString *url) {
    NSRange separator = [url rangeOfString:@"://"];
    if (separator.location == NSNotFound) return nil;
    NSString *scheme = [url substringToIndex:separator.location].lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return nil;
    NSString *rest = [url substringFromIndex:NSMaxRange(separator)];
    NSRange end = [rest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#\\"]];
    NSString *authority = end.location == NSNotFound ? rest : [rest substringToIndex:end.location];
    if (authority.length == 0 || [authority rangeOfString:@"@"].location != NSNotFound) return nil;
    authority = authority.lowercaseString;
    NSString *defaultPort = [scheme isEqualToString:@"https"] ? @":443" : @":80";
    if ([authority hasSuffix:defaultPort]) authority = [authority substringToIndex:authority.length - defaultPort.length];
    return authority;
}

static BOOL KamoIsSameOriginReferer(NSString *referer, NSString *host) {
    if (referer.length == 0) return NO;
    if ([referer hasPrefix:@"/"]) {
        // "//evil.example" and "/\evil.example" are protocol-relative for browsers.
        if (referer.length == 1) return YES;
        unichar second = [referer characterAtIndex:1];
        return second != '/' && second != '\\';
    }
    NSString *authority = KamoURLAuthority(referer);
    if (authority == nil || host.length == 0) return NO;
    NSString *expected = host.lowercaseString;
    if ([expected isEqualToString:authority]) return YES;
    for (NSString *port in @[ @":80", @":443" ]) {
        if ([expected hasSuffix:port] && [[expected substringToIndex:expected.length - port.length] isEqualToString:authority]) {
            return YES;
        }
    }
    return NO;
}

- (void)back:(NSString *)fallback {
    NSString *referer = [self.request header:@"referer"];
    if (KamoIsSameOriginReferer(referer, self.request.host)) {
        [self redirect:referer];
    } else {
        [self redirect:fallback.length ? fallback : @"/"];
    }
}

- (void)file:(NSString *)path {
    BOOL isDirectory = NO;
    if (path.length == 0 ||
        ![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDirectory] || isDirectory) {
        [self notFound:nil];
        return;
    }
    _body = nil;
    self.filePath = path;
    if ([self headerValue:@"Content-Type"] == nil) {
        [self header:@"Content-Type" value:KamoMIMETypeForPath(path)];
    }
}

- (void)download:(NSString *)path filename:(NSString *)filename {
    [self file:path];
    if (self.filePath == nil) return;
    NSString *name = filename.length ? filename : path.lastPathComponent;
    NSMutableString *ascii = [NSMutableString string];
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        if (c >= 0x20 && c < 0x7F && c != '"' && c != '\\') [ascii appendFormat:@"%C", c];
        else [ascii appendString:@"_"];
    }
    [self header:@"Content-Disposition"
           value:[NSString stringWithFormat:@"attachment; filename=\"%@\"; filename*=UTF-8''%@",
                  ascii, KamoPercentEncode(name)]];
}

#pragma mark Shortcuts

- (void)noContent {
    self.statusCode = 204;
    self.filePath = nil;
    _body = nil;
    _hasContent = YES;
}

- (void)sendStatus:(NSInteger)status body:(id)body {
    self.statusCode = status;
    [self send:body];
}

- (void)notFound:(id)body { [self sendStatus:404 body:body]; }
- (void)badRequest:(id)body { [self sendStatus:400 body:body]; }
- (void)unauthorized:(id)body { [self sendStatus:401 body:body]; }
- (void)forbidden:(id)body { [self sendStatus:403 body:body]; }
- (void)unprocessableEntity:(id)body { [self sendStatus:422 body:body]; }

#pragma mark Cookies

- (void)cookie:(NSString *)name value:(NSString *)value {
    [self setCookie:[KamoCookie cookieWithName:name value:value]];
}

- (void)setCookie:(KamoCookie *)cookie {
    for (NSUInteger i = _cookies.count; i-- > 0;) {
        KamoCookie *c = _cookies[i];
        if ([c.name isEqualToString:cookie.name] &&
            (c.path == cookie.path || [c.path isEqualToString:cookie.path]) &&
            (c.domain == cookie.domain || [c.domain isEqualToString:cookie.domain])) {
            [_cookies removeObjectAtIndex:i];
        }
    }
    [_cookies addObject:cookie];
}

- (void)clearCookie:(NSString *)name {
    KamoCookie *cookie = [KamoCookie cookieWithName:name value:@""];
    cookie.maxAge = @0;
    cookie.expires = [NSDate dateWithTimeIntervalSince1970:0];
    [self setCookie:cookie];
}

#pragma mark Wire format

// The head is built as bytes: -appendFormat: goes through vfprintf, which
// takes a global locale lock on Apple platforms.
static void KamoAppendBytes(NSMutableData *out, const char *bytes, size_t length) {
    [out appendBytes:bytes length:length];
}

static void KamoAppendLiteral(NSMutableData *out, const char *literal) {
    [out appendBytes:literal length:strlen(literal)];
}

static void KamoAppendUnsigned(NSMutableData *out, unsigned long long value) {
    char digits[24];
    char *p = digits + sizeof digits;
    do {
        *--p = (char)('0' + value % 10);
        value /= 10;
    } while (value);
    [out appendBytes:p length:(NSUInteger)(digits + sizeof digits - p)];
}

static const char *KamoUTF8(NSString *string, NSData *__strong *storage) {
    const char *bytes = string.UTF8String;
    if (bytes) return bytes;
    // Lone surrogates: same lossy conversion as before.
    NSMutableData *data = [[string dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES] mutableCopy];
    [data appendBytes:"" length:1];
    *storage = data;
    return data.bytes;
}

// Appends a header value without CR, LF, NEL, LS and PS (response splitting).
static void KamoAppendHeaderValue(NSMutableData *out, NSString *value) {
    NSData *storage = nil;
    const unsigned char *bytes = (const unsigned char *)KamoUTF8(value ?: @"", &storage);
    size_t length = strlen((const char *)bytes), start = 0, i = 0;
    while (i < length) {
        size_t skip = 0;
        if (bytes[i] == '\r' || bytes[i] == '\n') skip = 1;
        else if (bytes[i] == 0xC2 && i + 1 < length && bytes[i + 1] == 0x85) skip = 2;
        else if (bytes[i] == 0xE2 && i + 2 < length && bytes[i + 1] == 0x80 &&
                 (bytes[i + 2] == 0xA8 || bytes[i + 2] == 0xA9)) skip = 3;
        if (skip == 0) {
            i++;
            continue;
        }
        if (i > start) KamoAppendBytes(out, (const char *)bytes + start, i - start);
        i += skip;
        start = i;
    }
    if (length > start) KamoAppendBytes(out, (const char *)bytes + start, length - start);
}

static BOOL KamoIsValidHeaderName(const char *name) {
    if (name == NULL || *name == 0) return NO;
    for (const unsigned char *p = (const unsigned char *)name; *p; p++) {
        if (*p <= 0x20 || *p >= 0x7F || strchr("()<>@,;:\\\"/[]?={}", (int)*p)) return NO;
    }
    return YES;
}

- (NSData *)serializedHeadWithContentLength:(unsigned long long)contentLength keepAlive:(BOOL)keepAlive {
    return [self serializedHeadWithContentLength:contentLength keepAlive:keepAlive poweredBy:nil];
}

- (NSData *)serializedHeadWithContentLength:(unsigned long long)contentLength
                                  keepAlive:(BOOL)keepAlive
                                  poweredBy:(NSString *)poweredBy {
    NSInteger status = self.statusCode;
    if (status < 100 || status > 999) status = 500;
    NSMutableData *head = [NSMutableData dataWithCapacity:256 + 64 * _headers.count];
    KamoAppendLiteral(head, "HTTP/1.1 ");
    KamoAppendUnsigned(head, (unsigned long long)status);
    KamoAppendLiteral(head, " ");
    KamoAppendHeaderValue(head, KamoHTTPReasonPhrase(status));
    KamoAppendLiteral(head, "\r\n");

    BOOL hasDate = NO, hasPoweredBy = NO;
    NSArray *names = _headers.count > 1
        ? [_headers.allKeys sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)]
        : _headers.allKeys;
    for (NSString *name in names) {
        NSData *storage = nil;
        const char *bytes = KamoUTF8(name, &storage);
        if (!KamoIsValidHeaderName(bytes)) continue;
        if (strcasecmp(bytes, "content-length") == 0 || strcasecmp(bytes, "connection") == 0 ||
            strcasecmp(bytes, "transfer-encoding") == 0 || strcasecmp(bytes, "keep-alive") == 0) {
            continue;
        }
        if (strcasecmp(bytes, "date") == 0) hasDate = YES;
        if (strcasecmp(bytes, "x-powered-by") == 0) hasPoweredBy = YES;
        KamoAppendLiteral(head, bytes);
        KamoAppendLiteral(head, ": ");
        KamoAppendHeaderValue(head, _headers[name]);
        KamoAppendLiteral(head, "\r\n");
    }
    if (!hasPoweredBy && poweredBy.length) {
        KamoAppendLiteral(head, "X-Powered-By: ");
        KamoAppendHeaderValue(head, poweredBy);
        KamoAppendLiteral(head, "\r\n");
    }
    for (KamoCookie *cookie in _cookies) {
        KamoAppendLiteral(head, "Set-Cookie: ");
        KamoAppendHeaderValue(head, [cookie headerValue]);
        KamoAppendLiteral(head, "\r\n");
    }
    if (!hasDate) {
        struct timespec now;
        clock_gettime(CLOCK_REALTIME, &now);
        char date[29];
        KamoCurrentHTTPDate((int64_t)now.tv_sec, date);
        KamoAppendLiteral(head, "Date: ");
        KamoAppendBytes(head, date, sizeof date);
        KamoAppendLiteral(head, "\r\n");
    }
    BOOL bodyless = (status >= 100 && status < 200) || status == 204 || status == 304;
    if (!bodyless) {
        KamoAppendLiteral(head, "Content-Length: ");
        KamoAppendUnsigned(head, contentLength);
        KamoAppendLiteral(head, "\r\n");
    }
    KamoAppendLiteral(head, keepAlive ? "Connection: keep-alive\r\n\r\n" : "Connection: close\r\n\r\n");
    return head;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoResponse %ld, %lu bytes%@>", (long)self.statusCode,
            (unsigned long)self.body.length, self.filePath ? [@", file " stringByAppendingString:self.filePath] : @""];
}

@end

NSString *KamoHTTPReasonPhrase(NSInteger statusCode) {
    switch (statusCode) {
        case 100: return @"Continue";
        case 101: return @"Switching Protocols";
        case 103: return @"Early Hints";
        case 200: return @"OK";
        case 201: return @"Created";
        case 202: return @"Accepted";
        case 203: return @"Non-Authoritative Information";
        case 204: return @"No Content";
        case 205: return @"Reset Content";
        case 206: return @"Partial Content";
        case 300: return @"Multiple Choices";
        case 301: return @"Moved Permanently";
        case 302: return @"Found";
        case 303: return @"See Other";
        case 304: return @"Not Modified";
        case 307: return @"Temporary Redirect";
        case 308: return @"Permanent Redirect";
        case 400: return @"Bad Request";
        case 401: return @"Unauthorized";
        case 402: return @"Payment Required";
        case 403: return @"Forbidden";
        case 404: return @"Not Found";
        case 405: return @"Method Not Allowed";
        case 406: return @"Not Acceptable";
        case 407: return @"Proxy Authentication Required";
        case 408: return @"Request Timeout";
        case 409: return @"Conflict";
        case 410: return @"Gone";
        case 411: return @"Length Required";
        case 412: return @"Precondition Failed";
        case 413: return @"Content Too Large";
        case 414: return @"URI Too Long";
        case 415: return @"Unsupported Media Type";
        case 416: return @"Range Not Satisfiable";
        case 417: return @"Expectation Failed";
        case 418: return @"I'm a teapot";
        case 419: return @"Page Expired";
        case 421: return @"Misdirected Request";
        case 422: return @"Unprocessable Content";
        case 423: return @"Locked";
        case 424: return @"Failed Dependency";
        case 425: return @"Too Early";
        case 426: return @"Upgrade Required";
        case 428: return @"Precondition Required";
        case 429: return @"Too Many Requests";
        case 431: return @"Request Header Fields Too Large";
        case 451: return @"Unavailable For Legal Reasons";
        case 500: return @"Internal Server Error";
        case 501: return @"Not Implemented";
        case 502: return @"Bad Gateway";
        case 503: return @"Service Unavailable";
        case 504: return @"Gateway Timeout";
        case 505: return @"HTTP Version Not Supported";
        case 507: return @"Insufficient Storage";
        case 511: return @"Network Authentication Required";
        default: break;
    }
    if (statusCode >= 100 && statusCode < 200) return @"Informational";
    if (statusCode >= 200 && statusCode < 300) return @"Success";
    if (statusCode >= 300 && statusCode < 400) return @"Redirection";
    if (statusCode >= 400 && statusCode < 500) return @"Client Error";
    return @"Server Error";
}

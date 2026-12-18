#import "KamoResponse.h"
#import "KamoRequest.h"
#import "KamoHTTPUtilities.h"

#include <math.h>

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
    if ([value conformsToProtocol:@protocol(KamoJSONRepresentable)]) {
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
    if ([value conformsToProtocol:@protocol(KamoJSONRepresentable)]) {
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

static NSData *KamoJSONData(id object) {
    id safe = KamoJSONSafe(object, 0);
    NSJSONWritingOptions options = 0;
#if defined(__APPLE__)
    options |= NSJSONWritingWithoutEscapingSlashes;
#endif
    // Wrapping in an array lets top-level scalars through on every platform.
    NSData *wrapped = [NSJSONSerialization dataWithJSONObject:@[ safe ] options:options error:NULL];
    if (wrapped.length < 2) return [@"null" dataUsingEncoding:NSUTF8StringEncoding];
    return [wrapped subdataWithRange:NSMakeRange(1, wrapped.length - 2)];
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
    } else if ([value conformsToProtocol:@protocol(KamoRenderable)]) {
        [self html:value];
    } else if ([value isKindOfClass:[NSDictionary class]] || [value isKindOfClass:[NSArray class]] ||
               [value isKindOfClass:[NSNumber class]] || [value isKindOfClass:[NSDate class]] ||
               [value conformsToProtocol:@protocol(KamoJSONRepresentable)]) {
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
    if ([html conformsToProtocol:@protocol(KamoRenderable)]) string = [html renderHTML];
    else if ([html isKindOfClass:[NSString class]]) string = html;
    else string = [html description];
    [self setBodyData:[string ?: @"" dataUsingEncoding:NSUTF8StringEncoding] type:KamoHTMLType];
}

- (void)json:(id)object {
    [self setBodyData:KamoJSONData(object) type:KamoJSONType];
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

- (void)back:(NSString *)fallback {
    NSString *referer = [self.request header:@"referer"];
    [self redirect:referer.length ? referer : fallback];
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
    NSIndexSet *same = [_cookies indexesOfObjectsPassingTest:^BOOL(KamoCookie *c, NSUInteger idx, BOOL *stop) {
        return [c.name isEqualToString:cookie.name] &&
               (c.path == cookie.path || [c.path isEqualToString:cookie.path]) &&
               (c.domain == cookie.domain || [c.domain isEqualToString:cookie.domain]);
    }];
    [_cookies removeObjectsAtIndexes:same];
    [_cookies addObject:cookie];
}

- (void)clearCookie:(NSString *)name {
    KamoCookie *cookie = [KamoCookie cookieWithName:name value:@""];
    cookie.maxAge = @0;
    cookie.expires = [NSDate dateWithTimeIntervalSince1970:0];
    [self setCookie:cookie];
}

#pragma mark Wire format

static NSString *KamoCleanHeaderValue(NSString *value) {
    if ([value rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]].location == NSNotFound) return value;
    NSMutableString *out = [NSMutableString stringWithCapacity:value.length];
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        if (c != '\r' && c != '\n' && c != 0x85 && c != 0x2028 && c != 0x2029) [out appendFormat:@"%C", c];
    }
    return out;
}

static BOOL KamoIsValidHeaderName(NSString *name) {
    if (name.length == 0) return NO;
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        if (c <= 0x20 || c >= 0x7F || strchr("()<>@,;:\\\"/[]?={}", (int)c)) return NO;
    }
    return YES;
}

- (NSData *)serializedHeadWithContentLength:(unsigned long long)contentLength keepAlive:(BOOL)keepAlive {
    NSInteger status = self.statusCode;
    if (status < 100 || status > 999) status = 500;
    NSMutableString *head = [NSMutableString stringWithFormat:@"HTTP/1.1 %ld %@\r\n",
                             (long)status, KamoHTTPReasonPhrase(status)];
    static NSSet *managed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        managed = [NSSet setWithObjects:@"content-length", @"connection", @"transfer-encoding", @"keep-alive", nil];
    });
    BOOL hasDate = NO;
    NSArray *names = [_headers.allKeys sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    for (NSString *name in names) {
        NSString *lower = name.lowercaseString;
        if ([managed containsObject:lower] || !KamoIsValidHeaderName(name)) continue;
        if ([lower isEqualToString:@"date"]) hasDate = YES;
        [head appendFormat:@"%@: %@\r\n", name, KamoCleanHeaderValue(_headers[name])];
    }
    for (KamoCookie *cookie in _cookies) {
        [head appendFormat:@"Set-Cookie: %@\r\n", KamoCleanHeaderValue([cookie headerValue])];
    }
    if (!hasDate) [head appendFormat:@"Date: %@\r\n", KamoHTTPDateString([NSDate date])];
    BOOL bodyless = (status >= 100 && status < 200) || status == 204 || status == 304;
    if (!bodyless) [head appendFormat:@"Content-Length: %llu\r\n", contentLength];
    [head appendString:keepAlive ? @"Connection: keep-alive\r\n" : @"Connection: close\r\n"];
    [head appendString:@"\r\n"];
    return [head dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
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

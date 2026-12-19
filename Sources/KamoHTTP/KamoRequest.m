#import "KamoRequest.h"
#import "KamoCookie.h"
#import "KamoHTTPUtilities.h"
#import "KamoMultipart.h"

#include <string.h>

#pragma mark - KamoUploadedFile

// A NUL ends the name, as the file system would read it ("evil.php\0.jpg" is
// "evil.php", so an extension check sees php); other control characters are
// dropped; "." and ".." are no names.
static NSString *KamoCleanUploadFilename(NSString *filename) {
    NSRange nul = [filename rangeOfString:[NSString stringWithFormat:@"%C", (unichar)0]];
    if (nul.location != NSNotFound) filename = [filename substringToIndex:nul.location];
    NSMutableString *clean = [NSMutableString stringWithCapacity:filename.length];
    for (NSUInteger i = 0; i < filename.length; i++) {
        unichar c = [filename characterAtIndex:i];
        if (c < 0x20 || c == 0x7F) continue;
        [clean appendFormat:@"%C", c];
    }
    if ([clean isEqualToString:@"."] || [clean isEqualToString:@".."]) return @"";
    return clean;
}

@implementation KamoUploadedFile

- (instancetype)initWithFieldName:(NSString *)fieldName
                         filename:(NSString *)filename
                      contentType:(NSString *)contentType
                             data:(NSData *)data {
    if ((self = [super init])) {
        _fieldName = [fieldName copy];
        if (filename != nil) {
            NSRange slash = [filename rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\"]
                                                      options:NSBackwardsSearch];
            if (slash.location != NSNotFound) filename = [filename substringFromIndex:slash.location + 1];
            filename = KamoCleanUploadFilename(filename);
        }
        _filename = [filename copy];
        _contentType = [contentType copy];
        _data = data ?: [NSData data];
    }
    return self;
}

- (NSUInteger)size {
    return self.data.length;
}

- (NSString *)extensionName {
    return self.filename.pathExtension.lowercaseString ?: @"";
}

- (BOOL)moveToPath:(NSString *)path error:(NSError **)error {
    if ([path rangeOfString:[NSString stringWithFormat:@"%C", (unichar)0]].location != NSNotFound) {
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteInvalidFileNameError
                                     userInfo:@{NSLocalizedDescriptionKey: @"The path contains a NUL character."}];
        }
        return NO;
    }
    NSString *dir = [path stringByDeletingLastPathComponent];
    if (dir.length > 0 &&
        ![[NSFileManager defaultManager] createDirectoryAtPath:dir
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:error]) {
        return NO;
    }
    return [self.data writeToFile:path options:NSDataWritingAtomic error:error];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoUploadedFile %@ %@ (%@, %lu bytes)>",
            self.fieldName, self.filename, self.contentType, (unsigned long)self.data.length];
}

@end

#pragma mark - Accept header

typedef struct {
    double q;
    int specificity; // 0 = */*, 1 = type/*, 2 = type/subtype, -1 = no match
    NSInteger order;
} KamoAcceptMatch;

@interface KamoAcceptRange : NSObject
@property (nonatomic, copy) NSString *type;
@property (nonatomic, copy) NSString *subtype;
@property (nonatomic) double q;
@property (nonatomic) NSInteger order;
@end

@implementation KamoAcceptRange
@end

static NSString *KamoExpandMIMEShortcut(NSString *mime) {
    NSString *lower = mime.lowercaseString;
    static NSDictionary *shortcuts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shortcuts = @{ @"json": @"application/json", @"html": @"text/html",
                       @"text": @"text/plain", @"plist": @"application/x-plist",
                       @"xml": @"application/xml" };
    });
    return shortcuts[lower] ?: lower;
}

static NSArray<KamoAcceptRange *> *KamoParseAccept(NSString *header) {
    NSMutableArray *ranges = [NSMutableArray array];
    NSInteger order = 0;
    for (NSString *part in [header componentsSeparatedByString:@","]) {
        NSDictionary<NSString *, NSString *> *params;
        NSString *main = [KamoParseHeaderParameters(part, &params) lowercaseString];
        NSRange slash = [main rangeOfString:@"/"];
        if (main.length == 0) continue;
        KamoAcceptRange *range = [KamoAcceptRange new];
        if (slash.location == NSNotFound) {
            if (![main isEqualToString:@"*"]) continue;
            range.type = @"*";
            range.subtype = @"*";
        } else {
            range.type = [main substringToIndex:slash.location];
            range.subtype = [main substringFromIndex:slash.location + 1];
        }
        double q = 1.0;
        NSString *qs = params[@"q"];
        if (qs != nil) {
            q = qs.doubleValue;
            if (q != q || q < 0) q = 0;
            if (q > 1) q = 1;
        }
        range.q = q;
        range.order = order++;
        [ranges addObject:range];
    }
    return ranges;
}

static KamoAcceptMatch KamoMatchAccept(NSArray<KamoAcceptRange *> *ranges, NSString *mime) {
    KamoAcceptMatch best = { 0, -1, NSIntegerMax };
    NSRange slash = [mime rangeOfString:@"/"];
    if (slash.location == NSNotFound) return best;
    NSString *type = [mime substringToIndex:slash.location];
    NSString *subtype = [mime substringFromIndex:slash.location + 1];
    for (KamoAcceptRange *r in ranges) {
        int spec;
        if ([r.type isEqualToString:type] && [r.subtype isEqualToString:subtype]) spec = 2;
        else if ([r.type isEqualToString:type] && [r.subtype isEqualToString:@"*"]) spec = 1;
        else if ([r.type isEqualToString:@"*"] && [r.subtype isEqualToString:@"*"]) spec = 0;
        else continue;
        if (spec > best.specificity) {
            best = (KamoAcceptMatch){ r.q, spec, r.order };
        }
    }
    return best;
}

// > 0 if a is preferred over b.
static int KamoCompareAcceptMatch(KamoAcceptMatch a, KamoAcceptMatch b) {
    BOOL aOK = a.specificity >= 0 && a.q > 0, bOK = b.specificity >= 0 && b.q > 0;
    if (aOK != bOK) return aOK ? 1 : -1;
    if (!aOK) return 0;
    if (a.q != b.q) return a.q > b.q ? 1 : -1;
    if (a.specificity != b.specificity) return a.specificity > b.specificity ? 1 : -1;
    if (a.order != b.order) return a.order < b.order ? 1 : -1;
    return 0;
}

#pragma mark - KamoRequest

@interface KamoRequest ()
@property (nonatomic, copy, readwrite) NSString *target;
@property (nonatomic, copy, readwrite) NSString *path;
@property (nonatomic, copy, readwrite) NSString *queryString;
@property (nonatomic, copy, readwrite) NSDictionary<NSString *, NSString *> *headers;
@property (nonatomic, strong, readwrite) NSData *body;
@end

@implementation KamoRequest {
    NSLock *_lock;
    BOOL _bodyParsed;
    id _parsedBody;
    NSError *_bodyParseError;
    NSArray<KamoUploadedFile *> *_allFiles;
    NSDictionary *_query;
    NSDictionary *_cookies;
    NSArray<KamoAcceptRange *> *_acceptRanges;
}

- (instancetype)init {
    return [self initWithMethod:@"GET" target:@"/" headers:nil body:nil];
}

- (instancetype)initWithMethod:(NSString *)method
                        target:(NSString *)target
                       headers:(NSDictionary<NSString *, NSString *> *)headers
                          body:(NSData *)body {
    if ((self = [super init])) {
        _lock = [NSLock new];
        _method = [method.uppercaseString copy] ?: @"GET";
        _target = [target copy] ?: @"/";
        _httpVersion = @"HTTP/1.1";
        _body = [body copy] ?: [NSData data];

        NSMutableDictionary *lower = [NSMutableDictionary dictionaryWithCapacity:headers.count];
        for (NSString *name in headers) {
            NSString *key = name.lowercaseString;
            NSString *value = headers[name];
            if (![value isKindOfClass:[NSString class]]) value = [value description];
            NSString *existing = lower[key];
            lower[key] = existing ? [NSString stringWithFormat:@"%@, %@", existing, value] : value;
        }
        _headers = [lower copy];
        [self splitTarget];
    }
    return self;
}

+ (instancetype)requestWithMethod:(NSString *)method target:(NSString *)target {
    return [[self alloc] initWithMethod:method target:target headers:nil body:nil];
}

- (void)splitTarget {
    NSString *target = _target;
    NSRange hash = [target rangeOfString:@"#"];
    if (hash.location != NSNotFound) target = [target substringToIndex:hash.location];

    // absolute-form: "http://host/path?q"
    NSRange scheme = [target rangeOfString:@"://"];
    if (scheme.location != NSNotFound && ![target hasPrefix:@"/"]) {
        NSUInteger start = scheme.location + 3;
        NSRange slash = [target rangeOfString:@"/" options:0 range:NSMakeRange(start, target.length - start)];
        NSRange question = [target rangeOfString:@"?" options:0 range:NSMakeRange(start, target.length - start)];
        if (slash.location == NSNotFound || (question.location != NSNotFound && question.location < slash.location)) {
            target = question.location == NSNotFound ? @"/" : [@"/" stringByAppendingString:[target substringFromIndex:question.location]];
        } else {
            target = [target substringFromIndex:slash.location];
        }
    }

    NSRange question = [target rangeOfString:@"?"];
    NSString *rawPath = question.location == NSNotFound ? target : [target substringToIndex:question.location];
    _queryString = question.location == NSNotFound ? @"" : [target substringFromIndex:question.location + 1];
    NSString *path = KamoPercentDecode(rawPath, NO);
    if (![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path];
    _path = [path copy];
    _rawPath = [rawPath hasPrefix:@"/"] ? [rawPath copy] : [@"/" stringByAppendingString:rawPath];
}

#pragma mark Headers

- (NSString *)header:(NSString *)name {
    return _headers[name.lowercaseString];
}

- (NSString *)contentType {
    NSString *value = _headers[@"content-type"];
    if (value == nil) return nil;
    NSString *main = KamoParseHeaderParameters(value, NULL).lowercaseString;
    return main.length ? main : nil;
}

- (NSString *)host {
    return _headers[@"host"];
}

- (BOOL)keepAlive {
    NSString *connection = _headers[@"connection"].lowercaseString;
    BOOL close = NO, keep = NO;
    for (NSString *token in [connection componentsSeparatedByString:@","]) {
        NSString *t = [token stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([t isEqualToString:@"close"]) close = YES;
        if ([t isEqualToString:@"keep-alive"]) keep = YES;
    }
    if (close) return NO;
    if ([self.httpVersion isEqualToString:@"HTTP/1.0"]) return keep;
    return YES;
}

static NSArray<NSString *> *KamoTrustedProxies;

+ (NSArray<NSString *> *)trustedProxies {
    @synchronized (self) {
        return KamoTrustedProxies ?: @[ @"127.0.0.1", @"::1" ];
    }
}

+ (void)setTrustedProxies:(NSArray<NSString *> *)proxies {
    @synchronized (self) {
        KamoTrustedProxies = [proxies copy];
    }
}

static NSString *KamoNormalizeAddress(NSString *address) {
    NSString *a = [address stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([a hasPrefix:@"::ffff:"] && [a rangeOfString:@"."].location != NSNotFound) a = [a substringFromIndex:7];
    return a;
}

static BOOL KamoIsTrusted(NSString *address, NSArray<NSString *> *trusted) {
    if (address.length == 0) return NO;
    if ([trusted containsObject:@"*"]) return YES;
    NSString *a = KamoNormalizeAddress(address);
    for (NSString *entry in trusted) {
        if ([KamoNormalizeAddress(entry) isEqualToString:a]) return YES;
    }
    return NO;
}

- (NSString *)ip {
    NSString *remote = self.remoteAddress;
    NSArray<NSString *> *trusted = [KamoRequest trustedProxies];
    NSString *forwarded = _headers[@"x-forwarded-for"];
    if (forwarded.length == 0 || !KamoIsTrusted(remote, trusted)) return remote;

    NSArray<NSString *> *hops = [forwarded componentsSeparatedByString:@","];
    NSString *leftmost = nil;
    for (NSString *hop in hops.reverseObjectEnumerator) {
        NSString *address = KamoNormalizeAddress(hop);
        if (address.length == 0) continue;
        leftmost = address;
        if (!KamoIsTrusted(address, trusted)) return address;
    }
    return leftmost ?: remote;
}

#pragma mark Query and body

- (NSDictionary<NSString *, id> *)query {
    [_lock lock];
    if (_query == nil) _query = KamoParseQueryString(_queryString);
    NSDictionary *query = _query;
    [_lock unlock];
    return query;
}

- (void)parseBodyIfNeeded {
    [_lock lock];
    if (!_bodyParsed) {
        _bodyParsed = YES;
        @try {
            [self parseBody];
        } @catch (NSException *e) {
            _parsedBody = nil;
            _bodyParseError = [NSError errorWithDomain:@"KamoHTTP" code:400
                                              userInfo:@{ NSLocalizedDescriptionKey: e.reason ?: @"Invalid body" }];
        }
    }
    [_lock unlock];
}

// Containers nested deeper than this are refused before parsing: the
// recursive parsers of GNUstep overflow the stack on a few hundred kilobytes
// of "[[[[...", which would crash the whole server.
static const NSUInteger KamoBodyMaxDepth = 256;

static BOOL KamoJSONDepthIsReasonable(NSData *data) {
    const unsigned char *bytes = data.bytes;
    NSUInteger length = data.length, depth = 0;
    BOOL inString = NO, escaped = NO;
    for (NSUInteger i = 0; i < length; i++) {
        unsigned char c = bytes[i];
        if (inString) {
            if (escaped) escaped = NO;
            else if (c == '\\') escaped = YES;
            else if (c == '"') inString = NO;
        } else if (c == '"') {
            inString = YES;
        } else if (c == '[' || c == '{') {
            if (++depth > KamoBodyMaxDepth) return NO;
        } else if ((c == ']' || c == '}') && depth > 0) {
            depth--;
        }
    }
    return YES;
}

static BOOL KamoMatchesTag(const unsigned char *bytes, NSUInteger length, NSUInteger at, const char *name) {
    size_t n = strlen(name);
    if (at + n > length || memcmp(bytes + at, name, n) != 0) return NO;
    if (at + n == length) return YES;
    unsigned char next = bytes[at + n];
    return next == '>' || next == '/' || next == ' ' || next == '\t' || next == '\r' || next == '\n';
}

// XML property lists: counts <array> and <dict> elements. Binary plists are
// checked by the parser itself (object references, not nesting).
static BOOL KamoPlistDepthIsReasonable(NSData *data) {
    const unsigned char *bytes = data.bytes;
    NSUInteger length = data.length, depth = 0;
    if (length >= 6 && memcmp(bytes, "bplist", 6) == 0) return YES;
    for (NSUInteger i = 0; i + 1 < length; i++) {
        if (bytes[i] != '<') continue;
        BOOL closing = bytes[i + 1] == '/';
        NSUInteger at = i + (closing ? 2 : 1);
        if (!KamoMatchesTag(bytes, length, at, "array") && !KamoMatchesTag(bytes, length, at, "dict")) continue;
        if (closing) {
            if (depth > 0) depth--;
            continue;
        }
        NSUInteger end = at;
        while (end < length && bytes[end] != '>') end++;
        if (end > at && end < length && bytes[end - 1] == '/') continue;
        if (++depth > KamoBodyMaxDepth) return NO;
    }
    return YES;
}

- (void)parseBody {
    _allFiles = @[];
    if (_body.length == 0) return;
    NSString *type = self.contentType;
    NSError *error = nil;

    if (([self isJSON] && !KamoJSONDepthIsReasonable(_body)) || ([self isPlist] && !KamoPlistDepthIsReasonable(_body))) {
        _bodyParseError = [NSError errorWithDomain:@"KamoHTTP" code:400
                                          userInfo:@{ NSLocalizedDescriptionKey: @"Request body is nested too deeply" }];
        return;
    }
    if ([self isJSON]) {
        _parsedBody = [NSJSONSerialization JSONObjectWithData:_body options:NSJSONReadingAllowFragments error:&error];
    } else if ([self isPlist]) {
        _parsedBody = [NSPropertyListSerialization propertyListWithData:_body
                                                                options:NSPropertyListImmutable
                                                                 format:NULL
                                                                  error:&error];
    } else if ([type isEqualToString:@"application/x-www-form-urlencoded"]) {
        NSString *string = [[NSString alloc] initWithData:_body encoding:NSUTF8StringEncoding]
                        ?: [[NSString alloc] initWithData:_body encoding:NSISOLatin1StringEncoding];
        _parsedBody = KamoParseQueryString(string);
    } else if ([type isEqualToString:@"multipart/form-data"]) {
        NSDictionary<NSString *, NSString *> *params;
        KamoParseHeaderParameters(_headers[@"content-type"], &params);
        NSArray<KamoUploadedFile *> *files = nil;
        _parsedBody = KamoParseMultipart(_body, params[@"boundary"], &files, &error);
        _allFiles = files ?: @[];
    } else {
        return;
    }

    if (_parsedBody == nil) {
        _bodyParseError = error ?: [NSError errorWithDomain:@"KamoHTTP" code:400
                                                   userInfo:@{ NSLocalizedDescriptionKey: @"Invalid request body" }];
    }
}

- (id)parsedBody {
    [self parseBodyIfNeeded];
    return _parsedBody;
}

- (NSError *)bodyParseError {
    [self parseBodyIfNeeded];
    return _bodyParseError;
}

- (NSArray<KamoUploadedFile *> *)allFiles {
    [self parseBodyIfNeeded];
    return _allFiles ?: @[];
}

- (NSDictionary<NSString *, KamoUploadedFile *> *)files {
    NSMutableDictionary *files = [NSMutableDictionary dictionary];
    for (KamoUploadedFile *file in self.allFiles) files[file.fieldName] = file;
    return [files copy];
}

- (KamoUploadedFile *)file:(NSString *)fieldName {
    return [self filesForField:fieldName].lastObject;
}

- (NSArray<KamoUploadedFile *> *)filesForField:(NSString *)fieldName {
    NSMutableArray *out = [NSMutableArray array];
    for (KamoUploadedFile *file in self.allFiles) {
        if ([file.fieldName isEqualToString:fieldName]) [out addObject:file];
    }
    return out;
}

- (NSDictionary<NSString *, id> *)all {
    NSMutableDictionary *all = [self.query mutableCopy];
    id body = self.parsedBody;
    if ([body isKindOfClass:[NSDictionary class]]) {
        for (id key in body) {
            if ([key isKindOfClass:[NSString class]]) all[key] = body[key];
        }
    }
    return [all copy];
}

static id KamoValueAtKeyPath(id root, NSString *keyPath) {
    id current = root;
    for (NSString *segment in [keyPath componentsSeparatedByString:@"."]) {
        if ([current isKindOfClass:[NSDictionary class]]) {
            current = current[segment];
        } else if ([current isKindOfClass:[NSArray class]]) {
            NSInteger index = segment.integerValue;
            BOOL numeric = segment.length > 0 &&
                [segment rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
            if (!numeric || index < 0 || index >= (NSInteger)[current count]) return nil;
            current = current[index];
        } else {
            return nil;
        }
        if (current == nil) return nil;
    }
    return current;
}

- (id)input:(NSString *)key {
    return [self input:key default:nil];
}

- (id)input:(NSString *)key default:(id)defaultValue {
    NSDictionary *all = self.all;
    id value = all[key];
    if (value == nil && [key rangeOfString:@"."].location != NSNotFound) value = KamoValueAtKeyPath(all, key);
    return value ?: defaultValue;
}

- (NSDictionary<NSString *, id> *)only:(NSArray<NSString *> *)keys {
    NSDictionary *all = self.all;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        id value = all[key] ?: KamoValueAtKeyPath(all, key);
        if (value != nil) out[key] = value;
    }
    return [out copy];
}

// Removes the value at `segments` from `container`, copying the containers on
// the way down so the parsed body itself is never mutated.
static id KamoRemovingKeyPath(id container, NSArray<NSString *> *segments, NSUInteger index) {
    NSString *segment = segments[index];
    BOOL last = index + 1 == segments.count;
    if ([container isKindOfClass:[NSDictionary class]]) {
        id child = container[segment];
        if (child == nil) return container;
        NSMutableDictionary *copy = [container mutableCopy];
        if (last) [copy removeObjectForKey:segment];
        else copy[segment] = KamoRemovingKeyPath(child, segments, index + 1);
        return copy;
    }
    if ([container isKindOfClass:[NSArray class]]) {
        BOOL numeric = segment.length > 0 &&
            [segment rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
        NSInteger position = segment.integerValue;
        if (!numeric || position < 0 || position >= (NSInteger)[container count]) return container;
        NSMutableArray *copy = [container mutableCopy];
        if (last) [copy removeObjectAtIndex:(NSUInteger)position];
        else copy[(NSUInteger)position] = KamoRemovingKeyPath(copy[(NSUInteger)position], segments, index + 1);
        return copy;
    }
    return container;
}

- (NSDictionary<NSString *, id> *)except:(NSArray<NSString *> *)keys {
    NSMutableDictionary *all = [self.all mutableCopy];
    for (NSString *key in keys) {
        if (all[key] != nil || [key rangeOfString:@"."].location == NSNotFound) {
            [all removeObjectForKey:key];
        } else {
            all = [KamoRemovingKeyPath(all, [key componentsSeparatedByString:@"."], 0) mutableCopy];
        }
    }
    return [all copy];
}

#pragma mark Cookies

- (NSDictionary<NSString *, NSString *> *)cookies {
    [_lock lock];
    if (_cookies == nil) _cookies = [KamoCookie parseCookieHeader:_headers[@"cookie"]];
    NSDictionary *cookies = _cookies;
    [_lock unlock];
    return cookies;
}

- (NSString *)cookie:(NSString *)name {
    return self.cookies[name];
}

#pragma mark Content negotiation

- (BOOL)isJSON {
    NSString *type = self.contentType;
    return [type isEqualToString:@"application/json"] || [type hasSuffix:@"+json"] ||
           [type isEqualToString:@"text/json"];
}

- (BOOL)isPlist {
    NSString *type = self.contentType;
    return [type isEqualToString:@"application/x-plist"] || [type isEqualToString:@"application/plist"] ||
           [type isEqualToString:@"text/x-plist"];
}

- (BOOL)isForm {
    NSString *type = self.contentType;
    return [type isEqualToString:@"application/x-www-form-urlencoded"] ||
           [type isEqualToString:@"multipart/form-data"];
}

- (NSArray<KamoAcceptRange *> *)acceptRanges {
    [_lock lock];
    if (_acceptRanges == nil) {
        NSString *accept = _headers[@"accept"];
        _acceptRanges = accept.length ? KamoParseAccept(accept) : @[];
    }
    NSArray *ranges = _acceptRanges;
    [_lock unlock];
    return ranges;
}

- (BOOL)accepts:(NSString *)mimeType {
    if (_headers[@"accept"].length == 0) return YES;
    KamoAcceptMatch match = KamoMatchAccept(self.acceptRanges, KamoExpandMIMEShortcut(mimeType));
    return match.specificity >= 0 && match.q > 0;
}

- (BOOL)wantsJSON {
    NSString *requestedWith = _headers[@"x-requested-with"];
    if (requestedWith && [requestedWith caseInsensitiveCompare:@"XMLHttpRequest"] == NSOrderedSame) return YES;
    if (_headers[@"accept"].length == 0) return NO;
    NSArray *ranges = self.acceptRanges;
    KamoAcceptMatch json = KamoMatchAccept(ranges, @"application/json");
    KamoAcceptMatch html = KamoMatchAccept(ranges, @"text/html");
    return KamoCompareAcceptMatch(json, html) > 0;
}

- (BOOL)wantsPlist {
    if (_headers[@"accept"].length == 0) return NO;
    NSArray *ranges = self.acceptRanges;
    KamoAcceptMatch plist = { 0, -1, NSIntegerMax };
    for (NSString *type in @[ @"application/x-plist", @"application/plist", @"text/x-plist" ]) {
        KamoAcceptMatch m = KamoMatchAccept(ranges, type);
        if (m.specificity == 2 && KamoCompareAcceptMatch(m, plist) > 0) plist = m;
    }
    if (plist.specificity != 2 || plist.q <= 0) return NO;
    return KamoCompareAcceptMatch(plist, KamoMatchAccept(ranges, @"application/json")) > 0 &&
           KamoCompareAcceptMatch(plist, KamoMatchAccept(ranges, @"text/html")) > 0;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoRequest %@ %@>", self.method, self.target];
}

@end

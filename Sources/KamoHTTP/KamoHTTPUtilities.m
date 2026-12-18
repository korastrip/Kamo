#import "KamoHTTPUtilities.h"
#import "KamoHTTPInternal.h"

#import <objc/runtime.h>

#include <math.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#pragma mark Percent encoding

static int KamoHexValue(unsigned char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static NSString *KamoStringFromBytes(const void *bytes, NSUInteger length) {
    NSString *s = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    if (s == nil) {
        s = [[NSString alloc] initWithBytes:bytes length:length encoding:NSISOLatin1StringEncoding];
    }
    return s ?: @"";
}

NSString *KamoPercentDecode(NSString *string, BOOL plusAsSpace) {
    if (string.length == 0) return @"";
    NSData *utf8 = [string dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    const unsigned char *in = utf8.bytes;
    NSUInteger len = utf8.length;

    BOOL needsWork = NO;
    for (NSUInteger i = 0; i < len; i++) {
        if (in[i] == '%' || (plusAsSpace && in[i] == '+')) { needsWork = YES; break; }
    }
    if (!needsWork) return [string copy];

    NSMutableData *out = [NSMutableData dataWithLength:len];
    unsigned char *o = out.mutableBytes;
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < len; i++) {
        unsigned char c = in[i];
        if (c == '%' && i + 2 < len) {
            int hi = KamoHexValue(in[i + 1]), lo = KamoHexValue(in[i + 2]);
            if (hi >= 0 && lo >= 0) {
                o[n++] = (unsigned char)(hi * 16 + lo);
                i += 2;
                continue;
            }
        }
        o[n++] = (plusAsSpace && c == '+') ? ' ' : c;
    }
    return KamoStringFromBytes(o, n);
}

NSString *KamoPercentEncode(NSString *string) {
    static const char hex[] = "0123456789ABCDEF";
    NSData *utf8 = [string dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    const unsigned char *in = utf8.bytes;
    NSMutableString *out = [NSMutableString stringWithCapacity:utf8.length];
    for (NSUInteger i = 0; i < utf8.length; i++) {
        unsigned char c = in[i];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
            c == '-' || c == '.' || c == '_' || c == '~') {
            [out appendFormat:@"%c", c];
        } else {
            [out appendFormat:@"%%%c%c", hex[c >> 4], hex[c & 15]];
        }
    }
    return out;
}

#pragma mark Query strings

static const NSUInteger KamoQueryMaxDepth = 5;
static const NSUInteger KamoQueryMaxPairs = 1000;
static const NSUInteger KamoQueryMaxArrayIndex = 1000;

// Splits "user[address][city]" into root "user" and segments
// ["address", "city"]. "tags[]" gives ["" ]. Malformed keys stay literal.
static NSString *KamoSplitQueryKey(NSString *key, NSArray<NSString *> **segmentsOut) {
    *segmentsOut = @[];
    NSRange open = [key rangeOfString:@"["];
    if (open.location == NSNotFound || open.location == 0) return key;

    NSString *root = [key substringToIndex:open.location];
    NSMutableArray<NSString *> *segments = [NSMutableArray array];
    NSUInteger i = open.location;
    NSUInteger length = key.length;
    while (i < length && [key characterAtIndex:i] == '[') {
        NSRange close = [key rangeOfString:@"]" options:0 range:NSMakeRange(i + 1, length - i - 1)];
        if (close.location == NSNotFound) return key;
        if (segments.count == KamoQueryMaxDepth) {
            // Too deep: the rest becomes one literal segment, like qs does.
            [segments addObject:[key substringFromIndex:i]];
            *segmentsOut = segments;
            return root;
        }
        [segments addObject:[key substringWithRange:NSMakeRange(i + 1, close.location - i - 1)]];
        i = close.location + 1;
    }
    if (i != length) return key;
    *segmentsOut = segments;
    return root;
}

static void KamoQueryInsert(NSMutableDictionary *dict, NSString *key, NSArray<NSString *> *rest, NSString *value) {
    if (rest.count == 0) {
        id existing = dict[key];
        if (existing == nil) {
            dict[key] = value;
        } else if ([existing isKindOfClass:[NSMutableArray class]]) {
            [existing addObject:value];
        } else if ([existing isKindOfClass:[NSString class]]) {
            dict[key] = [NSMutableArray arrayWithObjects:existing, value, nil];
        } else {
            dict[key] = value;
        }
        return;
    }

    NSString *segment = rest[0];
    NSArray<NSString *> *tail = [rest subarrayWithRange:NSMakeRange(1, rest.count - 1)];

    if (segment.length == 0) {
        id existing = dict[key];
        NSMutableArray *array;
        if ([existing isKindOfClass:[NSMutableArray class]]) {
            array = existing;
        } else {
            array = [NSMutableArray array];
            if ([existing isKindOfClass:[NSString class]]) [array addObject:existing];
            dict[key] = array;
        }
        if (tail.count == 0) {
            [array addObject:value];
        } else {
            NSMutableDictionary *child = [NSMutableDictionary dictionary];
            KamoQueryInsert(child, tail[0], [tail subarrayWithRange:NSMakeRange(1, tail.count - 1)], value);
            [array addObject:child];
        }
        return;
    }

    id existing = dict[key];
    NSMutableDictionary *child;
    if ([existing isKindOfClass:[NSMutableDictionary class]]) {
        child = existing;
    } else {
        child = [NSMutableDictionary dictionary];
        dict[key] = child;
    }
    KamoQueryInsert(child, segment, tail, value);
}

static BOOL KamoIsArrayIndex(NSString *key, NSUInteger *index) {
    if (key.length == 0 || key.length > 4) return NO;
    NSUInteger v = 0;
    for (NSUInteger i = 0; i < key.length; i++) {
        unichar c = [key characterAtIndex:i];
        if (c < '0' || c > '9') return NO;
        v = v * 10 + (c - '0');
    }
    if (key.length > 1 && [key characterAtIndex:0] == '0') return NO;
    if (v > KamoQueryMaxArrayIndex) return NO;
    *index = v;
    return YES;
}

// Converts the mutable tree into immutable collections, turning
// integer-keyed dictionaries into arrays.
static id KamoQueryFreeze(id node) {
    if ([node isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:[node count]];
        for (id item in node) [out addObject:KamoQueryFreeze(item)];
        return [out copy];
    }
    if ([node isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = node;
        BOOL allIndices = dict.count > 0;
        for (NSString *key in dict) {
            NSUInteger idx;
            if (!KamoIsArrayIndex(key, &idx)) { allIndices = NO; break; }
        }
        if (allIndices) {
            NSArray *keys = [dict.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
                NSInteger x = a.integerValue, y = b.integerValue;
                return x < y ? NSOrderedAscending : (x > y ? NSOrderedDescending : NSOrderedSame);
            }];
            NSMutableArray *out = [NSMutableArray arrayWithCapacity:keys.count];
            for (NSString *key in keys) [out addObject:KamoQueryFreeze(dict[key])];
            return [out copy];
        }
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:dict.count];
        for (NSString *key in dict) out[key] = KamoQueryFreeze(dict[key]);
        return [out copy];
    }
    return node;
}

NSDictionary<NSString *, id> *KamoParseQueryString(NSString *query) {
    if (query.length == 0) return @{};
    NSMutableDictionary *root = [NSMutableDictionary dictionary];
    NSUInteger pairs = 0;
    for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
        if (pair.length == 0) continue;
        if (++pairs > KamoQueryMaxPairs) break;
        NSRange eq = [pair rangeOfString:@"="];
        NSString *rawKey = eq.location == NSNotFound ? pair : [pair substringToIndex:eq.location];
        NSString *rawValue = eq.location == NSNotFound ? @"" : [pair substringFromIndex:eq.location + 1];
        NSString *key = KamoPercentDecode(rawKey, YES);
        if (key.length == 0) continue;
        NSString *value = KamoPercentDecode(rawValue, YES);
        NSArray<NSString *> *segments;
        NSString *base = KamoSplitQueryKey(key, &segments);
        KamoQueryInsert(root, base, segments, value);
    }
    return KamoQueryFreeze(root);
}

static NSString *KamoQueryScalar(id value) {
    if ([value isKindOfClass:[NSString class]]) return value;
    if (value == nil || value == [NSNull null]) return @"";
    if ([value isKindOfClass:[NSNumber class]]) {
        if ([value class] == [@YES class] && [@YES class] != [@1 class]) {
            return [value boolValue] ? @"true" : @"false";
        }
        return [value stringValue];
    }
    return [value description];
}

static void KamoQueryAppend(NSMutableArray<NSString *> *parts, NSString *prefix, id value) {
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSArray *keys = [[value allKeys] sortedArrayUsingSelector:@selector(compare:)];
        for (id key in keys) {
            NSString *k = [NSString stringWithFormat:@"%@[%@]", prefix, KamoQueryScalar(key)];
            KamoQueryAppend(parts, k, value[key]);
        }
    } else if ([value isKindOfClass:[NSArray class]]) {
        NSString *k = [prefix stringByAppendingString:@"[]"];
        for (id item in value) KamoQueryAppend(parts, k, item);
    } else {
        [parts addObject:[NSString stringWithFormat:@"%@=%@",
                          KamoPercentEncode(prefix), KamoPercentEncode(KamoQueryScalar(value))]];
    }
}

NSString *KamoBuildQueryString(NSDictionary<NSString *, id> *parameters) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSArray *keys = [parameters.allKeys sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        return [KamoQueryScalar(a) compare:KamoQueryScalar(b)];
    }];
    for (id key in keys) KamoQueryAppend(parts, KamoQueryScalar(key), parameters[key]);
    return [parts componentsJoinedByString:@"&"];
}

#pragma mark Dates

// Proleptic Gregorian UTC breakdown (Howard Hinnant's civil_from_days).
// gmtime_r would do, but Apple's checks the time zone database under a global
// lock on every call, which serializes the request path (Date header).
static void KamoUTCTime(int64_t secs, struct tm *tm) {
    int64_t days = secs / 86400, rem = secs % 86400;
    if (rem < 0) {
        rem += 86400;
        days--;
    }
    memset(tm, 0, sizeof *tm);
    tm->tm_hour = (int)(rem / 3600);
    tm->tm_min = (int)(rem % 3600 / 60);
    tm->tm_sec = (int)(rem % 60);
    tm->tm_wday = (int)((days % 7 + 11) % 7); // 1970-01-01 was a Thursday
    int64_t z = days + 719468;
    int64_t era = (z >= 0 ? z : z - 146096) / 146097;
    int64_t doe = z - era * 146097;
    int64_t yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    int64_t doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    int64_t mp = (5 * doy + 2) / 153;
    int64_t month = mp < 10 ? mp + 3 : mp - 9;
    int64_t year = yoe + era * 400 + (month <= 2);
    tm->tm_year = (int)(year - 1900);
    tm->tm_mon = (int)(month - 1);
    tm->tm_mday = (int)(doy - (153 * mp + 2) / 5 + 1);
    tm->tm_yday = 0;
}

static void KamoGMTime(NSDate *date, struct tm *tm, int *milliseconds) {
    double t = date.timeIntervalSince1970;
    double whole = floor(t);
    int64_t secs = (int64_t)whole;
    if (milliseconds) {
        int ms = (int)llround((t - whole) * 1000.0);
        if (ms >= 1000) { ms = 0; secs += 1; }
        *milliseconds = ms;
    }
    KamoUTCTime(secs, tm);
}

static char *KamoPutDigits(char *p, int value, int width) {
    for (int i = width - 1; i >= 0; i--) {
        p[i] = (char)('0' + value % 10);
        value /= 10;
    }
    return p + width;
}

// Writes the 29 bytes of an IMF-fixdate. NO if the year needs more than 4 digits.
static BOOL KamoFormatHTTPDate(const struct tm *tm, char out[29]) {
    static const char days[] = "SunMonTueWedThuFriSat";
    static const char months[] = "JanFebMarAprMayJunJulAugSepOctNovDec";
    int year = tm->tm_year + 1900;
    if (year < 0 || year > 9999) return NO;
    char *p = out;
    memcpy(p, days + 3 * (tm->tm_wday % 7), 3); p += 3;
    *p++ = ','; *p++ = ' ';
    p = KamoPutDigits(p, tm->tm_mday, 2); *p++ = ' ';
    memcpy(p, months + 3 * (tm->tm_mon % 12), 3); p += 3;
    *p++ = ' ';
    p = KamoPutDigits(p, year, 4); *p++ = ' ';
    p = KamoPutDigits(p, tm->tm_hour, 2); *p++ = ':';
    p = KamoPutDigits(p, tm->tm_min, 2); *p++ = ':';
    p = KamoPutDigits(p, tm->tm_sec, 2);
    memcpy(p, " GMT", 4);
    return YES;
}

static NSString *KamoASCIIString(const char *bytes, NSUInteger length) {
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSASCIIStringEncoding];
}

NSString *KamoHTTPDateString(NSDate *date) {
    struct tm tm;
    KamoGMTime(date, &tm, NULL);
    char buf[64];
    if (KamoFormatHTTPDate(&tm, buf)) return KamoASCIIString(buf, 29);
    static const char *days[] = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
    static const char *months[] = { "Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
    snprintf(buf, sizeof buf, "%s, %02d %s %04d %02d:%02d:%02d GMT",
             days[tm.tm_wday % 7], tm.tm_mday, months[tm.tm_mon % 12], tm.tm_year + 1900,
             tm.tm_hour, tm.tm_min, tm.tm_sec);
    return [NSString stringWithUTF8String:buf];
}

void KamoCurrentHTTPDate(int64_t now, char out[29]) {
    // One formatted date per thread and second: no shared state, no lock.
    static __thread int64_t cachedSecond = INT64_MIN;
    static __thread char cached[29];
    if (now != cachedSecond) {
        struct tm tm;
        KamoUTCTime(now, &tm);
        if (!KamoFormatHTTPDate(&tm, cached)) {
            NSString *fallback = KamoHTTPDateString([NSDate dateWithTimeIntervalSince1970:(double)now]);
            memset(cached, ' ', sizeof cached);
            memcpy(cached, fallback.UTF8String, MIN(strlen(fallback.UTF8String), sizeof cached));
        }
        cachedSecond = now;
    }
    memcpy(out, cached, sizeof cached);
}

NSString *KamoISO8601String(NSDate *date) {
    struct tm tm;
    int ms = 0;
    KamoGMTime(date, &tm, &ms);
    int year = tm.tm_year + 1900;
    char buf[64];
    if (year >= 0 && year <= 9999) {
        char *p = buf;
        p = KamoPutDigits(p, year, 4); *p++ = '-';
        p = KamoPutDigits(p, tm.tm_mon + 1, 2); *p++ = '-';
        p = KamoPutDigits(p, tm.tm_mday, 2); *p++ = 'T';
        p = KamoPutDigits(p, tm.tm_hour, 2); *p++ = ':';
        p = KamoPutDigits(p, tm.tm_min, 2); *p++ = ':';
        p = KamoPutDigits(p, tm.tm_sec, 2); *p++ = '.';
        p = KamoPutDigits(p, ms, 3); *p++ = 'Z';
        return KamoASCIIString(buf, (NSUInteger)(p - buf));
    }
    snprintf(buf, sizeof buf, "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
             year, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec, ms);
    return [NSString stringWithUTF8String:buf];
}

#pragma mark HTML escaping

static BOOL KamoIsHTMLSpecial(unichar c) {
    return c == '&' || c == '<' || c == '>' || c == '"' || c == '\'';
}

// Scans the UTF-16 units directly: -rangeOfCharacterFromSet: and repeated
// -appendString: calls cost more than the escaping itself.
NSString *KamoEscapeHTMLText(NSString *string) {
    NSUInteger length = string.length;
    if (length == 0) return string;
    unichar stackBuffer[512];
    unichar *chars = length <= 512 ? stackBuffer : malloc(length * sizeof(unichar));
    if (chars == NULL) return string;
    [string getCharacters:chars range:NSMakeRange(0, length)];
    NSUInteger first = 0;
    while (first < length && !KamoIsHTMLSpecial(chars[first])) first++;
    if (first == length) {
        if (chars != stackBuffer) free(chars);
        return string;
    }
    unichar *out = malloc(length * 6 * sizeof(unichar));
    if (out == NULL) {
        if (chars != stackBuffer) free(chars);
        return string;
    }
    memcpy(out, chars, first * sizeof(unichar));
    NSUInteger n = first;
    for (NSUInteger i = first; i < length; i++) {
        const char *entity;
        switch (chars[i]) {
            case '&': entity = "&amp;"; break;
            case '<': entity = "&lt;"; break;
            case '>': entity = "&gt;"; break;
            case '"': entity = "&quot;"; break;
            case '\'': entity = "&#39;"; break;
            default: out[n++] = chars[i]; continue;
        }
        for (const char *p = entity; *p; p++) out[n++] = (unichar)*p;
    }
    if (chars != stackBuffer) free(chars);
    return [[NSString alloc] initWithCharactersNoCopy:out length:n freeWhenDone:YES];
}

#pragma mark Protocol conformance

// Open-addressing table of immutable entries, published with a CAS and never
// freed: readers need no lock. When a probe run is full the answer is
// computed without caching.
typedef struct {
    Class cls;
    __unsafe_unretained Protocol *protocol;
    BOOL ask;       // the class overrides -conformsToProtocol:
    BOOL conforms;
} KamoConformanceEntry;

enum { KamoConformanceSlots = 4096, KamoConformanceProbes = 16 };
static _Atomic(KamoConformanceEntry *) KamoConformanceTable[KamoConformanceSlots];

static KamoConformanceEntry *KamoNewConformanceEntry(id object, Class cls, Protocol *protocol) {
    KamoConformanceEntry *entry = calloc(1, sizeof *entry);
    if (entry == NULL) return NULL;
    entry->cls = cls;
    entry->protocol = protocol;
    SEL selector = @selector(conformsToProtocol:);
    entry->ask = class_isMetaClass(cls) ||
                 class_getMethodImplementation(cls, selector) !=
                     class_getMethodImplementation([NSObject class], selector);
    entry->conforms = entry->ask ? NO : [object conformsToProtocol:protocol];
    return entry;
}

BOOL KamoConformsToProtocol(__unsafe_unretained id object, __unsafe_unretained Protocol *protocol) {
    if (object == nil || protocol == nil) return NO;
    Class cls = object_getClass(object);
    uint64_t hash = ((uint64_t)(uintptr_t)cls * 0x9E3779B97F4A7C15ULL) ^
                    ((uint64_t)(uintptr_t)(__bridge void *)protocol >> 3);
    hash ^= hash >> 29;
    KamoConformanceEntry *created = NULL;
    for (unsigned i = 0; i < KamoConformanceProbes; i++) {
        _Atomic(KamoConformanceEntry *) *slot = &KamoConformanceTable[(hash + i) & (KamoConformanceSlots - 1)];
        KamoConformanceEntry *entry = atomic_load_explicit(slot, memory_order_acquire);
        if (entry == NULL) {
            if (created == NULL) created = KamoNewConformanceEntry(object, cls, protocol);
            if (created == NULL) break;
            KamoConformanceEntry *expected = NULL;
            if (atomic_compare_exchange_strong_explicit(slot, &expected, created,
                                                        memory_order_acq_rel, memory_order_acquire)) {
                entry = created;
                created = NULL;
            } else {
                entry = expected;
            }
        }
        if (entry->cls == cls && entry->protocol == protocol) {
            BOOL ask = entry->ask, conforms = entry->conforms;
            free(created);
            return ask ? [object conformsToProtocol:protocol] : conforms;
        }
    }
    free(created);
    return [object conformsToProtocol:protocol];
}

#pragma mark MIME types

NSString *KamoMIMETypeForExtension(NSString *extension) {
    static NSDictionary<NSString *, NSString *> *types;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *utf8 = @"; charset=utf-8";
        NSDictionary *text = @{
            @"html": @"text/html", @"htm": @"text/html", @"css": @"text/css",
            @"js": @"text/javascript", @"mjs": @"text/javascript", @"txt": @"text/plain",
            @"csv": @"text/csv", @"md": @"text/markdown", @"xml": @"application/xml",
            @"json": @"application/json", @"map": @"application/json",
            @"webmanifest": @"application/manifest+json", @"svg": @"image/svg+xml",
            @"kamo": @"text/plain", @"ics": @"text/calendar", @"vtt": @"text/vtt",
        };
        NSDictionary *binary = @{
            @"png": @"image/png", @"jpg": @"image/jpeg", @"jpeg": @"image/jpeg",
            @"gif": @"image/gif", @"webp": @"image/webp", @"avif": @"image/avif",
            @"ico": @"image/x-icon", @"bmp": @"image/bmp", @"tif": @"image/tiff",
            @"tiff": @"image/tiff", @"heic": @"image/heic",
            @"woff": @"font/woff", @"woff2": @"font/woff2", @"ttf": @"font/ttf",
            @"otf": @"font/otf", @"eot": @"application/vnd.ms-fontobject",
            @"pdf": @"application/pdf", @"zip": @"application/zip", @"gz": @"application/gzip",
            @"tar": @"application/x-tar", @"7z": @"application/x-7z-compressed",
            @"wasm": @"application/wasm", @"plist": @"application/x-plist",
            @"mp3": @"audio/mpeg", @"wav": @"audio/wav", @"ogg": @"audio/ogg",
            @"m4a": @"audio/mp4", @"flac": @"audio/flac", @"mp4": @"video/mp4",
            @"webm": @"video/webm", @"mov": @"video/quicktime", @"avi": @"video/x-msvideo",
            @"sqlite3": @"application/vnd.sqlite3", @"bin": @"application/octet-stream",
            @"rtf": @"application/rtf", @"doc": @"application/msword",
            @"docx": @"application/vnd.openxmlformats-officedocument.wordprocessingml.document",
            @"xlsx": @"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        };
        NSMutableDictionary *all = [binary mutableCopy];
        for (NSString *ext in text) all[ext] = [text[ext] stringByAppendingString:utf8];
        types = [all copy];
    });
    return types[extension.lowercaseString] ?: @"application/octet-stream";
}

NSString *KamoMIMETypeForPath(NSString *path) {
    return KamoMIMETypeForExtension(path.pathExtension);
}

#pragma mark Header parameters

NSString *KamoParseHeaderParameters(NSString *headerValue, NSDictionary<NSString *, NSString *> **parameters) {
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    NSMutableDictionary *params = [NSMutableDictionary dictionary];
    NSUInteger length = headerValue.length;
    NSUInteger i = 0;

    while (i < length && [headerValue characterAtIndex:i] != ';') i++;
    NSString *main = [[headerValue substringToIndex:i] stringByTrimmingCharactersInSet:ws];

    while (i < length) {
        i++; // skip ';'
        while (i < length && [ws characterIsMember:[headerValue characterAtIndex:i]]) i++;
        NSUInteger nameStart = i;
        while (i < length && [headerValue characterAtIndex:i] != '=' && [headerValue characterAtIndex:i] != ';') i++;
        NSString *name = [[[headerValue substringWithRange:NSMakeRange(nameStart, i - nameStart)]
                           stringByTrimmingCharactersInSet:ws] lowercaseString];
        NSMutableString *value = [NSMutableString string];
        if (i < length && [headerValue characterAtIndex:i] == '=') {
            i++;
            while (i < length && [ws characterIsMember:[headerValue characterAtIndex:i]]) i++;
            if (i < length && [headerValue characterAtIndex:i] == '"') {
                i++;
                while (i < length) {
                    unichar c = [headerValue characterAtIndex:i];
                    if (c == '\\' && i + 1 < length) {
                        [value appendFormat:@"%C", [headerValue characterAtIndex:i + 1]];
                        i += 2;
                        continue;
                    }
                    if (c == '"') { i++; break; }
                    [value appendFormat:@"%C", c];
                    i++;
                }
                while (i < length && [headerValue characterAtIndex:i] != ';') i++;
            } else {
                NSUInteger valueStart = i;
                while (i < length && [headerValue characterAtIndex:i] != ';') i++;
                [value appendString:[[headerValue substringWithRange:NSMakeRange(valueStart, i - valueStart)]
                                     stringByTrimmingCharactersInSet:ws]];
            }
        }
        if (name.length > 0 && params[name] == nil) params[name] = [value copy];
    }
    if (parameters) *parameters = [params copy];
    return main;
}

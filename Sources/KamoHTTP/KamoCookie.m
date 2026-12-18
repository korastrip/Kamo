#import "KamoCookie.h"
#import "KamoHTTPUtilities.h"

#include <stdlib.h>
#include <string.h>

// RFC 6265 cookie-octet, minus '%' which we use as the escape character.
static BOOL KamoIsCookieOctet(unsigned char c) {
    return c == 0x21 || (c >= 0x23 && c <= 0x2B && c != '%') || (c >= 0x2D && c <= 0x3A) ||
           (c >= 0x3C && c <= 0x5B) || (c >= 0x5D && c <= 0x7E);
}

// Built as bytes, not with -appendFormat:, which goes through vfprintf and
// its global locale lock on Apple platforms (once per byte here).
static NSString *KamoEncodeCookieValue(NSString *value) {
    static const char hex[] = "0123456789ABCDEF";
    NSData *utf8 = [value dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    const unsigned char *bytes = utf8.bytes;
    NSUInteger length = utf8.length;
    char *out = malloc(length * 3 + 1);
    if (out == NULL) return @"";
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < length; i++) {
        unsigned char c = bytes[i];
        if (KamoIsCookieOctet(c)) {
            out[n++] = (char)c;
        } else {
            out[n++] = '%';
            out[n++] = hex[c >> 4];
            out[n++] = hex[c & 15];
        }
    }
    return [[NSString alloc] initWithBytesNoCopy:out length:n encoding:NSASCIIStringEncoding freeWhenDone:YES];
}

// Attribute values must not be able to inject other attributes or headers.
static NSString *KamoSanitizeAttribute(NSString *value) {
    NSUInteger length = value.length;
    unichar *chars = malloc((length + 1) * sizeof(unichar));
    if (chars == NULL) return @"";
    [value getCharacters:chars range:NSMakeRange(0, length)];
    NSUInteger n = 0;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = chars[i];
        if (c == ';' || c == '\r' || c == '\n' || c < 0x20 || c == 0x7F) continue;
        chars[n++] = c;
    }
    return [[NSString alloc] initWithCharactersNoCopy:chars length:n freeWhenDone:YES];
}

static NSString *KamoDecimalString(long long value) {
    char digits[24];
    char *p = digits + sizeof digits;
    unsigned long long magnitude = value < 0 ? 0ULL - (unsigned long long)value : (unsigned long long)value;
    do {
        *--p = (char)('0' + magnitude % 10);
        magnitude /= 10;
    } while (magnitude);
    if (value < 0) *--p = '-';
    return [[NSString alloc] initWithBytes:p length:(NSUInteger)(digits + sizeof digits - p)
                                  encoding:NSASCIIStringEncoding];
}

@implementation KamoCookie

- (instancetype)init {
    if ((self = [super init])) {
        _name = @"";
        _value = @"";
        _path = @"/";
        _httpOnly = YES;
        _sameSite = @"Lax";
    }
    return self;
}

+ (instancetype)cookieWithName:(NSString *)name value:(NSString *)value {
    KamoCookie *cookie = [[self alloc] init];
    cookie.name = name;
    cookie.value = value;
    return cookie;
}

- (NSString *)headerValue {
    NSMutableString *out = [NSMutableString stringWithCapacity:128];
    NSString *cookieName = self.name ?: @"";
    NSUInteger nameLength = cookieName.length;
    unichar *nameChars = malloc((nameLength + 1) * sizeof(unichar));
    NSUInteger kept = 0;
    if (nameChars) {
        [cookieName getCharacters:nameChars range:NSMakeRange(0, nameLength)];
        for (NSUInteger i = 0; i < nameLength; i++) {
            unichar c = nameChars[i];
            if (c > 0x20 && c < 0x7F && !strchr("()<>@,;:\\\"/[]?={}", (int)c)) nameChars[kept++] = c;
        }
        [out appendString:[[NSString alloc] initWithCharactersNoCopy:nameChars length:kept freeWhenDone:YES]];
    }
    [out appendString:@"="];
    [out appendString:KamoEncodeCookieValue(self.value ?: @"")];
    if (self.path.length) {
        [out appendString:@"; Path="];
        [out appendString:KamoSanitizeAttribute(self.path)];
    }
    if (self.domain.length) {
        [out appendString:@"; Domain="];
        [out appendString:KamoSanitizeAttribute(self.domain)];
    }
    if (self.maxAge != nil) {
        long long maxAge = self.maxAge.longLongValue;
        [out appendString:@"; Max-Age="];
        [out appendString:KamoDecimalString(maxAge > 0 ? maxAge : 0)];
        if (self.expires == nil) {
            NSDate *expires = maxAge > 0 ? [NSDate dateWithTimeIntervalSinceNow:(NSTimeInterval)maxAge]
                                         : [NSDate dateWithTimeIntervalSince1970:0];
            [out appendString:@"; Expires="];
            [out appendString:KamoHTTPDateString(expires)];
        }
    }
    if (self.expires != nil) {
        [out appendString:@"; Expires="];
        [out appendString:KamoHTTPDateString(self.expires)];
    }
    if (self.secure) [out appendString:@"; Secure"];
    if (self.httpOnly) [out appendString:@"; HttpOnly"];
    if (self.sameSite.length) {
        [out appendString:@"; SameSite="];
        [out appendString:KamoSanitizeAttribute(self.sameSite)];
    }
    return out;
}

+ (NSDictionary<NSString *, NSString *> *)parseCookieHeader:(NSString *)header {
    if (header.length == 0) return @{};
    NSMutableDictionary *cookies = [NSMutableDictionary dictionary];
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    for (NSString *pair in [header componentsSeparatedByString:@";"]) {
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *name = [[pair substringToIndex:eq.location] stringByTrimmingCharactersInSet:ws];
        NSString *value = [[pair substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:ws];
        if (name.length == 0) continue;
        if (value.length >= 2 && [value hasPrefix:@"\""] && [value hasSuffix:@"\""]) {
            value = [value substringWithRange:NSMakeRange(1, value.length - 2)];
        }
        // The first occurrence wins: browsers send the most specific path first.
        if (cookies[name] == nil) cookies[name] = KamoPercentDecode(value, NO);
    }
    return [cookies copy];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoCookie %@>", [self headerValue]];
}

@end

#import "KamoCookie.h"
#import "KamoHTTPUtilities.h"

// RFC 6265 cookie-octet, minus '%' which we use as the escape character.
static BOOL KamoIsCookieOctet(unsigned char c) {
    return c == 0x21 || (c >= 0x23 && c <= 0x2B && c != '%') || (c >= 0x2D && c <= 0x3A) ||
           (c >= 0x3C && c <= 0x5B) || (c >= 0x5D && c <= 0x7E);
}

static NSString *KamoEncodeCookieValue(NSString *value) {
    static const char hex[] = "0123456789ABCDEF";
    NSData *utf8 = [value dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    const unsigned char *bytes = utf8.bytes;
    NSMutableString *out = [NSMutableString stringWithCapacity:utf8.length];
    for (NSUInteger i = 0; i < utf8.length; i++) {
        unsigned char c = bytes[i];
        if (KamoIsCookieOctet(c)) {
            [out appendFormat:@"%c", c];
        } else {
            [out appendFormat:@"%%%c%c", hex[c >> 4], hex[c & 15]];
        }
    }
    return out;
}

// Attribute values must not be able to inject other attributes or headers.
static NSString *KamoSanitizeAttribute(NSString *value) {
    NSMutableString *out = [NSMutableString stringWithCapacity:value.length];
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        if (c == ';' || c == '\r' || c == '\n' || c < 0x20 || c == 0x7F) continue;
        [out appendFormat:@"%C", c];
    }
    return out;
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
    NSMutableString *out = [NSMutableString string];
    NSMutableString *name = [NSMutableString string];
    for (NSUInteger i = 0; i < self.name.length; i++) {
        unichar c = [self.name characterAtIndex:i];
        if (c > 0x20 && c < 0x7F && !strchr("()<>@,;:\\\"/[]?={}", (int)c)) [name appendFormat:@"%C", c];
    }
    [out appendFormat:@"%@=%@", name, KamoEncodeCookieValue(self.value ?: @"")];
    if (self.path.length) [out appendFormat:@"; Path=%@", KamoSanitizeAttribute(self.path)];
    if (self.domain.length) [out appendFormat:@"; Domain=%@", KamoSanitizeAttribute(self.domain)];
    if (self.maxAge != nil) {
        long long maxAge = self.maxAge.longLongValue;
        [out appendFormat:@"; Max-Age=%lld", maxAge > 0 ? maxAge : 0];
        if (self.expires == nil) {
            NSDate *expires = maxAge > 0 ? [NSDate dateWithTimeIntervalSinceNow:(NSTimeInterval)maxAge]
                                         : [NSDate dateWithTimeIntervalSince1970:0];
            [out appendFormat:@"; Expires=%@", KamoHTTPDateString(expires)];
        }
    }
    if (self.expires != nil) [out appendFormat:@"; Expires=%@", KamoHTTPDateString(self.expires)];
    if (self.secure) [out appendString:@"; Secure"];
    if (self.httpOnly) [out appendString:@"; HttpOnly"];
    if (self.sameSite.length) [out appendFormat:@"; SameSite=%@", KamoSanitizeAttribute(self.sameSite)];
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

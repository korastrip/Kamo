#import "KamoViewInternal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

NSString *const KamoViewErrorDomain = @"KamoViewErrorDomain";
NSString *const KamoViewErrorFileKey = @"KamoViewErrorFile";
NSString *const KamoViewErrorLineKey = @"KamoViewErrorLine";

#pragma mark - Errors

@implementation KVException

- (instancetype)initWithCode:(KamoViewErrorCode)code
                        file:(NSString *)file
                        line:(NSUInteger)line
                     message:(NSString *)message {
    NSString *reason = line > 0
        ? [NSString stringWithFormat:@"%@:%lu: %@", file, (unsigned long)line, message]
        : [NSString stringWithFormat:@"%@: %@", file, message];
    self = [super initWithName:@"KamoViewException" reason:reason userInfo:nil];
    if (self) {
        _code = code;
        _file = [file copy];
        _line = line;
        _message = [message copy];
        _trace = [NSMutableArray array];
    }
    return self;
}

- (NSError *)errorValue {
    NSMutableString *description = [NSMutableString stringWithString:self.reason ?: _message];
    for (NSString *entry in _trace) {
        [description appendFormat:@"\n  %@", entry];
    }
    return [NSError errorWithDomain:KamoViewErrorDomain
                               code:_code
                           userInfo:@{
                               NSLocalizedDescriptionKey: [description copy],
                               KamoViewErrorFileKey: _file,
                               KamoViewErrorLineKey: @(_line),
                           }];
}

@end

void KVRaise(KamoViewErrorCode code, NSString *file, NSUInteger line, NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    @throw [[KVException alloc] initWithCode:code file:file line:line message:message];
}

#pragma mark - Safe strings

@implementation KamoViewSafeString

- (instancetype)init {
    return [self initWithString:@""];
}

+ (instancetype)stringWithString:(NSString *)string {
    return [[self alloc] initWithString:string];
}

- (instancetype)initWithString:(NSString *)string {
    if ((self = [super init])) {
        _string = [string copy] ?: @"";
    }
    return self;
}

- (NSString *)renderHTML {
    return _string;
}

- (id)copyWithZone:(NSZone *)zone {
    return self;
}

- (BOOL)isEqual:(id)object {
    return [object isKindOfClass:[KamoViewSafeString class]]
        && [((KamoViewSafeString *)object).string isEqualToString:_string];
}

- (NSUInteger)hash {
    return _string.hash;
}

- (NSString *)description {
    return _string;
}

@end

#pragma mark - Basic values

id KVUnwrap(id value) {
    return value == [NSNull null] ? nil : value;
}

id KVWrap(id value) {
    return value ?: [NSNull null];
}

BOOL KVIsBoolNumber(NSNumber *number) {
    static Class boolClass, intClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        boolClass = [@YES class];
        intClass = [@1 class];
    });
    if (number == (id)@YES || number == (id)@NO) return YES;
    if (boolClass != intClass && [number isKindOfClass:boolClass]) return YES;
    const char *type = number.objCType;
    return type && strcmp(type, "B") == 0;
}

// GNUstep's KVC boxes BOOL getters as plain int numbers, which would print
// as 1/0. Check the getter's declared return type and box a real boolean.
static id KVNormalizeBoolGetter(id object, NSString *key, id value) {
    if (![value isKindOfClass:[NSNumber class]] || KVIsBoolNumber(value)) return value;
    NSString *capitalized = [[key substringToIndex:1].uppercaseString stringByAppendingString:[key substringFromIndex:1]];
    for (NSString *name in @[key, [@"is" stringByAppendingString:capitalized]]) {
        SEL getter = NSSelectorFromString(name);
        if (![object respondsToSelector:getter]) continue;
        const char *type = [object methodSignatureForSelector:getter].methodReturnType;
        if (type && (strcmp(type, @encode(BOOL)) == 0 || strcmp(type, "B") == 0)) {
            return [value boolValue] ? @YES : @NO;
        }
        return value;
    }
    return value;
}

BOOL KVIsIntegralNumber(NSNumber *number) {
    const char *type = number.objCType;
    return type && type[0] && strchr("cCsSiIlLqQB", type[0]) != NULL;
}

static BOOL KVIsUnsignedNumber(NSNumber *number) {
    const char *type = number.objCType;
    return type && type[0] && strchr("CSILQ", type[0]) != NULL;
}

NSString *KVFormatNumber(NSNumber *number) {
    if (KVIsBoolNumber(number)) return number.boolValue ? @"true" : @"false";
    if (KVIsIntegralNumber(number)) {
        if (KVIsUnsignedNumber(number)) {
            return [NSString stringWithFormat:@"%llu", number.unsignedLongLongValue];
        }
        return [NSString stringWithFormat:@"%lld", number.longLongValue];
    }
    double d = number.doubleValue;
    if (isnan(d)) return @"NaN";
    if (isinf(d)) return d > 0 ? @"Infinity" : @"-Infinity";
    if (d == trunc(d) && fabs(d) < 1e21) {
        return [NSString stringWithFormat:@"%.0f", d == 0 ? 0.0 : d];
    }
    // Shortest precision that reads back to the same double, like JavaScript.
    char buffer[64];
    for (int precision = 15; precision <= 17; precision++) {
        snprintf(buffer, sizeof buffer, "%.*g", precision, d);
        if (strtod(buffer, NULL) == d) break;
    }
    return [NSString stringWithUTF8String:buffer];
}

BOOL KVTruthy(id value) {
    value = KVUnwrap(value);
    if (!value) return NO;
    if ([value isKindOfClass:[NSNumber class]]) {
        double d = [value doubleValue];
        return d != 0 && !isnan(d);
    }
    if ([value isKindOfClass:[NSString class]]) return [value length] > 0;
    if ([value isKindOfClass:[KamoViewSafeString class]]) return [(KamoViewSafeString *)value string].length > 0;
    if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSDictionary class]] ||
        [value isKindOfClass:[NSSet class]] || [value isKindOfClass:[NSOrderedSet class]]) {
        return [value count] > 0;
    }
    return YES;
}

NSString *KVStringify(id value, KVRenderState *state) {
    value = KVUnwrap(value);
    if (!value) return @"";
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value conformsToProtocol:@protocol(KamoRenderable)]) return [value renderHTML] ?: @"";
    if ([value isKindOfClass:[NSNumber class]]) return KVFormatNumber(value);
    if ([value isKindOfClass:[NSDate class]]) {
        return state ? [state formatDate:value format:nil] : [value description];
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *parts = [NSMutableArray arrayWithCapacity:[value count]];
        for (id item in value) [parts addObject:KVStringify(item, state)];
        return [parts componentsJoinedByString:@","];
    }
    return [value description] ?: @"";
}

NSString *KVEscapeHTML(NSString *string) {
    static NSCharacterSet *special;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ special = [NSCharacterSet characterSetWithCharactersInString:@"&<>\"'"]; });
    if ([string rangeOfCharacterFromSet:special].location == NSNotFound) return string;

    NSUInteger length = string.length;
    unichar *chars = malloc(sizeof(unichar) * length);
    [string getCharacters:chars range:NSMakeRange(0, length)];
    NSMutableString *out = [NSMutableString stringWithCapacity:length + 16];
    NSUInteger runStart = 0;
    for (NSUInteger i = 0; i < length; i++) {
        NSString *entity = nil;
        switch (chars[i]) {
            case '&': entity = @"&amp;"; break;
            case '<': entity = @"&lt;"; break;
            case '>': entity = @"&gt;"; break;
            case '"': entity = @"&quot;"; break;
            case '\'': entity = @"&#39;"; break;
            default: continue;
        }
        if (i > runStart) {
            [out appendString:[[NSString alloc] initWithCharacters:chars + runStart length:i - runStart]];
        }
        [out appendString:entity];
        runStart = i + 1;
    }
    if (runStart < length) {
        [out appendString:[[NSString alloc] initWithCharacters:chars + runStart length:length - runStart]];
    }
    free(chars);
    return out;
}

#pragma mark - Lookups

// KVC would happily call -release, -dealloc or -copy for keys with those
// names. Refuse the memory-management families and a few lifecycle methods.
static BOOL KVKeyIsForbidden(NSString *key) {
    static NSSet *exact;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        exact = [NSSet setWithObjects:@"dealloc", @"release", @"retain", @"autorelease",
                 @"retainCount", @"finalize", @"zone", nil];
    });
    if (key.length == 0 || [exact containsObject:key]) return YES;
    for (NSString *family in @[@"init", @"copy", @"mutableCopy", @"new", @"alloc"]) {
        if ([key hasPrefix:family]) {
            if (key.length == family.length) return YES;
            unichar next = [key characterAtIndex:family.length];
            if (!(next >= 'a' && next <= 'z')) return YES;
        }
    }
    return NO;
}

static BOOL KVParseIndex(id index, NSInteger *outIndex) {
    if ([index isKindOfClass:[NSNumber class]]) {
        double d = [index doubleValue];
        if (d != trunc(d) || fabs(d) > 1e15) return NO;
        *outIndex = (NSInteger)d;
        return YES;
    }
    if ([index isKindOfClass:[NSString class]]) {
        NSString *s = index;
        if (s.length == 0 || s.length > 15) return NO;
        for (NSUInteger i = 0; i < s.length; i++) {
            unichar c = [s characterAtIndex:i];
            if (c < '0' || c > '9') return NO;
        }
        *outIndex = (NSInteger)s.longLongValue;
        return YES;
    }
    return NO;
}

static BOOL KVIsCollection(id object) {
    return [object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSSet class]] ||
           [object isKindOfClass:[NSOrderedSet class]] || [object isKindOfClass:[NSDictionary class]];
}

id KVMember(id object, NSString *key) {
    object = KVUnwrap(object);
    if (!object || key.length == 0) return nil;

    if ([object isKindOfClass:[NSDictionary class]]) {
        id value = [object objectForKey:key];
        if (value) return value;
        if ([key isEqualToString:@"length"] || [key isEqualToString:@"count"]) return @([object count]);
        return nil;
    }
    if (KVIsCollection(object)) {
        if ([key isEqualToString:@"length"] || [key isEqualToString:@"count"]) return @([object count]);
        NSInteger index;
        if (![object isKindOfClass:[NSSet class]] && KVParseIndex(key, &index)) return KVIndex(object, @(index));
        return nil;
    }
    if ([object isKindOfClass:[NSString class]]) {
        if ([key isEqualToString:@"length"]) return @([object length]);
        return nil;
    }
    if (KVKeyIsForbidden(key)) return nil;
    @try {
        return KVNormalizeBoolGetter(object, key, [object valueForKey:key]);
    } @catch (NSException *e) {
        if ([e.name isEqualToString:NSUndefinedKeyException]) return nil;
        @throw;
    }
}

id KVIndex(id object, id index) {
    object = KVUnwrap(object);
    index = KVUnwrap(index);
    if (!object || !index) return nil;

    if ([object isKindOfClass:[NSArray class]] || [object isKindOfClass:[NSOrderedSet class]]) {
        NSInteger i;
        if (!KVParseIndex(index, &i)) {
            return [index isKindOfClass:[NSString class]] ? KVMember(object, index) : nil;
        }
        if (i < 0 || (NSUInteger)i >= [object count]) return nil;
        return [object objectAtIndex:(NSUInteger)i];
    }
    if ([object isKindOfClass:[NSDictionary class]]) {
        id value = [object objectForKey:index];
        if (!value && [index isKindOfClass:[NSNumber class]]) value = [object objectForKey:KVFormatNumber(index)];
        if (!value && [index isKindOfClass:[NSString class]]) value = KVMember(object, index);
        return value;
    }
    if ([object isKindOfClass:[NSString class]] && [index isKindOfClass:[NSNumber class]]) {
        NSInteger i;
        if (!KVParseIndex(index, &i) || i < 0 || (NSUInteger)i >= [object length]) return nil;
        return [object substringWithRange:[object rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)i]];
    }
    if ([index isKindOfClass:[NSString class]]) return KVMember(object, index);
    return nil;
}

id KVPath(id object, NSString *dottedPath) {
    id current = object;
    for (NSString *segment in [dottedPath componentsSeparatedByString:@"."]) {
        current = KVIndex(current, segment);
        if (!current) return nil;
    }
    return KVUnwrap(current);
}

#pragma mark - Comparisons and conversions

NSNumber *KVToNumber(id value) {
    value = KVUnwrap(value);
    if (!value) return @0;
    if ([value isKindOfClass:[NSNumber class]]) return value;
    if (![value isKindOfClass:[NSString class]]) return nil;

    NSString *s = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0) return @0;
    NSScanner *scanner = [NSScanner scannerWithString:s];
    scanner.charactersToBeSkipped = nil;
    NSCharacterSet *floatMarks = [NSCharacterSet characterSetWithCharactersInString:@".eE"];
    if ([s rangeOfCharacterFromSet:floatMarks].location == NSNotFound) {
        long long ll;
        if ([scanner scanLongLong:&ll] && scanner.isAtEnd) return @(ll);
        scanner.scanLocation = 0;
    }
    double d;
    if ([scanner scanDouble:&d] && scanner.isAtEnd) return @(d);
    return nil;
}

BOOL KVStrictEquals(id a, id b) {
    a = KVUnwrap(a);
    b = KVUnwrap(b);
    if (!a || !b) return a == b;
    return [a isEqual:b];
}

BOOL KVLooseEquals(id a, id b) {
    a = KVUnwrap(a);
    b = KVUnwrap(b);
    if (!a || !b) return a == b;
    BOOL aNumber = [a isKindOfClass:[NSNumber class]], bNumber = [b isKindOfClass:[NSNumber class]];
    if (aNumber && bNumber) return [a isEqualToNumber:b];
    if (aNumber || bNumber) {
        id other = aNumber ? b : a;
        if (![other isKindOfClass:[NSString class]] || [other length] == 0) return NO;
        NSNumber *converted = KVToNumber(other);
        return converted && [(aNumber ? a : b) isEqualToNumber:converted];
    }
    if ([a conformsToProtocol:@protocol(KamoRenderable)] || [b conformsToProtocol:@protocol(KamoRenderable)]) {
        return [KVStringify(a, nil) isEqualToString:KVStringify(b, nil)];
    }
    return [a isEqual:b];
}

BOOL KVIterate(id value, NSArray **items, NSArray **keys) {
    value = KVUnwrap(value);
    if (!value) {
        *items = @[];
        *keys = @[];
        return YES;
    }
    NSArray *list = nil;
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = value;
        NSArray *allKeys = dict.allKeys;
        BOOL allStrings = YES;
        for (id key in allKeys) {
            if (![key isKindOfClass:[NSString class]]) { allStrings = NO; break; }
        }
        if (allStrings) allKeys = [allKeys sortedArrayUsingSelector:@selector(compare:)];
        NSMutableArray *values = [NSMutableArray arrayWithCapacity:allKeys.count];
        for (id key in allKeys) [values addObject:dict[key]];
        *items = values;
        *keys = allKeys;
        return YES;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        list = value;
    } else if ([value isKindOfClass:[NSOrderedSet class]]) {
        list = [value array];
    } else if ([value isKindOfClass:[NSSet class]]) {
        list = [value allObjects];
    } else if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]]) {
        return NO;
    } else if ([value conformsToProtocol:@protocol(NSFastEnumeration)]) {
        NSMutableArray *collected = [NSMutableArray array];
        for (id item in (id<NSFastEnumeration>)value) [collected addObject:item];
        list = collected;
    } else {
        return NO;
    }
    NSMutableArray *indices = [NSMutableArray arrayWithCapacity:list.count];
    for (NSUInteger i = 0; i < list.count; i++) [indices addObject:@(i)];
    *items = list;
    *keys = indices;
    return YES;
}

NSInteger KVLength(id value) {
    value = KVUnwrap(value);
    if (!value) return 0;
    if ([value isKindOfClass:[NSString class]]) return (NSInteger)[value length];
    if ([value isKindOfClass:[KamoViewSafeString class]]) return (NSInteger)[(KamoViewSafeString *)value string].length;
    if (KVIsCollection(value)) return (NSInteger)[value count];
    return -1;
}

NSString *KVTypeName(id value) {
    value = KVUnwrap(value);
    if (!value) return @"null";
    if ([value isKindOfClass:[NSString class]]) return @"string";
    if ([value isKindOfClass:[NSNumber class]]) return KVIsBoolNumber(value) ? @"boolean" : @"number";
    if ([value isKindOfClass:[NSArray class]]) return @"array";
    if ([value isKindOfClass:[NSDictionary class]]) return @"dictionary";
    if ([value isKindOfClass:[NSDate class]]) return @"date";
    return NSStringFromClass([value class]);
}

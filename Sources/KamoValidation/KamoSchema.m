#import "KamoValidationPrivate.h"
#import <KamoHTTP/KamoRequest.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#pragma mark - Helpers

static BOOL KamoIsBooleanNumber(id value) {
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    static Class boolClass, intClass;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        boolClass = [@YES class];
        intClass = [@1 class];
    });
    if (value == (id)@YES || value == (id)@NO) return YES;
    return boolClass != intClass && [value isKindOfClass:boolClass];
}

/// The string form used to compare form values (strings) with JSON values
/// (numbers): "2" matches @2, "2.5" matches @2.5.
static NSString *_Nullable KamoComparableString(id _Nullable value) {
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value isKindOfClass:[NSNumber class]]) return KamoValidationFormatArgument(value);
    return nil;
}

static BOOL KamoValuesMatch(id _Nullable a, id _Nullable b) {
    if (a == nil || b == nil) return NO;
    if ([a isEqual:b]) return YES;
    NSString *sa = KamoComparableString(a), *sb = KamoComparableString(b);
    return sa != nil && sb != nil && [sa isEqualToString:sb];
}

static NSUInteger KamoCharacterCount(NSString *string) {
    NSUInteger count = 0, index = 0, length = string.length;
    while (index < length) {
        NSRange range = [string rangeOfComposedCharacterSequenceAtIndex:index];
        index = NSMaxRange(range) > index ? NSMaxRange(range) : index + 1;
        count++;
    }
    return count;
}

static NSNumber *KamoNormalizedNumber(double value) {
    if (value == floor(value) && fabs(value) < 9007199254740992.0) {
        return @((long long)value);
    }
    return @(value);
}

/// Strict decimal syntax: optional sign, digits with an optional fraction,
/// optional exponent. Rejects hex, "inf", "nan" and thousands separators.
static NSNumber *_Nullable KamoParseNumber(NSString *input) {
    NSString *trimmed = [input stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    const char *s = trimmed.UTF8String;
    if (s == NULL || *s == '\0' || strlen(s) > 64) return nil;
    const char *p = s;
    if (*p == '+' || *p == '-') p++;
    BOOL digits = NO;
    while (*p >= '0' && *p <= '9') { p++; digits = YES; }
    if (*p == '.') {
        p++;
        while (*p >= '0' && *p <= '9') { p++; digits = YES; }
    }
    if (!digits) return nil;
    if (*p == 'e' || *p == 'E') {
        p++;
        if (*p == '+' || *p == '-') p++;
        if (!(*p >= '0' && *p <= '9')) return nil;
        while (*p >= '0' && *p <= '9') p++;
    }
    if (*p != '\0') return nil;
    double value = strtod(s, NULL);
    if (!isfinite(value)) return nil;
    return KamoNormalizedNumber(value);
}

static NSString *KamoFormatDate(NSDate *date) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    double seconds = [date timeIntervalSince1970];
    formatter.dateFormat = fmod(seconds, 86400.0) == 0 ? @"yyyy-MM-dd" : @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    return [formatter stringFromDate:date];
}

NSString *KamoValidationFormatArgument(id value) {
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value isKindOfClass:[NSNumber class]]) {
        if (KamoIsBooleanNumber(value)) return [value boolValue] ? @"true" : @"false";
        const char *type = [value objCType];
        BOOL floating = type && (type[0] == 'd' || type[0] == 'f');
        if (!floating) return [value stringValue];
        double d = [value doubleValue];
        if (d == floor(d) && fabs(d) < 1e15) return [NSString stringWithFormat:@"%lld", (long long)d];
        return [NSString stringWithFormat:@"%.15g", d];
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *parts = [NSMutableArray array];
        for (id item in value) [parts addObject:KamoValidationFormatArgument(item)];
        return [parts componentsJoinedByString:@", "];
    }
    if ([value isKindOfClass:[NSDate class]]) return KamoFormatDate(value);
    return [value description] ?: @"";
}

#pragma mark - KamoFailure

@implementation KamoFailure

+ (instancetype)rule:(NSString *)rule args:(NSDictionary *)args defaultMessage:(NSString *)defaultMessage {
    KamoFailure *failure = [self new];
    failure->_rule = [rule copy];
    failure->_args = [args copy] ?: @{};
    failure->_defaultMessage = [defaultMessage copy];
    return failure;
}

+ (instancetype)rule:(NSString *)rule message:(NSString *)message defaultMessage:(NSString *)defaultMessage {
    KamoFailure *failure = [self rule:rule args:nil defaultMessage:defaultMessage];
    failure->_message = message.length > 0 ? [message copy] : nil;
    return failure;
}

+ (instancetype)alreadyReported {
    static KamoFailure *marker;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        marker = [KamoFailure rule:@"" args:nil defaultMessage:@""];
    });
    return marker;
}

@end

#pragma mark - KamoField

@implementation KamoField

- (instancetype)initWithName:(NSString *)name path:(NSString *)path parent:(id)parent root:(id)root meta:(NSDictionary *)meta {
    if ((self = [super init])) {
        _name = [name copy];
        _path = [path copy];
        _parent = parent;
        _root = root;
        _meta = [meta copy] ?: @{};
    }
    return self;
}

- (id)sibling:(NSString *)key {
    if (![_parent isKindOfClass:[NSDictionary class]]) return nil;
    return _parent[key];
}

@end

#pragma mark - KamoSchema

// Subclasses redeclare the common modifiers with their own type; the base
// class implements them.
#define KAMO_SCHEMA_COMMON_DYNAMIC @dynamic optional, nullable, defaultTo, rule, transform, unique, exists;

@implementation KamoSchema

- (instancetype)init {
    if ((self = [super init])) {
        _steps = @[];
    }
    return self;
}

+ (KamoObjectSchema *)object:(NSDictionary<NSString *, KamoSchema *> *)fields {
    return KamoV.object(fields);
}

- (instancetype)clone {
    KamoSchema *copy = [[[self class] alloc] init];
    [self copyConfigurationTo:copy];
    return copy;
}

- (void)copyConfigurationTo:(KamoSchema *)other {
    other.steps = self.steps;
    other.optionalField = self.optionalField;
    other.nullableField = self.nullableField;
    other.hasDefault = self.hasDefault;
    other.defaultValue = self.defaultValue;
}

// Block parameters in this file are __unsafe_unretained, because ARC's retain
// of a stack block leaks on GNUstep (see KAMO_HEAP_BLOCK in
// KamoHTTPInternal.h). They are kept through -copy or a strong local
// (objc_retainBlock copies properly): capturing the parameter itself would
// capture it unretained.
- (instancetype)withStep:(__unsafe_unretained KamoStep)step {
    KamoSchema *copy = [self clone];
    copy.steps = [self.steps arrayByAddingObject:[step copy]];
    return copy;
}

#pragma mark Common modifiers

- (KamoSchema *)optional {
    KamoSchema *copy = [self clone];
    copy.optionalField = YES;
    return copy;
}

- (KamoSchema *)nullable {
    KamoSchema *copy = [self clone];
    copy.nullableField = YES;
    return copy;
}

- (KamoSchema *(^)(id))defaultTo {
    return ^KamoSchema *(id value) {
        KamoSchema *copy = [self clone];
        copy.hasDefault = YES;
        copy.optionalField = YES;
        copy.defaultValue = value;
        return copy;
    };
}

- (KamoSchema *(^)(NSString *, KamoRuleBlock))rule {
    return ^KamoSchema *(NSString *name, __unsafe_unretained KamoRuleBlock block) {
        NSString *ruleName = [name copy];
        KamoRuleBlock rule = [block copy];
        return [self withStep:^id(id value, KamoField *field) {
            NSString *message = rule(value, field);
            if (message == nil) return value;
            return [KamoFailure rule:ruleName message:message defaultMessage:@"The {{ field }} field is invalid"];
        }];
    };
}

- (KamoSchema *(^)(KamoTransformBlock))transform {
    return ^KamoSchema *(__unsafe_unretained KamoTransformBlock block) {
        KamoTransformBlock transform = [block copy];
        return [self withStep:^id(id value, KamoField *field) {
            return transform(value, field) ?: value;
        }];
    };
}

- (KamoSchema *(^)(KamoLookupBlock))unique {
    return ^KamoSchema *(__unsafe_unretained KamoLookupBlock block) {
        KamoLookupBlock lookup = [block copy];
        return [self withStep:^id(id value, KamoField *field) {
            if (lookup(value, field)) return value;
            return [KamoFailure rule:@"unique" args:nil defaultMessage:@"The {{ field }} has already been taken"];
        }];
    };
}

- (KamoSchema *(^)(KamoLookupBlock))exists {
    return ^KamoSchema *(__unsafe_unretained KamoLookupBlock block) {
        KamoLookupBlock lookup = [block copy];
        return [self withStep:^id(id value, KamoField *field) {
            if (lookup(value, field)) return value;
            return [KamoFailure rule:@"exists" args:nil defaultMessage:@"The selected {{ field }} does not exist"];
        }];
    };
}

#pragma mark Validation

- (BOOL)isMissing:(id)value {
    if (value == nil || value == (id)[NSNull null]) return YES;
    return [value isKindOfClass:[NSString class]] && [(NSString *)value length] == 0;
}

- (KamoFailure *)missingFailure {
    return [KamoFailure rule:@"required" args:nil defaultMessage:@"The {{ field }} field is required"];
}

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    return value;
}

- (id)validate:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    if ([self isMissing:value]) {
        if (self.hasDefault) return self.defaultValue;
        if (self.nullableField) return [NSNull null];
        if (self.optionalField) return nil;
        [run reportFailure:[self missingFailure] atPath:field.path];
        return nil;
    }

    id current = [self coerce:value field:field run:run];
    for (KamoStep step in self.steps) {
        if ([current isKindOfClass:[KamoFailure class]]) break;
        current = step(current, field);
    }
    if ([current isKindOfClass:[KamoFailure class]]) {
        if (current != [KamoFailure alreadyReported]) {
            [run reportFailure:current atPath:field.path];
        }
        return nil;
    }
    return current;
}

@end

#pragma mark - Shared rule builders

static KamoStep KamoSameAsStep(NSString *otherField) {
    NSString *other = [otherField copy];
    return ^id(id value, KamoField *field) {
        if (KamoValuesMatch(value, [field sibling:other])) return value;
        return [KamoFailure rule:@"sameAs" args:@{@"otherField": other}
                  defaultMessage:@"The {{ field }} field and {{ otherField }} field must match"];
    };
}

static KamoStep KamoNotSameAsStep(NSString *otherField) {
    NSString *other = [otherField copy];
    return ^id(id value, KamoField *field) {
        if (!KamoValuesMatch(value, [field sibling:other])) return value;
        return [KamoFailure rule:@"notSameAs" args:@{@"otherField": other}
                  defaultMessage:@"The {{ field }} field and {{ otherField }} field must be different"];
    };
}

static KamoStep KamoConfirmedStep(void) {
    return ^id(id value, KamoField *field) {
        NSString *other = [field.name stringByAppendingString:@"_confirmation"];
        if (KamoValuesMatch(value, [field sibling:other])) return value;
        return [KamoFailure rule:@"confirmed" args:@{@"otherField": other}
                  defaultMessage:@"The {{ field }} field and its confirmation do not match"];
    };
}

static KamoStep KamoInStep(NSArray *values, BOOL negate) {
    NSArray *choices = [values copy] ?: @[];
    return ^id(id value, KamoField *field) {
        BOOL found = NO;
        for (id choice in choices) {
            if (KamoValuesMatch(value, choice)) { found = YES; break; }
        }
        if (found != negate) return value;
        return [KamoFailure rule:negate ? @"notIn" : @"in" args:@{@"choices": choices}
                  defaultMessage:@"The selected {{ field }} is invalid"];
    };
}

static NSRegularExpression *KamoRegex(NSString *pattern) {
    NSError *error = nil;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:&error];
    if (regex == nil) {
        [NSException raise:NSInvalidArgumentException format:@"Invalid regular expression %@: %@", pattern, error.localizedDescription];
    }
    return regex;
}

static BOOL KamoRegexMatches(NSRegularExpression *regex, NSString *string) {
    return [regex rangeOfFirstMatchInString:string options:0 range:NSMakeRange(0, string.length)].location != NSNotFound;
}

#pragma mark - KamoStringSchema

@interface KamoStringSchema ()
/// YES once `trim` was applied: whitespace-only input then counts as missing.
@property (nonatomic) BOOL trims;
@end

@implementation KamoStringSchema
KAMO_SCHEMA_COMMON_DYNAMIC

- (void)copyConfigurationTo:(KamoSchema *)other {
    [super copyConfigurationTo:other];
    ((KamoStringSchema *)other).trims = self.trims;
}

- (BOOL)isMissing:(id)value {
    if ([super isMissing:value]) return YES;
    if (self.trims && [value isKindOfClass:[NSString class]]) {
        NSString *trimmed = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        return trimmed.length == 0;
    }
    return NO;
}

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    if ([value isKindOfClass:[NSString class]]) return value;
    return [KamoFailure rule:@"string" args:nil defaultMessage:@"The {{ field }} field must be a string"];
}

- (KamoStringSchema *)stringStep:(__unsafe_unretained NSString *(^)(NSString *))transformParam {
    NSString *(^transform)(NSString *) = transformParam;
    return [self withStep:^id(id value, KamoField *field) {
        return transform(value);
    }];
}

- (KamoStringSchema *)check:(NSString *)rule
                       args:(NSDictionary *)args
                    message:(NSString *)message
                       test:(__unsafe_unretained BOOL (^)(NSString *value))testParam {
    BOOL (^test)(NSString *) = testParam;
    NSString *ruleName = [rule copy];
    NSDictionary *ruleArgs = [args copy];
    NSString *defaultMessage = [message copy];
    return [self withStep:^id(id value, KamoField *field) {
        if (test(value)) return value;
        return [KamoFailure rule:ruleName args:ruleArgs defaultMessage:defaultMessage];
    }];
}

- (KamoStringSchema *)trim {
    KamoStringSchema *schema = [self stringStep:^NSString *(NSString *value) {
        return [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    }];
    schema.trims = YES;
    return schema;
}

- (KamoStringSchema *)toLowerCase {
    return [self stringStep:^NSString *(NSString *value) { return value.lowercaseString; }];
}

- (KamoStringSchema *)toUpperCase {
    return [self stringStep:^NSString *(NSString *value) { return value.uppercaseString; }];
}

- (KamoStringSchema *)escape {
    return [self stringStep:^NSString *(NSString *value) {
        NSMutableString *out = [NSMutableString stringWithCapacity:value.length];
        NSUInteger start = 0, length = value.length;
        for (NSUInteger i = 0; i < length; i++) {
            NSString *entity = nil;
            switch ([value characterAtIndex:i]) {
                case '&': entity = @"&amp;"; break;
                case '<': entity = @"&lt;"; break;
                case '>': entity = @"&gt;"; break;
                case '"': entity = @"&quot;"; break;
                case '\'': entity = @"&#39;"; break;
                default: break;
            }
            if (entity) {
                [out appendString:[value substringWithRange:NSMakeRange(start, i - start)]];
                [out appendString:entity];
                start = i + 1;
            }
        }
        [out appendString:[value substringFromIndex:start]];
        return [out copy];
    }];
}

- (KamoStringSchema *(^)(NSUInteger))minLength {
    return ^KamoStringSchema *(NSUInteger min) {
        return [self check:@"minLength" args:@{@"min": @(min)}
                   message:@"The {{ field }} field must have at least {{ min }} characters"
                      test:^BOOL(NSString *value) { return KamoCharacterCount(value) >= min; }];
    };
}

- (KamoStringSchema *(^)(NSUInteger))maxLength {
    return ^KamoStringSchema *(NSUInteger max) {
        return [self check:@"maxLength" args:@{@"max": @(max)}
                   message:@"The {{ field }} field must not be greater than {{ max }} characters"
                      test:^BOOL(NSString *value) { return KamoCharacterCount(value) <= max; }];
    };
}

- (KamoStringSchema *(^)(NSUInteger))fixedLength {
    return ^KamoStringSchema *(NSUInteger length) {
        return [self check:@"fixedLength" args:@{@"length": @(length)}
                   message:@"The {{ field }} field must be {{ length }} characters long"
                      test:^BOOL(NSString *value) { return KamoCharacterCount(value) == length; }];
    };
}

- (KamoStringSchema *)email {
    static NSRegularExpression *regex;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        regex = KamoRegex(@"^[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+(\\.[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+)*"
                          @"@[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
                          @"(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$");
    });
    return [self check:@"email" args:nil
               message:@"The {{ field }} field must be a valid email address"
                  test:^BOOL(NSString *value) {
        if (value.length > 254) return NO;
        NSRange at = [value rangeOfString:@"@" options:NSBackwardsSearch];
        if (at.location == NSNotFound || at.location > 64) return NO;
        return KamoRegexMatches(regex, value);
    }];
}

- (KamoStringSchema *)url {
    return [self check:@"url" args:nil
               message:@"The {{ field }} field must be a valid URL"
                  test:^BOOL(NSString *value) {
        if ([value rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location != NSNotFound) return NO;
        NSURL *url = [NSURL URLWithString:value];
        // Only web schemes: javascript://example.com/%0Aalert(1) has a host too.
        NSString *scheme = url.scheme.lowercaseString;
        BOOL web = [@[@"http", @"https", @"ftp", @"ftps"] containsObject:scheme ?: @""];
        return url != nil && web && url.host.length > 0;
    }];
}

- (KamoStringSchema *)uuid {
    static NSRegularExpression *regex;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        regex = KamoRegex(@"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$");
    });
    return [self check:@"uuid" args:nil
               message:@"The {{ field }} field must be a valid UUID"
                  test:^BOOL(NSString *value) { return KamoRegexMatches(regex, value); }];
}

- (KamoStringSchema *(^)(NSString *))regex {
    return ^KamoStringSchema *(NSString *pattern) {
        NSRegularExpression *regex = KamoRegex(pattern);
        return [self check:@"regex" args:nil
                   message:@"The {{ field }} field format is invalid"
                      test:^BOOL(NSString *value) { return KamoRegexMatches(regex, value); }];
    };
}

- (KamoStringSchema *)alpha {
    NSCharacterSet *invalid = [[NSCharacterSet letterCharacterSet] invertedSet];
    return [self check:@"alpha" args:nil
               message:@"The {{ field }} field must contain only letters"
                  test:^BOOL(NSString *value) { return [value rangeOfCharacterFromSet:invalid].location == NSNotFound; }];
}

- (KamoStringSchema *)alphaNumeric {
    NSCharacterSet *invalid = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    return [self check:@"alphaNumeric" args:nil
               message:@"The {{ field }} field must contain only letters and numbers"
                  test:^BOOL(NSString *value) { return [value rangeOfCharacterFromSet:invalid].location == NSNotFound; }];
}

- (KamoStringSchema *(^)(NSString *))startsWith {
    return ^KamoStringSchema *(NSString *prefix) {
        NSString *expected = [prefix copy];
        return [self check:@"startsWith" args:@{@"substring": expected}
                   message:@"The {{ field }} field must start with {{ substring }}"
                      test:^BOOL(NSString *value) { return [value hasPrefix:expected]; }];
    };
}

- (KamoStringSchema *(^)(NSString *))endsWith {
    return ^KamoStringSchema *(NSString *suffix) {
        NSString *expected = [suffix copy];
        return [self check:@"endsWith" args:@{@"substring": expected}
                   message:@"The {{ field }} field must end with {{ substring }}"
                      test:^BOOL(NSString *value) { return [value hasSuffix:expected]; }];
    };
}

- (KamoStringSchema *)confirmed {
    return [self withStep:KamoConfirmedStep()];
}

- (KamoStringSchema *(^)(NSString *))sameAs {
    return ^KamoStringSchema *(NSString *other) { return [self withStep:KamoSameAsStep(other)]; };
}

- (KamoStringSchema *(^)(NSString *))notSameAs {
    return ^KamoStringSchema *(NSString *other) { return [self withStep:KamoNotSameAsStep(other)]; };
}

- (KamoStringSchema *(^)(NSArray *))in {
    return ^KamoStringSchema *(NSArray *values) { return [self withStep:KamoInStep(values, NO)]; };
}

- (KamoStringSchema *(^)(NSArray *))notIn {
    return ^KamoStringSchema *(NSArray *values) { return [self withStep:KamoInStep(values, YES)]; };
}

@end

#pragma mark - KamoNumberSchema

@implementation KamoNumberSchema
KAMO_SCHEMA_COMMON_DYNAMIC

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    if ([value isKindOfClass:[NSNumber class]] && !KamoIsBooleanNumber(value)) {
        double d = [value doubleValue];
        if (!isfinite(d)) return [self typeFailure];
        const char *type = [value objCType];
        if (type && (type[0] == 'd' || type[0] == 'f')) return KamoNormalizedNumber(d);
        return value;
    }
    if ([value isKindOfClass:[NSString class]]) {
        NSNumber *number = KamoParseNumber(value);
        if (number) return number;
    }
    return [self typeFailure];
}

- (KamoFailure *)typeFailure {
    return [KamoFailure rule:@"number" args:nil defaultMessage:@"The {{ field }} field must be a number"];
}

- (KamoNumberSchema *)check:(NSString *)rule
                       args:(NSDictionary *)args
                    message:(NSString *)message
                       test:(__unsafe_unretained BOOL (^)(double value))testParam {
    BOOL (^test)(double) = testParam;
    NSString *ruleName = [rule copy];
    NSDictionary *ruleArgs = [args copy];
    NSString *defaultMessage = [message copy];
    return [self withStep:^id(id value, KamoField *field) {
        if (test([value doubleValue])) return value;
        return [KamoFailure rule:ruleName args:ruleArgs defaultMessage:defaultMessage];
    }];
}

- (KamoNumberSchema *(^)(double))min {
    return ^KamoNumberSchema *(double min) {
        return [self check:@"min" args:@{@"min": @(min)}
                   message:@"The {{ field }} field must be at least {{ min }}"
                      test:^BOOL(double value) { return value >= min; }];
    };
}

- (KamoNumberSchema *(^)(double))max {
    return ^KamoNumberSchema *(double max) {
        return [self check:@"max" args:@{@"max": @(max)}
                   message:@"The {{ field }} field must not be greater than {{ max }}"
                      test:^BOOL(double value) { return value <= max; }];
    };
}

- (KamoNumberSchema *(^)(double, double))between {
    return ^KamoNumberSchema *(double min, double max) {
        return [self check:@"between" args:@{@"min": @(min), @"max": @(max)}
                   message:@"The {{ field }} field must be between {{ min }} and {{ max }}"
                      test:^BOOL(double value) { return value >= min && value <= max; }];
    };
}

- (KamoNumberSchema *)positive {
    return [self check:@"positive" args:nil
               message:@"The {{ field }} field must be positive"
                  test:^BOOL(double value) { return value > 0; }];
}

- (KamoNumberSchema *)negative {
    return [self check:@"negative" args:nil
               message:@"The {{ field }} field must be negative"
                  test:^BOOL(double value) { return value < 0; }];
}

- (KamoNumberSchema *)integer {
    return [self check:@"integer" args:nil
               message:@"The {{ field }} field must be an integer"
                  test:^BOOL(double value) { return value == floor(value); }];
}

- (KamoNumberSchema *(^)(NSUInteger))decimal {
    return ^KamoNumberSchema *(NSUInteger places) {
        double scale = pow(10.0, (double)places);
        return [self check:@"decimal" args:@{@"places": @(places)}
                   message:@"The {{ field }} field must have at most {{ places }} decimal places"
                      test:^BOOL(double value) {
            double scaled = value * scale;
            double tolerance = 1e-9 * fmax(1.0, fabs(scaled));
            return fabs(scaled - round(scaled)) <= tolerance;
        }];
    };
}

- (KamoNumberSchema *)confirmed {
    return [self withStep:KamoConfirmedStep()];
}

- (KamoNumberSchema *(^)(NSString *))sameAs {
    return ^KamoNumberSchema *(NSString *other) { return [self withStep:KamoSameAsStep(other)]; };
}

- (KamoNumberSchema *(^)(NSString *))notSameAs {
    return ^KamoNumberSchema *(NSString *other) { return [self withStep:KamoNotSameAsStep(other)]; };
}

- (KamoNumberSchema *(^)(NSArray<NSNumber *> *))in {
    return ^KamoNumberSchema *(NSArray *values) { return [self withStep:KamoInStep(values, NO)]; };
}

- (KamoNumberSchema *(^)(NSArray<NSNumber *> *))notIn {
    return ^KamoNumberSchema *(NSArray *values) { return [self withStep:KamoInStep(values, YES)]; };
}

@end

#pragma mark - KamoBooleanSchema

@interface KamoBooleanSchema ()
@property (nonatomic) BOOL mustBeAccepted;
@end

@implementation KamoBooleanSchema
KAMO_SCHEMA_COMMON_DYNAMIC

- (void)copyConfigurationTo:(KamoSchema *)other {
    [super copyConfigurationTo:other];
    ((KamoBooleanSchema *)other).mustBeAccepted = self.mustBeAccepted;
}

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    if ([value isKindOfClass:[NSNumber class]]) {
        if (KamoIsBooleanNumber(value)) return [value boolValue] ? @YES : @NO;
        double d = [value doubleValue];
        if (d == 1) return @YES;
        if (d == 0) return @NO;
    } else if ([value isKindOfClass:[NSString class]]) {
        NSString *s = [[value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
        if ([@[@"true", @"1", @"on", @"yes"] containsObject:s]) return @YES;
        if ([@[@"false", @"0", @"off", @"no"] containsObject:s]) return @NO;
    }
    return [KamoFailure rule:@"boolean" args:nil defaultMessage:@"The {{ field }} field must be true or false"];
}

- (KamoFailure *)missingFailure {
    if (!self.mustBeAccepted) return [super missingFailure];
    return [KamoFailure rule:@"accepted" args:nil defaultMessage:@"The {{ field }} field must be accepted"];
}

- (KamoBooleanSchema *)accepted {
    KamoBooleanSchema *schema = [self withStep:^id(id value, KamoField *field) {
        if ([value boolValue]) return value;
        return [KamoFailure rule:@"accepted" args:nil defaultMessage:@"The {{ field }} field must be accepted"];
    }];
    schema.mustBeAccepted = YES;
    return schema;
}

@end

#pragma mark - KamoDateSchema

/// Days since 1970-01-01 for a proleptic Gregorian date (H. Hinnant's algorithm).
static long long KamoDaysFromCivil(long long y, unsigned m, unsigned d) {
    y -= m <= 2;
    long long era = (y >= 0 ? y : y - 399) / 400;
    unsigned yoe = (unsigned)(y - era * 400);
    unsigned doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1;
    unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    return era * 146097 + (long long)doe - 719468;
}

static unsigned KamoDaysInMonth(long long y, unsigned m) {
    static const unsigned days[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    if (m == 2 && ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0)) return 29;
    return days[m - 1];
}

/// Parses "YYYY-MM-DD" optionally followed by "T" or " " and "HH:MM[:SS[.fff]]"
/// and an optional "Z" / "+HH:MM" / "+HHMM" / "+HH" zone. No zone means UTC.
static NSDate *_Nullable KamoParseISODate(NSString *input) {
    static NSRegularExpression *regex;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        regex = KamoRegex(@"^(\\d{4})-(\\d{2})-(\\d{2})"
                          @"(?:[Tt ](\\d{2}):(\\d{2})(?::(\\d{2})(?:[.,](\\d{1,9}))?)?"
                          @"(Z|z|[+-]\\d{2}(?::?\\d{2})?)?)?$");
    });
    NSString *s = [input stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSTextCheckingResult *match = [regex firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
    if (match == nil) return nil;

    NSString *(^group)(NSUInteger) = ^NSString *(NSUInteger i) {
        NSRange r = [match rangeAtIndex:i];
        return r.location == NSNotFound || r.length == 0 ? nil : [s substringWithRange:r];
    };
    long long year = [group(1) longLongValue];
    unsigned month = (unsigned)[group(2) intValue], day = (unsigned)[group(3) intValue];
    if (month < 1 || month > 12 || day < 1 || day > KamoDaysInMonth(year, month)) return nil;

    long long hour = group(4) ? [group(4) intValue] : 0;
    long long minute = group(5) ? [group(5) intValue] : 0;
    long long second = group(6) ? [group(6) intValue] : 0;
    if (hour > 23 || minute > 59 || second > 59) return nil;
    double fraction = group(7) ? [[@"0." stringByAppendingString:group(7)] doubleValue] : 0;

    long long offset = 0;
    NSString *zone = group(8);
    if (zone.length > 1) {
        NSString *digits = [[zone substringFromIndex:1] stringByReplacingOccurrencesOfString:@":" withString:@""];
        long long zh = [[digits substringToIndex:2] intValue];
        long long zm = digits.length >= 4 ? [[digits substringWithRange:NSMakeRange(2, 2)] intValue] : 0;
        if (zh > 23 || zm > 59) return nil;
        offset = (zh * 3600 + zm * 60) * ([zone hasPrefix:@"-"] ? -1 : 1);
    }

    long long whole = KamoDaysFromCivil(year, month, day) * 86400 + hour * 3600 + minute * 60 + second - offset;
    return [NSDate dateWithTimeIntervalSince1970:(double)whole + fraction];
}

@interface KamoDateSchema ()
@property (nonatomic, copy) NSArray<NSString *> *formats;
@end

@implementation KamoDateSchema
KAMO_SCHEMA_COMMON_DYNAMIC

- (void)copyConfigurationTo:(KamoSchema *)other {
    [super copyConfigurationTo:other];
    ((KamoDateSchema *)other).formats = self.formats;
}

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    if ([value isKindOfClass:[NSDate class]]) return value;
    if ([value isKindOfClass:[NSString class]]) {
        NSDate *date = nil;
        if (self.formats.count == 0) {
            date = KamoParseISODate(value);
        } else {
            NSString *s = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            for (NSString *pattern in self.formats) {
                // One formatter per call: schemas are shared between threads
                // and NSDateFormatter is not documented as thread-safe on GNUstep.
                NSDateFormatter *formatter = [NSDateFormatter new];
                formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
                formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
                formatter.dateFormat = pattern;
                formatter.lenient = NO;
                NSDate *parsed = [formatter dateFromString:s];
                // Round-trip to reject partial parses and rolled-over dates (31/02).
                if (parsed && [[formatter stringFromDate:parsed] isEqualToString:s]) {
                    date = parsed;
                    break;
                }
            }
        }
        if (date) return date;
    }
    return [KamoFailure rule:@"date" args:nil defaultMessage:@"The {{ field }} field must be a valid date"];
}

- (KamoDateSchema *(^)(NSString *))format {
    return ^KamoDateSchema *(NSString *pattern) {
        KamoDateSchema *copy = [self clone];
        copy.formats = [(self.formats ?: @[]) arrayByAddingObject:[pattern copy]];
        return copy;
    };
}

- (KamoDateSchema *)compare:(NSString *)rule date:(NSDate *)date message:(NSString *)message test:(__unsafe_unretained BOOL (^)(NSTimeInterval delta))testParam {
    BOOL (^test)(NSTimeInterval) = testParam;
    NSDate *reference = date;
    NSString *ruleName = [rule copy];
    NSString *defaultMessage = [message copy];
    return [self withStep:^id(id value, KamoField *field) {
        if (test([(NSDate *)value timeIntervalSinceDate:reference])) return value;
        return [KamoFailure rule:ruleName args:@{@"date": reference} defaultMessage:defaultMessage];
    }];
}

- (KamoDateSchema *(^)(NSDate *))after {
    return ^KamoDateSchema *(NSDate *date) {
        return [self compare:@"after" date:date message:@"The {{ field }} field must be a date after {{ date }}"
                        test:^BOOL(NSTimeInterval delta) { return delta > 0; }];
    };
}

- (KamoDateSchema *(^)(NSDate *))before {
    return ^KamoDateSchema *(NSDate *date) {
        return [self compare:@"before" date:date message:@"The {{ field }} field must be a date before {{ date }}"
                        test:^BOOL(NSTimeInterval delta) { return delta < 0; }];
    };
}

- (KamoDateSchema *(^)(NSDate *))afterOrEqual {
    return ^KamoDateSchema *(NSDate *date) {
        return [self compare:@"afterOrEqual" date:date message:@"The {{ field }} field must be a date after or equal to {{ date }}"
                        test:^BOOL(NSTimeInterval delta) { return delta >= 0; }];
    };
}

- (KamoDateSchema *(^)(NSDate *))beforeOrEqual {
    return ^KamoDateSchema *(NSDate *date) {
        return [self compare:@"beforeOrEqual" date:date message:@"The {{ field }} field must be a date before or equal to {{ date }}"
                        test:^BOOL(NSTimeInterval delta) { return delta <= 0; }];
    };
}

@end

#pragma mark - KamoEnumSchema

@interface KamoEnumSchema ()
@property (nonatomic, copy, readwrite) NSArray *choices;
@end

@implementation KamoEnumSchema
KAMO_SCHEMA_COMMON_DYNAMIC

- (void)copyConfigurationTo:(KamoSchema *)other {
    [super copyConfigurationTo:other];
    ((KamoEnumSchema *)other).choices = self.choices;
}

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    for (id choice in self.choices) {
        if ([choice isEqual:value]) return choice;
    }
    for (id choice in self.choices) {
        if (KamoValuesMatch(value, choice)) return choice;
    }
    return [KamoFailure rule:@"enum" args:@{@"choices": self.choices ?: @[]}
              defaultMessage:@"The selected {{ field }} is invalid"];
}

@end

#pragma mark - KamoArraySchema

/// NSArray as is; {"0": a, "1": b} in index order; a scalar wrapped.
static NSArray *_Nullable KamoArrayFromInput(id value) {
    if ([value isKindOfClass:[NSArray class]]) return value;
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary<NSNumber *, id> *byIndex = [NSMutableDictionary dictionary];
        NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
        for (id key in value) {
            if (![key isKindOfClass:[NSString class]] || [key length] == 0 || [key length] > 9 ||
                [key rangeOfCharacterFromSet:nonDigits].location != NSNotFound) {
                return nil;
            }
            byIndex[@([key integerValue])] = value[key];
        }
        NSArray *indexes = [byIndex.allKeys sortedArrayUsingSelector:@selector(compare:)];
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:indexes.count];
        for (NSNumber *index in indexes) [items addObject:byIndex[index]];
        return items;
    }
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNumber class]] ||
        [value isKindOfClass:[KamoUploadedFile class]]) {
        return @[value];
    }
    return nil;
}

@interface KamoArraySchema ()
@property (nonatomic, strong, readwrite) KamoSchema *items;
@end

@implementation KamoArraySchema
KAMO_SCHEMA_COMMON_DYNAMIC

- (void)copyConfigurationTo:(KamoSchema *)other {
    [super copyConfigurationTo:other];
    ((KamoArraySchema *)other).items = self.items;
}

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    NSArray *input = KamoArrayFromInput(value);
    if (input == nil) {
        return [KamoFailure rule:@"array" args:nil defaultMessage:@"The {{ field }} field must be an array"];
    }

    NSUInteger errorsBefore = run.errorCount;
    NSMutableArray *output = [NSMutableArray arrayWithCapacity:input.count];
    for (NSUInteger index = 0; index < input.count; index++) {
        NSString *name = [NSString stringWithFormat:@"%lu", (unsigned long)index];
        NSString *path = field.path.length ? [NSString stringWithFormat:@"%@.%@", field.path, name] : name;
        KamoField *itemField = [run fieldNamed:name path:path parent:input];
        id result = [self.items validate:input[index] field:itemField run:run];
        // Missing optional items are dropped; nullable ones come out as NSNull.
        if (result) [output addObject:result];
    }
    if (run.errorCount > errorsBefore) return [KamoFailure alreadyReported];
    return [output copy];
}

- (KamoArraySchema *)check:(NSString *)rule
                      args:(NSDictionary *)args
                   message:(NSString *)message
                      test:(__unsafe_unretained BOOL (^)(NSArray *value))testParam {
    BOOL (^test)(NSArray *) = testParam;
    NSString *ruleName = [rule copy];
    NSDictionary *ruleArgs = [args copy];
    NSString *defaultMessage = [message copy];
    return [self withStep:^id(id value, KamoField *field) {
        if (test(value)) return value;
        return [KamoFailure rule:ruleName args:ruleArgs defaultMessage:defaultMessage];
    }];
}

- (KamoArraySchema *(^)(NSUInteger))minLength {
    return ^KamoArraySchema *(NSUInteger min) {
        return [self check:@"minLength" args:@{@"min": @(min)}
                   message:@"The {{ field }} field must have at least {{ min }} items"
                      test:^BOOL(NSArray *value) { return value.count >= min; }];
    };
}

- (KamoArraySchema *(^)(NSUInteger))maxLength {
    return ^KamoArraySchema *(NSUInteger max) {
        return [self check:@"maxLength" args:@{@"max": @(max)}
                   message:@"The {{ field }} field must not have more than {{ max }} items"
                      test:^BOOL(NSArray *value) { return value.count <= max; }];
    };
}

- (KamoArraySchema *(^)(NSUInteger))fixedLength {
    return ^KamoArraySchema *(NSUInteger length) {
        return [self check:@"fixedLength" args:@{@"length": @(length)}
                   message:@"The {{ field }} field must contain {{ length }} items"
                      test:^BOOL(NSArray *value) { return value.count == length; }];
    };
}

- (KamoArraySchema *)notEmpty {
    return [self check:@"notEmpty" args:nil
               message:@"The {{ field }} field must not be empty"
                  test:^BOOL(NSArray *value) { return value.count > 0; }];
}

- (KamoArraySchema *)distinct {
    return [self check:@"distinct" args:nil
               message:@"The {{ field }} field has duplicate values"
                  test:^BOOL(NSArray *value) { return [NSSet setWithArray:value].count == value.count; }];
}

@end

#pragma mark - KamoObjectSchema

@interface KamoObjectSchema ()
@property (nonatomic, copy, readwrite) NSDictionary<NSString *, KamoSchema *> *fields;
@property (nonatomic, copy, readwrite) NSDictionary<NSString *, NSString *> *messageOverrides;
@property (nonatomic, copy, readwrite) NSDictionary<NSString *, NSString *> *fieldNameOverrides;
@property (nonatomic, copy) NSArray<NSString *> *sortedKeys;
@property (nonatomic) BOOL keepsUnknown;
@end

@implementation KamoObjectSchema
KAMO_SCHEMA_COMMON_DYNAMIC

- (instancetype)init {
    if ((self = [super init])) {
        _fields = @{};
        _sortedKeys = @[];
        _messageOverrides = @{};
        _fieldNameOverrides = @{};
    }
    return self;
}

- (void)setFields:(NSDictionary<NSString *, KamoSchema *> *)fields {
    for (id key in fields) {
        id schema = fields[key];
        if (![key isKindOfClass:[NSString class]] || ![schema isKindOfClass:[KamoSchema class]]) {
            [NSException raise:NSInvalidArgumentException
                        format:@"KamoV.object expects NSString keys and KamoSchema values (got %@ for %@)", [schema class], key];
        }
    }
    _fields = [fields copy] ?: @{};
    _sortedKeys = [_fields.allKeys sortedArrayUsingSelector:@selector(compare:)];
}

- (void)copyConfigurationTo:(KamoSchema *)other {
    [super copyConfigurationTo:other];
    KamoObjectSchema *object = (KamoObjectSchema *)other;
    object.fields = self.fields;
    object.messageOverrides = self.messageOverrides;
    object.fieldNameOverrides = self.fieldNameOverrides;
    object.keepsUnknown = self.keepsUnknown;
}

- (NSDictionary *)validateEntries:(NSDictionary *)dict field:(KamoField *)field run:(KamoValidationRun *)run {
    NSMutableDictionary *output = [NSMutableDictionary dictionaryWithCapacity:self.fields.count];
    if (self.keepsUnknown) {
        for (id key in dict) {
            if ([key isKindOfClass:[NSString class]] && self.fields[key] == nil) output[key] = dict[key];
        }
    }
    for (NSString *key in self.sortedKeys) {
        NSString *path = field.path.length ? [NSString stringWithFormat:@"%@.%@", field.path, key] : key;
        KamoField *child = [run fieldNamed:key path:path parent:dict];
        id result = [self.fields[key] validate:dict[key] field:child run:run];
        if (result) output[key] = result;
    }
    return [output copy];
}

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    if (![value isKindOfClass:[NSDictionary class]]) {
        return [KamoFailure rule:@"object" args:nil defaultMessage:@"The {{ field }} field must be an object"];
    }
    NSUInteger errorsBefore = run.errorCount;
    NSDictionary *output = [self validateEntries:value field:field run:run];
    if (run.errorCount > errorsBefore) return [KamoFailure alreadyReported];
    return output;
}

- (KamoObjectSchema *)allowUnknown {
    KamoObjectSchema *copy = [self clone];
    copy.keepsUnknown = YES;
    return copy;
}

- (KamoObjectSchema *(^)(NSDictionary<NSString *, NSString *> *))messages {
    return ^KamoObjectSchema *(NSDictionary<NSString *, NSString *> *messages) {
        KamoObjectSchema *copy = [self clone];
        NSMutableDictionary *merged = [self.messageOverrides mutableCopy];
        [merged addEntriesFromDictionary:messages ?: @{}];
        copy.messageOverrides = merged;
        return copy;
    };
}

- (KamoObjectSchema *(^)(NSDictionary<NSString *, NSString *> *))fieldNames {
    return ^KamoObjectSchema *(NSDictionary<NSString *, NSString *> *names) {
        KamoObjectSchema *copy = [self clone];
        NSMutableDictionary *merged = [self.fieldNameOverrides mutableCopy];
        [merged addEntriesFromDictionary:names ?: @{}];
        copy.fieldNameOverrides = merged;
        return copy;
    };
}

- (KamoObjectSchema *(^)(NSDictionary<NSString *, KamoSchema *> *))extend {
    return ^KamoObjectSchema *(NSDictionary<NSString *, KamoSchema *> *fields) {
        KamoObjectSchema *copy = [self clone];
        NSMutableDictionary *merged = [self.fields mutableCopy];
        [merged addEntriesFromDictionary:fields ?: @{}];
        copy.fields = merged;
        return copy;
    };
}

- (KamoObjectSchema *(^)(NSArray<NSString *> *))pick {
    return ^KamoObjectSchema *(NSArray<NSString *> *keys) {
        KamoObjectSchema *copy = [self clone];
        NSMutableDictionary *picked = [NSMutableDictionary dictionary];
        for (NSString *key in keys) {
            if (self.fields[key]) picked[key] = self.fields[key];
        }
        copy.fields = picked;
        return copy;
    };
}

@end

#pragma mark - KamoFileSchema

@implementation KamoFileSchema
KAMO_SCHEMA_COMMON_DYNAMIC

- (id)coerce:(id)value field:(KamoField *)field run:(KamoValidationRun *)run {
    if ([value isKindOfClass:[KamoUploadedFile class]]) return value;
    return [KamoFailure rule:@"file" args:nil defaultMessage:@"The {{ field }} field must be a file"];
}

- (KamoFileSchema *(^)(NSUInteger))maxSize {
    return ^KamoFileSchema *(NSUInteger bytes) {
        return [self withStep:^id(id value, KamoField *field) {
            if ([(KamoUploadedFile *)value size] <= bytes) return value;
            return [KamoFailure rule:@"maxSize" args:@{@"size": @(bytes)}
                      defaultMessage:@"The {{ field }} file must not be larger than {{ size }} bytes"];
        }];
    };
}

- (KamoFileSchema *(^)(NSArray<NSString *> *))extensions {
    return ^KamoFileSchema *(NSArray<NSString *> *extensions) {
        NSMutableArray *allowed = [NSMutableArray array];
        for (NSString *ext in extensions) {
            NSString *clean = [ext hasPrefix:@"."] ? [ext substringFromIndex:1] : ext;
            [allowed addObject:clean.lowercaseString];
        }
        NSArray *list = [allowed copy];
        return [self withStep:^id(id value, KamoField *field) {
            NSString *ext = [(KamoUploadedFile *)value extensionName].lowercaseString;
            if (ext.length && [list containsObject:ext]) return value;
            return [KamoFailure rule:@"extensions" args:@{@"extensions": list}
                      defaultMessage:@"The {{ field }} file must have one of these extensions: {{ extensions }}"];
        }];
    };
}

@end

#pragma mark - KamoAnySchema

@implementation KamoAnySchema
KAMO_SCHEMA_COMMON_DYNAMIC
@end

#pragma mark - KamoV

@implementation KamoV

+ (KamoStringSchema *)string { return [KamoStringSchema new]; }
+ (KamoNumberSchema *)number { return [KamoNumberSchema new]; }
+ (KamoBooleanSchema *)boolean { return [KamoBooleanSchema new]; }
+ (KamoDateSchema *)date { return [KamoDateSchema new]; }
+ (KamoFileSchema *)file { return [KamoFileSchema new]; }
+ (KamoAnySchema *)any { return [KamoAnySchema new]; }

+ (KamoEnumSchema *(^)(NSArray *))enumOf {
    return ^KamoEnumSchema *(NSArray *choices) {
        KamoEnumSchema *schema = [KamoEnumSchema new];
        schema.choices = choices ?: @[];
        return schema;
    };
}

+ (KamoArraySchema *(^)(KamoSchema *))array {
    return ^KamoArraySchema *(KamoSchema *items) {
        if (![items isKindOfClass:[KamoSchema class]]) {
            [NSException raise:NSInvalidArgumentException format:@"KamoV.array expects a KamoSchema for its items"];
        }
        KamoArraySchema *schema = [KamoArraySchema new];
        schema.items = items;
        return schema;
    };
}

+ (KamoObjectSchema *(^)(NSDictionary<NSString *, KamoSchema *> *))object {
    return ^KamoObjectSchema *(NSDictionary<NSString *, KamoSchema *> *fields) {
        KamoObjectSchema *schema = [KamoObjectSchema new];
        schema.fields = fields ?: @{};
        return schema;
    };
}

@end

#import "KamoViewInternal.h"

#include <math.h>
#include <time.h>

// The integer value of a range() bound; NO when it does not fit a long long
// (or is NaN), so no conversion is undefined.
static BOOL KVRangeBound(NSNumber *number, long long *value) {
    const char *type = number.objCType;
    char t = type ? type[0] : 'q';
    if (t == 'f' || t == 'd') {
        double d = number.doubleValue;
        if (!(d > -9223372036854775808.0 && d < 9223372036854775808.0)) return NO;
        *value = (long long)d;
        return YES;
    }
    if ((t == 'Q' || t == 'L' || t == 'I') && number.unsignedLongLongValue > (unsigned long long)LLONG_MAX) return NO;
    *value = number.longLongValue;
    return YES;
}

static id KVArg(NSArray *arguments, NSUInteger index) {
    return index < arguments.count ? KVUnwrap(arguments[index]) : nil;
}

static NSString *KVArgString(NSArray *arguments, NSUInteger index, KamoViewHelperContext *context) {
    return KVStringify(KVArg(arguments, index), context.state);
}

static void KVHelperFail(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2) __attribute__((noreturn));
static void KVHelperFail(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *reason = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}

#pragma mark - JSON

static void KVAppendJSONString(NSMutableString *out, NSString *string) {
    [out appendString:@"\""];
    NSUInteger length = string.length;
    NSUInteger runStart = 0;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [string characterAtIndex:i];
        NSString *escape = nil;
        switch (c) {
            case '"': escape = @"\\\""; break;
            case '\\': escape = @"\\\\"; break;
            case '\n': escape = @"\\n"; break;
            case '\r': escape = @"\\r"; break;
            case '\t': escape = @"\\t"; break;
            default:
                // < > & ' and the JS line separators are escaped so the JSON can
                // be embedded raw in a <script> element or an HTML attribute.
                if (c < 0x20 || c == '<' || c == '>' || c == '&' || c == '\'' || c == 0x2028 || c == 0x2029) {
                    escape = [NSString stringWithFormat:@"\\u%04x", c];
                }
        }
        if (!escape) continue;
        if (i > runStart) [out appendString:[string substringWithRange:NSMakeRange(runStart, i - runStart)]];
        [out appendString:escape];
        runStart = i + 1;
    }
    if (runStart < length) [out appendString:[string substringFromIndex:runStart]];
    [out appendString:@"\""];
}

static NSString *KVISODate(NSDate *date) {
    double seconds = date.timeIntervalSince1970;
    time_t whole = (time_t)floor(seconds);
    int millis = (int)llround((seconds - (double)whole) * 1000);
    if (millis == 1000) { whole++; millis = 0; }
    struct tm tm;
    gmtime_r(&whole, &tm);
    return [NSString stringWithFormat:@"%04d-%02d-%02dT%02d:%02d:%02d.%03dZ", tm.tm_year + 1900, tm.tm_mon + 1,
            tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec, millis];
}

static void KVAppendJSON(NSMutableString *out, id value, NSUInteger depth) {
    value = KVUnwrap(value);
    if (!value || depth > 64) {
        [out appendString:@"null"];
    } else if (KamoConformsToProtocol(value, @protocol(KamoJSONRepresentable))) {
        KVAppendJSON(out, [value JSONRepresentation], depth + 1);
    } else if ([value isKindOfClass:[NSString class]]) {
        KVAppendJSONString(out, value);
    } else if ([value isKindOfClass:[KamoViewSafeString class]]) {
        KVAppendJSONString(out, [(KamoViewSafeString *)value string]);
    } else if ([value isKindOfClass:[NSNumber class]]) {
        double d = [value doubleValue];
        [out appendString:(isnan(d) || isinf(d)) ? @"null" : KVFormatNumber(value)];
    } else if ([value isKindOfClass:[NSDate class]]) {
        KVAppendJSONString(out, KVISODate(value));
    } else if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = value;
        NSMutableArray *keys = [NSMutableArray arrayWithCapacity:dict.count];
        for (id key in dict) [keys addObject:key];
        [keys sortUsingComparator:^NSComparisonResult(id a, id b) {
            return [KVStringify(a, nil) compare:KVStringify(b, nil)];
        }];
        [out appendString:@"{"];
        BOOL first = YES;
        for (id key in keys) {
            if (!first) [out appendString:@","];
            first = NO;
            KVAppendJSONString(out, KVStringify(key, nil));
            [out appendString:@":"];
            KVAppendJSON(out, dict[key], depth + 1);
        }
        [out appendString:@"}"];
    } else if ([value isKindOfClass:[NSArray class]] || [value isKindOfClass:[NSSet class]] ||
               [value isKindOfClass:[NSOrderedSet class]]) {
        [out appendString:@"["];
        BOOL first = YES;
        for (id item in value) {
            if (!first) [out appendString:@","];
            first = NO;
            KVAppendJSON(out, item, depth + 1);
        }
        [out appendString:@"]"];
    } else {
        KVAppendJSONString(out, [value description] ?: @"");
    }
}

#pragma mark - Dates

static NSDate *KVParseDate(id value, KamoViewEngine *engine) {
    if ([value isKindOfClass:[NSDate class]]) return value;
    if ([value isKindOfClass:[NSNumber class]]) return [NSDate dateWithTimeIntervalSince1970:[value doubleValue]];
    if (![value isKindOfClass:[NSString class]]) return nil;

    static NSArray<NSDateFormatter *> *formatters;
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *list = [NSMutableArray array];
        NSLocale *posix = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        for (NSString *format in @[@"yyyy-MM-dd'T'HH:mm:ss.SSSZZZZZ", @"yyyy-MM-dd'T'HH:mm:ssZZZZZ",
                                   @"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", @"yyyy-MM-dd'T'HH:mm:ss'Z'",
                                   @"yyyy-MM-dd'T'HH:mm:ss", @"yyyy-MM-dd HH:mm:ss", @"yyyy-MM-dd"]) {
            NSDateFormatter *formatter = [NSDateFormatter new];
            formatter.locale = posix;
            formatter.dateFormat = format;
            if ([format hasSuffix:@"'Z'"]) formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
            [list addObject:formatter];
        }
        formatters = list;
        lock = [NSLock new];
    });

    NSDate *date = nil;
    [lock lock];
    for (NSDateFormatter *formatter in formatters) {
        if (![formatter.dateFormat hasSuffix:@"'Z'"] && ![formatter.dateFormat hasSuffix:@"ZZZZZ"]) {
            formatter.timeZone = engine.timeZone ?: [NSTimeZone defaultTimeZone];
        }
        date = [formatter dateFromString:value];
        if (date) break;
    }
    [lock unlock];
    return date;
}

#pragma mark - Built-ins

void KVRegisterBuiltinHelpers(KamoViewEngine *engine) {
    [engine registerHelper:@"upper" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return KVArgString(args, 0, ctx).uppercaseString;
    }];
    [engine registerHelper:@"lower" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return KVArgString(args, 0, ctx).lowercaseString;
    }];
    [engine registerHelper:@"capitalize" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        NSString *s = KVArgString(args, 0, ctx);
        if (s.length == 0) return s;
        NSRange first = [s rangeOfComposedCharacterSequenceAtIndex:0];
        return [[s substringWithRange:first].uppercaseString stringByAppendingString:[s substringFromIndex:NSMaxRange(first)]];
    }];
    [engine registerHelper:@"truncate" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        NSString *s = KVArgString(args, 0, ctx);
        NSNumber *limit = args.count > 1 ? KVToNumber(KVArg(args, 1)) : nil;
        if (!limit || limit.doubleValue < 0) KVHelperFail(@"truncate(text, length): length must be a positive number");
        NSUInteger n = limit.unsignedIntegerValue;
        if (s.length <= n) return s;
        NSString *suffix = args.count > 2 ? KVArgString(args, 2, ctx) : @"...";
        // Cut on a character boundary so emoji and accents are never split.
        NSUInteger end = 0;
        while (end < s.length) {
            NSRange character = [s rangeOfComposedCharacterSequenceAtIndex:end];
            if (NSMaxRange(character) > n) break;
            end = NSMaxRange(character);
        }
        return [[s substringToIndex:end] stringByAppendingString:suffix];
    }];
    [engine registerHelper:@"json" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        NSMutableString *out = [NSMutableString string];
        KVAppendJSON(out, KVArg(args, 0), 0);
        return out;
    }];
    [engine registerHelper:@"default" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        id value = KVArg(args, 0);
        BOOL empty = !value || ([value isKindOfClass:[NSString class]] && [value length] == 0);
        return empty ? KVArg(args, 1) : value;
    }];
    [engine registerHelper:@"length" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return @(MAX(KVLength(KVArg(args, 0)), 0));
    }];
    [engine registerHelper:@"join" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        NSArray *items, *keys;
        if (!KVIterate(KVArg(args, 0), &items, &keys)) {
            KVHelperFail(@"join(items, separator): items must be a collection, got %@", KVTypeName(KVArg(args, 0)));
        }
        NSString *separator = args.count > 1 ? KVArgString(args, 1, ctx) : @", ";
        NSMutableArray *parts = [NSMutableArray arrayWithCapacity:items.count];
        for (id item in items) [parts addObject:KVStringify(item, ctx.state)];
        return [parts componentsJoinedByString:separator];
    }];
    [engine registerHelper:@"nl2br" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        NSString *escaped = KVEscapeHTML(KVArgString(args, 0, ctx));
        escaped = [escaped stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        escaped = [escaped stringByReplacingOccurrencesOfString:@"\n" withString:@"<br>\n"];
        return [KamoViewSafeString stringWithString:escaped];
    }];
    [engine registerHelper:@"date" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        id value = KVArg(args, 0);
        if (!value) return nil;
        NSDate *date = KVParseDate(value, ctx.engine);
        if (!date) KVHelperFail(@"date(value, format): cannot read a date from %@ '%@'", KVTypeName(value), value);
        NSString *format = args.count > 1 ? KVArgString(args, 1, ctx) : nil;
        return [ctx.state formatDate:date format:format];
    }];
    [engine registerHelper:@"route" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        KamoRouter *router = ctx.engine.router;
        if (!router) KVHelperFail(@"route() needs a router: call [app useViews] or set engine.router");
        id name = KVArg(args, 0);
        if (![name isKindOfClass:[NSString class]]) KVHelperFail(@"route(name, params): name must be a string");
        id params = KVArg(args, 1);
        if (params && ![params isKindOfClass:[NSDictionary class]]) {
            KVHelperFail(@"route(name, params): params must be a dictionary, got %@", KVTypeName(params));
        }
        NSMutableDictionary *clean = [NSMutableDictionary dictionary];
        [(NSDictionary *)params enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
            if (KVUnwrap(obj)) clean[key] = obj;
        }];
        return [router urlFor:name params:clean];
    }];
    [engine registerHelper:@"asset" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        NSString *path = KVArgString(args, 0, ctx);
        if ([path rangeOfString:@"://"].location != NSNotFound || [path hasPrefix:@"//"]) return path;
        while ([path hasPrefix:@"/"]) path = [path substringFromIndex:1];
        return [@"/" stringByAppendingString:path];
    }];
    KamoViewHelper safe = ^id(NSArray *args, KamoViewHelperContext *ctx) {
        return [KamoViewSafeString stringWithString:KVArgString(args, 0, ctx)];
    };
    [engine registerHelper:@"safe" block:safe];
    [engine registerHelper:@"raw" block:safe];
    [engine registerHelper:@"range" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        NSNumber *start = KVToNumber(KVArg(args, 0)), *end = KVToNumber(KVArg(args, 1));
        if (!start || !end || args.count < 2) KVHelperFail(@"range(start, end) expects two numbers");
        long long from = 0, to = 0, diff = 0;
        if (!KVRangeBound(start, &from) || !KVRangeBound(end, &to) || __builtin_sub_overflow(to, from, &diff)
            || diff >= 100000 || diff <= -100000) {
            KVHelperFail(@"range(start, end) is limited to 100000 items");
        }
        long long step = from <= to ? 1 : -1;
        NSMutableArray *list = [NSMutableArray array];
        for (long long i = from;; i += step) {
            [list addObject:@(i)];
            if (i == to) break;
        }
        return list;
    }];
    [engine registerHelper:@"old" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        id value = KVOldInput(ctx.state, KVArgString(args, 0, ctx));
        if (value) return value;
        return args.count > 1 ? KVArg(args, 1) : @"";
    }];
    [engine registerHelper:@"hasError" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return KVBool(KVValidationMessages(ctx.state, KVArgString(args, 0, ctx)).count > 0);
    }];
    [engine registerHelper:@"error" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return KVValidationMessages(ctx.state, KVArgString(args, 0, ctx)).firstObject;
    }];
    [engine registerHelper:@"errors" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        return KVValidationMessages(ctx.state, KVArgString(args, 0, ctx));
    }];
    [engine registerHelper:@"csrfField" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
        id token = [ctx valueForVariable:@"csrfToken"];
        if (!token) KVHelperFail(@"csrfField(): no csrfToken variable (is the CSRF middleware enabled?)");
        NSString *html = [NSString stringWithFormat:@"<input type=\"hidden\" name=\"_csrf\" value=\"%@\">",
                          KVEscapeHTML(KVStringify(token, nil))];
        return [KamoViewSafeString stringWithString:html];
    }];
}

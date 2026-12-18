#import "KamoORMInternal.h"

#include <math.h>
#include <string.h>

static BOOL KamoIsUpper(unichar c) { return c >= 'A' && c <= 'Z'; }
static BOOL KamoIsLower(unichar c) { return c >= 'a' && c <= 'z'; }
static BOOL KamoIsDigit(unichar c) { return c >= '0' && c <= '9'; }

NSString *KamoORMSnakeCase(NSString *name) {
    NSUInteger length = name.length;
    NSMutableString *result = [NSMutableString stringWithCapacity:length + 4];
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [name characterAtIndex:i];
        if (KamoIsUpper(c)) {
            unichar prev = i > 0 ? [name characterAtIndex:i - 1] : 0;
            unichar next = i + 1 < length ? [name characterAtIndex:i + 1] : 0;
            BOOL boundary = i > 0 && prev != '_' &&
                (KamoIsLower(prev) || KamoIsDigit(prev) || (KamoIsUpper(prev) && KamoIsLower(next)));
            if (boundary) [result appendString:@"_"];
            [result appendFormat:@"%C", (unichar)(c + ('a' - 'A'))];
        } else {
            [result appendFormat:@"%C", c];
        }
    }
    return result;
}

static NSString *KamoORMPluralizeWord(NSString *word) {
    static NSDictionary<NSString *, NSString *> *irregular;
    static NSSet<NSString *> *uncountable;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        irregular = @{
            @"person": @"people", @"man": @"men", @"woman": @"women", @"child": @"children",
            @"mouse": @"mice", @"goose": @"geese", @"tooth": @"teeth", @"foot": @"feet",
            @"ox": @"oxen", @"quiz": @"quizzes", @"leaf": @"leaves", @"index": @"indices",
        };
        uncountable = [NSSet setWithArray:@[
            @"sheep", @"fish", @"series", @"species", @"news", @"information", @"equipment",
            @"data", @"metadata", @"media", @"money", @"rice", @"feedback", @"people", @"children",
        ]];
    });
    NSString *lower = word.lowercaseString;
    if (lower.length == 0 || [uncountable containsObject:lower]) return word;
    if (irregular[lower]) return irregular[lower];

    if ([lower hasSuffix:@"sis"]) {
        return [[word substringToIndex:word.length - 2] stringByAppendingString:@"es"];
    }
    if ([lower hasSuffix:@"s"] || [lower hasSuffix:@"x"] || [lower hasSuffix:@"z"] ||
        [lower hasSuffix:@"ch"] || [lower hasSuffix:@"sh"]) {
        return [word stringByAppendingString:@"es"];
    }
    if ([lower hasSuffix:@"y"] && lower.length > 1) {
        unichar before = [lower characterAtIndex:lower.length - 2];
        if (!strchr("aeiou", (char)before)) {
            return [[word substringToIndex:word.length - 1] stringByAppendingString:@"ies"];
        }
    }
    if ([lower hasSuffix:@"ife"]) {
        return [[word substringToIndex:word.length - 2] stringByAppendingString:@"ves"];
    }
    if ([lower hasSuffix:@"lf"]) {
        return [[word substringToIndex:word.length - 1] stringByAppendingString:@"ves"];
    }
    return [word stringByAppendingString:@"s"];
}

NSString *KamoORMPluralize(NSString *word) {
    NSRange underscore = [word rangeOfString:@"_" options:NSBackwardsSearch];
    if (underscore.location == NSNotFound) return KamoORMPluralizeWord(word);
    NSString *head = [word substringToIndex:underscore.location + 1];
    return [head stringByAppendingString:KamoORMPluralizeWord([word substringFromIndex:underscore.location + 1])];
}

BOOL KamoORMIsIdentifier(NSString *name) {
    NSUInteger length = name.length;
    if (length == 0 || length > 128) return NO;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [name characterAtIndex:i];
        BOOL ok = KamoIsUpper(c) || KamoIsLower(c) || c == '_' || (i > 0 && KamoIsDigit(c));
        if (!ok) return NO;
    }
    return YES;
}

static void KamoRaiseInvalidIdentifier(NSString *name) {
    [NSException raise:NSInvalidArgumentException format:@"invalid SQL identifier: \"%@\"", name];
}

NSString *KamoORMQuoteName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || !KamoORMIsIdentifier(name)) KamoRaiseInvalidIdentifier(name);
    return [NSString stringWithFormat:@"\"%@\"", name];
}

NSString *KamoORMQuoteColumn(NSString *column, BOOL allowAlias) {
    if (![column isKindOfClass:[NSString class]]) KamoRaiseInvalidIdentifier(column);
    NSString *trimmed = [column stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (allowAlias) {
        NSRange as = [trimmed rangeOfString:@" as " options:NSCaseInsensitiveSearch];
        if (as.location != NSNotFound) {
            NSString *expr = [trimmed substringToIndex:as.location];
            NSString *alias = [[trimmed substringFromIndex:NSMaxRange(as)]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            return [NSString stringWithFormat:@"%@ AS %@", KamoORMQuoteColumn(expr, NO), KamoORMQuoteName(alias)];
        }
    }
    if ([trimmed isEqualToString:@"*"]) return @"*";
    NSArray<NSString *> *parts = [trimmed componentsSeparatedByString:@"."];
    if (parts.count == 1) return KamoORMQuoteName(parts[0]);
    if (parts.count == 2) {
        NSString *table = KamoORMQuoteName(parts[0]);
        NSString *col = [parts[1] isEqualToString:@"*"] ? @"*" : KamoORMQuoteName(parts[1]);
        return [NSString stringWithFormat:@"%@.%@", table, col];
    }
    KamoRaiseInvalidIdentifier(column);
    return nil;
}

NSString *KamoORMSQLLiteral(id value) {
    if (value == nil || value == (id)[NSNull null]) return @"NULL";
    if ([value isKindOfClass:[NSString class]]) {
        NSString *escaped = [value stringByReplacingOccurrencesOfString:@"'" withString:@"''"];
        if ([escaped rangeOfString:@"\0"].location != NSNotFound) {
            [NSException raise:NSInvalidArgumentException format:@"default value contains a NUL character"];
        }
        return [NSString stringWithFormat:@"'%@'", escaped];
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        const char *type = [value objCType];
        if (type && (type[0] == 'f' || type[0] == 'd')) {
            double d = [value doubleValue];
            if (d != d || d == INFINITY || d == -INFINITY) {
                [NSException raise:NSInvalidArgumentException format:@"default value is not finite"];
            }
            return [NSString stringWithFormat:@"%.17g", d];
        }
        return [NSString stringWithFormat:@"%lld", [value longLongValue]];
    }
    if ([value isKindOfClass:[NSDate class]]) return KamoORMSQLLiteral(KamoDateToString(value));
    [NSException raise:NSInvalidArgumentException
                format:@"unsupported default value of class %@", NSStringFromClass([value class])];
    return nil;
}

NSString *KamoORMKeyString(id value) {
    if ([value isKindOfClass:[NSNumber class]]) {
        const char *type = [value objCType];
        if (type && (type[0] == 'f' || type[0] == 'd')) {
            double d = [value doubleValue];
            if (d == (double)(long long)d) return [NSString stringWithFormat:@"%lld", (long long)d];
        }
        return [value stringValue];
    }
    if ([value isKindOfClass:[NSString class]]) return value;
    return [value description];
}

#import "KamoCLIEnvFile.h"
#import "KamoCLIArguments.h"

#include <fcntl.h>
#include <unistd.h>

NSString *KamoCLIGenerateAppKey(NSError **error) {
    unsigned char bytes[32];
    int fd = open("/dev/urandom", O_RDONLY);
    size_t filled = 0;
    if (fd >= 0) {
        while (filled < sizeof bytes) {
            ssize_t n = read(fd, bytes + filled, sizeof bytes - filled);
            if (n <= 0) break;
            filled += (size_t)n;
        }
        close(fd);
    }
    if (filled != sizeof bytes) {
        if (error) *error = KamoCLIError(@"Could not read random bytes from /dev/urandom.");
        return nil;
    }
    NSData *data = [NSData dataWithBytes:bytes length:sizeof bytes];
    return [@"base64:" stringByAppendingString:[data base64EncodedStringWithOptions:0]];
}

// Splits "export KEY = value" into key and raw value. NO for blanks/comments.
static BOOL ParseAssignment(NSString *line, NSString **key, NSString **rawValue) {
    NSString *trimmed = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!trimmed.length || [trimmed hasPrefix:@"#"]) return NO;
    if ([trimmed hasPrefix:@"export "]) {
        trimmed = [[trimmed substringFromIndex:7]
                   stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    }
    NSRange equals = [trimmed rangeOfString:@"="];
    if (equals.location == NSNotFound || equals.location == 0) return NO;
    *key = [[trimmed substringToIndex:equals.location]
            stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    *rawValue = [[trimmed substringFromIndex:NSMaxRange(equals)]
                 stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    return YES;
}

static NSString *UnquoteValue(NSString *raw) {
    unichar quote = raw.length ? [raw characterAtIndex:0] : 0;
    if (quote == '\'') {
        NSRange close = [raw rangeOfString:@"'" options:0 range:NSMakeRange(1, raw.length - 1)];
        if (close.location != NSNotFound) return [raw substringWithRange:NSMakeRange(1, close.location - 1)];
    } else if (quote == '"') {
        // Double quotes understand \" \\ and \n, like the loader.
        NSMutableString *value = [NSMutableString string];
        for (NSUInteger i = 1; i < raw.length; i++) {
            unichar c = [raw characterAtIndex:i];
            if (c == '"') return value;
            if (c == '\\' && i + 1 < raw.length) {
                unichar next = [raw characterAtIndex:++i];
                [value appendFormat:@"%C", (unichar)(next == 'n' ? '\n' : next)];
                continue;
            }
            [value appendFormat:@"%C", c];
        }
    }
    // Unquoted: an inline comment starts at " #".
    NSRange comment = [raw rangeOfString:@" #"];
    if (comment.location != NSNotFound) raw = [raw substringToIndex:comment.location];
    return [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

NSString *KamoCLIEnvValue(NSString *contents, NSString *key) {
    NSString *value = nil;
    for (NSString *line in [contents componentsSeparatedByString:@"\n"]) {
        NSString *lineKey, *raw;
        // Later assignments win, like the loader.
        if (ParseAssignment(line, &lineKey, &raw) && [lineKey isEqualToString:key]) {
            value = UnquoteValue(raw);
        }
    }
    return value;
}

static NSString *FormatValue(NSString *value) {
    NSCharacterSet *special = [NSCharacterSet characterSetWithCharactersInString:@" \t#\"'\n\\"];
    if ([value rangeOfCharacterFromSet:special].location == NSNotFound) return value;
    NSString *escaped = [value stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    return [NSString stringWithFormat:@"\"%@\"", escaped];
}

NSString *KamoCLIEnvSetValue(NSString *contents, NSString *key, NSString *value) {
    NSMutableArray<NSString *> *lines = [[contents componentsSeparatedByString:@"\n"] mutableCopy];
    NSString *assignment = [NSString stringWithFormat:@"%@=%@", key, FormatValue(value)];

    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *lineKey, *raw;
        if (ParseAssignment(lines[i], &lineKey, &raw) && [lineKey isEqualToString:key]) {
            BOOL exported = [[lines[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                             hasPrefix:@"export "];
            lines[i] = exported ? [@"export " stringByAppendingString:assignment] : assignment;
            return [lines componentsJoinedByString:@"\n"];
        }
    }

    // Append, keeping exactly one trailing newline.
    while (lines.count && [lines.lastObject length] == 0) [lines removeLastObject];
    [lines addObject:assignment];
    return [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
}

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

static NSString *KamoCLIStripInlineComment(NSString *raw) {
    NSRange comment = [raw rangeOfString:@" #"];
    NSRange tab = [raw rangeOfString:@"\t#"];
    if (tab.location < comment.location) comment = tab;
    if (comment.location != NSNotFound) raw = [raw substringToIndex:comment.location];
    return [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

// Splits "export KEY = value" into key and raw value (everything after "=",
// untrimmed). NO for blanks/comments. A CRLF line's "\r" is not part of it.
static BOOL ParseAssignment(NSString *line, NSString **key, NSString **rawValue) {
    if ([line hasSuffix:@"\r"]) line = [line substringToIndex:line.length - 1];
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
    *rawValue = [trimmed substringFromIndex:NSMaxRange(equals)];
    return YES;
}

static NSString *UnquoteValue(NSString *untrimmed) {
    NSString *raw = [untrimmed stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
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
    // Unquoted: an inline comment starts at " #" or "\t#", like the loader;
    // "KEY= # note" is empty.
    return KamoCLIStripInlineComment(untrimmed);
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
    // A CRLF file stays CRLF.
    BOOL crlf = [contents rangeOfString:@"\r\n"].location != NSNotFound;

    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *lineKey, *raw;
        if (ParseAssignment(lines[i], &lineKey, &raw) && [lineKey isEqualToString:key]) {
            BOOL exported = [[lines[i] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
                             hasPrefix:@"export "];
            NSString *line = exported ? [@"export " stringByAppendingString:assignment] : assignment;
            lines[i] = [lines[i] hasSuffix:@"\r"] ? [line stringByAppendingString:@"\r"] : line;
            return [lines componentsJoinedByString:@"\n"];
        }
    }

    // Append, keeping exactly one trailing newline.
    while (lines.count && ([lines.lastObject length] == 0 || [lines.lastObject isEqualToString:@"\r"])) {
        [lines removeLastObject];
    }
    for (NSUInteger i = 0; i < lines.count; i++) {
        if ([lines[i] hasSuffix:@"\r"]) lines[i] = [lines[i] substringToIndex:[lines[i] length] - 1];
    }
    [lines addObject:assignment];
    NSString *newline = crlf ? @"\r\n" : @"\n";
    return [[lines componentsJoinedByString:newline] stringByAppendingString:newline];
}

#import "KamoMultipart.h"
#import "KamoHTTPUtilities.h"

static const NSUInteger KamoMultipartMaxParts = 1000;

static NSUInteger KamoFindBytes(const unsigned char *haystack, NSUInteger length, NSUInteger from,
                                const unsigned char *needle, NSUInteger needleLength) {
    if (needleLength == 0 || length < needleLength) return NSNotFound;
    for (NSUInteger i = from; i + needleLength <= length; i++) {
        if (haystack[i] == needle[0] && memcmp(haystack + i, needle, needleLength) == 0) return i;
    }
    return NSNotFound;
}

static NSError *KamoMultipartError(NSString *message) {
    return [NSError errorWithDomain:@"KamoHTTP" code:400 userInfo:@{ NSLocalizedDescriptionKey: message }];
}

static NSString *KamoLatin1OrUTF8(const unsigned char *bytes, NSUInteger length) {
    NSString *s = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    return s ?: [[NSString alloc] initWithBytes:bytes length:length encoding:NSISOLatin1StringEncoding];
}

NSDictionary<NSString *, id> *KamoParseMultipart(NSData *body, NSString *boundary,
                                                 NSArray<KamoUploadedFile *> **filesOut, NSError **error) {
    if (filesOut) *filesOut = @[];
    if (boundary.length == 0 || boundary.length > 200) {
        if (error) *error = KamoMultipartError(@"Missing or invalid multipart boundary");
        return nil;
    }
    NSData *delimiter = [[@"--" stringByAppendingString:boundary] dataUsingEncoding:NSUTF8StringEncoding];
    NSData *separator = [[@"\r\n--" stringByAppendingString:boundary] dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = body.bytes;
    NSUInteger length = body.length;

    NSUInteger p = KamoFindBytes(bytes, length, 0, delimiter.bytes, delimiter.length);
    if (p == NSNotFound) {
        if (error) *error = KamoMultipartError(@"Multipart boundary not found");
        return nil;
    }

    NSMutableArray<NSString *> *pairs = [NSMutableArray array];
    NSMutableArray<KamoUploadedFile *> *files = [NSMutableArray array];
    NSUInteger parts = 0;

    while (YES) {
        NSUInteger pos = p + delimiter.length;
        if (pos + 2 <= length && bytes[pos] == '-' && bytes[pos + 1] == '-') break;
        while (pos < length && (bytes[pos] == ' ' || bytes[pos] == '\t')) pos++;
        if (pos + 2 <= length && bytes[pos] == '\r' && bytes[pos + 1] == '\n') pos += 2;
        else if (pos < length && bytes[pos] == '\n') pos += 1;
        else {
            if (error) *error = KamoMultipartError(@"Malformed multipart delimiter");
            return nil;
        }

        NSUInteger next = KamoFindBytes(bytes, length, pos, separator.bytes, separator.length);
        if (next == NSNotFound) {
            if (error) *error = KamoMultipartError(@"Unterminated multipart body");
            return nil;
        }
        if (++parts > KamoMultipartMaxParts) {
            if (error) *error = KamoMultipartError(@"Too many multipart parts");
            return nil;
        }

        // Part headers end at the first empty line.
        NSUInteger headersEnd, contentStart;
        if (next - pos >= 2 && bytes[pos] == '\r' && bytes[pos + 1] == '\n') {
            headersEnd = pos;
            contentStart = pos + 2;
        } else {
            headersEnd = KamoFindBytes(bytes, next, pos, (const unsigned char *)"\r\n\r\n", 4);
            if (headersEnd == NSNotFound) {
                if (error) *error = KamoMultipartError(@"Malformed multipart part headers");
                return nil;
            }
            contentStart = headersEnd + 4;
        }

        NSString *headerText = KamoLatin1OrUTF8(bytes + pos, headersEnd - pos) ?: @"";
        NSString *name = nil, *filename = nil, *contentType = nil;
        BOOL hasFilename = NO;
        for (NSString *line in [headerText componentsSeparatedByString:@"\r\n"]) {
            NSRange colon = [line rangeOfString:@":"];
            if (colon.location == NSNotFound) continue;
            NSString *headerName = [[line substringToIndex:colon.location]
                                    stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].lowercaseString;
            NSString *value = [line substringFromIndex:colon.location + 1];
            if ([headerName isEqualToString:@"content-disposition"]) {
                NSDictionary<NSString *, NSString *> *params;
                KamoParseHeaderParameters(value, &params);
                name = params[@"name"];
                if (params[@"filename*"]) {
                    NSString *ext = params[@"filename*"];
                    NSRange quote = [ext rangeOfString:@"''"];
                    filename = KamoPercentDecode(quote.location == NSNotFound ? ext : [ext substringFromIndex:quote.location + 2], NO);
                    hasFilename = YES;
                } else if (params[@"filename"]) {
                    filename = params[@"filename"];
                    hasFilename = YES;
                }
            } else if ([headerName isEqualToString:@"content-type"]) {
                contentType = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            }
        }

        NSUInteger contentLength = next >= contentStart ? next - contentStart : 0;
        if (name.length > 0) {
            if (hasFilename) {
                if (filename.length > 0 || contentLength > 0) {
                    NSData *data = [body subdataWithRange:NSMakeRange(contentStart, contentLength)];
                    [files addObject:[[KamoUploadedFile alloc] initWithFieldName:name
                                                                        filename:filename
                                                                     contentType:contentType
                                                                            data:data]];
                }
            } else {
                NSString *value = KamoLatin1OrUTF8(bytes + contentStart, contentLength) ?: @"";
                [pairs addObject:[NSString stringWithFormat:@"%@=%@", KamoPercentEncode(name), KamoPercentEncode(value)]];
            }
        }
        p = next + 2;
    }

    if (filesOut) *filesOut = [files copy];
    return KamoParseQueryString([pairs componentsJoinedByString:@"&"]);
}

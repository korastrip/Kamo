#import "KamoHTTPParser.h"

typedef NS_ENUM(NSInteger, KamoChunkState) {
    KamoChunkStateSize,
    KamoChunkStateData,
    KamoChunkStateDataEnd,
    KamoChunkStateTrailer,
};

static const NSUInteger KamoMaxChunkLine = 4096;

static BOOL KamoIsTChar(unsigned char c) {
    if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) return YES;
    return c != 0 && strchr("!#$%&'*+-.^_`|~", c) != NULL;
}

static NSString *KamoDecodeHeaderBytes(const unsigned char *bytes, NSUInteger length) {
    NSString *s = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    return s ?: [[NSString alloc] initWithBytes:bytes length:length encoding:NSISOLatin1StringEncoding];
}

@implementation KamoHTTPParser {
    NSMutableData *_buffer;
    NSUInteger _offset;

    NSUInteger _headerBytes;
    NSUInteger _headerCount;
    NSString *_method;
    NSString *_target;
    NSString *_version;
    NSMutableArray<NSString *> *_headerNames;
    NSMutableDictionary<NSString *, NSMutableArray<NSString *> *> *_headerValues;

    BOOL _chunked;
    unsigned long long _remaining;
    KamoChunkState _chunkState;
    NSMutableData *_body;
    BOOL _expectContinue;
}

- (instancetype)init {
    if ((self = [super init])) {
        _maxBodySize = 10 * 1024 * 1024;
        _maxHeaderSize = 64 * 1024;
        _maxHeaderCount = 100;
        _buffer = [NSMutableData data];
        [self resetMessage];
    }
    return self;
}

- (void)resetMessage {
    _state = KamoHTTPParserStateIdle;
    _headerBytes = 0;
    _headerCount = 0;
    _method = nil;
    _target = nil;
    _version = nil;
    _headerNames = [NSMutableArray array];
    _headerValues = [NSMutableDictionary dictionary];
    _chunked = NO;
    _remaining = 0;
    _chunkState = KamoChunkStateSize;
    _body = nil;
    _expectContinue = NO;
}

- (void)appendData:(NSData *)data {
    [_buffer appendData:data];
}

- (void)appendBytes:(const void *)bytes length:(NSUInteger)length {
    [_buffer appendBytes:bytes length:length];
}

- (BOOL)expectsContinue {
    return _expectContinue && _state == KamoHTTPParserStateBody;
}

- (BOOL)hasPartialRequest {
    if (_state == KamoHTTPParserStateHeaders || _state == KamoHTTPParserStateBody) return YES;
    if (_state != KamoHTTPParserStateIdle || _buffer.length <= _offset) return NO;
    // Half of a blank line between requests ("\r") is not a request.
    return !(_buffer.length - _offset == 1 && ((const unsigned char *)_buffer.bytes)[_offset] == '\r');
}

- (KamoHTTPParserState)fail:(NSInteger)status message:(NSString *)message {
    _state = KamoHTTPParserStateError;
    _errorStatusCode = status;
    _errorMessage = [message copy];
    return _state;
}

// Finds the next line starting at _offset. Returns NO if no full line is
// buffered. `length` excludes the line ending, `consumed` includes it.
- (BOOL)nextLine:(const unsigned char **)line length:(NSUInteger *)length consumed:(NSUInteger *)consumed {
    const unsigned char *bytes = _buffer.bytes;
    NSUInteger end = _buffer.length;
    const unsigned char *start = bytes + _offset;
    const unsigned char *nl = memchr(start, '\n', end - _offset);
    if (nl == NULL) return NO;
    NSUInteger len = (NSUInteger)(nl - start);
    *consumed = len + 1;
    if (len > 0 && start[len - 1] == '\r') len--;
    *line = start;
    *length = len;
    return YES;
}

- (KamoHTTPParserState)parse {
    while (YES) {
        switch (_state) {
            case KamoHTTPParserStateComplete:
            case KamoHTTPParserStateError:
                [self compact];
                return _state;
            case KamoHTTPParserStateIdle:
            case KamoHTTPParserStateHeaders: {
                if (![self parseHeaderLine]) {
                    [self compact];
                    return _state;
                }
                break;
            }
            case KamoHTTPParserStateBody: {
                if (![self parseBody]) {
                    [self compact];
                    return _state;
                }
                break;
            }
        }
    }
}

// Returns YES if progress was made and parsing should continue.
- (BOOL)parseHeaderLine {
    if (_buffer.length == _offset) return NO;
    const unsigned char *line;
    NSUInteger length, consumed;
    if (![self nextLine:&line length:&length consumed:&consumed]) {
        if (_headerBytes + (_buffer.length - _offset) > _maxHeaderSize) {
            [self fail:431 message:@"Request header fields too large"];
            return YES;
        }
        if (_state == KamoHTTPParserStateIdle) {
            // A lone "\r" of a blank line is not the start of a request yet.
            const unsigned char *bytes = (const unsigned char *)_buffer.bytes + _offset;
            BOOL onlyCR = _buffer.length - _offset == 1 && bytes[0] == '\r';
            if (!onlyCR) _state = KamoHTTPParserStateHeaders;
        }
        return NO;
    }
    _headerBytes += consumed;
    _offset += consumed;
    if (_headerBytes > _maxHeaderSize) {
        [self fail:431 message:@"Request header fields too large"];
        return YES;
    }
    if (memchr(line, '\0', length) != NULL || memchr(line, '\r', length) != NULL) {
        [self fail:400 message:@"Invalid characters in request head"];
        return YES;
    }

    if (_method == nil) {
        // Robustness (RFC 9112 2.2): ignore empty lines before the request line.
        // They do not start a request: stay idle (keep-alive, not the read
        // timeout) and do not count them against the header size.
        if (length == 0) {
            _state = KamoHTTPParserStateIdle;
            _headerBytes = 0;
            return YES;
        }
        _state = KamoHTTPParserStateHeaders;
        [self parseRequestLine:line length:length];
        return YES;
    }

    if (length == 0) {
        [self finishHeaders];
        return YES;
    }
    [self parseHeaderField:line length:length];
    return YES;
}

- (void)parseRequestLine:(const unsigned char *)line length:(NSUInteger)length {
    const unsigned char *sp1 = memchr(line, ' ', length);
    if (sp1 == NULL) { [self fail:400 message:@"Malformed request line"]; return; }
    NSUInteger methodLength = (NSUInteger)(sp1 - line);
    const unsigned char *rest = sp1 + 1;
    NSUInteger restLength = length - methodLength - 1;
    const unsigned char *sp2 = memchr(rest, ' ', restLength);
    if (sp2 == NULL) { [self fail:400 message:@"Malformed request line"]; return; }
    NSUInteger targetLength = (NSUInteger)(sp2 - rest);
    const unsigned char *version = sp2 + 1;
    NSUInteger versionLength = restLength - targetLength - 1;

    if (methodLength == 0 || targetLength == 0 || versionLength == 0) {
        [self fail:400 message:@"Malformed request line"];
        return;
    }
    for (NSUInteger i = 0; i < methodLength; i++) {
        if (!KamoIsTChar(line[i])) { [self fail:400 message:@"Invalid method"]; return; }
    }
    for (NSUInteger i = 0; i < targetLength; i++) {
        if (rest[i] <= 0x20 || rest[i] == 0x7F) { [self fail:400 message:@"Invalid request target"]; return; }
    }
    if (versionLength != 8 || memcmp(version, "HTTP/", 5) != 0 ||
        version[5] < '0' || version[5] > '9' || version[6] != '.' || version[7] < '0' || version[7] > '9') {
        [self fail:400 message:@"Malformed HTTP version"];
        return;
    }
    if (version[5] != '1' || (version[7] != '0' && version[7] != '1')) {
        [self fail:505 message:@"HTTP version not supported"];
        return;
    }

    _method = [[NSString alloc] initWithBytes:line length:methodLength encoding:NSASCIIStringEncoding];
    _target = KamoDecodeHeaderBytes(rest, targetLength);
    _version = version[7] == '0' ? @"HTTP/1.0" : @"HTTP/1.1";
}

- (void)parseHeaderField:(const unsigned char *)line length:(NSUInteger)length {
    if (line[0] == ' ' || line[0] == '\t') {
        [self fail:400 message:@"Obsolete header line folding is not supported"];
        return;
    }
    if (++_headerCount > _maxHeaderCount) {
        [self fail:431 message:@"Too many header fields"];
        return;
    }
    const unsigned char *colon = memchr(line, ':', length);
    if (colon == NULL || colon == line) { [self fail:400 message:@"Malformed header field"]; return; }
    NSUInteger nameLength = (NSUInteger)(colon - line);
    for (NSUInteger i = 0; i < nameLength; i++) {
        if (!KamoIsTChar(line[i])) { [self fail:400 message:@"Invalid header field name"]; return; }
    }
    const unsigned char *value = colon + 1;
    NSUInteger valueLength = length - nameLength - 1;
    while (valueLength > 0 && (value[0] == ' ' || value[0] == '\t')) { value++; valueLength--; }
    while (valueLength > 0 && (value[valueLength - 1] == ' ' || value[valueLength - 1] == '\t')) valueLength--;

    NSString *name = [[[NSString alloc] initWithBytes:line length:nameLength encoding:NSASCIIStringEncoding] lowercaseString];
    NSString *string = KamoDecodeHeaderBytes(value, valueLength) ?: @"";
    NSMutableArray *values = _headerValues[name];
    if (values == nil) {
        values = [NSMutableArray array];
        _headerValues[name] = values;
        [_headerNames addObject:name];
    }
    [values addObject:string];
}

- (void)finishHeaders {
    NSArray<NSString *> *transferEncoding = _headerValues[@"transfer-encoding"];
    NSArray<NSString *> *contentLength = _headerValues[@"content-length"];

    if (transferEncoding != nil) {
        if ([_version isEqualToString:@"HTTP/1.0"]) {
            [self fail:400 message:@"Transfer-Encoding is not allowed in HTTP/1.0"];
            return;
        }
        if (contentLength != nil) {
            [self fail:400 message:@"Both Transfer-Encoding and Content-Length are present"];
            return;
        }
        NSArray *codings = [[transferEncoding componentsJoinedByString:@","] componentsSeparatedByString:@","];
        NSMutableArray *tokens = [NSMutableArray array];
        for (NSString *coding in codings) {
            NSString *t = [coding stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].lowercaseString;
            if (t.length) [tokens addObject:t];
        }
        if (tokens.count == 0) { [self fail:400 message:@"Empty Transfer-Encoding"]; return; }
        if (tokens.count != 1 || ![tokens[0] isEqualToString:@"chunked"]) {
            [self fail:501 message:@"Unsupported Transfer-Encoding"];
            return;
        }
        _chunked = YES;
        _chunkState = KamoChunkStateSize;
    } else if (contentLength != nil) {
        unsigned long long value = 0;
        BOOL first = YES;
        for (NSString *entry in [[contentLength componentsJoinedByString:@","] componentsSeparatedByString:@","]) {
            NSString *t = [entry stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if (t.length == 0 || t.length > 19) { [self fail:400 message:@"Invalid Content-Length"]; return; }
            unsigned long long v = 0;
            for (NSUInteger i = 0; i < t.length; i++) {
                unichar c = [t characterAtIndex:i];
                if (c < '0' || c > '9') { [self fail:400 message:@"Invalid Content-Length"]; return; }
                v = v * 10 + (c - '0');
            }
            if (!first && v != value) { [self fail:400 message:@"Conflicting Content-Length values"]; return; }
            value = v;
            first = NO;
        }
        if (value > _maxBodySize) { [self fail:413 message:@"Request body too large"]; return; }
        _remaining = value;
    }

    NSString *expect = [_headerValues[@"expect"] componentsJoinedByString:@","];
    if (expect != nil && [_version isEqualToString:@"HTTP/1.1"]) {
        NSString *t = [expect stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]].lowercaseString;
        if (![t isEqualToString:@"100-continue"]) { [self fail:417 message:@"Unsupported expectation"]; return; }
        _expectContinue = YES;
    }

    _body = [NSMutableData data];
    if (_chunked || _remaining > 0) {
        _state = KamoHTTPParserStateBody;
    } else {
        _state = KamoHTTPParserStateComplete;
    }
}

- (BOOL)parseBody {
    NSUInteger available = _buffer.length - _offset;
    const unsigned char *bytes = (const unsigned char *)_buffer.bytes + _offset;

    if (!_chunked) {
        if (available == 0) return NO;
        NSUInteger take = (NSUInteger)MIN((unsigned long long)available, _remaining);
        [_body appendBytes:bytes length:take];
        _offset += take;
        _remaining -= take;
        if (_remaining == 0) _state = KamoHTTPParserStateComplete;
        return YES;
    }

    switch (_chunkState) {
        case KamoChunkStateSize: {
            const unsigned char *line;
            NSUInteger length, consumed;
            if (![self nextLine:&line length:&length consumed:&consumed]) {
                if (available > KamoMaxChunkLine) [self fail:400 message:@"Chunk size line too long"];
                return _state == KamoHTTPParserStateError;
            }
            if (consumed > KamoMaxChunkLine) { [self fail:400 message:@"Chunk size line too long"]; return YES; }
            _offset += consumed;
            unsigned long long size = 0;
            NSUInteger digits = 0;
            NSUInteger i = 0;
            for (; i < length; i++) {
                unsigned char c = line[i];
                int v;
                if (c >= '0' && c <= '9') v = c - '0';
                else if (c >= 'a' && c <= 'f') v = c - 'a' + 10;
                else if (c >= 'A' && c <= 'F') v = c - 'A' + 10;
                else break;
                if (++digits > 15) { [self fail:413 message:@"Chunk too large"]; return YES; }
                size = size * 16 + (unsigned long long)v;
            }
            while (i < length && (line[i] == ' ' || line[i] == '\t')) i++;
            if (digits == 0 || (i < length && line[i] != ';')) {
                [self fail:400 message:@"Invalid chunk size"];
                return YES;
            }
            if (size == 0) {
                _chunkState = KamoChunkStateTrailer;
            } else {
                if (_body.length + size > _maxBodySize) { [self fail:413 message:@"Request body too large"]; return YES; }
                _remaining = size;
                _chunkState = KamoChunkStateData;
            }
            return YES;
        }
        case KamoChunkStateData: {
            if (available == 0) return NO;
            NSUInteger take = (NSUInteger)MIN((unsigned long long)available, _remaining);
            [_body appendBytes:bytes length:take];
            _offset += take;
            _remaining -= take;
            if (_remaining == 0) _chunkState = KamoChunkStateDataEnd;
            return YES;
        }
        case KamoChunkStateDataEnd: {
            if (available == 0) return NO;
            if (bytes[0] == '\n') { _offset += 1; _chunkState = KamoChunkStateSize; return YES; }
            if (available < 2) return NO;
            if (bytes[0] != '\r' || bytes[1] != '\n') { [self fail:400 message:@"Missing CRLF after chunk data"]; return YES; }
            _offset += 2;
            _chunkState = KamoChunkStateSize;
            return YES;
        }
        case KamoChunkStateTrailer: {
            const unsigned char *line;
            NSUInteger length, consumed;
            if (![self nextLine:&line length:&length consumed:&consumed]) {
                if (_headerBytes + available > _maxHeaderSize) [self fail:431 message:@"Trailer section too large"];
                return _state == KamoHTTPParserStateError;
            }
            _offset += consumed;
            _headerBytes += consumed;
            if (_headerBytes > _maxHeaderSize) { [self fail:431 message:@"Trailer section too large"]; return YES; }
            // Trailer fields are read and discarded.
            if (length == 0) _state = KamoHTTPParserStateComplete;
            return YES;
        }
    }
    return NO;
}

- (void)compact {
    if (_offset == 0) return;
    if (_offset >= _buffer.length) {
        _buffer.length = 0;
    } else {
        [_buffer replaceBytesInRange:NSMakeRange(0, _offset) withBytes:NULL length:0];
    }
    _offset = 0;
}

- (KamoRequest *)takeRequest {
    if (_state != KamoHTTPParserStateComplete) return nil;
    NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithCapacity:_headerNames.count];
    for (NSString *name in _headerNames) {
        NSString *separator = [name isEqualToString:@"cookie"] ? @"; " : @", ";
        headers[name] = [_headerValues[name] componentsJoinedByString:separator];
    }
    KamoRequest *request = [[KamoRequest alloc] initWithMethod:_method target:_target headers:headers body:_body];
    request.httpVersion = _version;
    [self resetMessage];
    return request;
}

+ (KamoRequest *)parseRequest:(NSData *)data statusCode:(NSInteger *)statusCode {
    KamoHTTPParser *parser = [self new];
    [parser appendData:data];
    KamoHTTPParserState state = [parser parse];
    if (statusCode) *statusCode = state == KamoHTTPParserStateError ? parser.errorStatusCode : 0;
    return [parser takeRequest];
}

@end

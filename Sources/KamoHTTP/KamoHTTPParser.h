#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoRequest.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, KamoHTTPParserState) {
    /// Nothing buffered for the next request yet.
    KamoHTTPParserStateIdle = 0,
    /// Reading the request line and headers.
    KamoHTTPParserStateHeaders,
    /// Headers parsed, reading the body (Content-Length or chunked).
    KamoHTTPParserStateBody,
    /// A full request is ready: call -takeRequest.
    KamoHTTPParserStateComplete,
    /// The input is invalid: see errorStatusCode. The connection must be closed.
    KamoHTTPParserStateError,
};

/// Incremental HTTP/1.x request parser. Feed it bytes as they arrive, call
/// -parse, and take requests when they are complete. Bytes past the end of a
/// request stay buffered, so pipelined requests come out one after another.
///
///     [parser appendData:data];
///     while ([parser parse] == KamoHTTPParserStateComplete) {
///         KamoRequest *request = [parser takeRequest];
///         ...
///     }
///     if (parser.state == KamoHTTPParserStateError) { respond parser.errorStatusCode }
///
/// Not thread-safe: use one parser per connection.
@interface KamoHTTPParser : NSObject

/// Maximum body size (default 10 MiB). Larger bodies fail with 413.
@property (nonatomic) NSUInteger maxBodySize;
/// Maximum size of the request line + headers (default 64 KiB). Larger fail with 431.
@property (nonatomic) NSUInteger maxHeaderSize;
/// Maximum number of header fields (default 100). More fail with 431.
@property (nonatomic) NSUInteger maxHeaderCount;

- (void)appendData:(NSData *)data;
- (void)appendBytes:(const void *)bytes length:(NSUInteger)length;

/// Parses as far as the buffered bytes allow and returns the new state.
- (KamoHTTPParserState)parse;
@property (nonatomic, readonly) KamoHTTPParserState state;

/// Returns the completed request and resets for the next one (keeping any
/// extra buffered bytes). nil unless the state is Complete.
- (nullable KamoRequest *)takeRequest;

/// 400, 413, 417, 431, 501 or 505 once the state is Error.
@property (nonatomic, readonly) NSInteger errorStatusCode;
@property (nonatomic, copy, readonly, nullable) NSString *errorMessage;

/// YES while the current request's headers are parsed, its body is not
/// complete and it sent "Expect: 100-continue".
@property (nonatomic, readonly) BOOL expectsContinue;
/// YES if bytes are buffered that belong to a request not yet complete.
@property (nonatomic, readonly) BOOL hasPartialRequest;

/// Parses one complete request from `data` (for tests). nil if `data` is
/// incomplete or invalid; `statusCode` gets the error status (0 if incomplete).
+ (nullable KamoRequest *)parseRequest:(NSData *)data statusCode:(nullable NSInteger *)statusCode;

@end

NS_ASSUME_NONNULL_END

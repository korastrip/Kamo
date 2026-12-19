#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoCookie.h>
#import <KamoHTTP/KamoRenderable.h>

NS_ASSUME_NONNULL_BEGIN

@class KamoRequest;

/// An outgoing HTTP response. The body is buffered in memory, except when
/// `filePath` is set, in which case the server streams the file.
///
/// Configuration methods return `self` so they chain:
///     [[[res status:201] header:@"X-Id" value:@"7"] json:post];
@interface KamoResponse : NSObject

/// The request this response answers. Used by -negotiate: and -back.
/// Strong (a request never references its response): a weak reference would
/// take the runtime's weak-table locks on every request.
@property (nonatomic, strong, nullable) KamoRequest *request;

@property (nonatomic) NSInteger statusCode;
/// Header name -> value, case preserved. Use -header:value: to set.
@property (nonatomic, strong, readonly) NSMutableDictionary<NSString *, NSString *> *headers;
@property (nonatomic, copy, nullable) NSData *body;
/// When set, the server streams this file as the body.
@property (nonatomic, copy, nullable) NSString *filePath;
@property (nonatomic, copy, readonly) NSArray<KamoCookie *> *cookies;
/// YES once a body, a file, a redirect or an explicit empty response was set.
@property (nonatomic, readonly) BOOL hasContent;

#pragma mark Chainable configuration

- (instancetype)status:(NSInteger)statusCode;
/// Case-insensitive: replaces an existing header with the same name. nil removes it.
- (instancetype)header:(NSString *)name value:(nullable NSString *)value;
- (nullable NSString *)headerValue:(NSString *)name;
/// Sets Content-Type. "json", "html", "text", "plist" are accepted as shortcuts.
- (instancetype)type:(NSString *)contentType;

#pragma mark Bodies

/// Picks the representation from the value:
///   NSData -> application/octet-stream (unless a type is set)
///   NSString -> text/html if it starts with "<", text/plain otherwise
///   id<KamoRenderable> -> text/html
///   NSDictionary / NSArray / NSNumber / id<KamoJSONRepresentable> -> -negotiate:
///   nil -> empty body (204 if status is still 200)
- (void)send:(nullable id)value;
- (void)text:(NSString *)text;
/// NSString or id<KamoRenderable>.
- (void)html:(id)html;
/// NSJSONSerialization of `object` after converting KamoJSONRepresentable values
/// (recursively inside collections) and NSDate to ISO-8601 strings. Slashes are
/// not escaped. A Content-Type already set to a JSON media type
/// (application/json or any "+json" type) is kept.
- (void)json:(id)object;
/// XML property list, Content-Type application/x-plist.
- (void)plist:(id)object;
/// Binary property list, Content-Type application/x-plist.
- (void)binaryPlist:(id)object;
/// JSON or plist depending on the request's Accept header (JSON by default).
- (void)negotiate:(id)object;

#pragma mark Redirects and files

/// 302 Found unless a 3xx status was already set.
- (void)redirect:(NSString *)location;
- (void)redirect:(NSString *)location status:(NSInteger)statusCode;
/// Redirects to the Referer header when it points to this host (same Host
/// header, or a path), otherwise to `fallback` ("/" when empty), so a
/// crafted Referer cannot bounce the user to another site.
- (void)back:(NSString *)fallback;
/// Streams a file with a Content-Type guessed from its extension.
- (void)file:(NSString *)path;
/// Same, with Content-Disposition: attachment.
- (void)download:(NSString *)path filename:(nullable NSString *)filename;

#pragma mark Shortcuts (set status, then -send:)

- (void)noContent;
- (void)notFound:(nullable id)body;
- (void)badRequest:(nullable id)body;
- (void)unauthorized:(nullable id)body;
- (void)forbidden:(nullable id)body;
- (void)unprocessableEntity:(nullable id)body;

#pragma mark Cookies

- (void)cookie:(NSString *)name value:(NSString *)value;
- (void)setCookie:(KamoCookie *)cookie;
/// Sends an expired cookie so the browser deletes it.
- (void)clearCookie:(NSString *)name;

#pragma mark Wire format (used by KamoServer)

/// Status line + headers (including Set-Cookie, Date, Content-Length) + CRLF.
/// `contentLength` is the body or file size.
- (NSData *)serializedHeadWithContentLength:(unsigned long long)contentLength
                                  keepAlive:(BOOL)keepAlive;
/// Same, plus `X-Powered-By: <poweredBy>` unless the response already has an
/// X-Powered-By header or `poweredBy` is nil or empty.
- (NSData *)serializedHeadWithContentLength:(unsigned long long)contentLength
                                  keepAlive:(BOOL)keepAlive
                                  poweredBy:(nullable NSString *)poweredBy;

@end

/// Standard reason phrase for a status code ("Not Found").
NSString *KamoHTTPReasonPhrase(NSInteger statusCode);

NS_ASSUME_NONNULL_END

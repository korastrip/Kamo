#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A file received in a multipart/form-data body. `filename` is the client's
/// name reduced to its last path component (never contains "/" or "\\"),
/// cut at a NUL, without control characters; "." and ".." become "".
@interface KamoUploadedFile : NSObject
@property (nonatomic, copy, readonly) NSString *fieldName;
@property (nonatomic, copy, readonly, nullable) NSString *filename;
@property (nonatomic, copy, readonly, nullable) NSString *contentType;
@property (nonatomic, strong, readonly) NSData *data;
/// data.length
@property (nonatomic, readonly) NSUInteger size;
/// Lowercased extension of `filename` without the dot ("" if none).
@property (nonatomic, copy, readonly) NSString *extensionName;
- (instancetype)initWithFieldName:(NSString *)fieldName
                         filename:(nullable NSString *)filename
                      contentType:(nullable NSString *)contentType
                             data:(NSData *)data;
/// Writes the file to `path`, creating intermediate directories. NO with an
/// error (never an exception) for a path containing NUL.
- (BOOL)moveToPath:(NSString *)path error:(NSError **)error;
@end

/// An incoming HTTP/1.1 request. Immutable once parsed, except for the
/// properties explicitly marked readwrite (set by the server or middleware).
@interface KamoRequest : NSObject

/// Designated initializer, used by the HTTP parser and by tests.
/// `target` is the raw request-target ("/posts/1?page=2").
/// Header names may be in any case; they are stored lowercased.
- (instancetype)initWithMethod:(NSString *)method
                        target:(NSString *)target
                       headers:(nullable NSDictionary<NSString *, NSString *> *)headers
                          body:(nullable NSData *)body NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Convenience for tests: GET/POST... with no headers or body.
+ (instancetype)requestWithMethod:(NSString *)method target:(NSString *)target;

#pragma mark Request line

/// Uppercased method. Middleware may rewrite it (method spoofing via `_method`).
@property (nonatomic, copy) NSString *method;
@property (nonatomic, copy, readonly) NSString *target;
/// Percent-decoded path without the query string. Always starts with "/".
@property (nonatomic, copy, readonly) NSString *path;
/// The path as received, still percent-encoded, without the query string.
/// Always starts with "/". The router splits it on "/" before decoding each
/// segment, so a param can hold an encoded slash ("/files/a%2Fb"). Log this
/// one: a decoded path may contain a newline.
@property (nonatomic, copy, readonly) NSString *rawPath;
/// Raw query string without the leading "?" (empty string if none).
@property (nonatomic, copy, readonly) NSString *queryString;
/// "HTTP/1.1" or "HTTP/1.0".
@property (nonatomic, copy) NSString *httpVersion;

#pragma mark Headers

/// Lowercased header name -> value. Repeated headers are joined with ", ".
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *headers;
/// Case-insensitive header lookup.
- (nullable NSString *)header:(NSString *)name;
/// Content-Type without parameters, lowercased ("application/json").
@property (nonatomic, copy, readonly, nullable) NSString *contentType;
@property (nonatomic, copy, readonly, nullable) NSString *host;
@property (nonatomic, readonly) BOOL keepAlive;

#pragma mark Connection

/// Peer IP address, set by the server.
@property (nonatomic, copy, nullable) NSString *remoteAddress;
/// Client IP. X-Forwarded-For is only honoured when the connection comes
/// from a trusted proxy (see +trustedProxies): the list is then read from the
/// right, skipping trusted hops, and the first other address wins. Otherwise
/// this is remoteAddress, so clients cannot spoof their address.
@property (nonatomic, copy, readonly, nullable) NSString *ip;

/// Addresses whose X-Forwarded-For header is believed. Default: loopback
/// (127.0.0.1, ::1), which fits a reverse proxy on the same host. "*" trusts
/// every peer; an empty array trusts none. KamoApplication sets it from the
/// TRUSTED_PROXIES env var (comma-separated) when the server starts.
@property (class, nonatomic, copy) NSArray<NSString *> *trustedProxies;

#pragma mark Body and input

@property (nonatomic, strong, readonly) NSData *body;

/// Decoded query string. Repeated keys and "key[]" produce NSArrays;
/// "user[name]" produces nested NSDictionaries.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *query;

/// Body decoded according to Content-Type, computed lazily:
///   application/json                          -> NSJSONSerialization
///   application/x-plist, application/plist,
///   text/x-plist (XML or binary)              -> NSPropertyListSerialization
///   application/x-www-form-urlencoded         -> NSDictionary (same rules as query)
///   multipart/form-data                       -> NSDictionary of text fields (files in -files)
/// nil if there is no body or it failed to parse (see bodyParseError).
@property (nonatomic, strong, readonly, nullable) id parsedBody;
@property (nonatomic, strong, readonly, nullable) NSError *bodyParseError;
/// Uploaded files by field name. When several files share a field name
/// ("photos[]"), this holds the last one; see -filesForField: and -allFiles.
@property (nonatomic, copy, readonly) NSDictionary<NSString *, KamoUploadedFile *> *files;
/// Every uploaded file, in body order.
@property (nonatomic, copy, readonly) NSArray<KamoUploadedFile *> *allFiles;
- (nullable KamoUploadedFile *)file:(NSString *)fieldName;
/// All files sent under `fieldName` (e.g. "photos[]" for a multiple file input).
- (NSArray<KamoUploadedFile *> *)filesForField:(NSString *)fieldName;

/// Query merged with a dictionary body (body wins on conflicts).
- (NSDictionary<NSString *, id> *)all;
/// Value from -all. Supports dotted key paths: "user.email".
- (nullable id)input:(NSString *)key;
- (nullable id)input:(NSString *)key default:(nullable id)defaultValue;
/// Both accept dotted paths ("user.email", "items.0"), like -input:.
- (NSDictionary<NSString *, id> *)only:(NSArray<NSString *> *)keys;
- (NSDictionary<NSString *, id> *)except:(NSArray<NSString *> *)keys;

@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *cookies;
- (nullable NSString *)cookie:(NSString *)name;

#pragma mark Content negotiation

- (BOOL)isJSON;
- (BOOL)isPlist;
- (BOOL)isForm;
/// YES if the Accept header prefers JSON over HTML (q-values, then
/// specificity, then order), or X-Requested-With is XMLHttpRequest.
- (BOOL)wantsJSON;
/// YES if the Accept header explicitly asks for a property list
/// (application/x-plist, application/plist or text/x-plist) and prefers it
/// over both JSON and HTML.
- (BOOL)wantsPlist;
/// YES if `mimeType` is acceptable according to the Accept header (wildcards
/// and q=0 honoured; no Accept header accepts everything). Shortcuts "json",
/// "html", "text" and "plist" are accepted.
- (BOOL)accepts:(NSString *)mimeType;

@end

NS_ASSUME_NONNULL_END

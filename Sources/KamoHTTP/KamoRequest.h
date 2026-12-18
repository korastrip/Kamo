#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A file received in a multipart/form-data body.
@interface KamoUploadedFile : NSObject
@property (nonatomic, copy, readonly) NSString *fieldName;
@property (nonatomic, copy, readonly, nullable) NSString *filename;
@property (nonatomic, copy, readonly, nullable) NSString *contentType;
@property (nonatomic, strong, readonly) NSData *data;
- (instancetype)initWithFieldName:(NSString *)fieldName
                         filename:(nullable NSString *)filename
                      contentType:(nullable NSString *)contentType
                             data:(NSData *)data;
/// Writes the file to `path`, creating intermediate directories.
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
/// Client IP, honouring X-Forwarded-For when behind a reverse proxy.
@property (nonatomic, copy, readonly, nullable) NSString *ip;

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
@property (nonatomic, copy, readonly) NSDictionary<NSString *, KamoUploadedFile *> *files;

/// Query merged with a dictionary body (body wins on conflicts).
- (NSDictionary<NSString *, id> *)all;
/// Value from -all. Supports dotted key paths: "user.email".
- (nullable id)input:(NSString *)key;
- (nullable id)input:(NSString *)key default:(nullable id)defaultValue;
- (NSDictionary<NSString *, id> *)only:(NSArray<NSString *> *)keys;
- (NSDictionary<NSString *, id> *)except:(NSArray<NSString *> *)keys;

@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSString *> *cookies;
- (nullable NSString *)cookie:(NSString *)name;

#pragma mark Content negotiation

- (BOOL)isJSON;
- (BOOL)isPlist;
- (BOOL)isForm;
/// YES if the Accept header prefers JSON over HTML, or X-Requested-With is set.
- (BOOL)wantsJSON;
/// YES if the Accept header prefers a property list.
- (BOOL)wantsPlist;
/// YES if `mimeType` is acceptable according to the Accept header (wildcards honoured).
- (BOOL)accepts:(NSString *)mimeType;

@end

NS_ASSUME_NONNULL_END

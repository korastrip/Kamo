#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Percent-decodes `string`. Invalid escapes are kept literally and invalid
/// UTF-8 falls back to ISO-8859-1, so this never fails. With `plusAsSpace`,
/// "+" becomes a space (query strings and form bodies).
NSString *KamoPercentDecode(NSString *string, BOOL plusAsSpace);

/// Percent-encodes everything except RFC 3986 unreserved characters
/// (A-Z a-z 0-9 - . _ ~). Safe for path segments, query keys and values.
NSString *KamoPercentEncode(NSString *string);

/// Parses "a=1&b=2" with the same rules as -[KamoRequest query]:
///   - "+" is a space, values are percent-decoded
///   - repeated keys and "key[]" produce NSArrays
///   - "user[name]" produces nested NSDictionaries (depth limited to 5)
///   - a dictionary whose keys are all small integers ("items[0][name]")
///     becomes an NSArray ordered by index
/// Values are NSString, NSArray or NSDictionary. Never fails.
NSDictionary<NSString *, id> *KamoParseQueryString(NSString *_Nullable query);

/// The inverse of KamoParseQueryString: nested dictionaries become "a[b]=",
/// arrays "a[]=". Keys are sorted so the output is deterministic.
/// Non-string values use -description (NSNumber booleans become "true"/"false").
NSString *KamoBuildQueryString(NSDictionary<NSString *, id> *parameters);

/// RFC 7231 IMF-fixdate: "Sun, 06 Nov 1994 08:49:37 GMT". Thread-safe and
/// locale-independent.
NSString *KamoHTTPDateString(NSDate *date);

/// Same answer as `[object conformsToProtocol:protocol]` (NO for nil), cached
/// per class so the request path does not take the Objective-C runtime lock
/// (class_conformsToProtocol locks it on every call). Lock-free and
/// thread-safe. Classes that override -conformsToProtocol: (NSProxy...) are
/// always asked. Conformance added at run time with class_addProtocol after
/// the first call for that class and protocol is not seen.
BOOL KamoConformsToProtocol(__unsafe_unretained id _Nullable object, __unsafe_unretained Protocol *protocol);

/// ISO-8601 in UTC with milliseconds, like JavaScript's Date#toJSON:
/// "2026-12-18T20:30:00.000Z". Used by -[KamoResponse json:] for NSDate.
NSString *KamoISO8601String(NSDate *date);

/// MIME type for a file extension (without the dot, any case). Text types
/// carry "; charset=utf-8". Unknown extensions give "application/octet-stream".
NSString *KamoMIMETypeForExtension(NSString *extension);
/// Same, from a path's extension.
NSString *KamoMIMETypeForPath(NSString *path);

/// Splits a header value such as `multipart/form-data; boundary="x"` into its
/// main value ("multipart/form-data", trimmed, case preserved) and its
/// parameters (lowercased names, unquoted values).
NSString *KamoParseHeaderParameters(NSString *headerValue,
                                    NSDictionary<NSString *, NSString *> *_Nullable *_Nullable parameters);

NS_ASSUME_NONNULL_END

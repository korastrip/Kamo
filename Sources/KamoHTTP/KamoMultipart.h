#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoRequest.h>

NS_ASSUME_NONNULL_BEGIN

/// Parses a multipart/form-data body. Text fields are returned with the same
/// key rules as query strings ("tags[]", "user[name]"); parts with a filename
/// become KamoUploadedFile objects in `files` (in body order). Parts sent with
/// an empty filename and no content (an untouched file input) are skipped.
/// Returns nil and fills `error` if the body is malformed.
NSDictionary<NSString *, id> *_Nullable KamoParseMultipart(NSData *body,
                                                           NSString *_Nullable boundary,
                                                           NSArray<KamoUploadedFile *> *_Nullable *_Nullable files,
                                                           NSError **error);

NS_ASSUME_NONNULL_END

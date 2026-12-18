#import <Foundation/Foundation.h>
#import <KamoCore/KamoHTTPException.h>
#import <KamoValidation/KamoValidationErrors.h>

NS_ASSUME_NONNULL_BEGIN

extern NSExceptionName const KamoValidationExceptionName;

/// Raised by -[KamoContext validate:] when the input is invalid. The
/// application lets it render itself:
///
/// - Requests that want JSON (Accept, X-Requested-With, or a JSON body without
///   text/html in Accept) get 422 with
///   `{"errors": [{"field": "email", "rule": "email", "message": "..."}]}`
///   (a property list when the request asks for one).
/// - Other requests are redirected back (Referer, fallback "/") with the
///   errors flashed under "errors" (field -> [messages]) and the submitted
///   input under "old", minus password-like fields (any key containing
///   "password", plus "_csrf" and "_method") and uploaded files.
///   Without a session (no KamoSessionMiddleware) the answer is a 422 HTML
///   page listing the errors.
@interface KamoValidationException : NSException <KamoSelfRenderingException>

+ (instancetype)exceptionWithErrors:(KamoValidationErrors *)errors;

@property (nonatomic, strong, readonly) KamoValidationErrors *errors;
/// Always 422.
@property (nonatomic, readonly) NSInteger statusCode;

/// The submitted input without password-like keys (recursively), as flashed
/// for old('field').
+ (NSDictionary<NSString *, id> *)inputSafeToFlash:(NSDictionary<NSString *, id> *)input;

@end

NS_ASSUME_NONNULL_END

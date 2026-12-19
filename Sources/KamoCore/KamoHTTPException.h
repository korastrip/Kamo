#import <Foundation/Foundation.h>
#import <KamoCore/KamoContext.h>

NS_ASSUME_NONNULL_BEGIN

extern NSExceptionName const KamoHTTPExceptionName;

/// Raise one of these anywhere in a request to end it with a status code.
/// The application catches it and renders it (JSON or HTML depending on the
/// request), so handlers never need to unwind manually:
///
///     KamoAbort(404, @"Post not found");
@interface KamoHTTPException : NSException

@property (nonatomic, readonly) NSInteger statusCode;
/// Optional machine-readable payload sent in JSON error responses.
@property (nonatomic, copy, readonly, nullable) NSDictionary<NSString *, id> *payload;

+ (instancetype)exceptionWithStatus:(NSInteger)statusCode message:(nullable NSString *)message;
+ (instancetype)exceptionWithStatus:(NSInteger)statusCode
                            message:(nullable NSString *)message
                            payload:(nullable NSDictionary<NSString *, id> *)payload;
/// `headers` are set on the error response (Retry-After, WWW-Authenticate...).
+ (instancetype)exceptionWithStatus:(NSInteger)statusCode
                            message:(nullable NSString *)message
                            payload:(nullable NSDictionary<NSString *, id> *)payload
                            headers:(nullable NSDictionary<NSString *, NSString *> *)headers;
/// Headers the application sets on the error response, before
/// app.errorHandler runs.
@property (nonatomic, copy, readonly, nullable) NSDictionary<NSString *, NSString *> *headers;

@end

/// Exceptions adopting this render themselves instead of using the default
/// error page (KamoValidation uses it to answer 422 or redirect back).
@protocol KamoSelfRenderingException <NSObject>
- (void)renderInContext:(KamoContext *)ctx;
@end

/// Raises a KamoHTTPException. Never returns.
void KamoAbort(NSInteger statusCode, NSString *_Nullable message) __attribute__((noreturn));

NS_ASSUME_NONNULL_END

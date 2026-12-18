#import "KamoHTTPException.h"
#import <KamoHTTP/KamoResponse.h>

NSExceptionName const KamoHTTPExceptionName = @"KamoHTTPException";

@implementation KamoHTTPException

+ (instancetype)exceptionWithStatus:(NSInteger)statusCode message:(NSString *)message {
    return [self exceptionWithStatus:statusCode message:message payload:nil];
}

+ (instancetype)exceptionWithStatus:(NSInteger)statusCode
                            message:(NSString *)message
                            payload:(NSDictionary<NSString *, id> *)payload {
    NSString *reason = message.length ? message : KamoHTTPReasonPhrase(statusCode);
    KamoHTTPException *exception = [[self alloc] initWithName:KamoHTTPExceptionName reason:reason userInfo:nil];
    exception->_statusCode = statusCode;
    exception->_payload = [payload copy];
    return exception;
}

@end

void KamoAbort(NSInteger statusCode, NSString *message) {
    @throw [KamoHTTPException exceptionWithStatus:statusCode message:message];
}

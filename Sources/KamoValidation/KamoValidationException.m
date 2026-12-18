#import <KamoValidation/KamoValidationException.h>
#import <KamoCore/KamoContext.h>
#import <KamoHTTP/KamoHTTP.h>
#import <KamoSecurity/KamoSession.h>
#include <math.h>

NSExceptionName const KamoValidationExceptionName = @"KamoValidationException";

static BOOL KamoIsSensitiveKey(NSString *key) {
    NSString *lower = key.lowercaseString;
    return [lower rangeOfString:@"password"].location != NSNotFound ||
           [lower isEqualToString:@"_csrf"] || [lower isEqualToString:@"_method"];
}

/// Keeps JSON-compatible values only (the session serializes flash as JSON)
/// and drops sensitive keys at any depth. Returns nil for values to drop.
static id _Nullable KamoFlashableValue(id value) {
    if ([value isKindOfClass:[NSString class]] || value == (id)[NSNull null]) return value;
    if ([value isKindOfClass:[NSNumber class]]) return isfinite([value doubleValue]) ? value : nil;
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id item in value) {
            id clean = KamoFlashableValue(item);
            if (clean) [out addObject:clean];
        }
        return [out copy];
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        for (id key in value) {
            if (![key isKindOfClass:[NSString class]] || KamoIsSensitiveKey(key)) continue;
            id clean = KamoFlashableValue(value[key]);
            if (clean) out[key] = clean;
        }
        return [out copy];
    }
    return nil;
}

static NSString *KamoEscapeHTML(NSString *string) {
    NSString *s = [string stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    s = [s stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    s = [s stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
    return [s stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
}

@implementation KamoValidationException

+ (instancetype)exceptionWithErrors:(KamoValidationErrors *)errors {
    NSString *reason = errors.all.firstObject.message ?: @"Validation failed";
    KamoValidationException *exception = [[self alloc] initWithName:KamoValidationExceptionName reason:reason userInfo:nil];
    exception->_errors = errors;
    return exception;
}

- (NSInteger)statusCode {
    return 422;
}

+ (NSDictionary<NSString *, id> *)inputSafeToFlash:(NSDictionary<NSString *, id> *)input {
    id clean = KamoFlashableValue(input);
    return [clean isKindOfClass:[NSDictionary class]] ? clean : @{};
}

- (BOOL)wantsDataResponse:(KamoRequest *)request {
    if (request.wantsJSON || request.wantsPlist) return YES;
    NSString *accept = [request header:@"accept"] ?: @"";
    return request.isJSON && [accept rangeOfString:@"text/html"].location == NSNotFound;
}

- (void)renderInContext:(KamoContext *)ctx {
    KamoValidationErrors *errors = self.errors ?: [[KamoValidationErrors alloc] initWithErrors:@[]];
    KamoResponse *response = ctx.response;

    if ([self wantsDataResponse:ctx.request]) {
        [[response status:422] negotiate:@{@"errors": [errors JSONRepresentation]}];
        return;
    }

    KamoSession *session = ctx.session;
    if (session == nil) {
        NSMutableString *html = [NSMutableString stringWithString:
            @"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>Invalid input</title></head>"
            @"<body><h1>Invalid input</h1><ul>"];
        for (KamoValidationError *error in errors.all) {
            [html appendFormat:@"<li>%@</li>", KamoEscapeHTML(error.message)];
        }
        [html appendString:@"</ul></body></html>"];
        [[response status:422] html:html];
        return;
    }

    [session flash:KamoSessionErrorsKey value:errors.dictionary];
    [session flashInput:[KamoValidationException inputSafeToFlash:ctx.request.all]];
    [response back:@"/"];
}

@end

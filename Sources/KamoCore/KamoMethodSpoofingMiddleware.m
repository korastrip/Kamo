#import "KamoMethodSpoofingMiddleware.h"

@implementation KamoMethodSpoofingMiddleware

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoRequest *request = ctx.request;
    if ([request.method isEqualToString:@"POST"]) {
        id body = request.parsedBody;
        id value = [body isKindOfClass:[NSDictionary class]] ? body[@"_method"] : nil;
        if (value == nil) value = request.query[@"_method"];
        if ([value isKindOfClass:[NSString class]]) {
            NSString *method = [value uppercaseString];
            if ([@[ @"PUT", @"PATCH", @"DELETE" ] containsObject:method]) request.method = method;
        }
    }
    next();
}

@end

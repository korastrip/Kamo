#import "KamoCSRFMiddleware.h"
#import "KamoSecurityPrivate.h"
#import "KamoCrypto.h"
#import "KamoSession.h"
#import "KamoSessionStore.h"

static NSString *const KamoCSRFSessionKey = @"_csrf_token";

NSString *KamoCSRFToken(KamoContext *ctx) {
    KamoSession *session = ctx.session;
    if (!session) return nil;
    NSString *token = [session get:KamoCSRFSessionKey];
    if (!KamoSessionIdIsValid(token)) {
        token = [KamoCrypto randomToken];
        [session set:KamoCSRFSessionKey value:token];
    }
    return token;
}

void KamoCSRFRegenerateToken(KamoContext *ctx) {
    KamoSession *session = ctx.session;
    if (!session) return;
    [session remove:KamoCSRFSessionKey];
    if (ctx.locals[@"csrfToken"] == nil && ctx.locals[@"csrfField"] == nil) return;
    NSString *token = KamoCSRFToken(ctx);
    id previous = ctx.locals[@"csrfField"];
    NSString *fieldName = [previous isKindOfClass:[KamoCSRFField class]] ? [previous fieldName] : @"_csrf";
    ctx.locals[@"csrfToken"] = token;
    ctx.locals[@"csrfField"] = [[KamoCSRFField alloc] initWithToken:token fieldName:fieldName];
}

static NSString *KamoEscapeAttribute(NSString *value) {
    NSMutableString *out = [NSMutableString stringWithCapacity:value.length];
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        switch (c) {
            case '&': [out appendString:@"&amp;"]; break;
            case '<': [out appendString:@"&lt;"]; break;
            case '>': [out appendString:@"&gt;"]; break;
            case '"': [out appendString:@"&quot;"]; break;
            case '\'': [out appendString:@"&#39;"]; break;
            default: [out appendFormat:@"%C", c];
        }
    }
    return out;
}

@implementation KamoCSRFField

KAMO_UNAVAILABLE_INIT

- (instancetype)initWithToken:(NSString *)token {
    return [self initWithToken:token fieldName:@"_csrf"];
}

- (instancetype)initWithToken:(NSString *)token fieldName:(NSString *)fieldName {
    if ((self = [super init])) {
        _token = [token copy];
        _fieldName = fieldName.length ? [fieldName copy] : @"_csrf";
    }
    return self;
}

- (NSString *)renderHTML {
    return [NSString stringWithFormat:@"<input type=\"hidden\" name=\"%@\" value=\"%@\">",
            KamoEscapeAttribute(_fieldName), KamoEscapeAttribute(_token)];
}

- (NSString *)description {
    return [self renderHTML];
}

@end

@implementation KamoCSRFMiddleware

+ (instancetype)middleware {
    return [self new];
}

- (instancetype)init {
    if ((self = [super init])) {
        _exceptPaths = @[];
        _fieldName = @"_csrf";
        _headerName = @"X-CSRF-Token";
    }
    return self;
}

// The path as the router sees it: split on "/" before decoding, empty
// segments dropped, and a slash decoded inside a segment kept as %2F. So
// "/api%2Fx/account" (one segment "api/x" for the router) is not under /api/.
static NSString *KamoRoutedPath(KamoRequest *request) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in [request.rawPath componentsSeparatedByString:@"/"]) {
        if (part.length == 0) continue;
        NSString *decoded = KamoPercentDecode(part, NO) ?: part;
        [parts addObject:[decoded stringByReplacingOccurrencesOfString:@"/" withString:@"%2F"]];
    }
    return [@"/" stringByAppendingString:[parts componentsJoinedByString:@"/"]];
}

- (BOOL)isExcepted:(NSString *)path {
    for (NSString *pattern in _exceptPaths) {
        if ([pattern hasSuffix:@"*"]) {
            NSString *prefix = [pattern substringToIndex:pattern.length - 1];
            NSString *bare = [prefix hasSuffix:@"/"] ? [prefix substringToIndex:prefix.length - 1] : prefix;
            if ([path hasPrefix:prefix] || [path isEqualToString:bare]) return YES;
        } else if ([path isEqualToString:pattern]) {
            return YES;
        }
    }
    return NO;
}

static BOOL KamoHasBearer(KamoRequest *request) {
    NSString *header = [request header:@"Authorization"];
    return header.length > 7
        && [header rangeOfString:@"Bearer " options:NSCaseInsensitiveSearch | NSAnchoredSearch].location != NSNotFound;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoRequest *request = ctx.request;
    // Token-authenticated API calls never rely on cookies, so they cannot be forged cross-site.
    if (KamoHasBearer(request)) {
        next();
        return;
    }
    if (!ctx.session) {
        [NSException raise:NSInternalInconsistencyException
                    format:@"KamoCSRFMiddleware needs ctx.session: register KamoSessionMiddleware before it"];
    }

    NSString *method = request.method;
    BOOL unsafe = [method isEqualToString:@"POST"] || [method isEqualToString:@"PUT"]
        || [method isEqualToString:@"PATCH"] || [method isEqualToString:@"DELETE"];
    if (unsafe && ![self isExcepted:KamoRoutedPath(request)]) {
        NSString *expected = [ctx.session get:KamoCSRFSessionKey];
        id submitted = [request header:_headerName];
        if (![submitted length]) {
            @try {
                submitted = [request input:_fieldName];
            } @catch (NSException *e) {
                submitted = nil;
            }
        }
        if (![expected isKindOfClass:[NSString class]]
            || ![KamoCrypto constantTimeEqualStrings:submitted to:expected]) {
            KamoAbort(403, @"Invalid or missing CSRF token");
        }
    }

    NSString *token = KamoCSRFToken(ctx);
    ctx.locals[@"csrfToken"] = token;
    ctx.locals[@"csrfField"] = [[KamoCSRFField alloc] initWithToken:token fieldName:_fieldName];
    next();
}

@end

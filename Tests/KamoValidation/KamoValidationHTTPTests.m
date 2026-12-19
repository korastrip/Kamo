#import "KamoValidationTestSupport.h"
#import <KamoCore/KamoCore.h>
#import <KamoSecurity/KamoSecurity.h>

static KamoObjectSchema *KTSignupSchema(void) {
    static KamoObjectSchema *schema;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        schema = KamoV.object(@{
            @"email": KamoV.string.trim.toLowerCase.email,
            @"password": KamoV.string.minLength(8).confirmed,
            @"age": KamoV.number.integer.min(18).optional,
            @"address": KamoV.object(@{@"city": KamoV.string}).optional,
        });
    });
    return schema;
}

/// An app with POST /signup (validates and echoes the data) and GET /form
/// (echoes the flash messages), optionally behind the session middleware.
static KamoApplication *KTApp(BOOL sessions) {
    KamoApplication *app = [KamoApplication new];
    if (sessions) {
        KamoSessionConfig *config = [KamoSessionConfig new];
        config.encrypter = [KamoEncrypter ephemeralEncrypter];
        [app use:[[KamoSessionMiddleware alloc] initWithConfig:config]];
    }
    [app.router post:@"/signup" handler:^id(KamoContext *ctx) {
        return [ctx validate:KTSignupSchema()];
    }];
    [app.router get:@"/form" handler:^id(KamoContext *ctx) {
        return @{@"flash": ctx.session.flashMessages ?: @{}, @"locals": ctx.locals[@"flashMessages"] ?: @{}};
    }];
    return app;
}

static KamoRequest *KTRequest(NSString *method, NSString *target, NSDictionary *headers, NSString *body) {
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:headers ?: @{}];
    NSData *data = [body dataUsingEncoding:NSUTF8StringEncoding];
    if (data) all[@"Content-Length"] = [NSString stringWithFormat:@"%lu", (unsigned long)data.length];
    return [[KamoRequest alloc] initWithMethod:method target:target headers:all body:data];
}

static id KTJSONBody(KamoResponse *response) {
    return response.body ? [NSJSONSerialization JSONObjectWithData:response.body options:0 error:NULL] : nil;
}

static NSString *KTCookieHeader(KamoResponse *response) {
    NSMutableArray *pairs = [NSMutableArray array];
    for (KamoCookie *cookie in response.cookies) {
        [pairs addObject:[NSString stringWithFormat:@"%@=%@", cookie.name, cookie.value]];
    }
    return [pairs componentsJoinedByString:@"; "];
}

static NSString *const KTForm = @"application/x-www-form-urlencoded";

#pragma mark - Success

KAMO_TEST(HTTPValidDataReachesTheHandler) {
    KamoApplication *app = KTApp(NO);
    KamoResponse *response = [app handleRequest:KTRequest(@"POST", @"/signup?age=21",
        @{@"Content-Type": KTForm, @"Accept": @"application/json"},
        @"email=+Ana%40Kamo.dev+&password=longenough&password_confirmation=longenough&admin=1&address[city]=Lyon")];
    KTAssertEqual(response.statusCode, 200);
    KTAssertEqualObjects(KTJSONBody(response), (@{@"email": @"ana@kamo.dev", @"password": @"longenough", @"age": @21,
                                                   @"address": @{@"city": @"Lyon"}}));
}

#pragma mark - JSON

KAMO_TEST(HTTPJSONRequestsGet422) {
    KamoApplication *app = KTApp(YES);
    KamoResponse *response = [app handleRequest:KTRequest(@"POST", @"/signup",
        @{@"Content-Type": KTForm, @"Accept": @"application/json"},
        @"email=nope&password=short&password_confirmation=short&age=12&address[city]=")];
    KTAssertEqual(response.statusCode, 422);
    KTAssertContains([response headerValue:@"Content-Type"], @"application/json");
    KTAssertEqualObjects(KTJSONBody(response), (@{@"errors": @[
        @{@"field": @"address.city", @"rule": @"required", @"message": @"The address.city field is required"},
        @{@"field": @"age", @"rule": @"min", @"message": @"The age field must be at least 18"},
        @{@"field": @"email", @"rule": @"email", @"message": @"The email field must be a valid email address"},
        @{@"field": @"password", @"rule": @"minLength", @"message": @"The password field must have at least 8 characters"},
    ]}));
    KTAssertNil([response headerValue:@"Location"]);
}

KAMO_TEST(HTTPJSONBodyWithoutAcceptGets422) {
    KamoApplication *app = KTApp(YES);
    KamoResponse *response = [app handleRequest:KTRequest(@"POST", @"/signup",
        @{@"Content-Type": @"application/json"}, @"{\"email\": 42, \"password\": [1]}")];
    KTAssertEqual(response.statusCode, 422);
    KTAssertEqualObjects([KTJSONBody(response)[@"errors"] valueForKey:@"rule"], (@[@"string", @"string"]));

    // A JSON body from a client that asks for HTML is redirected instead.
    response = [app handleRequest:KTRequest(@"POST", @"/signup",
        @{@"Content-Type": @"application/json", @"Accept": @"text/html,*/*"}, @"{}")];
    KTAssertEqual(response.statusCode, 302);
}

#pragma mark - Forms

KAMO_TEST(HTTPFormsRedirectBackWithFlash) {
    KamoApplication *app = KTApp(YES);
    KamoResponse *response = [app handleRequest:KTRequest(@"POST", @"/signup",
        @{@"Content-Type": KTForm, @"Accept": @"text/html", @"Host": @"localhost",
          @"Referer": @"http://localhost/register"},
        @"email=bad&password=short&password_confirmation=short&age=30&_csrf=tok"
        @"&address[city]=Lyon&address[password_hint]=x&tags[]=a&tags[]=b")];
    KTAssertEqual(response.statusCode, 302);
    KTAssertEqualObjects([response headerValue:@"Location"], @"http://localhost/register");
    NSString *cookies = KTCookieHeader(response);
    KTAssertTrue(cookies.length > 0);

    // The next request sees the errors and the old input, without secrets.
    KamoResponse *next = [app handleRequest:KTRequest(@"GET", @"/form",
        @{@"Cookie": cookies, @"Accept": @"application/json"}, nil)];
    NSDictionary *flash = KTJSONBody(next)[@"flash"];
    KTAssertEqualObjects(flash[@"errors"], (@{
        @"email": @[@"The email field must be a valid email address"],
        @"password": @[@"The password field must have at least 8 characters"],
    }));
    KTAssertEqualObjects(flash[@"old"], (@{@"email": @"bad", @"age": @"30", @"address": @{@"city": @"Lyon"},
                                           @"tags": @[@"a", @"b"]}));
    KTAssertEqualObjects(KTJSONBody(next)[@"locals"], flash);

    // Flash messages last one request.
    NSString *nextCookies = KTCookieHeader(next).length ? KTCookieHeader(next) : cookies;
    KamoResponse *third = [app handleRequest:KTRequest(@"GET", @"/form",
        @{@"Cookie": nextCookies, @"Accept": @"application/json"}, nil)];
    KTAssertEqualObjects(KTJSONBody(third)[@"flash"], @{});
}

KAMO_TEST(HTTPOversizedOldInputIsDroppedNot500) {
    KamoApplication *app = KTApp(YES);
    NSString *big = [@"" stringByPaddingToLength:4000 withString:@"x" startingAtIndex:0];
    KamoResponse *response = [app handleRequest:KTRequest(@"POST", @"/signup",
        @{@"Content-Type": KTForm, @"Accept": @"text/html", @"Host": @"localhost",
          @"Referer": @"http://localhost/register"},
        [@"email=bad&password=short&password_confirmation=short&age=30&notes=" stringByAppendingString:big])];
    KTAssertEqual(response.statusCode, 302);
    KTAssertEqualObjects([response headerValue:@"Location"], @"http://localhost/register");
    // The errors still reach the next request; the old input does not.
    KamoResponse *next = [app handleRequest:KTRequest(@"GET", @"/form", @{@"Cookie": KTCookieHeader(response)}, nil)];
    NSDictionary *flash = KTJSONBody(next)[@"flash"];
    KTAssertNotNil(flash[@"errors"][@"email"]);
    KTAssertNil(flash[@"old"]);
}

KAMO_TEST(HTTPRedirectFallsBackToRoot) {
    KamoApplication *app = KTApp(YES);
    KamoResponse *response = [app handleRequest:KTRequest(@"POST", @"/signup", @{@"Content-Type": KTForm}, @"email=x")];
    KTAssertEqual(response.statusCode, 302);
    KTAssertEqualObjects([response headerValue:@"Location"], @"/");
}

KAMO_TEST(HTTPFormsWithoutSessionGet422Page) {
    KamoApplication *app = KTApp(NO);
    KamoResponse *response = [app handleRequest:KTRequest(@"POST", @"/signup",
        @{@"Content-Type": KTForm, @"Accept": @"text/html"}, @"email=%3Cscript%3E")];
    KTAssertEqual(response.statusCode, 422);
    NSString *html = [[NSString alloc] initWithData:response.body encoding:NSUTF8StringEncoding];
    KTAssertContains(html, @"The email field must be a valid email address");
    KTAssertContains(html, @"The password field is required");
    KTAssertTrue([html rangeOfString:@"<script>"].location == NSNotFound);
}

#pragma mark - Direct use

KAMO_TEST(ExceptionRendersIntoContext) {
    KamoRequest *request = KTRequest(@"POST", @"/x", @{@"Content-Type": KTForm, @"Referer": @"/back"},
                                     @"name=Ana&new_password=secret&Password=x&profile[oldPassword]=y&profile[bio]=hi");
    KamoResponse *response = [KamoResponse new];
    response.request = request;
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:nil request:request response:response];
    ctx.session = [KamoSession session];

    KamoValidationException *exception = nil;
    @try {
        [ctx validate:KamoV.object(@{@"name": KamoV.string.minLength(5)})];
    } @catch (KamoValidationException *e) {
        exception = e;
    }
    KTAssertNotNil(exception);
    KTAssertEqualObjects(exception.name, KamoValidationExceptionName);
    KTAssertEqual(exception.statusCode, 422);
    KTAssertEqualObjects(exception.reason, @"The name field must have at least 5 characters");
    KTAssertTrue([exception conformsToProtocol:@protocol(KamoSelfRenderingException)]);

    [exception renderInContext:ctx];
    KTAssertEqual(response.statusCode, 302);
    KTAssertEqualObjects([response headerValue:@"Location"], @"/back");
    NSDictionary *pending = ctx.session.pendingFlashMessages;
    KTAssertEqualObjects(pending[KamoSessionErrorsKey], (@{@"name": @[@"The name field must have at least 5 characters"]}));
    KTAssertEqualObjects(pending[KamoSessionOldInputKey], (@{@"name": @"Ana", @"profile": @{@"bio": @"hi"}}));
}

KAMO_TEST(InputSafeToFlash) {
    KamoUploadedFile *file = [[KamoUploadedFile alloc] initWithFieldName:@"file" filename:@"a.txt" contentType:nil data:[NSData data]];
    NSDictionary *input = @{@"email": @"a", @"PASSWORD": @"x", @"_method": @"PUT", @"list": @[@{@"password": @1, @"k": @"v"}],
                            @"file": file, @"n": @1, @"null": [NSNull null]};
    KTAssertEqualObjects([KamoValidationException inputSafeToFlash:input],
                         (@{@"email": @"a", @"list": @[@{@"k": @"v"}], @"n": @1, @"null": [NSNull null]}));
}

KAMO_TEST(ValidationInputIncludesUploadedFiles) {
    NSString *body = [@[
        @"--KamoBoundary", @"Content-Disposition: form-data; name=\"title\"", @"", @"Hello",
        @"--KamoBoundary", @"Content-Disposition: form-data; name=\"avatar\"; filename=\"me.png\"", @"Content-Type: image/png", @"", @"PNGDATA",
        @"--KamoBoundary", @"Content-Disposition: form-data; name=\"photos[]\"; filename=\"a.jpg\"", @"Content-Type: image/jpeg", @"", @"A",
        @"--KamoBoundary--", @""] componentsJoinedByString:@"\r\n"];
    KamoRequest *request = KTRequest(@"POST", @"/upload",
        @{@"Content-Type": @"multipart/form-data; boundary=KamoBoundary"}, body);
    KamoContext *ctx = [[KamoContext alloc] initWithApplication:nil request:request response:[KamoResponse new]];

    NSDictionary *data = [ctx validate:KamoV.object(@{
        @"title": KamoV.string,
        @"avatar": KamoV.file.extensions(@[@"png"]).maxSize(1024),
        @"photos": KamoV.array(KamoV.file.extensions(@[@"jpg"])).maxLength(3),
    })];
    KTAssertEqualObjects(data[@"title"], @"Hello");
    KTAssertEqualObjects([data[@"avatar"] filename], @"me.png");
    KTAssertEqual([data[@"photos"] count], 1);
    KTAssertEqualObjects([data[@"photos"][0] filename], @"a.jpg");
}

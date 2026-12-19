#import "KamoTest.h"
#import <KamoHTTP/KamoHTTP.h>
#import <KamoHTTP/KamoHTTPInternal.h>

@interface KTModel : NSObject <KamoJSONRepresentable>
@property (nonatomic) NSInteger identifier;
@end
@implementation KTModel
- (id)JSONRepresentation {
    return @{ @"id": @(self.identifier), @"createdAt": [NSDate dateWithTimeIntervalSince1970:0], @"deleted": [NSNull null] };
}
@end

@interface KTView : NSObject <KamoRenderable>
@end
@implementation KTView
- (NSString *)renderHTML { return @"<p>view</p>"; }
@end

static NSString *BodyString(KamoResponse *res) {
    return [[NSString alloc] initWithData:res.body ?: [NSData data] encoding:NSUTF8StringEncoding];
}

static id BodyJSON(KamoResponse *res) {
    return [NSJSONSerialization JSONObjectWithData:res.body options:NSJSONReadingAllowFragments error:NULL];
}

static NSString *Head(KamoResponse *res, unsigned long long length, BOOL keepAlive) {
    return [[NSString alloc] initWithData:[res serializedHeadWithContentLength:length keepAlive:keepAlive]
                                 encoding:NSUTF8StringEncoding];
}

KAMO_TEST(ResponseDefaults) {
    KamoResponse *res = [KamoResponse new];
    KTAssertEqual(res.statusCode, 200);
    KTAssertFalse(res.hasContent);
    KTAssertEqual(res.cookies.count, 0);
    KTAssertNil(res.body);
}

KAMO_TEST(ResponseHeadersAreCaseInsensitive) {
    KamoResponse *res = [[[KamoResponse new] header:@"X-Id" value:@"1"] header:@"x-id" value:@"2"];
    KTAssertEqual(res.headers.count, 1);
    KTAssertEqualObjects([res headerValue:@"X-ID"], @"2");
    [res header:@"X-ID" value:nil];
    KTAssertEqual(res.headers.count, 0);
    KTAssertEqualObjects([[[KamoResponse new] status:201] statusCode] == 201 ? @"ok" : @"ko", @"ok");
}

KAMO_TEST(ResponseTypeShortcuts) {
    KamoResponse *res = [KamoResponse new];
    KTAssertEqualObjects([[res type:@"json"] headerValue:@"content-type"], @"application/json; charset=utf-8");
    KTAssertEqualObjects([[res type:@"html"] headerValue:@"content-type"], @"text/html; charset=utf-8");
    KTAssertEqualObjects([[res type:@"text"] headerValue:@"content-type"], @"text/plain; charset=utf-8");
    KTAssertEqualObjects([[res type:@"plist"] headerValue:@"content-type"], @"application/x-plist");
    KTAssertEqualObjects([[res type:@"css"] headerValue:@"content-type"], @"text/css; charset=utf-8");
    KTAssertEqualObjects([[res type:@"image/webp"] headerValue:@"content-type"], @"image/webp");
}

KAMO_TEST(ResponseSendStrings) {
    KamoResponse *html = [KamoResponse new];
    [html send:@"  <h1>Hi</h1>"];
    KTAssertEqualObjects([html headerValue:@"Content-Type"], @"text/html; charset=utf-8");
    KTAssertEqualObjects(BodyString(html), @"  <h1>Hi</h1>");
    KTAssertTrue(html.hasContent);

    KamoResponse *text = [KamoResponse new];
    [text send:@"plain"];
    KTAssertEqualObjects([text headerValue:@"Content-Type"], @"text/plain; charset=utf-8");

    KamoResponse *typed = [[KamoResponse new] type:@"css"];
    [typed send:@"body{}"];
    KTAssertEqualObjects([typed headerValue:@"Content-Type"], @"text/css; charset=utf-8");
}

KAMO_TEST(ResponseSendDataRenderableAndNil) {
    KamoResponse *data = [KamoResponse new];
    [data send:[NSData dataWithBytes:"ab" length:2]];
    KTAssertEqualObjects([data headerValue:@"Content-Type"], @"application/octet-stream");
    KamoResponse *typed = [[KamoResponse new] type:@"image/png"];
    [typed send:[NSData data]];
    KTAssertEqualObjects([typed headerValue:@"Content-Type"], @"image/png");

    KamoResponse *view = [KamoResponse new];
    [view send:[KTView new]];
    KTAssertEqualObjects(BodyString(view), @"<p>view</p>");
    KTAssertEqualObjects([view headerValue:@"Content-Type"], @"text/html; charset=utf-8");

    KamoResponse *empty = [KamoResponse new];
    [empty send:nil];
    KTAssertEqual(empty.statusCode, 204);
    KTAssertTrue(empty.hasContent);
    KamoResponse *notFound = [[KamoResponse new] status:404];
    [notFound send:nil];
    KTAssertEqual(notFound.statusCode, 404);

    KamoResponse *other = [KamoResponse new];
    [other send:[NSURL URLWithString:@"https://kamo.dev"]];
    KTAssertEqualObjects(BodyString(other), @"https://kamo.dev");
}

KAMO_TEST(ResponseSendCollectionsNegotiates) {
    KamoResponse *res = [KamoResponse new];
    [res send:@{ @"ok": @YES }];
    KTAssertEqualObjects([res headerValue:@"Content-Type"], @"application/json; charset=utf-8");
    KTAssertEqualObjects(BodyJSON(res), (@{ @"ok": @YES }));

    KamoRequest *req = [[KamoRequest alloc] initWithMethod:@"GET" target:@"/" headers:@{ @"Accept": @"application/x-plist" } body:nil];
    KamoResponse *plist = [KamoResponse new];
    plist.request = req;
    [plist send:@[ @1, [NSNull null], @"x" ]];
    KTAssertEqualObjects([plist headerValue:@"Content-Type"], @"application/x-plist");
    id decoded = [NSPropertyListSerialization propertyListWithData:plist.body options:0 format:NULL error:NULL];
    KTAssertEqualObjects(decoded, (@[ @1, @"x" ]));
}

KAMO_TEST(ResponseJSONConvertsModelsDatesAndOddValues) {
    KTModel *a = [KTModel new]; a.identifier = 1;
    KTModel *b = [KTModel new]; b.identifier = 2;
    KamoResponse *res = [KamoResponse new];
    [res json:@{ @"posts": @[ a, b ], @"one": a, @"at": [NSDate dateWithTimeIntervalSince1970:784111777.5],
                 @"nan": @(NAN), @"data": [@"hi" dataUsingEncoding:NSUTF8StringEncoding], @7: @"intkey",
                 @"set": [NSSet setWithObject:@"s"] }];
    NSDictionary *json = BodyJSON(res);
    KTAssertEqualObjects(json[@"posts"][1][@"id"], @2);
    KTAssertEqualObjects(json[@"posts"][0][@"createdAt"], @"1970-01-01T00:00:00.000Z");
    KTAssertEqualObjects(json[@"posts"][0][@"deleted"], [NSNull null]);
    KTAssertEqualObjects(json[@"one"][@"id"], @1);
    KTAssertEqualObjects(json[@"at"], @"1994-11-06T08:49:37.500Z");
    KTAssertEqualObjects(json[@"nan"], [NSNull null]);
    KTAssertEqualObjects(json[@"data"], @"aGk=");
    KTAssertEqualObjects(json[@"7"], @"intkey");
    KTAssertEqualObjects(json[@"set"], @[ @"s" ]);
}

KAMO_TEST(ResponseJSONTopLevelScalars) {
    KamoResponse *res = [KamoResponse new];
    [res json:@"str/ing"];
    KTAssertEqualObjects(BodyJSON(res), @"str/ing");
    [res json:@42];
    KTAssertEqualObjects(BodyString(res), @"42");
    [res json:[NSNull null]];
    KTAssertEqualObjects(BodyString(res), @"null");
}

KAMO_TEST(ResponsePlistFormats) {
    NSDictionary *object = @{ @"a": @1, @"when": [NSDate dateWithTimeIntervalSince1970:0], @"skip": [NSNull null] };
    KamoResponse *xml = [KamoResponse new];
    [xml plist:object];
    KTAssertContains(BodyString(xml), @"<plist");
    NSDictionary *decoded = [NSPropertyListSerialization propertyListWithData:xml.body options:0 format:NULL error:NULL];
    KTAssertEqualObjects(decoded[@"a"], @1);
    KTAssertNil(decoded[@"skip"]);

    KamoResponse *bin = [KamoResponse new];
    [bin binaryPlist:object];
    KTAssertEqualObjects([bin headerValue:@"Content-Type"], @"application/x-plist");
    KTAssertTrue(bin.body.length > 8 && memcmp(bin.body.bytes, "bplist00", 8) == 0);
    NSPropertyListFormat format;
    decoded = [NSPropertyListSerialization propertyListWithData:bin.body options:0 format:&format error:NULL];
    KTAssertEqual(format, NSPropertyListBinaryFormat_v1_0);
    KTAssertEqualObjects(decoded[@"a"], @1);
}

KAMO_TEST(ResponseNegotiateWithoutRequestIsJSON) {
    KamoResponse *res = [KamoResponse new];
    [res negotiate:@{ @"a": @1 }];
    KTAssertEqualObjects([res headerValue:@"Content-Type"], @"application/json; charset=utf-8");
}

KAMO_TEST(ResponseRedirects) {
    KamoResponse *res = [KamoResponse new];
    [res redirect:@"/login"];
    KTAssertEqual(res.statusCode, 302);
    KTAssertEqualObjects([res headerValue:@"Location"], @"/login");
    KTAssertTrue(res.hasContent);

    KamoResponse *perm = [[KamoResponse new] status:301];
    [perm redirect:@"/new"];
    KTAssertEqual(perm.statusCode, 301);
    KamoResponse *see = [KamoResponse new];
    [see redirect:@"/x" status:303];
    KTAssertEqual(see.statusCode, 303);

    KamoRequest *req = [[KamoRequest alloc] initWithMethod:@"POST" target:@"/" headers:@{ @"Referer": @"/form" } body:nil];
    KamoResponse *back = [KamoResponse new];
    back.request = req;
    [back back:@"/"];
    KTAssertEqualObjects([back headerValue:@"Location"], @"/form");
    KamoResponse *fallback = [KamoResponse new];
    [fallback back:@"/home"];
    KTAssertEqualObjects([fallback headerValue:@"Location"], @"/home");
}

static NSString *BackLocation(NSString *referer, NSString *host, NSString *fallback) {
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    if (referer) headers[@"Referer"] = referer;
    if (host) headers[@"Host"] = host;
    KamoResponse *res = [KamoResponse new];
    res.request = [[KamoRequest alloc] initWithMethod:@"POST" target:@"/" headers:headers body:nil];
    [res back:fallback];
    return [res headerValue:@"Location"];
}

KAMO_TEST(ResponseBackOnlyFollowsSameOriginReferer) {
    KTAssertEqualObjects(BackLocation(@"http://app.test:3333/posts?page=2", @"app.test:3333", @"/home"), @"http://app.test:3333/posts?page=2");
    KTAssertEqualObjects(BackLocation(@"https://APP.test/form", @"app.test", @"/home"), @"https://APP.test/form");
    KTAssertEqualObjects(BackLocation(@"http://app.test/form", @"app.test:80", @"/home"), @"http://app.test/form");
    KTAssertEqualObjects(BackLocation(@"https://evil.test/phish", @"app.test", @"/home"), @"/home");
    KTAssertEqualObjects(BackLocation(@"http://app.test.evil.test/", @"app.test", @"/home"), @"/home");
    KTAssertEqualObjects(BackLocation(@"http://app.test@evil.test/", @"app.test", @"/home"), @"/home");
    KTAssertEqualObjects(BackLocation(@"http://app.test:4000/", @"app.test:3333", @"/home"), @"/home");
    KTAssertEqualObjects(BackLocation(@"//evil.test/x", @"app.test", @"/home"), @"/home");
    KTAssertEqualObjects(BackLocation(@"/\\evil.test/x", @"app.test", @"/home"), @"/home");
    KTAssertEqualObjects(BackLocation(@"javascript:alert(1)", @"app.test", @"/home"), @"/home");
    KTAssertEqualObjects(BackLocation(@"https://app.test/form", nil, @"/home"), @"/home");
    KTAssertEqualObjects(BackLocation(@"https://evil.test/", @"app.test", @""), @"/");
}

KAMO_TEST(ResponseJSONKeepsJSONContentType) {
    KamoResponse *res = [[KamoResponse new] header:@"Content-Type" value:@"application/vnd.api+json"];
    [res json:@{ @"a": @1 }];
    KTAssertEqualObjects([res headerValue:@"Content-Type"], @"application/vnd.api+json");
    KamoResponse *problem = [[KamoResponse new] header:@"Content-Type" value:@"application/problem+json; charset=utf-8"];
    [problem json:@{ @"a": @1 }];
    KTAssertEqualObjects([problem headerValue:@"Content-Type"], @"application/problem+json; charset=utf-8");
    KamoResponse *plain = [[KamoResponse new] header:@"Content-Type" value:@"application/json"];
    [plain json:@1];
    KTAssertEqualObjects([plain headerValue:@"Content-Type"], @"application/json");
    KamoResponse *html = [[KamoResponse new] type:@"html"];
    [html json:@1];
    KTAssertEqualObjects([html headerValue:@"Content-Type"], @"application/json; charset=utf-8");
}

KAMO_TEST(ResponseJSONDoesNotEscapeSlashes) {
    KamoResponse *res = [KamoResponse new];
    [res json:@{ @"url": @"/posts/1", @"path": @"a\\/b" }];
    KTAssertContains(BodyString(res), @"\"/posts/1\"");
    KTAssertEqualObjects(BodyJSON(res)[@"path"], @"a\\/b");
    NSData *escaped = [@"{\"a\":\"\\/x\\\\/y\"}" dataUsingEncoding:NSUTF8StringEncoding];
    NSString *unescaped = [[NSString alloc] initWithData:KamoJSONUnescapeSlashes(escaped) encoding:NSUTF8StringEncoding];
    KTAssertEqualObjects(unescaped, @"{\"a\":\"/x\\\\/y\"}");
}

KAMO_TEST(ResponseFilesAndDownloads) {
    NSString *path = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"report.pdf"];
    [[@"%PDF" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES];
    KamoResponse *res = [KamoResponse new];
    [res file:path];
    KTAssertEqualObjects(res.filePath, path);
    KTAssertEqualObjects([res headerValue:@"Content-Type"], @"application/pdf");
    KTAssertTrue(res.hasContent);

    KamoResponse *dl = [KamoResponse new];
    [dl download:path filename:@"r\u00e9sum\u00e9 \"1\".pdf"];
    KTAssertEqualObjects([dl headerValue:@"Content-Disposition"],
                         @"attachment; filename=\"r_sum_ _1_.pdf\"; filename*=UTF-8''r%C3%A9sum%C3%A9%20%221%22.pdf");

    KamoResponse *missing = [KamoResponse new];
    [missing file:@"/definitely/not/here.txt"];
    KTAssertEqual(missing.statusCode, 404);
    KTAssertNil(missing.filePath);
    KamoResponse *dir = [KamoResponse new];
    [dir download:KamoTestTemporaryDirectory() filename:nil];
    KTAssertEqual(dir.statusCode, 404);
    KTAssertNil([dir headerValue:@"Content-Disposition"]);
}

KAMO_TEST(ResponseShortcuts) {
    KamoResponse *res = [KamoResponse new];
    [res noContent];
    KTAssertEqual(res.statusCode, 204);
    KTAssertTrue(res.hasContent);
    struct { SEL sel; NSInteger status; } cases[] = {
        { @selector(notFound:), 404 }, { @selector(badRequest:), 400 }, { @selector(unauthorized:), 401 },
        { @selector(forbidden:), 403 }, { @selector(unprocessableEntity:), 422 },
    };
    for (size_t i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        KamoResponse *r = [KamoResponse new];
        void (*send)(id, SEL, id) = (void (*)(id, SEL, id))[r methodForSelector:cases[i].sel];
        send(r, cases[i].sel, @{ @"error": @"x" });
        KTAssertEqual(r.statusCode, cases[i].status);
        KTAssertEqualObjects(BodyJSON(r), (@{ @"error": @"x" }));
    }
}

KAMO_TEST(ResponseCookies) {
    KamoResponse *res = [KamoResponse new];
    [res cookie:@"a" value:@"1"];
    [res cookie:@"a" value:@"2"];
    KamoCookie *custom = [KamoCookie cookieWithName:@"b" value:@"x y;z"];
    custom.secure = YES;
    custom.httpOnly = NO;
    custom.sameSite = @"Strict";
    custom.domain = @"kamo.dev";
    custom.maxAge = @3600;
    [res setCookie:custom];
    [res clearCookie:@"old"];
    KTAssertEqual(res.cookies.count, 3);
    KTAssertEqualObjects([res.cookies[0] headerValue], @"a=2; Path=/; HttpOnly; SameSite=Lax");
    NSString *b = [res.cookies[1] headerValue];
    KTAssertTrue([b hasPrefix:@"b=x%20y%3Bz; Path=/; Domain=kamo.dev; Max-Age=3600; Expires="]);
    KTAssertTrue([b hasSuffix:@"GMT; Secure; SameSite=Strict"]);
    KTAssertEqualObjects([res.cookies[2] headerValue], @"old=; Path=/; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; HttpOnly; SameSite=Lax");
    KTAssertEqualObjects([KamoCookie parseCookieHeader:@"b=x%20y%3Bz"][@"b"], @"x y;z");
}

KAMO_TEST(ResponseSerializedHead) {
    KamoResponse *res = [[[KamoResponse new] status:201] header:@"X-Id" value:@"7"];
    [res header:@"Content-Length" value:@"999"];
    [res header:@"X-Evil" value:@"a\r\nInjected: yes"];
    [res header:@"Bad Name" value:@"x"];
    [res cookie:@"sid" value:@"abc"];
    NSString *head = Head(res, 12, YES);
    KTAssertTrue([head hasPrefix:@"HTTP/1.1 201 Created\r\n"]);
    KTAssertTrue([head hasSuffix:@"\r\n\r\n"]);
    KTAssertContains(head, @"X-Id: 7\r\n");
    KTAssertContains(head, @"Set-Cookie: sid=abc; Path=/; HttpOnly; SameSite=Lax\r\n");
    KTAssertContains(head, @"Content-Length: 12\r\n");
    KTAssertContains(head, @"Connection: keep-alive\r\n");
    KTAssertContains(head, @"\r\nDate: ");
    KTAssertContains(head, @" GMT\r\n");
    KTAssertContains(head, @"X-Evil: aInjected: yes\r\n");
    KTAssertFalse([head containsString:@"999"]);
    KTAssertFalse([head containsString:@"Bad Name"]);

    KamoResponse *noContent = [KamoResponse new];
    [noContent noContent];
    NSString *h204 = Head(noContent, 0, NO);
    KTAssertTrue([h204 hasPrefix:@"HTTP/1.1 204 No Content\r\n"]);
    KTAssertFalse([h204 containsString:@"Content-Length"]);
    KTAssertContains(h204, @"Connection: close\r\n");
}

KAMO_TEST(ReasonPhrases) {
    KTAssertEqualObjects(KamoHTTPReasonPhrase(200), @"OK");
    KTAssertEqualObjects(KamoHTTPReasonPhrase(413), @"Content Too Large");
    KTAssertEqualObjects(KamoHTTPReasonPhrase(422), @"Unprocessable Content");
    KTAssertEqualObjects(KamoHTTPReasonPhrase(431), @"Request Header Fields Too Large");
    KTAssertEqualObjects(KamoHTTPReasonPhrase(299), @"Success");
    KTAssertEqualObjects(KamoHTTPReasonPhrase(599), @"Server Error");
}

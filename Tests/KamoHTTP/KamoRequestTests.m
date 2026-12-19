#import "KamoTest.h"
#import <KamoHTTP/KamoHTTP.h>

static KamoRequest *Req(NSString *method, NSString *target, NSDictionary *headers, id body) {
    NSData *data = [body isKindOfClass:[NSString class]] ? [body dataUsingEncoding:NSUTF8StringEncoding] : body;
    return [[KamoRequest alloc] initWithMethod:method target:target headers:headers body:data];
}

#pragma mark Request line and headers

KAMO_TEST(RequestSplitsAndDecodesTarget) {
    KamoRequest *r = Req(@"get", @"/posts/hello%20world%2Fx?page=2&q=a+b#frag", nil, nil);
    KTAssertEqualObjects(r.method, @"GET");
    KTAssertEqualObjects(r.target, @"/posts/hello%20world%2Fx?page=2&q=a+b#frag");
    KTAssertEqualObjects(r.path, @"/posts/hello world/x");
    KTAssertEqualObjects(r.queryString, @"page=2&q=a+b");
    KTAssertEqualObjects(r.query[@"q"], @"a b");
    KTAssertEqualObjects(r.httpVersion, @"HTTP/1.1");
}

KAMO_TEST(RequestPathAlwaysStartsWithSlash) {
    KTAssertEqualObjects(Req(@"GET", @"", nil, nil).path, @"/");
    KTAssertEqualObjects(Req(@"GET", @"?a=1", nil, nil).path, @"/");
    KTAssertEqualObjects(Req(@"OPTIONS", @"*", nil, nil).path, @"/*");
    KTAssertEqualObjects(Req(@"GET", @"http://example.com/a/b?x=1", nil, nil).path, @"/a/b");
    KTAssertEqualObjects(Req(@"GET", @"http://example.com", nil, nil).path, @"/");
    KTAssertEqualObjects(Req(@"GET", @"http://example.com?x=1", nil, nil).query[@"x"], @"1");
    KTAssertEqualObjects(Req(@"GET", @"/bad%zz", nil, nil).path, @"/bad%zz");
}

KAMO_TEST(RequestHeadersAreCaseInsensitive) {
    KamoRequest *r = Req(@"GET", @"/", (@{ @"Content-Type": @"Application/JSON; charset=utf-8", @"X-Thing": @"1", @"Host": @"kamo.dev" }), nil);
    KTAssertEqualObjects(r.headers[@"x-thing"], @"1");
    KTAssertEqualObjects([r header:@"X-THING"], @"1");
    KTAssertEqualObjects(r.contentType, @"application/json");
    KTAssertEqualObjects(r.host, @"kamo.dev");
    KTAssertNil([r header:@"missing"]);
    KamoRequest *dup = Req(@"GET", @"/", (@{ @"Accept": @"a", @"accept": @"b" }), nil);
    KTAssertTrue([[dup header:@"accept"] isEqualToString:@"a, b"] || [[dup header:@"accept"] isEqualToString:@"b, a"]);
}

KAMO_TEST(RequestKeepAliveRules) {
    KamoRequest *r = Req(@"GET", @"/", nil, nil);
    KTAssertTrue(r.keepAlive);
    KTAssertFalse(Req(@"GET", @"/", @{ @"Connection": @"close" }, nil).keepAlive);
    KTAssertFalse(Req(@"GET", @"/", @{ @"Connection": @"Upgrade, Close" }, nil).keepAlive);
    r.httpVersion = @"HTTP/1.0";
    KTAssertFalse(r.keepAlive);
    KamoRequest *ka = Req(@"GET", @"/", @{ @"Connection": @"Keep-Alive" }, nil);
    ka.httpVersion = @"HTTP/1.0";
    KTAssertTrue(ka.keepAlive);
}

KAMO_TEST(RequestIPHonoursForwardedFor) {
    KamoRequest *r = Req(@"GET", @"/", nil, nil);
    KTAssertNil(r.ip);
    r.remoteAddress = @"10.0.0.1";
    KTAssertEqualObjects(r.ip, @"10.0.0.1");

    KamoRequest *proxied = Req(@"GET", @"/", @{ @"X-Forwarded-For": @" 203.0.113.7 , 10.0.0.2" }, nil);
    proxied.remoteAddress = @"127.0.0.1";
    KTAssertEqualObjects(proxied.ip, @"10.0.0.2");

    KamoRequest.trustedProxies = @[ @"127.0.0.1", @"10.0.0.2" ];
    KTAssertEqualObjects(proxied.ip, @"203.0.113.7");
    KamoRequest.trustedProxies = @[ @"*" ];
    KTAssertEqualObjects(proxied.ip, @"203.0.113.7");
    KamoRequest.trustedProxies = @[];
    KTAssertEqualObjects(proxied.ip, @"127.0.0.1");
    KamoRequest.trustedProxies = @[ @"127.0.0.1", @"::1" ];
}

KAMO_TEST(RequestIPIgnoresSpoofedForwardedFor) {
    KamoRequest *direct = Req(@"GET", @"/", @{ @"X-Forwarded-For": @"1.2.3.4" }, nil);
    direct.remoteAddress = @"198.51.100.9";
    KTAssertEqualObjects(direct.ip, @"198.51.100.9");

    KamoRequest *mapped = Req(@"GET", @"/", @{ @"X-Forwarded-For": @"203.0.113.7" }, nil);
    mapped.remoteAddress = @"::ffff:127.0.0.1";
    KTAssertEqualObjects(mapped.ip, @"203.0.113.7");
}

KAMO_TEST(RequestCookies) {
    KamoRequest *r = Req(@"GET", @"/", @{ @"Cookie": @"sid=abc; theme=\"dark\"; enc=a%20b; sid=other; bad" }, nil);
    KTAssertEqualObjects([r cookie:@"sid"], @"abc");
    KTAssertEqualObjects([r cookie:@"theme"], @"dark");
    KTAssertEqualObjects([r cookie:@"enc"], @"a b");
    KTAssertNil([r cookie:@"bad"]);
    KTAssertEqualObjects(Req(@"GET", @"/", nil, nil).cookies, @{});
}

#pragma mark Bodies

KAMO_TEST(RequestParsesJSONBody) {
    KamoRequest *r = Req(@"POST", @"/?a=q&b=q", @{ @"Content-Type": @"application/json" }, @"{\"b\":2,\"user\":{\"email\":\"x@y.z\"},\"list\":[{\"n\":1}]}");
    KTAssertTrue(r.isJSON);
    KTAssertEqualObjects(r.parsedBody[@"b"], @2);
    KTAssertNil(r.bodyParseError);
    KTAssertEqualObjects([r input:@"a"], @"q");
    KTAssertEqualObjects([r input:@"b"], @2);
    KTAssertEqualObjects([r input:@"user.email"], @"x@y.z");
    KTAssertEqualObjects([r input:@"list.0.n"], @1);
    KTAssertNil([r input:@"list.5.n"]);
    KTAssertNil([r input:@"user.email.deeper"]);
    KTAssertEqualObjects([r input:@"missing" default:@"d"], @"d");
    KTAssertEqualObjects(([r only:@[ @"a", @"user.email", @"zzz" ]]), (@{ @"a": @"q", @"user.email": @"x@y.z" }));
    NSDictionary *except = [r except:@[ @"user", @"list" ]];
    KTAssertEqualObjects(except, (@{ @"a": @"q", @"b": @2 }));
}

KAMO_TEST(RequestExceptAcceptsDottedKeys) {
    KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": @"application/json" },
                         @"{\"user\":{\"email\":\"x@y.z\",\"name\":\"n\"},\"list\":[{\"n\":1},{\"n\":2}],\"a.b\":1}");
    NSDictionary *except = [r except:@[ @"user.email", @"list.0", @"a.b", @"nope.deeper" ]];
    KTAssertEqualObjects(except, (@{ @"user": @{ @"name": @"n" }, @"list": @[ @{ @"n": @2 } ] }));
    KTAssertEqualObjects([r input:@"user.email"], @"x@y.z");
}

KAMO_TEST(RequestVendorJSONAndFragments) {
    KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": @"application/vnd.api+json" }, @"[1,2]");
    KTAssertEqualObjects(r.parsedBody, (@[ @1, @2 ]));
    KTAssertEqualObjects([r all], @{});
    KTAssertEqualObjects(Req(@"POST", @"/", @{ @"Content-Type": @"application/json" }, @"\"s\"").parsedBody, @"s");
}

KAMO_TEST(RequestInvalidJSONSetsError) {
    KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": @"application/json" }, @"{nope");
    KTAssertNil(r.parsedBody);
    KTAssertNotNil(r.bodyParseError);
    KTAssertEqualObjects([r all], @{});
}

// Parses `body` on a thread with a small stack, like a server worker.
static id ParseOnSmallStack(NSString *contentType, NSData *body, NSError **error) {
    KamoRequest *r = Req(@"POST", @"/", @{@"Content-Type": contentType}, body);
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block id parsed = nil;
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        @autoreleasepool {
            parsed = r.parsedBody;
        }
        dispatch_semaphore_signal(done);
    }];
    thread.stackSize = 512 * 1024;
    [thread start];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    if (error) *error = r.bodyParseError;
    return parsed;
}

static NSData *Nested(NSString *open, NSString *close, NSUInteger depth, NSString *prefix, NSString *suffix) {
    NSMutableString *s = [NSMutableString stringWithString:prefix];
    for (NSUInteger i = 0; i < depth; i++) [s appendString:open];
    for (NSUInteger i = 0; i < depth; i++) [s appendString:close];
    [s appendString:suffix];
    return [s dataUsingEncoding:NSUTF8StringEncoding];
}

KAMO_TEST(RequestRejectsDeeplyNestedBodies) {
    NSError *error = nil;
    // Deep nesting used to overflow the stack of GNUstep's parsers (a crash
    // of the whole server from one small request).
    KTAssertNil(ParseOnSmallStack(@"application/json", Nested(@"[", @"]", 200000, @"", @""), &error));
    KTAssertNotNil(error);
    error = nil;
    KTAssertNil(ParseOnSmallStack(@"application/json", Nested(@"{\"a\":", @"}", 100000, @"", @""), &error));
    KTAssertNotNil(error);
    error = nil;
    KTAssertNil(ParseOnSmallStack(@"application/x-plist",
                                  Nested(@"<array>", @"</array>", 100000, @"<?xml version=\"1.0\"?><plist version=\"1.0\">", @"</plist>"),
                                  &error));
    KTAssertNotNil(error);

    // A binary plist whose array contains itself.
    unsigned char cyclic[] = { 'b', 'p', 'l', 'i', 's', 't', '0', '0', 0xA1, 0x00, 0x08,
        0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10 };
    error = nil;
    KTAssertNil(ParseOnSmallStack(@"application/x-plist", [NSData dataWithBytes:cyclic length:sizeof cyclic], &error));
    KTAssertNotNil(error);

    // Brackets inside strings do not count; reasonable nesting still parses.
    NSString *json = @"{\"a\":\"[[[[[[[[[[[[[[[[[[[[\\\"[[[[\",\"b\":[[[[[[[[[[1]]]]]]]]]]}";
    id parsed = ParseOnSmallStack(@"application/json", [json dataUsingEncoding:NSUTF8StringEncoding], &error);
    KTAssertEqualObjects(parsed[@"a"], @"[[[[[[[[[[[[[[[[[[[[\"[[[[");
    parsed = ParseOnSmallStack(@"application/json", Nested(@"[", @"]", 100, @"", @""), &error);
    KTAssertNotNil(parsed);
    parsed = ParseOnSmallStack(@"application/x-plist",
                               Nested(@"<array>", @"</array>", 50, @"<?xml version=\"1.0\"?><plist version=\"1.0\">", @"</plist>"),
                               &error);
    KTAssertNotNil(parsed);
}

KAMO_TEST(RequestEmptyOrUnknownBody) {
    KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": @"application/json" }, nil);
    KTAssertNil(r.parsedBody);
    KTAssertNil(r.bodyParseError);
    KamoRequest *text = Req(@"POST", @"/", @{ @"Content-Type": @"text/plain" }, @"hi");
    KTAssertNil(text.parsedBody);
    KTAssertNil(text.bodyParseError);
    KTAssertEqualObjects([[NSString alloc] initWithData:text.body encoding:NSUTF8StringEncoding], @"hi");
}

KAMO_TEST(RequestParsesPlistBodies) {
    NSDictionary *object = @{ @"name": @"kamo", @"n": @3, @"tags": @[ @"a" ] };
    NSData *xml = [NSPropertyListSerialization dataWithPropertyList:object format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL];
    NSData *binary = [NSPropertyListSerialization dataWithPropertyList:object format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    for (NSString *type in @[ @"application/x-plist", @"application/plist", @"text/x-plist" ]) {
        KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": type }, xml);
        KTAssertTrue(r.isPlist);
        KTAssertEqualObjects(r.parsedBody, object);
    }
    KamoRequest *b = Req(@"POST", @"/", @{ @"Content-Type": @"application/x-plist" }, binary);
    KTAssertEqualObjects(b.parsedBody, object);
    KTAssertEqualObjects([b input:@"tags.0"], @"a");
    KamoRequest *bad = Req(@"POST", @"/", @{ @"Content-Type": @"application/x-plist" }, @"<plist><dict><key>");
    KTAssertNil(bad.parsedBody);
    KTAssertNotNil(bad.bodyParseError);
}

KAMO_TEST(RequestParsesFormBody) {
    KamoRequest *r = Req(@"POST", @"/?page=1&title=fromquery", @{ @"Content-Type": @"application/x-www-form-urlencoded; charset=UTF-8" },
                         @"title=Hello+World&tags[]=a&tags[]=b&user[name]=Jo%C3%A9&_csrf=t");
    KTAssertTrue(r.isForm);
    KTAssertEqualObjects([r input:@"title"], @"Hello World");
    KTAssertEqualObjects([r input:@"page"], @"1");
    KTAssertEqualObjects([r input:@"tags"], (@[ @"a", @"b" ]));
    KTAssertEqualObjects([r input:@"user.name"], @"Jo\u00e9");
    KTAssertEqual([r all].count, 5);
}

static NSData *MultipartBody(NSString *boundary, NSArray<NSArray *> *parts) {
    NSMutableData *data = [NSMutableData data];
    for (NSArray *part in parts) {
        [data appendData:[[NSString stringWithFormat:@"--%@\r\n%@\r\n\r\n", boundary, part[0]] dataUsingEncoding:NSUTF8StringEncoding]];
        id content = part[1];
        [data appendData:[content isKindOfClass:[NSData class]] ? content : [content dataUsingEncoding:NSUTF8StringEncoding]];
        [data appendData:[@"\r\n" dataUsingEncoding:NSUTF8StringEncoding]];
    }
    [data appendData:[[NSString stringWithFormat:@"--%@--\r\n", boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    return data;
}

KAMO_TEST(RequestUploadFilenamesHaveNoControlCharacters) {
    NSData *body = MultipartBody(@"XyZ", @[
        @[ @"Content-Disposition: form-data; name=\"a\"; filename*=UTF-8''evil.php%00.jpg", @"x" ],
        @[ @"Content-Disposition: form-data; name=\"b\"; filename*=UTF-8''re%0Aport%7F.txt", @"x" ],
        @[ @"Content-Disposition: form-data; name=\"c\"; filename=\"..\"", @"x" ],
    ]);
    KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": @"multipart/form-data; boundary=XyZ" }, body);
    KTAssertEqualObjects([r file:@"a"].filename, @"evil.php");
    KTAssertEqualObjects([r file:@"a"].extensionName, @"php");
    KTAssertEqualObjects([r file:@"b"].filename, @"report.txt");
    KamoUploadedFile *dots = [r file:@"c"];
    KTAssertTrue(dots == nil || [dots.filename isEqualToString:@""]);

    KamoUploadedFile *file = [[KamoUploadedFile alloc] initWithFieldName:@"f" filename:@"a.txt" contentType:nil
                                                                    data:[NSData dataWithBytes:"x" length:1]];
    NSString *dir = KamoTestTemporaryDirectory();
    NSString *bad = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"a%C.jpg", (unichar)0]];
    NSError *error = nil;
    KTAssertFalse([file moveToPath:bad error:&error]);
    KTAssertNotNil(error);
}

KAMO_TEST(RequestParsesMultipartFieldsAndFiles) {
    unsigned char bin[] = { 0, 1, 2, '\r', '\n', '-', '-', 255 };
    NSData *binary = [NSData dataWithBytes:bin length:sizeof bin];
    NSData *body = MultipartBody(@"XyZ", @[
        @[ @"Content-Disposition: form-data; name=\"title\"", @"Hello" ],
        @[ @"Content-Disposition: form-data; name=\"tags[]\"", @"a" ],
        @[ @"Content-Disposition: form-data; name=\"tags[]\"", @"b" ],
        @[ @"Content-Disposition: form-data; name=\"avatar\"; filename=\"C:\\\\fake\\\\me.PNG\"\r\nContent-Type: image/png", binary ],
        @[ @"Content-Disposition: form-data; name=\"photos[]\"; filename=\"1.jpg\"", @"one" ],
        @[ @"Content-Disposition: form-data; name=\"photos[]\"; filename=\"../2.jpg\"", @"two" ],
        @[ @"Content-Disposition: form-data; name=\"empty\"; filename=\"\"", @"" ],
    ]);
    KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": @"multipart/form-data; boundary=XyZ" }, body);
    KTAssertNil(r.bodyParseError);
    KTAssertEqualObjects(r.parsedBody[@"title"], @"Hello");
    KTAssertEqualObjects(r.parsedBody[@"tags"], (@[ @"a", @"b" ]));
    KTAssertEqual(r.allFiles.count, 3);
    KamoUploadedFile *avatar = [r file:@"avatar"];
    KTAssertEqualObjects(avatar.filename, @"me.PNG");
    KTAssertEqualObjects(avatar.extensionName, @"png");
    KTAssertEqualObjects(avatar.contentType, @"image/png");
    KTAssertEqualObjects(avatar.data, binary);
    KTAssertEqual(avatar.size, sizeof bin);
    NSArray *photos = [r filesForField:@"photos[]"];
    KTAssertEqual(photos.count, 2);
    KTAssertEqualObjects([photos[1] filename], @"2.jpg");
    KTAssertEqualObjects([r.files[@"photos[]"] filename], @"2.jpg");
    KTAssertNil([r file:@"empty"]);

    NSString *dest = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:@"uploads/a/me.png"];
    NSError *error = nil;
    KTAssertTrue([avatar moveToPath:dest error:&error]);
    KTAssertEqualObjects([NSData dataWithContentsOfFile:dest], binary);
}

KAMO_TEST(RequestRejectsMalformedMultipart) {
    NSArray *bodies = @[ @"no boundary here", @"--XyZ\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nunterminated",
                         @"--XyZ garbage", @"--XyZ\r\nno blank line\r\n--XyZ--" ];
    for (NSString *b in bodies) {
        KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": @"multipart/form-data; boundary=XyZ" }, b);
        KTAssertNil(r.parsedBody);
        KTAssertNotNil(r.bodyParseError);
    }
    KamoRequest *noBoundary = Req(@"POST", @"/", @{ @"Content-Type": @"multipart/form-data" }, @"x");
    KTAssertNotNil(noBoundary.bodyParseError);
    KTAssertEqual(noBoundary.allFiles.count, 0);
}

KAMO_TEST(RequestBodyIsThreadSafe) {
    KamoRequest *r = Req(@"POST", @"/", @{ @"Content-Type": @"application/json" }, @"{\"a\":[1,2,3]}");
    __block int32_t good = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(64, dispatch_get_global_queue(0, 0), ^(size_t i) {
        BOOL ok = [[r input:@"a.1"] isEqual:@2] && r.query != nil && r.cookies != nil;
        [lock lock];
        if (ok) good++;
        [lock unlock];
    });
    KTAssertEqual(good, 64);
}

#pragma mark Negotiation

static KamoRequest *Accepting(NSString *accept) {
    return Req(@"GET", @"/", accept ? @{ @"Accept": accept } : @{}, nil);
}

KAMO_TEST(RequestAccepts) {
    KTAssertTrue([Accepting(nil) accepts:@"application/json"]);
    KTAssertTrue([Accepting(@"text/html") accepts:@"html"]);
    KTAssertFalse([Accepting(@"text/html") accepts:@"json"]);
    KTAssertTrue([Accepting(@"text/*") accepts:@"text/plain"]);
    KTAssertTrue([Accepting(@"*/*") accepts:@"image/png"]);
    KTAssertFalse([Accepting(@"*/*, image/png;q=0") accepts:@"image/png"]);
    KTAssertTrue([Accepting(@"image/png;q=0, */*") accepts:@"image/gif"]);
    KTAssertFalse([Accepting(@"garbage") accepts:@"text/html"]);
}

KAMO_TEST(RequestWantsJSON) {
    KTAssertFalse([Accepting(nil) wantsJSON]);
    KTAssertFalse([Accepting(@"*/*") wantsJSON]);
    KTAssertTrue([Accepting(@"application/json") wantsJSON]);
    KTAssertTrue([Accepting(@"application/json, */*") wantsJSON]);
    KTAssertFalse([Accepting(@"text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8") wantsJSON]);
    KTAssertFalse([Accepting(@"text/html, application/json") wantsJSON]);
    KTAssertTrue([Accepting(@"text/html;q=0.5, application/json") wantsJSON]);
    KTAssertTrue([Accepting(@"application/*") wantsJSON]);
    KamoRequest *xhr = Req(@"GET", @"/", @{ @"X-Requested-With": @"xmlhttprequest", @"Accept": @"text/html" }, nil);
    KTAssertTrue([xhr wantsJSON]);
}

KAMO_TEST(RequestWantsPlist) {
    KTAssertFalse([Accepting(nil) wantsPlist]);
    KTAssertFalse([Accepting(@"*/*") wantsPlist]);
    KTAssertTrue([Accepting(@"application/x-plist") wantsPlist]);
    KTAssertTrue([Accepting(@"application/plist") wantsPlist]);
    KTAssertTrue([Accepting(@"text/x-plist, */*;q=0.1") wantsPlist]);
    KTAssertTrue([Accepting(@"application/x-plist, application/json") wantsPlist]);
    KTAssertFalse([Accepting(@"application/json, application/x-plist") wantsPlist]);
    KTAssertFalse([Accepting(@"application/x-plist;q=0.5, application/json") wantsPlist]);
    KTAssertFalse([Accepting(@"application/*") wantsPlist]);
    KTAssertFalse([Accepting(@"application/x-plist;q=0") wantsPlist]);
}

KAMO_TEST(RequestContentTypePredicates) {
    KTAssertTrue([Req(@"POST", @"/", @{ @"Content-Type": @"multipart/form-data; boundary=x" }, nil) isForm]);
    KTAssertFalse([Req(@"POST", @"/", @{ @"Content-Type": @"text/plain" }, nil) isForm]);
    KTAssertFalse([Req(@"POST", @"/", nil, nil) isJSON]);
    KTAssertNil(Req(@"POST", @"/", nil, nil).contentType);
}

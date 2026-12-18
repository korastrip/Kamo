#import "KamoTest.h"
#import <KamoHTTP/KamoHTTP.h>

static NSData *D(NSString *s) {
    return [s dataUsingEncoding:NSUTF8StringEncoding];
}

static NSInteger ErrorFor(NSString *raw) {
    NSInteger status = -1;
    KamoRequest *r = [KamoHTTPParser parseRequest:D(raw) statusCode:&status];
    return r ? 0 : status;
}

KAMO_TEST(ParserParsesSimpleRequest) {
    NSInteger status = -1;
    KamoRequest *r = [KamoHTTPParser parseRequest:D(@"GET /posts?page=2 HTTP/1.1\r\nHost: kamo.dev\r\nX-A:  padded  \r\n\r\n")
                                       statusCode:&status];
    KTAssertNotNil(r);
    KTAssertEqual(status, 0);
    KTAssertEqualObjects(r.method, @"GET");
    KTAssertEqualObjects(r.path, @"/posts");
    KTAssertEqualObjects(r.query[@"page"], @"2");
    KTAssertEqualObjects(r.host, @"kamo.dev");
    KTAssertEqualObjects([r header:@"x-a"], @"padded");
    KTAssertEqualObjects(r.httpVersion, @"HTTP/1.1");
    KTAssertEqual(r.body.length, 0);
}

KAMO_TEST(ParserAcceptsBareLFAndLeadingEmptyLines) {
    KamoRequest *r = [KamoHTTPParser parseRequest:D(@"\r\n\nGET / HTTP/1.0\nA: 1\n\n") statusCode:NULL];
    KTAssertNotNil(r);
    KTAssertEqualObjects(r.httpVersion, @"HTTP/1.0");
    KTAssertFalse(r.keepAlive);
}

KAMO_TEST(ParserJoinsRepeatedHeaders) {
    KamoRequest *r = [KamoHTTPParser parseRequest:D(@"GET / HTTP/1.1\r\nAccept: a\r\naccept: b\r\nCookie: x=1\r\nCookie: y=2\r\n\r\n")
                                       statusCode:NULL];
    KTAssertEqualObjects([r header:@"accept"], @"a, b");
    KTAssertEqualObjects([r cookie:@"y"], @"2");
    KTAssertEqualObjects([r cookie:@"x"], @"1");
}

KAMO_TEST(ParserReadsContentLengthBodyByteByByte) {
    NSData *raw = D(@"POST /f HTTP/1.1\r\nContent-Type: application/json\r\nContent-Length: 13\r\n\r\n{\"a\":[1,2,3]}");
    KamoHTTPParser *parser = [KamoHTTPParser new];
    const unsigned char *bytes = raw.bytes;
    KamoHTTPParserState state = KamoHTTPParserStateIdle;
    KTAssertFalse(parser.hasPartialRequest);
    for (NSUInteger i = 0; i < raw.length; i++) {
        [parser appendBytes:bytes + i length:1];
        state = [parser parse];
        if (i < raw.length - 1) {
            KTAssertTrue(state == KamoHTTPParserStateHeaders || state == KamoHTTPParserStateBody);
            KTAssertTrue(parser.hasPartialRequest);
            KTAssertNil([parser takeRequest]);
        }
    }
    KTAssertEqual(state, KamoHTTPParserStateComplete);
    KamoRequest *r = [parser takeRequest];
    KTAssertEqualObjects([r input:@"a.2"], @3);
    KTAssertEqual(parser.state, KamoHTTPParserStateIdle);
    KTAssertFalse(parser.hasPartialRequest);
}

KAMO_TEST(ParserHandlesPipelinedRequests) {
    KamoHTTPParser *parser = [KamoHTTPParser new];
    [parser appendData:D(@"GET /1 HTTP/1.1\r\n\r\nPOST /2 HTTP/1.1\r\nContent-Length: 3\r\n\r\nabcGET /3 HTTP/1.1\r\n")];
    KTAssertEqual([parser parse], KamoHTTPParserStateComplete);
    KTAssertEqualObjects([parser takeRequest].path, @"/1");
    KTAssertEqual([parser parse], KamoHTTPParserStateComplete);
    KamoRequest *second = [parser takeRequest];
    KTAssertEqualObjects(second.path, @"/2");
    KTAssertEqualObjects([[NSString alloc] initWithData:second.body encoding:NSUTF8StringEncoding], @"abc");
    KTAssertEqual([parser parse], KamoHTTPParserStateHeaders);
    KTAssertTrue(parser.hasPartialRequest);
    [parser appendData:D(@"\r\n")];
    KTAssertEqual([parser parse], KamoHTTPParserStateComplete);
    KTAssertEqualObjects([parser takeRequest].path, @"/3");
}

KAMO_TEST(ParserDecodesChunkedBodies) {
    NSString *raw = @"POST /up HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"
                    @"5\r\nhello\r\n"
                    @"7;ext=1\r\n, world\r\n"
                    @"A \r\n0123456789\r\n"
                    @"0\r\nX-Trailer: ignored\r\n\r\n";
    KamoRequest *r = [KamoHTTPParser parseRequest:D(raw) statusCode:NULL];
    KTAssertEqualObjects([[NSString alloc] initWithData:r.body encoding:NSUTF8StringEncoding], @"hello, world0123456789");

    // Same, fed in small pieces.
    KamoHTTPParser *parser = [KamoHTTPParser new];
    NSData *data = D(raw);
    for (NSUInteger i = 0; i < data.length; i += 3) {
        [parser appendData:[data subdataWithRange:NSMakeRange(i, MIN(3, data.length - i))]];
        [parser parse];
    }
    KTAssertEqual(parser.state, KamoHTTPParserStateComplete);
    KTAssertEqual([parser takeRequest].body.length, 22);
}

KAMO_TEST(ParserRejectsMalformedChunks) {
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\n"), 400);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabcX\r\n"), 400);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\nFFFFFFFFFFFFFFFFFFFF\r\n"), 413);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nTransfer-Encoding: gzip, chunked\r\n\r\n"), 501);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nContent-Length: 3\r\n\r\n"), 400);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.0\r\nTransfer-Encoding: chunked\r\n\r\n"), 400);
}

KAMO_TEST(ParserRejectsMalformedRequestLines) {
    NSArray *bad = @[ @"GET\r\n\r\n", @"GET /\r\n\r\n", @"GET  / HTTP/1.1\r\n\r\n", @"G(T / HTTP/1.1\r\n\r\n",
                      @"GET / HTTP/1.1 extra\r\n\r\n", @"GET / HTTX/1.1\r\n\r\n", @"GET / HTTP/1\r\n\r\n",
                      @"GET /a\x01 HTTP/1.1\r\n\r\n", @"GET / HTTP/1.1\r\nNo colon\r\n\r\n",
                      @"GET / HTTP/1.1\r\n: empty\r\n\r\n", @"GET / HTTP/1.1\r\nBad Name: x\r\n\r\n",
                      @"GET / HTTP/1.1\r\nA: 1\r\n folded\r\n\r\n", @"GET / HTTP/1.1\r\nA: 1\rB: 2\r\n\r\n" ];
    for (NSString *raw in bad) {
        NSInteger status = ErrorFor(raw);
        if (status != 400) KTFail(@"expected 400 for %@, got %ld", [raw stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\\r\\n"], (long)status);
    }
    KTAssertEqual(ErrorFor(@"GET / HTTP/2.0\r\n\r\n"), 505);
    KTAssertEqual(ErrorFor(@"GET / HTTP/1.2\r\n\r\n"), 505);
}

KAMO_TEST(ParserValidatesContentLength) {
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nContent-Length: abc\r\n\r\n"), 400);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n"), 400);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\n"), 400);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nContent-Length: 99999999999999999999999\r\n\r\n"), 400);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nContent-Length: 2, 2\r\n\r\nab"), 0);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nContent-Length: 2\r\n\r\na"), 0); // incomplete, not an error
}

KAMO_TEST(ParserEnforcesLimits) {
    KamoHTTPParser *parser = [KamoHTTPParser new];
    parser.maxBodySize = 10;
    [parser appendData:D(@"POST / HTTP/1.1\r\nContent-Length: 11\r\n\r\n")];
    KTAssertEqual([parser parse], KamoHTTPParserStateError);
    KTAssertEqual(parser.errorStatusCode, 413);
    KTAssertNotNil(parser.errorMessage);

    KamoHTTPParser *chunked = [KamoHTTPParser new];
    chunked.maxBodySize = 10;
    [chunked appendData:D(@"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n6\r\n123456\r\n6\r\n")];
    KTAssertEqual([chunked parse], KamoHTTPParserStateError);
    KTAssertEqual(chunked.errorStatusCode, 413);

    KamoHTTPParser *headers = [KamoHTTPParser new];
    headers.maxHeaderSize = 100;
    [headers appendData:D([@"GET / HTTP/1.1\r\nX: " stringByPaddingToLength:200 withString:@"a" startingAtIndex:0])];
    KTAssertEqual([headers parse], KamoHTTPParserStateError);
    KTAssertEqual(headers.errorStatusCode, 431);

    // A request line without any newline can't grow forever either.
    KamoHTTPParser *line = [KamoHTTPParser new];
    line.maxHeaderSize = 64;
    [line appendData:D([@"GET /" stringByPaddingToLength:100 withString:@"a" startingAtIndex:0])];
    KTAssertEqual([line parse], KamoHTTPParserStateError);
    KTAssertEqual(line.errorStatusCode, 431);

    KamoHTTPParser *many = [KamoHTTPParser new];
    many.maxHeaderCount = 3;
    [many appendData:D(@"GET / HTTP/1.1\r\nA: 1\r\nB: 2\r\nC: 3\r\nD: 4\r\n\r\n")];
    KTAssertEqual([many parse], KamoHTTPParserStateError);
    KTAssertEqual(many.errorStatusCode, 431);
}

KAMO_TEST(ParserReportsExpectContinue) {
    KamoHTTPParser *parser = [KamoHTTPParser new];
    [parser appendData:D(@"POST / HTTP/1.1\r\nExpect: 100-continue\r\nContent-Length: 2\r\n\r\n")];
    KTAssertEqual([parser parse], KamoHTTPParserStateBody);
    KTAssertTrue(parser.expectsContinue);
    [parser appendData:D(@"ok")];
    KTAssertEqual([parser parse], KamoHTTPParserStateComplete);
    KTAssertFalse(parser.expectsContinue);
    KTAssertEqual(ErrorFor(@"POST / HTTP/1.1\r\nExpect: something\r\n\r\n"), 417);
}

KAMO_TEST(ParserStaysInErrorState) {
    KamoHTTPParser *parser = [KamoHTTPParser new];
    [parser appendData:D(@"BROKEN\r\n\r\n")];
    KTAssertEqual([parser parse], KamoHTTPParserStateError);
    [parser appendData:D(@"GET / HTTP/1.1\r\n\r\n")];
    KTAssertEqual([parser parse], KamoHTTPParserStateError);
    KTAssertNil([parser takeRequest]);
}

KAMO_TEST(ParserSurvivesRandomInput) {
    srand(42);
    for (int round = 0; round < 300; round++) {
        KamoHTTPParser *parser = [KamoHTTPParser new];
        parser.maxHeaderSize = 512;
        parser.maxBodySize = 512;
        NSMutableData *data = [NSMutableData data];
        NSString *prefix = (round % 3 == 0) ? @"POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"
                         : (round % 3 == 1) ? @"GET / HTTP/1.1\r\n" : @"";
        [data appendData:D(prefix)];
        int length = rand() % 600;
        for (int i = 0; i < length; i++) {
            static const char alphabet[] = "GET /HTP1.0\r\n: ;=abcdef0123456789\x00\xff";
            unsigned char c = (unsigned char)alphabet[rand() % (sizeof alphabet - 1)];
            [data appendBytes:&c length:1];
        }
        KTAssertNoThrow(({
            [parser appendData:data];
            while ([parser parse] == KamoHTTPParserStateComplete) {
                KamoRequest *r = [parser takeRequest];
                (void)r.parsedBody; (void)r.query; (void)r.cookies; (void)[r wantsJSON];
            }
            0;
        }));
    }
}

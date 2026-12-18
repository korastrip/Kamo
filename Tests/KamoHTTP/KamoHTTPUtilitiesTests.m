#import "KamoTest.h"
#import <KamoHTTP/KamoHTTP.h>

KAMO_TEST(PercentDecodeHandlesPlusAndInvalidEscapes) {
    KTAssertEqualObjects(KamoPercentDecode(@"a%20b+c", NO), @"a b+c");
    KTAssertEqualObjects(KamoPercentDecode(@"a%20b+c", YES), @"a b c");
    KTAssertEqualObjects(KamoPercentDecode(@"100%", NO), @"100%");
    KTAssertEqualObjects(KamoPercentDecode(@"%zz%4", NO), @"%zz%4");
    KTAssertEqualObjects(KamoPercentDecode(@"caf%C3%A9", NO), @"caf\u00e9");
    // Invalid UTF-8 falls back to Latin-1 rather than failing.
    KTAssertEqualObjects(KamoPercentDecode(@"%E9t%E9", NO), @"\u00e9t\u00e9");
    KTAssertEqualObjects(KamoPercentDecode(@"", YES), @"");
}

KAMO_TEST(PercentEncodeKeepsOnlyUnreserved) {
    KTAssertEqualObjects(KamoPercentEncode(@"a b/c?d=e&f~g.h_i-j"), @"a%20b%2Fc%3Fd%3De%26f~g.h_i-j");
    KTAssertEqualObjects(KamoPercentEncode(@"\u00e9"), @"%C3%A9");
    KTAssertEqualObjects(KamoPercentDecode(KamoPercentEncode(@"x+y z%"), NO), @"x+y z%");
}

KAMO_TEST(QueryStringParsesScalarsArraysAndNesting) {
    NSDictionary *q = KamoParseQueryString(@"a=1&b=hello+world&c=x&c=y&d[]=1&d[]=2&user[name]=bob&user[address][city]=Paris&empty=&flag");
    KTAssertEqualObjects(q[@"a"], @"1");
    KTAssertEqualObjects(q[@"b"], @"hello world");
    KTAssertEqualObjects(q[@"c"], (@[ @"x", @"y" ]));
    KTAssertEqualObjects(q[@"d"], (@[ @"1", @"2" ]));
    KTAssertEqualObjects(q[@"user"], (@{ @"name": @"bob", @"address": @{ @"city": @"Paris" } }));
    KTAssertEqualObjects(q[@"empty"], @"");
    KTAssertEqualObjects(q[@"flag"], @"");
}

KAMO_TEST(QueryStringIndexedKeysBecomeArrays) {
    NSDictionary *q = KamoParseQueryString(@"items[1][name]=b&items[0][name]=a&items[0][qty]=2");
    KTAssertEqualObjects(q[@"items"], (@[ @{ @"name": @"a", @"qty": @"2" }, @{ @"name": @"b" } ]));
    NSDictionary *mixed = KamoParseQueryString(@"m[0]=a&m[x]=b");
    KTAssertEqualObjects(mixed[@"m"], (@{ @"0": @"a", @"x": @"b" }));
}

KAMO_TEST(QueryStringIsRobustToMalformedInput) {
    KTAssertEqualObjects(KamoParseQueryString(nil), @{});
    KTAssertEqualObjects(KamoParseQueryString(@"&&=&"), @{});
    NSDictionary *q = KamoParseQueryString(@"a[b=1&[x]=2&c]=3&d[e]f=4&%zz=5");
    KTAssertEqualObjects(q[@"a[b"], @"1");
    KTAssertEqualObjects(q[@"[x]"], @"2");
    KTAssertEqualObjects(q[@"c]"], @"3");
    KTAssertEqualObjects(q[@"d[e]f"], @"4");
    KTAssertEqualObjects(q[@"%zz"], @"5");
    // Conflicting shapes never crash; the last one wins.
    NSDictionary *conflict = KamoParseQueryString(@"a=1&a[b]=2&a[]=3");
    KTAssertNotNil(conflict[@"a"]);
    // Depth is limited.
    NSDictionary *deep = KamoParseQueryString(@"a[b][c][d][e][f][g]=1");
    KTAssertEqualObjects(deep[@"a"][@"b"][@"c"][@"d"][@"e"][@"f"][@"[g]"], @"1");
}

KAMO_TEST(QueryStringLimitsPairCount) {
    NSMutableArray *parts = [NSMutableArray array];
    for (int i = 0; i < 5000; i++) [parts addObject:[NSString stringWithFormat:@"k%d=v", i]];
    NSDictionary *q = KamoParseQueryString([parts componentsJoinedByString:@"&"]);
    KTAssertEqual(q.count, 1000);
}

KAMO_TEST(BuildQueryStringRoundTrips) {
    NSDictionary *params = @{ @"b": @"x y", @"a": @[ @"1", @"2" ], @"u": @{ @"n": @"&" }, @"t": @YES, @"n": @3 };
    NSString *qs = KamoBuildQueryString(params);
    KTAssertEqualObjects(qs, @"a%5B%5D=1&a%5B%5D=2&b=x%20y&n=3&t=true&u%5Bn%5D=%26");
    NSDictionary *back = KamoParseQueryString(qs);
    KTAssertEqualObjects(back[@"a"], (@[ @"1", @"2" ]));
    KTAssertEqualObjects(back[@"u"], (@{ @"n": @"&" }));
    KTAssertEqualObjects(back[@"b"], @"x y");
}

KAMO_TEST(DatesAreFormattedInUTC) {
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:784111777];
    KTAssertEqualObjects(KamoHTTPDateString(date), @"Sun, 06 Nov 1994 08:49:37 GMT");
    KTAssertEqualObjects(KamoISO8601String(date), @"1994-11-06T08:49:37.000Z");
    KTAssertEqualObjects(KamoISO8601String([NSDate dateWithTimeIntervalSince1970:0.25]), @"1970-01-01T00:00:00.250Z");
}

KAMO_TEST(MIMETypesFromExtensions) {
    KTAssertEqualObjects(KamoMIMETypeForExtension(@"HTML"), @"text/html; charset=utf-8");
    KTAssertEqualObjects(KamoMIMETypeForPath(@"/x/app.css"), @"text/css; charset=utf-8");
    KTAssertEqualObjects(KamoMIMETypeForPath(@"logo.png"), @"image/png");
    KTAssertEqualObjects(KamoMIMETypeForPath(@"font.woff2"), @"font/woff2");
    KTAssertEqualObjects(KamoMIMETypeForPath(@"noext"), @"application/octet-stream");
    KTAssertEqualObjects(KamoMIMETypeForPath(@"a.unknownext"), @"application/octet-stream");
}

KAMO_TEST(HeaderParametersAreParsed) {
    NSDictionary *params;
    NSString *main = KamoParseHeaderParameters(@"multipart/form-data; boundary=\"a b;c\"; Charset=UTF-8", &params);
    KTAssertEqualObjects(main, @"multipart/form-data");
    KTAssertEqualObjects(params[@"boundary"], @"a b;c");
    KTAssertEqualObjects(params[@"charset"], @"UTF-8");
    main = KamoParseHeaderParameters(@"form-data; name=\"q\\\"x\"; filename=", &params);
    KTAssertEqualObjects(main, @"form-data");
    KTAssertEqualObjects(params[@"name"], @"q\"x");
    KTAssertEqualObjects(params[@"filename"], @"");
    KTAssertEqualObjects(KamoParseHeaderParameters(@"", &params), @"");
    KTAssertEqual(params.count, 0);
    KTAssertNoThrow(KamoParseHeaderParameters(@";;;=;\"", NULL));
}

#import "KamoTest.h"
#import <KamoHTTP/KamoHTTP.h>
#import <KamoHTTP/KamoHTTPInternal.h>
#import <objc/runtime.h>

#include <time.h>

@protocol KTMarker <NSObject>
@end

@protocol KTOtherMarker <NSObject>
@end

@interface KTMarked : NSObject <KTMarker>
@end
@implementation KTMarked
@end

@interface KTMarkedChild : KTMarked
@end
@implementation KTMarkedChild
@end

@interface KTPlain : NSObject
@end
@implementation KTPlain
@end

// Answers per instance: must never be cached.
@interface KTMoody : NSObject
@property (nonatomic) BOOL agrees;
@end
@implementation KTMoody
- (BOOL)conformsToProtocol:(Protocol *)protocol {
    return self.agrees;
}
@end

KAMO_TEST(ConformsToProtocolMatchesTheRuntime) {
    NSArray *objects = @[ [KTMarked new], [KTMarkedChild new], [KTPlain new], @"string", @42, @[], @{},
                          [NSMutableString string], [NSNull null], [KTMarked class] ];
    Protocol *protocols[] = { @protocol(KTMarker), @protocol(KTOtherMarker), @protocol(NSCopying),
                              @protocol(NSFastEnumeration), @protocol(KamoRenderable), @protocol(NSObject) };
    for (int round = 0; round < 3; round++) {
        for (id object in objects) {
            for (size_t i = 0; i < sizeof protocols / sizeof protocols[0]; i++) {
                BOOL expected = [object conformsToProtocol:protocols[i]];
                if (KamoConformsToProtocol(object, protocols[i]) != expected) {
                    KTFail(@"%@ / %s: expected %d", [object class], protocol_getName(protocols[i]), expected);
                }
            }
        }
    }
    KTAssertTrue(KamoConformsToProtocol([KTMarkedChild new], @protocol(KTMarker)));
    KTAssertFalse(KamoConformsToProtocol([KTPlain new], @protocol(KTMarker)));
    KTAssertFalse(KamoConformsToProtocol(nil, @protocol(KTMarker)));
}

KAMO_TEST(ConformsToProtocolAsksClassesThatOverrideIt) {
    KTMoody *yes = [KTMoody new], *no = [KTMoody new];
    yes.agrees = YES;
    for (int i = 0; i < 3; i++) {
        KTAssertTrue(KamoConformsToProtocol(yes, @protocol(KTMarker)));
        KTAssertFalse(KamoConformsToProtocol(no, @protocol(KTMarker)));
    }
}

KAMO_TEST(ConformsToProtocolWithManyClassesAndThreads) {
    // More classes than the cache has room for, half of them conforming,
    // queried from many threads at once.
    enum { count = 6000 };
    NSMutableArray *instances = [NSMutableArray arrayWithCapacity:count];
    for (int i = 0; i < count; i++) {
        char name[64];
        snprintf(name, sizeof name, "KTDynamicClass%d_%d", i, (int)getpid());
        Class cls = objc_allocateClassPair([NSObject class], name, 0);
        if (cls == Nil) {
            KTFail(@"cannot create class %s", name);
            return;
        }
        if (i % 2 == 0) class_addProtocol(cls, @protocol(KTMarker));
        objc_registerClassPair(cls);
        [instances addObject:[cls new]];
    }
    __block int failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(count * 4, dispatch_get_global_queue(0, 0), ^(size_t i) {
        id object = instances[(i * 7919) % count];
        BOOL expected = [object conformsToProtocol:@protocol(KTMarker)];
        if (KamoConformsToProtocol(object, @protocol(KTMarker)) != expected ||
            KamoConformsToProtocol(object, @protocol(KTOtherMarker))) {
            [lock lock];
            failures++;
            [lock unlock];
        }
    });
    KTAssertEqual(failures, 0);
}

static NSString *GMTimeHTTPDate(time_t t) {
    static const char *days[] = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" };
    static const char *months[] = { "Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };
    struct tm tm;
    gmtime_r(&t, &tm);
    return [NSString stringWithFormat:@"%s, %02d %s %04d %02d:%02d:%02d GMT", days[tm.tm_wday], tm.tm_mday,
            months[tm.tm_mon], tm.tm_year + 1900, tm.tm_hour, tm.tm_min, tm.tm_sec];
}

KAMO_TEST(HTTPDateMatchesGmtime) {
    // Leap years, century rules, before the epoch and far ahead.
    long long samples[] = { 0, -1, 951782400, 951868799, 4107542399LL, 253402300799LL, -2208988800LL,
                            1700000000, 1709251199, 1709251200, 2147483647LL, 2147483648LL };
    for (size_t i = 0; i < sizeof samples / sizeof samples[0]; i++) {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:(double)samples[i]];
        KTAssertEqualObjects(KamoHTTPDateString(date), GMTimeHTTPDate((time_t)samples[i]));
    }
    // A day every ~11 days over 1900-2200, plus odd seconds.
    for (long long t = -2208988800LL; t < 7258118400LL; t += 950407) {
        NSString *ours = KamoHTTPDateString([NSDate dateWithTimeIntervalSince1970:(double)t]);
        NSString *theirs = GMTimeHTTPDate((time_t)t);
        if (![ours isEqualToString:theirs]) {
            KTFail(@"%lld: %@ != %@", t, ours, theirs);
            break;
        }
    }
    KTAssertEqualObjects(KamoISO8601String([NSDate dateWithTimeIntervalSince1970:951868799.5]),
                         @"2000-02-29T23:59:59.500Z");
    KTAssertEqualObjects(KamoISO8601String([NSDate dateWithTimeIntervalSince1970:-0.75]),
                         @"1969-12-31T23:59:59.250Z");
}

static NSString *CurrentDate(int64_t now) {
    char buffer[29];
    KamoCurrentHTTPDate(now, buffer);
    return [[NSString alloc] initWithBytes:buffer length:sizeof buffer encoding:NSASCIIStringEncoding];
}

KAMO_TEST(CachedDateFollowsTheSecond) {
    int64_t t = 1735689599; // 2024-12-31 23:59:59
    KTAssertEqualObjects(CurrentDate(t), @"Tue, 31 Dec 2024 23:59:59 GMT");
    KTAssertEqualObjects(CurrentDate(t), @"Tue, 31 Dec 2024 23:59:59 GMT");
    KTAssertEqualObjects(CurrentDate(t + 1), @"Wed, 01 Jan 2025 00:00:00 GMT");
    KTAssertEqualObjects(CurrentDate(t), @"Tue, 31 Dec 2024 23:59:59 GMT");
    // Each thread has its own cache.
    __block int failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(2000, dispatch_get_global_queue(0, 0), ^(size_t i) {
        int64_t when = t + (int64_t)(i % 3);
        NSString *expected = KamoHTTPDateString([NSDate dateWithTimeIntervalSince1970:(double)when]);
        if (![CurrentDate(when) isEqualToString:expected]) {
            [lock lock];
            failures++;
            [lock unlock];
        }
    });
    KTAssertEqual(failures, 0);
}

KAMO_TEST(ResponseHeadCarriesTheCurrentDate) {
    KamoResponse *res = [KamoResponse new];
    [res text:@"x"];
    time_t before = time(NULL);
    NSString *head = [[NSString alloc] initWithData:[res serializedHeadWithContentLength:1 keepAlive:YES]
                                           encoding:NSUTF8StringEncoding];
    time_t after = time(NULL);
    BOOL found = NO;
    for (time_t t = before; t <= after; t++) {
        NSString *line = [NSString stringWithFormat:@"\r\nDate: %@\r\n", GMTimeHTTPDate(t)];
        if ([head rangeOfString:line].location != NSNotFound) found = YES;
    }
    KTAssertTrue(found);
}

KAMO_TEST(ResponseHeadStripsLineBreaksFromValues) {
    KamoResponse *res = [KamoResponse new];
    unichar odd[] = { 'a', '\r', '\n', 'I', 0x85, 'b', 0x2028, 'c', 0x2029, 'd', 0xE9, 0x0B };
    [res header:@"X-A" value:[NSString stringWithCharacters:odd length:sizeof odd / sizeof odd[0]]];
    [res header:@"Bad Name" value:@"x"];
    [res header:@"X-Empty" value:@""];
    NSString *head = [[NSString alloc] initWithData:[res serializedHeadWithContentLength:0 keepAlive:NO]
                                           encoding:NSUTF8StringEncoding];
    unichar clean[] = { 'X', '-', 'A', ':', ' ', 'a', 'I', 'b', 'c', 'd', 0xE9, 0x0B, '\r', '\n' };
    NSString *expected = [NSString stringWithCharacters:clean length:sizeof clean / sizeof clean[0]];
    KTAssertTrue([head rangeOfString:expected].location != NSNotFound);
    KTAssertTrue([head rangeOfString:@"Bad Name"].location == NSNotFound);
    KTAssertTrue([head rangeOfString:@"X-Empty: \r\n"].location != NSNotFound);
    KTAssertTrue([head hasPrefix:@"HTTP/1.1 200 OK\r\n"]);
    KTAssertTrue([head hasSuffix:@"Content-Length: 0\r\nConnection: close\r\n\r\n"]);
}

KAMO_TEST(ResponseKeepsItsRequest) {
    KamoResponse *res = [KamoResponse new];
    @autoreleasepool {
        res.request = [[KamoRequest alloc] initWithMethod:@"GET" target:@"/" headers:@{} body:nil];
    }
    KTAssertNotNil(res.request);
    KTAssertEqualObjects(res.request.path, @"/");
}

KAMO_TEST(CookieHeaderValueEncodesEverything) {
    KamoCookie *cookie = [KamoCookie cookieWithName:@"we ird(name)\u00e9" value:@"caf\u00e9 %;\"\\,ok"];
    cookie.path = [NSString stringWithFormat:@"/a;b\r\nc%cd", 1];
    cookie.domain = @"ex;ample.dev";
    cookie.maxAge = @-5;
    cookie.httpOnly = NO;
    cookie.sameSite = @"No;ne";
    KTAssertEqualObjects([cookie headerValue],
                         @"weirdname=caf%C3%A9%20%25%3B%22%5C%2Cok; Path=/abcd; Domain=example.dev; Max-Age=0; "
                         @"Expires=Thu, 01 Jan 1970 00:00:00 GMT; SameSite=None");
    KTAssertEqualObjects([KamoCookie parseCookieHeader:@"x=caf%C3%A9%20%25%3B%22%5C%2Cok"][@"x"], @"caf\u00e9 %;\"\\,ok");
}

KAMO_TEST(ResponseHeadPoweredBy) {
    KamoResponse *res = [KamoResponse new];
    NSString *head = [[NSString alloc] initWithData:[res serializedHeadWithContentLength:0 keepAlive:NO poweredBy:@"Kamo"]
                                           encoding:NSUTF8StringEncoding];
    KTAssertTrue([head rangeOfString:@"\r\nX-Powered-By: Kamo\r\n"].location != NSNotFound);
    head = [[NSString alloc] initWithData:[res serializedHeadWithContentLength:0 keepAlive:NO]
                                 encoding:NSUTF8StringEncoding];
    KTAssertTrue([head rangeOfString:@"Powered"].location == NSNotFound);
    [res header:@"X-POWERED-BY" value:@"PHP/4"];
    head = [[NSString alloc] initWithData:[res serializedHeadWithContentLength:0 keepAlive:NO poweredBy:@"Kamo"]
                                 encoding:NSUTF8StringEncoding];
    KTAssertTrue([head rangeOfString:@"X-POWERED-BY: PHP/4\r\n"].location != NSNotFound);
    KTAssertTrue([head rangeOfString:@"Kamo"].location == NSNotFound);
}

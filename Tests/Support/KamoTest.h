// A tiny test harness that works the same with Apple Foundation and GNUstep.
// XCTest is not available on Linux/GNUstep, so Kamo ships its own.
//
//   #import "KamoTest.h"
//
//   KAMO_TEST(RouterMatchesStaticPath) {
//       KamoRouter *router = [KamoRouter new];
//       KTAssertNotNil([router match:@"GET" path:@"/"]);
//       KTAssertEqualObjects(@"a", @"a");
//   }
//
// Every test executable links KamoTest.m, which provides main(). Tests run in
// definition order. Pass a substring as the first argument to filter tests.

#import <Foundation/Foundation.h>

typedef void (*KamoTestFunction)(void);

void KamoTestRegister(const char *name, const char *file, KamoTestFunction fn);
void KamoTestFail(const char *file, int line, NSString *message);

#define KAMO_TEST(name)                                                         \
    static void KamoTest_##name(void);                                          \
    __attribute__((constructor)) static void KamoTestRegister_##name(void) {    \
        KamoTestRegister(#name, __FILE__, KamoTest_##name);                     \
    }                                                                           \
    static void KamoTest_##name(void)

#define KTFail(...) KamoTestFail(__FILE__, __LINE__, [NSString stringWithFormat:__VA_ARGS__])

#define KTAssert(expr) do {                                                     \
        if (!(expr)) { KTFail(@"assertion failed: %s", #expr); }               \
    } while (0)

#define KTAssertTrue(expr) KTAssert(expr)
#define KTAssertFalse(expr) KTAssert(!(expr))

#define KTAssertNil(expr) do {                                                  \
        id _kt_v = (expr);                                                      \
        if (_kt_v != nil) { KTFail(@"expected nil: %s = %@", #expr, _kt_v); }  \
    } while (0)

#define KTAssertNotNil(expr) do {                                               \
        if ((expr) == nil) { KTFail(@"expected non-nil: %s", #expr); }         \
    } while (0)

#define KTAssertEqualObjects(a, b) do {                                         \
        id _kt_a = (a); id _kt_b = (b);                                         \
        if (!((_kt_a == nil && _kt_b == nil) || [_kt_a isEqual:_kt_b])) {       \
            KTFail(@"%s != %s\n      got: %@\n expected: %@", #a, #b, _kt_a, _kt_b); \
        }                                                                       \
    } while (0)

#define KTAssertEqual(a, b) do {                                                \
        long long _kt_a = (long long)(a); long long _kt_b = (long long)(b);     \
        if (_kt_a != _kt_b) {                                                   \
            KTFail(@"%s != %s (%lld != %lld)", #a, #b, _kt_a, _kt_b);           \
        }                                                                       \
    } while (0)

#define KTAssertContains(haystack, needle) do {                                 \
        NSString *_kt_h = (haystack); NSString *_kt_n = (needle);               \
        if (_kt_h == nil || [_kt_h rangeOfString:_kt_n].location == NSNotFound) { \
            KTFail(@"%s does not contain %@\n      got: %@", #haystack, _kt_n, _kt_h); \
        }                                                                       \
    } while (0)

#define KTAssertThrows(expr) do {                                               \
        BOOL _kt_threw = NO;                                                    \
        @try { (void)(expr); } @catch (id e) { _kt_threw = YES; }               \
        if (!_kt_threw) { KTFail(@"expected exception from: %s", #expr); }     \
    } while (0)

#define KTAssertNoThrow(expr) do {                                              \
        @try { (void)(expr); }                                                  \
        @catch (NSException *e) { KTFail(@"unexpected exception from %s: %@ %@", #expr, e.name, e.reason); } \
    } while (0)

// Directory for temporary files created by a test run (created on demand).
NSString *KamoTestTemporaryDirectory(void);

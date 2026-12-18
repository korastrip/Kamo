#import "KamoTest.h"
#import <KamoCore/KamoCore.h>

KAMO_TEST(ApplicationMainRunsBootThenCommand) {
    __block BOOL booted = NO;
    __block NSArray *received = nil;
    const char *argv[] = { "./app", "hello", "world" };
    int code = KamoApplicationMain(3, argv, ^(KamoApplication *app) {
        booted = YES;
        [app registerCommand:@"hello" summary:@"Test" handler:^int(KamoApplication *a, NSArray *args) {
            received = args;
            return 5;
        }];
    });
    KTAssertTrue(booted);
    KTAssertEqual(code, 5);
    KTAssertEqualObjects(received, (@[ @"world" ]));
}

KAMO_TEST(ApplicationMainBootExceptionReturnsOne) {
    __block BOOL commandRan = NO;
    const char *argv[] = { "./app", "hello" };
    int code = KamoApplicationMain(2, argv, ^(KamoApplication *app) {
        [app registerCommand:@"hello" summary:@"Test" handler:^int(KamoApplication *a, NSArray *args) {
            commandRan = YES;
            return 0;
        }];
        [NSException raise:@"KamoBootTestException" format:@"SESSION_DRIVER is invalid"];
    });
    KTAssertEqual(code, 1);
    KTAssertFalse(commandRan);
}

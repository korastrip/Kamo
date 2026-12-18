#import "KamoTest.h"
#import "KamoCLIArguments.h"

static NSArray<KamoCLIOption *> *Options(void) {
    return @[[KamoCLIOption flag:@"force" shortName:@"f" summary:@""],
             [KamoCLIOption flag:@"watch" summary:@""],
             [KamoCLIOption option:@"port" value:@"N" summary:@""]];
}

KAMO_TEST(ArgumentsParsePositionalFlagsAndValues) {
    NSError *error = nil;
    KamoCLIArguments *args = [KamoCLIArguments parse:@[@"post", @"--force", @"--port", @"8080", @"extra"]
                                             options:Options() error:&error];
    KTAssertNotNil(args);
    KTAssertEqualObjects(args.positional, (@[@"post", @"extra"]));
    KTAssertTrue([args flag:@"force"]);
    KTAssertFalse([args flag:@"watch"]);
    KTAssertEqualObjects([args value:@"port"], @"8080");
}

KAMO_TEST(ArgumentsAcceptEqualsFormAndShortNames) {
    KamoCLIArguments *args = [KamoCLIArguments parse:@[@"--port=4000", @"-f"] options:Options() error:NULL];
    KTAssertEqualObjects([args value:@"port"], @"4000");
    KTAssertTrue([args flag:@"force"]);
}

KAMO_TEST(ArgumentsDoubleDashEndsOptions) {
    KamoCLIArguments *args = [KamoCLIArguments parse:@[@"--watch", @"--", @"--force", @"-x"] options:Options() error:NULL];
    KTAssertTrue([args flag:@"watch"]);
    KTAssertFalse([args flag:@"force"]);
    KTAssertEqualObjects(args.positional, (@[@"--force", @"-x"]));
}

KAMO_TEST(ArgumentsSingleDashIsPositional) {
    KamoCLIArguments *args = [KamoCLIArguments parse:@[@"-"] options:Options() error:NULL];
    KTAssertEqualObjects(args.positional, (@[@"-"]));
}

KAMO_TEST(ArgumentsRejectUnknownOption) {
    NSError *error = nil;
    KTAssertNil([KamoCLIArguments parse:@[@"--frce"] options:Options() error:&error]);
    KTAssertContains(error.localizedDescription, @"Unknown option '--frce'");
    KTAssertNil([KamoCLIArguments parse:@[@"-x"] options:Options() error:&error]);
    // A long name is not accepted with a single dash, nor a short one with two.
    KTAssertNil([KamoCLIArguments parse:@[@"-force"] options:Options() error:NULL]);
    KTAssertNil([KamoCLIArguments parse:@[@"--f"] options:Options() error:NULL]);
}

KAMO_TEST(ArgumentsRejectMissingValueAndValueOnFlag) {
    NSError *error = nil;
    KTAssertNil([KamoCLIArguments parse:@[@"--port"] options:Options() error:&error]);
    KTAssertContains(error.localizedDescription, @"--port <N>");
    KTAssertNil([KamoCLIArguments parse:@[@"--force=yes"] options:Options() error:&error]);
    KTAssertContains(error.localizedDescription, @"does not take a value");
}

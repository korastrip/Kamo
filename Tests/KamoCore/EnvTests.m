#import "KamoTest.h"
#import <KamoCore/KamoCore.h>

#include <stdlib.h>

static NSString *WriteEnvFile(NSString *name, NSString *contents) {
    NSString *path = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:name];
    [contents writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return path;
}

KAMO_TEST(EnvParsesDotEnvSyntax) {
    NSString *path = WriteEnvFile(@"parse.env",
        @"# comment line\n"
        @"\n"
        @"KAMO_T_PLAIN=hello\n"
        @"  KAMO_T_SPACED  =  spaced value  \n"
        @"export KAMO_T_EXPORTED=yes\n"
        @"KAMO_T_DOUBLE=\"quoted # not a comment\\nnext\"\n"
        @"KAMO_T_SINGLE='raw \\n value'\n"
        @"KAMO_T_INLINE=value # trailing comment\n"
        @"KAMO_T_HASH=abc#def\n"
        @"KAMO_T_EMPTY=\n"
        @"KAMO_T_EQUALS=a=b=c\n"
        @"not a valid line\n"
        @"=novalue\r\n"
        @"KAMO_T_CRLF=windows\r\n");
    KamoEnv *env = [[KamoEnv alloc] initWithFile:path];
    KTAssertEqualObjects([env get:@"KAMO_T_PLAIN"], @"hello");
    KTAssertEqualObjects([env get:@"KAMO_T_SPACED"], @"spaced value");
    KTAssertEqualObjects([env get:@"KAMO_T_EXPORTED"], @"yes");
    KTAssertEqualObjects([env get:@"KAMO_T_DOUBLE"], @"quoted # not a comment\nnext");
    KTAssertEqualObjects([env get:@"KAMO_T_SINGLE"], @"raw \\n value");
    KTAssertEqualObjects([env get:@"KAMO_T_INLINE"], @"value");
    KTAssertEqualObjects([env get:@"KAMO_T_HASH"], @"abc#def");
    KTAssertEqualObjects([env get:@"KAMO_T_EMPTY"], @"");
    KTAssertEqualObjects([env get:@"KAMO_T_EQUALS"], @"a=b=c");
    KTAssertEqualObjects([env get:@"KAMO_T_CRLF"], @"windows");
    KTAssertNil([env get:@"not a valid line"]);
    KTAssertEqualObjects([env get:@"KAMO_T_EMPTY" default:@"fallback"], @"fallback");
}

KAMO_TEST(EnvCommentRightAfterTheEqualsSign) {
    NSString *path = WriteEnvFile(@"comments.env",
        @"KAMO_T_NOTE= # set me\n"
        @"KAMO_T_TABNOTE=\t# set me\n"
        @"KAMO_T_TAB=x\t# comment\n");
    KamoEnv *env = [[KamoEnv alloc] initWithFile:path];
    KTAssertEqualObjects([env get:@"KAMO_T_NOTE"], @"");
    KTAssertEqualObjects([env get:@"KAMO_T_TABNOTE"], @"");
    KTAssertEqualObjects([env get:@"KAMO_T_TAB"], @"x");
}

KAMO_TEST(EnvRealEnvironmentWins) {
    NSString *path = WriteEnvFile(@"override.env", @"KAMO_T_REAL=from-file\n");
    setenv("KAMO_T_REAL", "from-process", 1);
    KamoEnv *env = [[KamoEnv alloc] initWithFile:path];
    KTAssertEqualObjects([env get:@"KAMO_T_REAL"], @"from-process");
    unsetenv("KAMO_T_REAL");
    KTAssertEqualObjects([env get:@"KAMO_T_REAL"], @"from-file");
    [env set:@"KAMO_T_REAL" value:@"explicit"];
    KTAssertEqualObjects([env get:@"KAMO_T_REAL"], @"explicit");
    [env set:@"KAMO_T_REAL" value:nil];
    KTAssertEqualObjects([env get:@"KAMO_T_REAL"], @"from-file");
}

KAMO_TEST(EnvTypedAccessors) {
    KamoEnv *env = [[KamoEnv alloc] initWithFile:nil];
    [env set:@"KAMO_T_PORT" value:@"8080"];
    [env set:@"KAMO_T_BAD_INT" value:@"80abc"];
    [env set:@"KAMO_T_ON" value:@"On"];
    [env set:@"KAMO_T_OFF" value:@"false"];
    [env set:@"KAMO_T_JUNK" value:@"maybe"];
    KTAssertEqual([env integer:@"KAMO_T_PORT" default:1], 8080);
    KTAssertEqual([env integer:@"KAMO_T_BAD_INT" default:1], 1);
    KTAssertEqual([env integer:@"KAMO_T_MISSING" default:3], 3);
    KTAssertTrue([env boolean:@"KAMO_T_ON" default:NO]);
    KTAssertFalse([env boolean:@"KAMO_T_OFF" default:YES]);
    KTAssertTrue([env boolean:@"KAMO_T_JUNK" default:YES]);
    KTAssertThrows([env require:@"KAMO_T_MISSING"]);
    KTAssertEqualObjects([env require:@"KAMO_T_PORT"], @"8080");
}

KAMO_TEST(EnvEnvironmentName) {
    KamoEnv *env = [[KamoEnv alloc] initWithFile:nil];
    [env set:@"KAMO_ENV" value:@"Production"];
    KTAssertTrue(env.production);
    KTAssertFalse(env.development);
    [env set:@"KAMO_ENV" value:@"test"];
    KTAssertTrue(env.test);
}

KAMO_TEST(EnvLoadFileErrors) {
    KamoEnv *env = [[KamoEnv alloc] initWithFile:@"/nonexistent/.env"];
    NSError *error = nil;
    KTAssertFalse([env loadFile:@"/nonexistent/.env" error:&error]);
    KTAssertNotNil(error);
}

KAMO_TEST(LoggerRespectsLevelsAndFormat) {
    KamoLogger *logger = [KamoLogger sharedLogger];
    KamoLogLevel previous = logger.level;
    NSMutableArray *lines = [NSMutableArray array];
    NSLock *lock = [NSLock new];
    logger.outputHandler = ^(KamoLogLevel level, NSString *line) {
        [lock lock];
        [lines addObject:line];
        [lock unlock];
    };
    logger.level = KamoLogLevelWarn;
    KamoLogInfo(@"hidden %d", 1);
    KamoLogWarn(@"shown %d", 2);
    KamoLogError(@"also shown");
    KTAssertEqual(lines.count, 2);
    KTAssertContains(lines.firstObject, @"WARN  shown 2");
    KTAssertContains(lines.firstObject, @"T");
    KTAssertTrue([lines.firstObject hasSuffix:@"shown 2"]);

    logger.level = KamoLogLevelDebug;
    [lines removeAllObjects];
    dispatch_apply(200, dispatch_get_global_queue(0, 0), ^(size_t i) {
        KamoLogDebug(@"line %zu", i);
    });
    KTAssertEqual(lines.count, 200);

    logger.outputHandler = nil;
    logger.level = previous;
}

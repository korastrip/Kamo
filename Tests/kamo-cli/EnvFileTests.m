#import "KamoTest.h"
#import "KamoCLIEnvFile.h"

KAMO_TEST(EnvReadsValues) {
    NSString *env = @"# comment\nPORT=3333\nexport HOST = 127.0.0.1\nNAME=\"My App\"\nQUOTED='a # b'\nINLINE=x # note\nEMPTY=\n";
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"PORT"), @"3333");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"HOST"), @"127.0.0.1");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"NAME"), @"My App");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"QUOTED"), @"a # b");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"INLINE"), @"x");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"EMPTY"), @"");
    KTAssertNil(KamoCLIEnvValue(env, @"MISSING"));
}

KAMO_TEST(EnvSetReplacesInPlaceAndKeepsOtherLines) {
    NSString *env = @"# Settings\nAPP_KEY=\nPORT=3333\n";
    NSString *updated = KamoCLIEnvSetValue(env, @"APP_KEY", @"base64:abc=");
    KTAssertEqualObjects(updated, @"# Settings\nAPP_KEY=base64:abc=\nPORT=3333\n");
}

KAMO_TEST(EnvSetKeepsExportPrefix) {
    KTAssertEqualObjects(KamoCLIEnvSetValue(@"export APP_KEY=old\n", @"APP_KEY", @"new"), @"export APP_KEY=new\n");
}

KAMO_TEST(EnvSetAppendsMissingKey) {
    KTAssertEqualObjects(KamoCLIEnvSetValue(@"PORT=3333", @"APP_KEY", @"k"), @"PORT=3333\nAPP_KEY=k\n");
    KTAssertEqualObjects(KamoCLIEnvSetValue(@"PORT=3333\n\n\n", @"APP_KEY", @"k"), @"PORT=3333\nAPP_KEY=k\n");
    KTAssertEqualObjects(KamoCLIEnvSetValue(@"", @"APP_KEY", @"k"), @"APP_KEY=k\n");
}

KAMO_TEST(EnvSetQuotesSpecialValues) {
    NSString *updated = KamoCLIEnvSetValue(@"", @"NAME", @"My \"App\" #1");
    KTAssertEqualObjects(updated, @"NAME=\"My \\\"App\\\" #1\"\n");
    KTAssertEqualObjects(KamoCLIEnvValue(updated, @"NAME"), @"My \"App\" #1");
}

KAMO_TEST(EnvGeneratesBase64AppKeys) {
    NSError *error = nil;
    NSString *key = KamoCLIGenerateAppKey(&error);
    KTAssertNotNil(key);
    KTAssertTrue([key hasPrefix:@"base64:"]);
    NSData *bytes = [[NSData alloc] initWithBase64EncodedString:[key substringFromIndex:7] options:0];
    KTAssertEqual(bytes.length, 32);
    KTAssertFalse([key isEqualToString:KamoCLIGenerateAppKey(NULL)]);
}

KAMO_TEST(EnvHandlesCRLFTabsAndLeadingComments) {
    NSString *env = @"APP_KEY=\r\nPORT=3333\r\nTAB=x\t# note\r\nNOTE= # set me\r\nTABNOTE=\t# set me\r\n";
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"APP_KEY"), @"");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"PORT"), @"3333");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"TAB"), @"x");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"NOTE"), @"");
    KTAssertEqualObjects(KamoCLIEnvValue(env, @"TABNOTE"), @"");
    // Writing keeps the file's CRLF line endings.
    KTAssertEqualObjects(KamoCLIEnvSetValue(@"APP_KEY=\r\nPORT=3333\r\n", @"APP_KEY", @"k"),
                         @"APP_KEY=k\r\nPORT=3333\r\n");
    KTAssertEqualObjects(KamoCLIEnvSetValue(@"PORT=3333\r\n", @"APP_KEY", @"k"), @"PORT=3333\r\nAPP_KEY=k\r\n");
}

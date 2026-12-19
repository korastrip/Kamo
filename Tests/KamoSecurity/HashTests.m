#import "SecurityTestSupport.h"

static NSString *B64(NSData *data) { return [KamoCrypto base64URLEncode:data]; }

static NSData *Hex(NSString *hex) {
    NSMutableData *data = [NSMutableData data];
    for (NSUInteger i = 0; i + 1 < hex.length; i += 2) {
        unsigned int byte = 0;
        sscanf([[hex substringWithRange:NSMakeRange(i, 2)] UTF8String], "%2x", &byte);
        uint8_t b = (uint8_t)byte;
        [data appendBytes:&b length:1];
    }
    return data;
}

KAMO_TEST(HashFormatAndVerify) {
    KamoHash *hasher = KSFastHasher();
    NSString *hash = [hasher hash:@"correct horse"];
    KTAssertTrue([hash hasPrefix:@"$pbkdf2-sha256$i=1000$"]);
    KTAssertEqual([hash componentsSeparatedByString:@"$"].count, 5);
    KTAssertTrue([hasher verify:@"correct horse" againstHash:hash]);
    KTAssertFalse([hasher verify:@"correct horsE" againstHash:hash]);
    KTAssertFalse([hasher verify:@"" againstHash:hash]);
    // Salted: same password, different hash.
    KTAssertFalse([[hasher hash:@"correct horse"] isEqualToString:hash]);
}

KAMO_TEST(HashMatchesPBKDF2KnownAnswers) {
    // Published PBKDF2-HMAC-SHA256 vectors for P="password", S="salt".
    KamoHash *hasher = KSFastHasher();
    NSString *salt = B64([@"salt" dataUsingEncoding:NSUTF8StringEncoding]);
    NSString *c1 = [NSString stringWithFormat:@"$pbkdf2-sha256$i=1$%@$%@", salt,
        B64(Hex(@"120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b"))];
    NSString *c4096 = [NSString stringWithFormat:@"$pbkdf2-sha256$i=4096$%@$%@", salt,
        B64(Hex(@"c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a"))];
    KTAssertTrue([hasher verify:@"password" againstHash:c1]);
    KTAssertTrue([hasher verify:@"password" againstHash:c4096]);
    KTAssertFalse([hasher verify:@"Password" againstHash:c4096]);
}

KAMO_TEST(HashRejectsMalformedInputWithoutRaising) {
    KamoHash *hasher = KSFastHasher();
    NSString *good = [hasher hash:@"pw"];
    NSArray *bad = @[@"", @"plain", @"$pbkdf2-sha256$i=1000$abc", @"$bcrypt$i=1000$AAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAA",
                     @"$pbkdf2-sha256$i=0$AAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAA",
                     @"$pbkdf2-sha256$i=-5$AAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAA",
                     @"$pbkdf2-sha256$i=99999999999$AAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAA",
                     @"$pbkdf2-sha256$i=1000$!!!$AAAAAAAAAAAAAAAAAAAAAA",
                     @"$pbkdf2-sha256$x=1000$AAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAA",
                     [good stringByAppendingString:@"$extra"]];
    for (NSString *hash in bad) {
        KTAssertNoThrow([hasher verify:@"pw" againstHash:hash]);
        if ([hasher verify:@"pw" againstHash:hash]) KTFail(@"accepted malformed hash %@", hash);
        KTAssertTrue([hasher needsRehash:hash]);
    }
    KTAssertFalse([hasher verify:@"pw" againstHash:nil]);
    KTAssertFalse([hasher verify:(NSString *)(id)[NSNull null] againstHash:good]);
}

KAMO_TEST(HashNeedsRehashWhenCostChanges) {
    KamoHash *hasher = KSFastHasher();
    NSString *hash = [hasher hash:@"pw"];
    KTAssertFalse([hasher needsRehash:hash]);
    KamoHash *stronger = [[KamoHash alloc] initWithIterations:2000];
    KTAssertTrue([stronger needsRehash:hash]);
    // Old hashes still verify after the cost changed.
    KTAssertTrue([stronger verify:@"pw" againstHash:hash]);
}

KAMO_TEST(HashHandlesUnicodePasswords) {
    KamoHash *hasher = KSFastHasher();
    NSString *hash = [hasher hash:@"pässwörd 🔐"];
    KTAssertTrue([hasher verify:@"pässwörd 🔐" againstHash:hash]);
    KTAssertFalse([hasher verify:@"passwort 🔐" againstHash:hash]);
}

KAMO_TEST(SharedHasherDefaults) {
    KTAssertEqual(KamoHashDefaultIterations, 600000);
    KTAssertTrue([KamoHash sharedHasher] == [KamoHash sharedHasher]);
}

KAMO_TEST(HashIterationsAreClampedToWhatVerifyAccepts) {
    KamoHash *huge = [[KamoHash alloc] initWithIterations:KamoHashMaxIterations + 1];
    KTAssertEqual(huge.iterations, KamoHashMaxIterations);
    huge.iterations = 50000000;
    KTAssertEqual(huge.iterations, KamoHashMaxIterations);
    huge.iterations = 0;
    KTAssertEqual(huge.iterations, 1);
    KTAssertEqual([[KamoHash alloc] initWithIterations:0].iterations, 1);
    // The largest accepted cost still verifies (checked on a hash string, not by hashing at that cost).
    NSString *atMax = [NSString stringWithFormat:@"$pbkdf2-sha256$i=%lu$%@$%@",
                       (unsigned long)KamoHashMaxIterations, @"AAAAAAAAAAAAAAAAAAAAAA",
                       @"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"];
    huge.iterations = KamoHashMaxIterations;
    KTAssertFalse([huge needsRehash:atMax]);
}

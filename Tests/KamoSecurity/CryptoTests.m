#import "SecurityTestSupport.h"

static NSData *Hex(NSString *hex) {
    NSMutableData *data = [NSMutableData dataWithCapacity:hex.length / 2];
    for (NSUInteger i = 0; i + 1 < hex.length; i += 2) {
        unsigned int byte = 0;
        sscanf([[hex substringWithRange:NSMakeRange(i, 2)] UTF8String], "%2x", &byte);
        uint8_t b = (uint8_t)byte;
        [data appendBytes:&b length:1];
    }
    return data;
}

static NSData *Bytes(NSString *s) {
    return [s dataUsingEncoding:NSUTF8StringEncoding];
}

static NSData *Repeat(uint8_t byte, NSUInteger count) {
    NSMutableData *data = [NSMutableData dataWithLength:count];
    memset(data.mutableBytes, byte, count);
    return data;
}

KAMO_TEST(SHA256KnownAnswers) {
    KTAssertEqualObjects([KamoCrypto sha256Hex:@"abc"],
                         @"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    KTAssertEqualObjects([KamoCrypto sha256Hex:@""],
                         @"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
}

KAMO_TEST(HMACSHA256MatchesRFC4231) {
    NSData *mac1 = [KamoCrypto hmacSHA256:Bytes(@"Hi There") key:Repeat(0x0b, 20)];
    KTAssertEqualObjects([KamoCrypto hexEncode:mac1],
                         @"b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7");
    NSData *mac2 = [KamoCrypto hmacSHA256:Bytes(@"what do ya want for nothing?") key:Bytes(@"Jefe")];
    KTAssertEqualObjects([KamoCrypto hexEncode:mac2],
                         @"5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843");
}

KAMO_TEST(HKDFMatchesRFC5869) {
    NSData *okm = [KamoCrypto hkdfSHA256:Repeat(0x0b, 22)
                                    salt:Hex(@"000102030405060708090a0b0c")
                                    info:Hex(@"f0f1f2f3f4f5f6f7f8f9")
                                  length:42];
    KTAssertEqualObjects([KamoCrypto hexEncode:okm],
                         @"3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865");
}

KAMO_TEST(RandomBytesAndTokens) {
    KTAssertEqual([KamoCrypto randomBytes:32].length, 32);
    KTAssertEqual([KamoCrypto randomBytes:0].length, 0);
    NSString *a = [KamoCrypto randomToken], *b = [KamoCrypto randomToken];
    KTAssertEqual(a.length, 43);
    KTAssertFalse([a isEqualToString:b]);
    KTAssertTrue(KamoSessionIdIsValid(a));
}

KAMO_TEST(ConstantTimeCompare) {
    KTAssertTrue([KamoCrypto constantTimeEqualStrings:@"secret" to:@"secret"]);
    KTAssertFalse([KamoCrypto constantTimeEqualStrings:@"secret" to:@"secreT"]);
    KTAssertFalse([KamoCrypto constantTimeEqualStrings:@"secret" to:@"secret1"]);
    KTAssertFalse([KamoCrypto constantTimeEqualStrings:nil to:@"x"]);
    KTAssertFalse([KamoCrypto constantTimeEqualStrings:(NSString *)(id)@42 to:@"42"]);
    KTAssertTrue([KamoCrypto constantTimeEqual:[NSData data] to:[NSData data]]);
    KTAssertFalse([KamoCrypto constantTimeEqual:nil to:[NSData data]]);
}

KAMO_TEST(Base64URLRoundTripAndStrictness) {
    KTAssertEqualObjects([KamoCrypto base64URLEncode:Bytes(@"")], @"");
    KTAssertEqualObjects([KamoCrypto base64URLEncode:Bytes(@"f")], @"Zg");
    KTAssertEqualObjects([KamoCrypto base64URLEncode:Bytes(@"fo")], @"Zm8");
    KTAssertEqualObjects([KamoCrypto base64URLEncode:Bytes(@"foo")], @"Zm9v");
    KTAssertEqualObjects([KamoCrypto base64URLEncode:Hex(@"fbff")], @"-_8");
    KTAssertEqualObjects([KamoCrypto base64URLDecode:@"-_8"], Hex(@"fbff"));
    KTAssertEqualObjects([KamoCrypto base64URLDecode:@"Zg=="], Bytes(@"f"));
    KTAssertEqualObjects([KamoCrypto base64URLDecode:@""], [NSData data]);
    KTAssertNil([KamoCrypto base64URLDecode:@"+/8"]);
    KTAssertNil([KamoCrypto base64URLDecode:@"Z"]);
    KTAssertNil([KamoCrypto base64URLDecode:@"Zm9v!"]);
    KTAssertNil([KamoCrypto base64URLDecode:@"Zg==="]);
    for (int i = 0; i < 50; i++) {
        NSData *data = [KamoCrypto randomBytes:(NSUInteger)i];
        KTAssertEqualObjects([KamoCrypto base64URLDecode:[KamoCrypto base64URLEncode:data]], data);
    }
}

KAMO_TEST(AESGCMRoundTripAndTamperDetection) {
    NSData *key = [KamoCrypto randomBytes:32];
    NSData *aad = Bytes(@"context");
    NSData *plain = Bytes(@"attack at dawn");
    NSError *error = nil;
    NSData *box = [KamoCrypto encryptAES256GCM:plain key:key aad:aad error:&error];
    KTAssertNotNil(box);
    KTAssertEqual(box.length, 12 + plain.length + 16);
    KTAssertEqualObjects([KamoCrypto decryptAES256GCM:box key:key aad:aad], plain);

    // Two encryptions use different IVs.
    KTAssertFalse([[KamoCrypto encryptAES256GCM:plain key:key aad:aad error:NULL] isEqual:box]);

    for (NSUInteger i = 0; i < box.length; i++) {
        NSMutableData *tampered = [box mutableCopy];
        ((uint8_t *)tampered.mutableBytes)[i] ^= 0x01;
        if ([KamoCrypto decryptAES256GCM:tampered key:key aad:aad]) {
            KTFail(@"tampered byte %lu was accepted", (unsigned long)i);
        }
    }
    KTAssertNil([KamoCrypto decryptAES256GCM:box key:key aad:Bytes(@"other")]);
    KTAssertNil([KamoCrypto decryptAES256GCM:box key:[KamoCrypto randomBytes:32] aad:aad]);
    KTAssertNil([KamoCrypto decryptAES256GCM:[box subdataWithRange:NSMakeRange(0, 20)] key:key aad:aad]);
    KTAssertNil([KamoCrypto decryptAES256GCM:[NSData data] key:key aad:aad]);

    NSData *empty = [KamoCrypto encryptAES256GCM:[NSData data] key:key aad:nil error:NULL];
    KTAssertEqualObjects([KamoCrypto decryptAES256GCM:empty key:key aad:nil], [NSData data]);

    KTAssertNil([KamoCrypto encryptAES256GCM:plain key:[KamoCrypto randomBytes:16] aad:nil error:&error]);
    KTAssertEqual(error.code, KamoSecurityErrorInvalidKey);
}

KAMO_TEST(EncrypterAppKeyFormats) {
    NSError *error = nil;
    NSString *b64 = [@"base64:" stringByAppendingString:[[KamoCrypto randomBytes:32] base64EncodedStringWithOptions:0]];
    KTAssertNotNil([[KamoEncrypter alloc] initWithAppKey:b64 error:&error]);
    KTAssertNotNil([[KamoEncrypter alloc] initWithAppKey:@"0123456789abcdef0123456789abcdef" error:NULL]);

    KTAssertNil([[KamoEncrypter alloc] initWithAppKey:@"short" error:&error]);
    KTAssertEqual(error.code, KamoSecurityErrorInvalidKey);
    KTAssertNil([[KamoEncrypter alloc] initWithAppKey:@"base64:c2hvcnQ=" error:NULL]);
    KTAssertNil([[KamoEncrypter alloc] initWithAppKey:@"base64:not base64 at all!!!!!!!!!!!!" error:NULL]);

    // Same key -> same derived keys, so values cross instances.
    KamoEncrypter *a = [[KamoEncrypter alloc] initWithAppKey:b64 error:NULL];
    KamoEncrypter *b = [[KamoEncrypter alloc] initWithAppKey:b64 error:NULL];
    KTAssertEqualObjects([b decryptString:[a encryptString:@"hi" purpose:@"x"] purpose:@"x"], @"hi");
    KTAssertEqualObjects([b unsign:[a sign:@"hi" purpose:@"x"] purpose:@"x"], @"hi");
}

KAMO_TEST(EncrypterEncryptsWithPurpose) {
    KamoEncrypter *enc = [KamoEncrypter ephemeralEncrypter];
    NSString *token = [enc encryptString:@"héllo wörld" purpose:@"reset"];
    KTAssertTrue([token hasPrefix:@"v1."]);
    KTAssertEqualObjects([enc decryptString:token purpose:@"reset"], @"héllo wörld");
    KTAssertNil([enc decryptString:token purpose:@"other"]);
    KTAssertNil([enc decryptString:token purpose:nil]);
    KTAssertNil([[KamoEncrypter ephemeralEncrypter] decryptString:token purpose:@"reset"]);
    KTAssertNil([enc decryptString:@"v1.!!!" purpose:@"reset"]);
    KTAssertNil([enc decryptString:@"garbage" purpose:@"reset"]);
    KTAssertNil([enc decryptString:[token stringByAppendingString:@"A"] purpose:@"reset"]);
}

KAMO_TEST(EncrypterSignsWithPurpose) {
    KamoEncrypter *enc = [KamoEncrypter ephemeralEncrypter];
    NSString *signed_ = [enc sign:@"user:42" purpose:@"unsubscribe"];
    KTAssertEqualObjects([enc unsign:signed_ purpose:@"unsubscribe"], @"user:42");
    KTAssertNil([enc unsign:signed_ purpose:@"other"]);

    // Swap the value but keep the signature.
    NSRange dot = [signed_ rangeOfString:@"."];
    NSString *forged = [[KamoCrypto base64URLEncode:Bytes(@"user:1")]
                        stringByAppendingString:[signed_ substringFromIndex:dot.location]];
    KTAssertNil([enc unsign:forged purpose:@"unsubscribe"]);
    KTAssertNil([enc unsign:@"" purpose:@"unsubscribe"]);
    KTAssertNil([enc unsign:@"." purpose:@"unsubscribe"]);
    KTAssertNil([enc unsign:@"abc" purpose:@"unsubscribe"]);
    KTAssertNil([enc unsign:[signed_ stringByAppendingString:@"x"] purpose:@"unsubscribe"]);
    KTAssertEqualObjects([enc unsign:[enc sign:@"" purpose:nil] purpose:nil], @"");
}

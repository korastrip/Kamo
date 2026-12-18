#import "KamoViewTestSupport.h"

static void Rewrite(NSString *directory, NSString *name, NSString *source, NSTimeInterval ageOffset) {
    KVWriteViews(directory, @{name: source});
    NSString *path = [[directory stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"kamo"];
    NSDate *date = [NSDate dateWithTimeIntervalSinceNow:ageOffset];
    [[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate: date} ofItemAtPath:path error:NULL];
}

KAMO_TEST(CacheKeepsCompiledTemplates) {
    NSString *directory = KVMakeViewsDirectory();
    Rewrite(directory, @"page", @"v1", -100);
    KamoViewEngine *engine = [[KamoViewEngine alloc] initWithViewsPath:directory];
    KTAssertTrue(engine.cacheEnabled);
    KTAssertEqualObjects(KVRenderView(engine, @"page", nil), @"v1");

    Rewrite(directory, @"page", @"v2 changed", 0);
    KTAssertEqualObjects(KVRenderView(engine, @"page", nil), @"v1");
    [engine clearCache];
    KTAssertEqualObjects(KVRenderView(engine, @"page", nil), @"v2 changed");
}

KAMO_TEST(ReloadsChangedFilesWhenCacheIsOff) {
    NSString *directory = KVMakeViewsDirectory();
    Rewrite(directory, @"page", @"v1 {{ x }}", -100);
    Rewrite(directory, @"partial", @"p1", -100);
    KamoViewEngine *engine = [[KamoViewEngine alloc] initWithViewsPath:directory];
    engine.cacheEnabled = NO;
    KTAssertEqualObjects(KVRenderView(engine, @"page", @{@"x": @1}), @"v1 1");

    // Same size, different modification time.
    Rewrite(directory, @"page", @"v2 {{ x }}", -50);
    KTAssertEqualObjects(KVRenderView(engine, @"page", @{@"x": @1}), @"v2 1");

    // Includes reload too.
    Rewrite(directory, @"page", @"@include('partial')", -40);
    KTAssertEqualObjects(KVRenderView(engine, @"page", nil), @"p1");
    Rewrite(directory, @"partial", @"p2", -30);
    KTAssertEqualObjects(KVRenderView(engine, @"page", nil), @"p2");

    // A broken edit reports the error, fixing it recovers.
    Rewrite(directory, @"partial", @"{{ broken", -20);
    NSError *error = nil;
    KTAssertNil([engine renderView:@"page" withData:nil error:&error]);
    KTAssertEqual(error.code, KamoViewErrorSyntax);
    Rewrite(directory, @"partial", @"fixed", -10);
    KTAssertEqualObjects(KVRenderView(engine, @"page", nil), @"fixed");

    // Deleted files are reported as missing.
    [[NSFileManager defaultManager] removeItemAtPath:[directory stringByAppendingPathComponent:@"partial.kamo"] error:NULL];
    error = nil;
    KTAssertNil([engine renderView:@"page" withData:nil error:&error]);
    KTAssertEqual(error.code, KamoViewErrorNotFound);
}

KAMO_TEST(CompileViewChecksSyntax) {
    KamoViewEngine *engine = KVEngineWithViews(@{@"good": @"@if(x)ok@end", @"bad": @"\n@if(x)"});
    NSError *error = nil;
    KTAssertTrue([engine compileView:@"good" error:&error]);
    KTAssertFalse([engine compileView:@"bad" error:&error]);
    KTAssertEqualObjects(error.domain, KamoViewErrorDomain);
    KTAssertEqual(error.code, KamoViewErrorSyntax);
    KTAssertEqualObjects(error.userInfo[KamoViewErrorFileKey], @"bad.kamo");
    KTAssertEqualObjects(error.userInfo[KamoViewErrorLineKey], @2);
    KTAssertFalse([engine compileView:@"missing" error:&error]);
    KTAssertEqual(error.code, KamoViewErrorNotFound);
    KTAssertContains(error.localizedDescription, @"missing.kamo: view 'missing' not found");
}

KAMO_TEST(CustomFileExtension) {
    NSString *directory = KVMakeViewsDirectory();
    [@"html {{ 1 }}" writeToFile:[directory stringByAppendingPathComponent:@"page.html"]
                      atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    KamoViewEngine *engine = [[KamoViewEngine alloc] initWithViewsPath:directory];
    engine.fileExtension = @"html";
    KTAssertEqualObjects(KVRenderView(engine, @"page", nil), @"html 1");
}

KAMO_TEST(InvalidUTF8IsReported) {
    NSString *directory = KVMakeViewsDirectory();
    const unsigned char bytes[] = {0xff, 0xfe, 0x41};
    [[NSData dataWithBytes:bytes length:sizeof bytes] writeToFile:[directory stringByAppendingPathComponent:@"bin.kamo"]
                                                       atomically:NO];
    KamoViewEngine *engine = [[KamoViewEngine alloc] initWithViewsPath:directory];
    NSError *error = nil;
    KTAssertNil([engine renderView:@"bin" withData:nil error:&error]);
    KTAssertContains(error.localizedDescription, @"not valid UTF-8");
}

static void RenderConcurrently(KamoViewEngine *engine, NSUInteger iterations) {
    __block NSUInteger failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(iterations, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t i) {
        @autoreleasepool {
            NSMutableArray *items = [NSMutableArray array];
            for (size_t k = 0; k < i % 7; k++) [items addObject:@(k)];
            NSError *error = nil;
            NSString *out = [engine renderView:@"page" withData:@{@"n": @(i), @"items": items} error:&error];
            NSMutableString *expected = [NSMutableString stringWithFormat:@"<html><h1>%zu</h1>", i];
            for (NSNumber *item in items) [expected appendFormat:@"<i>%@</i>", item];
            [expected appendString:@"</html>"];
            if (![out isEqualToString:expected]) {
                [lock lock];
                if (failures++ == 0) NSLog(@"concurrent render mismatch: %@ (%@)", out, error);
                [lock unlock];
            }
        }
    });
    KTAssertEqual(failures, 0);
}

KAMO_TEST(RendersConcurrently) {
    NSDictionary *views = @{
        @"layout": @"<html>@yield('body')</html>",
        @"item": @"<i>{{ item }}</i>",
        @"page": @"@layout('layout')\n@section('body')<h1>{{ n }}</h1>@each(item in items)@include('item')@end@end\n",
    };
    KamoViewEngine *cached = KVEngineWithViews(views);
    RenderConcurrently(cached, 400);

    KamoViewEngine *reloading = KVEngineWithViews(views);
    reloading.cacheEnabled = NO;
    RenderConcurrently(reloading, 400);

    // Helpers and globals registered while other threads render.
    KamoViewEngine *engine = KVEngineWithViews(@{@"page": @"{{ h() }}{{ g }}"});
    [engine registerHelper:@"h" block:^id(NSArray *args, KamoViewHelperContext *ctx) { return @"h"; }];
    __block NSUInteger failures = 0;
    NSLock *lock = [NSLock new];
    dispatch_apply(200, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t i) {
        if (i % 10 == 0) {
            [engine setGlobal:@(i) forKey:[NSString stringWithFormat:@"k%zu", i]];
            [engine registerHelper:[NSString stringWithFormat:@"h%zu", i]
                             block:^id(NSArray *args, KamoViewHelperContext *ctx) { return nil; }];
        }
        NSString *out = [engine renderView:@"page" withData:@{@"g": @"!"} error:NULL];
        if (![out isEqualToString:@"h!"]) {
            [lock lock];
            failures++;
            [lock unlock];
        }
    });
    KTAssertEqual(failures, 0);
}

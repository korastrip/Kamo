#import "KamoViewTestSupport.h"

NSString *KVMakeViewsDirectory(void) {
    static int counter = 0;
    NSString *name = [NSString stringWithFormat:@"views-%d", ++counter];
    NSString *directory = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:directory
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:NULL];
    return directory;
}

void KVWriteViews(NSString *directory, NSDictionary<NSString *, NSString *> *files) {
    for (NSString *name in files) {
        NSString *path = [[directory stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"kamo"];
        [[NSFileManager defaultManager] createDirectoryAtPath:path.stringByDeletingLastPathComponent
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:NULL];
        [files[name] writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    }
}

KamoViewEngine *KVEngineWithViews(NSDictionary<NSString *, NSString *> *files) {
    NSString *directory = KVMakeViewsDirectory();
    KVWriteViews(directory, files);
    return [[KamoViewEngine alloc] initWithViewsPath:directory];
}

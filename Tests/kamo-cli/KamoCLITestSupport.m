#import "KamoCLITestSupport.h"
#import "KamoTest.h"

@implementation KamoCLITestRun

+ (instancetype)runIn:(NSString *)directory {
    KamoCLITestRun *run = [self new];
    run->_output = [NSMutableString string];
    run->_errors = [NSMutableString string];
    run->_context = [KamoCLIContext new];
    run->_context.workingDirectory = directory;
    run->_context.colors = NO;
    run->_context.now = KamoCLITestDate();
    NSMutableString *output = run->_output, *errors = run->_errors;
    run->_context.standardOutput = ^(NSString *text) { [output appendString:text]; };
    run->_context.standardError = ^(NSString *text) { [errors appendString:text]; };
    return run;
}

- (int)kamo:(NSArray<NSString *> *)arguments {
    return KamoCLIMain(arguments, self.context);
}

- (void)type:(NSString *)input {
    self.context.interactive = YES;
    self.context.terminal.keyReader = KamoCLITestKeys(input);
}

@end

NSString *KamoCLITestDirectory(NSString *name) {
    NSString *path = [KamoTestTemporaryDirectory() stringByAppendingPathComponent:name];
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:path error:NULL];
    [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:NULL];
    return path;
}

NSString *KamoCLITestRead(NSString *root, NSString *relative) {
    return [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:relative]
                                     encoding:NSUTF8StringEncoding
                                        error:NULL];
}

KamoTerminal *KamoCLITestTerminal(NSMutableString *output, NSMutableString *errors) {
    return [KamoTerminal terminalWithOutput:^(NSString *text) { [output appendString:text]; }
                                      error:^(NSString *text) { [errors appendString:text]; }];
}

KamoKey *(^KamoCLITestKeys(NSString *input))(void) {
    NSArray<KamoKey *> *keys = [KamoKey keysFromString:input];
    __block NSUInteger next = 0;
    return ^KamoKey *{
        return next < keys.count ? keys[next++] : [KamoKey key:KamoKeyCancel];
    };
}

NSDate *KamoCLITestDate(void) {
    return [NSDate dateWithTimeIntervalSince1970:1797595200]; // 2026-12-18T12:00:00Z
}

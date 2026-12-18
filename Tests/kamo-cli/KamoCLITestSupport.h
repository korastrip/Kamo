#import <Foundation/Foundation.h>
#import "KamoCLI.h"

/// A context rooted in `directory` that records output instead of printing it.
@interface KamoCLITestRun : NSObject
@property (nonatomic, strong, readonly) KamoCLIContext *context;
@property (nonatomic, strong, readonly) NSMutableString *output;
@property (nonatomic, strong, readonly) NSMutableString *errors;
+ (instancetype)runIn:(NSString *)directory;
/// Runs `kamo <arguments>` and returns the exit code.
- (int)kamo:(NSArray<NSString *> *)arguments;
@end

/// A fresh, empty directory under the test temporary directory.
NSString *KamoCLITestDirectory(NSString *name);
/// Contents of `relative` under `root`, or nil.
NSString *KamoCLITestRead(NSString *root, NSString *relative);
/// A fixed date: 2026-12-18 12:00:00 UTC.
NSDate *KamoCLITestDate(void);

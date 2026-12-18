#import <Foundation/Foundation.h>
#import "KamoCLI.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
        arguments = [arguments subarrayWithRange:NSMakeRange(1, arguments.count - 1)];
        return KamoCLIMain(arguments, [KamoCLIContext processContext]);
    }
}

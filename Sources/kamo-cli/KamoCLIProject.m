#import "KamoCLIProject.h"

@implementation KamoCLIFile

+ (instancetype)fileWithPath:(NSString *)path contents:(NSString *)contents {
    KamoCLIFile *file = [self new];
    file->_path = [path copy];
    file->_contents = [contents copy];
    return file;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoCLIFile %@>", self.path];
}

@end

static BOOL IsProjectRoot(NSString *directory) {
    NSFileManager *fm = [NSFileManager defaultManager];
    return [fm fileExistsAtPath:[directory stringByAppendingPathComponent:@"CMakeLists.txt"]]
        && [fm fileExistsAtPath:[directory stringByAppendingPathComponent:@"start/routes.m"]];
}

NSString *KamoCLIFindProjectRoot(NSString *directory) {
    NSString *current = directory.stringByStandardizingPath;
    while (current.length) {
        if (IsProjectRoot(current)) return current;
        NSString *parent = current.stringByDeletingLastPathComponent;
        if ([parent isEqualToString:current]) break;
        current = parent;
    }
    return nil;
}

NSString *KamoCLIRequireProjectRoot(KamoCLIContext *context) {
    NSString *root = KamoCLIFindProjectRoot(context.workingDirectory);
    if (!root) {
        [context.terminal error:[NSString stringWithFormat:
            @"Not inside a Kamo application (no CMakeLists.txt + start/routes.m in %@ or its parents).\n"
            @"Create one with `kamo new <name>`, or cd into an existing one.", context.workingDirectory]];
    }
    return root;
}

NSString *KamoCLIProjectName(NSString *root) {
    NSString *cmake = [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@"CMakeLists.txt"]
                                                encoding:NSUTF8StringEncoding
                                                   error:NULL];
    if (cmake) {
        NSRegularExpression *regex =
            [NSRegularExpression regularExpressionWithPattern:@"^\\s*project\\s*\\(\\s*\"?([A-Za-z0-9_.+-]+)"
                                                      options:NSRegularExpressionCaseInsensitive | NSRegularExpressionAnchorsMatchLines
                                                        error:NULL];
        NSTextCheckingResult *match = [regex firstMatchInString:cmake options:0 range:NSMakeRange(0, cmake.length)];
        if (match) return [cmake substringWithRange:[match rangeAtIndex:1]];
    }
    return root.lastPathComponent;
}

BOOL KamoCLIWriteFiles(NSArray<KamoCLIFile *> *files, NSString *root, BOOL force, KamoCLIContext *context) {
    return KamoCLIWriteFilesListing(files, root, force, context, YES);
}

BOOL KamoCLIWriteFilesListing(NSArray<KamoCLIFile *> *files, NSString *root, BOOL force, KamoCLIContext *context, BOOL list) {
    NSFileManager *fm = [NSFileManager defaultManager];

    NSMutableArray<NSString *> *conflicts = [NSMutableArray array];
    for (KamoCLIFile *file in files) {
        if ([fm fileExistsAtPath:[root stringByAppendingPathComponent:file.path]]) {
            [conflicts addObject:file.path];
        }
    }
    if (conflicts.count && !force) {
        for (NSString *path in conflicts) [context printStatus:@"exists" path:path];
        [context.terminal error:[NSString stringWithFormat:@"Nothing was written: %@ already exist%@. Use --force to overwrite.",
            conflicts.count == 1 ? conflicts[0] : [NSString stringWithFormat:@"%lu files", (unsigned long)conflicts.count],
            conflicts.count == 1 ? @"s" : @""]];
        return NO;
    }

    for (KamoCLIFile *file in files) {
        NSString *path = [root stringByAppendingPathComponent:file.path];
        BOOL existed = [conflicts containsObject:file.path];
        NSError *error = nil;
        if (![fm createDirectoryAtPath:path.stringByDeletingLastPathComponent
           withIntermediateDirectories:YES
                            attributes:nil
                                 error:&error]
            || ![file.contents writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
            [context.terminal action:@"create" path:file.path result:KamoTaskFailed reason:error.localizedDescription];
            return NO;
        }
        if (list) [context printStatus:existed ? @"overwrite" : @"create" path:file.path];
    }
    return YES;
}

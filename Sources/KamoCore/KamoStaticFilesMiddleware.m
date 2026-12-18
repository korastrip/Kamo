#import "KamoStaticFilesMiddleware.h"
#import "KamoApplication.h"
#import <KamoHTTP/KamoHTTPUtilities.h>

#include <limits.h>
#include <stdlib.h>
#include <sys/stat.h>

static NSString *KamoRealPath(NSString *path) {
    char resolved[PATH_MAX];
    if (realpath(path.fileSystemRepresentation, resolved) == NULL) return nil;
    return [[NSFileManager defaultManager] stringWithFileSystemRepresentation:resolved length:strlen(resolved)];
}

@implementation KamoStaticFilesMiddleware {
    NSString *_directory;
    __weak KamoApplication *_app;
}

// Declared NS_UNAVAILABLE; GNUstep's clang still wants a definition.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
- (instancetype)init {
    [NSException raise:NSInternalInconsistencyException format:@"Use the designated initializer of %@", [self class]];
    return nil;
}
#pragma clang diagnostic pop

- (instancetype)initWithDirectory:(NSString *)directory {
    if ((self = [super init])) {
        _directory = [directory copy];
        _cacheControl = @"public, max-age=0, must-revalidate";
        _serveIndexFiles = YES;
    }
    return self;
}

+ (instancetype)middlewareForApplication:(KamoApplication *)app {
    KamoStaticFilesMiddleware *middleware = [[self alloc] initWithDirectory:@"public"];
    middleware->_app = app;
    return middleware;
}

- (NSString *)directory {
    KamoApplication *app = _app;
    if (app) return [app.rootPath stringByAppendingPathComponent:@"public"];
    return _directory;
}

/// Absolute path of the file to serve, or nil to fall through.
- (NSString *)filePathForRequestPath:(NSString *)requestPath {
    if ([requestPath rangeOfString:@"\0"].location != NSNotFound ||
        [requestPath rangeOfString:@"\\"].location != NSNotFound) {
        return nil;
    }
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *part in [requestPath componentsSeparatedByString:@"/"]) {
        if (part.length == 0) continue;
        if ([part isEqualToString:@".."] || [part isEqualToString:@"."]) return nil;
        if ([part hasPrefix:@"."] && ![part isEqualToString:@".well-known"]) return nil;
        [parts addObject:part];
    }

    // Most requests are not for a file: one stat() of the unresolved path
    // (same file as below, since ".." was rejected) sends them on cheaply,
    // before realpath() walks every component of the root.
    NSString *directory = self.directory;
    NSString *unresolved = parts.count ? [directory stringByAppendingPathComponent:[parts componentsJoinedByString:@"/"]]
                                       : directory;
    struct stat st;
    if (stat(unresolved.fileSystemRepresentation, &st) != 0) return nil;

    NSString *root = KamoRealPath(directory);
    if (root == nil) return nil;
    NSString *candidate = parts.count ? [root stringByAppendingPathComponent:[parts componentsJoinedByString:@"/"]] : root;

    BOOL isDirectory = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:candidate isDirectory:&isDirectory]) return nil;
    if (isDirectory) {
        if (!_serveIndexFiles) return nil;
        candidate = [candidate stringByAppendingPathComponent:@"index.html"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:candidate isDirectory:&isDirectory] || isDirectory) {
            return nil;
        }
    }

    // Symlinks may point anywhere: the resolved file must stay inside the root.
    NSString *resolved = KamoRealPath(candidate);
    NSString *rootPrefix = [root hasSuffix:@"/"] ? root : [root stringByAppendingString:@"/"];
    if (resolved == nil || ![resolved hasPrefix:rootPrefix]) return nil;
    return resolved;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoRequest *request = ctx.request;
    if (!([request.method isEqualToString:@"GET"] || [request.method isEqualToString:@"HEAD"])) {
        next();
        return;
    }
    NSString *path = [self filePathForRequestPath:request.path];
    NSDictionary *attributes = path ? [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL] : nil;
    if (attributes == nil || ![attributes.fileType isEqualToString:NSFileTypeRegular]) {
        next();
        return;
    }

    KamoResponse *response = ctx.response;
    NSDate *modified = attributes.fileModificationDate;
    NSString *etag = [NSString stringWithFormat:@"W/\"%llx-%llx\"", attributes.fileSize,
                                                (unsigned long long)modified.timeIntervalSince1970];
    if (_cacheControl.length) [response header:@"Cache-Control" value:_cacheControl];
    [response header:@"ETag" value:etag];
    if (modified) [response header:@"Last-Modified" value:KamoHTTPDateString(modified)];

    NSString *ifNoneMatch = [request header:@"if-none-match"];
    if (ifNoneMatch.length) {
        for (NSString *tag in [ifNoneMatch componentsSeparatedByString:@","]) {
            NSString *trimmed = [tag stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            if ([trimmed isEqualToString:etag] || [trimmed isEqualToString:@"*"]) {
                [response status:304];
                response.body = [NSData data];
                return;
            }
        }
    }

    [response header:@"Content-Type" value:KamoMIMETypeForPath(path)];
    [response file:path];
}

@end

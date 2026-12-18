#import <Foundation/Foundation.h>
#import <KamoCore/KamoMiddleware.h>

NS_ASSUME_NONNULL_BEGIN

@class KamoApplication;

/// Serves files from a directory for GET and HEAD requests, before routing.
/// When no file matches, the request falls through to the next middleware.
///
///   - "/css/app.css" -> <directory>/css/app.css, Content-Type from the extension
///   - directories serve their index.html
///   - ".." segments, dotfiles (except .well-known) and symlinks leading
///     outside the directory are never served
///   - ETag + Last-Modified, 304 on If-None-Match
///
///     [app use:[KamoStaticFilesMiddleware middlewareForApplication:app]];
@interface KamoStaticFilesMiddleware : NSObject <KamoMiddleware>

- (instancetype)initWithDirectory:(NSString *)directory NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// Serves <app.rootPath>/public, resolved per request so rootPath may be
/// changed after the middleware is registered.
+ (instancetype)middlewareForApplication:(KamoApplication *)app;

/// The directory served (for the application variant: the current public dir).
@property (nonatomic, copy, readonly) NSString *directory;
/// Cache-Control for served files. Default "public, max-age=0, must-revalidate"
/// (browsers revalidate with the ETag). Use a long max-age for fingerprinted assets.
@property (nonatomic, copy, nullable) NSString *cacheControl;
/// Serve index.html for directory paths. Default YES.
@property (nonatomic) BOOL serveIndexFiles;

@end

NS_ASSUME_NONNULL_END

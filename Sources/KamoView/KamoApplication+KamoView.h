#import <Foundation/Foundation.h>
#import <KamoCore/KamoCore.h>
#import <KamoView/KamoViewEngine.h>

NS_ASSUME_NONNULL_BEGIN

@interface KamoApplication (KamoView)

/// Creates a view engine on <rootPath>/resources/views and installs it as
/// app.viewRenderer. Caching is on unless app.debug (then changed files are
/// recompiled on the next render). The `route()` helper uses app.router.
- (KamoViewEngine *)useViews;

/// Same with a custom directory; relative paths are resolved against rootPath.
- (KamoViewEngine *)useViewsAtPath:(NSString *)path;

/// app.viewRenderer when it is a KamoViewEngine, else nil.
@property (nonatomic, readonly, nullable) KamoViewEngine *viewEngine;

@end

/// Static libraries drop object files that only contain a category unless the
/// app links with -ObjC. Every file importing this header references the
/// category's object file so that -useViews is always available.
void KamoViewLinkApplicationCategory(void);
__attribute__((used)) static void (*const KamoViewApplicationCategoryAnchor)(void) = KamoViewLinkApplicationCategory;

NS_ASSUME_NONNULL_END

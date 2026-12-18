#import "KamoApplication+KamoView.h"
#import "KamoViewInternal.h"

void KamoViewLinkApplicationCategory(void) {
}

@implementation KamoApplication (KamoView)

- (KamoViewEngine *)useViews {
    return [self useViewsAtPath:@"resources/views"];
}

- (KamoViewEngine *)useViewsAtPath:(NSString *)path {
    NSString *fullPath = path.isAbsolutePath ? path : [self.rootPath stringByAppendingPathComponent:path];
    KamoViewEngine *engine = [[KamoViewEngine alloc] initWithViewsPath:fullPath];
    engine.cacheEnabled = !self.debug;
    engine.router = self.router;
    self.viewRenderer = engine;
    return engine;
}

- (KamoViewEngine *)viewEngine {
    id renderer = self.viewRenderer;
    return [renderer isKindOfClass:[KamoViewEngine class]] ? renderer : nil;
}

@end

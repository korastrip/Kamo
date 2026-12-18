#import "KamoContext.h"
#import "KamoApplication.h"
#import "KamoHTTPException.h"

/// The result of -[KamoContext view:with:]: an already rendered page.
@interface KamoRenderedView : NSObject <KamoRenderable>
@property (nonatomic, copy) NSString *html;
@end

@implementation KamoRenderedView
- (NSString *)renderHTML {
    return _html;
}
- (NSString *)description {
    return _html;
}
@end

@implementation KamoContext

// Declared NS_UNAVAILABLE; GNUstep's clang still wants a definition.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
- (instancetype)init {
    [NSException raise:NSInternalInconsistencyException format:@"Use the designated initializer of %@", [self class]];
    return nil;
}
#pragma clang diagnostic pop

- (instancetype)initWithApplication:(KamoApplication *)app
                            request:(KamoRequest *)request
                           response:(KamoResponse *)response {
    if ((self = [super init])) {
        _app = app;
        _request = request;
        _response = response;
        _params = @{};
        _locals = [NSMutableDictionary dictionary];
    }
    return self;
}

- (NSString *)param:(NSString *)name {
    return name ? _params[name] : nil;
}

- (id<KamoRenderable>)view:(NSString *)name {
    return [self view:name with:nil];
}

- (id<KamoRenderable>)view:(NSString *)name with:(NSDictionary<NSString *, id> *)data {
    KamoApplication *app = self.app;
    id<KamoViewRenderer> renderer = app.viewRenderer;
    if (renderer == nil) {
        @throw [KamoHTTPException exceptionWithStatus:500
                                              message:[NSString stringWithFormat:@"Cannot render view \"%@\": no view renderer is configured (app.viewRenderer)", name]];
    }

    NSMutableDictionary *merged = [NSMutableDictionary dictionary];
    if (app.viewGlobals) [merged addEntriesFromDictionary:app.viewGlobals];
    [merged addEntriesFromDictionary:_locals];
    if (data) [merged addEntriesFromDictionary:data];

    NSError *error = nil;
    NSString *html = [renderer renderView:name withData:merged error:&error];
    if (html == nil) {
        NSString *reason = error.localizedDescription ?: @"unknown error";
        @throw [KamoHTTPException exceptionWithStatus:500
                                              message:[NSString stringWithFormat:@"Cannot render view \"%@\": %@", name, reason]];
    }
    KamoRenderedView *view = [KamoRenderedView new];
    view.html = html;
    return view;
}

- (KamoRouter *)requireRouter {
    KamoRouter *router = self.app.router;
    if (router == nil) {
        [NSException raise:NSInternalInconsistencyException format:@"KamoContext has no application to resolve routes"];
    }
    return router;
}

- (NSString *)urlFor:(NSString *)routeName params:(NSDictionary<NSString *, id> *)params {
    return [[self requireRouter] urlFor:routeName params:params];
}

- (void)redirectToRoute:(NSString *)routeName params:(NSDictionary<NSString *, id> *)params {
    [_response redirect:[self urlFor:routeName params:params]];
}

@end

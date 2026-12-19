#import "KamoRouter.h"
#import <KamoHTTP/KamoHTTPUtilities.h>

typedef NS_ENUM(NSInteger, KamoSegmentKind) {
    // Order matters: lower kinds win when several routes match a path.
    KamoSegmentStatic = 0,
    KamoSegmentParam,
    KamoSegmentOptionalParam,
    KamoSegmentWildcard,
};

@interface KamoRouteSegment : NSObject
@property (nonatomic) KamoSegmentKind kind;
/// Literal text for static segments, parameter name otherwise ("*" for wildcards).
@property (nonatomic, copy) NSString *value;
@end

@implementation KamoRouteSegment
@end

static NSArray<NSString *> *KamoAllMethods(void) {
    return @[ @"GET", @"POST", @"PUT", @"PATCH", @"DELETE", @"OPTIONS" ];
}

/// Splits a path into non-empty segments: "/a//b/" -> ["a", "b"].
static NSArray<NSString *> *KamoPathSegments(NSString *path) {
    NSMutableArray *segments = [NSMutableArray array];
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if (part.length > 0) [segments addObject:part];
    }
    return segments;
}

/// Splits a percent-encoded path, then decodes each segment: an encoded
/// slash stays inside its segment.
static NSArray<NSString *> *KamoDecodedPathSegments(NSString *rawPath) {
    NSMutableArray *segments = [NSMutableArray array];
    for (NSString *part in KamoPathSegments(rawPath ?: @"/")) {
        [segments addObject:KamoPercentDecode(part, NO)];
    }
    return segments;
}

static NSString *KamoNormalizePattern(NSString *pattern) {
    NSArray *segments = KamoPathSegments(pattern ?: @"");
    return [@"/" stringByAppendingString:[segments componentsJoinedByString:@"/"]];
}

static NSString *KamoJoinPaths(NSString *prefix, NSString *path) {
    return KamoNormalizePattern([NSString stringWithFormat:@"%@/%@", prefix, path]);
}

static NSString *KamoParamString(id value) {
    if (value == nil || value == [NSNull null]) return @"";
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value respondsToSelector:@selector(stringValue)]) return [value stringValue];
    return [value description];
}

#pragma mark - Private interfaces

@interface KamoRouter ()
@property (nonatomic, readonly) NSArray *currentGroups;
/// Runs `change` under the router lock and discards the compiled table, so a
/// request rebuilding it never reads a route halfway through a change.
- (void)changeRoutes:(NS_NOESCAPE void (^)(void))change;
- (void)removeRoute:(KamoRoute *)route;
@end

// Routes and groups are configured at boot, but requests may already be
// matching (and rebuilding the compiled table) on other threads: every
// property a rebuild or a request reads is atomic and replaced, never mutated.
@interface KamoRouteGroup ()
@property (nonatomic, weak) KamoRouter *router;
@property (atomic, copy) NSString *pathPrefix;
@property (atomic, copy) NSString *namePrefix;
@property (atomic, copy) NSArray *groupMiddleware;
@end

@interface KamoRoute ()
@property (nonatomic, weak) KamoRouter *router;
@property (nonatomic, copy) NSString *basePattern;
@property (atomic, copy) NSString *baseName;
@property (nonatomic, copy) NSArray<KamoRouteGroup *> *groups;
@property (atomic, copy) NSArray *ownMiddleware;
@property (atomic, copy) NSDictionary<NSString *, NSRegularExpression *> *constraints;
- (instancetype)initWithMethods:(NSArray<NSString *> *)methods
                        pattern:(NSString *)pattern
                         action:(nullable NSString *)action
                        handler:(nullable KamoHandler)handler;
- (NSArray<KamoRouteSegment *> *)compiledSegments;
@end

/// A route as compiled into one router snapshot: immutable, so requests match
/// against it without locks while routes keep changing.
@interface KamoCompiledRoute : NSObject
@property (nonatomic, strong) KamoRoute *route;
@property (nonatomic, copy) NSArray<KamoRouteSegment *> *segments;
@property (nonatomic, copy) NSDictionary<NSString *, NSRegularExpression *> *constraints;
@end

@interface KamoRouteMatch ()
- (instancetype)initWithRoute:(KamoRoute *)route params:(NSDictionary<NSString *, NSString *> *)params;
@end

#pragma mark - KamoRoute

@implementation KamoRoute

- (instancetype)initWithMethods:(NSArray<NSString *> *)methods
                        pattern:(NSString *)pattern
                         action:(NSString *)action
                        handler:(KamoHandler)handler {
    if ((self = [super init])) {
        NSMutableOrderedSet *upper = [NSMutableOrderedSet orderedSet];
        for (NSString *method in methods) [upper addObject:method.uppercaseString];
        _methods = upper.array;
        _basePattern = [KamoNormalizePattern(pattern) copy];
        _action = [action copy];
        _handler = [handler copy];
        _ownMiddleware = @[];
        _constraints = @{};
        _groups = @[];
        [self validatePattern];
    }
    return self;
}

- (void)validatePattern {
    NSArray *parts = KamoPathSegments(_basePattern);
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *part = parts[i];
        BOOL last = (i == parts.count - 1);
        if ([part isEqualToString:@"*"] && !last) {
            [NSException raise:NSInvalidArgumentException
                        format:@"Route %@: the * wildcard must be the last segment", _basePattern];
        }
        if ([part hasPrefix:@":"] && [part hasSuffix:@"?"] && !last) {
            [NSException raise:NSInvalidArgumentException
                        format:@"Route %@: optional parameter %@ must be the last segment", _basePattern, part];
        }
        if ([part isEqualToString:@":"] || [part isEqualToString:@":?"]) {
            [NSException raise:NSInvalidArgumentException
                        format:@"Route %@: parameter without a name", _basePattern];
        }
    }
}

- (NSString *)pattern {
    NSString *prefix = @"";
    for (KamoRouteGroup *group in _groups) {
        NSString *groupPrefix = group.pathPrefix;
        if (groupPrefix.length) prefix = KamoJoinPaths(prefix, groupPrefix);
    }
    return prefix.length ? KamoJoinPaths(prefix, _basePattern) : _basePattern;
}

- (NSString *)name {
    NSString *baseName = self.baseName;
    if (baseName == nil) return nil;
    NSMutableString *name = [NSMutableString string];
    for (KamoRouteGroup *group in _groups) {
        NSString *namePrefix = group.namePrefix;
        if (namePrefix.length) [name appendString:namePrefix];
    }
    [name appendString:baseName];
    return name;
}

- (NSArray *)middleware {
    NSMutableArray *all = [NSMutableArray array];
    for (KamoRouteGroup *group in _groups) [all addObjectsFromArray:group.groupMiddleware];
    [all addObjectsFromArray:self.ownMiddleware];
    return all;
}

// Without a router (not registered yet) there is nothing to synchronize with.
static void KamoChangeRoutes(KamoRouter *router, NS_NOESCAPE void (^change)(void)) {
    if (router) [router changeRoutes:change];
    else change();
}

- (instancetype)as:(NSString *)name {
    KamoChangeRoutes(self.router, ^{
        self.baseName = name;
    });
    return self;
}

- (instancetype)middleware:(NSArray *)middleware {
    KamoChangeRoutes(self.router, ^{
        self.ownMiddleware = [self.ownMiddleware arrayByAddingObjectsFromArray:middleware ?: @[]];
    });
    return self;
}

- (instancetype)where:(NSString *)param matches:(NSString *)regex {
    NSError *error = nil;
    NSString *anchored = [NSString stringWithFormat:@"^(?:%@)$", regex];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:anchored options:0 error:&error];
    if (re == nil) {
        [NSException raise:NSInvalidArgumentException
                    format:@"Route %@: invalid constraint for %@: %@", _basePattern, param, error.localizedDescription];
    }
    KamoChangeRoutes(self.router, ^{
        NSMutableDictionary *constraints = [self.constraints mutableCopy];
        constraints[param] = re;
        self.constraints = constraints;
    });
    return self;
}

/// Parses the full pattern into segments. Called when the router rebuilds its
/// table; the result belongs to that table only.
- (NSArray<KamoRouteSegment *> *)compiledSegments {
    NSMutableArray *segments = [NSMutableArray array];
    for (NSString *part in KamoPathSegments(self.pattern)) {
        KamoRouteSegment *segment = [KamoRouteSegment new];
        if ([part isEqualToString:@"*"]) {
            segment.kind = KamoSegmentWildcard;
            segment.value = @"*";
        } else if ([part hasPrefix:@":"] && [part hasSuffix:@"?"]) {
            segment.kind = KamoSegmentOptionalParam;
            segment.value = [part substringWithRange:NSMakeRange(1, part.length - 2)];
        } else if ([part hasPrefix:@":"]) {
            segment.kind = KamoSegmentParam;
            segment.value = [part substringFromIndex:1];
        } else {
            segment.kind = KamoSegmentStatic;
            segment.value = part;
        }
        [segments addObject:segment];
    }
    return segments;
}

- (BOOL)acceptsMethod:(NSString *)method {
    if ([_methods containsObject:method]) return YES;
    return [method isEqualToString:@"HEAD"] && [_methods containsObject:@"GET"];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoRoute %@ %@%@>", [_methods componentsJoinedByString:@"|"],
                                      self.pattern, self.name ? [@" " stringByAppendingString:self.name] : @""];
}

@end

#pragma mark - KamoCompiledRoute

@implementation KamoCompiledRoute

- (BOOL)value:(NSString *)value satisfiesConstraintFor:(NSString *)param {
    NSRegularExpression *re = _constraints[param];
    if (re == nil) return YES;
    return [re numberOfMatchesInString:value options:0 range:NSMakeRange(0, value.length)] > 0;
}

/// Returns the captured params, or nil if the path does not match.
- (NSDictionary<NSString *, NSString *> *)matchSegments:(NSArray<NSString *> *)parts {
    // Allocated on the first capture: most routes tried for a path do not match.
    NSMutableDictionary *params = nil;
    NSUInteger j = 0;
    for (KamoRouteSegment *segment in _segments) {
        switch (segment.kind) {
            case KamoSegmentStatic:
                if (j >= parts.count || ![parts[j] isEqualToString:segment.value]) return nil;
                j++;
                break;
            case KamoSegmentParam:
                if (j >= parts.count || ![self value:parts[j] satisfiesConstraintFor:segment.value]) return nil;
                if (!params) params = [NSMutableDictionary dictionary];
                params[segment.value] = parts[j++];
                break;
            case KamoSegmentOptionalParam:
                if (j < parts.count) {
                    if (![self value:parts[j] satisfiesConstraintFor:segment.value]) return nil;
                    if (!params) params = [NSMutableDictionary dictionary];
                    params[segment.value] = parts[j++];
                }
                break;
            case KamoSegmentWildcard: {
                NSArray *rest = [parts subarrayWithRange:NSMakeRange(j, parts.count - j)];
                if (!params) params = [NSMutableDictionary dictionary];
                params[@"*"] = [rest componentsJoinedByString:@"/"];
                j = parts.count;
                break;
            }
        }
    }
    if (j != parts.count) return nil;
    return params ?: @{};
}

/// Negative if the receiver is more specific than `other`.
- (NSComparisonResult)compareSpecificity:(KamoCompiledRoute *)other {
    NSArray *a = _segments, *b = other.segments;
    NSUInteger n = MIN(a.count, b.count);
    for (NSUInteger i = 0; i < n; i++) {
        KamoSegmentKind ka = ((KamoRouteSegment *)a[i]).kind, kb = ((KamoRouteSegment *)b[i]).kind;
        if (ka != kb) return ka < kb ? NSOrderedAscending : NSOrderedDescending;
    }
    if (a.count == b.count) return NSOrderedSame;
    return a.count < b.count ? NSOrderedAscending : NSOrderedDescending;
}

@end

#pragma mark - KamoRouteMatch

@implementation KamoRouteMatch

- (instancetype)initWithRoute:(KamoRoute *)route params:(NSDictionary<NSString *, NSString *> *)params {
    if ((self = [super init])) {
        _route = route;
        _params = [params copy];
    }
    return self;
}

@end

#pragma mark - KamoRouteGroup

@implementation KamoRouteGroup

- (instancetype)init {
    if ((self = [super init])) {
        _groupMiddleware = @[];
    }
    return self;
}

- (instancetype)prefix:(NSString *)prefix {
    KamoChangeRoutes(self.router, ^{
        self.pathPrefix = KamoJoinPaths(self.pathPrefix ?: @"", prefix ?: @"");
    });
    return self;
}

- (instancetype)as:(NSString *)namePrefix {
    NSString *prefix = namePrefix ?: @"";
    if (prefix.length && ![prefix hasSuffix:@"."]) prefix = [prefix stringByAppendingString:@"."];
    KamoChangeRoutes(self.router, ^{
        self.namePrefix = [(self.namePrefix ?: @"") stringByAppendingString:prefix];
    });
    return self;
}

- (instancetype)middleware:(NSArray *)middleware {
    KamoChangeRoutes(self.router, ^{
        self.groupMiddleware = [self.groupMiddleware arrayByAddingObjectsFromArray:middleware ?: @[]];
    });
    return self;
}

@end

#pragma mark - KamoRouteResource

@interface KamoRouteResource ()
@property (nonatomic, weak) KamoRouter *router;
/// action name -> route
@property (nonatomic, strong) NSMutableDictionary<NSString *, KamoRoute *> *routesByAction;
@end

@implementation KamoRouteResource

- (instancetype)init {
    if ((self = [super init])) {
        _routesByAction = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)keepActions:(NS_NOESCAPE BOOL (^)(NSString *action))keep {
    for (NSString *action in _routesByAction.allKeys) {
        if (!keep(action)) {
            [self.router removeRoute:_routesByAction[action]];
            [_routesByAction removeObjectForKey:action];
        }
    }
}

- (instancetype)only:(NSArray<NSString *> *)actions {
    [self keepActions:^BOOL(NSString *action) { return [actions containsObject:action]; }];
    return self;
}

- (instancetype)except:(NSArray<NSString *> *)actions {
    [self keepActions:^BOOL(NSString *action) { return ![actions containsObject:action]; }];
    return self;
}

- (instancetype)apiOnly {
    return [self except:@[ @"create", @"edit" ]];
}

- (instancetype)middleware:(NSArray *)middleware {
    for (KamoRoute *route in _routesByAction.allValues) [route middleware:middleware];
    return self;
}

@end

#pragma mark - KamoRouter

/// The compiled routes as of one change of the router. Immutable once published.
@interface KamoRouterSnapshot : NSObject
@property (nonatomic, copy) NSArray<KamoCompiledRoute *> *table;
@property (nonatomic, copy) NSDictionary<NSString *, KamoCompiledRoute *> *namedRoutes;
@end

@implementation KamoRouterSnapshot
@end

@implementation KamoRouter {
    NSMutableArray<KamoRoute *> *_routes;
    NSMutableArray<KamoRouteGroup *> *_groupStack;
    NSLock *_lock;
    // The current KamoRouterSnapshot (unretained; NULL after a change), read
    // with an atomic load and no lock on every match. It is rebuilt lazily
    // under _lock. Published snapshots are never released before the router,
    // since a reader may still use one: routes change at boot, so few exist.
    void *_snapshot;
    NSMutableArray<KamoRouterSnapshot *> *_snapshots;
}

- (instancetype)init {
    if ((self = [super init])) {
        _routes = [NSMutableArray array];
        _groupStack = [NSMutableArray array];
        _lock = [NSLock new];
        _snapshots = [NSMutableArray array];
    }
    return self;
}

// Call with _lock held.
- (void)discardSnapshot {
    __atomic_store_n(&_snapshot, NULL, __ATOMIC_RELEASE);
}

- (void)changeRoutes:(NS_NOESCAPE void (^)(void))change {
    [_lock lock];
    @try {
        change();
    } @finally {
        [self discardSnapshot];
        [_lock unlock];
    }
}

- (NSArray *)currentGroups {
    return [_groupStack copy];
}

- (void)removeRoute:(KamoRoute *)route {
    [_lock lock];
    [_routes removeObjectIdenticalTo:route];
    [self discardSnapshot];
    [_lock unlock];
}

- (KamoRouterSnapshot *)currentSnapshot {
    void *current = __atomic_load_n(&_snapshot, __ATOMIC_ACQUIRE);
    if (current) return (__bridge KamoRouterSnapshot *)current;
    [_lock lock];
    current = _snapshot;
    if (current == NULL) {
        NSMutableDictionary *named = [NSMutableDictionary dictionary];
        NSMutableArray *table = [NSMutableArray arrayWithCapacity:_routes.count];
        for (KamoRoute *route in _routes) {
            KamoCompiledRoute *compiled = [KamoCompiledRoute new];
            compiled.route = route;
            compiled.segments = [route compiledSegments];
            compiled.constraints = route.constraints;
            [table addObject:compiled];
            NSString *name = route.name;
            if (name.length && named[name] == nil) named[name] = compiled;
        }
        KamoRouterSnapshot *snapshot = [KamoRouterSnapshot new];
        snapshot.table = table;
        snapshot.namedRoutes = named;
        [_snapshots addObject:snapshot];
        current = (__bridge void *)snapshot;
        __atomic_store_n(&_snapshot, current, __ATOMIC_RELEASE);
    }
    [_lock unlock];
    return (__bridge KamoRouterSnapshot *)current;
}

- (NSArray<KamoCompiledRoute *> *)table {
    return [self currentSnapshot].table;
}

- (NSArray<KamoRoute *> *)routes {
    [_lock lock];
    NSArray *routes = [_routes copy];
    [_lock unlock];
    return routes;
}

#pragma mark Registration

- (KamoRoute *)addRoute:(KamoRoute *)route {
    route.router = self;
    route.groups = _groupStack;
    [_lock lock];
    [_routes addObject:route];
    [self discardSnapshot];
    [_lock unlock];
    return route;
}

- (KamoRoute *)route:(NSString *)pattern methods:(NSArray<NSString *> *)methods handler:(KamoHandler)handler {
    if (handler == nil) {
        [NSException raise:NSInvalidArgumentException format:@"Route %@: handler is nil", pattern];
    }
    return [self addRoute:[[KamoRoute alloc] initWithMethods:methods pattern:pattern action:nil handler:handler]];
}

- (KamoRoute *)route:(NSString *)pattern methods:(NSArray<NSString *> *)methods action:(NSString *)action {
    NSArray *parts = [action componentsSeparatedByString:@"#"];
    if (parts.count != 2 || [parts[0] length] == 0 || [parts[1] length] == 0) {
        [NSException raise:NSInvalidArgumentException
                    format:@"Route %@: action must look like \"Controller#method\", got \"%@\"", pattern, action];
    }
    return [self addRoute:[[KamoRoute alloc] initWithMethods:methods pattern:pattern action:action handler:nil]];
}

- (KamoRoute *)get:(NSString *)p handler:(KamoHandler)h    { return [self route:p methods:@[ @"GET" ] handler:h]; }
- (KamoRoute *)post:(NSString *)p handler:(KamoHandler)h   { return [self route:p methods:@[ @"POST" ] handler:h]; }
- (KamoRoute *)put:(NSString *)p handler:(KamoHandler)h    { return [self route:p methods:@[ @"PUT" ] handler:h]; }
- (KamoRoute *)patch:(NSString *)p handler:(KamoHandler)h  { return [self route:p methods:@[ @"PATCH" ] handler:h]; }
- (KamoRoute *)delete:(NSString *)p handler:(KamoHandler)h { return [self route:p methods:@[ @"DELETE" ] handler:h]; }
- (KamoRoute *)any:(NSString *)p handler:(KamoHandler)h    { return [self route:p methods:KamoAllMethods() handler:h]; }

- (KamoRoute *)get:(NSString *)p action:(NSString *)a    { return [self route:p methods:@[ @"GET" ] action:a]; }
- (KamoRoute *)post:(NSString *)p action:(NSString *)a   { return [self route:p methods:@[ @"POST" ] action:a]; }
- (KamoRoute *)put:(NSString *)p action:(NSString *)a    { return [self route:p methods:@[ @"PUT" ] action:a]; }
- (KamoRoute *)patch:(NSString *)p action:(NSString *)a  { return [self route:p methods:@[ @"PATCH" ] action:a]; }
- (KamoRoute *)delete:(NSString *)p action:(NSString *)a { return [self route:p methods:@[ @"DELETE" ] action:a]; }

- (KamoRouteGroup *)group:(NS_NOESCAPE void (^)(void))block {
    KamoRouteGroup *group = [KamoRouteGroup new];
    group.router = self;
    [_groupStack addObject:group];
    @try {
        if (block) block();
    } @finally {
        [_groupStack removeLastObject];
    }
    return group;
}

- (KamoRouteResource *)resource:(NSString *)name controller:(NSString *)controller {
    NSString *base = KamoNormalizePattern(name);
    NSString *namePrefix = [[base substringFromIndex:1] stringByReplacingOccurrencesOfString:@"/" withString:@"."];
    KamoRouteResource *resource = [KamoRouteResource new];
    resource.router = self;

    NSArray *definitions = @[
        @[ @"index", @[ @"GET" ], @"" ],
        @[ @"create", @[ @"GET" ], @"/create" ],
        @[ @"store", @[ @"POST" ], @"" ],
        @[ @"show", @[ @"GET" ], @"/:id" ],
        @[ @"edit", @[ @"GET" ], @"/:id/edit" ],
        @[ @"update", @[ @"PUT", @"PATCH" ], @"/:id" ],
        @[ @"destroy", @[ @"DELETE" ], @"/:id" ],
    ];
    for (NSArray *def in definitions) {
        NSString *action = def[0];
        NSString *pattern = [base isEqualToString:@"/"] ? (([def[2] length]) ? def[2] : @"/")
                                                        : [base stringByAppendingString:def[2]];
        KamoRoute *route = [self route:pattern
                               methods:def[1]
                                action:[NSString stringWithFormat:@"%@#%@", controller, action]];
        [route as:[NSString stringWithFormat:@"%@.%@", namePrefix, action]];
        resource.routesByAction[action] = route;
    }
    return resource;
}

#pragma mark Matching

- (KamoRouteMatch *)match:(NSString *)method path:(NSString *)path methodNotAllowed:(BOOL *)methodNotAllowed {
    return [self match:method segments:KamoPathSegments(path ?: @"/") methodNotAllowed:methodNotAllowed];
}

- (KamoRouteMatch *)match:(NSString *)method rawPath:(NSString *)rawPath methodNotAllowed:(BOOL *)methodNotAllowed {
    return [self match:method segments:KamoDecodedPathSegments(rawPath) methodNotAllowed:methodNotAllowed];
}

- (KamoRouteMatch *)match:(NSString *)method segments:(NSArray<NSString *> *)parts
         methodNotAllowed:(BOOL *)methodNotAllowed {
    if (methodNotAllowed) *methodNotAllowed = NO;
    NSString *upper = method.uppercaseString ?: @"";

    KamoCompiledRoute *best = nil;
    NSDictionary *bestParams = nil;
    BOOL pathMatched = NO;
    for (KamoCompiledRoute *compiled in [self table]) {
        NSDictionary *params = [compiled matchSegments:parts];
        if (params == nil) continue;
        pathMatched = YES;
        if (![compiled.route acceptsMethod:upper]) continue;
        if (best == nil || [compiled compareSpecificity:best] == NSOrderedAscending) {
            best = compiled;
            bestParams = params;
        }
    }
    if (best) return [[KamoRouteMatch alloc] initWithRoute:best.route params:bestParams];
    if (methodNotAllowed) *methodNotAllowed = pathMatched;
    return nil;
}

- (NSArray<NSString *> *)allowedMethodsForPath:(NSString *)path {
    return [self allowedMethodsForSegments:KamoPathSegments(path ?: @"/")];
}

- (NSArray<NSString *> *)allowedMethodsForRawPath:(NSString *)rawPath {
    return [self allowedMethodsForSegments:KamoDecodedPathSegments(rawPath)];
}

- (NSArray<NSString *> *)allowedMethodsForSegments:(NSArray<NSString *> *)parts {
    NSMutableSet *methods = [NSMutableSet set];
    for (KamoCompiledRoute *compiled in [self table]) {
        if ([compiled matchSegments:parts] == nil) continue;
        [methods addObjectsFromArray:compiled.route.methods];
        if ([compiled.route.methods containsObject:@"GET"]) [methods addObject:@"HEAD"];
    }
    return [methods.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

- (KamoRoute *)routeNamed:(NSString *)name {
    return name ? [self currentSnapshot].namedRoutes[name].route : nil;
}

#pragma mark URLs

- (NSString *)urlFor:(NSString *)name params:(NSDictionary<NSString *, id> *)params {
    KamoCompiledRoute *compiled = name ? [self currentSnapshot].namedRoutes[name] : nil;
    KamoRoute *route = compiled.route;
    if (route == nil) {
        [NSException raise:NSInvalidArgumentException format:@"urlFor: no route named \"%@\"", name];
    }
    NSMutableDictionary *remaining = [params mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableArray *parts = [NSMutableArray array];

    for (KamoRouteSegment *segment in compiled.segments) {
        id value = nil;
        if (segment.kind != KamoSegmentStatic) {
            // Only params consume values: /posts/:id keeps a "posts" key for the query.
            value = remaining[segment.value];
            [remaining removeObjectForKey:segment.value];
        }
        BOOL missing = (value == nil || value == [NSNull null] || KamoParamString(value).length == 0);
        switch (segment.kind) {
            case KamoSegmentStatic:
                [parts addObject:segment.value];
                break;
            case KamoSegmentParam:
                if (missing) {
                    [NSException raise:NSInvalidArgumentException
                                format:@"urlFor: route \"%@\" (%@) needs param \"%@\"", name, route.pattern, segment.value];
                }
                [parts addObject:KamoPercentEncode(KamoParamString(value))];
                break;
            case KamoSegmentOptionalParam:
                if (!missing) [parts addObject:KamoPercentEncode(KamoParamString(value))];
                break;
            case KamoSegmentWildcard: {
                NSArray *items = [value isKindOfClass:[NSArray class]]
                                     ? value
                                     : (missing ? @[] : [KamoParamString(value) componentsSeparatedByString:@"/"]);
                for (id item in items) {
                    NSString *string = KamoParamString(item);
                    if (string.length) [parts addObject:KamoPercentEncode(string)];
                }
                break;
            }
        }
    }

    NSString *url = [@"/" stringByAppendingString:[parts componentsJoinedByString:@"/"]];
    if (remaining.count) {
        url = [url stringByAppendingFormat:@"?%@", KamoBuildQueryString(remaining)];
    }
    return url;
}

@end

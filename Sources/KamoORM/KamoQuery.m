#import "KamoQuery.h"
#import "KamoORMInternal.h"
#import <KamoCore/KamoHTTPException.h>

// Keys per IN (...) list when preloading: stays under SQLite's historical
// limit of 999 bound parameters.
static const NSUInteger KamoPreloadChunkSize = 500;

#pragma mark - KamoPaginator

@implementation KamoPaginator

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
- (instancetype)init {
    // NS_UNAVAILABLE is a no-op with GNUstep, so also refuse at runtime.
    [NSException raise:NSInvalidArgumentException format:@"use -initWithItems:total:perPage:currentPage:"];
    return nil;
}
#pragma clang diagnostic pop


- (instancetype)initWithItems:(NSArray *)items total:(NSInteger)total perPage:(NSInteger)perPage currentPage:(NSInteger)currentPage {
    self = [super init];
    if (self) {
        _items = [items copy];
        _total = MAX(total, 0);
        _perPage = MAX(perPage, 1);
        _currentPage = MAX(currentPage, 1);
        _firstPage = 1;
        _lastPage = MAX((NSInteger)1, (_total + _perPage - 1) / _perPage);
    }
    return self;
}

- (BOOL)hasMorePages { return _currentPage < _lastPage; }
- (BOOL)hasPages { return _lastPage > 1; }
- (BOOL)isEmpty { return _items.count == 0; }
- (NSUInteger)count { return _items.count; }

- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained _Nullable [_Nonnull])buffer
                                    count:(NSUInteger)len {
    return [_items countByEnumeratingWithState:state objects:buffer count:len];
}

- (id)JSONRepresentation {
    NSMutableArray *data = [NSMutableArray arrayWithCapacity:_items.count];
    for (id item in _items) {
        [data addObject:KamoConformsToProtocol(item, @protocol(KamoJSONRepresentable)) ? [item JSONRepresentation] : item];
    }
    return @{
        @"meta": @{
            @"total": @(_total),
            @"perPage": @(_perPage),
            @"currentPage": @(_currentPage),
            @"lastPage": @(_lastPage),
            @"firstPage": @(_firstPage),
        },
        @"data": data,
    };
}

@end

#pragma mark - Internal clause objects

@interface KamoORMWhere : NSObject
@property (nonatomic) BOOL isOr;
@property (nonatomic, copy) NSString *sql;
@property (nonatomic, copy) NSArray *bindings;
@property (nonatomic) BOOL relationConstraint;
@end

@implementation KamoORMWhere
@end

@interface KamoORMPreload : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) void (^block)(KamoQuery *);
@end

@implementation KamoORMPreload
@end

@implementation KamoORMRelation
@end

#pragma mark - KamoQuery

@implementation KamoQuery {
    NSMutableArray<NSString *> *_columns;
    NSMutableArray<NSString *> *_joins;
    NSMutableArray<KamoORMWhere *> *_wheres;
    NSMutableArray<NSString *> *_orders;
    NSMutableArray<KamoORMPreload *> *_preloads;
    NSInteger _limit;
    NSInteger _offset;
}

- (instancetype)initWithTable:(NSString *)table database:(KamoDatabase *)database modelClass:(Class)modelClass {
    self = [super init];
    if (self) {
        KamoORMQuoteName(table);
        _tableName = [table copy];
        _database = database;
        _modelClass = modelClass;
        _columns = [NSMutableArray new];
        _joins = [NSMutableArray new];
        _wheres = [NSMutableArray new];
        _orders = [NSMutableArray new];
        _preloads = [NSMutableArray new];
        _limit = -1;
        _offset = -1;
    }
    return self;
}

+ (instancetype)table:(NSString *)table {
    return [[self alloc] initWithTable:table database:[KamoDatabase defaultDatabase] modelClass:nil];
}

+ (instancetype)table:(NSString *)table database:(KamoDatabase *)database {
    return [[self alloc] initWithTable:table database:database modelClass:nil];
}

+ (instancetype)queryWithModel:(Class)modelClass {
    if (![modelClass isSubclassOfClass:[KamoModel class]]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ is not a KamoModel subclass", modelClass];
    }
    return [[self alloc] initWithTable:[modelClass tableName] database:[modelClass database] modelClass:modelClass];
}

- (id)copyWithZone:(NSZone *)zone {
    KamoQuery *copy = [[[self class] alloc] initWithTable:_tableName database:_database modelClass:_modelClass];
    copy->_columns = [_columns mutableCopy];
    copy->_joins = [_joins mutableCopy];
    copy->_wheres = [_wheres mutableCopy];
    copy->_orders = [_orders mutableCopy];
    copy->_preloads = [_preloads mutableCopy];
    copy->_limit = _limit;
    copy->_offset = _offset;
    copy->_relation = _relation;
    return copy;
}

#pragma mark Helpers

// Model queries accept property names ("userId") as well as columns.
- (NSString *)columnSQL:(NSString *)column {
    if (_modelClass && [column isKindOfClass:[NSString class]] && [column rangeOfString:@"."].location == NSNotFound) {
        NSString *mapped = [_modelClass columnForName:column];
        if (mapped) column = mapped;
    }
    return KamoORMQuoteColumn(column, NO);
}

- (void)addWhere:(NSString *)sql bindings:(NSArray *)bindings isOr:(BOOL)isOr {
    KamoORMWhere *where = [KamoORMWhere new];
    where.sql = sql;
    where.bindings = bindings ?: @[];
    where.isOr = isOr;
    [_wheres addObject:where];
}

static NSString *KamoNormalizeOperator(NSString *op) {
    static NSSet<NSString *> *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSSet setWithArray:@[@"=", @"==", @"!=", @"<>", @"<", @"<=", @">", @">=",
                                        @"LIKE", @"NOT LIKE", @"GLOB", @"IS", @"IS NOT"]];
    });
    NSString *normalized = [[op stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] uppercaseString];
    while ([normalized rangeOfString:@"  "].location != NSNotFound) {
        normalized = [normalized stringByReplacingOccurrencesOfString:@"  " withString:@" "];
    }
    if (![allowed containsObject:normalized]) {
        [NSException raise:NSInvalidArgumentException format:@"unsupported SQL operator: \"%@\"", op];
    }
    return normalized;
}

static BOOL KamoIsNull(id value) {
    return value == nil || value == (id)[NSNull null];
}

#pragma mark Select

- (instancetype)select:(NSArray<NSString *> *)columns {
    NSMutableArray *quoted = [NSMutableArray arrayWithCapacity:columns.count];
    for (NSString *column in columns) {
        NSString *mapped = column;
        if (_modelClass && [column rangeOfString:@"."].location == NSNotFound &&
            [column rangeOfString:@" "].location == NSNotFound) {
            mapped = [_modelClass columnForName:column] ?: column;
        }
        [quoted addObject:KamoORMQuoteColumn(mapped, YES)];
    }
    [_columns setArray:quoted];
    return self;
}

- (instancetype)selectRaw:(NSString *)expression {
    [_columns addObject:expression];
    return self;
}

#pragma mark Conditions

- (instancetype)where:(NSString *)column op:(NSString *)op value:(id)value isOr:(BOOL)isOr {
    NSString *col = [self columnSQL:column];
    NSString *normalized = KamoNormalizeOperator(op);
    if (KamoIsNull(value)) {
        if ([normalized isEqualToString:@"="] || [normalized isEqualToString:@"=="] || [normalized isEqualToString:@"IS"]) {
            [self addWhere:[col stringByAppendingString:@" IS NULL"] bindings:nil isOr:isOr];
            return self;
        }
        if ([normalized isEqualToString:@"!="] || [normalized isEqualToString:@"<>"] || [normalized isEqualToString:@"IS NOT"]) {
            [self addWhere:[col stringByAppendingString:@" IS NOT NULL"] bindings:nil isOr:isOr];
            return self;
        }
    }
    [self addWhere:[NSString stringWithFormat:@"%@ %@ ?", col, normalized]
          bindings:@[KamoIsNull(value) ? [NSNull null] : value]
              isOr:isOr];
    return self;
}

- (instancetype)where:(NSString *)column equals:(id)value {
    return [self where:column op:@"=" value:value isOr:NO];
}

- (instancetype)where:(NSString *)column op:(NSString *)op value:(id)value {
    return [self where:column op:op value:value isOr:NO];
}

- (instancetype)orWhere:(NSString *)column equals:(id)value {
    return [self where:column op:@"=" value:value isOr:YES];
}

- (instancetype)orWhere:(NSString *)column op:(NSString *)op value:(id)value {
    return [self where:column op:op value:value isOr:YES];
}

- (instancetype)whereIn:(NSString *)column values:(NSArray *)values negate:(BOOL)negate isOr:(BOOL)isOr {
    NSString *col = [self columnSQL:column];
    if (![values isKindOfClass:[NSArray class]]) {
        [NSException raise:NSInvalidArgumentException format:@"whereIn: expects an NSArray"];
    }
    if (values.count == 0) {
        [self addWhere:negate ? @"1 = 1" : @"0 = 1" bindings:nil isOr:isOr];
        return self;
    }
    NSMutableArray *marks = [NSMutableArray arrayWithCapacity:values.count];
    for (NSUInteger i = 0; i < values.count; i++) [marks addObject:@"?"];
    NSString *sql = [NSString stringWithFormat:@"%@ %@IN (%@)", col, negate ? @"NOT " : @"",
                     [marks componentsJoinedByString:@", "]];
    [self addWhere:sql bindings:values isOr:isOr];
    return self;
}

- (instancetype)whereIn:(NSString *)column values:(NSArray *)values {
    return [self whereIn:column values:values negate:NO isOr:NO];
}

- (instancetype)whereNotIn:(NSString *)column values:(NSArray *)values {
    return [self whereIn:column values:values negate:YES isOr:NO];
}

- (instancetype)orWhereIn:(NSString *)column values:(NSArray *)values {
    return [self whereIn:column values:values negate:NO isOr:YES];
}

- (instancetype)whereNull:(NSString *)column {
    [self addWhere:[[self columnSQL:column] stringByAppendingString:@" IS NULL"] bindings:nil isOr:NO];
    return self;
}

- (instancetype)whereNotNull:(NSString *)column {
    [self addWhere:[[self columnSQL:column] stringByAppendingString:@" IS NOT NULL"] bindings:nil isOr:NO];
    return self;
}

- (instancetype)orWhereNull:(NSString *)column {
    [self addWhere:[[self columnSQL:column] stringByAppendingString:@" IS NULL"] bindings:nil isOr:YES];
    return self;
}

- (instancetype)orWhereNotNull:(NSString *)column {
    [self addWhere:[[self columnSQL:column] stringByAppendingString:@" IS NOT NULL"] bindings:nil isOr:YES];
    return self;
}

- (instancetype)whereGroup:(NS_NOESCAPE void (^)(KamoQuery *))block isOr:(BOOL)isOr {
    KamoQuery *group = [[KamoQuery alloc] initWithTable:_tableName database:_database modelClass:_modelClass];
    block(group);
    NSMutableArray *bindings = [NSMutableArray new];
    NSString *sql = [group compileWhereInto:bindings];
    if (sql.length) [self addWhere:[NSString stringWithFormat:@"(%@)", sql] bindings:bindings isOr:isOr];
    return self;
}

- (instancetype)whereGroup:(NS_NOESCAPE void (^)(KamoQuery *))block {
    return [self whereGroup:block isOr:NO];
}

- (instancetype)orWhereGroup:(NS_NOESCAPE void (^)(KamoQuery *))block {
    return [self whereGroup:block isOr:YES];
}

- (instancetype)whereRaw:(NSString *)sql params:(NSArray *)params {
    [self addWhere:[NSString stringWithFormat:@"(%@)", sql] bindings:params isOr:NO];
    return self;
}

- (instancetype)orWhereRaw:(NSString *)sql params:(NSArray *)params {
    [self addWhere:[NSString stringWithFormat:@"(%@)", sql] bindings:params isOr:YES];
    return self;
}

- (void)addRelationConstraint:(NSString *)column value:(id)value {
    if (KamoIsNull(value)) {
        // An unsaved (or unlinked) model has no related rows: `column IS NULL`
        // would match every orphan row instead.
        [self addWhere:@"0 = 1" bindings:nil isOr:NO];
    } else {
        [self where:column equals:value];
    }
    _wheres.lastObject.relationConstraint = YES;
}

#pragma mark Joins, order, limits

- (instancetype)join:(NSString *)table on:(NSString *)first equals:(NSString *)second kind:(NSString *)kind {
    [_joins addObject:[NSString stringWithFormat:@"%@ %@ ON %@ = %@", kind, KamoORMQuoteName(table),
                       KamoORMQuoteColumn(first, NO), KamoORMQuoteColumn(second, NO)]];
    return self;
}

- (instancetype)join:(NSString *)table on:(NSString *)first equals:(NSString *)second {
    return [self join:table on:first equals:second kind:@"INNER JOIN"];
}

- (instancetype)leftJoin:(NSString *)table on:(NSString *)first equals:(NSString *)second {
    return [self join:table on:first equals:second kind:@"LEFT JOIN"];
}

- (instancetype)orderBy:(NSString *)column {
    return [self orderBy:column direction:@"asc"];
}

- (instancetype)orderBy:(NSString *)column direction:(NSString *)direction {
    NSString *dir = direction.lowercaseString;
    if (![dir isEqualToString:@"asc"] && ![dir isEqualToString:@"desc"]) {
        [NSException raise:NSInvalidArgumentException format:@"order direction must be asc or desc, got \"%@\"", direction];
    }
    [_orders addObject:[NSString stringWithFormat:@"%@ %@", [self columnSQL:column], dir.uppercaseString]];
    return self;
}

- (instancetype)orderByDesc:(NSString *)column {
    return [self orderBy:column direction:@"desc"];
}

- (instancetype)limit:(NSInteger)limit {
    _limit = limit < 0 ? -1 : limit;
    return self;
}

- (instancetype)offset:(NSInteger)offset {
    _offset = offset < 0 ? -1 : offset;
    return self;
}

- (instancetype)forPage:(NSInteger)page perPage:(NSInteger)perPage {
    page = MAX(page, (NSInteger)1);
    perPage = MAX(perPage, (NSInteger)1);
    _limit = perPage;
    _offset = (page - 1) * perPage;
    return self;
}

#pragma mark Preloading

- (instancetype)preload:(NSString *)relation {
    return [self preload:relation query:nil];
}

- (instancetype)preload:(NSString *)relation query:(void (^)(KamoQuery *))block {
    // Copied before any message send, so ARC does not retain the parameter: a
    // retained stack block leaks on GNUstep (see KAMO_HEAP_BLOCK).
    void (^query)(KamoQuery *) = [block copy];
    if (!_modelClass) {
        [NSException raise:NSInvalidArgumentException format:@"preload: needs a model query"];
    }
    KamoORMPreload *preload = [KamoORMPreload new];
    preload.name = relation;
    preload.block = query;
    [_preloads addObject:preload];
    return self;
}

#pragma mark Compiling

// Relation constraints (`user_id = ?` on [user posts]) are ANDed with the
// user's conditions as a group: `user_id = ? AND (a = ? OR b = ?)`, so an
// orWhere can never reach another parent's rows.
- (NSString *)compileWhereInto:(NSMutableArray *)bindings {
    NSMutableArray<NSString *> *constraints = [NSMutableArray new];
    NSMutableString *user = [NSMutableString new];
    NSMutableArray *userBindings = [NSMutableArray new];
    NSUInteger userCount = 0;
    for (KamoORMWhere *where in _wheres) {
        if (where.relationConstraint) {
            [constraints addObject:where.sql];
            [bindings addObjectsFromArray:where.bindings];
            continue;
        }
        if (user.length) [user appendString:where.isOr ? @" OR " : @" AND "];
        [user appendString:where.sql];
        [userBindings addObjectsFromArray:where.bindings];
        userCount++;
    }
    [bindings addObjectsFromArray:userBindings];
    if (constraints.count == 0) return user;
    NSString *sql = [constraints componentsJoinedByString:@" AND "];
    if (userCount == 0) return sql;
    return [NSString stringWithFormat:@"%@ AND (%@)", sql, user];
}

// FROM ... JOIN ... WHERE ...
- (NSString *)compileFromInto:(NSMutableArray *)bindings {
    NSMutableString *sql = [NSMutableString stringWithFormat:@" FROM %@", KamoORMQuoteName(_tableName)];
    for (NSString *join in _joins) {
        [sql appendFormat:@" %@", join];
    }
    NSString *where = [self compileWhereInto:bindings];
    if (where.length) [sql appendFormat:@" WHERE %@", where];
    return sql;
}

- (NSString *)compileSelectInto:(NSMutableArray *)bindings {
    NSString *columns = _columns.count
        ? [_columns componentsJoinedByString:@", "]
        : [KamoORMQuoteName(_tableName) stringByAppendingString:@".*"];
    NSMutableString *sql = [NSMutableString stringWithFormat:@"SELECT %@", columns];
    [sql appendString:[self compileFromInto:bindings]];
    if (_orders.count) [sql appendFormat:@" ORDER BY %@", [_orders componentsJoinedByString:@", "]];
    if (_limit >= 0 || _offset >= 0) [sql appendFormat:@" LIMIT %ld", (long)_limit];
    if (_offset >= 0) [sql appendFormat:@" OFFSET %ld", (long)_offset];
    return sql;
}

- (NSString *)SQL {
    return [self compileSelectInto:[NSMutableArray new]];
}

- (NSArray *)bindings {
    NSMutableArray *bindings = [NSMutableArray new];
    [self compileSelectInto:bindings];
    return bindings;
}

#pragma mark Running

- (NSArray<NSDictionary *> *)rowsForSQL:(NSString *)sql bindings:(NSArray *)bindings {
    NSError *error = nil;
    NSArray *rows = [_database query:sql params:bindings error:&error];
    if (!rows) KamoRaiseDatabaseError(error);
    return rows;
}

- (NSArray *)all {
    NSMutableArray *bindings = [NSMutableArray new];
    NSString *sql = [self compileSelectInto:bindings];
    NSArray<NSDictionary *> *rows = [self rowsForSQL:sql bindings:bindings];
    if (!_modelClass) return rows;

    NSMutableArray *models = [NSMutableArray arrayWithCapacity:rows.count];
    for (NSDictionary *row in rows) {
        [models addObject:[_modelClass modelFromRow:row]];
    }
    if (_preloads.count && models.count) [self preloadRelations:_preloads onto:models];
    return models;
}

- (id)first {
    KamoQuery *query = [self copy];
    query->_limit = 1;
    return [query all].firstObject;
}

- (id)firstOrFail {
    id result = [self first];
    if (!result) {
        NSString *name = _modelClass ? NSStringFromClass(_modelClass) : @"Row";
        KamoAbort(404, [NSString stringWithFormat:@"%@ not found", name]);
    }
    return result;
}

- (NSInteger)count {
    NSMutableArray *bindings = [NSMutableArray new];
    NSString *sql = [@"SELECT COUNT(*) AS aggregate" stringByAppendingString:[self compileFromInto:bindings]];
    NSDictionary *row = [self rowsForSQL:sql bindings:bindings].firstObject;
    id value = row[@"aggregate"];
    return [value isKindOfClass:[NSNumber class]] ? [value integerValue] : 0;
}

- (BOOL)exists {
    NSMutableArray *bindings = [NSMutableArray new];
    NSString *sql = [NSString stringWithFormat:@"SELECT EXISTS(SELECT 1%@) AS present", [self compileFromInto:bindings]];
    NSDictionary *row = [self rowsForSQL:sql bindings:bindings].firstObject;
    id value = row[@"present"];
    return [value isKindOfClass:[NSNumber class]] && [value boolValue];
}

- (NSArray *)pluck:(NSString *)column {
    KamoQuery *query = [self copy];
    query->_columns = [NSMutableArray arrayWithObject:[[self columnSQL:column] stringByAppendingString:@" AS kamo_pluck"]];
    NSMutableArray *bindings = [NSMutableArray new];
    NSString *sql = [query compileSelectInto:bindings];
    NSArray<NSDictionary *> *rows = [self rowsForSQL:sql bindings:bindings];
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:rows.count];
    for (NSDictionary *row in rows) {
        [values addObject:row[@"kamo_pluck"] ?: [NSNull null]];
    }
    return values;
}

- (KamoPaginator *)paginate:(NSInteger)page perPage:(NSInteger)perPage {
    page = MAX(page, (NSInteger)1);
    perPage = MAX(perPage, (NSInteger)1);
    NSInteger total = [self count];
    NSArray *items = [[[self copy] forPage:page perPage:perPage] all];
    return [[KamoPaginator alloc] initWithItems:items total:total perPage:perPage currentPage:page];
}

- (NSString *)assignmentColumn:(NSString *)key {
    if (_modelClass) {
        NSString *mapped = [_modelClass columnForName:key];
        if (mapped) return KamoORMQuoteName(mapped);
    }
    return KamoORMQuoteName(key);
}

- (NSInteger)update:(NSDictionary<NSString *, id> *)values {
    if (values.count == 0) return 0;
    NSMutableArray *sets = [NSMutableArray new];
    NSMutableArray *bindings = [NSMutableArray new];
    for (NSString *key in values) {
        [sets addObject:[[self assignmentColumn:key] stringByAppendingString:@" = ?"]];
        [bindings addObject:values[key]];
    }
    NSMutableString *sql = [NSMutableString stringWithFormat:@"UPDATE %@ SET %@", KamoORMQuoteName(_tableName),
                            [sets componentsJoinedByString:@", "]];
    NSString *where = [self compileWhereInto:bindings];
    if (where.length) [sql appendFormat:@" WHERE %@", where];
    NSError *error = nil;
    NSInteger changed = [_database update:sql params:bindings error:&error];
    if (changed < 0) KamoRaiseDatabaseError(error);
    return changed;
}

- (NSInteger)delete {
    NSMutableArray *bindings = [NSMutableArray new];
    NSMutableString *sql = [NSMutableString stringWithFormat:@"DELETE FROM %@", KamoORMQuoteName(_tableName)];
    NSString *where = [self compileWhereInto:bindings];
    if (where.length) [sql appendFormat:@" WHERE %@", where];
    NSError *error = nil;
    NSInteger changed = [_database update:sql params:bindings error:&error];
    if (changed < 0) KamoRaiseDatabaseError(error);
    return changed;
}

- (NSNumber *)insert:(NSDictionary<NSString *, id> *)values {
    NSString *sql;
    NSMutableArray *bindings = [NSMutableArray new];
    if (values.count == 0) {
        sql = [NSString stringWithFormat:@"INSERT INTO %@ DEFAULT VALUES", KamoORMQuoteName(_tableName)];
    } else {
        NSMutableArray *columns = [NSMutableArray new];
        NSMutableArray *marks = [NSMutableArray new];
        for (NSString *key in values) {
            [columns addObject:[self assignmentColumn:key]];
            [marks addObject:@"?"];
            [bindings addObject:values[key]];
        }
        sql = [NSString stringWithFormat:@"INSERT INTO %@ (%@) VALUES (%@)", KamoORMQuoteName(_tableName),
               [columns componentsJoinedByString:@", "], [marks componentsJoinedByString:@", "]];
    }
    NSError *error = nil;
    NSNumber *rowId = [_database insert:sql params:bindings error:&error];
    if (!rowId) KamoRaiseDatabaseError(error);
    return rowId;
}

#pragma mark Eager loading

// -all for a preload chunk. A limit or offset (from the relationship method or
// the preload block) applies to each parent's rows, not to the whole chunk:
// rows are numbered per `partitionKey` with a window function.
- (NSArray *)allPerParent:(NSString *)partitionKey {
    if (_limit < 0 && _offset < 0) return [self all];

    KamoQuery *inner = [self copy];
    inner->_limit = -1;
    inner->_offset = -1;
    [inner->_orders removeAllObjects];
    [inner->_preloads removeAllObjects];
    NSString *ordering = _orders.count
        ? [_orders componentsJoinedByString:@", "]
        : [NSString stringWithFormat:@"%@.%@", KamoORMQuoteName(_tableName),
           KamoORMQuoteName(_modelClass ? [_modelClass primaryKey] : @"rowid")];
    NSString *window = [NSString stringWithFormat:@"ROW_NUMBER() OVER (PARTITION BY %@ ORDER BY %@) AS kamo_row",
                        [self columnSQL:partitionKey], ordering];
    if (inner->_columns.count == 0) [inner->_columns addObject:[KamoORMQuoteName(_tableName) stringByAppendingString:@".*"]];
    [inner->_columns addObject:window];

    NSMutableArray *bindings = [NSMutableArray new];
    NSInteger offset = MAX(_offset, (NSInteger)0);
    NSMutableString *sql = [NSMutableString stringWithFormat:@"SELECT * FROM (%@) WHERE kamo_row > ?",
                            [inner compileSelectInto:bindings]];
    [bindings addObject:@(offset)];
    if (_limit >= 0) {
        [sql appendString:@" AND kamo_row <= ?"];
        [bindings addObject:@(offset + _limit)];
    }
    [sql appendString:@" ORDER BY kamo_row"];

    NSArray<NSDictionary *> *rows = [self rowsForSQL:sql bindings:bindings];
    if (!_modelClass) return rows;
    NSMutableArray *models = [NSMutableArray arrayWithCapacity:rows.count];
    for (NSDictionary *row in rows) {
        NSMutableDictionary *columns = [row mutableCopy];
        [columns removeObjectForKey:@"kamo_row"];
        [models addObject:[_modelClass modelFromRow:columns]];
    }
    if (_preloads.count && models.count) [self preloadRelations:_preloads onto:models];
    return models;
}

- (void)preloadRelation:(NSString *)relation onto:(NSArray<KamoModel *> *)models {
    KamoORMPreload *preload = [KamoORMPreload new];
    preload.name = relation;
    [self preloadRelations:@[preload] onto:models];
}

- (void)preloadRelations:(NSArray<KamoORMPreload *> *)preloads onto:(NSArray<KamoModel *> *)models {
    if (models.count == 0) return;
    Class modelClass = [models.firstObject class];

    // Group "posts", "posts.comments" under "posts". A block given with a
    // dotted name constrains its last relation, so it travels with the rest.
    NSMutableArray<NSString *> *order = [NSMutableArray new];
    NSMutableDictionary<NSString *, NSMutableArray<KamoORMPreload *> *> *nested = [NSMutableDictionary new];
    NSMutableDictionary<NSString *, NSMutableArray *> *blocks = [NSMutableDictionary new];
    for (KamoORMPreload *preload in preloads) {
        NSRange dot = [preload.name rangeOfString:@"."];
        NSString *head = dot.location == NSNotFound ? preload.name : [preload.name substringToIndex:dot.location];
        if (!nested[head]) {
            [order addObject:head];
            nested[head] = [NSMutableArray new];
            blocks[head] = [NSMutableArray new];
        }
        if (dot.location != NSNotFound) {
            KamoORMPreload *rest = [KamoORMPreload new];
            rest.name = [preload.name substringFromIndex:NSMaxRange(dot)];
            rest.block = preload.block;
            [nested[head] addObject:rest];
        } else if (preload.block) {
            [blocks[head] addObject:preload.block];
        }
    }

    for (NSString *name in order) {
        KamoQuery *relationQuery = [modelClass relationQueryNamed:name];
        KamoORMRelation *relation = relationQuery.relation;

        KamoQuery *base = [relationQuery copy];
        base.relation = nil;
        NSIndexSet *own = [base->_wheres indexesOfObjectsPassingTest:^BOOL(KamoORMWhere *w, NSUInteger i, BOOL *stop) {
            return w.relationConstraint;
        }];
        [base->_wheres removeObjectsAtIndexes:own];
        for (KamoORMPreload *rest in nested[name]) [base preload:rest.name query:rest.block];
        for (void (^block)(KamoQuery *) in blocks[name]) block(base);

        NSMutableArray *keys = [NSMutableArray new];
        NSMutableSet<NSString *> *seen = [NSMutableSet new];
        for (KamoModel *model in models) {
            id key = [model databaseValueForColumn:relation.parentKey];
            if (!key) continue;
            NSString *keyString = KamoORMKeyString(key);
            if ([seen containsObject:keyString]) continue;
            [seen addObject:keyString];
            [keys addObject:key];
        }

        NSMutableDictionary<NSString *, NSMutableArray *> *grouped = [NSMutableDictionary new];
        for (NSUInteger start = 0; start < keys.count; start += KamoPreloadChunkSize) {
            NSUInteger length = MIN(KamoPreloadChunkSize, keys.count - start);
            KamoQuery *chunkQuery = [[base copy] whereIn:relation.relatedKey
                                                  values:[keys subarrayWithRange:NSMakeRange(start, length)]];
            for (KamoModel *related in [chunkQuery allPerParent:relation.relatedKey]) {
                id key = [related databaseValueForColumn:relation.relatedKey];
                if (!key) continue;
                NSString *keyString = KamoORMKeyString(key);
                if (!grouped[keyString]) grouped[keyString] = [NSMutableArray new];
                [grouped[keyString] addObject:related];
            }
        }

        for (KamoModel *model in models) {
            id key = [model databaseValueForColumn:relation.parentKey];
            NSArray *matches = key ? grouped[KamoORMKeyString(key)] : nil;
            if (relation.type == KamoORMRelationHasMany) {
                [model setPreloaded:matches ? [matches copy] : @[] forRelation:name];
            } else {
                [model setPreloaded:matches.firstObject forRelation:name];
            }
        }
    }
}

@end

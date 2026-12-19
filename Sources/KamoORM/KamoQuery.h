#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoRenderable.h>
#import <KamoORM/KamoDatabase.h>

NS_ASSUME_NONNULL_BEGIN

@class KamoQuery;

/// One page of results with its pagination metadata. JSON form (Lucid's):
/// {"meta": {"total", "perPage", "currentPage", "lastPage", "firstPage"}, "data": [...]}.
/// Fast enumeration iterates `items`.
@interface KamoPaginator<__covariant ObjectType> : NSObject <KamoJSONRepresentable, NSFastEnumeration>
@property (nonatomic, copy, readonly) NSArray<ObjectType> *items;
@property (nonatomic, readonly) NSInteger total;
@property (nonatomic, readonly) NSInteger perPage;
@property (nonatomic, readonly) NSInteger currentPage;
/// At least 1, even when there are no rows.
@property (nonatomic, readonly) NSInteger lastPage;
@property (nonatomic, readonly) NSInteger firstPage;
@property (nonatomic, readonly) BOOL hasMorePages;
/// YES when there is more than one page.
@property (nonatomic, readonly) BOOL hasPages;
@property (nonatomic, readonly, getter=isEmpty) BOOL empty;
@property (nonatomic, readonly) NSUInteger count;

- (instancetype)initWithItems:(NSArray<ObjectType> *)items
                        total:(NSInteger)total
                      perPage:(NSInteger)perPage
                  currentPage:(NSInteger)currentPage NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

/// A SELECT/UPDATE/DELETE builder. Builder methods mutate the query and
/// return it, so they chain. Results are model instances when the query comes
/// from a model (`[Post query]`), NSDictionary rows otherwise.
///
/// Column names accept `col`, `table.col`, `table.*`, `*` and `col as alias`
/// (in select:); anything else raises NSInvalidArgumentException. Values are
/// always bound as parameters. Raw SQL is only accepted by the *Raw methods.
///
/// Terminal methods raise a KamoDatabaseException (see KamoDatabase.h) when
/// the statement fails. A query is not thread-safe; build and run it on one
/// thread (its database is).
@interface KamoQuery<__covariant ObjectType> : NSObject <NSCopying>

/// A query on `table` using the default database.
+ (instancetype)table:(NSString *)table;
+ (instancetype)table:(NSString *)table database:(KamoDatabase *)database;
/// A query returning instances of `modelClass` (a KamoModel subclass).
+ (instancetype)queryWithModel:(Class)modelClass;

@property (nonatomic, copy, readonly) NSString *tableName;
@property (nonatomic, strong, readonly) KamoDatabase *database;
@property (nonatomic, readonly, nullable) Class modelClass;

#pragma mark Select

/// Replaces the selected columns (default `table.*`).
- (instancetype)select:(NSArray<NSString *> *)columns;
/// Adds a raw expression to the select list: @"COUNT(*) AS total". Like
/// select:, it replaces the default `table.*`; keep the columns with
/// [[query select:@[@"posts.*"]] selectRaw:...].
- (instancetype)selectRaw:(NSString *)expression;

#pragma mark Conditions

/// `column = value`; nil or NSNull become `column IS NULL`.
- (instancetype)where:(NSString *)column equals:(nullable id)value;
/// `op` is one of = == != <> < <= > >= like, not like, glob, is, is not.
- (instancetype)where:(NSString *)column op:(NSString *)op value:(nullable id)value;
- (instancetype)orWhere:(NSString *)column equals:(nullable id)value;
- (instancetype)orWhere:(NSString *)column op:(NSString *)op value:(nullable id)value;
/// An empty array matches nothing (whereNotIn: matches everything).
- (instancetype)whereIn:(NSString *)column values:(NSArray *)values;
- (instancetype)whereNotIn:(NSString *)column values:(NSArray *)values;
- (instancetype)orWhereIn:(NSString *)column values:(NSArray *)values;
- (instancetype)whereNull:(NSString *)column;
- (instancetype)whereNotNull:(NSString *)column;
- (instancetype)orWhereNull:(NSString *)column;
- (instancetype)orWhereNotNull:(NSString *)column;
/// Parenthesized conditions: the block receives a query to add them to.
- (instancetype)whereGroup:(NS_NOESCAPE void (^)(KamoQuery *group))block;
- (instancetype)orWhereGroup:(NS_NOESCAPE void (^)(KamoQuery *group))block;
/// Raw condition with `?` placeholders: whereRaw:@"length(title) > ?" params:@[@3].
- (instancetype)whereRaw:(NSString *)sql params:(nullable NSArray *)params;
- (instancetype)orWhereRaw:(NSString *)sql params:(nullable NSArray *)params;

#pragma mark Joins, order, limits

/// INNER JOIN `table` ON first = second (both column names).
- (instancetype)join:(NSString *)table on:(NSString *)first equals:(NSString *)second;
- (instancetype)leftJoin:(NSString *)table on:(NSString *)first equals:(NSString *)second;

- (instancetype)orderBy:(NSString *)column;
/// `direction` is "asc" or "desc" (any case).
- (instancetype)orderBy:(NSString *)column direction:(NSString *)direction;
- (instancetype)orderByDesc:(NSString *)column;
- (instancetype)limit:(NSInteger)limit;
- (instancetype)offset:(NSInteger)offset;
/// limit + offset for a 1-based page.
- (instancetype)forPage:(NSInteger)page perPage:(NSInteger)perPage;

#pragma mark Eager loading (model queries)

/// Loads a relationship for every result in one extra query. `relation` is
/// the name of a model method returning a relationship query (see
/// -[KamoModel hasMany:]); "posts.comments" also loads the posts' comments.
- (instancetype)preload:(NSString *)relation;
/// Same, with extra constraints on the related query (for a dotted name, on
/// its last relation: "author.profile" constrains the profiles). A limit or
/// offset applies to each parent: [q limit:3] loads up to 3 rows per parent.
- (instancetype)preload:(NSString *)relation query:(nullable void (^)(KamoQuery *query))block;

#pragma mark Running

- (NSArray<ObjectType> *)all;
- (nullable ObjectType)first;
/// Raises KamoAbort(404) when there is no row.
- (ObjectType)firstOrFail;
/// COUNT(*) of the matching rows (ignores select, order, limit and offset).
- (NSInteger)count;
- (BOOL)exists;
/// Values of one column, in order (NSNull for NULL).
- (NSArray *)pluck:(NSString *)column;
/// `page` is 1-based; page and perPage are clamped to at least 1.
- (KamoPaginator<ObjectType> *)paginate:(NSInteger)page perPage:(NSInteger)perPage;

/// UPDATE the matching rows (joins, order and limit are ignored). Keys are
/// column names (or property names for model queries). Returns rows changed.
/// Bypasses model hooks and timestamps.
- (NSInteger)update:(NSDictionary<NSString *, id> *)values;
/// DELETE the matching rows; returns rows deleted. Bypasses model hooks.
- (NSInteger)delete;
/// INSERT one row; returns its rowid. Bypasses model hooks and timestamps.
- (NSNumber *)insert:(NSDictionary<NSString *, id> *)values;

/// The SELECT statement -all would run, and its parameters.
@property (nonatomic, readonly) NSString *SQL;
@property (nonatomic, readonly) NSArray *bindings;

@end

NS_ASSUME_NONNULL_END

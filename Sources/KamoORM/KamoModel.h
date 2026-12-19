#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoRenderable.h>
#import <KamoORM/KamoDatabase.h>
#import <KamoORM/KamoQuery.h>

NS_ASSUME_NONNULL_BEGIN

/// Active Record base class.
///
/// Every read-write `@property` declared by a subclass (or its superclasses
/// below KamoModel) is a column; the camelCase property name maps to a
/// snake_case column (`userId` <-> `user_id`). Supported property types:
/// NSString, NSNumber, C numbers (NSInteger, int, long, double, float...),
/// BOOL, NSDate (ISO-8601 text), NSData (blob), NSDictionary and NSArray
/// (JSON text), `id` (stored as is). Readonly properties and other types are
/// ignored. Prefer NSNumber over C numbers for columns that rely on a database
/// default, since a C number is always written (0 when never set).
///
///     @interface Post : KamoModel
///     @property (nonatomic, strong, nullable) NSNumber *id;
///     @property (nonatomic, copy, nullable) NSString *title;
///     @property (nonatomic, strong, nullable) NSDate *createdAt;
///     @property (nonatomic, strong, nullable) NSDate *updatedAt;
///     @end
///
/// `createdAt` / `updatedAt` NSDate properties, when declared, are set
/// automatically (createdAt on insert, updatedAt on every write).
///
/// Instances are not thread-safe; share the database, not model objects.
@interface KamoModel : NSObject <KamoJSONRepresentable>

#pragma mark Configuration (override in subclasses)

/// Default: pluralized snake case of the class name (Post -> posts,
/// BlogPost -> blog_posts, Category -> categories, Person -> people).
+ (NSString *)tableName;
/// Default: @"id". Integer keys left nil are filled from the rowid on insert.
+ (NSString *)primaryKey;
/// Property (or column) names -fill: may assign. Default nil: every column
/// except the primary key, createdAt and updatedAt. Declare it for models
/// filled from request input.
+ (nullable NSArray<NSString *> *)fillable;
/// Property (or column) names left out of -JSONRepresentation. Default @[].
+ (NSArray<NSString *> *)hidden;
/// Read-write properties that are not columns. Default @[].
+ (NSArray<NSString *> *)ignoredProperties;
/// Default: [KamoDatabase defaultDatabase].
+ (KamoDatabase *)database;

/// Column names, in declaration order (introspected once, then cached).
+ (NSArray<NSString *> *)columns;

#pragma mark Finding

+ (KamoQuery *)query;
/// Finds by primary key; an NSString key such as a route param is accepted.
+ (nullable instancetype)find:(id)primaryKeyValue;
/// Raises KamoAbort(404) when the row does not exist.
+ (instancetype)findOrFail:(id)primaryKeyValue;
/// First row where `column` = `value` (`column` may be a property name).
+ (nullable instancetype)findBy:(NSString *)column value:(nullable id)value;
+ (instancetype)findByOrFail:(NSString *)column value:(nullable id)value;
+ (NSArray *)all;

#pragma mark Creating and filling

/// New unsaved instance filled with -fill:.
- (instancetype)initWithAttributes:(NSDictionary<NSString *, id> *)attributes;
/// initWithAttributes: + save:. Returns nil (and sets error) if saving fails.
+ (nullable instancetype)create:(NSDictionary<NSString *, id> *)attributes error:(NSError **)error;

/// Assigns the given keys (property or column names) when they are fillable;
/// other keys are ignored. Values are converted to the property type
/// ("12" -> 12, "on"/"true"/"1" -> YES for BOOL, ISO strings -> NSDate...).
- (void)fill:(NSDictionary<NSString *, id> *)attributes;

#pragma mark Persistence

/// INSERT or UPDATE (only changed columns). Nothing is written, and no hook
/// runs, when the model is persisted and not dirty. Runs hooks; reloads the
/// row after an insert so database defaults are visible.
- (BOOL)save:(NSError **)error;
- (BOOL)delete:(NSError **)error;
/// Reloads the columns from the database (error KamoDatabaseErrorNotFound if
/// the row is gone).
- (BOOL)refresh:(NSError **)error;

/// YES once loaded from or written to the database (NO again after delete:).
@property (nonatomic, readonly) BOOL isPersisted;
@property (nonatomic, readonly) BOOL isDeleted;
@property (nonatomic, readonly, nullable) id primaryKeyValue;

/// YES when a column differs from the last loaded/saved value (always YES
/// for a new model with at least one value).
@property (nonatomic, readonly) BOOL isDirty;
- (BOOL)isDirty:(NSString *)propertyOrColumn;
/// Changed columns: column name -> current value (NSNull for nil).
@property (nonatomic, readonly) NSDictionary<NSString *, id> *dirtyAttributes;

/// Every column: column name -> current value (NSNull for nil).
@property (nonatomic, readonly) NSDictionary<NSString *, id> *attributes;
/// Value of a column/property, or of an extra selected column (aggregates,
/// joined columns) that has no property. nil if unknown.
- (nullable id)attribute:(NSString *)name;
/// Selected values that are not columns of the model.
@property (nonatomic, readonly) NSDictionary<NSString *, id> *extras;

#pragma mark Hooks (override; the default implementations do nothing)

/// Order: beforeSave -> beforeCreate/beforeUpdate -> write ->
/// afterCreate/afterUpdate -> afterSave (none of them when save: has nothing
/// to write); beforeDelete -> DELETE -> afterDelete. Raise from a hook to
/// fail: save:/delete: return NO with a KamoDatabaseErrorException error
/// carrying the reason (a before hook stops the write; an after hook runs once
/// the row is written, which stays). KamoAbort() still ends the request.

- (void)beforeSave;
- (void)afterSave;
- (void)beforeCreate;
- (void)afterCreate;
- (void)beforeUpdate;
- (void)afterUpdate;
- (void)beforeDelete;
- (void)afterDelete;

#pragma mark Relationships

/// Use these in methods that name the relationship:
///     - (KamoQuery<Post *> *)posts { return [self hasMany:Post.class]; }
///     - (KamoQuery<User *> *)author { return [self belongsTo:User.class foreignKey:@"user_id"]; }
/// Default foreign key: `<snake owner class>_id` on the related table for
/// hasMany/hasOne, `<snake related class>_id` on this table for belongsTo.
/// Extra constraints added in the method also apply when preloading.
- (KamoQuery *)hasMany:(Class)related;
- (KamoQuery *)hasMany:(Class)related foreignKey:(NSString *)foreignKey;
- (KamoQuery *)hasMany:(Class)related foreignKey:(NSString *)foreignKey localKey:(NSString *)localKey;
- (KamoQuery *)hasOne:(Class)related;
- (KamoQuery *)hasOne:(Class)related foreignKey:(NSString *)foreignKey;
- (KamoQuery *)hasOne:(Class)related foreignKey:(NSString *)foreignKey localKey:(NSString *)localKey;
- (KamoQuery *)belongsTo:(Class)related;
- (KamoQuery *)belongsTo:(Class)related foreignKey:(NSString *)foreignKey;
- (KamoQuery *)belongsTo:(Class)related foreignKey:(NSString *)foreignKey ownerKey:(NSString *)ownerKey;

/// Loads a relationship onto this instance (like -[KamoQuery preload:]).
- (void)load:(NSString *)relation;
/// A loaded relationship: NSArray for hasMany, the model or nil for
/// hasOne/belongsTo. nil if not loaded.
- (nullable id)preloaded:(NSString *)relation;
- (BOOL)isPreloaded:(NSString *)relation;

#pragma mark Serialization

/// Columns keyed by column name, minus +hidden, plus preloaded relationships
/// (keyed by snake_case relation name). NSDate -> ISO-8601 string, NSData ->
/// base64 string, nil -> NSNull, BOOL properties -> true/false.
- (id)JSONRepresentation;

@end

NS_ASSUME_NONNULL_END

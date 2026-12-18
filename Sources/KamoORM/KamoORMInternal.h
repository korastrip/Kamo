// Internal to KamoORM: not part of the public API and not imported by the
// umbrella header. It is installed only because every header of a module is.
#import <Foundation/Foundation.h>
#import <KamoORM/KamoDatabase.h>
#import <KamoORM/KamoQuery.h>
#import <KamoORM/KamoModel.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark Names

/// "BlogPost" -> "blog_post", "userID" -> "user_id", "HTTPRequest" -> "http_request".
NSString *KamoORMSnakeCase(NSString *name);
/// Pluralizes the last snake_case word: "blog_post" -> "blog_posts".
NSString *KamoORMPluralize(NSString *word);
BOOL KamoORMIsIdentifier(NSString *name);
/// Validates and quotes one identifier ("posts" -> "\"posts\""); raises
/// NSInvalidArgumentException otherwise.
NSString *KamoORMQuoteName(NSString *name);
/// Validates and quotes `col`, `table.col`, `table.*`, `*`, and, when
/// `allowAlias` is YES, `expr as alias`.
NSString *KamoORMQuoteColumn(NSString *column, BOOL allowAlias);
/// SQL literal for DDL defaults (NSString, NSNumber, NSNull, NSDate).
NSString *KamoORMSQLLiteral(id _Nullable value);
/// Stable dictionary key for matching foreign key values (12 vs "12").
NSString *KamoORMKeyString(id value);

void KamoORMDatabaseSetRootPathProvider(NSString *_Nullable (^_Nullable provider)(void));

#pragma mark Relations

typedef NS_ENUM(NSInteger, KamoORMRelationType) {
    KamoORMRelationHasMany,
    KamoORMRelationHasOne,
    KamoORMRelationBelongsTo,
};

/// Describes a relationship query. For hasMany/hasOne, `relatedKey` is the
/// foreign key on the related table and `parentKey` the local key; for
/// belongsTo, `relatedKey` is the owner key on the related table and
/// `parentKey` the foreign key on the parent.
@interface KamoORMRelation : NSObject
@property (nonatomic) KamoORMRelationType type;
@property (nonatomic, strong) Class relatedClass;
@property (nonatomic, copy) NSString *relatedKey;
@property (nonatomic, copy) NSString *parentKey;
@end

@interface KamoQuery ()
@property (nonatomic, strong, nullable) KamoORMRelation *relation;
/// Adds `relatedKey = value` and marks it as the relation's own constraint,
/// which preloading replaces by a whereIn.
- (void)addRelationConstraint:(NSString *)column value:(nullable id)value;
/// Loads one relationship (dotted names allowed) onto already fetched models.
- (void)preloadRelation:(NSString *)relation onto:(NSArray<KamoModel *> *)models;
@end

@interface KamoModel ()
+ (instancetype)modelFromRow:(NSDictionary<NSString *, id> *)row;
/// Current value of a column (or property) converted for binding; nil if NULL.
- (nullable id)databaseValueForColumn:(NSString *)column;
- (void)setPreloaded:(nullable id)value forRelation:(NSString *)relation;
/// Maps a property or column name to the column name; nil if unknown.
+ (nullable NSString *)columnForName:(NSString *)name;
/// Calls the relationship method `name` on a blank instance; raises if it is
/// not a method returning a relationship query.
+ (KamoQuery *)relationQueryNamed:(NSString *)name;
@end

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>
#import <KamoORM/KamoDatabase.h>

NS_ASSUME_NONNULL_BEGIN

/// One column being defined. Modifiers return the builder so they chain:
///     [[[table integer:@"user_id"] references:@"users.id"] onDelete:@"cascade"];
/// Columns are NOT NULL unless `nullable` is applied.
@interface KamoColumnBuilder : NSObject
@property (nonatomic, copy, readonly) NSString *name;
/// The declared type: INTEGER, BIGINT, VARCHAR(255)... bigIncrements columns
/// say BIGINT, but are written as INTEGER PRIMARY KEY AUTOINCREMENT, the only
/// form SQLite accepts for an auto-incremented rowid (already 64-bit).
@property (nonatomic, copy, readonly) NSString *type;
- (instancetype)nullable;
- (instancetype)notNullable;
/// NSString, NSNumber (booleans become 0/1), NSDate or NSNull.
- (instancetype)defaultTo:(nullable id)value;
/// Raw SQL default expression, e.g. @"CURRENT_TIMESTAMP".
- (instancetype)defaultToRaw:(NSString *)expression;
- (instancetype)unique;
/// Creates an index named <table>_<column>_index.
- (instancetype)index;
- (instancetype)primary;
/// "users.id" (or "users" for users.id).
- (instancetype)references:(NSString *)tableAndColumn;
/// cascade, set null, restrict, no action, set default (any case).
- (instancetype)onDelete:(NSString *)action;
- (instancetype)onUpdate:(NSString *)action;
@end

/// Collects the columns and constraints of a table in createTable:/alterTable:.
@interface KamoTableBuilder : NSObject

@property (nonatomic, copy, readonly) NSString *tableName;

/// INTEGER PRIMARY KEY AUTOINCREMENT (an alias of the rowid).
- (KamoColumnBuilder *)increments:(NSString *)name;
/// Type BIGINT, for code that reads the schema or targets other databases;
/// the SQL is the same as increments: (SQLite's rowid is 64-bit either way).
- (KamoColumnBuilder *)bigIncrements:(NSString *)name;
/// VARCHAR(255) (SQLite does not enforce the length).
- (KamoColumnBuilder *)string:(NSString *)name;
- (KamoColumnBuilder *)string:(NSString *)name length:(NSUInteger)length;
- (KamoColumnBuilder *)text:(NSString *)name;
- (KamoColumnBuilder *)integer:(NSString *)name;
- (KamoColumnBuilder *)bigInteger:(NSString *)name;
/// Stored as 0/1.
- (KamoColumnBuilder *)boolean:(NSString *)name;
- (KamoColumnBuilder *)float:(NSString *)name;
- (KamoColumnBuilder *)double:(NSString *)name;
/// DECIMAL(8, 2).
- (KamoColumnBuilder *)decimal:(NSString *)name;
- (KamoColumnBuilder *)decimal:(NSString *)name precision:(NSUInteger)precision scale:(NSUInteger)scale;
/// Dates are stored as ISO-8601 text.
- (KamoColumnBuilder *)date:(NSString *)name;
- (KamoColumnBuilder *)datetime:(NSString *)name;
- (KamoColumnBuilder *)timestamp:(NSString *)name;
/// JSON text (TEXT affinity, so values are never coerced to numbers).
- (KamoColumnBuilder *)json:(NSString *)name;
- (KamoColumnBuilder *)blob:(NSString *)name;
- (KamoColumnBuilder *)uuid:(NSString *)name;
/// Nullable created_at and updated_at DATETIME columns.
- (void)timestamps;

/// Table constraints / indexes over several columns.
- (void)primary:(NSArray<NSString *> *)columns;
- (void)unique:(NSArray<NSString *> *)columns;
- (void)index:(NSArray<NSString *> *)columns;
- (void)index:(NSArray<NSString *> *)columns name:(nullable NSString *)name;

#pragma mark alterTable: only

- (void)renameColumn:(NSString *)from to:(NSString *)to;
/// Needs SQLite 3.35 or later.
- (void)dropColumn:(NSString *)name;
/// Drops the index index:/unique: created for these columns.
- (void)dropIndex:(NSArray<NSString *> *)columns;
- (void)dropIndexNamed:(NSString *)name;

@end

/// Schema changes, run immediately. Failures raise KamoDatabaseException
/// (invalid definitions raise NSInvalidArgumentException); the migrator
/// rolls the migration back and reports the error.
@interface KamoSchemaBuilder : NSObject

- (instancetype)initWithDatabase:(KamoDatabase *)database NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// For data changes inside a migration.
@property (nonatomic, strong, readonly) KamoDatabase *database;

- (void)createTable:(NSString *)name with:(NS_NOESCAPE void (^)(KamoTableBuilder *table))block;
- (void)createTableIfNotExists:(NSString *)name with:(NS_NOESCAPE void (^)(KamoTableBuilder *table))block;
/// Adds columns, renames/drops columns, adds/drops indexes. SQLite cannot add
/// a PRIMARY KEY or UNIQUE column, nor a NOT NULL column without a non-null
/// default: those raise NSInvalidArgumentException. Use unique:/index: for
/// indexes. Changing a column type means creating a new table and copying.
- (void)alterTable:(NSString *)name with:(NS_NOESCAPE void (^)(KamoTableBuilder *table))block;
- (void)dropTable:(NSString *)name;
- (void)dropTableIfExists:(NSString *)name;
- (void)renameTable:(NSString *)from to:(NSString *)to;

- (BOOL)hasTable:(NSString *)name;
- (BOOL)hasColumn:(NSString *)column inTable:(NSString *)table;

/// Raw SQL, e.g. triggers or views.
- (void)raw:(NSString *)sql;
- (void)raw:(NSString *)sql params:(nullable NSArray *)params;

@end

NS_ASSUME_NONNULL_END

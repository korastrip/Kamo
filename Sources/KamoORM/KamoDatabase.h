#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Error domain for database failures. `code` is the SQLite result code
/// (SQLITE_CONSTRAINT, SQLITE_ERROR...) or one of the KamoDatabaseError values.
extern NSErrorDomain const KamoDatabaseErrorDomain;
/// userInfo key holding the SQL that failed.
extern NSString *const KamoDatabaseSQLKey;

typedef NS_ENUM(NSInteger, KamoDatabaseError) {
    /// A parameter of an unsupported class was passed.
    KamoDatabaseErrorUnsupportedParameter = 1000,
    /// The connection was closed.
    KamoDatabaseErrorClosed = 1001,
    /// A transaction block returned NO.
    KamoDatabaseErrorRolledBack = 1002,
    /// A model row was not found (refresh, update of a deleted row).
    KamoDatabaseErrorNotFound = 1003,
    /// A model hook or migration raised; userInfo has the exception reason.
    KamoDatabaseErrorException = 1004,
};

/// Name of exceptions raised by the query builder and models when a
/// statement fails. userInfo[NSUnderlyingErrorKey] is the NSError.
extern NSExceptionName const KamoDatabaseExceptionName;

/// A SQLite connection.
///
/// Thread safety: one connection, guarded by a recursive lock. Every call is
/// serialized; a transaction block holds the lock until it returns, so other
/// threads never see or interleave with an open transaction, and calls made
/// from inside the block (on the same thread) simply re-enter. Do not wait,
/// inside a transaction, for work that itself uses the database on another
/// thread: it would deadlock.
///
/// The connection uses WAL journaling, `PRAGMA foreign_keys = ON` and a 5 s
/// busy timeout (other processes, e.g. `migration:run` while the server runs).
///
/// Values bound to `?` placeholders: NSString, NSNumber (integers, doubles,
/// booleans as 0/1), NSData (blob), NSNull or a missing value (NULL), NSDate
/// (ISO-8601 UTC text, see KamoDateToString), NSDictionary/NSArray (JSON text).
/// Rows are dictionaries mapping column names to NSNumber, NSString, NSData or
/// NSNull.
@interface KamoDatabase : NSObject

+ (nullable instancetype)databaseWithPath:(NSString *)path error:(NSError **)error;

/// Opens (creating if needed) the database at `path`; ":memory:" for an
/// in-memory database. The parent directory is created if missing.
- (nullable instancetype)initWithPath:(NSString *)path error:(NSError **)error NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

@property (nonatomic, copy, readonly) NSString *path;

#pragma mark Default database

/// The database used by models and `[KamoQuery table:]`. If none was set,
/// it is opened on first use from DB_PATH (default "database/app.sqlite3"),
/// resolved against +defaultRootPath. Raises KamoDatabaseException if it
/// cannot be opened.
+ (KamoDatabase *)defaultDatabase;
+ (void)setDefaultDatabase:(nullable KamoDatabase *)database;

/// Directory a relative DB_PATH is resolved against. Defaults to the current
/// directory; KamoORM sets it to app.rootPath.
+ (NSString *)defaultRootPath;
+ (void)setDefaultRootPath:(nullable NSString *)rootPath;

/// The absolute path +defaultDatabase opens (DB_PATH resolved against the root).
+ (NSString *)defaultDatabasePath;

#pragma mark Statements

/// Runs one statement that returns no rows (INSERT, UPDATE, DDL...).
- (BOOL)execute:(NSString *)sql params:(nullable NSArray *)params error:(NSError **)error;

/// Runs one statement and returns every row.
- (nullable NSArray<NSDictionary<NSString *, id> *> *)query:(NSString *)sql
                                                     params:(nullable NSArray *)params
                                                      error:(NSError **)error;

/// Runs an INSERT and returns the new rowid, read atomically with the insert.
- (nullable NSNumber *)insert:(NSString *)sql params:(nullable NSArray *)params error:(NSError **)error;

/// Runs an UPDATE/DELETE and returns the number of rows changed (-1 on error).
- (NSInteger)update:(NSString *)sql params:(nullable NSArray *)params error:(NSError **)error;

/// Runs several `;`-separated statements without parameters.
- (BOOL)executeScript:(NSString *)sql error:(NSError **)error;

#pragma mark Transactions

/// Runs `block` in a transaction: commits if it returns YES, rolls back if it
/// returns NO or raises (the exception is re-raised after the rollback).
/// Nested calls use savepoints. Returns YES once committed. On NO, `error` is
/// KamoDatabaseErrorRolledBack when the block returned NO (the block cannot
/// pass its own error through: keep it in a __block variable), or SQLite's
/// error when BEGIN or COMMIT failed (the transaction is then rolled back).
- (BOOL)transaction:(NS_NOESCAPE BOOL (^)(KamoDatabase *db))block error:(NSError **)error;

/// Runs `block` while holding the connection lock, so several calls happen
/// back to back without other threads in between (e.g. execute + changes).
- (void)withLock:(NS_NOESCAPE void (^)(KamoDatabase *db))block;

@property (nonatomic, readonly) BOOL inTransaction;

/// Rowid of the last INSERT on this connection. With several threads, read it
/// inside -withLock: or use -insert:params:error: instead.
@property (nonatomic, readonly) int64_t lastInsertRowId;
/// Rows changed by the last statement on this connection (same caveat).
@property (nonatomic, readonly) NSInteger changes;

/// Finalizes statements and closes the connection. Later calls fail with
/// KamoDatabaseErrorClosed. Called automatically on dealloc.
- (void)close;

#pragma mark Introspection

- (BOOL)tableExists:(NSString *)table;
/// Column names of `table`, in order (empty if the table does not exist).
- (NSArray<NSString *> *)columnsOfTable:(NSString *)table;
/// User tables (no sqlite_* tables).
- (NSArray<NSString *> *)tableNames;

@end

/// ISO-8601 UTC with milliseconds: "2026-12-18T12:00:00.000Z".
NSString *KamoDateToString(NSDate *date);
/// Parses "2026-12-18T12:00:00Z", "...00.123Z", "...+02:00", "2026-12-18 12:00:00"
/// (SQLite CURRENT_TIMESTAMP, UTC) and "2026-12-18". nil if not a date.
NSDate *_Nullable KamoDateFromString(NSString *string);

/// Raises a KamoDatabaseException wrapping `error`.
void KamoRaiseDatabaseError(NSError *_Nullable error) __attribute__((noreturn));

NS_ASSUME_NONNULL_END

# KamoORM contract

Lucid-like ORM on SQLite. `#import <KamoORM/KamoORM.h>`, link `Kamo::KamoORM`
(or the `Kamo` umbrella). Depends on KamoCore only (KamoAbort, KamoEnv,
command registration).

## Setup (main.m)

```objc
KamoApplication *app = [KamoApplication new];
[KamoORM registerCommandsWithApplication:app];   // commands + default database
return [app runWithArguments:NSProcessInfo.processInfo.arguments];
```

`registerCommandsWithApplication:` registers the commands below and makes the
default database resolve `DB_PATH` (default `database/app.sqlite3`) relative
to `app.rootPath`, read when the database is first used. An absolute `DB_PATH`
is used as is; `:memory:` works. The parent directory is created if needed.

| Command                         | Effect |
|---------------------------------|--------|
| `migration:run`                 | run pending migrations as a new batch |
| `migration:rollback [--force]`  | roll back the last batch |
| `migration:status`              | list migrations: name, batch, ran/pending/missing |
| `migration:reset [--force]`     | roll back every batch |
| `migration:fresh [--seed] [--force]` | drop every table, run all migrations (then seeders) |
| `db:seed [SeederClass ...] [--force]` | run all seeders (sorted by class name) or the named ones |

Commands write through `app.terminal`, Artisan style, and return 0 on
success, 1 on failure (an `ERROR` badge on stderr, with the SQL when there is
one):

```
  INFO  Running migrations.

  Migration_20261218120000_CreateUsers ........................... 4ms DONE
```

`migration:run` (heading `Running migrations.`, or `INFO  Nothing to
migrate.`), `migration:rollback` / `migration:reset` (`Rolling back
migrations.` / `Nothing to roll back.`), `migration:fresh` (`Preparing
database.`, a `Dropping all tables` row, then as run), `db:seed` (`Seeding
database.`, one row per seeder; `No seeders found.`), `migration:status`
(`Migration name ..... Batch / Status`, then `[1] Ran`, `Pending` or
`[1] Missing` per migration; `No migrations found.`). With `KAMO_ENV=production`, rollback/reset/fresh
and `db:seed` refuse to run without `--force`.

## KamoDatabase

One writer connection guarded by a recursive lock: writes are serialized, a
transaction block holds the lock for its whole duration, and calls made from
inside the block on the same thread re-enter it. Plain SELECTs from other
threads run on a pool of read-only connections (`readConnectionLimit`,
default 4), in parallel, and see committed data only. Inside `withLock:` or a
transaction, reads use the writer. `:memory:` databases have no readers. WAL,
`foreign_keys=ON`, busy timeout 5 s.

```objc
KamoDatabase *db = [KamoDatabase databaseWithPath:@"/tmp/app.sqlite3" error:&error];
[KamoDatabase setDefaultDatabase:db];          // or let it open DB_PATH lazily
KamoDatabase *def = [KamoDatabase defaultDatabase];

[db execute:@"UPDATE posts SET views = views + 1 WHERE id = ?" params:@[@1] error:&error];
NSArray<NSDictionary *> *rows = [db query:@"SELECT * FROM posts WHERE id = ?" params:@[@1] error:&error];
NSNumber *rowId = [db insert:@"INSERT INTO tags (name) VALUES (?)" params:@[@"objc"] error:&error];

[db transaction:^BOOL(KamoDatabase *db) {
    // return NO (or raise) to roll back; nested calls use savepoints
    return YES;
} error:&error];
```

`transaction:error:` returns YES once committed. A block that returns NO gives
the error `KamoDatabaseErrorRolledBack`; a failed `BEGIN` or `COMMIT` gives
SQLite's error, after a rollback. A block that raises is rolled back and the
exception re-raised. To hand back the block's own error, use
`transactionWithErrorBlock:error:`, whose block also receives an `NSError **`:

```objc
[db transactionWithErrorBlock:^BOOL(KamoDatabase *db, NSError **blockError) {
    return [db execute:@"UPDATE accounts SET balance = balance - 10 WHERE id = ?" params:@[@1] error:blockError];
} error:&error];   // error is the UPDATE's error, not KamoDatabaseErrorRolledBack
```

Bound values: `NSString`, `NSNumber` (integer, double, bool -> 0/1), `NSData`
(blob), `NSNull`/nil (NULL), `NSDate` (ISO-8601 UTC text
`2026-12-18T12:00:00.000Z`), `NSDictionary`/`NSArray` (JSON text). Rows map
SQLite types to `NSNumber`, `NSString`, `NSData`, `NSNull`.

Errors: methods taking `NSError **` return NO/nil with domain
`KamoDatabaseErrorDomain` and the SQLite (extended) result code, e.g.
`error.code & 0xff == SQLITE_CONSTRAINT` (19) for a unique or foreign key
violation, or a `KamoDatabaseError` value (`...NotFound` when a model row is
gone, `...RolledBack`, `...UnsupportedParameter`, `...Exception`). The query builder and
model finders raise `KamoDatabaseException` (an NSException) instead; the
application turns it into a 500.

## KamoQuery

```objc
KamoQuery<Post *> *q = [[[[Post query] where:@"published" equals:@YES]
                          where:@"views" op:@">" value:@10]
                         orderBy:@"created_at" direction:@"desc"];
NSArray<Post *> *posts = [q all];
Post *first = [[Post query] first];
NSInteger n = [[[Post query] whereNull:@"deleted_at"] count];

[[Post query] whereGroup:^(KamoQuery *g) {
    [[g where:@"status" equals:@"draft"] orWhere:@"user_id" equals:@3];
}];

// Without a model: rows are NSDictionary
NSArray<NSDictionary *> *rows = [[[KamoQuery table:@"posts"] select:@[@"id", @"title"]] all];

KamoPaginator<Post *> *page = [[Post query] paginate:2 perPage:20];
page.items; page.total; page.perPage; page.currentPage; page.lastPage;
```

Conditions: `where:equals:` (nil/NSNull -> `IS NULL`), `where:op:value:`
(`= != <> < <= > >= like not like glob`), `orWhere:equals:`,
`orWhere:op:value:`, `whereIn:values:`, `whereNotIn:values:`, `orWhereIn:values:`,
`whereNull:`, `whereNotNull:`, `orWhereNull:`, `orWhereNotNull:`,
`whereGroup:`, `orWhereGroup:`, `whereRaw:params:`.
Other clauses: `select:`, `selectRaw:`, `join:on:equals:`, `leftJoin:on:equals:`,
`orderBy:`, `orderBy:direction:`, `orderByDesc:`, `limit:`, `offset:`,
`forPage:perPage:`, `preload:`, `preload:query:`.
Terminals: `all`, `first`, `firstOrFail` (404), `count`, `exists`, `pluck:`,
`paginate:perPage:`, `update:` (affected rows), `delete` (affected rows),
`insert:` (row id). `SQL` / `bindings` show the SELECT that would run.

Identifiers (`col`, `table.col`, `table.*`, `col as alias`) are validated and
quoted; anything else raises `NSInvalidArgumentException`. Values are always
bound. Raw SQL is only accepted by the `*Raw` methods.

`KamoPaginator` adopts `KamoJSONRepresentable`:
`{"meta": {"total", "perPage", "currentPage", "lastPage", "firstPage"}, "data": [...]}`
and `NSFastEnumeration` (iterates `items`).

## KamoModel

```objc
// app/Models/Post.h
#import <KamoORM/KamoORM.h>

@class User;

@interface Post : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *body;
@property (nonatomic) NSInteger views;
@property (nonatomic) BOOL published;
@property (nonatomic, strong, nullable) NSNumber *userId;          // column user_id
@property (nonatomic, copy, nullable) NSDictionary *metadata;      // JSON text
@property (nonatomic, strong, nullable) NSDate *createdAt;         // set on insert
@property (nonatomic, strong, nullable) NSDate *updatedAt;         // set on every save
- (KamoQuery<User *> *)author;
@end

// app/Models/Post.m
#import "Post.h"
#import "User.h"

@implementation Post
+ (NSArray<NSString *> *)fillable { return @[@"title", @"body", @"published"]; }
+ (NSArray<NSString *> *)hidden { return @[@"metadata"]; }
- (KamoQuery<User *> *)author { return [self belongsTo:User.class foreignKey:@"user_id"]; }
@end
```

Mapping: every read-write `@property` declared on a KamoModel subclass is a
column. Supported types: `NSString`, `NSNumber`, `NSInteger`/`long`/`int`/
`BOOL`/`double`/`float` (and other C numbers), `NSDate`, `NSData`,
`NSDictionary`/`NSArray` (JSON text), `id`. C `char` types are booleans
(that is what `BOOL` is on every platform). Other types and `readonly`
properties are ignored; list read-write non-column properties in
`+ignoredProperties`. Property `userId` <-> column `user_id`. Prefer
`NSNumber *` over C numbers for columns relying on a database default: a C
number is always written (0/NO when never set).
Defaults: `+tableName` = pluralized snake case of the class name (`Post` ->
`posts`, `BlogPost` -> `blog_posts`, `Category` -> `categories`, `Person` ->
`people`); `+primaryKey` = `@"id"`; `+fillable` = nil (every column except the
primary key and timestamps); `+hidden` = `@[]`; `+database` = the default
database. Override any of them.

```objc
Post *post = [Post find:@1];                       // nil if missing; accepts @"1"
Post *post = [Post findOrFail:[ctx param:@"id"]];  // KamoAbort(404)
User *user = [User findBy:@"email" value:email];
NSArray<Post *> *all = [Post all];

Post *post = [Post create:@{@"title": @"Hi"} error:&error];
Post *post = [[Post alloc] initWithAttributes:@{@"title": @"Hi"}];  // not saved
[post fill:request.body];          // only fillable keys; property or column names
post.title = @"New";
post.isDirty;  post.dirtyAttributes;  [post isDirty:@"title"];
[post save:&error];   [post refresh:&error];   [post delete:&error];
post.isPersisted;  [post attribute:@"posts_count"];  // extra selected columns
return post;  // JSONRepresentation: snake_case keys, hidden removed,
              // dates as ISO-8601, data as base64, preloaded relations included
```

Updates, `refresh:` and `delete:` target the row the model was loaded from
(or last saved to): changing `id` on a loaded model does not redirect them to
another row.

Hooks (override, call nothing): `beforeSave`, `afterSave`, `beforeCreate`,
`afterCreate`, `beforeUpdate`, `afterUpdate`, `beforeDelete`, `afterDelete`.
Order: beforeSave -> beforeCreate/beforeUpdate -> write -> afterCreate/afterUpdate
-> afterSave. `save:` on a persisted model with no changes writes nothing and
runs no hook. Raise from a hook to fail: `save:`/`delete:` return NO with a
`KamoDatabaseErrorException` error whose message carries the reason ("Post
beforeSave failed: title is required"). A before hook stops the write; an
after hook runs once the row is written, which stays. `KamoAbort()` raised in
a hook is not converted: it still ends the request.

### Relationships

Declare a method returning the helper's query:

```objc
- (KamoQuery<Post *> *)posts   { return [self hasMany:Post.class]; }           // posts.user_id = self.id
- (KamoQuery<Profile *> *)profile { return [self hasOne:Profile.class]; }      // profiles.user_id = self.id
- (KamoQuery<User *> *)author  { return [self belongsTo:User.class foreignKey:@"user_id"]; }
```

The relation's own condition is ANDed with everything you add as one group:
`[[[user posts] where:@"a" equals:x] orWhere:@"b" equals:y]` is
`user_id = ? AND (a = ? OR b = ?)`, so reads, `update:` and `delete` never
reach another owner's rows.

Default foreign keys: `hasMany`/`hasOne` -> `<snake owner class>_id` on the
related table; `belongsTo` -> `<snake related class>_id` on this table. Full
forms: `hasMany:foreignKey:localKey:`, `hasOne:foreignKey:localKey:`,
`belongsTo:foreignKey:ownerKey:`.

```objc
NSArray<Post *> *posts = [[user posts] all];
User *author = [[post author] first];

// Eager loading (one extra query per relation, no N+1)
NSArray<User *> *users = [[[User query] preload:@"posts"] all];
NSArray<Post *> *p = [users[0] preloaded:@"posts"];   // NSArray, or model/nil for hasOne/belongsTo
[[User query] preload:@"posts" query:^(KamoQuery *q) {  // constrain the related query;
    [[q orderByDesc:@"created_at"] limit:3];            // limit/offset apply per parent: 3 posts per user
}];
[post load:@"author"];                                 // lazy-load onto one instance
```

### Auth (KamoSecurity)

KamoORM does not depend on KamoSecurity. A user model adopts
`KamoAuthenticatable` itself and the provider uses the finders:
`[User find:identifier]`, `[User findBy:@"email" value:email]`.

## Migrations

File `database/migrations/Migration_<YYYYMMDDHHMMSS>_<Name>.m`, no header.
The class name equals the file name; migrations run in class-name order and
are discovered at runtime (every loaded subclass of `KamoMigration`), so the
files must be compiled into the app executable (not a static library without
`-ObjC`/`--whole-archive`).

```objc
#import <KamoORM/KamoORM.h>

@interface Migration_20261218120000_CreatePosts : KamoMigration
@end

@implementation Migration_20261218120000_CreatePosts

- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"posts" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [table string:@"title"];
        [[table text:@"body"] nullable];
        [[table boolean:@"published"] defaultTo:@NO];
        [[[[table integer:@"user_id"] references:@"users.id"] onDelete:@"cascade"] index];
        [[table json:@"metadata"] nullable];
        [table timestamps];
    }];
}

- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"posts"];
}

@end
```

Each migration runs in its own transaction together with its bookkeeping row
in `kamo_migrations` (`name`, `batch`, `migrated_at`). `KamoSchemaBuilder` calls
execute immediately and raise on error (the migrator rolls back and reports it).
`schema.database` is available for data changes.

Columns are `NOT NULL` unless `nullable`. Column types: `increments`,
`bigIncrements` (both INTEGER PRIMARY KEY AUTOINCREMENT in SQL, the only
auto-incremented rowid SQLite accepts, already 64-bit; `column.type` says
INTEGER or BIGINT), `string:` /
`string:length:`, `text`, `integer`, `bigInteger`, `boolean`, `float`,
`double`, `decimal:` / `decimal:precision:scale:`, `date`, `datetime`,
`timestamp`, `json`, `blob`, `uuid`; `timestamps` adds nullable `created_at`
and `updated_at`.
Modifiers (chainable): `nullable`, `notNullable`, `defaultTo:` (NSString,
NSNumber, NSNull), `defaultToRaw:` (e.g. `CURRENT_TIMESTAMP`), `unique`,
`index`, `primary`, `references:` (`@"users.id"`), `onDelete:` / `onUpdate:`
(`cascade`, `set null`, `restrict`, `no action`, `set default`).
Table level: `primary:@[...]`, `unique:@[...]`, `index:@[...]`.

`KamoSchemaBuilder`: `createTable:with:`, `createTableIfNotExists:with:`, `dropTable:`,
`dropTableIfExists:`, `renameTable:to:`, `alterTable:with:`, `hasTable:`,
`hasColumn:inTable:`, `raw:` / `raw:params:`.
`alterTable:` supports adding columns, `renameColumn:to:`, `dropColumn:`
(SQLite >= 3.35), `index:` and `dropIndex:`. SQLite cannot add a `UNIQUE` or
`PRIMARY KEY` column, and an added `NOT NULL` column needs a non-null default:
those raise. Changing a column type needs a new table + copy.

`KamoMigrator` (used by the commands): `initWithDatabase:` discovers
migrations, `initWithDatabase:migrations:` takes an explicit class list;
`run:`, `rollback:`, `reset:`, `fresh:` return the names they processed;
`dropAllTables:` is the first half of `fresh:`; `status` returns
`KamoMigrationStatus` objects. `progressHandler` (`name, finished, error`)
is called before and after each migration applied or rolled back, on the
calling thread (the commands print their rows from it).

## Seeders

File `database/seeders/<Name>Seeder.m`, no header, compiled into the app.

```objc
#import <KamoORM/KamoORM.h>
#import "../../app/Models/User.h"

@interface UserSeeder : KamoSeeder
@end

@implementation UserSeeder
- (void)run:(KamoDatabase *)db {
    [User create:@{@"email": @"admin@example.com"} error:NULL];
}
@end
```

`db:seed` runs every `KamoSeeder` subclass in class-name order (or only the
classes named on the command line), each in a transaction.

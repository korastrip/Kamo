#import "KamoSchemaBuilder.h"
#import "KamoORMInternal.h"

static NSString *KamoReferentialAction(NSString *action) {
    NSString *normalized = [[action stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] uppercaseString];
    NSArray *allowed = @[@"CASCADE", @"SET NULL", @"RESTRICT", @"NO ACTION", @"SET DEFAULT"];
    if (![allowed containsObject:normalized]) {
        [NSException raise:NSInvalidArgumentException format:@"unsupported referential action: \"%@\"", action];
    }
    return normalized;
}

static NSString *KamoIndexName(NSString *table, NSArray<NSString *> *columns, NSString *suffix) {
    return [NSString stringWithFormat:@"%@_%@_%@", table, [columns componentsJoinedByString:@"_"], suffix];
}

static NSString *KamoQuotedList(NSArray<NSString *> *columns) {
    if (columns.count == 0) [NSException raise:NSInvalidArgumentException format:@"empty column list"];
    NSMutableArray *quoted = [NSMutableArray arrayWithCapacity:columns.count];
    for (NSString *column in columns) [quoted addObject:KamoORMQuoteName(column)];
    return [quoted componentsJoinedByString:@", "];
}

#pragma mark - KamoColumnBuilder

@implementation KamoColumnBuilder {
    BOOL _increments;
    BOOL _nullable;
    BOOL _unique;
    BOOL _primary;
    BOOL _index;
    NSString *_defaultSQL;
    NSString *_referenceTable;
    NSString *_referenceColumn;
    NSString *_onDelete;
    NSString *_onUpdate;
}

- (instancetype)initWithName:(NSString *)name type:(NSString *)type {
    self = [super init];
    if (self) {
        KamoORMQuoteName(name);
        _name = [name copy];
        _type = [type copy];
    }
    return self;
}

- (instancetype)nullable { _nullable = YES; return self; }
- (instancetype)notNullable { _nullable = NO; return self; }
- (instancetype)unique { _unique = YES; return self; }
- (instancetype)index { _index = YES; return self; }
- (instancetype)primary { _primary = YES; return self; }

- (instancetype)defaultTo:(id)value {
    if ([value isKindOfClass:[NSNumber class]]) {
        const char *type = [value objCType];
        if (type && (type[0] == 'c' || type[0] == 'B')) value = @([value boolValue] ? 1 : 0);
    }
    _defaultSQL = KamoORMSQLLiteral(value);
    return self;
}

- (instancetype)defaultToRaw:(NSString *)expression {
    _defaultSQL = [NSString stringWithFormat:@"(%@)", expression];
    return self;
}

- (instancetype)references:(NSString *)tableAndColumn {
    NSArray<NSString *> *parts = [tableAndColumn componentsSeparatedByString:@"."];
    if (parts.count > 2) {
        [NSException raise:NSInvalidArgumentException format:@"references: expects \"table.column\", got \"%@\"", tableAndColumn];
    }
    _referenceTable = parts[0];
    _referenceColumn = parts.count == 2 ? parts[1] : @"id";
    KamoORMQuoteName(_referenceTable);
    KamoORMQuoteName(_referenceColumn);
    return self;
}

- (instancetype)onDelete:(NSString *)action {
    _onDelete = KamoReferentialAction(action);
    return self;
}

- (instancetype)onUpdate:(NSString *)action {
    _onUpdate = KamoReferentialAction(action);
    return self;
}

- (void)markIncrements {
    _increments = YES;
}

- (BOOL)wantsIndex { return _index; }
- (BOOL)isPrimary { return _primary || _increments; }

- (NSString *)definitionSQLInlinePrimary:(BOOL)inlinePrimary {
    // SQLite makes a column an alias of the 64-bit rowid (and allows
    // AUTOINCREMENT) only when its type is exactly INTEGER, so both
    // increments and bigIncrements are written that way.
    NSString *type = _increments ? @"INTEGER" : _type;
    NSMutableString *sql = [NSMutableString stringWithFormat:@"%@ %@", KamoORMQuoteName(_name), type];
    if (_increments) {
        [sql appendString:@" PRIMARY KEY AUTOINCREMENT NOT NULL"];
    } else {
        if (_primary && inlinePrimary) [sql appendString:@" PRIMARY KEY"];
        if (!_nullable) [sql appendString:@" NOT NULL"];
        if (_unique) [sql appendString:@" UNIQUE"];
    }
    if (_defaultSQL) [sql appendFormat:@" DEFAULT %@", _defaultSQL];
    if (_referenceTable) {
        [sql appendFormat:@" REFERENCES %@ (%@)", KamoORMQuoteName(_referenceTable), KamoORMQuoteName(_referenceColumn)];
        if (_onDelete) [sql appendFormat:@" ON DELETE %@", _onDelete];
        if (_onUpdate) [sql appendFormat:@" ON UPDATE %@", _onUpdate];
    }
    return sql;
}

// ALTER TABLE ADD COLUMN restrictions.
- (void)validateForAdd {
    if (_increments || _primary) {
        [NSException raise:NSInvalidArgumentException format:@"SQLite cannot add a PRIMARY KEY column (%@)", _name];
    }
    if (_unique) {
        [NSException raise:NSInvalidArgumentException
                    format:@"SQLite cannot add a UNIQUE column (%@); add it, then use unique:@[...]", _name];
    }
    if (!_nullable && (!_defaultSQL || [_defaultSQL isEqualToString:@"NULL"])) {
        [NSException raise:NSInvalidArgumentException
                    format:@"SQLite cannot add a NOT NULL column without a default (%@): use nullable or defaultTo:", _name];
    }
}

@end

#pragma mark - KamoTableBuilder

typedef NS_ENUM(NSInteger, KamoORMTableCommandType) {
    KamoORMTableCommandColumn,
    KamoORMTableCommandSQL,
};

@interface KamoORMTableCommand : NSObject
@property (nonatomic) KamoORMTableCommandType type;
@property (nonatomic, strong) KamoColumnBuilder *column;
@property (nonatomic, copy) NSString *sql;
@end

@implementation KamoORMTableCommand
@end

@implementation KamoTableBuilder {
    BOOL _altering;
    NSMutableArray<KamoORMTableCommand *> *_commands;
    NSMutableArray<NSString *> *_constraints;
}

- (instancetype)initWithTable:(NSString *)table altering:(BOOL)altering {
    self = [super init];
    if (self) {
        KamoORMQuoteName(table);
        _tableName = [table copy];
        _altering = altering;
        _commands = [NSMutableArray new];
        _constraints = [NSMutableArray new];
    }
    return self;
}

- (KamoColumnBuilder *)add:(NSString *)name type:(NSString *)type {
    KamoColumnBuilder *column = [[KamoColumnBuilder alloc] initWithName:name type:type];
    KamoORMTableCommand *command = [KamoORMTableCommand new];
    command.type = KamoORMTableCommandColumn;
    command.column = column;
    [_commands addObject:command];
    return column;
}

- (void)addSQL:(NSString *)sql {
    KamoORMTableCommand *command = [KamoORMTableCommand new];
    command.type = KamoORMTableCommandSQL;
    command.sql = sql;
    [_commands addObject:command];
}

- (KamoColumnBuilder *)increments:(NSString *)name {
    KamoColumnBuilder *column = [self add:name type:@"INTEGER"];
    [column markIncrements];
    return column;
}

- (KamoColumnBuilder *)bigIncrements:(NSString *)name {
    KamoColumnBuilder *column = [self add:name type:@"BIGINT"];
    [column markIncrements];
    return column;
}
- (KamoColumnBuilder *)string:(NSString *)name { return [self string:name length:255]; }
- (KamoColumnBuilder *)string:(NSString *)name length:(NSUInteger)length {
    return [self add:name type:[NSString stringWithFormat:@"VARCHAR(%lu)", (unsigned long)length]];
}
- (KamoColumnBuilder *)text:(NSString *)name { return [self add:name type:@"TEXT"]; }
- (KamoColumnBuilder *)integer:(NSString *)name { return [self add:name type:@"INTEGER"]; }
- (KamoColumnBuilder *)bigInteger:(NSString *)name { return [self add:name type:@"BIGINT"]; }
- (KamoColumnBuilder *)boolean:(NSString *)name { return [self add:name type:@"BOOLEAN"]; }
- (KamoColumnBuilder *)float:(NSString *)name { return [self add:name type:@"FLOAT"]; }
- (KamoColumnBuilder *)double:(NSString *)name { return [self add:name type:@"DOUBLE"]; }
- (KamoColumnBuilder *)decimal:(NSString *)name { return [self decimal:name precision:8 scale:2]; }
- (KamoColumnBuilder *)decimal:(NSString *)name precision:(NSUInteger)precision scale:(NSUInteger)scale {
    return [self add:name type:[NSString stringWithFormat:@"DECIMAL(%lu, %lu)", (unsigned long)precision, (unsigned long)scale]];
}
- (KamoColumnBuilder *)date:(NSString *)name { return [self add:name type:@"DATE"]; }
- (KamoColumnBuilder *)datetime:(NSString *)name { return [self add:name type:@"DATETIME"]; }
- (KamoColumnBuilder *)timestamp:(NSString *)name { return [self add:name type:@"TIMESTAMP"]; }
- (KamoColumnBuilder *)json:(NSString *)name { return [self add:name type:@"TEXT"]; }
- (KamoColumnBuilder *)blob:(NSString *)name { return [self add:name type:@"BLOB"]; }
- (KamoColumnBuilder *)uuid:(NSString *)name { return [self add:name type:@"CHAR(36)"]; }

- (void)timestamps {
    [[self datetime:@"created_at"] nullable];
    [[self datetime:@"updated_at"] nullable];
}

- (void)primary:(NSArray<NSString *> *)columns {
    if (_altering) [NSException raise:NSInvalidArgumentException format:@"SQLite cannot add a primary key to an existing table"];
    [_constraints addObject:[NSString stringWithFormat:@"PRIMARY KEY (%@)", KamoQuotedList(columns)]];
}

- (void)unique:(NSArray<NSString *> *)columns {
    NSString *name = KamoIndexName(_tableName, columns, @"unique");
    [self addSQL:[NSString stringWithFormat:@"CREATE UNIQUE INDEX %@ ON %@ (%@)", KamoORMQuoteName(name),
                  KamoORMQuoteName(_tableName), KamoQuotedList(columns)]];
}

- (void)index:(NSArray<NSString *> *)columns {
    [self index:columns name:nil];
}

- (void)index:(NSArray<NSString *> *)columns name:(NSString *)name {
    name = name ?: KamoIndexName(_tableName, columns, @"index");
    [self addSQL:[NSString stringWithFormat:@"CREATE INDEX %@ ON %@ (%@)", KamoORMQuoteName(name),
                  KamoORMQuoteName(_tableName), KamoQuotedList(columns)]];
}

- (void)requireAltering:(NSString *)what {
    if (!_altering) [NSException raise:NSInvalidArgumentException format:@"%@ is only available in alterTable:", what];
}

- (void)renameColumn:(NSString *)from to:(NSString *)to {
    [self requireAltering:@"renameColumn:to:"];
    [self addSQL:[NSString stringWithFormat:@"ALTER TABLE %@ RENAME COLUMN %@ TO %@", KamoORMQuoteName(_tableName),
                  KamoORMQuoteName(from), KamoORMQuoteName(to)]];
}

- (void)dropColumn:(NSString *)name {
    [self requireAltering:@"dropColumn:"];
    [self addSQL:[NSString stringWithFormat:@"ALTER TABLE %@ DROP COLUMN %@", KamoORMQuoteName(_tableName), KamoORMQuoteName(name)]];
}

- (void)dropIndex:(NSArray<NSString *> *)columns {
    // Covers both index: and unique: names.
    [self requireAltering:@"dropIndex:"];
    for (NSString *suffix in @[@"index", @"unique"]) {
        [self addSQL:[NSString stringWithFormat:@"DROP INDEX IF EXISTS %@",
                      KamoORMQuoteName(KamoIndexName(_tableName, columns, suffix))]];
    }
}

- (void)dropIndexNamed:(NSString *)name {
    [self requireAltering:@"dropIndexNamed:"];
    [self addSQL:[NSString stringWithFormat:@"DROP INDEX %@", KamoORMQuoteName(name)]];
}

- (NSString *)columnIndexSQL:(KamoColumnBuilder *)column {
    NSString *name = KamoIndexName(_tableName, @[column.name], @"index");
    return [NSString stringWithFormat:@"CREATE INDEX %@ ON %@ (%@)", KamoORMQuoteName(name),
            KamoORMQuoteName(_tableName), KamoORMQuoteName(column.name)];
}

// Statements to run, in order.
- (NSArray<NSString *> *)statementsCreating:(BOOL)ifNotExists {
    NSMutableArray<NSString *> *statements = [NSMutableArray new];
    if (!_altering) {
        NSMutableArray<KamoColumnBuilder *> *columns = [NSMutableArray new];
        for (KamoORMTableCommand *command in _commands) {
            if (command.type == KamoORMTableCommandColumn) [columns addObject:command.column];
        }
        if (columns.count == 0) [NSException raise:NSInvalidArgumentException format:@"table %@ has no columns", _tableName];
        NSUInteger primaries = 0;
        for (KamoColumnBuilder *column in columns) primaries += column.isPrimary ? 1 : 0;
        if (primaries > 1 || (primaries == 1 && _constraints.count &&
                              [_constraints.firstObject hasPrefix:@"PRIMARY KEY"])) {
            [NSException raise:NSInvalidArgumentException
                        format:@"table %@ declares several primary keys; use primary:@[...] for a composite key", _tableName];
        }
        NSMutableArray *definitions = [NSMutableArray new];
        for (KamoColumnBuilder *column in columns) [definitions addObject:[column definitionSQLInlinePrimary:YES]];
        [definitions addObjectsFromArray:_constraints];
        [statements addObject:[NSString stringWithFormat:@"CREATE TABLE %@%@ (%@)",
                               ifNotExists ? @"IF NOT EXISTS " : @"", KamoORMQuoteName(_tableName),
                               [definitions componentsJoinedByString:@", "]]];
        for (KamoColumnBuilder *column in columns) {
            if (column.wantsIndex) {
                NSString *sql = [self columnIndexSQL:column];
                if (ifNotExists) sql = [sql stringByReplacingOccurrencesOfString:@"CREATE INDEX " withString:@"CREATE INDEX IF NOT EXISTS "];
                [statements addObject:sql];
            }
        }
        for (KamoORMTableCommand *command in _commands) {
            if (command.type != KamoORMTableCommandSQL) continue;
            NSString *sql = command.sql;
            if (ifNotExists) {
                sql = [sql stringByReplacingOccurrencesOfString:@"CREATE INDEX " withString:@"CREATE INDEX IF NOT EXISTS "];
                sql = [sql stringByReplacingOccurrencesOfString:@"CREATE UNIQUE INDEX " withString:@"CREATE UNIQUE INDEX IF NOT EXISTS "];
            }
            [statements addObject:sql];
        }
        return statements;
    }

    for (KamoORMTableCommand *command in _commands) {
        if (command.type == KamoORMTableCommandSQL) {
            [statements addObject:command.sql];
            continue;
        }
        KamoColumnBuilder *column = command.column;
        [column validateForAdd];
        [statements addObject:[NSString stringWithFormat:@"ALTER TABLE %@ ADD COLUMN %@", KamoORMQuoteName(_tableName),
                               [column definitionSQLInlinePrimary:NO]]];
        if (column.wantsIndex) [statements addObject:[self columnIndexSQL:column]];
    }
    return statements;
}

@end

#pragma mark - KamoSchemaBuilder

@implementation KamoSchemaBuilder

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"
- (instancetype)init {
    // NS_UNAVAILABLE is a no-op with GNUstep, so also refuse at runtime.
    [NSException raise:NSInvalidArgumentException format:@"use -initWithDatabase:"];
    return nil;
}
#pragma clang diagnostic pop


- (instancetype)initWithDatabase:(KamoDatabase *)database {
    self = [super init];
    if (self) _database = database;
    return self;
}

- (void)run:(NSString *)sql params:(NSArray *)params {
    NSError *error = nil;
    if (![_database execute:sql params:params error:&error]) KamoRaiseDatabaseError(error);
}

- (void)runAll:(NSArray<NSString *> *)statements {
    // Several statements form one change: keep them atomic.
    NSError *error = nil;
    __block NSException *raised = nil;
    BOOL ok = [_database transaction:^BOOL(KamoDatabase *db) {
        for (NSString *sql in statements) {
            NSError *e = nil;
            if (![db execute:sql params:nil error:&e]) {
                raised = [NSException exceptionWithName:KamoDatabaseExceptionName
                                                 reason:[NSString stringWithFormat:@"%@ (SQL: %@)", e.localizedDescription, sql]
                                               userInfo:e ? @{NSUnderlyingErrorKey: e} : nil];
                return NO;
            }
        }
        return YES;
    } error:&error];
    if (raised) @throw raised;
    if (!ok) KamoRaiseDatabaseError(error);
}

- (void)createTable:(NSString *)name with:(NS_NOESCAPE void (^)(KamoTableBuilder *))block {
    KamoTableBuilder *table = [[KamoTableBuilder alloc] initWithTable:name altering:NO];
    block(table);
    [self runAll:[table statementsCreating:NO]];
}

- (void)createTableIfNotExists:(NSString *)name with:(NS_NOESCAPE void (^)(KamoTableBuilder *))block {
    KamoTableBuilder *table = [[KamoTableBuilder alloc] initWithTable:name altering:NO];
    block(table);
    [self runAll:[table statementsCreating:YES]];
}

- (void)alterTable:(NSString *)name with:(NS_NOESCAPE void (^)(KamoTableBuilder *))block {
    KamoTableBuilder *table = [[KamoTableBuilder alloc] initWithTable:name altering:YES];
    block(table);
    [self runAll:[table statementsCreating:NO]];
}

- (void)dropTable:(NSString *)name {
    [self run:[@"DROP TABLE " stringByAppendingString:KamoORMQuoteName(name)] params:nil];
}

- (void)dropTableIfExists:(NSString *)name {
    [self run:[@"DROP TABLE IF EXISTS " stringByAppendingString:KamoORMQuoteName(name)] params:nil];
}

- (void)renameTable:(NSString *)from to:(NSString *)to {
    [self run:[NSString stringWithFormat:@"ALTER TABLE %@ RENAME TO %@", KamoORMQuoteName(from), KamoORMQuoteName(to)] params:nil];
}

- (BOOL)hasTable:(NSString *)name {
    return [_database tableExists:name];
}

- (BOOL)hasColumn:(NSString *)column inTable:(NSString *)table {
    return [[_database columnsOfTable:table] containsObject:column];
}

- (void)raw:(NSString *)sql {
    [self raw:sql params:nil];
}

- (void)raw:(NSString *)sql params:(NSArray *)params {
    if (params.count) {
        [self run:sql params:params];
    } else {
        NSError *error = nil;
        if (![_database executeScript:sql error:&error]) KamoRaiseDatabaseError(error);
    }
}

@end

#import "KamoModel.h"
#import "KamoORMInternal.h"
#import <KamoCore/KamoHTTPException.h>
#import <objc/runtime.h>

#include <stdlib.h>
#include <string.h>
#include <errno.h>

#pragma mark - Property metadata

typedef NS_ENUM(NSInteger, KamoPropertyKind) {
    KamoPropertyObject,
    KamoPropertyString,
    KamoPropertyNumber,
    KamoPropertyInteger,
    KamoPropertyBool,
    KamoPropertyDouble,
    KamoPropertyDate,
    KamoPropertyData,
    KamoPropertyDictionary,
    KamoPropertyArray,
};

@interface KamoORMModelProperty : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *column;
@property (nonatomic) KamoPropertyKind kind;
@end

@implementation KamoORMModelProperty
@end

@interface KamoORMModelInfo : NSObject
@property (nonatomic, copy) NSArray<KamoORMModelProperty *> *properties;
@property (nonatomic, copy) NSArray<NSString *> *columns;
@property (nonatomic, copy) NSDictionary<NSString *, KamoORMModelProperty *> *byColumn;
@property (nonatomic, copy) NSDictionary<NSString *, KamoORMModelProperty *> *byName;
@end

@implementation KamoORMModelInfo
@end

// Maps an @encode / property type to a kind; NO if the type is not a column type.
static BOOL KamoKindForAttributes(const char *attributes, KamoPropertyKind *kind) {
    NSString *attrs = @(attributes);
    NSArray<NSString *> *parts = [attrs componentsSeparatedByString:@","];
    NSString *type = nil;
    for (NSString *part in parts) {
        if ([part isEqualToString:@"R"]) return NO;
        if ([part hasPrefix:@"T"] && !type) type = [part substringFromIndex:1];
    }
    if (type.length == 0) return NO;

    unichar c = [type characterAtIndex:0];
    switch (c) {
        // BOOL is `signed char` on x86 Apple, `bool` on arm64 Apple and
        // `unsigned char` with libobjc2, so char types are booleans here.
        case 'c': case 'C': case 'B':
            *kind = KamoPropertyBool;
            return YES;
        case 'i': case 's': case 'l': case 'q': case 'I': case 'S': case 'L': case 'Q':
            *kind = KamoPropertyInteger;
            return YES;
        case 'f': case 'd':
            *kind = KamoPropertyDouble;
            return YES;
        case '@':
            break;
        default:
            return NO;
    }
    if (type.length == 1) {
        *kind = KamoPropertyObject;
        return YES;
    }
    // @"NSString" or @"NSString<Protocol>"; "@?" is a block.
    if (type.length < 3 || [type characterAtIndex:1] != '"') return NO;
    NSString *className = [type substringWithRange:NSMakeRange(2, type.length - 3)];
    NSRange protocol = [className rangeOfString:@"<"];
    if (protocol.location != NSNotFound) className = [className substringToIndex:protocol.location];
    if (className.length == 0) {
        *kind = KamoPropertyObject;
        return YES;
    }
    Class cls = NSClassFromString(className);
    if (!cls) return NO;
    if ([cls isSubclassOfClass:[NSString class]]) *kind = KamoPropertyString;
    else if ([cls isSubclassOfClass:[NSNumber class]]) *kind = KamoPropertyNumber;
    else if ([cls isSubclassOfClass:[NSDate class]]) *kind = KamoPropertyDate;
    else if ([cls isSubclassOfClass:[NSData class]]) *kind = KamoPropertyData;
    else if ([cls isSubclassOfClass:[NSDictionary class]]) *kind = KamoPropertyDictionary;
    else if ([cls isSubclassOfClass:[NSArray class]]) *kind = KamoPropertyArray;
    else return NO;
    return YES;
}

static NSNumber *KamoParseNumber(NSString *string, BOOL integerOnly) {
    NSString *trimmed = [string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    const char *s = trimmed.UTF8String;
    if (!s || !*s) return nil;
    char *end = NULL;
    errno = 0;
    long long integer = strtoll(s, &end, 10);
    if (*end == '\0' && errno == 0) return @(integer);
    if (integerOnly) {
        double d = strtod(s, &end);
        return (*end == '\0') ? @((long long)d) : nil;
    }
    double d = strtod(s, &end);
    return (*end == '\0') ? @(d) : nil;
}

static id KamoParseJSON(id value, Class expected) {
    NSData *data = nil;
    if ([value isKindOfClass:[NSString class]]) data = [value dataUsingEncoding:NSUTF8StringEncoding];
    else if ([value isKindOfClass:[NSData class]]) data = value;
    if (!data.length) return nil;
    id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [parsed isKindOfClass:expected] ? parsed : nil;
}

// Converts a database or user value to what the property holds. Never raises;
// returns nil when the value cannot be represented.
static id KamoConvertValue(id value, KamoPropertyKind kind) {
    if (value == nil || value == (id)[NSNull null]) return nil;
    switch (kind) {
        case KamoPropertyObject:
            return value;
        case KamoPropertyString:
            if ([value isKindOfClass:[NSString class]]) return value;
            if ([value isKindOfClass:[NSNumber class]]) return [value stringValue];
            if ([value isKindOfClass:[NSData class]]) return [[NSString alloc] initWithData:value encoding:NSUTF8StringEncoding];
            if ([value isKindOfClass:[NSDate class]]) return KamoDateToString(value);
            return nil;
        case KamoPropertyNumber:
            if ([value isKindOfClass:[NSNumber class]]) return value;
            if ([value isKindOfClass:[NSString class]]) return KamoParseNumber(value, NO);
            return nil;
        case KamoPropertyInteger:
            if ([value isKindOfClass:[NSNumber class]]) return @([value longLongValue]);
            if ([value isKindOfClass:[NSString class]]) return KamoParseNumber(value, YES);
            return nil;
        case KamoPropertyDouble:
            if ([value isKindOfClass:[NSNumber class]]) return @([value doubleValue]);
            if ([value isKindOfClass:[NSString class]]) {
                NSNumber *n = KamoParseNumber(value, NO);
                return n ? @(n.doubleValue) : nil;
            }
            return nil;
        case KamoPropertyBool:
            if ([value isKindOfClass:[NSNumber class]]) return @([value boolValue]);
            if ([value isKindOfClass:[NSString class]]) {
                NSString *lower = [[value lowercaseString] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                BOOL truthy = [@[@"1", @"true", @"yes", @"on", @"y", @"t"] containsObject:lower];
                return @(truthy);
            }
            return nil;
        case KamoPropertyDate:
            if ([value isKindOfClass:[NSDate class]]) return value;
            if ([value isKindOfClass:[NSString class]]) return KamoDateFromString(value);
            if ([value isKindOfClass:[NSNumber class]]) return [NSDate dateWithTimeIntervalSince1970:[value doubleValue]];
            return nil;
        case KamoPropertyData:
            if ([value isKindOfClass:[NSData class]]) return value;
            if ([value isKindOfClass:[NSString class]]) return [value dataUsingEncoding:NSUTF8StringEncoding];
            return nil;
        case KamoPropertyDictionary:
            if ([value isKindOfClass:[NSDictionary class]]) return value;
            return KamoParseJSON(value, [NSDictionary class]);
        case KamoPropertyArray:
            if ([value isKindOfClass:[NSArray class]]) return value;
            return KamoParseJSON(value, [NSArray class]);
    }
    return nil;
}

static id KamoSnapshot(id value) {
    if (value == nil) return [NSNull null];
    if (KamoConformsToProtocol(value, @protocol(NSCopying))) return [value copy];
    return value;
}

static NSLock *gInfoLock;
static NSMutableDictionary<NSString *, KamoORMModelInfo *> *gInfoCache;

#pragma mark - KamoModel

@implementation KamoModel {
    NSMutableDictionary<NSString *, id> *_original;
    NSMutableDictionary<NSString *, id> *_extras;
    NSMutableDictionary<NSString *, id> *_preloaded;
    BOOL _persisted;
    BOOL _deleted;
}

+ (void)initialize {
    if (self == [KamoModel class]) {
        gInfoLock = [NSLock new];
        gInfoCache = [NSMutableDictionary new];
    }
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _original = [NSMutableDictionary new];
        _extras = [NSMutableDictionary new];
        _preloaded = [NSMutableDictionary new];
    }
    return self;
}

- (instancetype)initWithAttributes:(NSDictionary<NSString *, id> *)attributes {
    self = [self init];
    if (self) [self fill:attributes];
    return self;
}

#pragma mark Configuration

+ (NSString *)tableName {
    return KamoORMPluralize(KamoORMSnakeCase(NSStringFromClass(self)));
}

+ (NSString *)primaryKey {
    return @"id";
}

+ (NSArray<NSString *> *)fillable {
    return nil;
}

+ (NSArray<NSString *> *)hidden {
    return @[];
}

+ (NSArray<NSString *> *)ignoredProperties {
    return @[];
}

+ (KamoDatabase *)database {
    return [KamoDatabase defaultDatabase];
}

+ (KamoORMModelInfo *)modelInfo {
    NSString *key = NSStringFromClass(self);
    [gInfoLock lock];
    KamoORMModelInfo *info = gInfoCache[key];
    [gInfoLock unlock];
    if (info) return info;

    NSSet *ignored = [NSSet setWithArray:[self ignoredProperties] ?: @[]];
    NSSet *reserved = [NSSet setWithArray:@[@"hash", @"superclass", @"description", @"debugDescription"]];
    NSMutableArray<Class> *chain = [NSMutableArray new];
    for (Class c = self; c && c != [KamoModel class]; c = class_getSuperclass(c)) {
        [chain insertObject:c atIndex:0];
    }

    NSMutableArray<KamoORMModelProperty *> *properties = [NSMutableArray new];
    NSMutableDictionary *byColumn = [NSMutableDictionary new];
    NSMutableDictionary *byName = [NSMutableDictionary new];
    for (Class c in chain) {
        unsigned int count = 0;
        objc_property_t *list = class_copyPropertyList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            NSString *name = @(property_getName(list[i]));
            KamoPropertyKind kind;
            if (byName[name] || [ignored containsObject:name] || [reserved containsObject:name]) continue;
            if (!KamoKindForAttributes(property_getAttributes(list[i]), &kind)) continue;
            KamoORMModelProperty *property = [KamoORMModelProperty new];
            property.name = name;
            property.column = KamoORMSnakeCase(name);
            property.kind = kind;
            if (!KamoORMIsIdentifier(property.column) || byColumn[property.column]) continue;
            [properties addObject:property];
            byColumn[property.column] = property;
            byName[name] = property;
        }
        free(list);
    }

    info = [KamoORMModelInfo new];
    info.properties = properties;
    info.columns = [properties valueForKey:@"column"];
    info.byColumn = byColumn;
    NSMutableDictionary *lookup = [byColumn mutableCopy];
    [lookup addEntriesFromDictionary:byName];
    info.byName = lookup;

    [gInfoLock lock];
    if (!gInfoCache[key]) gInfoCache[key] = info;
    info = gInfoCache[key];
    [gInfoLock unlock];
    return info;
}

+ (NSArray<NSString *> *)columns {
    return [self modelInfo].columns;
}

+ (NSString *)columnForName:(NSString *)name {
    return [self modelInfo].byName[name].column;
}

+ (KamoORMModelProperty *)propertyForName:(NSString *)name {
    return [self modelInfo].byName[name];
}

#pragma mark Finding

+ (KamoQuery *)query {
    return [KamoQuery queryWithModel:self];
}

+ (id)normalizedPrimaryKey:(id)value {
    KamoORMModelProperty *pk = [self propertyForName:[self primaryKey]];
    if ([value isKindOfClass:[NSString class]] && pk &&
        (pk.kind == KamoPropertyNumber || pk.kind == KamoPropertyInteger)) {
        // Only exact integers: "1.5" or "1abc" must not find row 1.
        const char *s = [value UTF8String];
        char *end = NULL;
        errno = 0;
        long long integer = s && *s ? strtoll(s, &end, 10) : 0;
        if (end && *end == '\0' && errno == 0) return @(integer);
    }
    return value;
}

+ (instancetype)find:(id)primaryKeyValue {
    if (primaryKeyValue == nil || primaryKeyValue == (id)[NSNull null]) return nil;
    return [[[self query] where:[self primaryKey] equals:[self normalizedPrimaryKey:primaryKeyValue]] first];
}

+ (instancetype)findOrFail:(id)primaryKeyValue {
    KamoModel *model = [self find:primaryKeyValue];
    if (!model) KamoAbort(404, [NSString stringWithFormat:@"%@ not found", NSStringFromClass(self)]);
    return model;
}

+ (instancetype)findBy:(NSString *)column value:(id)value {
    return [[[self query] where:column equals:value] first];
}

+ (instancetype)findByOrFail:(NSString *)column value:(id)value {
    KamoModel *model = [self findBy:column value:value];
    if (!model) KamoAbort(404, [NSString stringWithFormat:@"%@ not found", NSStringFromClass(self)]);
    return model;
}

+ (NSArray *)all {
    return [[self query] all];
}

+ (instancetype)create:(NSDictionary<NSString *, id> *)attributes error:(NSError **)error {
    KamoModel *model = [[self alloc] initWithAttributes:attributes];
    return [model save:error] ? model : nil;
}

#pragma mark Values

+ (instancetype)modelFromRow:(NSDictionary<NSString *, id> *)row {
    KamoModel *model = [self new];
    [model applyRow:row];
    return model;
}

- (void)applyRow:(NSDictionary<NSString *, id> *)row {
    KamoORMModelInfo *info = [[self class] modelInfo];
    for (NSString *key in row) {
        KamoORMModelProperty *property = info.byColumn[key];
        if (property) {
            [self setValue:KamoConvertValue(row[key], property.kind) forKey:property.name];
        } else {
            _extras[key] = row[key];
        }
    }
    _persisted = YES;
    _deleted = NO;
    [self snapshot];
}

- (void)snapshot {
    for (KamoORMModelProperty *property in [[self class] modelInfo].properties) {
        _original[property.name] = KamoSnapshot([self valueForKey:property.name]);
    }
}

- (void)setNilValueForKey:(NSString *)key {
    [self setValue:@0 forKey:key];
}

- (id)valueForUndefinedKey:(NSString *)key {
    id extra = _extras[key];
    if (extra) return extra == (id)[NSNull null] ? nil : extra;
    KamoORMModelProperty *property = [[self class] propertyForName:key];
    if (property && ![property.name isEqualToString:key]) return [self valueForKey:property.name];
    return [super valueForUndefinedKey:key];
}

- (id)databaseValueForColumn:(NSString *)column {
    KamoORMModelProperty *property = [[self class] propertyForName:column];
    if (!property) {
        id extra = _extras[column];
        return extra == (id)[NSNull null] ? nil : extra;
    }
    id value = [self valueForKey:property.name];
    if (property.kind == KamoPropertyBool && value) return @([value boolValue] ? 1 : 0);
    return value;
}

- (id)attribute:(NSString *)name {
    KamoORMModelProperty *property = [[self class] propertyForName:name];
    if (property) return [self valueForKey:property.name];
    id extra = _extras[name];
    return extra == (id)[NSNull null] ? nil : extra;
}

- (NSDictionary<NSString *, id> *)extras {
    return [_extras copy];
}

- (NSDictionary<NSString *, id> *)attributes {
    NSMutableDictionary *result = [NSMutableDictionary new];
    for (KamoORMModelProperty *property in [[self class] modelInfo].properties) {
        result[property.column] = [self valueForKey:property.name] ?: [NSNull null];
    }
    return result;
}

- (id)primaryKeyValue {
    return [self databaseValueForColumn:[[self class] primaryKey]];
}

// The key of the row this model was loaded from or last saved to. Updates,
// deletes and refreshes target it, so changing `id` on a loaded model cannot
// make save: overwrite another row.
- (id)storedPrimaryKeyValue {
    if (_persisted) {
        KamoORMModelProperty *property = [[self class] propertyForName:[[self class] primaryKey]];
        id original = property ? _original[property.name] : nil;
        if (original && original != (id)[NSNull null]) return original;
    }
    return self.primaryKeyValue;
}

- (BOOL)isPersisted { return _persisted; }
- (BOOL)isDeleted { return _deleted; }

#pragma mark Fill

- (BOOL)isFillable:(KamoORMModelProperty *)property {
    NSArray<NSString *> *fillable = [[self class] fillable];
    if (fillable) {
        return [fillable containsObject:property.name] || [fillable containsObject:property.column];
    }
    NSString *pk = [[self class] primaryKey];
    if ([property.column isEqualToString:pk] || [property.name isEqualToString:pk]) return NO;
    return ![property.column isEqualToString:@"created_at"] && ![property.column isEqualToString:@"updated_at"];
}

- (void)fill:(NSDictionary<NSString *, id> *)attributes {
    if (![attributes isKindOfClass:[NSDictionary class]]) return;
    for (id key in attributes) {
        if (![key isKindOfClass:[NSString class]]) continue;
        KamoORMModelProperty *property = [[self class] propertyForName:key];
        if (!property || ![self isFillable:property]) continue;
        [self setValue:KamoConvertValue(attributes[key], property.kind) forKey:property.name];
    }
}

#pragma mark Dirty tracking

- (BOOL)propertyIsDirty:(KamoORMModelProperty *)property {
    id current = [self valueForKey:property.name] ?: [NSNull null];
    id original = _original[property.name];
    if (!original) return current != (id)[NSNull null];
    return ![current isEqual:original];
}

- (BOOL)isDirty {
    for (KamoORMModelProperty *property in [[self class] modelInfo].properties) {
        if ([self propertyIsDirty:property]) return YES;
    }
    return NO;
}

- (BOOL)isDirty:(NSString *)propertyOrColumn {
    KamoORMModelProperty *property = [[self class] propertyForName:propertyOrColumn];
    return property ? [self propertyIsDirty:property] : NO;
}

- (NSDictionary<NSString *, id> *)dirtyAttributes {
    NSMutableDictionary *result = [NSMutableDictionary new];
    for (KamoORMModelProperty *property in [[self class] modelInfo].properties) {
        if ([self propertyIsDirty:property]) {
            result[property.column] = [self databaseValueForColumn:property.column] ?: [NSNull null];
        }
    }
    return result;
}

#pragma mark Persistence

static NSError *KamoModelError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:KamoDatabaseErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

- (void)touchTimestampsCreating:(BOOL)creating {
    NSDate *now = [NSDate date];
    KamoORMModelProperty *created = [[self class] modelInfo].byColumn[@"created_at"];
    KamoORMModelProperty *updated = [[self class] modelInfo].byColumn[@"updated_at"];
    if (creating && created.kind == KamoPropertyDate && ![self valueForKey:created.name]) {
        [self setValue:now forKey:created.name];
    }
    if (updated.kind == KamoPropertyDate) {
        if (creating ? ![self valueForKey:updated.name] : ![self propertyIsDirty:updated]) {
            [self setValue:now forKey:updated.name];
        }
    }
}

// Runs one hook. An exception it raises becomes the error save:/delete:
// return (KamoDatabaseErrorException), so callers checking the NSError see it.
// KamoAbort and self-rendering exceptions are request control flow: they
// still propagate to the application.
- (BOOL)runHook:(SEL)hook error:(NSError **)error {
    @try {
        void (*function)(id, SEL) = (void (*)(id, SEL))[self methodForSelector:hook];
        function(self, hook);
        return YES;
    } @catch (id exception) {
        if ([exception isKindOfClass:[KamoHTTPException class]] ||
            KamoConformsToProtocol(exception, @protocol(KamoSelfRenderingException))) {
            @throw exception;
        }
        if (error) {
            BOOL isException = [exception isKindOfClass:[NSException class]];
            NSString *reason = isException ? ([exception reason] ?: [exception name]) : [exception description];
            NSString *message = [NSString stringWithFormat:@"%@ %@ failed: %@", NSStringFromClass([self class]),
                                 NSStringFromSelector(hook), reason ?: @"exception"];
            NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey];
            NSError *underlying = isException ? [exception userInfo][NSUnderlyingErrorKey] : nil;
            if ([underlying isKindOfClass:[NSError class]]) info[NSUnderlyingErrorKey] = underlying;
            *error = [NSError errorWithDomain:KamoDatabaseErrorDomain code:KamoDatabaseErrorException userInfo:info];
        }
        return NO;
    }
}

- (BOOL)save:(NSError **)error {
    if (_deleted) {
        if (error) *error = KamoModelError(KamoDatabaseErrorNotFound, @"cannot save a deleted model");
        return NO;
    }
    // Nothing to write: no statement and no hooks.
    if (_persisted && !self.isDirty) return YES;
    if (![self runHook:@selector(beforeSave) error:error]) return NO;
    BOOL ok;
    if (!_persisted) {
        if (![self runHook:@selector(beforeCreate) error:error]) return NO;
        ok = [self performInsert:error];
        if (ok) ok = [self runHook:@selector(afterCreate) error:error];
    } else {
        if (![self runHook:@selector(beforeUpdate) error:error]) return NO;
        ok = [self performUpdate:error];
        if (ok) ok = [self runHook:@selector(afterUpdate) error:error];
    }
    if (ok) ok = [self runHook:@selector(afterSave) error:error];
    return ok;
}

- (BOOL)performInsert:(NSError **)error {
    [self touchTimestampsCreating:YES];
    Class cls = [self class];
    NSString *table = [cls tableName];

    NSMutableArray *columns = [NSMutableArray new];
    NSMutableArray *marks = [NSMutableArray new];
    NSMutableArray *values = [NSMutableArray new];
    for (KamoORMModelProperty *property in [cls modelInfo].properties) {
        id value = [self databaseValueForColumn:property.column];
        if (!value) continue;
        [columns addObject:KamoORMQuoteName(property.column)];
        [marks addObject:@"?"];
        [values addObject:value];
    }
    NSString *sql = columns.count
        ? [NSString stringWithFormat:@"INSERT INTO %@ (%@) VALUES (%@)", KamoORMQuoteName(table),
           [columns componentsJoinedByString:@", "], [marks componentsJoinedByString:@", "]]
        : [NSString stringWithFormat:@"INSERT INTO %@ DEFAULT VALUES", KamoORMQuoteName(table)];

    KamoDatabase *db = [cls database];
    __block NSNumber *rowId = nil;
    __block NSArray *rows = nil;
    __block NSError *failure = nil;
    [db withLock:^(KamoDatabase *locked) {
        NSError *e = nil;
        rowId = [locked insert:sql params:values error:&e];
        if (!rowId) { failure = e; return; }
        // Reload so database defaults and the generated key are visible.
        NSString *select = [NSString stringWithFormat:@"SELECT * FROM %@ WHERE rowid = ?", KamoORMQuoteName(table)];
        rows = [locked query:select params:@[rowId] error:NULL];
    }];
    if (!rowId) {
        if (error) *error = failure;
        return NO;
    }

    if (rows.count == 1) {
        [self applyRow:rows.firstObject];
    } else {
        KamoORMModelProperty *pk = [cls propertyForName:[cls primaryKey]];
        if (pk && ![self valueForKey:pk.name] && pk.kind != KamoPropertyString) {
            [self setValue:KamoConvertValue(rowId, pk.kind) forKey:pk.name];
        }
        _persisted = YES;
        [self snapshot];
    }
    return YES;
}

- (BOOL)performUpdate:(NSError **)error {
    [self touchTimestampsCreating:NO];
    Class cls = [self class];
    id key = [self storedPrimaryKeyValue];
    if (!key) {
        if (error) *error = KamoModelError(KamoDatabaseErrorNotFound, @"cannot update a model without a primary key");
        return NO;
    }
    NSDictionary *dirty = self.dirtyAttributes;
    NSMutableArray *sets = [NSMutableArray new];
    NSMutableArray *values = [NSMutableArray new];
    for (NSString *column in dirty) {
        [sets addObject:[KamoORMQuoteName(column) stringByAppendingString:@" = ?"]];
        [values addObject:dirty[column]];
    }
    [values addObject:key];
    NSString *sql = [NSString stringWithFormat:@"UPDATE %@ SET %@ WHERE %@ = ?", KamoORMQuoteName([cls tableName]),
                     [sets componentsJoinedByString:@", "], KamoORMQuoteName([cls primaryKey])];
    NSInteger changed = [[cls database] update:sql params:values error:error];
    if (changed < 0) return NO;
    if (changed == 0) {
        if (error) *error = KamoModelError(KamoDatabaseErrorNotFound, @"the row no longer exists");
        return NO;
    }
    [self snapshot];
    return YES;
}

- (BOOL)delete:(NSError **)error {
    Class cls = [self class];
    id key = [self storedPrimaryKeyValue];
    if (!_persisted || !key) {
        if (error) *error = KamoModelError(KamoDatabaseErrorNotFound, @"cannot delete a model that is not persisted");
        return NO;
    }
    if (![self runHook:@selector(beforeDelete) error:error]) return NO;
    NSString *sql = [NSString stringWithFormat:@"DELETE FROM %@ WHERE %@ = ?", KamoORMQuoteName([cls tableName]),
                     KamoORMQuoteName([cls primaryKey])];
    if ([[cls database] update:sql params:@[key] error:error] < 0) return NO;
    _persisted = NO;
    _deleted = YES;
    return [self runHook:@selector(afterDelete) error:error];
}

- (BOOL)refresh:(NSError **)error {
    Class cls = [self class];
    id key = [self storedPrimaryKeyValue];
    if (!key) {
        if (error) *error = KamoModelError(KamoDatabaseErrorNotFound, @"cannot refresh a model without a primary key");
        return NO;
    }
    NSString *sql = [NSString stringWithFormat:@"SELECT * FROM %@ WHERE %@ = ?", KamoORMQuoteName([cls tableName]),
                     KamoORMQuoteName([cls primaryKey])];
    NSArray *rows = [[cls database] query:sql params:@[key] error:error];
    if (!rows) return NO;
    if (rows.count == 0) {
        if (error) *error = KamoModelError(KamoDatabaseErrorNotFound, @"the row no longer exists");
        return NO;
    }
    [_extras removeAllObjects];
    [self applyRow:rows.firstObject];
    return YES;
}

#pragma mark Hooks

- (void)beforeSave {}
- (void)afterSave {}
- (void)beforeCreate {}
- (void)afterCreate {}
- (void)beforeUpdate {}
- (void)afterUpdate {}
- (void)beforeDelete {}
- (void)afterDelete {}

#pragma mark Relationships

- (KamoQuery *)relation:(KamoORMRelationType)type related:(Class)related relatedKey:(NSString *)relatedKey parentKey:(NSString *)parentKey {
    if (![related isSubclassOfClass:[KamoModel class]]) {
        [NSException raise:NSInvalidArgumentException format:@"%@ is not a KamoModel subclass", related];
    }
    KamoORMRelation *relation = [KamoORMRelation new];
    relation.type = type;
    relation.relatedClass = related;
    relation.relatedKey = [related columnForName:relatedKey] ?: relatedKey;
    relation.parentKey = [[self class] columnForName:parentKey] ?: parentKey;
    KamoQuery *query = [related query];
    query.relation = relation;
    [query addRelationConstraint:relation.relatedKey value:[self databaseValueForColumn:relation.parentKey]];
    return query;
}

- (NSString *)defaultForeignKey {
    return [KamoORMSnakeCase(NSStringFromClass([self class])) stringByAppendingString:@"_id"];
}

- (KamoQuery *)hasMany:(Class)related {
    return [self hasMany:related foreignKey:[self defaultForeignKey]];
}

- (KamoQuery *)hasMany:(Class)related foreignKey:(NSString *)foreignKey {
    return [self hasMany:related foreignKey:foreignKey localKey:[[self class] primaryKey]];
}

- (KamoQuery *)hasMany:(Class)related foreignKey:(NSString *)foreignKey localKey:(NSString *)localKey {
    return [self relation:KamoORMRelationHasMany related:related relatedKey:foreignKey parentKey:localKey];
}

- (KamoQuery *)hasOne:(Class)related {
    return [self hasOne:related foreignKey:[self defaultForeignKey]];
}

- (KamoQuery *)hasOne:(Class)related foreignKey:(NSString *)foreignKey {
    return [self hasOne:related foreignKey:foreignKey localKey:[[self class] primaryKey]];
}

- (KamoQuery *)hasOne:(Class)related foreignKey:(NSString *)foreignKey localKey:(NSString *)localKey {
    return [self relation:KamoORMRelationHasOne related:related relatedKey:foreignKey parentKey:localKey];
}

- (KamoQuery *)belongsTo:(Class)related {
    return [self belongsTo:related foreignKey:[KamoORMSnakeCase(NSStringFromClass(related)) stringByAppendingString:@"_id"]];
}

- (KamoQuery *)belongsTo:(Class)related foreignKey:(NSString *)foreignKey {
    return [self belongsTo:related foreignKey:foreignKey ownerKey:[related primaryKey]];
}

- (KamoQuery *)belongsTo:(Class)related foreignKey:(NSString *)foreignKey ownerKey:(NSString *)ownerKey {
    return [self relation:KamoORMRelationBelongsTo related:related relatedKey:ownerKey parentKey:foreignKey];
}

+ (KamoQuery *)relationQueryNamed:(NSString *)name {
    SEL selector = KamoORMIsIdentifier(name) ? NSSelectorFromString(name) : NULL;
    NSMethodSignature *signature = selector ? [self instanceMethodSignatureForSelector:selector] : nil;
    // Only zero-argument methods returning an object can be relationship methods.
    if (!signature || signature.numberOfArguments != 2 || signature.methodReturnType[0] != '@') {
        [NSException raise:NSInvalidArgumentException format:@"%@ has no relationship named \"%@\"", self, name];
    }
    KamoModel *blank = [self new];
    IMP imp = [blank methodForSelector:selector];
    id query = ((id (*)(id, SEL))imp)(blank, selector);
    if (![query isKindOfClass:[KamoQuery class]] || ![(KamoQuery *)query relation]) {
        [NSException raise:NSInvalidArgumentException
                    format:@"%@ -%@ must return a hasMany:/hasOne:/belongsTo: query", self, name];
    }
    return query;
}

- (void)load:(NSString *)relation {
    [[[self class] query] preloadRelation:relation onto:@[self]];
}

- (void)setPreloaded:(id)value forRelation:(NSString *)relation {
    _preloaded[relation] = value ?: [NSNull null];
}

- (id)preloaded:(NSString *)relation {
    id value = _preloaded[relation];
    return value == (id)[NSNull null] ? nil : value;
}

- (BOOL)isPreloaded:(NSString *)relation {
    return _preloaded[relation] != nil;
}

#pragma mark Serialization

static id KamoJSONValue(id value, KamoPropertyKind kind) {
    if (value == nil || value == (id)[NSNull null]) return [NSNull null];
    if (kind == KamoPropertyBool) return [NSNumber numberWithBool:[value boolValue]];
    if ([value isKindOfClass:[NSDate class]]) return KamoDateToString(value);
    if ([value isKindOfClass:[NSData class]]) return [value base64EncodedStringWithOptions:0];
    if (KamoConformsToProtocol(value, @protocol(KamoJSONRepresentable))) return [value JSONRepresentation];
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *array = [NSMutableArray arrayWithCapacity:[value count]];
        for (id item in value) [array addObject:KamoJSONValue(item, KamoPropertyObject)];
        return array;
    }
    return value;
}

- (id)JSONRepresentation {
    Class cls = [self class];
    NSMutableSet *hidden = [NSMutableSet new];
    for (NSString *name in [cls hidden]) {
        [hidden addObject:[cls columnForName:name] ?: name];
    }
    NSMutableDictionary *json = [NSMutableDictionary new];
    for (KamoORMModelProperty *property in [cls modelInfo].properties) {
        if ([hidden containsObject:property.column]) continue;
        json[property.column] = KamoJSONValue([self valueForKey:property.name], property.kind);
    }
    for (NSString *relation in _preloaded) {
        NSString *key = KamoORMSnakeCase(relation);
        if ([hidden containsObject:key] || [hidden containsObject:relation]) continue;
        json[key] = KamoJSONValue(_preloaded[relation], KamoPropertyObject);
    }
    return json;
}

- (NSString *)description {
    NSMutableArray *parts = [NSMutableArray new];
    for (KamoORMModelProperty *property in [[self class] modelInfo].properties) {
        [parts addObject:[NSString stringWithFormat:@"%@=%@", property.column, [self valueForKey:property.name] ?: @"nil"]];
    }
    return [NSString stringWithFormat:@"<%@ %@>", NSStringFromClass([self class]), [parts componentsJoinedByString:@" "]];
}

@end

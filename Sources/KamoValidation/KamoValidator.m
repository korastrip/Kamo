#import "KamoValidationPrivate.h"
#import <KamoValidation/KamoValidator.h>

NSErrorDomain const KamoValidationErrorDomain = @"KamoValidationErrorDomain";
const NSInteger KamoValidationErrorFailed = 422;
NSString *const KamoValidationErrorsKey = @"KamoValidationErrors";

#pragma mark - Errors

@implementation KamoValidationError

- (instancetype)init {
    return [self initWithField:@"" rule:@"" message:@""];
}

- (instancetype)initWithField:(NSString *)field rule:(NSString *)rule message:(NSString *)message {
    if ((self = [super init])) {
        _field = [field copy];
        _rule = [rule copy];
        _message = [message copy];
    }
    return self;
}

- (NSDictionary<NSString *, NSString *> *)JSONRepresentation {
    return @{@"field": _field, @"rule": _rule, @"message": _message};
}

- (NSString *)description {
    return [NSString stringWithFormat:@"%@ (%@): %@", _field, _rule, _message];
}

@end

@implementation KamoValidationErrors

- (instancetype)init {
    return [self initWithErrors:@[]];
}

- (instancetype)initWithErrors:(NSArray<KamoValidationError *> *)errors {
    if ((self = [super init])) {
        _all = [errors copy] ?: @[];
        NSMutableDictionary<NSString *, NSMutableArray *> *byField = [NSMutableDictionary dictionary];
        for (KamoValidationError *error in _all) {
            NSMutableArray *messages = byField[error.field];
            if (messages == nil) byField[error.field] = messages = [NSMutableArray array];
            [messages addObject:error.message];
        }
        NSMutableDictionary *frozen = [NSMutableDictionary dictionaryWithCapacity:byField.count];
        for (NSString *field in byField) frozen[field] = [byField[field] copy];
        _dictionary = [frozen copy];
    }
    return self;
}

- (NSUInteger)count {
    return _all.count;
}

- (BOOL)hasErrorForField:(NSString *)field {
    return _dictionary[field] != nil;
}

- (NSArray<NSString *> *)messagesForField:(NSString *)field {
    return _dictionary[field] ?: @[];
}

- (NSString *)firstMessageForField:(NSString *)field {
    return _dictionary[field].firstObject;
}

- (NSArray<NSDictionary<NSString *, NSString *> *> *)JSONRepresentation {
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:_all.count];
    for (KamoValidationError *error in _all) [list addObject:[error JSONRepresentation]];
    return [list copy];
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoValidationErrors %@>", _all];
}

@end

#pragma mark - Global messages

static NSDictionary<NSString *, NSString *> *KamoGlobalMessages;

static NSDictionary<NSString *, NSString *> *KamoCurrentGlobalMessages(void) {
    @synchronized ([KamoValidator class]) {
        return KamoGlobalMessages ?: @{};
    }
}

#pragma mark - Run

/// "tags.0.name" -> "tags.*.name"
static NSString *KamoWildcardPath(NSString *path) {
    NSArray<NSString *> *segments = [path componentsSeparatedByString:@"."];
    NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:segments.count];
    for (NSString *segment in segments) {
        BOOL index = segment.length > 0 && [segment rangeOfCharacterFromSet:nonDigits].location == NSNotFound;
        [out addObject:index ? @"*" : segment];
    }
    return [out componentsJoinedByString:@"."];
}

/// Replaces {{ key }} placeholders (spaces optional). Unknown keys are kept.
static NSString *KamoInterpolate(NSString *template, NSDictionary<NSString *, NSString *> *values) {
    if ([template rangeOfString:@"{{"].location == NSNotFound) return template;
    NSMutableString *out = [NSMutableString stringWithCapacity:template.length];
    NSUInteger cursor = 0, length = template.length;
    while (cursor < length) {
        NSRange open = [template rangeOfString:@"{{" options:0 range:NSMakeRange(cursor, length - cursor)];
        if (open.location == NSNotFound) break;
        NSRange close = [template rangeOfString:@"}}" options:0 range:NSMakeRange(NSMaxRange(open), length - NSMaxRange(open))];
        if (close.location == NSNotFound) break;
        [out appendString:[template substringWithRange:NSMakeRange(cursor, open.location - cursor)]];
        NSString *key = [[template substringWithRange:NSMakeRange(NSMaxRange(open), close.location - NSMaxRange(open))]
                         stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *replacement = values[key];
        [out appendString:replacement ?: [template substringWithRange:NSMakeRange(open.location, NSMaxRange(close) - open.location)]];
        cursor = NSMaxRange(close);
    }
    if (cursor < length) [out appendString:[template substringFromIndex:cursor]];
    return [out copy];
}

@implementation KamoValidationRun {
    NSMutableArray<KamoValidationError *> *_errors;
    NSDictionary<NSString *, NSString *> *_schemaMessages;
    NSDictionary<NSString *, NSString *> *_fieldNames;
    NSDictionary<NSString *, NSString *> *_globalMessages;
}

- (instancetype)initWithRoot:(id)root meta:(NSDictionary *)meta rootSchema:(KamoObjectSchema *)rootSchema {
    if ((self = [super init])) {
        _root = root;
        _meta = [meta copy] ?: @{};
        _errors = [NSMutableArray array];
        _schemaMessages = rootSchema.messageOverrides ?: @{};
        _fieldNames = rootSchema.fieldNameOverrides ?: @{};
        _globalMessages = KamoCurrentGlobalMessages();
    }
    return self;
}

- (NSUInteger)errorCount {
    return _errors.count;
}

- (KamoField *)fieldNamed:(NSString *)name path:(NSString *)path parent:(id)parent {
    return [[KamoField alloc] initWithName:name path:path parent:parent root:_root meta:_meta];
}

- (void)reportFailure:(KamoFailure *)failure atPath:(NSString *)path {
    NSString *wildcard = KamoWildcardPath(path);
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%@.%@", path, failure.rule]];
    if (![wildcard isEqualToString:path]) [keys addObject:[NSString stringWithFormat:@"%@.%@", wildcard, failure.rule]];
    [keys addObject:failure.rule];

    NSString *template = failure.message;
    for (NSDictionary *table in @[_schemaMessages, _globalMessages]) {
        for (NSString *key in keys) {
            if (template) break;
            id candidate = table[key];
            if ([candidate isKindOfClass:[NSString class]]) template = candidate;
        }
    }
    if (template == nil) template = failure.defaultMessage;

    NSMutableDictionary<NSString *, NSString *> *values = [NSMutableDictionary dictionary];
    [failure.args enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
        values[key] = KamoValidationFormatArgument(value);
    }];
    NSString *otherField = failure.args[@"otherField"];
    if ([otherField isKindOfClass:[NSString class]]) {
        NSRange dot = [path rangeOfString:@"." options:NSBackwardsSearch];
        NSString *otherPath = dot.location == NSNotFound
            ? otherField : [[path substringToIndex:dot.location + 1] stringByAppendingString:otherField];
        values[@"otherField"] = _fieldNames[otherPath] ?: otherField;
    }
    values[@"field"] = _fieldNames[path] ?: _fieldNames[wildcard] ?: path;

    NSString *message = KamoInterpolate(template, values);
    [_errors addObject:[[KamoValidationError alloc] initWithField:path rule:failure.rule message:message]];
}

- (KamoValidationErrors *)errors {
    return [[KamoValidationErrors alloc] initWithErrors:_errors];
}

@end

#pragma mark - Validator

@implementation KamoValidator

+ (NSDictionary<NSString *, id> *)validate:(id)data schema:(KamoObjectSchema *)schema error:(NSError **)error {
    return [self validate:data schema:schema meta:nil error:error];
}

+ (NSDictionary<NSString *, id> *)validate:(id)data
                                    schema:(KamoObjectSchema *)schema
                                      meta:(NSDictionary<NSString *, id> *)meta
                                     error:(NSError **)error {
    NSDictionary *input = [data isKindOfClass:[NSDictionary class]] ? data : @{};
    KamoValidationRun *run = [[KamoValidationRun alloc] initWithRoot:input meta:meta rootSchema:schema];
    KamoField *rootField = [run fieldNamed:@"" path:@"" parent:nil];

    id output = [schema validateEntries:input field:rootField run:run];
    // Rules attached to the root object itself (cross-field checks) run once
    // every field is valid, on the validated output.
    if (run.errorCount == 0) {
        for (KamoStep step in schema.steps) {
            output = step(output, rootField);
            if ([output isKindOfClass:[KamoFailure class]]) {
                [run reportFailure:output atPath:@""];
                break;
            }
        }
    }

    if (run.errorCount > 0) {
        if (error) {
            KamoValidationErrors *errors = [run errors];
            *error = [NSError errorWithDomain:KamoValidationErrorDomain
                                         code:KamoValidationErrorFailed
                                     userInfo:@{NSLocalizedDescriptionKey: errors.all.firstObject.message ?: @"Validation failed",
                                                KamoValidationErrorsKey: errors}];
        }
        return nil;
    }
    return [output isKindOfClass:[NSDictionary class]] ? output : @{};
}

+ (id)validateValue:(id)value schema:(KamoSchema *)schema field:(NSString *)name errors:(KamoValidationErrors **)errors {
    KamoValidationRun *run = [[KamoValidationRun alloc] initWithRoot:value meta:nil rootSchema:nil];
    KamoField *field = [run fieldNamed:name path:name parent:nil];
    id output = [schema validate:value field:field run:run];
    if (errors) *errors = run.errorCount > 0 ? [run errors] : nil;
    return run.errorCount > 0 ? nil : output;
}

+ (void)setMessage:(NSString *)message forKey:(NSString *)key {
    [self setMessages:@{key: message}];
}

+ (void)setMessages:(NSDictionary<NSString *, NSString *> *)messages {
    @synchronized ([KamoValidator class]) {
        NSMutableDictionary *merged = [KamoGlobalMessages mutableCopy] ?: [NSMutableDictionary dictionary];
        [merged addEntriesFromDictionary:messages];
        KamoGlobalMessages = [merged copy];
    }
}

+ (NSDictionary<NSString *, NSString *> *)messages {
    return KamoCurrentGlobalMessages();
}

+ (void)resetMessages {
    @synchronized ([KamoValidator class]) {
        KamoGlobalMessages = nil;
    }
}

@end

#import "KamoSessionInternal.h"
#import "KamoSecurityPrivate.h"
#import "KamoCrypto.h"

#include <math.h>

NSString *const KamoSessionOldInputKey = @"old";
NSString *const KamoSessionErrorsKey = @"errors";
NSString *const KamoSessionFlashBagKey = @"__flash";
NSString *const KamoSessionTimestampKey = @"__t";

id KamoSessionSanitizeJSONValue(id value) {
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNull class]]) {
        return value;
    }
    if ([value isKindOfClass:[NSNumber class]]) {
        double d = [value doubleValue];
        return (isnan(d) || isinf(d)) ? nil : value;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id item in value) {
            id clean = KamoSessionSanitizeJSONValue(item);
            if (clean) [out addObject:clean];
        }
        return out;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        [(NSDictionary *)value enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
            if (![key isKindOfClass:[NSString class]]) return;
            id clean = KamoSessionSanitizeJSONValue(obj);
            if (clean) out[key] = clean;
        }];
        return out;
    }
    return nil;
}

BOOL KamoIsJSONCompatible(id value) {
    if ([value isKindOfClass:[NSString class]] || [value isKindOfClass:[NSNull class]]) return YES;
    if ([value isKindOfClass:[NSNumber class]]) {
        double d = [value doubleValue];
        return !isnan(d) && !isinf(d);
    }
    if ([value isKindOfClass:[NSArray class]]) {
        for (id item in value) {
            if (!KamoIsJSONCompatible(item)) return NO;
        }
        return YES;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        for (id key in value) {
            if (![key isKindOfClass:[NSString class]] || !KamoIsJSONCompatible(value[key])) return NO;
        }
        return YES;
    }
    return NO;
}

static void KamoSessionRequireJSONValue(NSString *key, id value) {
    if (![key isKindOfClass:[NSString class]]) {
        [NSException raise:NSInvalidArgumentException format:@"KamoSession keys must be strings"];
    }
    if (!KamoIsJSONCompatible(value)) {
        [NSException raise:NSInvalidArgumentException
                    format:@"KamoSession value for \"%@\" is not JSON-compatible (%@): store NSString, "
                           @"NSNumber, NSNull, NSArray or NSDictionary values only", key, [value class]];
    }
}

static void KamoSessionRequireUserKey(NSString *key) {
    if ([key isEqualToString:KamoSessionFlashBagKey] || [key isEqualToString:KamoSessionTimestampKey]) {
        [NSException raise:NSInvalidArgumentException format:@"KamoSession key \"%@\" is reserved", key];
    }
}

@implementation KamoSession {
    NSMutableDictionary<NSString *, id> *_values;
    NSMutableDictionary<NSString *, id> *_pendingFlash;
}

KAMO_UNAVAILABLE_INIT

+ (instancetype)session {
    return [[self alloc] initWithId:[KamoCrypto randomToken] data:nil isNew:YES];
}

- (instancetype)initWithId:(NSString *)sessionId data:(NSDictionary<NSString *, id> *)data isNew:(BOOL)isNew {
    if ((self = [super init])) {
        _sessionId = [sessionId copy];
        _fresh = isNew;
        _values = [NSMutableDictionary dictionary];
        _pendingFlash = [NSMutableDictionary dictionary];
        _flashMessages = @{};

        if ([data isKindOfClass:[NSDictionary class]]) {
            [_values addEntriesFromDictionary:data];
            id flash = _values[KamoSessionFlashBagKey];
            if ([flash isKindOfClass:[NSDictionary class]] && [flash count] > 0) {
                _flashMessages = [flash copy];
                // The stored flash bag must be dropped, so the session is rewritten.
                _dirty = YES;
            }
            id timestamp = _values[KamoSessionTimestampKey];
            if ([timestamp isKindOfClass:[NSNumber class]]) {
                _lastWrittenAt = [timestamp doubleValue];
            }
            [_values removeObjectForKey:KamoSessionFlashBagKey];
            [_values removeObjectForKey:KamoSessionTimestampKey];
        }
    }
    return self;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoSession %@ keys=%@>", _sessionId, _values.allKeys];
}

#pragma mark Values

- (id)get:(NSString *)key {
    return _values[key];
}

- (id)get:(NSString *)key default:(id)defaultValue {
    return _values[key] ?: defaultValue;
}

- (void)set:(NSString *)key value:(id)value {
    if (!value) {
        [self remove:key];
        return;
    }
    KamoSessionRequireUserKey(key);
    KamoSessionRequireJSONValue(key, value);
    _values[key] = value;
    _dirty = YES;
}

- (BOOL)has:(NSString *)key {
    return _values[key] != nil;
}

- (void)remove:(NSString *)key {
    if (_values[key]) {
        [_values removeObjectForKey:key];
        _dirty = YES;
    }
}

- (id)pull:(NSString *)key {
    id value = _values[key];
    [self remove:key];
    return value;
}

- (NSDictionary<NSString *, id> *)all {
    return [_values copy];
}

- (void)clear {
    if (_values.count || _pendingFlash.count) _dirty = YES;
    [_values removeAllObjects];
    [_pendingFlash removeAllObjects];
}

#pragma mark Flash

- (void)flash:(NSString *)key value:(id)value {
    KamoSessionRequireJSONValue(key, value);
    _pendingFlash[key] = value;
    _dirty = YES;
}

- (void)flashAll:(NSDictionary<NSString *, id> *)values {
    [values enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
        [self flash:key value:value];
    }];
}

- (NSDictionary<NSString *, id> *)pendingFlashMessages {
    return [_pendingFlash copy];
}

- (void)reflash {
    [self reflashExcept:@[]];
}

- (void)reflashOnly:(NSArray<NSString *> *)keys {
    for (NSString *key in keys) {
        id value = _flashMessages[key];
        if (value && !_pendingFlash[key]) {
            _pendingFlash[key] = value;
            _dirty = YES;
        }
    }
}

- (void)reflashExcept:(NSArray<NSString *> *)keys {
    NSMutableArray *kept = [_flashMessages.allKeys mutableCopy];
    [kept removeObjectsInArray:keys];
    [self reflashOnly:kept];
}

- (void)flashInput:(NSDictionary<NSString *, id> *)input {
    NSDictionary *clean = KamoSessionSanitizeJSONValue(input) ?: @{};
    _pendingFlash[KamoSessionOldInputKey] = clean;
    _dirty = YES;
}

- (NSDictionary<NSString *, id> *)currentInput {
    return _requestInput ?: [_request all] ?: @{};
}

- (void)flashExcept:(NSArray<NSString *> *)keys {
    NSMutableDictionary *input = [[self currentInput] mutableCopy];
    [input removeObjectsForKeys:keys];
    [self flashInput:input];
}

- (void)flashOnly:(NSArray<NSString *> *)keys {
    NSDictionary *all = [self currentInput];
    NSMutableDictionary *input = [NSMutableDictionary dictionary];
    for (NSString *key in keys) {
        id value = all[key];
        if (value) input[key] = value;
    }
    [self flashInput:input];
}

- (id)old:(NSString *)key {
    id node = _flashMessages[KamoSessionOldInputKey];
    for (NSString *part in [key componentsSeparatedByString:@"."]) {
        if ([node isKindOfClass:[NSDictionary class]]) {
            node = node[part];
        } else if ([node isKindOfClass:[NSArray class]]) {
            NSInteger index = part.integerValue;
            BOOL numeric = part.length && [part rangeOfCharacterFromSet:
                [[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
            node = (numeric && index < (NSInteger)[node count]) ? node[index] : nil;
        } else {
            return nil;
        }
    }
    return node;
}

#pragma mark Lifecycle

- (void)regenerate {
    if (!_previousSessionId) _previousSessionId = _sessionId;
    _sessionId = [KamoCrypto randomToken];
    _dirty = YES;
}

- (void)destroy {
    if (!_previousSessionId) _previousSessionId = _sessionId;
    [_values removeAllObjects];
    [_pendingFlash removeAllObjects];
    _destroyed = YES;
    _dirty = YES;
}

- (NSDictionary<NSString *, id> *)serializableData {
    NSMutableDictionary *data = [_values mutableCopy];
    if (_pendingFlash.count) data[KamoSessionFlashBagKey] = [_pendingFlash copy];
    return data;
}

@end

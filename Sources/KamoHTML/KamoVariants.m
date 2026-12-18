#import "KamoVariants.h"
#import "KamoTailwind.h"

/// Selection values are compared as strings; @YES/@NO become "true"/"false".
static NSString *KamoVariantKey(id value) {
    if (!value || value == [NSNull null]) return nil;
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value isKindOfClass:[NSNumber class]]) {
        const char *type = [value objCType];
        BOOL isBool = type && type[1] == '\0' && (type[0] == 'c' || type[0] == 'C' || type[0] == 'B');
        if (isBool) return [value boolValue] ? @"true" : @"false";
        return [value stringValue];
    }
    return [value description];
}

@implementation KamoVariants

+ (instancetype)base:(NSString *)base
            variants:(NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *)variants
            defaults:(NSDictionary<NSString *, id> *)defaults {
    return [self base:base variants:variants compounds:nil defaults:defaults];
}

+ (instancetype)base:(NSString *)base
            variants:(NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *)variants
           compounds:(NSArray<NSDictionary<NSString *, id> *> *)compounds
            defaults:(NSDictionary<NSString *, id> *)defaults {
    KamoVariants *styles = [[self alloc] init];
    styles->_base = [base copy] ?: @"";
    styles->_variants = [variants copy] ?: @{};
    styles->_compounds = [compounds copy] ?: @[];
    styles->_defaults = [defaults copy] ?: @{};
    return styles;
}

- (NSString *)classes {
    return [self classes:nil extra:nil];
}

- (NSString *)classes:(NSDictionary<NSString *, id> *)selection {
    return [self classes:selection extra:nil];
}

- (NSString *)classes:(NSDictionary<NSString *, id> *)selection extra:(NSString *)extra {
    NSMutableDictionary<NSString *, NSString *> *chosen = [NSMutableDictionary dictionary];
    for (NSString *name in _variants) {
        // An explicit NSNull in the selection clears the default.
        id value = selection[name] ?: _defaults[name];
        NSString *key = KamoVariantKey(value);
        if (key) chosen[name] = key;
    }

    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:_base];
    for (NSString *name in [_variants.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *key = chosen[name];
        NSString *classes = key ? _variants[name][key] : nil;
        if (classes.length) [parts addObject:classes];
    }
    for (NSDictionary<NSString *, id> *compound in _compounds) {
        BOOL matches = YES;
        for (NSString *name in compound) {
            if ([name isEqualToString:@"class"]) continue;
            id expected = compound[name];
            NSString *actual = chosen[name];
            if ([expected isKindOfClass:[NSArray class]]) {
                BOOL any = NO;
                for (id option in expected) any = any || [KamoVariantKey(option) isEqualToString:actual];
                matches = any;
            } else {
                matches = [KamoVariantKey(expected) isEqualToString:actual];
            }
            if (!matches) break;
        }
        NSString *classes = compound[@"class"];
        if (matches && [classes isKindOfClass:[NSString class]] && classes.length) [parts addObject:classes];
    }
    if (extra.length) [parts addObject:extra];
    return [KamoTailwind mergeClasses:[parts componentsJoinedByString:@" "]];
}

@end

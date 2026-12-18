#import "KamoCLIArguments.h"

NSErrorDomain const KamoCLIErrorDomain = @"KamoCLIErrorDomain";

NSError *KamoCLIError(NSString *message) {
    return [NSError errorWithDomain:KamoCLIErrorDomain
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation KamoCLIOption

+ (instancetype)flag:(NSString *)name summary:(NSString *)summary {
    return [self flag:name shortName:nil summary:summary];
}

+ (instancetype)flag:(NSString *)name shortName:(NSString *)shortName summary:(NSString *)summary {
    KamoCLIOption *option = [self new];
    option->_name = [name copy];
    option->_shortName = [shortName copy];
    option->_summary = [summary copy];
    return option;
}

+ (instancetype)option:(NSString *)name value:(NSString *)valueName summary:(NSString *)summary {
    KamoCLIOption *option = [self flag:name summary:summary];
    option->_valueName = [valueName copy];
    return option;
}

- (BOOL)takesValue {
    return self.valueName != nil;
}

@end

@implementation KamoCLIArguments

+ (instancetype)parse:(NSArray<NSString *> *)arguments
              options:(NSArray<KamoCLIOption *> *)options
                error:(NSError **)error {
    NSMutableDictionary<NSString *, KamoCLIOption *> *byName = [NSMutableDictionary dictionary];
    for (KamoCLIOption *option in options) {
        byName[option.name] = option;
        if (option.shortName) byName[option.shortName] = option;
    }

    NSMutableArray<NSString *> *positional = [NSMutableArray array];
    NSMutableDictionary<NSString *, id> *values = [NSMutableDictionary dictionary];
    BOOL optionsEnded = NO;

    for (NSUInteger i = 0; i < arguments.count; i++) {
        NSString *arg = arguments[i];
        if (optionsEnded || ![arg hasPrefix:@"-"] || arg.length == 1) {
            [positional addObject:arg];
            continue;
        }
        if ([arg isEqualToString:@"--"]) {
            optionsEnded = YES;
            continue;
        }

        BOOL isLong = [arg hasPrefix:@"--"];
        NSString *key = [arg substringFromIndex:isLong ? 2 : 1];
        NSString *inlineValue = nil;
        NSRange equals = [key rangeOfString:@"="];
        if (isLong && equals.location != NSNotFound) {
            inlineValue = [key substringFromIndex:NSMaxRange(equals)];
            key = [key substringToIndex:equals.location];
        }

        KamoCLIOption *option = byName[key];
        if (!option || (!isLong && ![option.shortName isEqualToString:key])
            || (isLong && ![option.name isEqualToString:key])) {
            if (error) *error = KamoCLIError([NSString stringWithFormat:@"Unknown option '%@'.", arg]);
            return nil;
        }

        if (option.takesValue) {
            NSString *value = inlineValue;
            if (!value) {
                if (i + 1 >= arguments.count) {
                    if (error) *error = KamoCLIError([NSString stringWithFormat:@"Option --%@ expects a value (--%@ <%@>).",
                                                      option.name, option.name, option.valueName]);
                    return nil;
                }
                value = arguments[++i];
            }
            values[option.name] = value;
        } else {
            if (inlineValue) {
                if (error) *error = KamoCLIError([NSString stringWithFormat:@"Option --%@ does not take a value.", option.name]);
                return nil;
            }
            values[option.name] = @YES;
        }
    }

    KamoCLIArguments *result = [self new];
    result->_positional = [positional copy];
    result->_options = [values copy];
    return result;
}

- (BOOL)flag:(NSString *)name {
    return [self.options[name] isEqual:@YES];
}

- (NSString *)value:(NSString *)name {
    id value = self.options[name];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

@end

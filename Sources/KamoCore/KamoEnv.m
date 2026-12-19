#import "KamoEnv.h"

#include <stdlib.h>

static NSString *const KamoEnvErrorDomain = @"KamoEnvErrorDomain";

/// Parses the value part of a KEY=value line (everything after "=").
static NSString *KamoEnvParseValue(NSString *raw) {
    NSString *value = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (value.length == 0) return @"";

    unichar quote = [value characterAtIndex:0];
    if (quote == '"' || quote == '\'') {
        NSMutableString *out = [NSMutableString string];
        for (NSUInteger i = 1; i < value.length; i++) {
            unichar c = [value characterAtIndex:i];
            if (c == quote) return out;  // anything after the closing quote is ignored
            if (quote == '"' && c == '\\' && i + 1 < value.length) {
                unichar n = [value characterAtIndex:++i];
                switch (n) {
                    case 'n': [out appendString:@"\n"]; break;
                    case 'r': [out appendString:@"\r"]; break;
                    case 't': [out appendString:@"\t"]; break;
                    default: [out appendFormat:@"%C", n]; break;
                }
                continue;
            }
            [out appendFormat:@"%C", c];
        }
        // No closing quote: keep the raw value rather than guessing.
        return value;
    }

    // Unquoted: " #" or "\t#" starts an inline comment. Looked for in the
    // untrimmed value, so "KEY= # note" is empty rather than "# note".
    value = raw;
    NSRange comment = [value rangeOfString:@" #"];
    NSRange tab = [value rangeOfString:@"\t#"];
    if (tab.location < comment.location) comment = tab;
    if (comment.location != NSNotFound) value = [value substringToIndex:comment.location];
    return [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
}

static NSDictionary<NSString *, NSString *> *KamoEnvParse(NSString *contents) {
    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    NSCharacterSet *ws = [NSCharacterSet whitespaceCharacterSet];
    contents = [contents stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    for (NSString *rawLine in [contents componentsSeparatedByString:@"\n"]) {
        NSString *line = [rawLine stringByTrimmingCharactersInSet:ws];
        if (line.length == 0 || [line hasPrefix:@"#"]) continue;
        if ([line hasPrefix:@"export "] || [line hasPrefix:@"export\t"]) {
            line = [[line substringFromIndex:7] stringByTrimmingCharactersInSet:ws];
        }
        NSRange eq = [line rangeOfString:@"="];
        if (eq.location == NSNotFound || eq.location == 0) continue;
        NSString *key = [[line substringToIndex:eq.location] stringByTrimmingCharactersInSet:ws];
        if (key.length == 0 || [key rangeOfCharacterFromSet:ws].location != NSNotFound) continue;
        values[key] = KamoEnvParseValue([line substringFromIndex:eq.location + 1]);
    }
    return values;
}

@implementation KamoEnv {
    NSLock *_lock;
    NSMutableDictionary<NSString *, NSString *> *_fileValues;
    NSMutableDictionary<NSString *, NSString *> *_overrides;
}

+ (instancetype)sharedEnv {
    static KamoEnv *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[KamoEnv alloc] initWithFile:@".env"];
    });
    return shared;
}

- (instancetype)init {
    return [self initWithFile:nil];
}

- (instancetype)initWithFile:(NSString *)path {
    if ((self = [super init])) {
        _lock = [NSLock new];
        _fileValues = [NSMutableDictionary dictionary];
        _overrides = [NSMutableDictionary dictionary];
        if (path && [[NSFileManager defaultManager] fileExistsAtPath:path]) {
            [self loadFile:path error:NULL];
        }
    }
    return self;
}

- (BOOL)loadFile:(NSString *)path error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSString *contents = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (contents == nil) {
        if (error) {
            NSString *message = [NSString stringWithFormat:@"Cannot read env file %@", path];
            *error = [NSError errorWithDomain:KamoEnvErrorDomain
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: message}];
        }
        return NO;
    }
    NSDictionary *values = KamoEnvParse(contents);
    [_lock lock];
    [_fileValues addEntriesFromDictionary:values];
    [_lock unlock];
    return YES;
}

- (NSString *)get:(NSString *)key {
    if (key.length == 0) return nil;
    [_lock lock];
    NSString *value = _overrides[key];
    [_lock unlock];
    if (value) return value;

    const char *real = getenv(key.UTF8String);
    if (real) return [NSString stringWithUTF8String:real];

    [_lock lock];
    value = _fileValues[key];
    [_lock unlock];
    return value;
}

- (NSString *)get:(NSString *)key default:(NSString *)defaultValue {
    NSString *value = [self get:key];
    return value.length ? value : defaultValue;
}

- (NSInteger)integer:(NSString *)key default:(NSInteger)defaultValue {
    NSString *value = [[self get:key] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (value.length == 0) return defaultValue;
    NSScanner *scanner = [NSScanner scannerWithString:value];
    long long result = 0;
    if (![scanner scanLongLong:&result] || !scanner.isAtEnd) return defaultValue;
    return (NSInteger)result;
}

- (BOOL)boolean:(NSString *)key default:(BOOL)defaultValue {
    NSString *value = [[self get:key] lowercaseString];
    if (value.length == 0) return defaultValue;
    if ([@[ @"1", @"true", @"yes", @"on" ] containsObject:value]) return YES;
    if ([@[ @"0", @"false", @"no", @"off" ] containsObject:value]) return NO;
    return defaultValue;
}

- (NSString *)require:(NSString *)key {
    NSString *value = [self get:key];
    if (value.length == 0) {
        [NSException raise:NSInternalInconsistencyException
                    format:@"Missing required environment variable %@", key];
    }
    return value;
}

- (void)set:(NSString *)key value:(NSString *)value {
    if (key.length == 0) return;
    [_lock lock];
    if (value) {
        _overrides[key] = [value copy];
    } else {
        [_overrides removeObjectForKey:key];
    }
    [_lock unlock];
}

- (NSString *)environment {
    return [[self get:@"KAMO_ENV" default:@"development"] lowercaseString];
}

- (BOOL)isProduction {
    return [self.environment isEqualToString:@"production"];
}

- (BOOL)isDevelopment {
    return [self.environment isEqualToString:@"development"];
}

- (BOOL)isTest {
    return [self.environment isEqualToString:@"test"];
}

@end

NSString *KamoEnvGet(NSString *key, NSString *defaultValue) {
    return [[KamoEnv sharedEnv] get:key default:defaultValue];
}

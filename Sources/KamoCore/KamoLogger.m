#import "KamoLogger.h"
#import "KamoEnv.h"

#include <stdio.h>
#include <time.h>

static KamoLogLevel KamoLogLevelFromString(NSString *string) {
    NSString *name = string.lowercaseString;
    if ([name isEqualToString:@"debug"] || [name isEqualToString:@"trace"]) return KamoLogLevelDebug;
    if ([name isEqualToString:@"warn"] || [name isEqualToString:@"warning"]) return KamoLogLevelWarn;
    if ([name isEqualToString:@"error"] || [name isEqualToString:@"fatal"]) return KamoLogLevelError;
    if ([name isEqualToString:@"silent"] || [name isEqualToString:@"none"]) return KamoLogLevelSilent;
    return KamoLogLevelInfo;
}

static const char *KamoLogLevelLabel(KamoLogLevel level) {
    switch (level) {
        case KamoLogLevelDebug: return "DEBUG";
        case KamoLogLevelInfo: return "INFO ";
        case KamoLogLevelWarn: return "WARN ";
        case KamoLogLevelError: return "ERROR";
        default: return "LOG  ";
    }
}

@implementation KamoLogger {
    NSLock *_lock;
}

+ (instancetype)sharedLogger {
    static KamoLogger *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [KamoLogger new];
    });
    return shared;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSLock new];
        _level = KamoLogLevelFromString([[KamoEnv sharedEnv] get:@"LOG_LEVEL" default:@"info"]);
    }
    return self;
}

- (void)log:(KamoLogLevel)level message:(NSString *)message {
    if (level < self.level || level >= KamoLogLevelSilent) return;

    // strftime on a gmtime_r result is thread-safe, unlike a shared NSDateFormatter.
    char stamp[32];
    time_t now = time(NULL);
    struct tm tm;
    gmtime_r(&now, &tm);
    strftime(stamp, sizeof stamp, "%Y-%m-%dT%H:%M:%SZ", &tm);

    NSString *line = [NSString stringWithFormat:@"%s %s %@", stamp, KamoLogLevelLabel(level), message ?: @""];
    void (^output)(KamoLogLevel, NSString *) = self.outputHandler;
    if (output) {
        output(level, line);
        return;
    }
    [_lock lock];
    fprintf(stderr, "%s\n", line.UTF8String ?: "");
    fflush(stderr);
    [_lock unlock];
}

@end

#define KAMO_LOG_IMPL(lvl)                                                         \
    do {                                                                           \
        KamoLogger *logger = [KamoLogger sharedLogger];                            \
        if ((lvl) < logger.level) return;                                          \
        va_list args;                                                              \
        va_start(args, format);                                                    \
        NSString *message = [[NSString alloc] initWithFormat:format arguments:args]; \
        va_end(args);                                                              \
        [logger log:(lvl) message:message];                                        \
    } while (0)

void KamoLogDebug(NSString *format, ...) { KAMO_LOG_IMPL(KamoLogLevelDebug); }
void KamoLogInfo(NSString *format, ...) { KAMO_LOG_IMPL(KamoLogLevelInfo); }
void KamoLogWarn(NSString *format, ...) { KAMO_LOG_IMPL(KamoLogLevelWarn); }
void KamoLogError(NSString *format, ...) { KAMO_LOG_IMPL(KamoLogLevelError); }

NSString *KamoLogEscape(NSString *string) {
    if (string.length == 0) return @"";
    NSMutableString *escaped = nil;
    for (NSUInteger i = 0; i < string.length; i++) {
        unichar c = [string characterAtIndex:i];
        BOOL control = c < 0x20 || c == 0x7F || (c >= 0x80 && c < 0xA0) || c == 0x2028 || c == 0x2029;
        if (control && !escaped) escaped = [[string substringToIndex:i] mutableCopy];
        if (control) {
            [escaped appendFormat:c > 0xFF ? @"\\u%04X" : @"\\x%02X", (unsigned)c];
        } else if (escaped) {
            [escaped appendFormat:@"%C", c];
        }
    }
    return escaped ?: string;
}

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, KamoLogLevel) {
    KamoLogLevelDebug = 0,
    KamoLogLevelInfo,
    KamoLogLevelWarn,
    KamoLogLevelError,
    KamoLogLevelSilent,
};

/// Thread-safe logger writing one line per message to stderr:
///   2026-12-18T20:30:00Z INFO  GET /posts 200 1.2ms
/// Level comes from LOG_LEVEL (debug|info|warn|error|silent), default info.
@interface KamoLogger : NSObject
+ (instancetype)sharedLogger;
@property (atomic) KamoLogLevel level;
/// Receives formatted lines instead of stderr when set (tests, custom sinks).
/// Called on the logging thread; must be thread-safe.
@property (atomic, copy, nullable) void (^outputHandler)(KamoLogLevel level, NSString *line);
- (void)log:(KamoLogLevel)level message:(NSString *)message;
@end

void KamoLogDebug(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
void KamoLogInfo(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
void KamoLogWarn(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
void KamoLogError(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// `string` with control characters (CR, LF, ESC...) written as \xNN, for
/// values from a request (paths) that must not forge or break log lines.
NSString *KamoLogEscape(NSString *_Nullable string);

NS_ASSUME_NONNULL_END

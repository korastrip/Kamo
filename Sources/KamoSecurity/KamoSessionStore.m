#import "KamoSessionStore.h"
#import "KamoSecurityPrivate.h"
#import "KamoCrypto.h"
#import <KamoCore/KamoLogger.h>

#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

BOOL KamoSessionIdIsValid(NSString *sessionId) {
    if (![sessionId isKindOfClass:[NSString class]] || sessionId.length != 43) return NO;
    for (NSUInteger i = 0; i < 43; i++) {
        unichar c = [sessionId characterAtIndex:i];
        BOOL ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_';
        if (!ok) return NO;
    }
    return YES;
}

static NSError *KamoStoreError(KamoSecurityError code, NSString *message) {
    return [NSError errorWithDomain:KamoSecurityErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSData *KamoJSONData(id object, NSError **error) {
    if (!KamoIsJSONCompatible(object)) {
        if (error) *error = KamoStoreError(KamoSecurityErrorSerialization, @"session data is not JSON-compatible");
        return nil;
    }
    return [NSJSONSerialization dataWithJSONObject:object options:0 error:error];
}

static id KamoJSONObject(NSData *data) {
    if (!data.length) return nil;
    @try {
        return [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    } @catch (NSException *e) {
        return nil;
    }
}

#pragma mark - Cookie store

@implementation KamoCookieSessionStore {
    KamoEncrypter *_encrypter;
}

KAMO_UNAVAILABLE_INIT

- (instancetype)initWithEncrypter:(KamoEncrypter *)encrypter {
    if ((self = [super init])) {
        _encrypter = encrypter;
        _maxCookieSize = 4000;
    }
    return self;
}

- (NSDictionary *)readSession:(NSString *)sessionId { return nil; }

- (BOOL)writeSession:(NSString *)sessionId data:(NSDictionary *)data maxAge:(NSTimeInterval)maxAge error:(NSError **)error {
    return YES;
}

- (void)destroySession:(NSString *)sessionId {}

- (NSString *)encodeSession:(NSString *)sessionId data:(NSDictionary *)data maxAge:(NSTimeInterval)maxAge error:(NSError **)error {
    NSDictionary *payload = @{
        @"i": sessionId,
        @"e": @((long long)([NSDate date].timeIntervalSince1970 + maxAge)),
        @"d": data,
    };
    NSData *json = KamoJSONData(payload, error);
    if (!json) return nil;
    NSString *value = [_encrypter encryptData:json purpose:@"session"];
    if (value.length > _maxCookieSize) {
        if (error) {
            *error = KamoStoreError(KamoSecurityErrorSessionTooLarge, [NSString stringWithFormat:
                @"the session is too large for the cookie store (%lu bytes, limit %lu): store less "
                @"in the session or use SESSION_DRIVER=file", (unsigned long)value.length,
                (unsigned long)_maxCookieSize]);
        }
        return nil;
    }
    return value;
}

- (NSDictionary *)decodeSessionFromCookie:(NSString *)cookieValue sessionId:(NSString **)sessionId {
    NSData *json = [_encrypter decryptData:cookieValue purpose:@"session"];
    NSDictionary *payload = KamoJSONObject(json);
    if (![payload isKindOfClass:[NSDictionary class]]) return nil;
    NSString *sid = payload[@"i"];
    NSNumber *expires = payload[@"e"];
    NSDictionary *data = payload[@"d"];
    if (!KamoSessionIdIsValid(sid) || ![expires isKindOfClass:[NSNumber class]]
        || ![data isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    if (expires.doubleValue <= [NSDate date].timeIntervalSince1970) return nil;
    *sessionId = sid;
    return data;
}

@end

#pragma mark - Memory store

@interface KamoMemorySessionEntry : NSObject
@property (nonatomic, strong) NSData *json;
@property (nonatomic) NSTimeInterval expiresAt;
@end

@implementation KamoMemorySessionEntry
@end

@implementation KamoMemorySessionStore {
    NSMutableDictionary<NSString *, KamoMemorySessionEntry *> *_entries;
    NSLock *_lock;
    NSUInteger _writes;
    NSUInteger _maxSessions;
}

- (instancetype)init {
    if ((self = [super init])) {
        _entries = [NSMutableDictionary dictionary];
        _lock = [NSLock new];
        _maxSessions = 100000;
    }
    return self;
}

- (NSUInteger)maxSessions {
    [_lock lock];
    NSUInteger value = _maxSessions;
    [_lock unlock];
    return value;
}

- (void)setMaxSessions:(NSUInteger)maxSessions {
    [_lock lock];
    _maxSessions = MAX(maxSessions, (NSUInteger)1);
    [_lock unlock];
}

- (NSDictionary *)readSession:(NSString *)sessionId {
    NSData *json = nil;
    [_lock lock];
    KamoMemorySessionEntry *entry = _entries[sessionId];
    if (entry && entry.expiresAt <= [NSDate date].timeIntervalSince1970) {
        [_entries removeObjectForKey:sessionId];
        entry = nil;
    }
    json = entry.json;
    [_lock unlock];
    // Data is kept serialized so callers never share mutable state.
    NSDictionary *data = KamoJSONObject(json);
    return [data isKindOfClass:[NSDictionary class]] ? data : nil;
}

- (BOOL)writeSession:(NSString *)sessionId data:(NSDictionary *)data maxAge:(NSTimeInterval)maxAge error:(NSError **)error {
    NSData *json = KamoJSONData(data, error);
    if (!json) return NO;
    KamoMemorySessionEntry *entry = [KamoMemorySessionEntry new];
    entry.json = json;
    entry.expiresAt = [NSDate date].timeIntervalSince1970 + maxAge;
    [_lock lock];
    if (_entries[sessionId] == nil && _entries.count >= _maxSessions) [self makeRoom];
    _entries[sessionId] = entry;
    BOOL purge = (++_writes % 128) == 0;
    [_lock unlock];
    if (purge) [self purgeExpiredSessions];
    return YES;
}

// Called with the lock held, when the store is full: drops expired
// sessions, then a tenth of the sessions, soonest to expire first.
- (void)makeRoom {
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSArray *expired = [_entries keysOfEntriesPassingTest:^BOOL(NSString *key, KamoMemorySessionEntry *entry, BOOL *stop) {
        return entry.expiresAt <= now;
    }].allObjects;
    [_entries removeObjectsForKeys:expired];
    if (_entries.count < _maxSessions) return;
    NSArray *keys = [_entries keysSortedByValueUsingComparator:^NSComparisonResult(KamoMemorySessionEntry *a, KamoMemorySessionEntry *b) {
        if (a.expiresAt < b.expiresAt) return NSOrderedAscending;
        if (a.expiresAt > b.expiresAt) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    NSUInteger evict = MIN(keys.count, _entries.count - _maxSessions + MAX(_maxSessions / 10, (NSUInteger)1));
    [_entries removeObjectsForKeys:[keys subarrayWithRange:NSMakeRange(0, evict)]];
}

- (void)destroySession:(NSString *)sessionId {
    [_lock lock];
    [_entries removeObjectForKey:sessionId];
    [_lock unlock];
}

- (void)purgeExpiredSessions {
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    [_lock lock];
    NSArray *expired = [_entries keysOfEntriesPassingTest:^BOOL(NSString *key, KamoMemorySessionEntry *entry, BOOL *stop) {
        return entry.expiresAt <= now;
    }].allObjects;
    [_entries removeObjectsForKeys:expired];
    [_lock unlock];
}

- (NSUInteger)count {
    [self purgeExpiredSessions];
    [_lock lock];
    NSUInteger count = _entries.count;
    [_lock unlock];
    return count;
}

@end

#pragma mark - File store

@implementation KamoFileSessionStore

KAMO_UNAVAILABLE_INIT

- (instancetype)initWithDirectory:(NSString *)directory {
    if ((self = [super init])) {
        _directory = [directory copy];
    }
    return self;
}

- (BOOL)ensureDirectory:(NSError **)error {
    BOOL isDir = NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:_directory isDirectory:&isDir] && isDir) return YES;
    if ([fm createDirectoryAtPath:_directory withIntermediateDirectories:YES
                       attributes:@{NSFilePosixPermissions: @0700} error:error]) {
        return YES;
    }
    // Another thread may have created it in the meantime.
    return [fm fileExistsAtPath:_directory isDirectory:&isDir] && isDir;
}

- (NSString *)pathForSession:(NSString *)sessionId {
    return [_directory stringByAppendingPathComponent:[sessionId stringByAppendingString:@".json"]];
}

static NSDictionary *KamoReadSessionFile(NSString *path, BOOL *expired) {
    NSDictionary *record = KamoJSONObject([NSData dataWithContentsOfFile:path]);
    *expired = NO;
    if (![record isKindOfClass:[NSDictionary class]]) return nil;
    NSNumber *expires = record[@"expires"];
    NSDictionary *data = record[@"data"];
    if (![expires isKindOfClass:[NSNumber class]] || ![data isKindOfClass:[NSDictionary class]]) return nil;
    if (expires.doubleValue <= [NSDate date].timeIntervalSince1970) {
        *expired = YES;
        return nil;
    }
    return data;
}

- (NSDictionary *)readSession:(NSString *)sessionId {
    if (!KamoSessionIdIsValid(sessionId)) return nil;
    NSString *path = [self pathForSession:sessionId];
    BOOL expired = NO;
    NSDictionary *data = KamoReadSessionFile(path, &expired);
    if (expired) unlink(path.fileSystemRepresentation);
    return data;
}

- (BOOL)writeSession:(NSString *)sessionId data:(NSDictionary *)data maxAge:(NSTimeInterval)maxAge error:(NSError **)error {
    if (!KamoSessionIdIsValid(sessionId)) {
        if (error) *error = KamoStoreError(KamoSecurityErrorIO, @"invalid session id");
        return NO;
    }
    NSDictionary *record = @{
        @"expires": @((long long)([NSDate date].timeIntervalSince1970 + maxAge)),
        @"data": data,
    };
    NSData *json = KamoJSONData(record, error);
    if (!json || ![self ensureDirectory:error]) return NO;

    NSString *path = [self pathForSession:sessionId];
    NSString *tmp = [_directory stringByAppendingPathComponent:
        [NSString stringWithFormat:@".%@.%@.tmp", sessionId, [KamoCrypto randomTokenWithByteLength:6]]];
    int fd = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
    BOOL ok = fd >= 0;
    const char *bytes = json.bytes;
    size_t remaining = json.length;
    while (ok && remaining > 0) {
        ssize_t n = write(fd, bytes, remaining);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) { ok = NO; break; }
        bytes += n;
        remaining -= (size_t)n;
    }
    if (fd >= 0 && close(fd) != 0) ok = NO;
    if (ok && rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation) != 0) ok = NO;
    if (!ok) {
        int saved = errno;
        unlink(tmp.fileSystemRepresentation);
        if (error) {
            *error = KamoStoreError(KamoSecurityErrorIO, [NSString stringWithFormat:
                @"cannot write session file in %@: %s", _directory, strerror(saved)]);
        }
        return NO;
    }
    // Roughly 1 write in 100 (3/256) sweeps expired files.
    if (((const uint8_t *)[KamoCrypto randomBytes:1].bytes)[0] < 3) [self purgeExpiredSessions];
    return YES;
}

- (void)destroySession:(NSString *)sessionId {
    if (!KamoSessionIdIsValid(sessionId)) return;
    unlink([self pathForSession:sessionId].fileSystemRepresentation);
}

- (void)purgeExpiredSessions {
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:_directory error:NULL];
    for (NSString *name in names) {
        if (![name hasSuffix:@".json"]) continue;
        NSString *path = [_directory stringByAppendingPathComponent:name];
        BOOL expired = NO;
        NSDictionary *data = KamoReadSessionFile(path, &expired);
        if (expired || !data) unlink(path.fileSystemRepresentation);
    }
}

@end

#import "KamoViewInternal.h"

#include <sys/stat.h>

/// A compiled template plus the file identity it was compiled from.
@interface KVCacheEntry : NSObject
@property (nonatomic, strong) KVTemplate *template;
@property (nonatomic) struct timespec mtime;
@property (nonatomic) off_t size;
@property (nonatomic) ino_t inode;
@end

@implementation KVCacheEntry
@end

static struct timespec KVModificationTime(const struct stat *st) {
#ifdef __APPLE__
    return st->st_mtimespec;
#else
    return st->st_mtim;
#endif
}

static NSString *const KVInlineName = @"<inline>";

@implementation KamoViewEngine {
    NSLock *_lock;
    // Immutable dictionaries replaced (copy-on-write, under _lock) on every
    // change and read with an atomic load: renders take no lock. They are
    // unretained; every published dictionary stays in _snapshots until the
    // engine goes away, since a render may still be reading it. Changes are
    // rare: helpers and globals at boot, the cache once per template (and
    // again when a file changes with the cache disabled).
    void *_cache;
    void *_helpers;
    void *_globals;
    NSMutableArray *_snapshots;
    NSLock *_dateLock;
    NSMutableDictionary<NSString *, NSDateFormatter *> *_formatters;
}

- (instancetype)initWithViewsPath:(NSString *)viewsPath {
    if ((self = [super init])) {
        _viewsPath = [viewsPath.stringByStandardizingPath copy];
        _fileExtension = @"kamo";
        _cacheEnabled = YES;
        _timeZone = [NSTimeZone defaultTimeZone];
        _lock = [NSLock new];
        _snapshots = [NSMutableArray array];
        [self publish:@{} in:&_cache];
        [self publish:@{} in:&_helpers];
        [self publish:@{} in:&_globals];
        _dateLock = [NSLock new];
        _formatters = [NSMutableDictionary dictionary];
        KVRegisterBuiltinHelpers(self);
    }
    return self;
}

// NS_UNAVAILABLE is a no-op on GNUstep, which then expects a definition.
- (instancetype)init {
    [self doesNotRecognizeSelector:_cmd];
    return [self initWithViewsPath:@"."];
}

#pragma mark Snapshots

// Call with _lock held (or from -init).
- (void)publish:(NSDictionary *)dictionary in:(void **)slot {
    NSDictionary *copy = [dictionary copy];
    [_snapshots addObject:copy];
    __atomic_store_n(slot, (__bridge void *)copy, __ATOMIC_RELEASE);
}

static NSDictionary *KVSnapshot(void **slot) {
    return (__bridge NSDictionary *)__atomic_load_n(slot, __ATOMIC_ACQUIRE);
}

#pragma mark Helpers and globals

- (void)registerHelper:(NSString *)name block:(KamoViewHelper)block {
    [_lock lock];
    NSMutableDictionary *helpers = [KVSnapshot(&_helpers) mutableCopy];
    helpers[name] = [block copy];
    [self publish:helpers in:&_helpers];
    [_lock unlock];
}

- (KamoViewHelper)helperNamed:(NSString *)name {
    return self.helpersSnapshot[name];
}

- (NSDictionary<NSString *, KamoViewHelper> *)helpersSnapshot {
    return KVSnapshot(&_helpers);
}

- (NSDictionary<NSString *, id> *)globals {
    return KVSnapshot(&_globals);
}

- (void)setGlobal:(id)value forKey:(NSString *)key {
    [_lock lock];
    NSMutableDictionary *globals = [KVSnapshot(&_globals) mutableCopy];
    globals[key] = value;
    [self publish:globals in:&_globals];
    [_lock unlock];
}

#pragma mark Loading

- (NSString *)stripExtension:(NSString *)name {
    NSString *suffix = [@"." stringByAppendingString:_fileExtension];
    return [name hasSuffix:suffix] ? [name substringToIndex:name.length - suffix.length] : name;
}

- (nullable NSString *)pathForView:(NSString *)name {
    name = [self stripExtension:name];
    if (name.length == 0 || [name hasPrefix:@"/"] || [name rangeOfString:@"\\"].location != NSNotFound ||
        [name rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location != NSNotFound) {
        return nil;
    }
    for (NSString *component in [name componentsSeparatedByString:@"/"]) {
        if (component.length == 0 || [component isEqualToString:@".."] || [component isEqualToString:@"."]) {
            return nil;
        }
    }
    return [[_viewsPath stringByAppendingPathComponent:name] stringByAppendingPathExtension:_fileExtension];
}

- (NSString *)displayNameForView:(NSString *)name {
    return [[self stripExtension:name] stringByAppendingFormat:@".%@", _fileExtension];
}

- (KVTemplate *)templateNamed:(NSString *)name file:(NSString *)file line:(NSUInteger)line {
    NSString *display = [self displayNameForView:name];
    NSString *path = [self pathForView:name];
    if (!path) {
        KVRaise(KamoViewErrorNotFound, file ?: display, line, @"invalid view name '%@'", name);
    }
    NSString *key = [self stripExtension:name];

    KVCacheEntry *entry = KVSnapshot(&_cache)[key];
    if (entry && self.cacheEnabled) return entry.template;

    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode)) {
        KVRaise(KamoViewErrorNotFound, file ?: display, line, @"view '%@' not found (looked for %@)", key, path);
    }
    struct timespec mtime = KVModificationTime(&st);
    if (entry && entry.mtime.tv_sec == mtime.tv_sec && entry.mtime.tv_nsec == mtime.tv_nsec &&
        entry.size == st.st_size && entry.inode == st.st_ino) {
        return entry.template;
    }

    NSData *data = [NSData dataWithContentsOfFile:path];
    NSString *source = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
    if (!source) {
        KVRaise(KamoViewErrorNotFound, file ?: display, line,
                data ? @"view '%@' is not valid UTF-8 (%@)" : @"cannot read view '%@' (%@)", key, path);
    }
    KVTemplate *template = [KVTemplate compileSource:source name:key file:display];

    KVCacheEntry *fresh = [KVCacheEntry new];
    fresh.template = template;
    fresh.mtime = mtime;
    fresh.size = st.st_size;
    fresh.inode = st.st_ino;
    [_lock lock];
    NSMutableDictionary *cache = [KVSnapshot(&_cache) mutableCopy];
    cache[key] = fresh;
    [self publish:cache in:&_cache];
    [_lock unlock];
    return template;
}

- (BOOL)viewExists:(NSString *)name {
    NSString *path = [self pathForView:name];
    BOOL directory = NO;
    return path && [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&directory] && !directory;
}

- (void)clearCache {
    [_lock lock];
    [self publish:@{} in:&_cache];
    [_lock unlock];
}

#pragma mark Rendering

static BOOL KVFail(NSError **error, NSError *value) {
    if (error) *error = value;
    return NO;
}

static NSError *KVForeignError(NSException *exception, NSString *file) {
    NSString *description = [NSString stringWithFormat:@"%@: %@: %@", file, exception.name, exception.reason];
    return [NSError errorWithDomain:KamoViewErrorDomain
                               code:KamoViewErrorRender
                           userInfo:@{
                               NSLocalizedDescriptionKey: description,
                               KamoViewErrorFileKey: file,
                               KamoViewErrorLineKey: @0,
                           }];
}

- (nullable NSString *)renderLoading:(NS_NOESCAPE KVTemplate * (^)(void))load
                                data:(NSDictionary *)data
                             display:(NSString *)display
                               error:(NSError **)error {
    KVRenderState *state = [[KVRenderState alloc] initWithEngine:self data:data];
    state.file = display;
    @try {
        KVTemplate *template = load();
        state.file = template.file;
        state.templateName = template.name;
        NSMutableString *output = [NSMutableString string];
        [template renderInto:output state:state];
        return [output copy];
    } @catch (KVException *e) {
        KVFail(error, e.errorValue);
    } @catch (NSException *e) {
        KVFail(error, KVForeignError(e, state.file));
    }
    return nil;
}

- (NSString *)renderView:(NSString *)name withData:(NSDictionary<NSString *, id> *)data error:(NSError **)error {
    return [self renderLoading:^KVTemplate * { return [self templateNamed:name file:nil line:0]; }
                          data:data
                       display:[self displayNameForView:name]
                         error:error];
}

- (NSString *)renderString:(NSString *)source withData:(NSDictionary<NSString *, id> *)data error:(NSError **)error {
    return [self renderLoading:^KVTemplate * {
                return [KVTemplate compileSource:source name:KVInlineName file:KVInlineName];
            }
                          data:data
                       display:KVInlineName
                         error:error];
}

- (BOOL)compileView:(NSString *)name error:(NSError **)error {
    @try {
        [self templateNamed:name file:nil line:0];
        return YES;
    } @catch (KVException *e) {
        return KVFail(error, e.errorValue);
    } @catch (NSException *e) {
        return KVFail(error, KVForeignError(e, [self displayNameForView:name]));
    }
}

#pragma mark Dates

- (NSString *)formatDate:(NSDate *)date format:(NSString *)format {
    if (format.length == 0) format = @"yyyy-MM-dd HH:mm:ss";
    NSTimeZone *zone = self.timeZone;
    NSString *key = [NSString stringWithFormat:@"%@|%@", zone.name, format];
    // NSDateFormatter is not documented as thread-safe on GNUstep: serialize.
    [_dateLock lock];
    NSDateFormatter *formatter = _formatters[key];
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = zone;
        formatter.dateFormat = format;
        _formatters[key] = formatter;
    }
    NSString *result = [formatter stringFromDate:date] ?: @"";
    [_dateLock unlock];
    return result;
}

@end

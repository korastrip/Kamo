#import "KamoLimiter.h"
#import "KamoSecurityPrivate.h"
#import "KamoCrypto.h"

#include <math.h>
#include <time.h>

@interface KamoLimiter ()
- (NSString *)storeKey:(NSString *)key namespace:(nullable NSString *)namespace;
- (KamoLimiterResponse *)incrementStoreKey:(NSString *)storeKey amount:(NSInteger)amount;
- (KamoThrottleException *)exceptionForResponse:(KamoLimiterResponse *)response;
@end

static NSString *KamoLimiterDefaultMessage = @"Too many requests";

static NSUInteger KamoWholeSeconds(NSTimeInterval seconds) {
    if (!(seconds > 0)) return 0;
    return (NSUInteger)ceil(seconds);
}

#pragma mark - Response

@implementation KamoLimiterResponse

KAMO_UNAVAILABLE_INIT

- (instancetype)initWithLimit:(NSUInteger)limit consumed:(NSUInteger)consumed availableIn:(NSUInteger)availableIn {
    if ((self = [super init])) {
        _limit = limit;
        _consumed = consumed;
        _availableIn = availableIn;
    }
    return self;
}

- (NSUInteger)remaining {
    return _consumed >= _limit ? 0 : _limit - _consumed;
}

- (BOOL)isExceeded {
    return _consumed > _limit;
}

- (NSString *)description {
    return [NSString stringWithFormat:@"<KamoLimiterResponse limit=%lu consumed=%lu remaining=%lu availableIn=%lu>",
            (unsigned long)_limit, (unsigned long)_consumed, (unsigned long)self.remaining, (unsigned long)_availableIn];
}

@end

#pragma mark - Exception

@implementation KamoThrottleException

+ (instancetype)exceptionWithResponse:(KamoLimiterResponse *)response {
    return [self exceptionWithResponse:response status:429 message:nil];
}

+ (instancetype)exceptionWithResponse:(KamoLimiterResponse *)response
                               status:(NSInteger)status
                              message:(NSString *)message {
    NSUInteger retryAfter = MAX(response.availableIn, (NSUInteger)1);
    NSDictionary *headers = @{
        @"Retry-After": [NSString stringWithFormat:@"%lu", (unsigned long)retryAfter],
        @"X-RateLimit-Limit": [NSString stringWithFormat:@"%lu", (unsigned long)response.limit],
        @"X-RateLimit-Remaining": [NSString stringWithFormat:@"%lu", (unsigned long)response.remaining],
    };
    KamoThrottleException *exception = [self exceptionWithStatus:status > 0 ? status : 429
                                                         message:message.length ? message : KamoLimiterDefaultMessage
                                                         payload:@{@"retryAfter": @(retryAfter)}
                                                         headers:headers];
    exception->_response = response;
    return exception;
}

@end

#pragma mark - Memory store

@implementation KamoLimiterRecord

KAMO_UNAVAILABLE_INIT

- (instancetype)initWithConsumed:(NSUInteger)consumed expiresIn:(NSTimeInterval)expiresIn {
    if ((self = [super init])) {
        _consumed = consumed;
        _expiresIn = expiresIn;
    }
    return self;
}

@end

@interface KamoLimiterEntry : NSObject {
@public
    NSUInteger consumed;
    NSTimeInterval expiresAt;
}
@end

@implementation KamoLimiterEntry
@end

static const NSTimeInterval KamoLimiterSweepInterval = 60;

@implementation KamoMemoryLimiterStore {
    NSMutableDictionary<NSString *, KamoLimiterEntry *> *_entries;
    NSLock *_lock;
    NSTimeInterval _lastSweep;
}

+ (instancetype)sharedStore {
    static KamoMemoryLimiterStore *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [KamoMemoryLimiterStore new];
    });
    return shared;
}

- (instancetype)init {
    return [self initWithMaxKeys:100000];
}

- (instancetype)initWithMaxKeys:(NSUInteger)maxKeys {
    if ((self = [super init])) {
        _maxKeys = MAX(maxKeys, (NSUInteger)1);
        _entries = [NSMutableDictionary dictionary];
        _lock = [NSLock new];
        _lastSweep = [self currentTime];
    }
    return self;
}

- (NSTimeInterval)currentTime {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (NSTimeInterval)ts.tv_sec + (NSTimeInterval)ts.tv_nsec / 1e9;
}

- (NSUInteger)count {
    [_lock lock];
    NSUInteger count = _entries.count;
    [_lock unlock];
    return count;
}

// Callers hold the lock.
- (void)sweepExpiredAt:(NSTimeInterval)now {
    NSMutableArray *expired = [NSMutableArray array];
    [_entries enumerateKeysAndObjectsUsingBlock:^(NSString *key, KamoLimiterEntry *entry, BOOL *stop) {
        if (entry->expiresAt <= now) [expired addObject:key];
    }];
    [_entries removeObjectsForKeys:expired];
    _lastSweep = now;
}

// Callers hold the lock. Makes room for one new key.
- (void)makeRoomAt:(NSTimeInterval)now {
    if (now - _lastSweep >= KamoLimiterSweepInterval) [self sweepExpiredAt:now];
    if (_entries.count < _maxKeys) return;
    [self sweepExpiredAt:now];
    if (_entries.count < _maxKeys) return;
    // Still full of live keys: evict a tenth, soonest to expire first, so
    // the store does not re-sort on every new key.
    NSArray *keys = [_entries keysSortedByValueUsingComparator:^NSComparisonResult(KamoLimiterEntry *a, KamoLimiterEntry *b) {
        if (a->expiresAt < b->expiresAt) return NSOrderedAscending;
        if (a->expiresAt > b->expiresAt) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    NSUInteger evict = MIN(keys.count, _entries.count - _maxKeys + MAX(_maxKeys / 10, (NSUInteger)1));
    [_entries removeObjectsForKeys:[keys subarrayWithRange:NSMakeRange(0, evict)]];
}

- (void)purgeExpiredKeys {
    [_lock lock];
    [self sweepExpiredAt:[self currentTime]];
    [_lock unlock];
}

- (KamoLimiterRecord *)incrementKey:(NSString *)key
                             amount:(NSInteger)amount
                              limit:(NSUInteger)limit
                           duration:(NSTimeInterval)duration
                      blockDuration:(NSTimeInterval)blockDuration {
    NSTimeInterval now = [self currentTime];
    [_lock lock];
    KamoLimiterEntry *entry = _entries[key];
    if (entry == nil || entry->expiresAt <= now) {
        if (entry == nil) [self makeRoomAt:now];
        entry = [KamoLimiterEntry new];
        entry->consumed = 0;
        entry->expiresAt = now + duration;
        _entries[key] = entry;
    }
    NSUInteger before = entry->consumed;
    if (amount >= 0) {
        NSUInteger add = (NSUInteger)amount;
        entry->consumed = before > NSUIntegerMax - add ? NSUIntegerMax : before + add;
    } else {
        NSUInteger sub = (NSUInteger)(-(amount + 1)) + 1;
        entry->consumed = before > sub ? before - sub : 0;
    }
    if (blockDuration > 0 && before <= limit && entry->consumed > limit && entry->expiresAt < now + blockDuration) {
        entry->expiresAt = now + blockDuration;
    }
    KamoLimiterRecord *record = [[KamoLimiterRecord alloc] initWithConsumed:entry->consumed
                                                                  expiresIn:entry->expiresAt - now];
    [_lock unlock];
    return record;
}

- (KamoLimiterRecord *)recordForKey:(NSString *)key {
    NSTimeInterval now = [self currentTime];
    KamoLimiterRecord *record = nil;
    [_lock lock];
    KamoLimiterEntry *entry = _entries[key];
    if (entry && entry->expiresAt > now) {
        record = [[KamoLimiterRecord alloc] initWithConsumed:entry->consumed expiresIn:entry->expiresAt - now];
    } else if (entry) {
        [_entries removeObjectForKey:key];
    }
    [_lock unlock];
    return record;
}

- (void)setKey:(NSString *)key consumed:(NSUInteger)consumed duration:(NSTimeInterval)duration {
    NSTimeInterval now = [self currentTime];
    [_lock lock];
    KamoLimiterEntry *entry = _entries[key];
    if (entry == nil) {
        [self makeRoomAt:now];
        entry = [KamoLimiterEntry new];
        _entries[key] = entry;
    }
    entry->consumed = consumed;
    entry->expiresAt = now + duration;
    [_lock unlock];
}

- (void)deleteKey:(NSString *)key {
    [_lock lock];
    [_entries removeObjectForKey:key];
    [_lock unlock];
}

- (void)clear {
    [_lock lock];
    [_entries removeAllObjects];
    [_lock unlock];
}

@end

#pragma mark - Limiter

static id<KamoLimiterStore> KamoLimiterDefaultStore;
static NSLock *KamoLimiterDefaultStoreLock;

@implementation KamoLimiter {
    NSInteger _exceededStatus;
    NSString *_exceededMessage;
    id<KamoLimiterStore> _store;
}

+ (void)initialize {
    if (self == [KamoLimiter class]) KamoLimiterDefaultStoreLock = [NSLock new];
}

+ (id<KamoLimiterStore>)defaultStore {
    [KamoLimiterDefaultStoreLock lock];
    id<KamoLimiterStore> store = KamoLimiterDefaultStore ?: [KamoMemoryLimiterStore sharedStore];
    [KamoLimiterDefaultStoreLock unlock];
    return store;
}

+ (void)setDefaultStore:(id<KamoLimiterStore>)store {
    [KamoLimiterDefaultStoreLock lock];
    KamoLimiterDefaultStore = store;
    [KamoLimiterDefaultStoreLock unlock];
}

+ (instancetype)allowRequests:(NSUInteger)requests {
    KamoLimiter *limiter = [self new];
    limiter->_requests = requests;
    return limiter;
}

+ (instancetype)noLimit {
    KamoLimiter *limiter = [self new];
    limiter->_unlimited = YES;
    return limiter;
}

- (instancetype)init {
    if ((self = [super init])) {
        _duration = 60;
        _exceededStatus = 429;
    }
    return self;
}

- (instancetype)every:(NSTimeInterval)seconds {
    if (!(seconds > 0)) {
        [NSException raise:NSInvalidArgumentException format:@"KamoLimiter -every: needs a duration above 0 seconds"];
    }
    _duration = seconds;
    return self;
}

- (instancetype)blockFor:(NSTimeInterval)seconds {
    _blockDuration = seconds > 0 ? seconds : 0;
    return self;
}

- (instancetype)usingKey:(NSString *)key {
    _key = [key copy];
    return self;
}

- (instancetype)usingStore:(id<KamoLimiterStore>)store {
    _store = store;
    return self;
}

- (instancetype)named:(NSString *)name {
    _name = [name copy];
    return self;
}

- (instancetype)limitExceededStatus:(NSInteger)status message:(NSString *)message {
    _exceededStatus = status;
    _exceededMessage = [message copy];
    return self;
}

- (id<KamoLimiterStore>)store {
    return _store ?: [KamoLimiter defaultStore];
}

+ (id<KamoMiddleware>)define:(NSString *)name block:(KamoLimiterDefinition)block {
    return [KamoThrottleMiddleware middlewareWithName:name block:block];
}

#pragma mark Internals shared with the middleware

// Keys can come from the client (a forwarded address, an email): long ones
// are hashed so a full store stays a few megabytes.
- (NSString *)storeKey:(NSString *)key namespace:(NSString *)namespace {
    if (key.length > 128) key = [@"sha256:" stringByAppendingString:[KamoCrypto sha256Hex:key]];
    NSString *prefix = _name.length ? _name : namespace;
    return prefix.length ? [NSString stringWithFormat:@"%@:%@", prefix, key ?: @""] : (key ?: @"");
}

- (KamoLimiterResponse *)responseForRecord:(KamoLimiterRecord *)record {
    return [[KamoLimiterResponse alloc] initWithLimit:_requests
                                             consumed:record.consumed
                                          availableIn:KamoWholeSeconds(record.expiresIn)];
}

- (KamoLimiterResponse *)incrementStoreKey:(NSString *)storeKey amount:(NSInteger)amount {
    if (_unlimited) {
        return [[KamoLimiterResponse alloc] initWithLimit:NSUIntegerMax consumed:0 availableIn:0];
    }
    KamoLimiterRecord *record = [self.store incrementKey:storeKey
                                                  amount:amount
                                                   limit:_requests
                                                duration:_duration
                                           blockDuration:_blockDuration];
    return [self responseForRecord:record];
}

- (KamoThrottleException *)exceptionForResponse:(KamoLimiterResponse *)response {
    return [KamoThrottleException exceptionWithResponse:response status:_exceededStatus message:_exceededMessage];
}

#pragma mark Manual use

- (KamoLimiterResponse *)consume:(NSString *)key {
    return [self consume:key amount:1];
}

- (KamoLimiterResponse *)consume:(NSString *)key amount:(NSUInteger)amount {
    KamoLimiterResponse *response = [self increment:key amount:amount];
    if (response.exceeded) @throw [self exceptionForResponse:response];
    return response;
}

- (KamoLimiterResponse *)increment:(NSString *)key {
    return [self increment:key amount:1];
}

- (KamoLimiterResponse *)increment:(NSString *)key amount:(NSUInteger)amount {
    NSInteger value = amount > (NSUInteger)NSIntegerMax ? NSIntegerMax : (NSInteger)amount;
    return [self incrementStoreKey:[self storeKey:key namespace:nil] amount:value];
}

- (KamoLimiterResponse *)decrement:(NSString *)key {
    return [self decrement:key amount:1];
}

- (KamoLimiterResponse *)decrement:(NSString *)key amount:(NSUInteger)amount {
    NSInteger value = amount > (NSUInteger)NSIntegerMax ? NSIntegerMax : (NSInteger)amount;
    return [self incrementStoreKey:[self storeKey:key namespace:nil] amount:-value];
}

- (id)attempt:(NSString *)key block:(NS_NOESCAPE id (^)(void))block {
    KamoLimiterResponse *response = [self increment:key];
    if (response.exceeded) return nil;
    return block();
}

- (id)penalize:(NSString *)key
     exception:(KamoThrottleException *__autoreleasing *)exception
         block:(NS_NOESCAPE id (^)(void))block {
    if (exception) *exception = nil;
    if (_unlimited) return block();
    KamoLimiterResponse *current = [self responseForKey:key];
    if (current && current.remaining == 0) {
        if (exception) *exception = [self exceptionForResponse:current];
        return nil;
    }
    id result = nil;
    @try {
        result = block();
    } @catch (id e) {
        [self recordFailure:key];
        @throw e;
    }
    if (result == nil) [self recordFailure:key];
    return result;
}

- (void)recordFailure:(NSString *)key {
    KamoLimiterResponse *response = [self increment:key];
    if (response.consumed >= _requests && _blockDuration > 0) {
        [self block:key duration:_blockDuration];
    }
}

- (void)block:(NSString *)key duration:(NSTimeInterval)seconds {
    if (_unlimited || !(seconds > 0)) return;
    NSUInteger consumed = _requests == NSUIntegerMax ? NSUIntegerMax : _requests + 1;
    [self.store setKey:[self storeKey:key namespace:nil] consumed:consumed duration:seconds];
}

- (KamoLimiterResponse *)responseForKey:(NSString *)key {
    if (_unlimited) return nil;
    KamoLimiterRecord *record = [self.store recordForKey:[self storeKey:key namespace:nil]];
    return record ? [self responseForRecord:record] : nil;
}

- (void)setKey:(NSString *)key consumed:(NSUInteger)consumed {
    if (_unlimited) return;
    [self.store setKey:[self storeKey:key namespace:nil] consumed:consumed duration:_duration];
}

- (void)deleteKey:(NSString *)key {
    if (_unlimited) return;
    [self.store deleteKey:[self storeKey:key namespace:nil]];
}

@end

#pragma mark - Middleware

@implementation KamoThrottleMiddleware {
    KamoLimiterDefinition _block;
    KamoLimiter *_limiter;
}

+ (instancetype)middlewareWithName:(NSString *)name block:(KamoLimiterDefinition)block {
    KamoThrottleMiddleware *middleware = [self new];
    middleware->_name = name.length ? [name copy] : @"throttle";
    middleware->_block = [block copy];
    return middleware;
}

+ (instancetype)middlewareWithLimiter:(KamoLimiter *)limiter {
    KamoThrottleMiddleware *middleware = [self new];
    middleware->_name = limiter.name.length ? [limiter.name copy] : @"throttle";
    middleware->_limiter = limiter;
    return middleware;
}

- (void)handle:(KamoContext *)ctx next:(KamoNext)next {
    KamoLimiter *limiter = _block ? _block(ctx) : _limiter;
    if (limiter == nil || limiter.unlimited) {
        next();
        return;
    }
    NSString *key = limiter.key ?: ctx.request.ip ?: ctx.request.remoteAddress ?: @"unknown";
    KamoLimiterResponse *response = [limiter incrementStoreKey:[limiter storeKey:key namespace:_name] amount:1];
    if (response.exceeded) @throw [limiter exceptionForResponse:response];
    [ctx.response header:@"X-RateLimit-Limit" value:[NSString stringWithFormat:@"%lu", (unsigned long)response.limit]];
    [ctx.response header:@"X-RateLimit-Remaining" value:[NSString stringWithFormat:@"%lu", (unsigned long)response.remaining]];
    next();
}

@end

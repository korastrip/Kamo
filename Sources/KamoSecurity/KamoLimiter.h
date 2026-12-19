#import <Foundation/Foundation.h>
#import <KamoCore/KamoCore.h>

NS_ASSUME_NONNULL_BEGIN

@class KamoLimiter;

#pragma mark - Responses and exceptions

/// The state of one key after (or without) consuming a request, like
/// AdonisJS's LimiterResponse.
@interface KamoLimiterResponse : NSObject
- (instancetype)initWithLimit:(NSUInteger)limit
                     consumed:(NSUInteger)consumed
                  availableIn:(NSUInteger)availableIn NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
/// Requests allowed per window.
@property (nonatomic, readonly) NSUInteger limit;
/// Requests counted in the current window (can go above `limit`).
@property (nonatomic, readonly) NSUInteger consumed;
/// limit - consumed, never below 0.
@property (nonatomic, readonly) NSUInteger remaining;
/// Whole seconds until the window (or the block) ends and the count resets.
@property (nonatomic, readonly) NSUInteger availableIn;
/// consumed > limit: the request that produced this response is refused.
@property (nonatomic, readonly, getter=isExceeded) BOOL exceeded;
@end

/// Raised when a limiter refuses a request: 429 "Too many requests" by
/// default, rendered like any KamoHTTPException (JSON or HTML per Accept),
/// with `Retry-After`, `X-RateLimit-Limit` and `X-RateLimit-Remaining`
/// headers and `retryAfter` (seconds) in the JSON error payload.
@interface KamoThrottleException : KamoHTTPException
+ (instancetype)exceptionWithResponse:(KamoLimiterResponse *)response;
/// Same, with another status or message (see -[KamoLimiter limitExceededStatus:message:]).
+ (instancetype)exceptionWithResponse:(KamoLimiterResponse *)response
                               status:(NSInteger)status
                              message:(nullable NSString *)message;
@property (nonatomic, strong, readonly) KamoLimiterResponse *response;
@end

#pragma mark - Stores

/// A key's counter in a store.
@interface KamoLimiterRecord : NSObject
- (instancetype)initWithConsumed:(NSUInteger)consumed expiresIn:(NSTimeInterval)expiresIn NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSUInteger consumed;
/// Seconds until the key expires (its window or block ends).
@property (nonatomic, readonly) NSTimeInterval expiresIn;
@end

/// Where limiters keep their counters. A store is shared by every request,
/// so implementations must be thread-safe and make each method atomic.
/// Keys arrive already namespaced by the limiter ("login:203.0.113.7").
@protocol KamoLimiterStore <NSObject>
/// Adds `amount` (negative to give requests back; the count never goes
/// below 0) to `key`. A missing or expired key starts a new window of
/// `duration` seconds. When this change takes the count from `limit` or
/// less to more than `limit` and `blockDuration` > 0, the key now expires
/// `blockDuration` seconds from now (if that is later). Returns the record
/// after the change.
- (KamoLimiterRecord *)incrementKey:(NSString *)key
                             amount:(NSInteger)amount
                              limit:(NSUInteger)limit
                           duration:(NSTimeInterval)duration
                      blockDuration:(NSTimeInterval)blockDuration;
/// The live record for `key`, or nil when it is missing or expired.
- (nullable KamoLimiterRecord *)recordForKey:(NSString *)key;
/// Replaces `key`'s count; it expires `duration` seconds from now.
- (void)setKey:(NSString *)key consumed:(NSUInteger)consumed duration:(NSTimeInterval)duration;
- (void)deleteKey:(NSString *)key;
/// Removes every key.
- (void)clear;
@end

/// In-process store (the default). Counters are lost on restart and are not
/// shared between processes, which fits Kamo's one-process deployment. Memory
/// is bounded: expired keys are swept periodically, and when `maxKeys` live
/// keys exist the ones closest to expiring are evicted first (so blocked
/// keys, which expire last, stay).
@interface KamoMemoryLimiterStore : NSObject <KamoLimiterStore>
/// The store limiters use when none is given (+[KamoLimiter defaultStore]).
+ (instancetype)sharedStore;
/// Default 100000 keys (a few MB).
- (instancetype)init;
- (instancetype)initWithMaxKeys:(NSUInteger)maxKeys NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) NSUInteger maxKeys;
/// Keys currently held, expired ones not yet swept included.
@property (nonatomic, readonly) NSUInteger count;
/// Drops expired keys now (also done every minute and when the store is full).
- (void)purgeExpiredKeys;
/// Monotonic seconds used for expiry. Tests override it to move time.
- (NSTimeInterval)currentTime;
@end

#pragma mark - Limiter

/// Returns the limiter for a request, or nil (or +[KamoLimiter noLimit]) to
/// let it through unlimited.
typedef KamoLimiter *_Nullable (^KamoLimiterDefinition)(KamoContext *ctx);

/// A rate limit: `requests` per `duration` seconds for each key, in the
/// spirit of @adonisjs/limiter. Build one with the chainable methods (each
/// returns the receiver; configure it before sharing it between threads):
///
///     KamoLimiter *login = [[[KamoLimiter allowRequests:5] every:60] blockFor:20 * 60];
///
/// Throttle routes with +define:block: (a middleware), or call the limiter
/// yourself (`consume:`, `penalize:exception:block:`...).
@interface KamoLimiter : NSObject

/// `requests` per window; the window is 60 seconds until -every: says otherwise.
+ (instancetype)allowRequests:(NSUInteger)requests;
/// A limiter that never refuses anything (the throttle middleware skips it).
+ (instancetype)noLimit;

/// Window length in seconds (> 0).
- (instancetype)every:(NSTimeInterval)seconds;
/// Once a key goes over the limit, refuse it for `seconds` (instead of only
/// until the window ends). 0 (default) = no block.
- (instancetype)blockFor:(NSTimeInterval)seconds;
/// The key the throttle middleware counts on. Default: the client IP
/// (`ctx.request.ip`, which honours TRUSTED_PROXIES). Use it to limit per
/// user, per email, per API token...
- (instancetype)usingKey:(NSString *)key;
/// The store (default +defaultStore).
- (instancetype)usingStore:(id<KamoLimiterStore>)store;
/// Namespace for this limiter's keys in the store, so two limiters counting
/// the same IP do not share a counter. +define:block: sets it to its name.
- (instancetype)named:(NSString *)name;
/// The status and message of the exception raised when the limit is
/// exceeded (default 429 "Too many requests").
- (instancetype)limitExceededStatus:(NSInteger)status message:(nullable NSString *)message;

@property (nonatomic, readonly) NSUInteger requests;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, readonly) NSTimeInterval blockDuration;
@property (nonatomic, copy, readonly, nullable) NSString *key;
@property (nonatomic, copy, readonly, nullable) NSString *name;
@property (nonatomic, strong, readonly) id<KamoLimiterStore> store;
@property (nonatomic, readonly, getter=isUnlimited) BOOL unlimited;

/// The store used by limiters that do not set one: the shared
/// KamoMemoryLimiterStore unless replaced (set it at boot).
@property (class, nonatomic, strong) id<KamoLimiterStore> defaultStore;

/// A throttle middleware, like AdonisJS's limiter.define(): `block` runs for
/// every request and returns the limiter to apply (nil = no limit). `name`
/// namespaces the counters. Register it globally or by name:
///
///     [app registerMiddleware:[KamoLimiter define:@"api" block:^KamoLimiter *(KamoContext *ctx) {
///         return [[KamoLimiter allowRequests:60] every:60];
///     }] named:@"throttle"];
///     [[router post:@"/login" action:@"SessionController#store"] middleware:@[@"throttle"]];
+ (id<KamoMiddleware>)define:(NSString *)name block:(KamoLimiterDefinition)block;

#pragma mark Manual use (keys are given as is, namespaced by `name`)

/// Counts one request; raises KamoThrottleException when that goes over
/// the limit. Returns the response otherwise.
- (KamoLimiterResponse *)consume:(NSString *)key;
- (KamoLimiterResponse *)consume:(NSString *)key amount:(NSUInteger)amount;
/// Counts requests and returns the response, never raises.
- (KamoLimiterResponse *)increment:(NSString *)key;
- (KamoLimiterResponse *)increment:(NSString *)key amount:(NSUInteger)amount;
/// Gives requests back.
- (KamoLimiterResponse *)decrement:(NSString *)key;
- (KamoLimiterResponse *)decrement:(NSString *)key amount:(NSUInteger)amount;
/// Counts one request and runs `block` unless that went over the limit;
/// returns the block's result, or nil when refused.
- (nullable id)attempt:(NSString *)key block:(NS_NOESCAPE id _Nullable (^)(void))block;
/// For failures that must be limited (login): when `key` has no request
/// left, sets `*exception` and returns nil without running `block`.
/// Otherwise runs it; a nil result (or an exception, which is re-raised)
/// counts as one failed request, and the failure that uses the last request
/// starts the block (blockFor:). A success does not reset the count: call
/// -deleteKey: for that.
///
///     KamoThrottleException *tooMany = nil;
///     id user = [limiter penalize:key exception:&tooMany block:^id {
///         return [ctx.auth attemptWithUID:email password:password];
///     }];
- (nullable id)penalize:(NSString *)key
              exception:(KamoThrottleException *_Nullable *_Nullable)exception
                  block:(NS_NOESCAPE id _Nullable (^)(void))block;
/// Refuses `key` for `seconds`.
- (void)block:(NSString *)key duration:(NSTimeInterval)seconds;
/// The key's state, or nil when it has no live counter.
- (nullable KamoLimiterResponse *)responseForKey:(NSString *)key;
/// Sets the count; the window restarts (`duration` seconds).
- (void)setKey:(NSString *)key consumed:(NSUInteger)consumed;
/// Forgets the key (a successful login clears its failures).
- (void)deleteKey:(NSString *)key;
@end

/// The middleware returned by +[KamoLimiter define:block:]. Counts the
/// request on the limiter's key, sets X-RateLimit-Limit and
/// X-RateLimit-Remaining, and raises KamoThrottleException (429 + Retry-After)
/// once the key is over its limit. Safe to share between threads.
@interface KamoThrottleMiddleware : NSObject <KamoMiddleware>
+ (instancetype)middlewareWithName:(NSString *)name block:(KamoLimiterDefinition)block;
/// The same limiter for every request (named after `limiter.name`, else "throttle").
+ (instancetype)middlewareWithLimiter:(KamoLimiter *)limiter;
@property (nonatomic, copy, readonly) NSString *name;
@end

NS_ASSUME_NONNULL_END

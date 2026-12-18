#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Flash key used for old form input (see -flashInput:, -flashExcept:).
extern NSString *const KamoSessionOldInputKey;     // @"old"
/// Flash key kamo-validation uses for field errors.
extern NSString *const KamoSessionErrorsKey;       // @"errors"

/// The session of one request (ctx.session), created by KamoSessionMiddleware.
///
/// Values must be JSON-compatible (NSString, NSNumber, NSNull, NSArray,
/// NSDictionary with string keys), because every store serializes them as
/// JSON; -set:value: and -flash:value: raise NSInvalidArgumentException
/// otherwise.
///
/// Changes are tracked: a session that was only read is not written back.
/// A session belongs to one request: use it from the request's thread.
@interface KamoSession : NSObject

/// A fresh, empty session with a random id. Handy in tests.
+ (instancetype)session;

/// Restores a session. `data` is what a store returned (it may contain the
/// internal flash bag, which becomes -flashMessages).
- (instancetype)initWithId:(NSString *)sessionId
                      data:(nullable NSDictionary<NSString *, id> *)data
                     isNew:(BOOL)isNew NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// 43-char base64url id (256 bits). Changes after -regenerate.
@property (nonatomic, copy, readonly) NSString *sessionId;
/// YES when no valid session came with the request.
@property (nonatomic, readonly, getter=isNew) BOOL fresh;
/// YES once anything was changed (set, remove, flash, regenerate...).
@property (nonatomic, readonly, getter=isDirty) BOOL dirty;

#pragma mark Values

- (nullable id)get:(NSString *)key;
- (nullable id)get:(NSString *)key default:(nullable id)defaultValue;
/// nil removes the key.
- (void)set:(NSString *)key value:(nullable id)value;
- (BOOL)has:(NSString *)key;
- (void)remove:(NSString *)key;
/// Returns the value and removes it.
- (nullable id)pull:(NSString *)key;
/// Every value (without internal bookkeeping).
- (NSDictionary<NSString *, id> *)all;
/// Removes every value and pending flash message. The id is kept.
- (void)clear;

#pragma mark Flash messages

/// Stores a value for the next request only.
- (void)flash:(NSString *)key value:(id)value;
/// Merges `values` into the messages flashed for the next request.
- (void)flashAll:(NSDictionary<NSString *, id> *)values;
/// Messages flashed by the previous request (read-only for this one).
/// KamoSessionMiddleware also puts them in ctx.locals[@"flashMessages"].
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *flashMessages;
/// Messages flashed during this request (for the next one).
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *pendingFlashMessages;
/// Keeps the previous request's flash messages for one more request.
- (void)reflash;
- (void)reflashOnly:(NSArray<NSString *> *)keys;
- (void)reflashExcept:(NSArray<NSString *> *)keys;

/// Request input seen by the middleware (ctx.request -all). Used by the
/// old-input helpers below; set automatically by KamoSessionMiddleware.
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *requestInput;
/// Flashes `input` under KamoSessionOldInputKey, keeping only JSON-compatible
/// values (uploaded files and such are dropped).
- (void)flashInput:(NSDictionary<NSString *, id> *)input;
/// Flashes -requestInput minus `keys` (e.g. @[@"password"]) as old input.
- (void)flashExcept:(NSArray<NSString *> *)keys;
/// Flashes only `keys` of -requestInput as old input.
- (void)flashOnly:(NSArray<NSString *> *)keys;
/// Old input from the previous request: flashMessages[@"old"][key].
/// Dotted paths are supported ("user.email").
- (nullable id)old:(NSString *)key;

#pragma mark Lifecycle

/// New id, same data. Call on login and privilege changes (session fixation).
- (void)regenerate;
/// Forgets every value, deletes the session from the store and expires the
/// cookie. Values set afterwards in the same request are discarded.
- (void)destroy;
@property (nonatomic, readonly, getter=isDestroyed) BOOL destroyed;
/// The id the request came with, when -regenerate or -destroy changed it.
@property (nonatomic, copy, readonly, nullable) NSString *previousSessionId;

/// What a store persists: values + pending flash bag.
- (NSDictionary<NSString *, id> *)serializableData;

@end

NS_ASSUME_NONNULL_END

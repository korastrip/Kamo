#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A Set-Cookie value. Defaults: path "/", HttpOnly, SameSite=Lax.
@interface KamoCookie : NSObject

@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *value;
@property (nonatomic, copy, nullable) NSString *path;
@property (nonatomic, copy, nullable) NSString *domain;
/// Seconds. nil means a session cookie. 0 or negative expires it immediately.
@property (nonatomic, strong, nullable) NSNumber *maxAge;
@property (nonatomic, strong, nullable) NSDate *expires;
@property (nonatomic) BOOL httpOnly;
@property (nonatomic) BOOL secure;
/// "Lax", "Strict" or "None".
@property (nonatomic, copy, nullable) NSString *sameSite;

+ (instancetype)cookieWithName:(NSString *)name value:(NSString *)value;

/// The full Set-Cookie header value, e.g. "sid=abc; Path=/; HttpOnly; SameSite=Lax".
- (NSString *)headerValue;

/// Parses a request "Cookie" header ("a=1; b=2") into name -> value.
+ (NSDictionary<NSString *, NSString *> *)parseCookieHeader:(nullable NSString *)header;

@end

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>
#import <KamoCore/KamoCore.h>

NS_ASSUME_NONNULL_BEGIN

/// Security headers, set before the handler runs (a handler can override
/// any of them). Every property can be set to nil / 0 to disable a header.
///     [app use:[KamoShieldMiddleware middleware]];
@interface KamoShieldMiddleware : NSObject <KamoMiddleware>
+ (instancetype)middleware;
/// X-Frame-Options, default "SAMEORIGIN".
@property (nonatomic, copy, nullable) NSString *frameOptions;
/// X-Content-Type-Options: nosniff, default YES.
@property (nonatomic) BOOL noSniff;
/// Referrer-Policy, default "strict-origin-when-cross-origin".
@property (nonatomic, copy, nullable) NSString *referrerPolicy;
/// Cross-Origin-Opener-Policy, default "same-origin".
@property (nonatomic, copy, nullable) NSString *crossOriginOpenerPolicy;
/// Strict-Transport-Security max-age in seconds. 0 (default) disables HSTS;
/// enable it only when the site is served over HTTPS.
@property (nonatomic) NSTimeInterval hstsMaxAge;
@property (nonatomic) BOOL hstsIncludeSubDomains;
@property (nonatomic) BOOL hstsPreload;
/// Content-Security-Policy, default nil (off).
@property (nonatomic, copy, nullable) NSString *contentSecurityPolicy;
/// Sends the CSP as Content-Security-Policy-Report-Only.
@property (nonatomic) BOOL contentSecurityPolicyReportOnly;
@end

NS_ASSUME_NONNULL_END

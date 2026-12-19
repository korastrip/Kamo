#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

/// Failed logins for one email from one IP: 5 a minute, then 20 minutes
/// without trying. Used with -penalize:exception:block:, so only failures count.
KamoLimiter *LoginLimiter(void);
/// "<client ip>_<email>": a guesser cannot lock the account's owner out from
/// another address.
NSString *LoginLimiterKey(KamoContext *ctx, NSString *email);

NS_ASSUME_NONNULL_END

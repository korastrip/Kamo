#import "ApiTokensController.h"
#import "app/Middleware/Limiters.h"
#import "app/Validators/LoginValidator.h"

@implementation ApiTokensController

/// POST /api/tokens {"email", "password"} -> {"token": "kamo_..."}.
/// The plain token is shown once; only its hash is stored.
- (id)store:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:[LoginValidator schema]];
    // Same failed-login limit as the form; a refused key raises 429.
    NSString *key = LoginLimiterKey(ctx, data[@"email"]);
    KamoThrottleException *tooMany = nil;
    id<KamoAuthenticatable> user = [LoginLimiter() penalize:key exception:&tooMany block:^id {
        return [ctx.auth verifyCredentialsWithUID:data[@"email"] password:data[@"password"]];
    }];
    if (tooMany) @throw tooMany;
    if (!user) KamoAbort(401, @"Wrong email or password");
    [LoginLimiter() deleteKey:key];

    NSError *error = nil;
    KamoAccessToken *token = [ctx.auth createAccessTokenForUser:user name:@"api" lifetime:30 * 24 * 3600 error:&error];
    if (!token) KamoAbort(500, error.localizedDescription);

    [ctx.response status:201];
    return @{@"type": @"bearer", @"token": token.value, @"expires_at": token.expiresAt};
}

@end

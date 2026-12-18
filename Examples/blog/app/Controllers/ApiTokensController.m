#import "ApiTokensController.h"
#import "app/Validators/LoginValidator.h"

@implementation ApiTokensController

/// POST /api/tokens {"email", "password"} -> {"token": "kamo_..."}.
/// The plain token is shown once; only its hash is stored.
- (id)store:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:[LoginValidator schema]];
    id<KamoAuthenticatable> user = [ctx.auth verifyCredentialsWithUID:data[@"email"] password:data[@"password"]];
    if (!user) KamoAbort(401, @"Wrong email or password");

    NSError *error = nil;
    KamoAccessToken *token = [ctx.auth createAccessTokenForUser:user name:@"api" lifetime:30 * 24 * 3600 error:&error];
    if (!token) KamoAbort(500, error.localizedDescription);

    [ctx.response status:201];
    return @{@"type": @"bearer", @"token": token.value, @"expires_at": token.expiresAt};
}

@end

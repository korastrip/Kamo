#import "AuthController.h"
#import "app/Models/User.h"
#import "app/Validators/LoginValidator.h"
#import "app/Validators/RegisterValidator.h"

@implementation AuthController

/// GET /register
- (id)registerForm:(KamoContext *)ctx {
    return [ctx view:@"auth/register"];
}

/// POST /register. Invalid input redirects back with errors and old input.
- (id)createAccount:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:[RegisterValidator schema]];
    NSError *error = nil;
    User *user = [User create:data error:&error];
    if (!user) KamoAbort(500, error.localizedDescription);

    [ctx.auth login:user];
    [ctx.session flash:@"notification" value:[NSString stringWithFormat:@"Welcome, %@!", user.name]];
    [ctx redirectToRoute:@"home" params:nil];
    return nil;
}

/// GET /login
- (id)loginForm:(KamoContext *)ctx {
    return [ctx view:@"auth/login"];
}

/// POST /login
- (id)login:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:[LoginValidator schema]];
    if (![ctx.auth attemptWithUID:data[@"email"] password:data[@"password"]]) {
        [ctx.session flash:@"error" value:@"Wrong email or password."];
        [ctx.session flashOnly:@[@"email"]];
        [ctx redirectToRoute:@"login" params:nil];
        return nil;
    }
    // Back to the page that asked for a login, if any.
    [ctx.response redirect:[ctx.auth pullIntendedURL:@"/"]];
    return nil;
}

/// POST /logout
- (id)logout:(KamoContext *)ctx {
    [ctx.auth logout];
    [ctx.session flash:@"notification" value:@"See you soon."];
    [ctx redirectToRoute:@"home" params:nil];
    return nil;
}

@end

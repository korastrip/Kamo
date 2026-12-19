#import "AuthController.h"
#import "app/Middleware/Limiters.h"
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
    NSString *key = LoginLimiterKey(ctx, data[@"email"]);
    KamoThrottleException *tooMany = nil;
    id user = [LoginLimiter() penalize:key exception:&tooMany block:^id {
        return [ctx.auth attemptWithUID:data[@"email"] password:data[@"password"]];
    }];
    if (!user) {
        NSString *message = @"Wrong email or password.";
        if (tooMany) {
            NSUInteger minutes = (tooMany.response.availableIn + 59) / 60;
            message = [NSString stringWithFormat:@"Too many failed attempts. Try again in %lu minute%@.",
                       (unsigned long)minutes, minutes == 1 ? @"" : @"s"];
        }
        [ctx.session flash:@"error" value:message];
        [ctx.session flashOnly:@[@"email"]];
        [ctx redirectToRoute:@"login" params:nil];
        return nil;
    }
    [LoginLimiter() deleteKey:key];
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

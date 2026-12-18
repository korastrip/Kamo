#import "AccessToken.h"

@implementation AccessToken

+ (KamoAccessToken *)findByHash:(NSString *)tokenHash {
    AccessToken *row = [self findBy:@"token_hash" value:tokenHash];
    if (!row) return nil;
    return [[KamoAccessToken alloc] initWithHash:row.tokenHash
                                  userIdentifier:row.userId
                                            name:row.name
                                       expiresAt:row.expiresAt];
}

+ (BOOL)saveToken:(KamoAccessToken *)token {
    AccessToken *row = [AccessToken new];
    row.tokenHash = token.tokenHash;
    row.userId = token.userIdentifier;
    row.name = token.name;
    row.expiresAt = token.expiresAt;
    return [row save:NULL];
}

+ (void)deleteByHash:(NSString *)tokenHash {
    [[[self query] where:@"token_hash" equals:tokenHash] delete];
}

@end

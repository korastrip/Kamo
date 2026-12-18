#import <Kamo/Kamo.h>

@interface Migration_20261218120200_CreateAccessTokens : KamoMigration
@end

@implementation Migration_20261218120200_CreateAccessTokens

- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"access_tokens" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[[[table integer:@"user_id"] references:@"users.id"] onDelete:@"cascade"] index];
        [[table string:@"token_hash"] unique];
        [[table string:@"name"] nullable];
        [[table datetime:@"expires_at"] nullable];
        [table timestamps];
    }];
}

- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"access_tokens"];
}

@end

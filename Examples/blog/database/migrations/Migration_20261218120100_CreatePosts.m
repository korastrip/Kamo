#import <Kamo/Kamo.h>

@interface Migration_20261218120100_CreatePosts : KamoMigration
@end

@implementation Migration_20261218120100_CreatePosts

- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"posts" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[[[table integer:@"user_id"] references:@"users.id"] onDelete:@"cascade"] index];
        [table string:@"title"];
        [table text:@"body"];
        [table timestamps];
    }];
}

- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"posts"];
}

@end

#import <Kamo/Kamo.h>

@interface Migration_20261218120000_CreateUsers : KamoMigration
@end

@implementation Migration_20261218120000_CreateUsers

- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"users" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [table string:@"name"];
        [[table string:@"email"] unique];
        [table string:@"password"];
        [table timestamps];
    }];
}

- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"users"];
}

@end

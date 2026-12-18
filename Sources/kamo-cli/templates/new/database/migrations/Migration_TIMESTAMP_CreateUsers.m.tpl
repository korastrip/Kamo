#import <Kamo/Kamo.h>

// Run with `kamo migration:run`; undo with `kamo migration:rollback`.
@interface Migration_%{timestamp}_CreateUsers : KamoMigration
@end

@implementation Migration_%{timestamp}_CreateUsers

- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"users" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [[table string:@"email"] unique];
        [table string:@"password"];
        [table timestamps];
    }];
}

- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"users"];
}

@end

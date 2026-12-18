#import <Kamo/Kamo.h>

@interface %{className} : KamoMigration
@end

@implementation %{className}

- (void)up:(KamoSchemaBuilder *)schema {
    [schema createTable:@"%{table}" with:^(KamoTableBuilder *table) {
        [table increments:@"id"];
        [table timestamps];
    }];
}

- (void)down:(KamoSchemaBuilder *)schema {
    [schema dropTable:@"%{table}"];
}

@end

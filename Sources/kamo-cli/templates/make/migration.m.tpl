#import <Kamo/Kamo.h>

@interface %{className} : KamoMigration
@end

@implementation %{className}

- (void)up:(KamoSchemaBuilder *)schema {
    // [schema alterTable:@"posts" with:^(KamoTableBuilder *table) {
    //     [[table string:@"slug"] nullable];
    // }];
}

- (void)down:(KamoSchemaBuilder *)schema {
    // [schema alterTable:@"posts" with:^(KamoTableBuilder *table) {
    //     [table dropColumn:@"slug"];
    // }];
}

@end

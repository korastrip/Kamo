#import "KamoTest.h"
#import "KamoCLITemplates.h"

KAMO_TEST(TemplatesRenderPlaceholders) {
    NSString *out = KamoCLIRenderTemplate(@"@interface %{className} : %{base}\n%{className}",
                                          @{@"className": @"Post", @"base": @"KamoModel"});
    KTAssertEqualObjects(out, @"@interface Post : KamoModel\nPost");
}

KAMO_TEST(TemplatesKeepUnknownPlaceholdersAndOtherBraces) {
    KTAssertEqualObjects(KamoCLIRenderTemplate(@"%{missing} {{ x }} %@ %{", @{}), @"%{missing} {{ x }} %@ %{");
}

KAMO_TEST(TemplatesAreEmbedded) {
    KTAssertNotNil(KamoCLITemplate(@"new/main.m"));
    KTAssertNotNil(KamoCLITemplate(@"make/controller.h"));
    KTAssertNil(KamoCLITemplate(@"make/nope"));
    NSArray *names = KamoCLITemplateNames(@"make/");
    KTAssertTrue([names containsObject:@"make/model.m"]);
    for (NSString *name in names) KTAssertTrue([name hasPrefix:@"make/"]);
}

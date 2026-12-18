#import <KamoValidation/KamoContext+KamoValidation.h>
#import <KamoValidation/KamoValidator.h>
#import <KamoValidation/KamoValidationException.h>
#import <KamoHTTP/KamoHTTP.h>

int KamoValidationContextCategoryAnchor = 0;

@implementation KamoContext (KamoValidation)

- (NSDictionary<NSString *, id> *)validationInput {
    NSDictionary *all = self.request.all ?: @{};
    NSArray<KamoUploadedFile *> *files = self.request.allFiles;
    if (files.count == 0) return all;

    NSMutableDictionary<NSString *, NSMutableArray *> *grouped = [NSMutableDictionary dictionary];
    NSMutableSet<NSString *> *listFields = [NSMutableSet set];
    for (KamoUploadedFile *file in files) {
        NSString *name = file.fieldName;
        if ([name hasSuffix:@"[]"]) {
            name = [name substringToIndex:name.length - 2];
            [listFields addObject:name];
        }
        if (name.length == 0) continue;
        if (grouped[name] == nil) grouped[name] = [NSMutableArray array];
        [grouped[name] addObject:file];
    }

    NSMutableDictionary *input = [all mutableCopy];
    for (NSString *name in grouped) {
        NSArray *list = grouped[name];
        input[name] = (list.count == 1 && ![listFields containsObject:name]) ? list.firstObject : [list copy];
    }
    return [input copy];
}

- (NSDictionary<NSString *, id> *)validate:(KamoObjectSchema *)schema {
    return [self validate:schema meta:nil];
}

- (NSDictionary<NSString *, id> *)validate:(KamoObjectSchema *)schema meta:(NSDictionary<NSString *, id> *)meta {
    NSError *error = nil;
    NSDictionary *data = [KamoValidator validate:[self validationInput] schema:schema meta:meta error:&error];
    if (data == nil) {
        KamoValidationErrors *errors = error.userInfo[KamoValidationErrorsKey];
        @throw [KamoValidationException exceptionWithErrors:errors ?: [[KamoValidationErrors alloc] initWithErrors:@[]]];
    }
    return data;
}

@end

#import <Foundation/Foundation.h>
#import <KamoCore/KamoContext.h>
#import <KamoValidation/KamoSchema.h>

NS_ASSUME_NONNULL_BEGIN

@interface KamoContext (KamoValidation)

/// Validates the request input: query + body (`request.all`) plus uploaded
/// files (under their field name, "[]" stripped; several files with the same
/// name become an array). Returns the validated data, declared keys only.
/// Raises KamoValidationException on failure, which answers 422 JSON or
/// redirects back with errors and old input (see KamoValidationException).
///
///     - (id)store:(KamoContext *)ctx {
///         NSDictionary *data = [ctx validate:[CreatePostValidator schema]];
///         ...
///     }
- (NSDictionary<NSString *, id> *)validate:(KamoObjectSchema *)schema;

/// Same, with `meta` available to custom rules as `field.meta`.
- (NSDictionary<NSString *, id> *)validate:(KamoObjectSchema *)schema
                                      meta:(nullable NSDictionary<NSString *, id> *)meta;

/// The data -validate: works on (request.all merged with uploaded files).
- (NSDictionary<NSString *, id> *)validationInput;

@end

// Categories in static libraries are only linked when something references
// their object file. This reference does it for every file that imports the
// header, so -validate: is always available.
extern int KamoValidationContextCategoryAnchor;
__attribute__((used)) static int *const KamoValidationContextCategoryLink = &KamoValidationContextCategoryAnchor;

NS_ASSUME_NONNULL_END

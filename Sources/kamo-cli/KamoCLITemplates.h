#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Templates embedded from Sources/kamo-cli/templates (".tpl" stripped).
/// "new/..." is the `kamo new` skeleton, "make/..." the generator templates.

/// Contents of an embedded template, or nil if there is none with that name.
NSString *_Nullable KamoCLITemplate(NSString *name);

/// Names of every embedded template starting with `prefix`, sorted.
NSArray<NSString *> *KamoCLITemplateNames(NSString *prefix);

/// Replaces "%{key}" placeholders with values. Unknown placeholders are left
/// untouched so mistakes are visible in the output (and caught by tests).
NSString *KamoCLIRenderTemplate(NSString *source, NSDictionary<NSString *, NSString *> *values);

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Class variants for components, like cva / tailwind-variants: base classes,
/// named variants with one class string per value, defaults and compound
/// variants. The result goes through +[KamoTailwind mergeClasses:], so caller
/// classes passed as `extra` override the component's.
///
///     static KamoVariants *ButtonStyles(void) {
///         static KamoVariants *styles;
///         static dispatch_once_t once;
///         dispatch_once(&once, ^{
///             styles = [KamoVariants base:@"inline-flex items-center rounded-md font-medium"
///                                variants:@{
///                 @"intent": @{@"primary":   @"bg-blue-600 text-white hover:bg-blue-700",
///                              @"secondary": @"bg-gray-100 text-gray-900 hover:bg-gray-200"},
///                 @"size":   @{@"sm": @"px-2.5 py-1.5 text-sm", @"md": @"px-4 py-2"},
///                 @"block":  @{@"true": @"w-full justify-center"},
///             }
///                                defaults:@{@"intent": @"primary", @"size": @"md"}];
///         });
///         return styles;
///     }
///
///     [ButtonStyles() classes:@{@"size": @"sm", @"block": @YES}];
///
/// Variants are applied in sorted variant-name order, then compound variants
/// in array order, then `extra`. Selection values may be NSString or NSNumber
/// (@YES/@NO select the "true"/"false" entries). Unknown values select nothing.
///
/// Instances are immutable and safe to share between threads.
@interface KamoVariants : NSObject

+ (instancetype)base:(nullable NSString *)base
            variants:(NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *)variants
            defaults:(nullable NSDictionary<NSString *, id> *)defaults;

/// `compounds` entries match several variant values at once and add their
/// "class" entry: @{@"intent": @"primary", @"size": @"sm", @"class": @"font-semibold"}.
/// A compound value may also be an array of accepted values.
+ (instancetype)base:(nullable NSString *)base
            variants:(NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *)variants
            compounds:(nullable NSArray<NSDictionary<NSString *, id> *> *)compounds
            defaults:(nullable NSDictionary<NSString *, id> *)defaults;

@property (nonatomic, copy, readonly) NSString *base;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *variants;
@property (nonatomic, copy, readonly) NSArray<NSDictionary<NSString *, id> *> *compounds;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *defaults;

/// Classes for the default selection.
- (NSString *)classes;
/// Classes for `selection` (missing variants use their default).
- (NSString *)classes:(nullable NSDictionary<NSString *, id> *)selection;
/// Same, then merges `extra` on top (caller classes win).
- (NSString *)classes:(nullable NSDictionary<NSString *, id> *)selection extra:(nullable NSString *)extra;

@end

NS_ASSUME_NONNULL_END

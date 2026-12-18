#import "StatCard.h"

// cva-style variants: full class names stay in the source so the Tailwind
// CLI can find them.
static KamoVariants *StatCardStyles(void) {
    static KamoVariants *styles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        styles = [KamoVariants base:@"rounded-xl border p-6 shadow-sm"
                           variants:@{
            @"tone": @{@"neutral": @"border-gray-200 bg-white text-gray-900",
                       @"accent": @"border-indigo-200 bg-indigo-50 text-indigo-900",
                       @"success": @"border-emerald-200 bg-emerald-50 text-emerald-900"},
        }
                          compounds:@[]
                           defaults:@{@"tone": @"neutral"}];
    });
    return styles;
}

KamoNode *StatCard(NSString *label, NSString *value, NSString *_Nullable tone, NSString *_Nullable classes) {
    NSDictionary *variant = tone ? @{@"tone": tone} : @{};
    return Div([StatCardStyles() classes:variant extra:classes], ^{
        P(@"text-sm font-medium opacity-70", label);
        P(@"mt-2 text-4xl font-bold tracking-tight", value);
    });
}

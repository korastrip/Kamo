#import <Foundation/Foundation.h>
#import <KamoHTML/KamoNode.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark Combining classes (clsx-like)

/// Joins class lists, clsx-style. Each argument may be:
///   NSString      "px-4 py-2" (whitespace is normalized)
///   nil / NSNull  skipped, so `active ? @"ring-2" : nil` works anywhere
///   NSDictionary  class -> condition; NSNumber conditions use boolValue,
///                 NSNull is false, any other object is true
///   NSArray       flattened recursively
/// Duplicates are removed (first occurrence wins). No terminator is needed.
///
///     Button(Tw(@"rounded px-4 py-2",
///               primary ? @"bg-blue-600 text-white" : @"bg-gray-100",
///               @{@"opacity-50 cursor-not-allowed": @(disabled)}), @"Save");
///
/// Tw does not resolve conflicts (`p-2 p-4` keeps both); use TwMerge for that.
#define Tw(...) KamoClassNames(0, ##__VA_ARGS__, KamoClassNamesEnd())

/// Tw followed by +[KamoTailwind mergeClasses:]: later classes win over
/// earlier ones from the same group. Use it when a component merges its
/// default classes with the caller's:
///
///     KamoNode *Card(NSString *classes, KamoChildren body) {
///         return Div(TwMerge(@"rounded-lg bg-white p-6 shadow", classes), body);
///     }
///     Card(@"p-2 shadow-none", ^{ ... });   // class="rounded-lg bg-white p-2 shadow-none"
#define TwMerge(...) KamoMergeClassNames(0, ##__VA_ARGS__, KamoClassNamesEnd())

/// Implementation of Tw. `unused` is ignored; the list ends at KamoClassNamesEnd().
NSString *KamoClassNames(int unused, ...);
/// Implementation of TwMerge.
NSString *KamoMergeClassNames(int unused, ...);
/// Sentinel that ends the argument list of KamoClassNames.
id KamoClassNamesEnd(void);
/// Tw over an array of arguments (same item rules).
NSString *KamoClassNamesFromArray(NSArray *items);

#pragma mark Conflict resolution (twMerge-lite)

/// Resolves conflicts between Tailwind classes so that the last class of a
/// group wins, like tailwind-merge, for Tailwind v4 class names.
///
/// - Variants are respected: `hover:bg-red-500` only conflicts with other
///   `hover:` background colors; `md:hover:` and `hover:md:` are the same.
/// - Important (`!p-4` or `p-4!`), negative values (`-mt-2`), arbitrary
///   values (`p-[3px]`, `bg-[#0af]`, `text-[14px]`), CSS variable shorthand
///   (`bg-(--brand)`) and arbitrary properties (`[mask-type:alpha]`) are
///   understood.
/// - Side-specific utilities are refined, not removed: `p-4 px-2` keeps both
///   while `px-2 p-4` keeps only `p-4`.
/// - Unknown classes are always kept, in place.
///
/// Covered groups: display, position, visibility, float, clear, box sizing,
/// isolation, overflow (+x/y), z-index, inset/top/right/bottom/left/start/end,
/// padding and margin (all sides and axes), space-x/y, width, height, size,
/// min/max width and height, flex direction/wrap, flex, grow, shrink, basis,
/// order, grid columns/rows and spans/starts/ends, grid flow, auto cols/rows,
/// gap (+x/y), justify content/items/self, align items/content/self, place
/// content/items/self, font size, font weight, font family, font style,
/// letter spacing, line height, text align, text color, text decoration line,
/// text transform, text overflow, text wrap, whitespace, word break, vertical
/// align, list style, background color/image/size/position/repeat/attachment/
/// clip/origin, border width/color (all sides), border style, border radius
/// (all corners and sides), outline width/style/color/offset, ring
/// width/color/offset, shadow size and color, opacity, mix blend, cursor,
/// pointer events, user select, resize, transition property, duration,
/// easing, delay, animation, scale/rotate/translate, object fit/position,
/// aspect ratio, columns, line clamp, fill, stroke width/color, blur.
/// Anything else is left untouched (both classes are kept).
@interface KamoTailwind : NSObject

/// Merges one class string.
+ (NSString *)mergeClasses:(nullable NSString *)classes;
/// Merges `classes` after `base` (`classes` wins on conflicts).
+ (NSString *)mergeClasses:(nullable NSString *)base with:(nullable NSString *)classes;
/// The conflict group of one class without its variants, e.g. "p-4" ->
/// "p", "text-red-500" -> "text-color", "hover:p-4" -> "p"; nil if unknown.
/// Exposed for tests and debugging.
+ (nullable NSString *)groupForClass:(NSString *)className;

@end

#pragma mark Including Tailwind

/// The URL of the Tailwind v4 browser build (development only).
extern NSString *const KamoTailwindCDNURL;

/// <script src="https://cdn.jsdelivr.net/npm/@tailwindcss/browser@4"></script>
///
/// Compiles Tailwind classes in the browser: great for development and
/// prototypes, not for production. In production, build a stylesheet with the
/// Tailwind v4 standalone CLI and include it with Stylesheet(@"/css/app.css").
/// See docs/contracts/KamoHTML.md.
KamoNode *TailwindCDN(void);

NS_ASSUME_NONNULL_END

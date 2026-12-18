#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

/// A number with a label. `tone` is "neutral" (default), "accent" or
/// "success"; `classes` override the defaults (merged with TwMerge).
KamoNode *StatCard(NSString *label, NSString *value, NSString *_Nullable tone, NSString *_Nullable classes);

NS_ASSUME_NONNULL_END

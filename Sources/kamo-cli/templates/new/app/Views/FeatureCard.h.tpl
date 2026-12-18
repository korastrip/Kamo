#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

/// A KamoHTML component: a function returning a node. `classes` is merged
/// with the defaults (TwMerge), so callers can override them.
KamoNode *FeatureCard(NSString *title, NSString *_Nullable classes, KamoChildren _Nullable body);

NS_ASSUME_NONNULL_END

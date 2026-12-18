#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

/// Props are plain parameters. `classes` is merged with the defaults
/// (TwMerge), so callers can override them.
KamoNode *%{className}(NSString *title, NSString *_Nullable classes, KamoChildren _Nullable body);

NS_ASSUME_NONNULL_END

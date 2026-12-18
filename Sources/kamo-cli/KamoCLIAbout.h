#import <Foundation/Foundation.h>
#import "KamoCLI.h"

NS_ASSUME_NONNULL_BEGIN

/// The prefix of an installed Kamo that an app's find_package(Kamo) would
/// find: a CMAKE_PREFIX_PATH entry, or the parent of a PATH entry ending in
/// /bin, holding lib/cmake/Kamo/KamoConfig.cmake (or lib64/). nil if none.
NSString *_Nullable KamoCLIInstalledKamoPrefix(void);

/// "~/.local" for paths under the home directory.
NSString *KamoCLIAbbreviatePath(NSString *path);

/// The information `kamo about` prints, as ordered sections:
/// @[@[section title, @[@[label, value], ...]], ...]. Values are plain text.
NSArray<NSArray *> *KamoCLIAboutSections(KamoCLIContext *context);

/// `about`.
KamoCLICommand *KamoCLIAboutCommand(void);

NS_ASSUME_NONNULL_END

#import <Foundation/Foundation.h>
#import "KamoCLI.h"

NS_ASSUME_NONNULL_BEGIN

/// A file a command wants to create, relative to the project root.
@interface KamoCLIFile : NSObject
@property (nonatomic, copy, readonly) NSString *path;
@property (nonatomic, copy, readonly) NSString *contents;
+ (instancetype)fileWithPath:(NSString *)path contents:(NSString *)contents;
@end

/// The Kamo application containing `directory` (it or a parent holding
/// CMakeLists.txt and start/routes.m), or nil.
NSString *_Nullable KamoCLIFindProjectRoot(NSString *directory);

/// Same, but prints a helpful error when not inside an application.
NSString *_Nullable KamoCLIRequireProjectRoot(KamoCLIContext *context);

/// The executable name: the name given to project() in the app's
/// CMakeLists.txt, or the directory name.
NSString *KamoCLIProjectName(NSString *root);

/// Writes `files` under `root`, creating directories. Unless `force` is set,
/// nothing is written when any file already exists: every conflict is listed
/// and NO is returned. Prints one status line per file.
BOOL KamoCLIWriteFiles(NSArray<KamoCLIFile *> *files, NSString *root, BOOL force, KamoCLIContext *context);
/// Same; the per-file lines are printed only when `list` is YES.
BOOL KamoCLIWriteFilesListing(NSArray<KamoCLIFile *> *files, NSString *root, BOOL force, KamoCLIContext *context, BOOL list);

NS_ASSUME_NONNULL_END

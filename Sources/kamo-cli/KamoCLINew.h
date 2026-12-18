#import <Foundation/Foundation.h>
#import "KamoCLIProject.h"

NS_ASSUME_NONNULL_BEGIN

/// Options for a new application.
@interface KamoCLINewOptions : NSObject
/// Executable and CMake project name ("blog").
@property (nonatomic, copy) NSString *name;
/// Local Kamo checkout (absolute, or relative to the app directory), or nil
/// to fetch from GitHub.
@property (nonatomic, copy, nullable) NSString *kamoPath;
/// Git tag or branch fetched when Kamo is neither installed nor local. Default "main".
@property (nonatomic, copy) NSString *kamoRef;
@property (nonatomic, copy) NSString *appKey;
@property (nonatomic, strong) NSDate *date;
@end

/// YES for a valid application name: a letter, then letters, digits, '_' or '-'.
BOOL KamoCLIIsValidAppName(NSString *name);

/// `to` relative to the directory `from`: ("/a/b/c", "/a/d") -> "../../d".
NSString *KamoCLIRelativePath(NSString *from, NSString *to);

/// Every file of a new application, relative to its directory.
NSArray<KamoCLIFile *> *KamoCLINewProjectFiles(KamoCLINewOptions *options);

/// `new` and `key:generate`.
NSArray<KamoCLICommand *> *KamoCLIProjectCommands(void);

NS_ASSUME_NONNULL_END

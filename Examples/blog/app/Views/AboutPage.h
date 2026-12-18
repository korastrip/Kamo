#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

@class User;

/// GET /about, written in Objective-C with KamoHTML and Tailwind.
/// `authors` have their `posts` preloaded.
KamoNode *AboutPage(NSArray<User *> *authors, NSInteger postCount);

NS_ASSUME_NONNULL_END

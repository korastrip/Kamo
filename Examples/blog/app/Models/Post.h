#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

@class User;

@interface Post : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, strong, nullable) NSNumber *userId;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *body;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;

/// Read-only, so not a column: the author's name for views (uses the
/// preloaded `author` when there is one).
@property (nonatomic, copy, readonly, nullable) NSString *authorName;

- (KamoQuery<User *> *)author;
- (BOOL)isWrittenBy:(nullable User *)user;
@end

NS_ASSUME_NONNULL_END

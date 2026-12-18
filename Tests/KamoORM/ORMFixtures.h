// Models and migrations shared by the KamoORM tests.
#import <KamoORM/KamoORM.h>

NS_ASSUME_NONNULL_BEGIN

@class Post, Profile, Reply;

@interface User : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, copy, nullable) NSString *email;
@property (nonatomic, copy, nullable) NSString *name;
@property (nonatomic, copy, nullable) NSString *passwordHash;
@property (nonatomic) BOOL isAdmin;
@property (nonatomic, copy, nullable) NSDictionary *settings;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;
/// Not a column: readonly.
@property (nonatomic, readonly) NSString *displayName;
- (KamoQuery<Post *> *)posts;
- (KamoQuery<Post *> *)publishedPosts;
- (KamoQuery<Profile *> *)profile;
@end

@interface Post : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, strong, nullable) NSNumber *userId;
@property (nonatomic, copy, nullable) NSString *title;
@property (nonatomic, copy, nullable) NSString *slug;
@property (nonatomic, copy, nullable) NSString *body;
@property (nonatomic) NSInteger views;
@property (nonatomic) double rating;
@property (nonatomic) BOOL published;
@property (nonatomic, copy, nullable) NSArray *tags;
@property (nonatomic, strong, nullable) NSData *attachment;
@property (nonatomic, strong, nullable) NSDate *publishedAt;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;
/// Ignored via +ignoredProperties.
@property (nonatomic, copy, nullable) NSString *scratch;
- (KamoQuery<User *> *)author;
- (KamoQuery<Reply *> *)replies;
@end

@interface Reply : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, strong, nullable) NSNumber *postId;
@property (nonatomic, copy, nullable) NSString *body;
- (KamoQuery<Post *> *)post;
@end

@interface Profile : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, strong, nullable) NSNumber *userId;
@property (nonatomic, copy, nullable) NSString *bio;
@end

/// Hook calls recorded by Post, e.g. @"beforeSave", in order.
NSMutableArray<NSString *> *ORMHookLog(void);

/// When YES, Migration_20260101000009_Failing raises in up:.
extern BOOL ORMFailingMigrationEnabled;

/// Fresh in-memory database, set as the default, with every fixture
/// migration applied.
KamoDatabase *ORMSetUpDatabase(void);

NS_ASSUME_NONNULL_END

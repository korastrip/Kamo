#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

@class Post;

@interface User : KamoModel <KamoAuthenticatable>
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, copy, nullable) NSString *name;
@property (nonatomic, copy, nullable) NSString *email;
/// Always stored hashed: -beforeSave hashes a plain password.
@property (nonatomic, copy, nullable) NSString *password;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;

- (KamoQuery<Post *> *)posts;
@end

NS_ASSUME_NONNULL_END

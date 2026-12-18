#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

/// Every read-write property is a column: `userId` maps to `user_id`.
@interface %{className} : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;
@end

NS_ASSUME_NONNULL_END

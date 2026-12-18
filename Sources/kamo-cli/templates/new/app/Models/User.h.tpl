#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

/// Table `users` (database/migrations/Migration_*_CreateUsers.m).
@interface User : KamoModel <KamoAuthenticatable>
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, copy, nullable) NSString *email;
/// Always stored hashed: -beforeSave hashes a plain password.
@property (nonatomic, copy, nullable) NSString *password;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;
@end

NS_ASSUME_NONNULL_END

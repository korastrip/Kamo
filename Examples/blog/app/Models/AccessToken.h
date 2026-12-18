#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

/// API tokens issued by POST /api/tokens. Only the SHA-256 of a token is
/// stored; KamoAuth reads and writes these rows through the user provider
/// (start/kernel.m).
@interface AccessToken : KamoModel
@property (nonatomic, strong, nullable) NSNumber *id;
@property (nonatomic, strong, nullable) NSNumber *userId;
@property (nonatomic, copy, nullable) NSString *tokenHash;
@property (nonatomic, copy, nullable) NSString *name;
@property (nonatomic, strong, nullable) NSDate *expiresAt;
@property (nonatomic, strong, nullable) NSDate *createdAt;
@property (nonatomic, strong, nullable) NSDate *updatedAt;

+ (nullable KamoAccessToken *)findByHash:(NSString *)tokenHash;
+ (BOOL)saveToken:(KamoAccessToken *)token;
+ (void)deleteByHash:(NSString *)tokenHash;
@end

NS_ASSUME_NONNULL_END

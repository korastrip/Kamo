#import <Kamo/Kamo.h>

NS_ASSUME_NONNULL_BEGIN

@interface LoginValidator : NSObject
/// Built once and shared across requests (schemas are immutable).
+ (KamoObjectSchema *)schema;
@end

NS_ASSUME_NONNULL_END

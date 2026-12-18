// Private to KamoSecurity: not part of the umbrella header.
#import <KamoHTTP/KamoRequest.h>
#import <KamoSecurity/KamoSession.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const KamoSessionFlashBagKey;      // @"__flash"
extern NSString *const KamoSessionTimestampKey;     // @"__t"

@interface KamoSession ()
/// Unix time of the last write, read from the stored data (0 if unknown).
@property (nonatomic, readonly) NSTimeInterval lastWrittenAt;
/// Lazily provides -requestInput when it was not set explicitly.
@property (nonatomic, strong, nullable) KamoRequest *request;
@end

/// Keeps only JSON-compatible values (recursively). nil if nothing is left.
id _Nullable KamoSessionSanitizeJSONValue(id _Nullable value);

NS_ASSUME_NONNULL_END

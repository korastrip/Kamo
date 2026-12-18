// Private to KamoSecurity: not part of the umbrella header.
#import <Foundation/Foundation.h>

// For initializers declared NS_UNAVAILABLE: GNUstep's toolchain still wants a
// definition, so provide one that fails loudly.
#define KAMO_UNAVAILABLE_INIT                                                              \
    _Pragma("clang diagnostic push")                                                     \
    _Pragma("clang diagnostic ignored \"-Wobjc-designated-initializers\"")               \
    - (instancetype)init {                                                                \
        [NSException raise:NSInternalInconsistencyException                              \
                    format:@"Use the designated initializer of %@", [self class]];        \
        return nil;                                                                       \
    }                                                                                     \
    _Pragma("clang diagnostic pop")

/// Strict JSON check (GNUstep's +isValidJSONObject: accepts more than JSON):
/// NSString, finite NSNumber, NSNull, NSArray, NSDictionary with string keys.
BOOL KamoIsJSONCompatible(id _Nullable value);

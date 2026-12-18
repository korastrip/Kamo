#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Anything that renders itself to an HTML string: KamoHTML nodes, compiled
/// views, components. `-[KamoResponse html:]` and handler return values accept
/// these directly.
@protocol KamoRenderable <NSObject>
- (NSString *)renderHTML;
@end

/// Objects that know how to turn themselves into a JSON/plist-compatible value
/// (NSDictionary, NSArray, NSString, NSNumber, NSNull). ORM models adopt this
/// so a handler can simply `return post;`.
@protocol KamoJSONRepresentable <NSObject>
- (id)JSONRepresentation;
@end

NS_ASSUME_NONNULL_END

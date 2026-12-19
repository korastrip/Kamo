#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// YES when an application class or KamoHTML component cannot be named
/// `name`: it starts with Kamo or NS followed by a capital (the framework's
/// and Foundation's prefixes), or Foundation, the system headers (CoreServices
/// on macOS, GNUstep and libobjc2 on Linux) or Kamo already use it, so the
/// generated code would not compile or its class would clash at runtime
/// (Comment, Handle, Point, Rect, Article, Object, Protocol...).
BOOL KamoCLIIsReservedName(NSString *name);

/// YES when `name` starts with Kamo or NS followed by a capital letter.
BOOL KamoCLIHasReservedPrefix(NSString *name);

NS_ASSUME_NONNULL_END

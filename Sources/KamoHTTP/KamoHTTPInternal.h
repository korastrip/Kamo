// Private to Kamo: not installed, not part of the umbrella header.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Writes the 29-byte IMF-fixdate for `now` (Unix seconds) into `out`, not
/// NUL-terminated. Cached per thread for the current second.
void KamoCurrentHTTPDate(int64_t now, char out[_Nonnull 29]);

/// Escapes & < > " ' as &amp; &lt; &gt; &quot; &#39;. Returns `string`
/// itself when there is nothing to escape. Shared by KamoHTML and KamoView.
NSString *KamoEscapeHTMLText(NSString *string);

/// Removes the backslash NSJSONSerialization puts before "/" ("\/" -> "/")
/// where it cannot be told not to (GNUstep). Returns `json` itself when there
/// is none.
NSData *KamoJSONUnescapeSlashes(NSData *json);

/// Use for a block literal given to an ARC method or function that may retain
/// it. On GNUstep, libobjc2's objc_retain copies a stack block and returns the
/// copy, but clang's optimized ARC code releases the original pointer, so the
/// copy and everything it captures leak. A heap block is retained normally.
/// On Apple platforms the literal stays on the stack (no malloc).
#if defined(GNUSTEP)
#define KAMO_HEAP_BLOCK(...) ((__typeof__(__VA_ARGS__))[(__VA_ARGS__) copy])
#else
#define KAMO_HEAP_BLOCK(...) (__VA_ARGS__)
#endif

NS_ASSUME_NONNULL_END

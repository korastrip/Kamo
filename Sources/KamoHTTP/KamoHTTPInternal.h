// Private to Kamo: not installed, not part of the umbrella header.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Writes the 29-byte IMF-fixdate for `now` (Unix seconds) into `out`, not
/// NUL-terminated. Cached per thread for the current second.
void KamoCurrentHTTPDate(int64_t now, char out[_Nonnull 29]);

/// Escapes & < > " ' as &amp; &lt; &gt; &quot; &#39;. Returns `string`
/// itself when there is nothing to escape. Shared by KamoHTML and KamoView.
NSString *KamoEscapeHTMLText(NSString *string);

NS_ASSUME_NONNULL_END

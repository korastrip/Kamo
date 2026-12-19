#import <Foundation/Foundation.h>
#import <KamoHTTP/KamoRenderable.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, KamoNodeKind) {
    /// `<tag attr="...">children</tag>`, or `<tag>` alone for void elements.
    KamoNodeKindElement,
    /// Text, escaped when rendered.
    KamoNodeKindText,
    /// Markup rendered verbatim. Never put user input in a raw node.
    KamoNodeKindRaw,
    /// A list of children rendered one after the other, without a wrapper.
    KamoNodeKindFragment,
};

/// A node of an HTML tree. Most code never touches this class directly: the
/// tag functions (`Div`, `P`, ...) in <KamoHTML/KamoTags.h> create and nest
/// nodes for you.
///
/// Rendering escapes every text node and every attribute value. Raw nodes are
/// the only way to emit unescaped markup. The exception is the text of a
/// <script> or <style> element, where browsers do not decode entities: it is
/// written as is, except "</script" / "</style" (any case), which become
/// "<\/script" / "<\/style", and "<!--" in a script, which becomes "<\!--".
///
/// Threading: a node is mutable while it is being built, by one thread. Once
/// built it is only read, so a finished tree (a cached layout, a shared icon)
/// can be rendered from any number of threads at the same time.
@interface KamoNode : NSObject <KamoRenderable>

@property (nonatomic, readonly) KamoNodeKind kind;
/// Lowercase tag name for elements, nil otherwise.
@property (nonatomic, copy, readonly, nullable) NSString *tagName;
/// Text of text and raw nodes, nil otherwise.
@property (nonatomic, copy, readonly, nullable) NSString *text;
@property (nonatomic, copy, readonly) NSArray<KamoNode *> *children;
/// Attribute names in output order (insertion order).
@property (nonatomic, copy, readonly) NSArray<NSString *> *attributeNames;
/// YES for elements that have no closing tag (img, input, br, hr, meta, link, ...).
@property (nonatomic, readonly, getter=isVoidElement) BOOL voidElement;

/// Raises NSInvalidArgumentException if `tagName` is not a valid tag name.
+ (instancetype)elementWithTagName:(NSString *)tagName;
+ (instancetype)textNode:(nullable NSString *)text;
+ (instancetype)rawNode:(nullable NSString *)html;
+ (instancetype)fragment;

/// Appends a child to an element or a fragment. Raises if the receiver is a
/// text/raw node or a void element.
- (void)appendChild:(KamoNode *)child;

/// Sets an attribute. Accepted values:
///   NSString            rendered escaped: name="value"
///   @YES / NSNull       boolean attribute: name
///   @NO / nil           removes the attribute
///   other NSNumber      its stringValue
///   NSArray             items joined with spaces
/// An existing attribute keeps its position and gets the new value. Raises
/// NSInvalidArgumentException for an invalid attribute name.
- (void)setAttribute:(NSString *)name value:(nullable id)value;
/// Sets several attributes, in sorted key order so output is deterministic.
/// A "class" entry is added to the existing classes instead of replacing them.
- (void)setAttributes:(NSDictionary<NSString *, id> *)attributes;
/// The attribute as rendered (NSString), @YES for boolean attributes, or nil.
- (nullable id)attribute:(NSString *)name;
/// Appends classes to the class attribute, normalizing whitespace and
/// skipping classes already present.
- (void)addClasses:(nullable NSString *)classes;

/// Compact HTML, exactly as sent to the browser.
- (NSString *)renderHTML;
/// Indented HTML for debugging and logs. Whitespace between inline elements
/// is not preserved, so do not send this to browsers when layout matters.
- (NSString *)renderPrettyHTML;
/// Appends the compact HTML to `output`, to render several trees into one buffer.
- (void)renderHTMLInto:(NSMutableString *)output;

@end

/// Escapes &, <, >, " and ' so the result is safe in text and in quoted
/// attribute values.
NSString *KamoHTMLEscape(NSString *string);

NS_ASSUME_NONNULL_END

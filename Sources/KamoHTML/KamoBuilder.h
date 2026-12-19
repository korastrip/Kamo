#import <Foundation/Foundation.h>
#import <KamoHTML/KamoNode.h>

NS_ASSUME_NONNULL_BEGIN

#define KAMO_HTML_OVERLOADABLE __attribute__((overloadable))
#define KAMO_HTML_NOESCAPE __attribute__((noescape))

/// The block that builds an element's children. It runs synchronously, on the
/// calling thread, before the tag function returns.
typedef void (^KamoChildren)(void);

// How building works
// ------------------
// Every builder function creates a node, appends it to the element whose
// children block is currently running on this thread (if any), and returns it.
// Children blocks run synchronously with their element pushed on a per-thread
// stack, so pages can be built concurrently on GCD threads without locking.
//
//     Ul(@"space-y-2", ^{
//         for (Post *post in posts) Li(@"text-gray-700", post.title);
//     });
//
// Nodes created on another thread or after the block returned (for example in
// a dispatch_async inside the block) are not attached.

#pragma mark Content

/// A text node, escaped when rendered. nil renders nothing.
KamoNode *Text(NSString *_Nullable text);
/// A text node built from a format string, escaped when rendered.
KamoNode *Textf(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
/// Markup inserted verbatim, NOT escaped. Only for trusted HTML (an SVG icon
/// from your sources, pre-rendered markup). Never pass user input.
KamoNode *Raw(NSString *_Nullable html);
/// Groups nodes without a wrapper element. Attached like any other node.
KamoNode *Fragment(KAMO_HTML_NOESCAPE KamoChildren children);
/// Builds a fragment that is NOT attached to the current element: use it to
/// build a piece of markup up front and insert it later with Child().
KamoNode *KamoBuild(KAMO_HTML_NOESCAPE KamoChildren children);
/// Appends an existing node (built with KamoBuild, cached, passed as a
/// parameter) to the current element and returns it. No-op outside a block.
KamoNode *Child(KamoNode *node);

#pragma mark Any element

/// Any element by tag name, for tags without a function (custom elements,
/// rarely used tags). Same argument shapes as the tag functions.
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *_Nullable classes);
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *_Nullable classes, NSString *_Nullable text);
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *_Nullable classes, KAMO_HTML_NOESCAPE KamoChildren children);
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *_Nullable classes, NSDictionary<NSString *, id> *attributes);
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *_Nullable classes, NSDictionary<NSString *, id> *attributes, NSString *_Nullable text);
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *_Nullable classes, NSDictionary<NSString *, id> *attributes, KAMO_HTML_NOESCAPE KamoChildren children);

/// The function every tag function calls. All arguments but `tag` are optional.
KamoNode *KamoMakeElement(NSString *tag,
                          NSString *_Nullable classes,
                          NSDictionary<NSString *, id> *_Nullable attributes,
                          NSString *_Nullable text,
                          KAMO_HTML_NOESCAPE KamoChildren _Nullable children);

#pragma mark Attributes of the current element

// These act on the element whose children block is running, which is handy
// for attributes computed in code. They raise NSInternalInconsistencyException
// when called outside a children block.
//
//     A(@"underline", ^{
//         Attr(@"href", post.url);
//         Attr(@"target", @"_blank");
//         Data(@"post-id", post.identifier);
//         Text(post.title);
//     });

/// name="value"; nil removes the attribute.
KAMO_HTML_OVERLOADABLE void Attr(NSString *name, NSString *_Nullable value);
/// Boolean attribute: present when YES, removed when NO (disabled, checked, ...).
KAMO_HTML_OVERLOADABLE void Attr(NSString *name, BOOL present);
/// Boolean attribute, present.
KAMO_HTML_OVERLOADABLE void Attr(NSString *name);
/// Numbers: name="3". Attr(@"rows", 3), Attr(@"max", items.count), Attr(@"step", 0.5).
KAMO_HTML_OVERLOADABLE void Attr(NSString *name, NSInteger value);
KAMO_HTML_OVERLOADABLE void Attr(NSString *name, NSUInteger value);
KAMO_HTML_OVERLOADABLE void Attr(NSString *name, double value);
/// An int constant (Attr(@"rows", 3)) is a number. Any other int is a
/// condition, as C gives comparisons and `!` the type int:
/// Attr(@"checked", a == b) is a boolean attribute. Cast an int variable that
/// holds a number to NSInteger.
static inline KAMO_HTML_OVERLOADABLE void Attr(NSString *name, int value)
    __attribute__((enable_if(value == value, "an int constant is a number"))) {
    Attr(name, (NSInteger)value);
}
static inline KAMO_HTML_OVERLOADABLE void Attr(NSString *name, int condition) {
    Attr(name, (BOOL)(condition != 0));
}
/// Same rules as -[KamoNode setAttributes:].
void Attrs(NSDictionary<NSString *, id> *attributes);
/// Appends classes to the current element (whitespace normalized, no duplicates).
void AddClass(NSString *_Nullable classes);
/// data-<name>="value".
void Data(NSString *name, NSString *_Nullable value);
/// aria-<name>="value".
void Aria(NSString *name, NSString *_Nullable value);

/// The element whose children block is running on this thread, or nil.
KamoNode *_Nullable KamoCurrentElement(void);

NS_ASSUME_NONNULL_END

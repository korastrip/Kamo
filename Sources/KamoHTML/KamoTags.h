#import <Foundation/Foundation.h>
#import <KamoHTML/KamoBuilder.h>

NS_ASSUME_NONNULL_BEGIN

// Tag functions
// -------------
// One Capitalized function per HTML tag (lowercase would collide with C's
// div() and main()). Tailwind classes always come first, children last:
//
//     Div(@"p-4")                                        <div class="p-4"></div>
//     P(@"text-sm", @"Hello & bye")                      <p class="text-sm">Hello &amp; bye</p>
//     Div(@"flex gap-2", ^{ Span(nil, @"a"); })          <div class="flex gap-2"><span>a</span></div>
//     A(@"underline", @{@"href": @"/x"})                 <a class="underline" href="/x"></a>
//     A(@"underline", @{@"href": @"/x"}, @"Go")          <a class="underline" href="/x">Go</a>
//     Form(@"space-y-4", @{@"method": @"post"}, ^{ ... })
//     Div(^{ ... })                                      <div>...</div>
//     Hr()                                               <hr>
//
// Classes and text may be nil. Text and attribute values are always escaped,
// except the text of Script and StyleTag, which is written as is (only
// "</script", "</style" and "<!--" are neutralized, see KamoNode.h).
// Attributes from a dictionary are written in sorted key order, after class.
// When an argument is typed `id` (e.g. a value read from a dictionary), cast
// it to NSString * so the compiler can pick the overload.
//
// Void elements (Img, Input, Br, Hr, Meta, Link, Source, Wbr, Col) only take
// classes and attributes.
//
// Renamed tags: <style> is StyleTag() and SVG <rect> is SvgRect(), because
// macOS headers already define `Style` and `Rect`. There is no B/I/S/U (I is a
// macro in <complex.h>): use Strong, Em, Del, Ins, or Element(@"b", ...).

#define KAMO_HTML_DECLARE_TAG(Name)                                                                     \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(void);                                                        \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *_Nullable classes);                                 \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *_Nullable classes, NSString *_Nullable text);       \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *_Nullable classes, KAMO_HTML_NOESCAPE KamoChildren children); \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *_Nullable classes, NSDictionary<NSString *, id> *attributes); \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *_Nullable classes, NSDictionary<NSString *, id> *attributes, \
                                          NSString *_Nullable text);                                    \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *_Nullable classes, NSDictionary<NSString *, id> *attributes, \
                                          KAMO_HTML_NOESCAPE KamoChildren children);                    \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(KAMO_HTML_NOESCAPE KamoChildren children);

#define KAMO_HTML_DECLARE_VOID_TAG(Name)                                                                \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(void);                                                        \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *_Nullable classes);                                 \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *_Nullable classes, NSDictionary<NSString *, id> *attributes);

// Document structure
KAMO_HTML_DECLARE_TAG(Html)
KAMO_HTML_DECLARE_TAG(Head)
KAMO_HTML_DECLARE_TAG(Body)
KAMO_HTML_DECLARE_TAG(Title)
KAMO_HTML_DECLARE_TAG(Script)
KAMO_HTML_DECLARE_TAG(StyleTag)
KAMO_HTML_DECLARE_TAG(Noscript)
KAMO_HTML_DECLARE_TAG(Template)
KAMO_HTML_DECLARE_VOID_TAG(Meta)
KAMO_HTML_DECLARE_VOID_TAG(Link)

// Sections
KAMO_HTML_DECLARE_TAG(Main)
KAMO_HTML_DECLARE_TAG(Header)
KAMO_HTML_DECLARE_TAG(Footer)
KAMO_HTML_DECLARE_TAG(Nav)
KAMO_HTML_DECLARE_TAG(Section)
KAMO_HTML_DECLARE_TAG(Article)
KAMO_HTML_DECLARE_TAG(Aside)
KAMO_HTML_DECLARE_TAG(Address)
KAMO_HTML_DECLARE_TAG(H1)
KAMO_HTML_DECLARE_TAG(H2)
KAMO_HTML_DECLARE_TAG(H3)
KAMO_HTML_DECLARE_TAG(H4)
KAMO_HTML_DECLARE_TAG(H5)
KAMO_HTML_DECLARE_TAG(H6)

// Grouping
KAMO_HTML_DECLARE_TAG(Div)
KAMO_HTML_DECLARE_TAG(P)
KAMO_HTML_DECLARE_TAG(Pre)
KAMO_HTML_DECLARE_TAG(Blockquote)
KAMO_HTML_DECLARE_TAG(Figure)
KAMO_HTML_DECLARE_TAG(Figcaption)
KAMO_HTML_DECLARE_TAG(Ul)
KAMO_HTML_DECLARE_TAG(Ol)
KAMO_HTML_DECLARE_TAG(Li)
KAMO_HTML_DECLARE_TAG(Dl)
KAMO_HTML_DECLARE_TAG(Dt)
KAMO_HTML_DECLARE_TAG(Dd)
KAMO_HTML_DECLARE_TAG(Details)
KAMO_HTML_DECLARE_TAG(Summary)
KAMO_HTML_DECLARE_TAG(Dialog)
KAMO_HTML_DECLARE_VOID_TAG(Hr)

// Text
KAMO_HTML_DECLARE_TAG(A)
KAMO_HTML_DECLARE_TAG(Span)
KAMO_HTML_DECLARE_TAG(Strong)
KAMO_HTML_DECLARE_TAG(Em)
KAMO_HTML_DECLARE_TAG(Small)
KAMO_HTML_DECLARE_TAG(Mark)
KAMO_HTML_DECLARE_TAG(Code)
KAMO_HTML_DECLARE_TAG(Kbd)
KAMO_HTML_DECLARE_TAG(Abbr)
KAMO_HTML_DECLARE_TAG(Time)
KAMO_HTML_DECLARE_TAG(Sub)
KAMO_HTML_DECLARE_TAG(Sup)
KAMO_HTML_DECLARE_TAG(Del)
KAMO_HTML_DECLARE_TAG(Ins)
KAMO_HTML_DECLARE_TAG(Q)
KAMO_HTML_DECLARE_TAG(Cite)
KAMO_HTML_DECLARE_VOID_TAG(Br)
KAMO_HTML_DECLARE_VOID_TAG(Wbr)

// Forms
KAMO_HTML_DECLARE_TAG(Form)
KAMO_HTML_DECLARE_TAG(Fieldset)
KAMO_HTML_DECLARE_TAG(Legend)
KAMO_HTML_DECLARE_TAG(Label)
KAMO_HTML_DECLARE_TAG(Button)
KAMO_HTML_DECLARE_TAG(Select)
KAMO_HTML_DECLARE_TAG(Option)
KAMO_HTML_DECLARE_TAG(Optgroup)
KAMO_HTML_DECLARE_TAG(Textarea)
KAMO_HTML_DECLARE_TAG(Output)
KAMO_HTML_DECLARE_TAG(Progress)
KAMO_HTML_DECLARE_TAG(Meter)
KAMO_HTML_DECLARE_VOID_TAG(Input)

// Tables
KAMO_HTML_DECLARE_TAG(Table)
KAMO_HTML_DECLARE_TAG(Caption)
KAMO_HTML_DECLARE_TAG(Colgroup)
KAMO_HTML_DECLARE_TAG(Thead)
KAMO_HTML_DECLARE_TAG(Tbody)
KAMO_HTML_DECLARE_TAG(Tfoot)
KAMO_HTML_DECLARE_TAG(Tr)
KAMO_HTML_DECLARE_TAG(Th)
KAMO_HTML_DECLARE_TAG(Td)
KAMO_HTML_DECLARE_VOID_TAG(Col)

// Media
KAMO_HTML_DECLARE_TAG(Picture)
KAMO_HTML_DECLARE_TAG(Video)
KAMO_HTML_DECLARE_TAG(Audio)
KAMO_HTML_DECLARE_TAG(Iframe)
KAMO_HTML_DECLARE_TAG(Canvas)
KAMO_HTML_DECLARE_VOID_TAG(Img)
KAMO_HTML_DECLARE_VOID_TAG(Source)

// SVG basics. Attribute names are written exactly as given (viewBox, stroke-width).
KAMO_HTML_DECLARE_TAG(Svg)
KAMO_HTML_DECLARE_TAG(G)
KAMO_HTML_DECLARE_TAG(Path)
KAMO_HTML_DECLARE_TAG(Circle)
KAMO_HTML_DECLARE_TAG(SvgRect)
KAMO_HTML_DECLARE_TAG(Line)
KAMO_HTML_DECLARE_TAG(Polyline)
KAMO_HTML_DECLARE_TAG(Polygon)

#pragma mark Documents

/// "<!DOCTYPE html>".
KamoNode *Doctype(void);

/// A complete page: doctype, <html lang="en">, a <head> with charset,
/// viewport and <title>, then <body>. Inside `body`, Attr()/AddClass() apply
/// to <body>; inside `head` they apply to <head>.
///
///     return Document(@"Posts", ^{ TailwindCDN(); }, ^{
///         AddClass(@"bg-gray-50 text-gray-900");
///         Main(@"mx-auto max-w-2xl p-8", ^{ ... });
///     });
KAMO_HTML_OVERLOADABLE KamoNode *Document(NSString *_Nullable title, KAMO_HTML_NOESCAPE KamoChildren body);
KAMO_HTML_OVERLOADABLE KamoNode *Document(NSString *_Nullable title,
                                          KAMO_HTML_NOESCAPE KamoChildren _Nullable head,
                                          KAMO_HTML_NOESCAPE KamoChildren _Nullable body);
/// Same, with attributes for <html> (lang defaults to "en"; pass @{@"lang": @"fr", @"class": @"h-full"}).
KAMO_HTML_OVERLOADABLE KamoNode *Document(NSDictionary<NSString *, id> *htmlAttributes,
                                          NSString *_Nullable title,
                                          KAMO_HTML_NOESCAPE KamoChildren _Nullable head,
                                          KAMO_HTML_NOESCAPE KamoChildren _Nullable body);

/// <link rel="stylesheet" href="...">.
KamoNode *Stylesheet(NSString *href);

NS_ASSUME_NONNULL_END

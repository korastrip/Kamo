#import "KamoTags.h"

#define KAMO_HTML_DEFINE_TAG(Name, tag)                                                                 \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(void) {                                                       \
        return KamoMakeElement(tag, nil, nil, nil, nil);                                                \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *classes) {                                          \
        return KamoMakeElement(tag, classes, nil, nil, nil);                                            \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *classes, NSString *text) {                          \
        return KamoMakeElement(tag, classes, nil, text, nil);                                           \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *classes, KamoChildren children) {                   \
        return KamoMakeElement(tag, classes, nil, nil, children);                                       \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *classes, NSDictionary<NSString *, id> *attributes) { \
        return KamoMakeElement(tag, classes, attributes, nil, nil);                                     \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *classes, NSDictionary<NSString *, id> *attributes,  \
                                          NSString *text) {                                             \
        return KamoMakeElement(tag, classes, attributes, text, nil);                                    \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *classes, NSDictionary<NSString *, id> *attributes,  \
                                          KamoChildren children) {                                      \
        return KamoMakeElement(tag, classes, attributes, nil, children);                                \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(KamoChildren children) {                                      \
        return KamoMakeElement(tag, nil, nil, nil, children);                                           \
    }

#define KAMO_HTML_DEFINE_VOID_TAG(Name, tag)                                                            \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(void) {                                                       \
        return KamoMakeElement(tag, nil, nil, nil, nil);                                                \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *classes) {                                          \
        return KamoMakeElement(tag, classes, nil, nil, nil);                                            \
    }                                                                                                   \
    KAMO_HTML_OVERLOADABLE KamoNode *Name(NSString *classes, NSDictionary<NSString *, id> *attributes) { \
        return KamoMakeElement(tag, classes, attributes, nil, nil);                                     \
    }

KAMO_HTML_DEFINE_TAG(Html, @"html")
KAMO_HTML_DEFINE_TAG(Head, @"head")
KAMO_HTML_DEFINE_TAG(Body, @"body")
KAMO_HTML_DEFINE_TAG(Title, @"title")
KAMO_HTML_DEFINE_TAG(Script, @"script")
KAMO_HTML_DEFINE_TAG(StyleTag, @"style")
KAMO_HTML_DEFINE_TAG(Noscript, @"noscript")
KAMO_HTML_DEFINE_TAG(Template, @"template")
KAMO_HTML_DEFINE_VOID_TAG(Meta, @"meta")
KAMO_HTML_DEFINE_VOID_TAG(Link, @"link")

KAMO_HTML_DEFINE_TAG(Main, @"main")
KAMO_HTML_DEFINE_TAG(Header, @"header")
KAMO_HTML_DEFINE_TAG(Footer, @"footer")
KAMO_HTML_DEFINE_TAG(Nav, @"nav")
KAMO_HTML_DEFINE_TAG(Section, @"section")
KAMO_HTML_DEFINE_TAG(Article, @"article")
KAMO_HTML_DEFINE_TAG(Aside, @"aside")
KAMO_HTML_DEFINE_TAG(Address, @"address")
KAMO_HTML_DEFINE_TAG(H1, @"h1")
KAMO_HTML_DEFINE_TAG(H2, @"h2")
KAMO_HTML_DEFINE_TAG(H3, @"h3")
KAMO_HTML_DEFINE_TAG(H4, @"h4")
KAMO_HTML_DEFINE_TAG(H5, @"h5")
KAMO_HTML_DEFINE_TAG(H6, @"h6")

KAMO_HTML_DEFINE_TAG(Div, @"div")
KAMO_HTML_DEFINE_TAG(P, @"p")
KAMO_HTML_DEFINE_TAG(Pre, @"pre")
KAMO_HTML_DEFINE_TAG(Blockquote, @"blockquote")
KAMO_HTML_DEFINE_TAG(Figure, @"figure")
KAMO_HTML_DEFINE_TAG(Figcaption, @"figcaption")
KAMO_HTML_DEFINE_TAG(Ul, @"ul")
KAMO_HTML_DEFINE_TAG(Ol, @"ol")
KAMO_HTML_DEFINE_TAG(Li, @"li")
KAMO_HTML_DEFINE_TAG(Dl, @"dl")
KAMO_HTML_DEFINE_TAG(Dt, @"dt")
KAMO_HTML_DEFINE_TAG(Dd, @"dd")
KAMO_HTML_DEFINE_TAG(Details, @"details")
KAMO_HTML_DEFINE_TAG(Summary, @"summary")
KAMO_HTML_DEFINE_TAG(Dialog, @"dialog")
KAMO_HTML_DEFINE_VOID_TAG(Hr, @"hr")

KAMO_HTML_DEFINE_TAG(A, @"a")
KAMO_HTML_DEFINE_TAG(Span, @"span")
KAMO_HTML_DEFINE_TAG(Strong, @"strong")
KAMO_HTML_DEFINE_TAG(Em, @"em")
KAMO_HTML_DEFINE_TAG(Small, @"small")
KAMO_HTML_DEFINE_TAG(Mark, @"mark")
KAMO_HTML_DEFINE_TAG(Code, @"code")
KAMO_HTML_DEFINE_TAG(Kbd, @"kbd")
KAMO_HTML_DEFINE_TAG(Abbr, @"abbr")
KAMO_HTML_DEFINE_TAG(Time, @"time")
KAMO_HTML_DEFINE_TAG(Sub, @"sub")
KAMO_HTML_DEFINE_TAG(Sup, @"sup")
KAMO_HTML_DEFINE_TAG(Del, @"del")
KAMO_HTML_DEFINE_TAG(Ins, @"ins")
KAMO_HTML_DEFINE_TAG(Q, @"q")
KAMO_HTML_DEFINE_TAG(Cite, @"cite")
KAMO_HTML_DEFINE_VOID_TAG(Br, @"br")
KAMO_HTML_DEFINE_VOID_TAG(Wbr, @"wbr")

KAMO_HTML_DEFINE_TAG(Form, @"form")
KAMO_HTML_DEFINE_TAG(Fieldset, @"fieldset")
KAMO_HTML_DEFINE_TAG(Legend, @"legend")
KAMO_HTML_DEFINE_TAG(Label, @"label")
KAMO_HTML_DEFINE_TAG(Button, @"button")
KAMO_HTML_DEFINE_TAG(Select, @"select")
KAMO_HTML_DEFINE_TAG(Option, @"option")
KAMO_HTML_DEFINE_TAG(Optgroup, @"optgroup")
KAMO_HTML_DEFINE_TAG(Textarea, @"textarea")
KAMO_HTML_DEFINE_TAG(Output, @"output")
KAMO_HTML_DEFINE_TAG(Progress, @"progress")
KAMO_HTML_DEFINE_TAG(Meter, @"meter")
KAMO_HTML_DEFINE_VOID_TAG(Input, @"input")

KAMO_HTML_DEFINE_TAG(Table, @"table")
KAMO_HTML_DEFINE_TAG(Caption, @"caption")
KAMO_HTML_DEFINE_TAG(Colgroup, @"colgroup")
KAMO_HTML_DEFINE_TAG(Thead, @"thead")
KAMO_HTML_DEFINE_TAG(Tbody, @"tbody")
KAMO_HTML_DEFINE_TAG(Tfoot, @"tfoot")
KAMO_HTML_DEFINE_TAG(Tr, @"tr")
KAMO_HTML_DEFINE_TAG(Th, @"th")
KAMO_HTML_DEFINE_TAG(Td, @"td")
KAMO_HTML_DEFINE_VOID_TAG(Col, @"col")

KAMO_HTML_DEFINE_TAG(Picture, @"picture")
KAMO_HTML_DEFINE_TAG(Video, @"video")
KAMO_HTML_DEFINE_TAG(Audio, @"audio")
KAMO_HTML_DEFINE_TAG(Iframe, @"iframe")
KAMO_HTML_DEFINE_TAG(Canvas, @"canvas")
KAMO_HTML_DEFINE_VOID_TAG(Img, @"img")
KAMO_HTML_DEFINE_VOID_TAG(Source, @"source")

KAMO_HTML_DEFINE_TAG(Svg, @"svg")
KAMO_HTML_DEFINE_TAG(G, @"g")
KAMO_HTML_DEFINE_TAG(Path, @"path")
KAMO_HTML_DEFINE_TAG(Circle, @"circle")
KAMO_HTML_DEFINE_TAG(SvgRect, @"rect")
KAMO_HTML_DEFINE_TAG(Line, @"line")
KAMO_HTML_DEFINE_TAG(Polyline, @"polyline")
KAMO_HTML_DEFINE_TAG(Polygon, @"polygon")

#pragma mark Documents

KamoNode *Doctype(void) {
    return Raw(@"<!DOCTYPE html>");
}

KAMO_HTML_OVERLOADABLE KamoNode *Document(NSDictionary<NSString *, id> *htmlAttributes, NSString *title,
                                          KamoChildren head, KamoChildren body) {
    NSMutableDictionary *attributes = [NSMutableDictionary dictionaryWithObject:@"en" forKey:@"lang"];
    [attributes addEntriesFromDictionary:htmlAttributes];
    return Fragment(^{
        Doctype();
        Html(nil, attributes, ^{
            Head(^{
                Meta(nil, @{@"charset": @"utf-8"});
                KamoNode *viewport = Meta();
                [viewport setAttribute:@"name" value:@"viewport"];
                [viewport setAttribute:@"content" value:@"width=device-width, initial-scale=1"];
                if (title) Title(nil, title);
                if (head) head();
            });
            Body(^{
                if (body) body();
            });
        });
    });
}

KAMO_HTML_OVERLOADABLE KamoNode *Document(NSString *title, KamoChildren head, KamoChildren body) {
    return Document(@{}, title, head, body);
}

KAMO_HTML_OVERLOADABLE KamoNode *Document(NSString *title, KamoChildren body) {
    return Document(@{}, title, nil, body);
}

KamoNode *Stylesheet(NSString *href) {
    return Link(nil, @{@"rel": @"stylesheet", @"href": href ?: @""});
}

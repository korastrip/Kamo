#import "KamoBuilder.h"

// The element whose children block is running on this thread. It is kept
// alive by the stack frame of KamoBuildInto, so an unretained pointer is
// enough (ARC does not allow strong thread-local variables).
static __thread __unsafe_unretained KamoNode *KamoCurrentParent;

KamoNode *KamoCurrentElement(void) {
    return KamoCurrentParent;
}

static KamoNode *KamoAttach(KamoNode *node) {
    [KamoCurrentParent appendChild:node];
    return node;
}

static void KamoBuildInto(KamoNode *parent, KamoChildren children) {
    if (!children) return;
    KamoNode *previous = KamoCurrentParent;
    KamoCurrentParent = parent;
    @try {
        children();
    } @finally {
        KamoCurrentParent = previous;
    }
}

static KamoNode *KamoRequireCurrent(const char *function) {
    KamoNode *current = KamoCurrentParent;
    if (!current || current.kind != KamoNodeKindElement) {
        [NSException raise:NSInternalInconsistencyException
                    format:@"KamoHTML: %s() must be called inside an element's children block", function];
    }
    return current;
}

#pragma mark Content

KamoNode *Text(NSString *text) {
    return KamoAttach([KamoNode textNode:text]);
}

KamoNode *Textf(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    return KamoAttach([KamoNode textNode:text]);
}

KamoNode *Raw(NSString *html) {
    return KamoAttach([KamoNode rawNode:html]);
}

KamoNode *Fragment(KamoChildren children) {
    KamoNode *fragment = KamoAttach([KamoNode fragment]);
    KamoBuildInto(fragment, children);
    return fragment;
}

KamoNode *KamoBuild(KamoChildren children) {
    KamoNode *fragment = [KamoNode fragment];
    KamoBuildInto(fragment, children);
    return fragment;
}

KamoNode *Child(KamoNode *node) {
    return KamoAttach(node);
}

#pragma mark Elements

KamoNode *KamoMakeElement(NSString *tag, NSString *classes, NSDictionary<NSString *, id> *attributes,
                          NSString *text, KamoChildren children) {
    KamoNode *node = [KamoNode elementWithTagName:tag];
    [node addClasses:classes];
    if (attributes) [node setAttributes:attributes];
    if (text.length) [node appendChild:[KamoNode textNode:text]];
    KamoAttach(node);
    KamoBuildInto(node, children);
    return node;
}

KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *classes) {
    return KamoMakeElement(tag, classes, nil, nil, nil);
}
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *classes, NSString *text) {
    return KamoMakeElement(tag, classes, nil, text, nil);
}
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *classes, KamoChildren children) {
    return KamoMakeElement(tag, classes, nil, nil, children);
}
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *classes, NSDictionary<NSString *, id> *attributes) {
    return KamoMakeElement(tag, classes, attributes, nil, nil);
}
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *classes, NSDictionary<NSString *, id> *attributes,
                                         NSString *text) {
    return KamoMakeElement(tag, classes, attributes, text, nil);
}
KAMO_HTML_OVERLOADABLE KamoNode *Element(NSString *tag, NSString *classes, NSDictionary<NSString *, id> *attributes,
                                         KamoChildren children) {
    return KamoMakeElement(tag, classes, attributes, nil, children);
}

#pragma mark Attributes of the current element

KAMO_HTML_OVERLOADABLE void Attr(NSString *name, NSString *value) {
    [KamoRequireCurrent("Attr") setAttribute:name value:value];
}

KAMO_HTML_OVERLOADABLE void Attr(NSString *name, BOOL present) {
    [KamoRequireCurrent("Attr") setAttribute:name value:present ? [NSNull null] : nil];
}

KAMO_HTML_OVERLOADABLE void Attr(NSString *name) {
    [KamoRequireCurrent("Attr") setAttribute:name value:[NSNull null]];
}

KAMO_HTML_OVERLOADABLE void Attr(NSString *name, NSInteger value) {
    [KamoRequireCurrent("Attr") setAttribute:name value:[NSString stringWithFormat:@"%ld", (long)value]];
}

KAMO_HTML_OVERLOADABLE void Attr(NSString *name, NSUInteger value) {
    [KamoRequireCurrent("Attr") setAttribute:name value:[NSString stringWithFormat:@"%lu", (unsigned long)value]];
}

KAMO_HTML_OVERLOADABLE void Attr(NSString *name, double value) {
    [KamoRequireCurrent("Attr") setAttribute:name value:[@(value) stringValue]];
}

void Attrs(NSDictionary<NSString *, id> *attributes) {
    [KamoRequireCurrent("Attrs") setAttributes:attributes];
}

void AddClass(NSString *classes) {
    [KamoRequireCurrent("AddClass") addClasses:classes];
}

void Data(NSString *name, NSString *value) {
    [KamoRequireCurrent("Data") setAttribute:[@"data-" stringByAppendingString:name] value:value];
}

void Aria(NSString *name, NSString *value) {
    [KamoRequireCurrent("Aria") setAttribute:[@"aria-" stringByAppendingString:name] value:value];
}

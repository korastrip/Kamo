#import "KamoNode.h"

static NSSet<NSString *> *KamoVoidElements(void) {
    static NSSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSSet setWithObjects:@"area", @"base", @"br", @"col", @"embed", @"hr", @"img", @"input",
                                    @"link", @"meta", @"source", @"track", @"wbr", nil];
    });
    return set;
}

// Elements whose content must be printed as-is by the pretty printer.
static NSSet<NSString *> *KamoVerbatimElements(void) {
    static NSSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSSet setWithObjects:@"pre", @"textarea", @"script", @"style", nil];
    });
    return set;
}

static BOOL KamoIsValidName(NSString *name, BOOL allowColon) {
    NSUInteger length = name.length;
    if (length == 0) return NO;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [name characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
                  c == '-' || c == '_' || c == '.' || (allowColon && (c == ':' || c == '@'));
        if (!ok) return NO;
    }
    return YES;
}

static BOOL KamoIsBooleanNumber(id value) {
    if (![value isKindOfClass:[NSNumber class]]) return NO;
    const char *type = [(NSNumber *)value objCType];
    // Apple reports @YES as "c", GNUstep as "C"; "B" is C99 bool.
    return type && type[1] == '\0' && (type[0] == 'c' || type[0] == 'C' || type[0] == 'B');
}

NSString *KamoHTMLEscape(NSString *string) {
    NSUInteger length = string.length;
    if (length == 0) return @"";
    static NSCharacterSet *special;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        special = [NSCharacterSet characterSetWithCharactersInString:@"&<>\"'"];
    });
    if ([string rangeOfCharacterFromSet:special].location == NSNotFound) return [string copy];

    unichar stackBuffer[256];
    unichar *chars = length <= 256 ? stackBuffer : malloc(length * sizeof(unichar));
    [string getCharacters:chars range:NSMakeRange(0, length)];
    NSMutableString *out = [NSMutableString stringWithCapacity:length + 16];
    NSUInteger runStart = 0;
    for (NSUInteger i = 0; i < length; i++) {
        NSString *entity = nil;
        switch (chars[i]) {
            case '&': entity = @"&amp;"; break;
            case '<': entity = @"&lt;"; break;
            case '>': entity = @"&gt;"; break;
            case '"': entity = @"&quot;"; break;
            case '\'': entity = @"&#39;"; break;
            default: continue;
        }
        if (i > runStart) {
            [out appendString:[string substringWithRange:NSMakeRange(runStart, i - runStart)]];
        }
        [out appendString:entity];
        runStart = i + 1;
    }
    if (runStart < length) {
        [out appendString:[string substringFromIndex:runStart]];
    }
    if (chars != stackBuffer) free(chars);
    return out;
}

@implementation KamoNode {
    NSMutableArray<KamoNode *> *_children;
    NSMutableArray<NSString *> *_attributeNames;
    NSMutableDictionary<NSString *, id> *_attributeValues;   // NSString, or NSNull for boolean
}

- (instancetype)initWithKind:(KamoNodeKind)kind tagName:(NSString *)tagName text:(NSString *)text {
    if ((self = [super init])) {
        _kind = kind;
        _tagName = [tagName copy];
        _text = [text copy];
        _voidElement = tagName != nil && [KamoVoidElements() containsObject:tagName];
    }
    return self;
}

+ (instancetype)elementWithTagName:(NSString *)tagName {
    if (![tagName isKindOfClass:[NSString class]] || !KamoIsValidName(tagName, NO)) {
        [NSException raise:NSInvalidArgumentException format:@"KamoHTML: invalid tag name '%@'", tagName];
    }
    // SVG tags such as linearGradient are case-sensitive; HTML tags are given in lowercase anyway.
    return [[self alloc] initWithKind:KamoNodeKindElement tagName:tagName text:nil];
}

+ (instancetype)textNode:(NSString *)text {
    return [[self alloc] initWithKind:KamoNodeKindText tagName:nil text:text ?: @""];
}

+ (instancetype)rawNode:(NSString *)html {
    return [[self alloc] initWithKind:KamoNodeKindRaw tagName:nil text:html ?: @""];
}

+ (instancetype)fragment {
    return [[self alloc] initWithKind:KamoNodeKindFragment tagName:nil text:nil];
}

- (NSArray<KamoNode *> *)children {
    return _children ? [_children copy] : @[];
}

- (NSArray<NSString *> *)attributeNames {
    return _attributeNames ? [_attributeNames copy] : @[];
}

- (void)appendChild:(KamoNode *)child {
    if (_kind == KamoNodeKindText || _kind == KamoNodeKindRaw) {
        [NSException raise:NSInternalInconsistencyException format:@"KamoHTML: text and raw nodes have no children"];
    }
    if (_voidElement) {
        [NSException raise:NSInternalInconsistencyException format:@"KamoHTML: <%@> is a void element and cannot have children", _tagName];
    }
    if (!child) return;
    if (!_children) _children = [NSMutableArray array];
    [_children addObject:child];
}

#pragma mark Attributes

- (void)requireElement {
    if (_kind != KamoNodeKindElement) {
        [NSException raise:NSInternalInconsistencyException format:@"KamoHTML: only elements have attributes"];
    }
}

- (void)setAttribute:(NSString *)name value:(id)value {
    [self requireElement];
    if (![name isKindOfClass:[NSString class]] || !KamoIsValidName(name, YES)) {
        [NSException raise:NSInvalidArgumentException format:@"KamoHTML: invalid attribute name '%@'", name];
    }
    id stored = nil;
    if (value == nil) {
        stored = nil;
    } else if ([value isKindOfClass:[NSString class]]) {
        stored = [value copy];
    } else if (value == [NSNull null]) {
        stored = value;
    } else if (KamoIsBooleanNumber(value)) {
        stored = [value boolValue] ? [NSNull null] : nil;
    } else if ([value isKindOfClass:[NSNumber class]]) {
        stored = [value stringValue];
    } else if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *parts = [NSMutableArray array];
        for (id item in value) [parts addObject:[item description]];
        stored = [parts componentsJoinedByString:@" "];
    } else {
        stored = [value description];
    }

    if (!stored) {
        if (_attributeValues[name]) {
            [_attributeValues removeObjectForKey:name];
            [_attributeNames removeObject:name];
        }
        return;
    }
    if (!_attributeValues) {
        _attributeValues = [NSMutableDictionary dictionary];
        _attributeNames = [NSMutableArray array];
    }
    if (!_attributeValues[name]) [_attributeNames addObject:name];
    _attributeValues[name] = stored;
}

- (void)setAttributes:(NSDictionary<NSString *, id> *)attributes {
    NSArray *keys = [attributes.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in keys) {
        id value = attributes[key];
        if ([key isEqualToString:@"class"] && [value isKindOfClass:[NSString class]]) {
            [self addClasses:value];
        } else {
            [self setAttribute:key value:value];
        }
    }
}

- (id)attribute:(NSString *)name {
    id value = _attributeValues[name];
    return value == [NSNull null] ? @YES : value;
}

- (void)addClasses:(NSString *)classes {
    [self requireElement];
    if (classes.length == 0) return;
    NSString *existing = _attributeValues[@"class"];
    NSMutableArray<NSString *> *tokens = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    for (NSString *list in @[[existing isKindOfClass:[NSString class]] ? existing : @"", classes]) {
        for (NSString *token in [list componentsSeparatedByCharactersInSet:whitespace]) {
            if (token.length == 0 || [seen containsObject:token]) continue;
            [seen addObject:token];
            [tokens addObject:token];
        }
    }
    if (tokens.count == 0) return;
    [self setAttribute:@"class" value:[tokens componentsJoinedByString:@" "]];
}

#pragma mark Rendering

- (void)appendOpenTagTo:(NSMutableString *)out {
    [out appendString:@"<"];
    [out appendString:_tagName];
    for (NSString *name in _attributeNames) {
        id value = _attributeValues[name];
        [out appendString:@" "];
        [out appendString:name];
        if (value != [NSNull null]) {
            [out appendString:@"=\""];
            [out appendString:KamoHTMLEscape(value)];
            [out appendString:@"\""];
        }
    }
    [out appendString:@">"];
}

- (void)renderHTMLInto:(NSMutableString *)out {
    switch (_kind) {
        case KamoNodeKindText:
            [out appendString:KamoHTMLEscape(_text)];
            break;
        case KamoNodeKindRaw:
            [out appendString:_text];
            break;
        case KamoNodeKindFragment:
            for (KamoNode *child in _children) [child renderHTMLInto:out];
            break;
        case KamoNodeKindElement:
            [self appendOpenTagTo:out];
            if (_voidElement) break;
            for (KamoNode *child in _children) [child renderHTMLInto:out];
            [out appendString:@"</"];
            [out appendString:_tagName];
            [out appendString:@">"];
            break;
    }
}

- (NSString *)renderHTML {
    NSMutableString *out = [NSMutableString stringWithCapacity:256];
    [self renderHTMLInto:out];
    return out;
}

static void KamoIndent(NSMutableString *out, NSUInteger depth) {
    for (NSUInteger i = 0; i < depth; i++) [out appendString:@"  "];
}

- (BOOL)hasOnlyInlineContent {
    for (KamoNode *child in _children) {
        if (child.kind == KamoNodeKindElement || child.kind == KamoNodeKindFragment) return NO;
    }
    return YES;
}

- (void)renderPrettyInto:(NSMutableString *)out depth:(NSUInteger)depth {
    switch (_kind) {
        case KamoNodeKindText:
        case KamoNodeKindRaw: {
            NSString *trimmed = [_kind == KamoNodeKindText ? KamoHTMLEscape(_text) : _text
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (trimmed.length == 0) return;
            KamoIndent(out, depth);
            [out appendString:trimmed];
            [out appendString:@"\n"];
            return;
        }
        case KamoNodeKindFragment:
            for (KamoNode *child in _children) [child renderPrettyInto:out depth:depth];
            return;
        case KamoNodeKindElement:
            break;
    }
    KamoIndent(out, depth);
    if (_voidElement) {
        [self appendOpenTagTo:out];
        [out appendString:@"\n"];
        return;
    }
    if ([self hasOnlyInlineContent] || [KamoVerbatimElements() containsObject:_tagName]) {
        [self renderHTMLInto:out];
        [out appendString:@"\n"];
        return;
    }
    [self appendOpenTagTo:out];
    [out appendString:@"\n"];
    for (KamoNode *child in _children) [child renderPrettyInto:out depth:depth + 1];
    KamoIndent(out, depth);
    [out appendFormat:@"</%@>\n", _tagName];
}

- (NSString *)renderPrettyHTML {
    NSMutableString *out = [NSMutableString string];
    [self renderPrettyInto:out depth:0];
    return out;
}

- (NSString *)description {
    return [self renderHTML];
}

@end

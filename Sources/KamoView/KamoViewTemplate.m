#import "KamoViewInternal.h"

static const NSUInteger KVMaxDepth = 64;

#pragma mark - Render state

@implementation KVRenderState

- (instancetype)initWithEngine:(KamoViewEngine *)engine data:(NSDictionary *)data {
    if ((self = [super init])) {
        _engine = engine;
        _helpers = engine.helpersSnapshot;
        _globals = engine.globals;
        NSMutableDictionary *top = data ? [data mutableCopy] : [NSMutableDictionary dictionary];
        _frames = [NSMutableArray arrayWithObject:top];
        _sections = [NSMutableDictionary dictionary];
        _file = @"<inline>";
        _templateName = @"<inline>";
    }
    return self;
}

- (id)lookup:(NSString *)name {
    for (NSInteger i = (NSInteger)_frames.count - 1; i >= 0; i--) {
        id value = _frames[(NSUInteger)i][name];
        if (value) return KVUnwrap(value);
    }
    return KVUnwrap(_globals[name]);
}

- (void)assign:(id)value to:(NSString *)name {
    for (NSInteger i = (NSInteger)_frames.count - 1; i >= 0; i--) {
        NSMutableDictionary *frame = _frames[(NSUInteger)i];
        if (frame[name]) {
            frame[name] = KVWrap(value);
            return;
        }
    }
    _frames.lastObject[name] = KVWrap(value);
}

- (NSString *)formatDate:(NSDate *)date format:(NSString *)format {
    KamoViewEngine *engine = _engine;
    return engine ? [engine formatDate:date format:format] : date.description;
}

@end

@implementation KamoViewHelperContext {
    KVRenderState *_state;
}

- (instancetype)initWithState:(KVRenderState *)state {
    if ((self = [super init])) {
        _state = state;
    }
    return self;
}

// NS_UNAVAILABLE is a no-op on GNUstep, which then expects a definition.
- (instancetype)init {
    [self doesNotRecognizeSelector:_cmd];
    return nil;
}

- (KamoViewEngine *)engine {
    return _state.engine;
}

- (NSString *)templateName {
    return _state.templateName;
}

- (id)valueForVariable:(NSString *)name {
    return [_state lookup:name];
}

@end

#pragma mark - Shared lookups

static NSArray<NSString *> *KVMessagesFrom(id value) {
    value = KVUnwrap(value);
    if (!value) return nil;
    if ([value isKindOfClass:[NSString class]]) return [value length] ? @[value] : nil;
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *messages = [NSMutableArray array];
        for (id item in value) {
            if (KVUnwrap(item)) [messages addObject:KVStringify(item, nil)];
        }
        return messages.count ? messages : nil;
    }
    return @[KVStringify(value, nil)];
}

NSArray<NSString *> *KVValidationMessages(KVRenderState *state, NSString *field) {
    NSArray *fromFlash = KVMessagesFrom(KVIndex(KVMember([state lookup:@"flash"], @"errors"), field));
    if (fromFlash) return fromFlash;
    return KVMessagesFrom(KVIndex([state lookup:@"errors"], field)) ?: @[];
}

id KVOldInput(KVRenderState *state, NSString *field) {
    id flashOld = KVMember([state lookup:@"flash"], @"old");
    id value = KVPath(flashOld, field);
    if (value) return value;
    return KVPath([state lookup:@"old"], field);
}

#pragma mark - Nodes

@interface KVNode : NSObject
@property (nonatomic) NSUInteger line;
- (void)render:(KVRenderState *)state into:(NSMutableString *)output;
@end

@implementation KVNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
}
@end

static void KVRenderNodes(NSArray<KVNode *> *nodes, KVRenderState *state, NSMutableString *output) {
    for (KVNode *node in nodes) [node render:state into:output];
}

static NSString *KVRenderNodesToString(NSArray<KVNode *> *nodes, KVRenderState *state) {
    NSMutableString *output = [NSMutableString string];
    KVRenderNodes(nodes, state, output);
    return output;
}

/// Evaluates an expression; foreign exceptions become render errors at its line.
static id KVEval(KVExpr *expr, KVRenderState *state) {
    @try {
        return [expr evaluate:state];
    } @catch (KVException *e) {
        @throw e; // not a bare @throw: at -O2 on GNUstep it over-releases e
    } @catch (NSException *e) {
        KVRaise(KamoViewErrorRender, state.file, expr.line, @"%@: %@", e.name, e.reason);
    }
}

static NSString *KVEvalName(KVExpr *expr, KVRenderState *state, NSString *tag) {
    id value = KVEval(expr, state);
    if (![value isKindOfClass:[NSString class]] || [value length] == 0) {
        KVRaise(KamoViewErrorRender, state.file, expr.line, @"@%@ expects a view name, got %@",
                tag, KVTypeName(value));
    }
    return value;
}

/// Renders `template` as a nested view (include, component, layout), keeping
/// the error trace and the current file straight.
static void KVRenderNested(KVTemplate *template, BOOL withLayout, NSUInteger line,
                           KVRenderState *state, NSMutableString *output) {
    if (state.depth >= KVMaxDepth) {
        KVRaise(KamoViewErrorRender, state.file, line,
                @"views nested more than %lu levels deep (recursive include?)", (unsigned long)KVMaxDepth);
    }
    NSString *file = state.file, *name = state.templateName;
    state.depth++;
    state.file = template.file;
    state.templateName = template.name;
    @try {
        if (withLayout) {
            [template renderInto:output state:state];
        } else {
            [template renderBodyInto:output state:state];
        }
    } @catch (KVException *e) {
        [e.trace addObject:[NSString stringWithFormat:@"in %@:%lu", file, (unsigned long)line]];
        @throw e; // not a bare @throw: at -O2 on GNUstep it over-releases e
    } @finally {
        state.depth--;
        state.file = file;
        state.templateName = name;
    }
}

@interface KVTextNode : KVNode
@property (nonatomic, copy) NSString *text;
@end

@implementation KVTextNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    [output appendString:_text];
}
@end

@interface KVOutputNode : KVNode
@property (nonatomic, strong) KVExpr *expr;
@property (nonatomic) BOOL raw;
@end

@implementation KVOutputNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    id value = KVEval(_expr, state);
    if (_raw || KamoConformsToProtocol(value, @protocol(KamoRenderable))) {
        [output appendString:KVStringify(value, state)];
    } else {
        [output appendString:KVEscapeHTML(KVStringify(value, state))];
    }
}
@end

@interface KVIfNode : KVNode
@property (nonatomic, strong) NSMutableArray<KVExpr *> *conditions;
@property (nonatomic, strong) NSMutableArray<NSMutableArray<KVNode *> *> *branches;
@property (nonatomic, strong, nullable) NSMutableArray<KVNode *> *elseBranch;
@property (nonatomic) BOOL negateFirst;
@end

@implementation KVIfNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    for (NSUInteger i = 0; i < _conditions.count; i++) {
        BOOL truthy = KVTruthy(KVEval(_conditions[i], state));
        if (i == 0 && _negateFirst) truthy = !truthy;
        if (truthy) {
            KVRenderNodes(_branches[i], state, output);
            return;
        }
    }
    if (_elseBranch) KVRenderNodes(_elseBranch, state, output);
}
@end

@interface KVEachNode : KVNode
@property (nonatomic, copy) NSString *itemName;
@property (nonatomic, copy, nullable) NSString *keyName;
@property (nonatomic, strong) KVExpr *collection;
@property (nonatomic, strong) NSMutableArray<KVNode *> *body;
@property (nonatomic, strong, nullable) NSMutableArray<KVNode *> *elseBranch;
@end

@implementation KVEachNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    id collection = KVEval(_collection, state);
    NSArray *items, *keys;
    if (!KVIterate(collection, &items, &keys)) {
        KVRaise(KamoViewErrorRender, state.file, _collection.line, @"@each cannot iterate over %@",
                KVTypeName(collection));
    }
    if (items.count == 0) {
        if (_elseBranch) KVRenderNodes(_elseBranch, state, output);
        return;
    }
    id parentLoop = [state lookup:@"$loop"];
    NSMutableDictionary *frame = [NSMutableDictionary dictionary];
    [state.frames addObject:frame];
    @try {
        NSUInteger count = items.count;
        for (NSUInteger i = 0; i < count; i++) {
            frame[_itemName] = items[i];
            if (_keyName) frame[_keyName] = keys[i];
            frame[@"$loop"] = @{
                @"index": @(i),
                @"first": KVBool(i == 0),
                @"last": KVBool(i == count - 1),
                @"length": @(count),
                @"total": @(count),
                @"isOdd": KVBool(i % 2 == 0),
                @"isEven": KVBool(i % 2 == 1),
                @"parent": KVWrap(parentLoop),
            };
            KVRenderNodes(_body, state, output);
        }
    } @finally {
        [state.frames removeLastObject];
    }
}
@end

@interface KVSetNode : KVNode
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) KVExpr *value;
@end

@implementation KVSetNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    [state assign:KVEval(_value, state) to:_name];
}
@end

@interface KVIncludeNode : KVNode
@property (nonatomic, strong) KVExpr *name;
@property (nonatomic, strong, nullable) KVExpr *data;
@end

@implementation KVIncludeNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    NSString *name = KVEvalName(_name, state, @"include");
    NSDictionary *data = nil;
    if (_data) {
        id value = KVEval(_data, state);
        if (KVUnwrap(value) && ![value isKindOfClass:[NSDictionary class]]) {
            KVRaise(KamoViewErrorRender, state.file, _data.line, @"@include data must be a dictionary, got %@",
                    KVTypeName(value));
        }
        data = KVUnwrap(value);
    }
    KamoViewEngine *engine = state.engine;
    KVTemplate *template = [engine templateNamed:name file:state.file line:self.line];
    if (data) [state.frames addObject:[data mutableCopy]];
    @try {
        KVRenderNested(template, NO, self.line, state, output);
    } @finally {
        if (data) [state.frames removeLastObject];
    }
}
@end

@interface KVSectionNode : KVNode
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) NSMutableArray<KVNode *> *body;
@end

@implementation KVSectionNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    NSString *provided = state.sections[_name];
    if (provided) {
        [output appendString:provided];
    } else {
        KVRenderNodes(_body, state, output);
    }
}
@end

@interface KVYieldNode : KVNode
@property (nonatomic, strong) KVExpr *name;
@property (nonatomic, strong, nullable) KVExpr *fallback;
@end

@implementation KVYieldNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    id name = KVEval(_name, state);
    NSString *content = [name isKindOfClass:[NSString class]] ? state.sections[name] : nil;
    if (content) {
        [output appendString:content];
    } else if (_fallback) {
        id value = KVEval(_fallback, state);
        NSString *text = KVStringify(value, state);
        [output appendString:KamoConformsToProtocol(value, @protocol(KamoRenderable)) ? text : KVEscapeHTML(text)];
    }
}
@end

@interface KVComponentNode : KVNode
@property (nonatomic, strong) KVExpr *name;
@property (nonatomic, strong, nullable) KVExpr *props;
@property (nonatomic, strong) NSMutableArray<KVNode *> *body;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<KVNode *> *> *slots;
@end

@implementation KVComponentNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    NSString *name = KVEvalName(_name, state, @"component");
    NSDictionary *props = @{};
    if (_props) {
        id value = KVEval(_props, state);
        if (KVUnwrap(value) && ![value isKindOfClass:[NSDictionary class]]) {
            KVRaise(KamoViewErrorRender, state.file, _props.line, @"@component props must be a dictionary, got %@",
                    KVTypeName(value));
        }
        if (KVUnwrap(value)) props = value;
    }

    // Slots render in the caller's scope, before switching to the component's.
    KamoViewSafeString *mainSlot = [KamoViewSafeString stringWithString:KVRenderNodesToString(_body, state)];
    NSMutableDictionary *slots = [NSMutableDictionary dictionaryWithObject:mainSlot forKey:@"main"];
    for (NSString *slotName in _slots) {
        slots[slotName] = [KamoViewSafeString stringWithString:KVRenderNodesToString(_slots[slotName], state)];
    }

    KamoViewEngine *engine = state.engine;
    KVTemplate *template = [engine templateNamed:name file:state.file line:self.line];

    NSMutableDictionary *frame = [props mutableCopy];
    frame[@"$props"] = props;
    frame[@"$slot"] = mainSlot;
    frame[@"$slots"] = slots;

    NSMutableArray *frames = state.frames;
    NSMutableDictionary *sections = state.sections;
    state.frames = [NSMutableArray arrayWithObject:frame];
    state.sections = [NSMutableDictionary dictionary];
    @try {
        KVRenderNested(template, NO, self.line, state, output);
    } @finally {
        state.frames = frames;
        state.sections = sections;
    }
}
@end

typedef NS_ENUM(NSInteger, KVMessageKind) {
    KVMessageError,
    KVMessageFlash,
};

@interface KVMessageNode : KVNode
@property (nonatomic) KVMessageKind kind;
@property (nonatomic, strong) KVExpr *key;
@property (nonatomic, strong) NSMutableArray<KVNode *> *body;
@property (nonatomic, strong, nullable) NSMutableArray<KVNode *> *elseBranch;
@end

@implementation KVMessageNode
- (void)render:(KVRenderState *)state into:(NSMutableString *)output {
    NSString *key = KVStringify(KVEval(_key, state), nil);
    NSMutableDictionary *frame = nil;
    if (_kind == KVMessageError) {
        NSArray *messages = KVValidationMessages(state, key);
        if (messages.count) frame = [@{@"$message": messages[0], @"$messages": messages} mutableCopy];
    } else {
        id value = KVPath([state lookup:@"flash"], key);
        if (KVTruthy(value)) frame = [@{@"$message": value} mutableCopy];
    }
    if (!frame) {
        if (_elseBranch) KVRenderNodes(_elseBranch, state, output);
        return;
    }
    [state.frames addObject:frame];
    @try {
        KVRenderNodes(_body, state, output);
    } @finally {
        [state.frames removeLastObject];
    }
}
@end

#pragma mark - Lexer

typedef NS_ENUM(NSInteger, KVPieceType) {
    KVPieceText,
    KVPieceOutput,
    KVPieceRawOutput,
    KVPieceTag,
};

@interface KVPiece : NSObject
@property (nonatomic) KVPieceType type;
@property (nonatomic, copy) NSString *text;        // text, expression source or tag arguments
@property (nonatomic, copy, nullable) NSString *tag;
@property (nonatomic) BOOL hasArguments;
@property (nonatomic) BOOL selfClosing;
@property (nonatomic) NSUInteger line;             // line of the piece
@property (nonatomic) NSUInteger textLine;         // line where `text` starts
@end

@implementation KVPiece
@end

/// Tag name -> @YES if it takes arguments.
static NSDictionary<NSString *, NSNumber *> *KVKnownTags(void) {
    static NSDictionary *tags;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tags = @{
            @"if": @YES, @"elseif": @YES, @"unless": @YES, @"each": @YES, @"set": @YES,
            @"include": @YES, @"layout": @YES, @"section": @YES, @"yield": @YES,
            @"component": @YES, @"slot": @YES, @"error": @YES, @"flashMessage": @YES,
            @"else": @NO, @"end": @NO, @"endif": @NO, @"endunless": @NO, @"endeach": @NO,
            @"endsection": @NO, @"endcomponent": @NO, @"endslot": @NO, @"enderror": @NO,
            @"endflashMessage": @NO,
        };
    });
    return tags;
}

static BOOL KVTemplateIdentStart(unichar c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

static BOOL KVTemplateWordChar(unichar c) {
    return KVTemplateIdentStart(c) || (c >= '0' && c <= '9');
}

@interface KVLexer : NSObject
- (instancetype)initWithSource:(NSString *)source file:(NSString *)file;
- (NSArray<KVPiece *> *)lex;
@end

@implementation KVLexer {
    NSString *_source;
    NSString *_file;
    unichar *_buf;
    NSUInteger _n;
    NSMutableArray<NSNumber *> *_lineStarts;
    NSMutableArray<KVPiece *> *_pieces;
    NSUInteger _textStart;
}

- (instancetype)initWithSource:(NSString *)source file:(NSString *)file {
    if ((self = [super init])) {
        _source = [source copy];
        _file = [file copy];
        _n = source.length;
        _buf = malloc(sizeof(unichar) * (_n + 1));
        [source getCharacters:_buf range:NSMakeRange(0, _n)];
        _buf[_n] = 0;
        _lineStarts = [NSMutableArray arrayWithObject:@0];
        for (NSUInteger i = 0; i < _n; i++) {
            if (_buf[i] == '\n') [_lineStarts addObject:@(i + 1)];
        }
        _pieces = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    free(_buf);
}

- (NSUInteger)lineAt:(NSUInteger)offset {
    NSUInteger lo = 0, hi = _lineStarts.count;
    while (hi - lo > 1) {
        NSUInteger mid = (lo + hi) / 2;
        if (_lineStarts[mid].unsignedIntegerValue <= offset) lo = mid; else hi = mid;
    }
    return lo + 1;
}

- (BOOL)matches:(const char *)literal at:(NSUInteger)i {
    for (NSUInteger k = 0; literal[k]; k++) {
        if (i + k >= _n || _buf[i + k] != (unichar)literal[k]) return NO;
    }
    return YES;
}

/// Finds `closer` at bracket depth 0, skipping quoted strings. NSNotFound if absent.
- (NSUInteger)findCloser:(const char *)closer from:(NSUInteger)start {
    NSInteger depth = 0;
    unichar quote = 0;
    for (NSUInteger k = start; k < _n; k++) {
        unichar c = _buf[k];
        if (quote) {
            if (c == '\\') k++;
            else if (c == quote) quote = 0;
            continue;
        }
        if (depth == 0 && [self matches:closer at:k]) return k;
        if (c == '\'' || c == '"' || c == '`') quote = c;
        else if (c == '(' || c == '[' || c == '{') depth++;
        else if ((c == ')' || c == ']' || c == '}') && depth > 0) depth--;
    }
    return NSNotFound;
}

/// Index of the ')' matching the '(' at `open`, or NSNotFound.
- (NSUInteger)findClosingParen:(NSUInteger)open {
    NSInteger depth = 0;
    unichar quote = 0;
    for (NSUInteger k = open; k < _n; k++) {
        unichar c = _buf[k];
        if (quote) {
            if (c == '\\') k++;
            else if (c == quote) quote = 0;
            continue;
        }
        if (c == '\'' || c == '"' || c == '`') quote = c;
        else if (c == '(' || c == '[' || c == '{') depth++;
        else if (c == ')' || c == ']' || c == '}') {
            if (--depth == 0) return c == ')' ? k : NSNotFound;
        }
    }
    return NSNotFound;
}

- (NSString *)substringFrom:(NSUInteger)start to:(NSUInteger)end {
    return [_source substringWithRange:NSMakeRange(start, end - start)];
}

- (void)flushTextTo:(NSUInteger)end {
    if (end > _textStart) {
        KVPiece *piece = [KVPiece new];
        piece.type = KVPieceText;
        piece.text = [self substringFrom:_textStart to:end];
        piece.line = [self lineAt:_textStart];
        [_pieces addObject:piece];
    }
}

/// Emits a tag or comment spanning [start, end). When it is alone on its line,
/// the whole line (indentation and newline included) is dropped. Returns the
/// position to continue from.
- (NSUInteger)emitStandalonePiece:(nullable KVPiece *)piece start:(NSUInteger)start end:(NSUInteger)end {
    NSUInteger lineStart = start;
    while (lineStart > 0 && (_buf[lineStart - 1] == ' ' || _buf[lineStart - 1] == '\t')) lineStart--;
    BOOL alone = (lineStart == 0 || _buf[lineStart - 1] == '\n') && lineStart >= _textStart;

    NSUInteger lineEnd = end;
    while (lineEnd < _n && (_buf[lineEnd] == ' ' || _buf[lineEnd] == '\t' || _buf[lineEnd] == '\r')) lineEnd++;
    alone = alone && (lineEnd == _n || _buf[lineEnd] == '\n');

    [self flushTextTo:alone ? lineStart : start];
    if (piece) [_pieces addObject:piece];
    NSUInteger next = alone ? MIN(lineEnd + 1, _n) : end;
    _textStart = next;
    return next;
}

- (NSArray<KVPiece *> *)lex {
    NSUInteger i = 0;
    _textStart = 0;
    while (i < _n) {
        unichar c = _buf[i];

        if (c == '{' && [self matches:"{{" at:i]) {
            if ([self matches:"{{--" at:i]) {
                NSUInteger close = NSNotFound;
                for (NSUInteger k = i + 4; k < _n; k++) {
                    if ([self matches:"--}}" at:k]) { close = k; break; }
                }
                if (close == NSNotFound) {
                    KVRaise(KamoViewErrorSyntax, _file, [self lineAt:i], @"unterminated comment, missing --}}");
                }
                i = [self emitStandalonePiece:nil start:i end:close + 4];
                continue;
            }
            BOOL raw = [self matches:"{{{" at:i];
            NSUInteger exprStart = i + (raw ? 3 : 2);
            NSUInteger close = [self findCloser:(raw ? "}}}" : "}}") from:exprStart];
            if (close == NSNotFound) {
                KVRaise(KamoViewErrorSyntax, _file, [self lineAt:i], @"unterminated %s, missing %s",
                        raw ? "{{{" : "{{", raw ? "}}}" : "}}");
            }
            [self flushTextTo:i];
            KVPiece *piece = [KVPiece new];
            piece.type = raw ? KVPieceRawOutput : KVPieceOutput;
            piece.text = [self substringFrom:exprStart to:close];
            piece.line = [self lineAt:i];
            piece.textLine = [self lineAt:exprStart];
            [_pieces addObject:piece];
            i = close + (raw ? 3 : 2);
            _textStart = i;
            continue;
        }

        if (c == '@') {
            // @@tag -> "@tag" printed literally.
            if (i + 2 < _n && _buf[i + 1] == '@' && KVTemplateIdentStart(_buf[i + 2])) {
                [self flushTextTo:i];
                _textStart = i + 1;
                i += 2;
                while (i < _n && KVTemplateWordChar(_buf[i])) i++;
                continue;
            }
            // @{{ ... }} -> "{{ ... }}" printed literally.
            if ([self matches:"@{{" at:i]) {
                BOOL raw = [self matches:"@{{{" at:i];
                NSUInteger close = [self findCloser:(raw ? "}}}" : "}}") from:i + (raw ? 4 : 3)];
                [self flushTextTo:i];
                _textStart = i + 1;
                i = close == NSNotFound ? i + 3 : close + (raw ? 3 : 2);
                continue;
            }
            BOOL selfClosing = i + 1 < _n && _buf[i + 1] == '!';
            NSUInteger nameStart = i + (selfClosing ? 2 : 1);
            NSUInteger nameEnd = nameStart;
            while (nameEnd < _n && KVTemplateWordChar(_buf[nameEnd])) nameEnd++;
            NSString *name = nameEnd > nameStart ? [self substringFrom:nameStart to:nameEnd] : nil;
            NSNumber *takesArguments = name ? KVKnownTags()[name] : nil;
            // Glued to a word and followed by ".x" or "-x", it is an email
            // address or a domain ("bob@else.org"), not a tag. Glued tags
            // stay tags otherwise: @section('title')Posts@end.
            if (takesArguments && i > 0 && KVTemplateWordChar(_buf[i - 1]) && nameEnd + 1 < _n
                && (_buf[nameEnd] == '.' || _buf[nameEnd] == '-') && KVTemplateWordChar(_buf[nameEnd + 1])) {
                i = nameEnd;
                continue;
            }
            if (takesArguments && (nameEnd >= _n || !KVTemplateWordChar(_buf[nameEnd]))) {
                NSUInteger k = nameEnd;
                while (k < _n && (_buf[k] == ' ' || _buf[k] == '\t')) k++;
                BOOL hasParen = k < _n && _buf[k] == '(';
                if (takesArguments.boolValue && !hasParen) {
                    // "@section of the page": not a tag.
                    i = nameEnd;
                    continue;
                }
                KVPiece *piece = [KVPiece new];
                piece.type = KVPieceTag;
                piece.tag = name;
                piece.selfClosing = selfClosing;
                piece.line = [self lineAt:i];
                NSUInteger end = nameEnd;
                if (takesArguments.boolValue) {
                    NSUInteger close = [self findClosingParen:k];
                    if (close == NSNotFound) {
                        KVRaise(KamoViewErrorSyntax, _file, piece.line, @"unclosed '(' after @%@", name);
                    }
                    piece.hasArguments = YES;
                    piece.text = [self substringFrom:k + 1 to:close];
                    piece.textLine = [self lineAt:k + 1];
                    end = close + 1;
                }
                i = [self emitStandalonePiece:piece start:i end:end];
                continue;
            }
        }
        i++;
    }
    [self flushTextTo:_n];
    return _pieces;
}

@end

#pragma mark - Parser

@interface KVBlock : NSObject
@property (nonatomic, copy) NSString *tag;
@property (nonatomic, strong) KVNode *node;
@property (nonatomic, strong) NSMutableArray<KVNode *> *children;
@property (nonatomic, copy, nullable) NSString *slotName;
@property (nonatomic) BOOL inElse;
@property (nonatomic) NSUInteger line;
@end

@implementation KVBlock
@end

@interface KVTemplate ()
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *file;
@property (nonatomic, copy) NSArray<KVNode *> *nodes;
@property (nonatomic, strong, nullable) KVExpr *layout;
@property (nonatomic) NSUInteger layoutLine;
@end

@implementation KVTemplate {
    NSMutableArray<KVBlock *> *_stack;
    NSMutableArray<KVNode *> *_root;
}

+ (instancetype)compileSource:(NSString *)source name:(NSString *)name file:(NSString *)file {
    KVTemplate *template = [KVTemplate new];
    template.name = name;
    template.file = file;
    [template compile:source];
    return template;
}

- (NSMutableArray<KVNode *> *)current {
    return _stack.count ? _stack.lastObject.children : _root;
}

- (KVExpr *)expression:(KVPiece *)piece {
    return [[[KVExprParser alloc] initWithSource:piece.text file:_file line:piece.textLine] parseSingle];
}

- (NSArray<KVExpr *> *)arguments:(KVPiece *)piece min:(NSUInteger)min max:(NSUInteger)max usage:(NSString *)usage {
    NSArray *list = [[[KVExprParser alloc] initWithSource:piece.text file:_file line:piece.textLine] parseList];
    if (list.count < min || list.count > max) {
        KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@%@ expects %@", piece.tag, usage);
    }
    return list;
}

- (NSString *)literalName:(KVPiece *)piece usage:(NSString *)usage {
    NSArray *list = [self arguments:piece min:1 max:1 usage:usage];
    KVLiteralExpr *literal = [list[0] isKindOfClass:[KVLiteralExpr class]] ? list[0] : nil;
    if (![literal.value isKindOfClass:[NSString class]] || [literal.value length] == 0) {
        KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@%@ expects %@", piece.tag, usage);
    }
    return literal.value;
}

- (void)push:(KVNode *)node tag:(NSString *)tag children:(NSMutableArray *)children piece:(KVPiece *)piece {
    node.line = piece.line;
    [[self current] addObject:node];
    KVBlock *block = [KVBlock new];
    block.tag = tag;
    block.node = node;
    block.children = children;
    block.line = piece.line;
    [_stack addObject:block];
}

- (void)compile:(NSString *)source {
    _stack = [NSMutableArray array];
    _root = [NSMutableArray array];
    NSArray<KVPiece *> *pieces = [[[KVLexer alloc] initWithSource:source file:_file] lex];

    for (KVPiece *piece in pieces) {
        switch (piece.type) {
            case KVPieceText: {
                KVTextNode *node = [KVTextNode new];
                node.text = piece.text;
                node.line = piece.line;
                [[self current] addObject:node];
                break;
            }
            case KVPieceOutput:
            case KVPieceRawOutput: {
                KVOutputNode *node = [KVOutputNode new];
                node.expr = [self expression:piece];
                node.raw = piece.type == KVPieceRawOutput;
                node.line = piece.line;
                [[self current] addObject:node];
                break;
            }
            case KVPieceTag:
                [self compileTag:piece];
                break;
        }
    }
    if (_stack.count) {
        KVBlock *open = _stack.lastObject;
        KVRaise(KamoViewErrorSyntax, _file, open.line, @"@%@ is never closed (missing @end)", open.tag);
    }
    _nodes = [_root copy];
    _stack = nil;
    _root = nil;
}

- (void)compileTag:(KVPiece *)piece {
    NSString *tag = piece.tag;
    static NSSet *selfClosable;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ selfClosable = [NSSet setWithObjects:@"component", @"section", @"slot", nil]; });
    if (piece.selfClosing && ![selfClosable containsObject:tag]) {
        KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@!%@ is not allowed (only @!component, @!section, @!slot)", tag);
    }

    if ([tag isEqualToString:@"end"] || [tag hasPrefix:@"end"]) {
        if (_stack.count == 0) {
            KVRaise(KamoViewErrorSyntax, _file, piece.line, @"unexpected @%@: no open block", tag);
        }
        KVBlock *block = _stack.lastObject;
        NSString *expected = [tag substringFromIndex:3];
        if (expected.length && ![expected isEqualToString:block.tag]) {
            KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@%@ closes @%@ opened at line %lu",
                    tag, block.tag, (unsigned long)block.line);
        }
        [self close:block];
        return;
    }

    if ([tag isEqualToString:@"if"] || [tag isEqualToString:@"unless"]) {
        KVIfNode *node = [KVIfNode new];
        node.conditions = [NSMutableArray arrayWithObject:[self expression:piece]];
        node.branches = [NSMutableArray arrayWithObject:[NSMutableArray array]];
        node.negateFirst = [tag isEqualToString:@"unless"];
        [self push:node tag:tag children:node.branches[0] piece:piece];
    } else if ([tag isEqualToString:@"elseif"]) {
        KVBlock *block = _stack.lastObject;
        if (![block.node isKindOfClass:[KVIfNode class]] || block.inElse) {
            KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@elseif without a matching @if");
        }
        KVIfNode *node = (KVIfNode *)block.node;
        [node.conditions addObject:[self expression:piece]];
        NSMutableArray *branch = [NSMutableArray array];
        [node.branches addObject:branch];
        block.children = branch;
    } else if ([tag isEqualToString:@"else"]) {
        KVBlock *block = _stack.lastObject;
        NSMutableArray *branch = [NSMutableArray array];
        if (block.inElse) block = nil;
        if ([block.node isKindOfClass:[KVIfNode class]]) {
            ((KVIfNode *)block.node).elseBranch = branch;
        } else if ([block.node isKindOfClass:[KVEachNode class]]) {
            ((KVEachNode *)block.node).elseBranch = branch;
        } else if ([block.node isKindOfClass:[KVMessageNode class]]) {
            ((KVMessageNode *)block.node).elseBranch = branch;
        } else {
            KVRaise(KamoViewErrorSyntax, _file, piece.line,
                    @"@else must be inside @if, @unless, @each, @error or @flashMessage");
        }
        block.inElse = YES;
        block.children = branch;
    } else if ([tag isEqualToString:@"each"]) {
        KVEachNode *node = [KVEachNode new];
        NSString *item = nil, *key = nil;
        KVExprParser *parser = [[KVExprParser alloc] initWithSource:piece.text file:_file line:piece.textLine];
        node.collection = [parser parseEachHeaderItem:&item key:&key];
        node.itemName = item;
        node.keyName = key;
        node.body = [NSMutableArray array];
        [self push:node tag:tag children:node.body piece:piece];
    } else if ([tag isEqualToString:@"set"]) {
        NSArray *args = [self arguments:piece min:2 max:2 usage:@"a name and a value: @set('name', value)"];
        NSString *name = nil;
        if ([args[0] isKindOfClass:[KVLiteralExpr class]] && [[args[0] value] isKindOfClass:[NSString class]]) {
            name = [args[0] value];
        } else if ([args[0] isKindOfClass:[KVVariableExpr class]]) {
            name = [args[0] name];
        }
        if (name.length == 0) {
            KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@set expects a variable name as first argument");
        }
        KVSetNode *node = [KVSetNode new];
        node.name = name;
        node.value = args[1];
        node.line = piece.line;
        [[self current] addObject:node];
    } else if ([tag isEqualToString:@"include"]) {
        NSArray *args = [self arguments:piece min:1 max:2 usage:@"a view name and optional data: @include('partials/nav')"];
        KVIncludeNode *node = [KVIncludeNode new];
        node.name = args[0];
        node.data = args.count > 1 ? args[1] : nil;
        node.line = piece.line;
        [[self current] addObject:node];
    } else if ([tag isEqualToString:@"layout"]) {
        if (_stack.count) {
            KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@layout must be at the top level of the view");
        }
        if (_layout) {
            KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@layout is already set at line %lu",
                    (unsigned long)_layoutLine);
        }
        _layout = [self arguments:piece min:1 max:1 usage:@"a view name: @layout('layouts/main')"][0];
        _layoutLine = piece.line;
    } else if ([tag isEqualToString:@"section"]) {
        KVSectionNode *node = [KVSectionNode new];
        node.name = [self literalName:piece usage:@"a section name: @section('content')"];
        node.body = [NSMutableArray array];
        if (piece.selfClosing) {
            node.line = piece.line;
            [[self current] addObject:node];
        } else {
            [self push:node tag:tag children:node.body piece:piece];
        }
    } else if ([tag isEqualToString:@"yield"]) {
        NSArray *args = [self arguments:piece min:1 max:2 usage:@"a section name and an optional default: @yield('content')"];
        KVYieldNode *node = [KVYieldNode new];
        node.name = args[0];
        node.fallback = args.count > 1 ? args[1] : nil;
        node.line = piece.line;
        [[self current] addObject:node];
    } else if ([tag isEqualToString:@"component"]) {
        NSArray *args = [self arguments:piece min:1 max:2
                                  usage:@"a view name and optional props: @component('components/card', { title })"];
        KVComponentNode *node = [KVComponentNode new];
        node.name = args[0];
        node.props = args.count > 1 ? args[1] : nil;
        node.body = [NSMutableArray array];
        node.slots = [NSMutableDictionary dictionary];
        if (piece.selfClosing) {
            node.line = piece.line;
            [[self current] addObject:node];
        } else {
            [self push:node tag:tag children:node.body piece:piece];
        }
    } else if ([tag isEqualToString:@"slot"]) {
        KVBlock *parent = _stack.lastObject;
        if (![parent.node isKindOfClass:[KVComponentNode class]]) {
            KVRaise(KamoViewErrorSyntax, _file, piece.line, @"@slot must be directly inside a @component");
        }
        NSString *name = [self literalName:piece usage:@"a slot name: @slot('footer')"];
        KVComponentNode *component = (KVComponentNode *)parent.node;
        NSMutableArray *body = [NSMutableArray array];
        component.slots[name] = body;
        if (!piece.selfClosing) {
            KVBlock *block = [KVBlock new];
            block.tag = tag;
            block.children = body;
            block.slotName = name;
            block.line = piece.line;
            [_stack addObject:block];
        }
    } else if ([tag isEqualToString:@"error"] || [tag isEqualToString:@"flashMessage"]) {
        KVMessageNode *node = [KVMessageNode new];
        node.kind = [tag isEqualToString:@"error"] ? KVMessageError : KVMessageFlash;
        node.key = [self arguments:piece min:1 max:1 usage:@"a key: @error('email')"][0];
        node.body = [NSMutableArray array];
        [self push:node tag:tag children:node.body piece:piece];
    } else {
        KVRaise(KamoViewErrorSyntax, _file, piece.line, @"unknown tag @%@", tag);
    }
}

- (void)close:(KVBlock *)block {
    [_stack removeLastObject];
}

#pragma mark Rendering

- (void)renderBodyInto:(NSMutableString *)output state:(KVRenderState *)state {
    KVRenderNodes(_nodes, state, output);
}

- (void)renderInto:(NSMutableString *)output state:(KVRenderState *)state {
    if (!_layout) {
        [self renderBodyInto:output state:state];
        return;
    }
    // Child views win: a section already provided further down the chain is kept.
    for (KVNode *node in _nodes) {
        if ([node isKindOfClass:[KVSectionNode class]]) {
            KVSectionNode *section = (KVSectionNode *)node;
            if (!state.sections[section.name]) {
                state.sections[section.name] = KVRenderNodesToString(section.body, state);
            }
        } else if ([node isKindOfClass:[KVSetNode class]]) {
            [node render:state into:output];
        }
    }
    NSString *name = KVEvalName(_layout, state, @"layout");
    KamoViewEngine *engine = state.engine;
    KVTemplate *layout = [engine templateNamed:name file:_file line:_layoutLine];
    KVRenderNested(layout, YES, _layoutLine, state, output);
}

@end

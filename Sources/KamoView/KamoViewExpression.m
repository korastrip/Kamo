#import "KamoViewInternal.h"

#include <math.h>

#pragma mark - Tokens

typedef NS_ENUM(NSInteger, KVTokenType) {
    KVTokenEnd,
    KVTokenNumber,
    KVTokenString,
    KVTokenIdent,
    KVTokenPunct,
};

@interface KVToken : NSObject
@property (nonatomic) KVTokenType type;
@property (nonatomic, strong) id value;
@property (nonatomic) NSUInteger line;
@end

@implementation KVToken
@end

static BOOL KVIsIdentStart(unichar c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '$' || c > 0x7F;
}

static BOOL KVIsIdentPart(unichar c) {
    return KVIsIdentStart(c) || (c >= '0' && c <= '9');
}

#pragma mark - Expression nodes

@implementation KVExpr
- (id)evaluate:(KVRenderState *)state {
    return nil;
}
@end

@implementation KVLiteralExpr
- (id)evaluate:(KVRenderState *)state {
    return _value;
}
@end

@implementation KVVariableExpr
- (id)evaluate:(KVRenderState *)state {
    return [state lookup:_name];
}
@end

@interface KVMemberExpr : KVExpr
@property (nonatomic, strong) KVExpr *object;
@property (nonatomic, copy) NSString *name;
@end

@implementation KVMemberExpr
- (id)evaluate:(KVRenderState *)state {
    id object = [_object evaluate:state];
    @try {
        return KVUnwrap(KVMember(object, _name));
    } @catch (KVException *e) {
        @throw e; // not a bare @throw: at -O2 on GNUstep it over-releases e
    } @catch (NSException *e) {
        KVRaise(KamoViewErrorRender, state.file, self.line, @"reading '%@' on %@ raised %@: %@",
                _name, KVTypeName(object), e.name, e.reason);
    }
}
@end

@interface KVIndexExpr : KVExpr
@property (nonatomic, strong) KVExpr *object;
@property (nonatomic, strong) KVExpr *index;
@end

@implementation KVIndexExpr
- (id)evaluate:(KVRenderState *)state {
    id object = [_object evaluate:state];
    id index = [_index evaluate:state];
    @try {
        return KVUnwrap(KVIndex(object, index));
    } @catch (KVException *e) {
        @throw e; // not a bare @throw: at -O2 on GNUstep it over-releases e
    } @catch (NSException *e) {
        KVRaise(KamoViewErrorRender, state.file, self.line, @"reading [%@] on %@ raised %@: %@",
                KVStringify(index, nil), KVTypeName(object), e.name, e.reason);
    }
}
@end

@interface KVCallExpr : KVExpr
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSArray<KVExpr *> *arguments;
@end

@implementation KVCallExpr
- (id)evaluate:(KVRenderState *)state {
    KamoViewHelper helper = state.helpers[_name];
    if (!helper) {
        KVRaise(KamoViewErrorRender, state.file, self.line, @"unknown helper '%@'", _name);
    }
    NSMutableArray *values = [NSMutableArray arrayWithCapacity:_arguments.count];
    for (KVExpr *argument in _arguments) {
        [values addObject:KVWrap([argument evaluate:state])];
    }
    KamoViewHelperContext *context = [[KamoViewHelperContext alloc] initWithState:state];
    @try {
        return KVUnwrap(helper(values, context));
    } @catch (KVException *e) {
        @throw e; // not a bare @throw: at -O2 on GNUstep it over-releases e
    } @catch (NSException *e) {
        KVRaise(KamoViewErrorRender, state.file, self.line, @"helper '%@' failed: %@", _name, e.reason);
    }
}
@end

typedef NS_ENUM(NSInteger, KVOperator) {
    KVOpAdd, KVOpSub, KVOpMul, KVOpDiv, KVOpMod,
    KVOpEq, KVOpNe, KVOpStrictEq, KVOpStrictNe,
    KVOpLt, KVOpGt, KVOpLe, KVOpGe,
    KVOpAnd, KVOpOr, KVOpNullish,
    KVOpNot, KVOpNeg, KVOpPlus,
};

static NSString *KVOperatorSymbol(KVOperator op) {
    static NSString *const symbols[] = {
        @"+", @"-", @"*", @"/", @"%", @"==", @"!=", @"===", @"!==",
        @"<", @">", @"<=", @">=", @"&&", @"||", @"??", @"!", @"-", @"+",
    };
    return symbols[op];
}

@interface KVUnaryExpr : KVExpr
@property (nonatomic) KVOperator op;
@property (nonatomic, strong) KVExpr *operand;
@end

@interface KVBinaryExpr : KVExpr
@property (nonatomic) KVOperator op;
@property (nonatomic, strong) KVExpr *left;
@property (nonatomic, strong) KVExpr *right;
@end

@interface KVConditionalExpr : KVExpr
@property (nonatomic, strong) KVExpr *condition;
@property (nonatomic, strong) KVExpr *whenTrue;
@property (nonatomic, strong) KVExpr *whenFalse;
@end

@interface KVArrayExpr : KVExpr
@property (nonatomic, copy) NSArray<KVExpr *> *items;
@end

@interface KVDictionaryExpr : KVExpr
@property (nonatomic, copy) NSArray<NSString *> *keys;
@property (nonatomic, copy) NSArray<KVExpr *> *values;
@end

static NSNumber *KVRequireNumber(id value, KVOperator op, id left, id right, KVRenderState *state, NSUInteger line) {
    NSNumber *number = KVToNumber(value);
    if (!number) {
        KVRaise(KamoViewErrorRender, state.file, line, @"cannot apply '%@' to %@ and %@",
                KVOperatorSymbol(op), KVTypeName(left), KVTypeName(right));
    }
    return number;
}

static id KVArithmetic(KVOperator op, id a, id b, KVRenderState *state, NSUInteger line) {
    a = KVUnwrap(a);
    b = KVUnwrap(b);
    if (op == KVOpAdd) {
        BOOL aText = [a isKindOfClass:[NSString class]] || KamoConformsToProtocol(a, @protocol(KamoRenderable));
        BOOL bText = [b isKindOfClass:[NSString class]] || KamoConformsToProtocol(b, @protocol(KamoRenderable));
        if (aText || bText) {
            return [KVStringify(a, state) stringByAppendingString:KVStringify(b, state)];
        }
        if ([a isKindOfClass:[NSArray class]] && [b isKindOfClass:[NSArray class]]) {
            return [a arrayByAddingObjectsFromArray:b];
        }
    }
    NSNumber *x = KVRequireNumber(a, op, a, b, state, line);
    NSNumber *y = KVRequireNumber(b, op, a, b, state, line);

    if (KVIsIntegralNumber(x) && KVIsIntegralNumber(y)) {
        long long l = x.longLongValue, r = y.longLongValue, result;
        switch (op) {
            case KVOpAdd: if (!__builtin_add_overflow(l, r, &result)) return @(result); break;
            case KVOpSub: if (!__builtin_sub_overflow(l, r, &result)) return @(result); break;
            case KVOpMul: if (!__builtin_mul_overflow(l, r, &result)) return @(result); break;
            case KVOpDiv:
                if (r == 0) KVRaise(KamoViewErrorRender, state.file, line, @"division by zero");
                if (r != -1 && l % r == 0) return @(l / r);
                break;
            case KVOpMod:
                if (r == 0) KVRaise(KamoViewErrorRender, state.file, line, @"division by zero");
                return @(r == -1 ? 0 : l % r);
            default: break;
        }
    }
    double l = x.doubleValue, r = y.doubleValue;
    switch (op) {
        case KVOpAdd: return @(l + r);
        case KVOpSub: return @(l - r);
        case KVOpMul: return @(l * r);
        case KVOpDiv:
            if (r == 0) KVRaise(KamoViewErrorRender, state.file, line, @"division by zero");
            return @(l / r);
        case KVOpMod:
            if (r == 0) KVRaise(KamoViewErrorRender, state.file, line, @"division by zero");
            return @(fmod(l, r));
        default: return nil;
    }
}

static BOOL KVCompare(id a, id b, NSComparisonResult *result) {
    a = KVUnwrap(a);
    b = KVUnwrap(b);
    if (!a || !b) return NO;
    if ([a isKindOfClass:[NSNumber class]] && [b isKindOfClass:[NSString class]] && [b length]) {
        b = KVToNumber(b);
    } else if ([b isKindOfClass:[NSNumber class]] && [a isKindOfClass:[NSString class]] && [a length]) {
        a = KVToNumber(a);
    }
    if (!a || !b) return NO;
    if (([a isKindOfClass:[NSNumber class]] && [b isKindOfClass:[NSNumber class]]) ||
        ([a isKindOfClass:[NSString class]] && [b isKindOfClass:[NSString class]]) ||
        ([a isKindOfClass:[NSDate class]] && [b isKindOfClass:[NSDate class]])) {
        *result = [a compare:b];
        return YES;
    }
    return NO;
}

@implementation KVUnaryExpr
- (id)evaluate:(KVRenderState *)state {
    id value = [_operand evaluate:state];
    if (_op == KVOpNot) return KVBool(!KVTruthy(value));
    NSNumber *number = KVToNumber(value);
    if (!number) {
        KVRaise(KamoViewErrorRender, state.file, self.line, @"cannot apply unary '%@' to %@",
                KVOperatorSymbol(_op), KVTypeName(value));
    }
    if (_op == KVOpPlus) return number;
    if (KVIsIntegralNumber(number) && number.longLongValue != LLONG_MIN) return @(-number.longLongValue);
    return @(-number.doubleValue);
}
@end

@implementation KVBinaryExpr
- (id)evaluate:(KVRenderState *)state {
    id left = [_left evaluate:state];
    switch (_op) {
        case KVOpAnd: return KVTruthy(left) ? [_right evaluate:state] : left;
        case KVOpOr: return KVTruthy(left) ? left : [_right evaluate:state];
        case KVOpNullish: return KVUnwrap(left) ? left : [_right evaluate:state];
        default: break;
    }
    id right = [_right evaluate:state];
    NSComparisonResult order;
    switch (_op) {
        case KVOpEq: return KVBool(KVLooseEquals(left, right));
        case KVOpNe: return KVBool(!KVLooseEquals(left, right));
        case KVOpStrictEq: return KVBool(KVStrictEquals(left, right));
        case KVOpStrictNe: return KVBool(!KVStrictEquals(left, right));
        case KVOpLt: return KVBool(KVCompare(left, right, &order) && order == NSOrderedAscending);
        case KVOpGt: return KVBool(KVCompare(left, right, &order) && order == NSOrderedDescending);
        case KVOpLe: return KVBool(KVCompare(left, right, &order) && order != NSOrderedDescending);
        case KVOpGe: return KVBool(KVCompare(left, right, &order) && order != NSOrderedAscending);
        default: return KVArithmetic(_op, left, right, state, self.line);
    }
}
@end

@implementation KVConditionalExpr
- (id)evaluate:(KVRenderState *)state {
    return KVTruthy([_condition evaluate:state]) ? [_whenTrue evaluate:state] : [_whenFalse evaluate:state];
}
@end

@implementation KVArrayExpr
- (id)evaluate:(KVRenderState *)state {
    NSMutableArray *array = [NSMutableArray arrayWithCapacity:_items.count];
    for (KVExpr *item in _items) [array addObject:KVWrap([item evaluate:state])];
    return array;
}
@end

@implementation KVDictionaryExpr
- (id)evaluate:(KVRenderState *)state {
    NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithCapacity:_keys.count];
    for (NSUInteger i = 0; i < _keys.count; i++) {
        dict[_keys[i]] = KVWrap([_values[i] evaluate:state]);
    }
    return dict;
}
@end

#pragma mark - Parser

@implementation KVExprParser {
    NSString *_file;
    NSMutableArray<KVToken *> *_tokens;
    NSUInteger _pos;
}

- (instancetype)initWithSource:(NSString *)source file:(NSString *)file line:(NSUInteger)line {
    if ((self = [super init])) {
        _file = [file copy];
        _tokens = [NSMutableArray array];
        [self tokenize:source line:line];
    }
    return self;
}

#pragma mark Tokenizer

- (void)tokenize:(NSString *)source line:(NSUInteger)line {
    NSUInteger n = source.length;
    unichar *s = malloc(sizeof(unichar) * (n + 1));
    [source getCharacters:s range:NSMakeRange(0, n)];
    s[n] = 0;

    static NSArray<NSString *> *puncts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Longest first so "===" wins over "==".
        puncts = @[@"===", @"!==", @"==", @"!=", @"<=", @">=", @"&&", @"||", @"??", @"?.",
                   @"(", @")", @"[", @"]", @"{", @"}", @",", @".", @":", @"?", @"!",
                   @"<", @">", @"+", @"-", @"*", @"/", @"%"];
    });

    NSUInteger i = 0;
    @try {
        while (i < n) {
            unichar c = s[i];
            if (c == '\n') { line++; i++; continue; }
            if (c == ' ' || c == '\t' || c == '\r') { i++; continue; }

            KVToken *token = [KVToken new];
            token.line = line;

            // ".5" is a number unless the dot follows a value ("items.0" is member access).
            KVToken *previous = _tokens.lastObject;
            BOOL afterValue = previous && (previous.type != KVTokenPunct || [@[@")", @"]", @"}"] containsObject:previous.value]);
            BOOL leadingDotNumber = c == '.' && !afterValue && i + 1 < n && s[i + 1] >= '0' && s[i + 1] <= '9';
            if ((c >= '0' && c <= '9') || leadingDotNumber) {
                NSUInteger start = i;
                BOOL isFloat = NO;
                // After "." or "?." it is an index: "m.0.1" is m[0][1], not m[0.1].
                BOOL index = previous.type == KVTokenPunct
                    && ([previous.value isEqual:@"."] || [previous.value isEqual:@"?."]);
                while (i < n && s[i] >= '0' && s[i] <= '9') i++;
                if (!index && i + 1 < n && s[i] == '.' && s[i + 1] >= '0' && s[i + 1] <= '9') {
                    isFloat = YES;
                    i++;
                    while (i < n && s[i] >= '0' && s[i] <= '9') i++;
                }
                if (!index && i < n && (s[i] == 'e' || s[i] == 'E')) {
                    NSUInteger save = i++;
                    if (i < n && (s[i] == '+' || s[i] == '-')) i++;
                    if (i < n && s[i] >= '0' && s[i] <= '9') {
                        isFloat = YES;
                        while (i < n && s[i] >= '0' && s[i] <= '9') i++;
                    } else {
                        i = save;
                    }
                }
                if (i < n && KVIsIdentStart(s[i])) {
                    KVRaise(KamoViewErrorSyntax, _file, line, @"invalid number");
                }
                NSString *text = [[NSString alloc] initWithCharacters:s + start length:i - start];
                token.type = KVTokenNumber;
                if (!isFloat && text.length < 19) {
                    token.value = @(text.longLongValue);
                } else {
                    token.value = @(strtod(text.UTF8String, NULL));
                }
            } else if (KVIsIdentStart(c)) {
                NSUInteger start = i;
                while (i < n && KVIsIdentPart(s[i])) i++;
                token.type = KVTokenIdent;
                token.value = [[NSString alloc] initWithCharacters:s + start length:i - start];
            } else if (c == '\'' || c == '"' || c == '`') {
                unichar quote = c;
                NSMutableString *text = [NSMutableString string];
                i++;
                BOOL closed = NO;
                while (i < n) {
                    unichar ch = s[i++];
                    if (ch == quote) { closed = YES; break; }
                    if (ch == '\n') line++;
                    if (ch == '\\' && i < n) {
                        unichar esc = s[i++];
                        switch (esc) {
                            case 'n': ch = '\n'; break;
                            case 't': ch = '\t'; break;
                            case 'r': ch = '\r'; break;
                            case '0': ch = 0; break;
                            case 'u': {
                                unsigned value = 0;
                                int digits = 0;
                                while (digits < 4 && i < n) {
                                    unichar h = s[i];
                                    int v = (h >= '0' && h <= '9') ? h - '0'
                                          : (h >= 'a' && h <= 'f') ? h - 'a' + 10
                                          : (h >= 'A' && h <= 'F') ? h - 'A' + 10 : -1;
                                    if (v < 0) break;
                                    value = value * 16 + (unsigned)v;
                                    digits++;
                                    i++;
                                }
                                if (digits != 4) KVRaise(KamoViewErrorSyntax, _file, line, @"invalid \\u escape");
                                ch = (unichar)value;
                                break;
                            }
                            default: ch = esc; break;
                        }
                    }
                    [text appendString:[NSString stringWithCharacters:&ch length:1]];
                }
                if (!closed) KVRaise(KamoViewErrorSyntax, _file, token.line, @"unterminated string");
                token.type = KVTokenString;
                token.value = text;
            } else {
                NSString *match = nil;
                for (NSString *p in puncts) {
                    NSUInteger len = p.length;
                    if (i + len > n) continue;
                    BOOL same = YES;
                    for (NSUInteger k = 0; k < len; k++) {
                        if (s[i + k] != [p characterAtIndex:k]) { same = NO; break; }
                    }
                    if (same) { match = p; break; }
                }
                if (!match) {
                    if (c == '=') {
                        KVRaise(KamoViewErrorSyntax, _file, line,
                                @"unexpected '=' (use == to compare, @set to assign)");
                    }
                    KVRaise(KamoViewErrorSyntax, _file, line, @"unexpected character '%C'", c);
                }
                // "a ?.5 : 1" is a ternary, not optional chaining.
                if ([match isEqualToString:@"?."] && i + 2 < n && s[i + 2] >= '0' && s[i + 2] <= '9') match = @"?";
                token.type = KVTokenPunct;
                token.value = match;
                i += match.length;
            }
            [_tokens addObject:token];
        }
    } @finally {
        free(s);
    }
    KVToken *end = [KVToken new];
    end.type = KVTokenEnd;
    end.line = line;
    [_tokens addObject:end];
}

#pragma mark Helpers

- (KVToken *)peek {
    return _tokens[_pos];
}

- (KVToken *)peekAt:(NSUInteger)offset {
    NSUInteger index = MIN(_pos + offset, _tokens.count - 1);
    return _tokens[index];
}

- (KVToken *)next {
    KVToken *token = _tokens[_pos];
    if (token.type != KVTokenEnd) _pos++;
    return token;
}

- (BOOL)isPunct:(NSString *)punct {
    KVToken *t = [self peek];
    return t.type == KVTokenPunct && [t.value isEqualToString:punct];
}

- (BOOL)isKeyword:(NSString *)word {
    KVToken *t = [self peek];
    return t.type == KVTokenIdent && [t.value isEqualToString:word];
}

- (BOOL)acceptPunct:(NSString *)punct {
    if ([self isPunct:punct]) { _pos++; return YES; }
    return NO;
}

- (NSString *)describe:(KVToken *)token {
    switch (token.type) {
        case KVTokenEnd: return @"end of expression";
        case KVTokenString: return [NSString stringWithFormat:@"string '%@'", token.value];
        case KVTokenNumber: return [NSString stringWithFormat:@"number %@", KVFormatNumber(token.value)];
        default: return [NSString stringWithFormat:@"'%@'", token.value];
    }
}

- (void)expectPunct:(NSString *)punct {
    if (![self acceptPunct:punct]) {
        KVToken *t = [self peek];
        KVRaise(KamoViewErrorSyntax, _file, t.line, @"expected '%@' but found %@", punct, [self describe:t]);
    }
}

- (void)expectEnd {
    KVToken *t = [self peek];
    if (t.type != KVTokenEnd) {
        KVRaise(KamoViewErrorSyntax, _file, t.line, @"unexpected %@", [self describe:t]);
    }
}

- (NSString *)expectIdentifier:(NSString *)what {
    KVToken *t = [self peek];
    if (t.type != KVTokenIdent) {
        KVRaise(KamoViewErrorSyntax, _file, t.line, @"expected %@ but found %@", what, [self describe:t]);
    }
    _pos++;
    return t.value;
}

#pragma mark Entry points

- (KVExpr *)parseSingle {
    if ([self peek].type == KVTokenEnd) {
        KVRaise(KamoViewErrorSyntax, _file, [self peek].line, @"empty expression");
    }
    KVExpr *expr = [self parseExpression];
    [self expectEnd];
    return expr;
}

- (NSArray<KVExpr *> *)parseList {
    NSMutableArray *list = [NSMutableArray array];
    if ([self peek].type == KVTokenEnd) return list;
    do {
        [list addObject:[self parseExpression]];
    } while ([self acceptPunct:@","]);
    [self expectEnd];
    return list;
}

- (KVExpr *)parseEachHeaderItem:(NSString **)item key:(NSString **)key {
    *key = nil;
    if ([self isPunct:@"("] && [self peekAt:1].type == KVTokenIdent) {
        _pos++;
        *item = [self expectIdentifier:@"a loop variable"];
        if ([self acceptPunct:@","]) *key = [self expectIdentifier:@"a key variable"];
        [self expectPunct:@")"];
    } else {
        *item = [self expectIdentifier:@"a loop variable"];
    }
    if (![self isKeyword:@"in"]) {
        KVRaise(KamoViewErrorSyntax, _file, [self peek].line,
                @"expected 'in' in @each (syntax: @each(item in items))");
    }
    _pos++;
    if ([self peek].type == KVTokenEnd) {
        KVRaise(KamoViewErrorSyntax, _file, [self peek].line, @"missing collection after 'in'");
    }
    KVExpr *collection = [self parseExpression];
    [self expectEnd];
    return collection;
}

#pragma mark Grammar

- (KVExpr *)parseExpression {
    return [self parseConditional];
}

- (KVExpr *)parseConditional {
    KVExpr *condition = [self parseNullish];
    if ([self isPunct:@"?"]) {
        NSUInteger line = [self next].line;
        KVConditionalExpr *expr = [KVConditionalExpr new];
        expr.line = line;
        expr.condition = condition;
        expr.whenTrue = [self parseConditional];
        [self expectPunct:@":"];
        expr.whenFalse = [self parseConditional];
        return expr;
    }
    return condition;
}

- (KVExpr *)binary:(KVOperator)op left:(KVExpr *)left right:(KVExpr *)right line:(NSUInteger)line {
    KVBinaryExpr *expr = [KVBinaryExpr new];
    expr.op = op;
    expr.left = left;
    expr.right = right;
    expr.line = line;
    return expr;
}

- (KVExpr *)parseNullish {
    KVExpr *left = [self parseOr];
    while ([self isPunct:@"??"]) {
        NSUInteger line = [self next].line;
        left = [self binary:KVOpNullish left:left right:[self parseOr] line:line];
    }
    return left;
}

- (KVExpr *)parseOr {
    KVExpr *left = [self parseAnd];
    while ([self isPunct:@"||"] || [self isKeyword:@"or"]) {
        NSUInteger line = [self next].line;
        left = [self binary:KVOpOr left:left right:[self parseAnd] line:line];
    }
    return left;
}

- (KVExpr *)parseAnd {
    KVExpr *left = [self parseEquality];
    while ([self isPunct:@"&&"] || [self isKeyword:@"and"]) {
        NSUInteger line = [self next].line;
        left = [self binary:KVOpAnd left:left right:[self parseEquality] line:line];
    }
    return left;
}

- (KVExpr *)parseEquality {
    KVExpr *left = [self parseRelational];
    for (;;) {
        KVOperator op;
        if ([self isPunct:@"=="]) op = KVOpEq;
        else if ([self isPunct:@"!="]) op = KVOpNe;
        else if ([self isPunct:@"==="]) op = KVOpStrictEq;
        else if ([self isPunct:@"!=="]) op = KVOpStrictNe;
        else return left;
        NSUInteger line = [self next].line;
        left = [self binary:op left:left right:[self parseRelational] line:line];
    }
}

- (KVExpr *)parseRelational {
    KVExpr *left = [self parseAdditive];
    for (;;) {
        KVOperator op;
        if ([self isPunct:@"<"]) op = KVOpLt;
        else if ([self isPunct:@">"]) op = KVOpGt;
        else if ([self isPunct:@"<="]) op = KVOpLe;
        else if ([self isPunct:@">="]) op = KVOpGe;
        else return left;
        NSUInteger line = [self next].line;
        left = [self binary:op left:left right:[self parseAdditive] line:line];
    }
}

- (KVExpr *)parseAdditive {
    KVExpr *left = [self parseMultiplicative];
    for (;;) {
        KVOperator op;
        if ([self isPunct:@"+"]) op = KVOpAdd;
        else if ([self isPunct:@"-"]) op = KVOpSub;
        else return left;
        NSUInteger line = [self next].line;
        left = [self binary:op left:left right:[self parseMultiplicative] line:line];
    }
}

- (KVExpr *)parseMultiplicative {
    KVExpr *left = [self parseUnary];
    for (;;) {
        KVOperator op;
        if ([self isPunct:@"*"]) op = KVOpMul;
        else if ([self isPunct:@"/"]) op = KVOpDiv;
        else if ([self isPunct:@"%"]) op = KVOpMod;
        else return left;
        NSUInteger line = [self next].line;
        left = [self binary:op left:left right:[self parseUnary] line:line];
    }
}

- (KVExpr *)parseUnary {
    KVOperator op;
    if ([self isPunct:@"!"] || [self isKeyword:@"not"]) op = KVOpNot;
    else if ([self isPunct:@"-"]) op = KVOpNeg;
    else if ([self isPunct:@"+"]) op = KVOpPlus;
    else return [self parsePostfix];
    KVUnaryExpr *expr = [KVUnaryExpr new];
    expr.line = [self next].line;
    expr.op = op;
    expr.operand = [self parseUnary];
    return expr;
}

- (KVExpr *)parsePostfix {
    KVExpr *expr = [self parsePrimary];
    if ([expr isKindOfClass:[KVVariableExpr class]] && [self isPunct:@"("]) {
        KVCallExpr *call = [KVCallExpr new];
        call.line = [self next].line;
        call.name = ((KVVariableExpr *)expr).name;
        NSMutableArray *arguments = [NSMutableArray array];
        if (![self isPunct:@")"]) {
            do {
                if ([self isPunct:@")"]) break;
                [arguments addObject:[self parseExpression]];
            } while ([self acceptPunct:@","]);
        }
        [self expectPunct:@")"];
        call.arguments = arguments;
        expr = call;
    }
    for (;;) {
        if ([self isPunct:@"."] || [self isPunct:@"?."]) {
            NSUInteger line = [self next].line;
            KVToken *t = [self peek];
            if (t.type != KVTokenIdent && t.type != KVTokenNumber) {
                KVRaise(KamoViewErrorSyntax, _file, t.line, @"expected a property name after '.' but found %@",
                        [self describe:t]);
            }
            _pos++;
            KVMemberExpr *member = [KVMemberExpr new];
            member.line = line;
            member.object = expr;
            member.name = t.type == KVTokenNumber ? KVFormatNumber(t.value) : t.value;
            expr = member;
        } else if ([self isPunct:@"["]) {
            NSUInteger line = [self next].line;
            KVIndexExpr *index = [KVIndexExpr new];
            index.line = line;
            index.object = expr;
            index.index = [self parseExpression];
            [self expectPunct:@"]"];
            expr = index;
        } else if ([self isPunct:@"("]) {
            KVRaise(KamoViewErrorSyntax, _file, [self peek].line,
                    @"only helpers can be called; methods are reached as properties (user.fullName)");
        } else {
            return expr;
        }
    }
}

- (KVExpr *)literal:(id)value line:(NSUInteger)line {
    KVLiteralExpr *expr = [KVLiteralExpr new];
    expr.value = value;
    expr.line = line;
    return expr;
}

- (KVExpr *)parsePrimary {
    KVToken *t = [self next];
    switch (t.type) {
        case KVTokenNumber:
        case KVTokenString:
            return [self literal:t.value line:t.line];
        case KVTokenIdent: {
            NSString *name = t.value;
            if ([name isEqualToString:@"true"]) return [self literal:@YES line:t.line];
            if ([name isEqualToString:@"false"]) return [self literal:@NO line:t.line];
            if ([name isEqualToString:@"null"] || [name isEqualToString:@"nil"] ||
                [name isEqualToString:@"undefined"]) {
                return [self literal:nil line:t.line];
            }
            if ([name isEqualToString:@"and"] || [name isEqualToString:@"or"] || [name isEqualToString:@"in"]) {
                KVRaise(KamoViewErrorSyntax, _file, t.line, @"unexpected '%@'", name);
            }
            KVVariableExpr *variable = [KVVariableExpr new];
            variable.line = t.line;
            variable.name = name;
            return variable;
        }
        case KVTokenPunct: {
            NSString *p = t.value;
            if ([p isEqualToString:@"("]) {
                KVExpr *inner = [self parseExpression];
                [self expectPunct:@")"];
                return inner;
            }
            if ([p isEqualToString:@"["]) {
                KVArrayExpr *array = [KVArrayExpr new];
                array.line = t.line;
                NSMutableArray *items = [NSMutableArray array];
                while (![self isPunct:@"]"]) {
                    [items addObject:[self parseExpression]];
                    if (![self acceptPunct:@","]) break;
                }
                [self expectPunct:@"]"];
                array.items = items;
                return array;
            }
            if ([p isEqualToString:@"{"]) return [self parseDictionary:t.line];
            break;
        }
        case KVTokenEnd:
            break;
    }
    KVRaise(KamoViewErrorSyntax, _file, t.line, @"unexpected %@", [self describe:t]);
}

- (KVExpr *)parseDictionary:(NSUInteger)line {
    KVDictionaryExpr *dict = [KVDictionaryExpr new];
    dict.line = line;
    NSMutableArray *keys = [NSMutableArray array];
    NSMutableArray *values = [NSMutableArray array];
    while (![self isPunct:@"}"]) {
        KVToken *keyToken = [self next];
        NSString *key;
        if (keyToken.type == KVTokenIdent || keyToken.type == KVTokenString) {
            key = keyToken.value;
        } else if (keyToken.type == KVTokenNumber) {
            key = KVFormatNumber(keyToken.value);
        } else {
            KVRaise(KamoViewErrorSyntax, _file, keyToken.line, @"expected a dictionary key but found %@",
                    [self describe:keyToken]);
        }
        KVExpr *value;
        if ([self acceptPunct:@":"]) {
            value = [self parseExpression];
        } else if (keyToken.type == KVTokenIdent) {
            KVVariableExpr *shorthand = [KVVariableExpr new];
            shorthand.line = keyToken.line;
            shorthand.name = key;
            value = shorthand;
        } else {
            KVRaise(KamoViewErrorSyntax, _file, keyToken.line, @"expected ':' after dictionary key '%@'", key);
        }
        [keys addObject:key];
        [values addObject:value];
        if (![self acceptPunct:@","]) break;
    }
    [self expectPunct:@"}"];
    dict.keys = keys;
    dict.values = values;
    return dict;
}

@end

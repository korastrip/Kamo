#import "KamoTailwind.h"
#import "KamoTags.h"

NSString *const KamoTailwindCDNURL = @"https://cdn.jsdelivr.net/npm/@tailwindcss/browser@4";

KamoNode *TailwindCDN(void) {
    return Script(nil, @{@"src": KamoTailwindCDNURL});
}

#pragma mark - Tw (clsx-like)

id KamoClassNamesEnd(void) {
    static id sentinel;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sentinel = [NSObject new]; });
    return sentinel;
}

static BOOL KamoTruthy(id value) {
    if (!value || value == [NSNull null]) return NO;
    if ([value isKindOfClass:[NSNumber class]]) return [value boolValue];
    return YES;
}

static void KamoCollectClasses(id item, NSMutableArray<NSString *> *tokens, NSMutableSet<NSString *> *seen) {
    if (!item || item == [NSNull null]) return;
    if ([item isKindOfClass:[NSString class]]) {
        NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
        for (NSString *token in [item componentsSeparatedByCharactersInSet:whitespace]) {
            if (token.length == 0 || [seen containsObject:token]) continue;
            [seen addObject:token];
            [tokens addObject:token];
        }
    } else if ([item isKindOfClass:[NSDictionary class]]) {
        // Dictionaries have no order: sort so the output is deterministic.
        for (NSString *key in [[item allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            if (KamoTruthy(item[key])) KamoCollectClasses(key, tokens, seen);
        }
    } else if ([item isKindOfClass:[NSArray class]]) {
        for (id element in item) KamoCollectClasses(element, tokens, seen);
    } else {
        [NSException raise:NSInvalidArgumentException
                    format:@"Tw: unsupported argument of class %@ (use NSString, NSDictionary, NSArray or nil)",
                           [item class]];
    }
}

NSString *KamoClassNamesFromArray(NSArray *items) {
    NSMutableArray *tokens = [NSMutableArray array];
    KamoCollectClasses(items, tokens, [NSMutableSet set]);
    return [tokens componentsJoinedByString:@" "];
}

static NSString *KamoClassNamesV(va_list args) {
    id end = KamoClassNamesEnd();
    NSMutableArray *tokens = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (;;) {
        id item = va_arg(args, id);
        if (item == end) break;
        KamoCollectClasses(item, tokens, seen);
    }
    return [tokens componentsJoinedByString:@" "];
}

NSString *KamoClassNames(int unused, ...) {
    va_list args;
    va_start(args, unused);
    NSString *result = KamoClassNamesV(args);
    va_end(args);
    return result;
}

NSString *KamoMergeClassNames(int unused, ...) {
    va_list args;
    va_start(args, unused);
    NSString *result = KamoClassNamesV(args);
    va_end(args);
    return [KamoTailwind mergeClasses:result];
}

#pragma mark - Values

typedef NSString *_Nullable (^KamoGroupResolver)(NSString *value);

static BOOL KamoIsArbitrary(NSString *value) {
    return value.length >= 2 && [value hasPrefix:@"["] && [value hasSuffix:@"]"];
}

static BOOL KamoIsVariable(NSString *value) {
    return value.length >= 2 && [value hasPrefix:@"("] && [value hasSuffix:@")"];
}

static NSString *KamoInner(NSString *value) {
    return [value substringWithRange:NSMakeRange(1, value.length - 2)];
}

/// Digits with an optional decimal point or fraction: 4, 2.5, 1/2.
static BOOL KamoIsNumber(NSString *value) {
    if (value.length == 0) return NO;
    for (NSUInteger i = 0; i < value.length; i++) {
        unichar c = [value characterAtIndex:i];
        if (!((c >= '0' && c <= '9') || c == '.' || c == '/')) return NO;
    }
    return YES;
}

typedef NS_ENUM(NSInteger, KamoValueType) { KamoValueOther, KamoValueLength, KamoValueColor, KamoValueImage };

/// What an arbitrary value `[...]` or a variable `(...)` most likely holds.
static KamoValueType KamoArbitraryType(NSString *value) {
    NSString *inner = KamoInner(value);
    NSRange colon = [inner rangeOfString:@":"];
    if (colon.location != NSNotFound) {
        NSString *hint = [inner substringToIndex:colon.location];
        if ([hint isEqualToString:@"length"] || [hint isEqualToString:@"size"] ||
            [hint isEqualToString:@"number"] || [hint isEqualToString:@"percentage"]) return KamoValueLength;
        if ([hint isEqualToString:@"color"]) return KamoValueColor;
        if ([hint isEqualToString:@"image"] || [hint isEqualToString:@"url"]) return KamoValueImage;
    }
    if (KamoIsVariable(value)) return KamoValueOther;
    if ([inner hasPrefix:@"url("] || [inner rangeOfString:@"gradient("].location != NSNotFound) return KamoValueImage;
    if ([inner hasPrefix:@"#"] || [inner hasPrefix:@"rgb"] || [inner hasPrefix:@"hsl"] || [inner hasPrefix:@"oklch"] ||
        [inner hasPrefix:@"oklab"] || [inner hasPrefix:@"lab("] || [inner hasPrefix:@"lch("] ||
        [inner hasPrefix:@"color-mix("]) return KamoValueColor;
    if (inner.length > 0) {
        unichar c = [inner characterAtIndex:0];
        if ((c >= '0' && c <= '9') || c == '.' || [inner hasPrefix:@"calc("] || [inner hasPrefix:@"min("] ||
            [inner hasPrefix:@"max("] || [inner hasPrefix:@"clamp("]) return KamoValueLength;
    }
    return KamoValueOther;
}

static BOOL KamoIsLengthValue(NSString *value) {
    if (KamoIsNumber(value)) return YES;
    if (KamoIsArbitrary(value) || KamoIsVariable(value)) return KamoArbitraryType(value) == KamoValueLength;
    return NO;
}

/// Drops an opacity or line-height modifier: "red-500/50" -> "red-500".
static NSString *KamoWithoutModifier(NSString *value) {
    if (KamoIsArbitrary(value) || KamoIsVariable(value)) return value;
    NSRange slash = [value rangeOfString:@"/"];
    return slash.location == NSNotFound ? value : [value substringToIndex:slash.location];
}

static NSSet *KamoSet(NSString *words) {
    return [NSSet setWithArray:[words componentsSeparatedByString:@" "]];
}

#pragma mark - Class groups

static NSDictionary<NSString *, NSString *> *KamoKeywordGroups(void) {
    static NSDictionary *groups;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *map = [NSMutableDictionary dictionary];
        void (^add)(NSString *, NSString *) = ^(NSString *group, NSString *words) {
            for (NSString *word in [words componentsSeparatedByString:@" "]) map[word] = group;
        };
        add(@"display", @"block inline-block inline flex inline-flex table inline-table table-caption table-cell "
                        @"table-column table-column-group table-footer-group table-header-group table-row-group "
                        @"table-row flow-root grid inline-grid contents list-item hidden");
        add(@"position", @"static fixed absolute relative sticky");
        add(@"visibility", @"visible invisible collapse");
        add(@"isolation", @"isolate isolation-auto");
        add(@"box-sizing", @"box-border box-content");
        add(@"font-style", @"italic not-italic");
        add(@"text-decoration-line", @"underline overline line-through no-underline");
        add(@"text-transform", @"uppercase lowercase capitalize normal-case");
        add(@"font-smoothing", @"antialiased subpixel-antialiased");
        add(@"sr", @"sr-only not-sr-only");
        groups = [map copy];
    });
    return groups;
}

/// Prefix ("border-t") -> resolver that maps the rest of the class ("red-500")
/// to a group ("border-color-t"), or nil when the prefix does not apply.
static NSDictionary<NSString *, KamoGroupResolver> *KamoPrefixRules(void) {
    static NSDictionary *rules;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary<NSString *, KamoGroupResolver> *map = [NSMutableDictionary dictionary];

        // prefix-<value> -> group named after the prefix (value required).
        void (^simple)(NSString *) = ^(NSString *prefixes) {
            for (NSString *prefix in [prefixes componentsSeparatedByString:@" "]) {
                map[prefix] = ^NSString *(NSString *value) { return value.length ? prefix : nil; };
            }
        };
        // prefix or prefix-<value> -> group named after the prefix.
        void (^optional)(NSString *) = ^(NSString *prefixes) {
            for (NSString *prefix in [prefixes componentsSeparatedByString:@" "]) {
                map[prefix] = ^NSString *(NSString *value) { return prefix; };
            }
        };

        simple(@"p px py pt pr pb pl ps pe m mx my mt mr mb ml ms me");
        simple(@"w h size min-w max-w min-h max-h");
        simple(@"inset inset-x inset-y top right bottom left start end");
        simple(@"gap gap-x gap-y basis order z opacity leading tracking cursor select pointer-events resize");
        simple(@"duration ease delay animate aspect columns line-clamp indent align whitespace overflow overflow-x");
        simple(@"overflow-y grid-cols grid-rows grid-flow auto-cols auto-rows col-start col-end row-start row-end");
        simple(@"items self place-content place-items place-self justify-items justify-self float clear");
        simple(@"underline-offset outline-offset mix-blend bg-blend bg-clip bg-origin fill accent caret");
        simple(@"scale-x scale-y rotate translate-x translate-y skew-x skew-y will-change break-before");
        simple(@"break-after break-inside drop-shadow inset-shadow backdrop-blur");
        optional(@"grow shrink scale translate blur transition");
        optional(@"rounded rounded-t rounded-r rounded-b rounded-l rounded-s rounded-e rounded-tl rounded-tr");
        optional(@"rounded-br rounded-bl rounded-ss rounded-se rounded-es rounded-ee");

        map[@"space-x"] = ^NSString *(NSString *v) {
            return [v isEqualToString:@"reverse"] ? @"space-x-reverse" : (v.length ? @"space-x" : nil);
        };
        map[@"space-y"] = ^NSString *(NSString *v) {
            return [v isEqualToString:@"reverse"] ? @"space-y-reverse" : (v.length ? @"space-y" : nil);
        };
        // col-span-2, col-auto and col-[...] all set grid-column.
        map[@"col"] = ^NSString *(NSString *v) { return v.length ? @"col" : nil; };
        map[@"col-span"] = ^NSString *(NSString *v) { return v.length ? @"col" : nil; };
        map[@"row"] = ^NSString *(NSString *v) { return v.length ? @"row" : nil; };
        map[@"row-span"] = ^NSString *(NSString *v) { return v.length ? @"row" : nil; };

        NSSet *textSizes = KamoSet(@"xs sm base lg xl 2xl 3xl 4xl 5xl 6xl 7xl 8xl 9xl");
        NSSet *textAligns = KamoSet(@"left center right justify start end");
        NSSet *textWraps = KamoSet(@"wrap nowrap balance pretty");
        map[@"text"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            if ([textSizes containsObject:KamoWithoutModifier(v)]) return @"font-size";
            if ([textAligns containsObject:v]) return @"text-align";
            if ([textWraps containsObject:v]) return @"text-wrap";
            if ([v isEqualToString:@"ellipsis"] || [v isEqualToString:@"clip"]) return @"text-overflow";
            if (KamoIsLengthValue(v)) return @"font-size";
            return @"text-color";
        };

        NSSet *fontWeights = KamoSet(@"thin extralight light normal medium semibold bold extrabold black");
        map[@"font"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            if ([fontWeights containsObject:v]) return @"font-weight";
            if ((KamoIsArbitrary(v) || KamoIsVariable(v)) &&
                (KamoIsNumber(KamoInner(v)) || [KamoInner(v) hasPrefix:@"number:"])) return @"font-weight";
            return @"font-family";
        };

        NSSet *bgPositions = KamoSet(@"bottom center left left-bottom left-top right right-bottom right-top top "
                                     @"top-left top-right bottom-left bottom-right");
        NSSet *bgRepeats = KamoSet(@"repeat no-repeat repeat-x repeat-y repeat-round repeat-space");
        map[@"bg"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            if ([v isEqualToString:@"fixed"] || [v isEqualToString:@"local"] || [v isEqualToString:@"scroll"])
                return @"bg-attachment";
            if ([v isEqualToString:@"auto"] || [v isEqualToString:@"cover"] || [v isEqualToString:@"contain"])
                return @"bg-size";
            if ([bgPositions containsObject:v]) return @"bg-position";
            if ([bgRepeats containsObject:v]) return @"bg-repeat";
            if ([v isEqualToString:@"none"] || [v hasPrefix:@"linear-"] || [v hasPrefix:@"radial"] ||
                [v hasPrefix:@"conic"] || [v hasPrefix:@"gradient-"]) return @"bg-image";
            if (KamoIsArbitrary(v) || KamoIsVariable(v)) {
                KamoValueType type = KamoArbitraryType(v);
                if (type == KamoValueImage) return @"bg-image";
                if (type == KamoValueLength) return @"bg-size";
                if ([KamoInner(v) hasPrefix:@"position:"]) return @"bg-position";
            }
            return @"bg-color";
        };

        NSSet *borderStyles = KamoSet(@"solid dashed dotted double hidden none");
        for (NSString *side in @[@"", @"-x", @"-y", @"-t", @"-r", @"-b", @"-l", @"-s", @"-e"]) {
            NSString *width = [@"border-w" stringByAppendingString:side];
            NSString *color = [@"border-color" stringByAppendingString:side];
            BOOL allSides = side.length == 0;
            map[[@"border" stringByAppendingString:side]] = ^NSString *(NSString *v) {
                if (!v.length || KamoIsLengthValue(v)) return width;
                if (allSides && [borderStyles containsObject:v]) return @"border-style";
                return color;
            };
        }

        NSSet *shadowSizes = KamoSet(@"2xs xs sm md lg xl 2xl inner none");
        map[@"shadow"] = ^NSString *(NSString *v) {
            if (!v.length || [shadowSizes containsObject:v]) return @"shadow";
            if (KamoIsArbitrary(v) && KamoArbitraryType(v) == KamoValueLength) return @"shadow";
            return @"shadow-color";
        };
        map[@"ring"] = ^NSString *(NSString *v) {
            if (!v.length || KamoIsLengthValue(v)) return @"ring-w";
            if ([v isEqualToString:@"inset"]) return @"ring-inset";
            return @"ring-color";
        };
        map[@"ring-offset"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            return KamoIsLengthValue(v) ? @"ring-offset-w" : @"ring-offset-color";
        };
        NSSet *outlineStyles = KamoSet(@"none hidden solid dashed dotted double");
        map[@"outline"] = ^NSString *(NSString *v) {
            if (!v.length || KamoIsLengthValue(v)) return @"outline-w";
            if ([outlineStyles containsObject:v]) return @"outline-style";
            return @"outline-color";
        };
        map[@"stroke"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            return KamoIsLengthValue(v) ? @"stroke-w" : @"stroke-color";
        };
        NSSet *decorationStyles = KamoSet(@"solid double dotted dashed wavy");
        map[@"decoration"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            if ([decorationStyles containsObject:v]) return @"decoration-style";
            if ([v isEqualToString:@"auto"] || [v isEqualToString:@"from-font"] || KamoIsLengthValue(v))
                return @"decoration-thickness";
            return @"decoration-color";
        };
        map[@"flex"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            if ([v isEqualToString:@"row"] || [v isEqualToString:@"row-reverse"] ||
                [v isEqualToString:@"col"] || [v isEqualToString:@"col-reverse"]) return @"flex-direction";
            if ([v isEqualToString:@"wrap"] || [v isEqualToString:@"wrap-reverse"] || [v isEqualToString:@"nowrap"])
                return @"flex-wrap";
            return @"flex";
        };
        map[@"justify"] = ^NSString *(NSString *v) { return v.length ? @"justify-content" : nil; };
        map[@"content"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            return (KamoIsArbitrary(v) || KamoIsVariable(v)) ? @"content" : @"align-content";
        };
        NSSet *objectFits = KamoSet(@"contain cover fill none scale-down");
        map[@"object"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            return [objectFits containsObject:v] ? @"object-fit" : @"object-position";
        };
        map[@"list"] = ^NSString *(NSString *v) {
            if (!v.length) return nil;
            if ([v isEqualToString:@"inside"] || [v isEqualToString:@"outside"]) return @"list-position";
            if ([v hasPrefix:@"image"]) return @"list-image";
            return @"list-type";
        };
        map[@"break"] = ^NSString *(NSString *v) { return v.length ? @"word-break" : nil; };
        map[@"table"] = ^NSString *(NSString *v) {
            return ([v isEqualToString:@"auto"] || [v isEqualToString:@"fixed"]) ? @"table-layout" : nil;
        };
        map[@"box-decoration"] = ^NSString *(NSString *v) { return v.length ? @"box-decoration" : nil; };

        rules = [map copy];
    });
    return rules;
}

/// Groups that a class of the key group also sets, so that `p-4` after
/// `px-2` removes `px-2` but `px-2` after `p-4` does not remove `p-4`.
static NSDictionary<NSString *, NSArray<NSString *> *> *KamoConflictingGroups(void) {
    static NSDictionary *conflicts;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *map = [NSMutableDictionary dictionary];
        for (NSString *s in @[@"p", @"m"]) {
            NSString *(^g)(NSString *) = ^(NSString *suffix) { return [s stringByAppendingString:suffix]; };
            map[s] = @[g(@"x"), g(@"y"), g(@"t"), g(@"r"), g(@"b"), g(@"l"), g(@"s"), g(@"e")];
            map[g(@"x")] = @[g(@"l"), g(@"r")];
            map[g(@"y")] = @[g(@"t"), g(@"b")];
        }
        map[@"inset"] = @[@"inset-x", @"inset-y", @"top", @"right", @"bottom", @"left", @"start", @"end"];
        map[@"inset-x"] = @[@"left", @"right"];
        map[@"inset-y"] = @[@"top", @"bottom"];
        map[@"size"] = @[@"w", @"h"];
        map[@"gap"] = @[@"gap-x", @"gap-y"];
        map[@"overflow"] = @[@"overflow-x", @"overflow-y"];
        map[@"scale"] = @[@"scale-x", @"scale-y"];
        map[@"translate"] = @[@"translate-x", @"translate-y"];
        map[@"rounded"] = @[@"rounded-t", @"rounded-r", @"rounded-b", @"rounded-l", @"rounded-s", @"rounded-e",
                            @"rounded-tl", @"rounded-tr", @"rounded-br", @"rounded-bl",
                            @"rounded-ss", @"rounded-se", @"rounded-es", @"rounded-ee"];
        map[@"rounded-t"] = @[@"rounded-tl", @"rounded-tr"];
        map[@"rounded-r"] = @[@"rounded-tr", @"rounded-br"];
        map[@"rounded-b"] = @[@"rounded-br", @"rounded-bl"];
        map[@"rounded-l"] = @[@"rounded-tl", @"rounded-bl"];
        map[@"rounded-s"] = @[@"rounded-ss", @"rounded-es"];
        map[@"rounded-e"] = @[@"rounded-se", @"rounded-ee"];
        for (NSString *base in @[@"border-w", @"border-color"]) {
            NSString *(^g)(NSString *) = ^(NSString *suffix) { return [base stringByAppendingString:suffix]; };
            map[base] = @[g(@"-x"), g(@"-y"), g(@"-t"), g(@"-r"), g(@"-b"), g(@"-l"), g(@"-s"), g(@"-e")];
            map[g(@"-x")] = @[g(@"-l"), g(@"-r")];
            map[g(@"-y")] = @[g(@"-t"), g(@"-b")];
        }
        conflicts = [map copy];
    });
    return conflicts;
}

static NSString *KamoGroupForBase(NSString *base) {
    if (base.length == 0) return nil;
    // Arbitrary property: [mask-type:alpha] -> "[mask-type]".
    if (KamoIsArbitrary(base)) {
        NSRange colon = [base rangeOfString:@":"];
        if (colon.location == NSNotFound) return nil;
        return [NSString stringWithFormat:@"[%@]", [base substringWithRange:NSMakeRange(1, colon.location - 1)]];
    }
    NSString *keyword = KamoKeywordGroups()[base];
    if (keyword) return keyword;

    NSDictionary<NSString *, KamoGroupResolver> *rules = KamoPrefixRules();
    NSRange bracket = [base rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"[("]];
    NSUInteger headEnd = bracket.location == NSNotFound ? base.length : bracket.location;
    if (bracket.location == NSNotFound) {
        KamoGroupResolver resolver = rules[base];
        NSString *group = resolver ? resolver(@"") : nil;
        if (group) return group;
    }
    // Longest prefix first: "border-t-red-500" tries border-t-red, then border-t.
    for (NSInteger i = (NSInteger)headEnd - 1; i > 0; i--) {
        if ([base characterAtIndex:(NSUInteger)i] != '-') continue;
        KamoGroupResolver resolver = rules[[base substringToIndex:(NSUInteger)i]];
        if (!resolver) continue;
        NSString *group = resolver([base substringFromIndex:(NSUInteger)i + 1]);
        if (group) return group;
    }
    return nil;
}

/// Splits "md:hover:!-mt-2" into the modifier key "hover:md!" (variants are
/// sorted, so their order does not matter) and returns the group "mt".
static NSString *KamoParseClass(NSString *className, NSString *__autoreleasing *modifierKey) {
    NSMutableArray<NSString *> *variants = [NSMutableArray array];
    NSUInteger length = className.length, start = 0;
    NSInteger depth = 0;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [className characterAtIndex:i];
        if (c == '[' || c == '(') depth++;
        else if (c == ']' || c == ')') depth--;
        else if (c == ':' && depth == 0) {
            [variants addObject:[className substringWithRange:NSMakeRange(start, i - start)]];
            start = i + 1;
        }
    }
    NSString *base = [className substringFromIndex:start];
    BOOL important = NO;
    if ([base hasPrefix:@"!"]) {
        important = YES;
        base = [base substringFromIndex:1];
    } else if ([base hasSuffix:@"!"]) {
        important = YES;
        base = [base substringToIndex:base.length - 1];
    }
    if ([base hasPrefix:@"-"]) base = [base substringFromIndex:1];

    if (modifierKey) {
        [variants sortUsingSelector:@selector(compare:)];
        NSString *key = [variants componentsJoinedByString:@":"];
        *modifierKey = important ? [key stringByAppendingString:@"!"] : key;
    }
    return KamoGroupForBase(base);
}

@implementation KamoTailwind

+ (NSString *)groupForClass:(NSString *)className {
    return KamoParseClass(className, NULL);
}

+ (NSString *)mergeClasses:(NSString *)classes {
    if (classes.length == 0) return @"";
    NSArray<NSString *> *tokens =
        [classes componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSDictionary *conflicts = KamoConflictingGroups();
    NSMutableSet<NSString *> *takenGroups = [NSMutableSet set];
    NSMutableSet<NSString *> *takenClasses = [NSMutableSet set];
    NSMutableArray<NSString *> *kept = [NSMutableArray arrayWithCapacity:tokens.count];

    // Walk backwards: the last class of each group wins.
    for (NSString *token in tokens.reverseObjectEnumerator) {
        if (token.length == 0 || [takenClasses containsObject:token]) continue;
        [takenClasses addObject:token];
        NSString *modifierKey = nil;
        NSString *group = KamoParseClass(token, &modifierKey);
        if (group) {
            NSString *key = [NSString stringWithFormat:@"%@|%@", modifierKey, group];
            if ([takenGroups containsObject:key]) continue;
            [takenGroups addObject:key];
            for (NSString *other in conflicts[group]) {
                [takenGroups addObject:[NSString stringWithFormat:@"%@|%@", modifierKey, other]];
            }
        }
        [kept addObject:token];
    }
    return [kept.reverseObjectEnumerator.allObjects componentsJoinedByString:@" "];
}

+ (NSString *)mergeClasses:(NSString *)base with:(NSString *)classes {
    if (!classes.length) return [self mergeClasses:base];
    if (!base.length) return [self mergeClasses:classes];
    return [self mergeClasses:[NSString stringWithFormat:@"%@ %@", base, classes]];
}

@end

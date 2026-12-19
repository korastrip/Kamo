#import "KamoCLINames.h"

static BOOL IsUpper(unichar c) { return c >= 'A' && c <= 'Z'; }
static BOOL IsLower(unichar c) { return c >= 'a' && c <= 'z'; }
static BOOL IsDigit(unichar c) { return c >= '0' && c <= '9'; }
static BOOL IsAlnum(unichar c) { return IsUpper(c) || IsLower(c) || IsDigit(c); }

NSArray<NSString *> *KamoCLIWords(NSString *name) {
    NSMutableArray<NSString *> *words = [NSMutableArray array];
    NSMutableString *current = [NSMutableString string];
    NSUInteger length = name.length;

    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [name characterAtIndex:i];
        if (!IsAlnum(c)) {
            if (current.length) [words addObject:current.lowercaseString];
            current = [NSMutableString string];
            continue;
        }
        if (current.length && IsUpper(c)) {
            unichar previous = [name characterAtIndex:i - 1];
            unichar next = i + 1 < length ? [name characterAtIndex:i + 1] : 0;
            // "blogPost" splits before P; "HTMLPage" splits before P (end of acronym).
            if (IsLower(previous) || IsDigit(previous) || (IsUpper(previous) && IsLower(next))) {
                [words addObject:current.lowercaseString];
                current = [NSMutableString string];
            }
        }
        [current appendFormat:@"%C", c];
    }
    if (current.length) [words addObject:current.lowercaseString];
    return words;
}

static NSString *Capitalized(NSString *word) {
    if (!word.length) return word;
    return [[[word substringToIndex:1] uppercaseString] stringByAppendingString:[word substringFromIndex:1]];
}

NSString *KamoCLIPascalCase(NSString *name) {
    NSMutableString *result = [NSMutableString string];
    for (NSString *word in KamoCLIWords(name)) [result appendString:Capitalized(word)];
    return result;
}

NSString *KamoCLICamelCase(NSString *name) {
    NSArray<NSString *> *words = KamoCLIWords(name);
    if (!words.count) return @"";
    NSString *pascalName = KamoCLIPascalCase(name);
    return [words[0] stringByAppendingString:[pascalName substringFromIndex:words[0].length]];
}

NSString *KamoCLISnakeCase(NSString *name) {
    return [KamoCLIWords(name) componentsJoinedByString:@"_"];
}

NSString *KamoCLIKebabCase(NSString *name) {
    return [KamoCLIWords(name) componentsJoinedByString:@"-"];
}

#pragma mark Inflection

static NSDictionary<NSString *, NSString *> *IrregularPlurals(void) {
    static NSDictionary *irregular;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        irregular = @{
            @"person": @"people", @"man": @"men", @"woman": @"women", @"child": @"children",
            @"tooth": @"teeth", @"foot": @"feet", @"mouse": @"mice", @"goose": @"geese",
            @"ox": @"oxen", @"leaf": @"leaves", @"life": @"lives", @"knife": @"knives",
            @"wife": @"wives", @"half": @"halves", @"wolf": @"wolves", @"shelf": @"shelves",
            @"criterion": @"criteria", @"datum": @"data", @"medium": @"media",
            @"analysis": @"analyses", @"crisis": @"crises", @"thesis": @"theses",
            @"index": @"indices", @"matrix": @"matrices", @"vertex": @"vertices",
            @"quiz": @"quizzes", @"status": @"statuses", @"bus": @"buses",
            @"hero": @"heroes", @"potato": @"potatoes", @"tomato": @"tomatoes",
        };
    });
    return irregular;
}

static NSSet<NSString *> *Uncountable(void) {
    static NSSet *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        words = [NSSet setWithArray:@[@"equipment", @"information", @"rice", @"money", @"species",
                                      @"series", @"fish", @"sheep", @"deer", @"news", @"metadata",
                                      @"feedback", @"software", @"hardware", @"settings", @"auth",
                                      @"data", @"media"]];
    });
    return words;
}

// Only the last word is inflected: "BlogPost" -> ("Blog", "Post"),
// "blog_post" -> ("blog_", "post").
static void SplitLastWord(NSString *word, NSString **head, NSString **last) {
    NSInteger i = (NSInteger)word.length - 1;
    while (i > 0) {
        unichar c = [word characterAtIndex:(NSUInteger)i];
        unichar previous = [word characterAtIndex:(NSUInteger)i - 1];
        if (!IsAlnum(previous)) break;
        if (IsUpper(c) && !IsUpper(previous)) break;
        i--;
    }
    *head = [word substringToIndex:(NSUInteger)i];
    *last = [word substringFromIndex:(NSUInteger)i];
}

static NSString *MatchCase(NSString *replacement, NSString *original) {
    if (original.length > 1 && [original isEqualToString:original.uppercaseString]) {
        return replacement.uppercaseString;
    }
    if (original.length && IsUpper([original characterAtIndex:0])) return Capitalized(replacement);
    return replacement;
}

static BOOL IsVowel(unichar c) {
    return c == 'a' || c == 'e' || c == 'i' || c == 'o' || c == 'u';
}

// Singulars the suffix rules would get wrong.
static NSSet<NSString *> *WordsEndingIn(NSString *ending) {
    static NSDictionary<NSString *, NSSet *> *lists;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lists = @{
            // movies -> movie, not movy.
            @"ie": [NSSet setWithArray:@[@"movie", @"cookie", @"pie", @"tie", @"lie", @"die", @"zombie", @"rookie",
                                         @"hoodie", @"selfie", @"smoothie", @"calorie", @"genie", @"prairie",
                                         @"newbie", @"freebie", @"goalie", @"brownie", @"auntie", @"sortie"]],
            // caches -> cache, not cach.
            @"che": [NSSet setWithArray:@[@"cache", @"niche", @"ache", @"headache", @"avalanche", @"moustache",
                                          @"mustache", @"quiche", @"cliche", @"psyche", @"tranche", @"creche",
                                          @"microfiche", @"panache"]],
            // Singulars ending in "us" and "as": campus -> campuses.
            @"us": [NSSet setWithArray:@[@"campus", @"virus", @"bonus", @"census", @"focus", @"genius", @"cactus",
                                         @"chorus", @"circus", @"corpus", @"octopus", @"prospectus", @"syllabus",
                                         @"apparatus", @"nexus", @"sinus", @"surplus", @"thesaurus", @"walrus",
                                         @"abacus", @"hippopotamus", @"stimulus", @"radius", @"fungus", @"bus",
                                         @"status", @"plus", @"minus", @"lotus", @"onus", @"opus"]],
            @"as": [NSSet setWithArray:@[@"alias", @"atlas", @"bias", @"canvas", @"gas", @"christmas",
                                         @"pancreas", @"lens"]],
            // Plurals ending in "us": menus -> menu.
            @"u": [NSSet setWithArray:@[@"menu", @"guru", @"emu", @"haiku", @"tutu", @"gnu", @"tofu", @"kudzu"]],
        };
    });
    return lists[ending];
}

static NSString *PluralOf(NSString *lower) {
    NSString *irregular = IrregularPlurals()[lower];
    if (irregular) return irregular;
    if ([Uncountable() containsObject:lower]) return lower;
    if ([IrregularPlurals().allValues containsObject:lower]) return lower;

    NSUInteger n = lower.length;
    if (n > 1 && [lower hasSuffix:@"y"] && !IsVowel([lower characterAtIndex:n - 2])) {
        return [[lower substringToIndex:n - 1] stringByAppendingString:@"ies"];
    }
    for (NSString *suffix in @[@"ss", @"sh", @"ch", @"x", @"z"]) {
        if ([lower hasSuffix:suffix]) return [lower stringByAppendingString:@"es"];
    }
    // "campus", "alias", "analysis" are singular; "menus", "ideas", "taxis" plural.
    NSString *withoutS = n > 1 ? [lower substringToIndex:n - 1] : lower;
    if ([lower hasSuffix:@"us"] && ![WordsEndingIn(@"u") containsObject:withoutS]) {
        return [lower stringByAppendingString:@"es"];
    }
    if ([lower hasSuffix:@"as"] && [WordsEndingIn(@"as") containsObject:lower]) {
        return [lower stringByAppendingString:@"es"];
    }
    if ([lower hasSuffix:@"sis"] || [lower hasSuffix:@"xis"]) {
        return [[lower substringToIndex:n - 2] stringByAppendingString:@"es"];
    }
    if ([lower hasSuffix:@"s"]) return lower; // already plural
    return [lower stringByAppendingString:@"s"];
}

static NSString *SingularOf(NSString *lower) {
    if ([Uncountable() containsObject:lower]) return lower;
    for (NSString *singular in IrregularPlurals()) {
        if ([IrregularPlurals()[singular] isEqualToString:lower]) return singular;
    }
    if (IrregularPlurals()[lower]) return lower;

    NSUInteger n = lower.length;
    if (n < 2 || ![lower hasSuffix:@"s"] || [lower hasSuffix:@"ss"]) return lower;
    NSString *withoutS = [lower substringToIndex:n - 1];
    NSString *withoutES = n > 2 ? [lower substringToIndex:n - 2] : withoutS;

    if (n > 3 && [lower hasSuffix:@"ies"]) {
        if ([WordsEndingIn(@"ie") containsObject:withoutS]) return withoutS;
        return [[lower substringToIndex:n - 3] stringByAppendingString:@"y"];
    }
    if ([lower hasSuffix:@"ches"]) {
        return [WordsEndingIn(@"che") containsObject:withoutS] ? withoutS : withoutES;
    }
    // buzzes -> buzz (quizzes is irregular); sizes -> size, not siz.
    for (NSString *suffix in @[@"sses", @"shes", @"xes", @"zzes"]) {
        if ([lower hasSuffix:suffix]) return withoutES;
    }
    if (([lower hasSuffix:@"uses"] && [WordsEndingIn(@"us") containsObject:withoutES])
        || ([lower hasSuffix:@"ases"] && [WordsEndingIn(@"as") containsObject:withoutES])) {
        return withoutES;
    }
    if ([lower hasSuffix:@"us"]) return [WordsEndingIn(@"u") containsObject:withoutS] ? withoutS : lower;
    if ([lower hasSuffix:@"as"] && [WordsEndingIn(@"as") containsObject:lower]) return lower;
    if ([lower hasSuffix:@"is"]) return lower;
    return withoutS;
}

static NSString *InflectLastWord(NSString *word, NSString *(*inflect)(NSString *)) {
    if (!word.length) return word;
    NSString *head, *last;
    SplitLastWord(word, &head, &last);
    return [head stringByAppendingString:MatchCase(inflect(last.lowercaseString), last)];
}

NSString *KamoCLIPluralize(NSString *word) {
    return InflectLastWord(word, PluralOf);
}

NSString *KamoCLISingularize(NSString *word) {
    return InflectLastWord(word, SingularOf);
}

#pragma mark Generator names

BOOL KamoCLIIsValidName(NSString *name) {
    if (!name.length) return NO;
    unichar first = [name characterAtIndex:0];
    if (!IsUpper(first) && !IsLower(first)) return NO;
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar c = [name characterAtIndex:i];
        if (!IsAlnum(c) && c != '_' && c != '-' && c != ' ') return NO;
    }
    return YES;
}

NSString *KamoCLIStripSuffix(NSString *name, NSString *suffix) {
    NSString *pascalName = KamoCLIPascalCase(name);
    NSString *pascalSuffix = KamoCLIPascalCase(suffix);
    if (pascalName.length > pascalSuffix.length && [pascalName hasSuffix:pascalSuffix]) {
        return [pascalName substringToIndex:pascalName.length - pascalSuffix.length];
    }
    return pascalName;
}

NSString *KamoCLIControllerName(NSString *name) {
    NSString *base = KamoCLIStripSuffix(name, @"Controller");
    return [KamoCLIPluralize(base) stringByAppendingString:@"Controller"];
}

NSString *KamoCLIModelName(NSString *name) {
    return KamoCLISingularize(KamoCLIPascalCase(name));
}

NSString *KamoCLITableName(NSString *modelName) {
    return KamoCLIPluralize(KamoCLISnakeCase(modelName));
}

NSString *KamoCLIMiddlewareName(NSString *name) {
    return [KamoCLIStripSuffix(name, @"Middleware") stringByAppendingString:@"Middleware"];
}

NSString *KamoCLIValidatorName(NSString *name) {
    return [KamoCLIStripSuffix(name, @"Validator") stringByAppendingString:@"Validator"];
}

NSString *KamoCLISeederName(NSString *name) {
    return [KamoCLISingularize(KamoCLIStripSuffix(name, @"Seeder")) stringByAppendingString:@"Seeder"];
}

NSString *KamoCLIComponentName(NSString *name) {
    return KamoCLIPascalCase(name);
}

NSString *KamoCLIMigrationName(NSString *name) {
    NSString *base = KamoCLIPascalCase(name);
    // "CreatePostsTable" reads naturally but the "Table" suffix adds nothing.
    if ([base hasPrefix:@"Create"] && base.length > @"CreateTable".length && [base hasSuffix:@"Table"]) {
        base = [base substringToIndex:base.length - @"Table".length];
    }
    return base;
}

NSString *KamoCLIMigrationCreatedTable(NSString *migrationName) {
    NSArray<NSString *> *words = KamoCLIWords(KamoCLIMigrationName(migrationName));
    if (words.count < 2 || ![words[0] isEqualToString:@"create"]) return nil;
    NSArray *tableWords = [words subarrayWithRange:NSMakeRange(1, words.count - 1)];
    return [tableWords componentsJoinedByString:@"_"];
}

NSString *KamoCLIMigrationTimestamp(NSDate *date) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyyMMddHHmmss";
    return [formatter stringFromDate:date];
}

NSString *KamoCLIViewPath(NSString *name) {
    NSString *path = name;
    if ([path hasSuffix:@".kamo"]) path = [path substringToIndex:path.length - 5];
    // "posts.index" is accepted as a shorthand for "posts/index".
    if ([path rangeOfString:@"/"].location == NSNotFound) {
        path = [path stringByReplacingOccurrencesOfString:@"." withString:@"/"];
    }
    NSMutableArray<NSString *> *segments = [NSMutableArray array];
    for (NSString *segment in [path componentsSeparatedByString:@"/"]) {
        if (!segment.length) continue;
        if ([segment isEqualToString:@".."] || [segment isEqualToString:@"."]) return nil;
        NSString *snake = KamoCLISnakeCase(segment);
        if (!snake.length) return nil;
        [segments addObject:snake];
    }
    return segments.count ? [segments componentsJoinedByString:@"/"] : nil;
}

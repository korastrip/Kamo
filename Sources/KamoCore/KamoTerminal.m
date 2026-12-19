#import "KamoTerminal.h"

#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>

static const NSUInteger KamoTerminalMaxWidth = 150;

#pragma mark - Helpers

NSUInteger KamoTerminalVisibleLength(NSString *text) {
    NSUInteger count = 0;
    NSUInteger length = text.length;
    NSUInteger i = 0;
    while (i < length) {
        unichar c = [text characterAtIndex:i];
        if (c == 0x1b && i + 1 < length && [text characterAtIndex:i + 1] == '[') {
            i += 2;
            while (i < length) {
                unichar end = [text characterAtIndex:i++];
                if (end >= 0x40 && end <= 0x7e) break;
            }
            continue;
        }
        NSRange composed = [text rangeOfComposedCharacterSequenceAtIndex:i];
        i = NSMaxRange(composed);
        count++;
    }
    return count;
}

NSString *KamoTerminalStripStyles(NSString *text) {
    NSMutableString *plain = [NSMutableString stringWithCapacity:text.length];
    NSUInteger length = text.length;
    NSUInteger i = 0;
    while (i < length) {
        unichar c = [text characterAtIndex:i];
        if (c == 0x1b && i + 1 < length && [text characterAtIndex:i + 1] == '[') {
            i += 2;
            while (i < length) {
                unichar end = [text characterAtIndex:i++];
                if (end >= 0x40 && end <= 0x7e) break;
            }
            continue;
        }
        [plain appendFormat:@"%C", c];
        i++;
    }
    return plain;
}

NSString *KamoTerminalFormatDuration(NSTimeInterval seconds) {
    if (seconds < 0) seconds = 0;
    if (seconds < 1) return [NSString stringWithFormat:@"%.0fms", seconds * 1000];
    if (seconds < 60) return [NSString stringWithFormat:@"%.1fs", seconds];
    long total = (long)(seconds + 0.5);
    return [NSString stringWithFormat:@"%ldm %02lds", total / 60, total % 60];
}

static NSUInteger EditDistance(NSString *a, NSString *b) {
    NSUInteger n = a.length, m = b.length;
    NSUInteger *row = calloc(m + 1, sizeof(NSUInteger));
    for (NSUInteger j = 0; j <= m; j++) row[j] = j;
    for (NSUInteger i = 1; i <= n; i++) {
        NSUInteger previous = row[0];
        row[0] = i;
        for (NSUInteger j = 1; j <= m; j++) {
            NSUInteger saved = row[j];
            NSUInteger cost = [a characterAtIndex:i - 1] == [b characterAtIndex:j - 1] ? 0 : 1;
            row[j] = MIN(MIN(row[j] + 1, row[j - 1] + 1), previous + cost);
            previous = saved;
        }
    }
    NSUInteger distance = row[m];
    free(row);
    return distance;
}

static NSString *Namespace(NSString *name) {
    NSRange colon = [name rangeOfString:@":"];
    return colon.location == NSNotFound ? nil : [name substringToIndex:colon.location];
}

NSArray<NSString *> *KamoTerminalSuggestions(NSString *name, NSArray<NSString *> *candidates) {
    NSString *needle = name.lowercaseString;
    if (!needle.length) return @[];

    // A namespace ("make", "make:") stands for every command in it, uncapped.
    NSString *bareNeedle = [needle hasSuffix:@":"] ? [needle substringToIndex:needle.length - 1] : needle;
    if (bareNeedle.length && [bareNeedle rangeOfString:@":"].location == NSNotFound) {
        NSMutableArray<NSString *> *members = [NSMutableArray array];
        for (NSString *candidate in candidates) {
            if ([Namespace(candidate.lowercaseString) isEqualToString:bareNeedle]) [members addObject:candidate];
        }
        if (members.count) return [members sortedArrayUsingSelector:@selector(compare:)];
    }

    NSUInteger threshold = MAX((NSUInteger)2, (needle.length + 2) / 3);
    NSString *needleNamespace = Namespace(needle) ?: needle;
    NSUInteger namespaceThreshold = MAX((NSUInteger)1, (needleNamespace.length + 2) / 3);

    // Close names first; only when there are none, the commands of a
    // namespace the name resembles ("make", "migrate" -> "migration:...").
    NSMutableDictionary<NSString *, NSNumber *> *scores = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *namespaceScores = [NSMutableDictionary dictionary];
    for (NSString *candidate in candidates) {
        NSString *lower = candidate.lowercaseString;
        if ([lower isEqualToString:needle]) continue;
        NSUInteger distance = EditDistance(needle, lower);
        if (needle.length >= 3 && [lower hasPrefix:needle]) distance = MIN(distance, (NSUInteger)1);
        if (distance <= threshold) {
            scores[candidate] = @(distance);
            continue;
        }
        NSString *namespace = Namespace(lower);
        if (namespace && EditDistance(needleNamespace, namespace) <= namespaceThreshold) {
            namespaceScores[candidate] = @(EditDistance(needleNamespace, namespace));
        }
    }
    if (!scores.count) scores = namespaceScores;
    NSArray *sorted = [scores.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSComparisonResult byScore = [scores[a] compare:scores[b]];
        return byScore != NSOrderedSame ? byScore : [a compare:b];
    }];
    return sorted.count > 5 ? [sorted subarrayWithRange:NSMakeRange(0, 5)] : sorted;
}

static void AppendJSON(NSMutableString *out, id value, NSUInteger depth) {
    NSString *indent = [@"" stringByPaddingToLength:(depth + 1) * 2 withString:@" " startingAtIndex:0];
    NSString *closing = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0];
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dictionary = value;
        if (!dictionary.count) {
            [out appendString:@"{}"];
            return;
        }
        [out appendString:@"{\n"];
        NSArray *keys = [dictionary.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for (NSUInteger i = 0; i < keys.count; i++) {
            [out appendString:indent];
            AppendJSON(out, [keys[i] description], depth + 1);
            [out appendString:@": "];
            AppendJSON(out, dictionary[keys[i]], depth + 1);
            [out appendString:i + 1 < keys.count ? @",\n" : @"\n"];
        }
        [out appendFormat:@"%@}", closing];
    } else if ([value isKindOfClass:[NSArray class]]) {
        NSArray *array = value;
        if (!array.count) {
            [out appendString:@"[]"];
            return;
        }
        [out appendString:@"[\n"];
        for (NSUInteger i = 0; i < array.count; i++) {
            [out appendString:indent];
            AppendJSON(out, array[i], depth + 1);
            [out appendString:i + 1 < array.count ? @",\n" : @"\n"];
        }
        [out appendFormat:@"%@]", closing];
    } else if (!value || value == [NSNull null]) {
        [out appendString:@"null"];
    } else {
        // Scalars go through NSJSONSerialization (escaping, numbers, booleans);
        // "\/" is turned back into "/" on every platform.
        if (![value isKindOfClass:[NSNumber class]]) value = [value description];
        NSData *data = [NSJSONSerialization dataWithJSONObject:@[value] options:0 error:NULL];
        NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"[null]";
        json = [json substringWithRange:NSMakeRange(1, json.length - 2)];
        NSUInteger start = 0;
        for (NSUInteger i = 0; i + 1 < json.length; i++) {
            if ([json characterAtIndex:i] != '\\') continue;
            if ([json characterAtIndex:i + 1] == '/') {
                [out appendString:[json substringWithRange:NSMakeRange(start, i - start)]];
                start = i + 1;
            }
            i++;
        }
        [out appendString:[json substringFromIndex:start]];
    }
}

NSString *KamoTerminalJSON(id object) {
    NSMutableString *out = [NSMutableString string];
    AppendJSON(out, object, 0);
    [out appendString:@"\n"];
    return out;
}

static NSString *Repeat(NSString *text, NSInteger count) {
    if (count <= 0) return @"";
    NSMutableString *result = [NSMutableString stringWithCapacity:text.length * (NSUInteger)count];
    for (NSInteger i = 0; i < count; i++) [result appendString:text];
    return result;
}

static NSString *PadVisible(NSString *text, NSUInteger width) {
    NSUInteger visible = KamoTerminalVisibleLength(text);
    return visible >= width ? text : [text stringByAppendingString:Repeat(@" ", (NSInteger)(width - visible))];
}

static NSString *Truncate(NSString *plain, NSUInteger width) {
    if (plain.length <= width) return plain;
    if (width < 2) return [plain substringToIndex:width];
    NSRange range = [plain rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, width - 1)];
    return [[plain substringWithRange:range] stringByAppendingString:@"…"];
}

#pragma mark - KamoKey

@implementation KamoKey

+ (instancetype)key:(KamoKeyType)type {
    KamoKey *key = [self new];
    key->_type = type;
    key->_character = @"";
    return key;
}

+ (instancetype)character:(NSString *)character {
    KamoKey *key = [self key:KamoKeyCharacter];
    key->_character = [character copy];
    return key;
}

- (NSString *)description {
    return self.type == KamoKeyCharacter ? self.character : [NSString stringWithFormat:@"<key %ld>", (long)self.type];
}

// `next(more)` returns the next byte, or -1 at the end of the input. `more`
// is YES inside a sequence: a terminal sends it in one go, so a real reader
// only waits briefly for it.
static KamoKey *DecodeKey(int (^next)(BOOL more)) {
    int c = next(NO);
    if (c < 0 || c == 3 || c == 4) return [KamoKey key:KamoKeyCancel];
    if (c == '\r' || c == '\n') return [KamoKey key:KamoKeyEnter];
    if (c == 127 || c == 8) return [KamoKey key:KamoKeyBackspace];
    if (c == '\t') return [KamoKey key:KamoKeyTab];
    if (c == 0x1b) {
        int second = next(YES);
        if (second != '[' && second != 'O') return [KamoKey key:KamoKeyOther];
        int code = next(YES);
        switch (code) {
            case 'A': return [KamoKey key:KamoKeyUp];
            case 'B': return [KamoKey key:KamoKeyDown];
            case 'C': return [KamoKey key:KamoKeyRight];
            case 'D': return [KamoKey key:KamoKeyLeft];
            default:
                // Skip the rest of longer sequences ("\033[3~").
                while (code >= 0 && !(code >= 0x40 && code <= 0x7e)) code = next(YES);
                return [KamoKey key:KamoKeyOther];
        }
    }
    if (c < 0x20) return [KamoKey key:KamoKeyOther];
    unsigned char bytes[4] = {(unsigned char)c, 0, 0, 0};
    NSUInteger count = 1;
    NSUInteger expected = c >= 0xf0 ? 4 : c >= 0xe0 ? 3 : c >= 0xc0 ? 2 : 1;
    while (count < expected) {
        int more = next(YES);
        if (more < 0) break;
        bytes[count++] = (unsigned char)more;
    }
    NSString *text = [[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
    return text.length ? [KamoKey character:text] : [KamoKey key:KamoKeyOther];
}

+ (NSArray<KamoKey *> *)keysFromString:(NSString *)input {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    const unsigned char *bytes = data.bytes;
    NSUInteger length = data.length;
    __block NSUInteger position = 0;
    NSMutableArray<KamoKey *> *keys = [NSMutableArray array];
    while (position < length) {
        [keys addObject:DecodeKey(^int(BOOL more) {
            return position < length ? bytes[position++] : -1;
        })];
    }
    return keys;
}

@end

#pragma mark - KamoTerminalTask

@interface KamoTerminal ()
- (void)finishTask:(KamoTerminalTask *)task result:(KamoTaskResult)result;
- (void)stopSpinnerFor:(KamoTerminalTask *)task;
@end

@interface KamoTerminalTask ()
- (instancetype)initWithTitle:(NSString *)title terminal:(KamoTerminal *)terminal;
- (NSString *)currentMessage;
- (NSTimeInterval)elapsed;
@end

@implementation KamoTerminalTask {
    __weak KamoTerminal *_terminal;
    NSString *_message;
    BOOL _finished;
    NSDate *_start;
}

- (instancetype)initWithTitle:(NSString *)title terminal:(KamoTerminal *)terminal {
    if ((self = [super init])) {
        _title = [title copy];
        _terminal = terminal;
        _start = [NSDate date];
        _message = @"";
    }
    return self;
}

- (void)update:(NSString *)message {
    @synchronized (self) {
        _message = [message copy];
    }
}

- (NSString *)currentMessage {
    @synchronized (self) {
        return _message;
    }
}

- (NSTimeInterval)elapsed {
    return -[_start timeIntervalSinceNow];
}

- (void)finish:(KamoTaskResult)result {
    if (_finished) return;
    _finished = YES;
    [_terminal finishTask:self result:result];
}

- (void)discard {
    if (_finished) return;
    _finished = YES;
    [_terminal stopSpinnerFor:self];
}

@end

#pragma mark - KamoTerminal

@implementation KamoTerminal {
    // Trailing newlines of everything written so far (stdout and stderr share
    // the screen), so badges get exactly one blank line around them.
    NSInteger _trailingNewlines;
    BOOL _wroteAnything;
    dispatch_queue_t _spinnerQueue;
    dispatch_source_t _spinner;
    KamoTerminalTask *_spinnerTask;
    NSUInteger _spinnerFrame;
    struct termios _savedTermios;
    BOOL _rawMode;
}

+ (instancetype)terminalWithOutput:(void (^)(NSString *))output error:(void (^)(NSString *))error {
    KamoTerminal *terminal = [self new];
    terminal.output = output;
    terminal.errorOutput = error;
    return terminal;
}

- (instancetype)init {
    if ((self = [super init])) {
        _output = ^(NSString *text) {
            fputs(text.UTF8String, stdout);
            fflush(stdout);
        };
        _errorOutput = ^(NSString *text) {
            fputs(text.UTF8String, stderr);
            fflush(stderr);
        };
        _width = 80;
        _unicode = YES;
    }
    return self;
}

// getenv, not NSProcessInfo: GNUstep caches the environment at startup.
static NSString *Env(const char *name) {
    const char *value = getenv(name);
    return value ? @(value) : nil;
}

+ (instancetype)processTerminal {
    KamoTerminal *terminal = [self new];
    BOOL outputTTY = isatty(STDOUT_FILENO) == 1;
    BOOL inputTTY = isatty(STDIN_FILENO) == 1;
    BOOL dumb = [Env("TERM") isEqualToString:@"dumb"];

    BOOL colors = outputTTY && !dumb && Env("NO_COLOR").length == 0;
    NSString *force = Env("FORCE_COLOR");
    if (force) colors = ![force isEqualToString:@"0"];
    terminal.colors = colors;
    terminal.interactive = inputTTY && outputTTY && !dumb;
    terminal.animated = outputTTY && !dumb;
    terminal.unicode = !dumb;

    NSUInteger width = 0;
    struct winsize size;
    if (outputTTY && ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0 && size.ws_col > 0) width = size.ws_col;
    if (!width && Env("COLUMNS").integerValue > 0) width = (NSUInteger)Env("COLUMNS").integerValue;
    terminal.width = width ?: 80;

    // Set by `kamo` for the commands it forwards to the app.
    NSString *verbosity = Env("KAMO_VERBOSITY");
    if (verbosity.length) terminal.verbosity = MIN(MAX(verbosity.integerValue, -1), 2);
    if (Env("KAMO_NO_INTERACTION").length) terminal.interactive = NO;
    return terminal;
}

- (void)setWidth:(NSUInteger)width {
    _width = MIN(MAX(width, (NSUInteger)20), KamoTerminalMaxWidth);
}

- (void)setVerbosity:(KamoVerbosity)verbosity {
    _verbosity = verbosity;
    if (verbosity == KamoVerbosityQuiet) _interactive = NO;
}

- (NSArray<NSString *> *)applyOptions:(NSArray<NSString *> *)arguments all:(BOOL)all {
    NSMutableArray<NSString *> *rest = [NSMutableArray array];
    BOOL ended = NO;
    for (NSString *arg in arguments) {
        if (ended) {
            [rest addObject:arg];
        } else if ([arg isEqualToString:@"--"]) {
            ended = YES;
            [rest addObject:arg];
        } else if ([arg isEqualToString:@"--ansi"]) {
            self.colors = YES;
        } else if ([arg isEqualToString:@"--no-ansi"]) {
            self.colors = NO;
        } else if (all && ([arg isEqualToString:@"-q"] || [arg isEqualToString:@"--quiet"])) {
            self.verbosity = KamoVerbosityQuiet;
        } else if (all && ([arg isEqualToString:@"-n"] || [arg isEqualToString:@"--no-interaction"])) {
            self.interactive = NO;
        } else if (all && ([arg isEqualToString:@"-v"] || [arg isEqualToString:@"--verbose"])) {
            if (self.verbosity != KamoVerbosityQuiet) self.verbosity = MAX(self.verbosity, KamoVerbosityVerbose);
        } else if (all && ([arg isEqualToString:@"-vv"] || [arg isEqualToString:@"-vvv"])) {
            if (self.verbosity != KamoVerbosityQuiet) self.verbosity = KamoVerbosityVeryVerbose;
        } else {
            [rest addObject:arg];
        }
    }
    return rest;
}

- (NSArray<NSString *> *)applyColorOptions:(NSArray<NSString *> *)arguments {
    return [self applyOptions:arguments all:NO];
}

- (NSArray<NSString *> *)applyGlobalOptions:(NSArray<NSString *> *)arguments {
    return [self applyOptions:arguments all:YES];
}

#pragma mark Styles

- (NSString *)style:(NSString *)text codes:(NSString *)codes {
    if (!self.colors || !text.length) return text;
    return [NSString stringWithFormat:@"\033[%@m%@\033[0m", codes, text];
}

- (NSString *)bold:(NSString *)text { return [self style:text codes:@"1"]; }
- (NSString *)dim:(NSString *)text { return [self style:text codes:@"2"]; }
- (NSString *)red:(NSString *)text { return [self style:text codes:@"31"]; }
- (NSString *)green:(NSString *)text { return [self style:text codes:@"32"]; }
- (NSString *)yellow:(NSString *)text { return [self style:text codes:@"33"]; }
- (NSString *)blue:(NSString *)text { return [self style:text codes:@"34"]; }
- (NSString *)magenta:(NSString *)text { return [self style:text codes:@"35"]; }
- (NSString *)cyan:(NSString *)text { return [self style:text codes:@"36"]; }
- (NSString *)gray:(NSString *)text { return [self style:text codes:@"90"]; }

#pragma mark Raw output

- (void)track:(NSString *)text {
    if (!text.length) return;
    @synchronized (self) {
        _wroteAnything = YES;
        NSInteger newlines = 0;
        for (NSInteger i = (NSInteger)text.length - 1; i >= 0 && [text characterAtIndex:(NSUInteger)i] == '\n'; i--) newlines++;
        _trailingNewlines = newlines == (NSInteger)text.length ? _trailingNewlines + newlines : newlines;
    }
}

// Every write goes through here. While a spinner turns, writes happen on its
// queue after clearing its line, so they never interleave with a frame.
- (void)emit:(NSString *)text error:(BOOL)toError {
    if (!text.length) return;
    void (^write)(NSString *) = toError ? self.errorOutput : self.output;
    dispatch_queue_t queue = nil;
    @synchronized (self) {
        queue = _spinner ? _spinnerQueue : nil;
    }
    if (queue) {
        void (^clear)(NSString *) = self.output;
        dispatch_sync(queue, ^{
            clear(@"\r\033[2K");
            write(text);
        });
    } else {
        write(text);
    }
    [self track:text];
}

- (BOOL)quiet {
    return self.verbosity == KamoVerbosityQuiet;
}

- (void)blankLineOn:(BOOL)toError {
    if (!_wroteAnything) {
        [self emit:@"\n" error:toError];
        return;
    }
    while (_trailingNewlines < 2) [self emit:@"\n" error:toError];
}

#pragma mark Output

- (void)write:(NSString *)text {
    if (!self.quiet) [self emit:text error:NO];
}

- (void)line:(NSString *)text {
    [self write:[text stringByAppendingString:@"\n"]];
}

- (void)newLine {
    [self write:@"\n"];
}

- (void)verboseLine:(NSString *)text {
    if (self.verbosity >= KamoVerbosityVerbose) [self line:text];
}

- (void)errorLine:(NSString *)text {
    [self emit:[text stringByAppendingString:@"\n"] error:YES];
}

- (NSString *)badge:(NSString *)label codes:(NSString *)codes {
    return self.colors ? [NSString stringWithFormat:@"\033[%@m %@ \033[0m", codes, label]
                       : [NSString stringWithFormat:@"%@ ", label];
}

// Continuation lines of a multi-line message line up with its first line.
- (NSString *)badgeLine:(NSString *)badge message:(NSString *)message {
    NSString *padding = Repeat(@" ", (NSInteger)(2 + KamoTerminalVisibleLength(badge) + 1));
    NSArray *lines = [message componentsSeparatedByString:@"\n"];
    NSMutableString *text = [NSMutableString stringWithFormat:@"  %@ %@\n", badge, lines.firstObject];
    for (NSUInteger i = 1; i < lines.count; i++) {
        [text appendFormat:@"%@\n", [lines[i] length] ? [padding stringByAppendingString:lines[i]] : @""];
    }
    return text;
}

- (void)badge:(NSString *)label codes:(NSString *)codes message:(NSString *)message error:(BOOL)toError {
    if (!toError && self.quiet) return;
    [self blankLineOn:toError];
    [self emit:[self badgeLine:[self badge:label codes:codes] message:message] error:toError];
    [self emit:@"\n" error:toError];
}

- (void)info:(NSString *)message { [self badge:@"INFO" codes:@"1;37;44" message:message error:NO]; }
- (void)success:(NSString *)message { [self badge:@"DONE" codes:@"1;30;42" message:message error:NO]; }
- (void)warn:(NSString *)message { [self badge:@"WARN" codes:@"1;30;43" message:message error:YES]; }
- (void)error:(NSString *)message { [self badge:@"ERROR" codes:@"1;37;41" message:message error:YES]; }

- (void)action:(NSString *)verb path:(NSString *)path result:(KamoTaskResult)result reason:(NSString *)reason {
    NSString *label = result == KamoTaskDone ? @"DONE:" : result == KamoTaskSkipped ? @"SKIPPED:" : @"ERROR:";
    NSString *padded = [label stringByPaddingToLength:MAX(label.length + 1, (NSUInteger)9) withString:@" " startingAtIndex:0];
    NSString *styled = result == KamoTaskDone ? [self green:padded]
                     : result == KamoTaskSkipped ? [self yellow:padded] : [self red:padded];
    NSString *suffix = reason.length ? [@" " stringByAppendingString:[self gray:[NSString stringWithFormat:@"(%@)", reason]]] : @"";
    NSString *line = [NSString stringWithFormat:@"  %@%@ %@%@", styled, verb, path, suffix];
    if (result == KamoTaskFailed) [self errorLine:line];
    else [self line:line];
}

- (NSString *)rowString:(NSString *)left detail:(NSString *)right {
    NSUInteger used = KamoTerminalVisibleLength(left) + (right.length ? KamoTerminalVisibleLength(right) + 1 : 0);
    NSInteger dots = (NSInteger)self.width - (NSInteger)used - 5;
    if (dots < 2) dots = 2;
    NSString *leader = [self gray:Repeat(@".", dots)];
    return right.length ? [NSString stringWithFormat:@"  %@ %@ %@", left, leader, right]
                        : [NSString stringWithFormat:@"  %@ %@", left, leader];
}

- (void)row:(NSString *)left detail:(NSString *)right {
    [self line:[self rowString:left detail:right]];
}

- (void)section:(NSString *)title detail:(NSString *)right {
    [self line:[self rowString:[self style:title codes:@"1;32"] detail:right]];
}

#pragma mark Boxes

- (NSString *)box:(NSString *)unicode ascii:(NSString *)ascii {
    return self.unicode ? unicode : ascii;
}

- (void)table:(NSArray<NSString *> *)headers rows:(NSArray<NSArray<NSString *> *> *)rows {
    NSUInteger columns = headers.count;
    for (NSArray *row in rows) columns = MAX(columns, row.count);
    if (!columns) return;
    NSMutableArray<NSNumber *> *widths = [NSMutableArray array];
    for (NSUInteger i = 0; i < columns; i++) {
        NSUInteger w = i < headers.count ? KamoTerminalVisibleLength(headers[i]) : 0;
        for (NSArray<NSString *> *row in rows) {
            if (i < row.count) w = MAX(w, KamoTerminalVisibleLength(row[i]));
        }
        [widths addObject:@(w)];
    }
    NSString *h = [self box:@"─" ascii:@"-"];
    NSString *v = [self gray:[self box:@"│" ascii:@"|"]];
    NSString *(^rule)(NSString *, NSString *, NSString *) = ^NSString *(NSString *l, NSString *m, NSString *r) {
        NSMutableString *line = [NSMutableString stringWithString:l];
        for (NSUInteger i = 0; i < columns; i++) {
            [line appendString:Repeat(h, (NSInteger)widths[i].unsignedIntegerValue + 2)];
            [line appendString:i + 1 < columns ? m : r];
        }
        return [@"  " stringByAppendingString:[self gray:line]];
    };
    NSString *(^cells)(NSArray<NSString *> *, BOOL) = ^NSString *(NSArray<NSString *> *row, BOOL header) {
        NSMutableString *line = [NSMutableString stringWithFormat:@"  %@", v];
        for (NSUInteger i = 0; i < columns; i++) {
            NSString *cell = i < row.count ? row[i] : @"";
            if (header) cell = [self bold:cell];
            [line appendFormat:@" %@ %@", PadVisible(cell, widths[i].unsignedIntegerValue), v];
        }
        return line;
    };
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:rule([self box:@"┌" ascii:@"+"], [self box:@"┬" ascii:@"+"], [self box:@"┐" ascii:@"+"])];
    if (headers.count) {
        [lines addObject:cells(headers, YES)];
        [lines addObject:rule([self box:@"├" ascii:@"+"], [self box:@"┼" ascii:@"+"], [self box:@"┤" ascii:@"+"])];
    }
    for (NSArray<NSString *> *row in rows) [lines addObject:cells(row, NO)];
    [lines addObject:rule([self box:@"└" ascii:@"+"], [self box:@"┴" ascii:@"+"], [self box:@"┘" ascii:@"+"])];
    [self line:[lines componentsJoinedByString:@"\n"]];
}

- (void)sticker:(NSArray<NSString *> *)lines title:(NSString *)title {
    NSUInteger inner = title ? KamoTerminalVisibleLength(title) : 0;
    for (NSString *line in lines) inner = MAX(inner, KamoTerminalVisibleLength(line));
    inner += 8;
    NSString *h = [self box:@"─" ascii:@"-"];
    NSString *v = [self gray:[self box:@"│" ascii:@"|"]];
    NSString *(^content)(NSString *) = ^NSString *(NSString *text) {
        return [NSString stringWithFormat:@"  %@%@%@", v, PadVisible([@"    " stringByAppendingString:text], inner), v];
    };
    NSString *(^border)(NSString *, NSString *) = ^NSString *(NSString *l, NSString *r) {
        return [@"  " stringByAppendingString:[self gray:[NSString stringWithFormat:@"%@%@%@", l, Repeat(h, (NSInteger)inner), r]]];
    };
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    [out addObject:border([self box:@"╭" ascii:@"+"], [self box:@"╮" ascii:@"+"])];
    [out addObject:content(@"")];
    if (title) {
        [out addObject:content([self bold:title])];
        [out addObject:content(@"")];
        [out addObject:border([self box:@"├" ascii:@"+"], [self box:@"┤" ascii:@"+"])];
        [out addObject:content(@"")];
    }
    for (NSString *line in lines) [out addObject:content(line)];
    [out addObject:content(@"")];
    [out addObject:border([self box:@"╰" ascii:@"+"], [self box:@"╯" ascii:@"+"])];
    [self line:[out componentsJoinedByString:@"\n"]];
}

#pragma mark Tasks

- (NSArray<NSString *> *)spinnerFrames {
    return self.unicode ? @[@"⠋", @"⠙", @"⠹", @"⠸", @"⠼", @"⠴", @"⠦", @"⠧", @"⠇", @"⠏"]
                        : @[@"|", @"/", @"-", @"\\"];
}

// Runs on the spinner queue.
- (void)drawSpinner {
    KamoTerminalTask *task = nil;
    @synchronized (self) {
        task = _spinnerTask;
    }
    if (!task) return;
    NSArray *frames = [self spinnerFrames];
    NSString *frame = frames[_spinnerFrame++ % frames.count];
    NSString *message = [task currentMessage];
    NSUInteger room = self.width > 8 ? self.width - 8 : self.width;
    NSString *title = Truncate(task.title, room);
    NSString *extra = message.length && title.length + 2 < room
        ? [@" " stringByAppendingString:Truncate(message, room - title.length - 1)] : @"";
    self.output([NSString stringWithFormat:@"\r\033[2K  %@ %@%@", [self cyan:frame], title, [self gray:extra]]);
}

- (KamoTerminalTask *)beginTask:(NSString *)title {
    KamoTerminalTask *task = [[KamoTerminalTask alloc] initWithTitle:title terminal:self];
    if (!self.animated || self.quiet) return task;
    @synchronized (self) {
        if (_spinner) return task;
    }
    if (!_spinnerQueue) _spinnerQueue = dispatch_queue_create("kamo.terminal.spinner", DISPATCH_QUEUE_SERIAL);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _spinnerQueue);
    __weak KamoTerminal *weakSelf = self;
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), 80 * NSEC_PER_MSEC, 10 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        [weakSelf drawSpinner];
    });
    self.output(@"\033[?25l");
    @synchronized (self) {
        _spinnerTask = task;
        _spinnerFrame = 0;
        _spinner = timer;
    }
    dispatch_resume(timer);
    return task;
}

- (void)stopSpinnerFor:(KamoTerminalTask *)task {
    dispatch_source_t timer = nil;
    @synchronized (self) {
        if (_spinnerTask != task) return;
        timer = _spinner;
        _spinner = nil;
        _spinnerTask = nil;
    }
    if (!timer) return;
    dispatch_source_cancel(timer);
    void (^write)(NSString *) = self.output;
    // Waits for a frame being drawn, then clears it.
    dispatch_sync(_spinnerQueue, ^{
        write(@"\r\033[2K\033[?25h");
    });
#if !OS_OBJECT_USE_OBJC
    dispatch_release(timer);
#endif
}

- (void)finishTask:(KamoTerminalTask *)task result:(KamoTaskResult)result {
    [self stopSpinnerFor:task];
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (task.detail.length) [parts addObject:[self gray:task.detail]];
    if (result != KamoTaskSkipped) [parts addObject:[self gray:KamoTerminalFormatDuration([task elapsed])]];
    [parts addObject:result == KamoTaskDone ? [self style:@"DONE" codes:@"1;32"]
                   : result == KamoTaskFailed ? [self style:@"FAIL" codes:@"1;31"]
                                              : [self style:@"SKIPPED" codes:@"1;33"]];
    [self row:task.title detail:[parts componentsJoinedByString:@" "]];
}

- (BOOL)task:(NSString *)title run:(NS_NOESCAPE BOOL (^)(KamoTerminalTask *))block {
    KamoTerminalTask *task = [self beginTask:title];
    BOOL ok = NO;
    @try {
        ok = block(task);
    } @catch (id exception) {
        [task finish:KamoTaskFailed];
        @throw exception; // not a bare @throw: at -O2 on GNUstep it over-releases exception
    }
    [task finish:ok ? KamoTaskDone : KamoTaskFailed];
    return ok;
}

#pragma mark Prompts

- (void)enterRawMode {
    if (self.keyReader || _rawMode || isatty(STDIN_FILENO) != 1) return;
    if (tcgetattr(STDIN_FILENO, &_savedTermios) != 0) return;
    struct termios raw = _savedTermios;
    raw.c_lflag &= ~(tcflag_t)(ICANON | ECHO | ISIG | IEXTEN);
    raw.c_iflag &= ~(tcflag_t)(IXON | ICRNL);
    raw.c_cc[VMIN] = 1;
    raw.c_cc[VTIME] = 0;
    if (tcsetattr(STDIN_FILENO, TCSANOW, &raw) == 0) _rawMode = YES;
}

- (void)leaveRawMode {
    if (!_rawMode) return;
    tcsetattr(STDIN_FILENO, TCSANOW, &_savedTermios);
    _rawMode = NO;
}

static int ReadByte(BOOL more) {
    if (more) {
        struct pollfd fd = {STDIN_FILENO, POLLIN, 0};
        if (poll(&fd, 1, 30) <= 0) return -1;
    }
    unsigned char c;
    return read(STDIN_FILENO, &c, 1) == 1 ? c : -1;
}

- (KamoKey *)readKey {
    if (self.keyReader) return self.keyReader();
    return DecodeKey(^int(BOOL more) {
        return ReadByte(more);
    });
}

typedef NS_ENUM(NSInteger, KamoPromptState) {
    KamoPromptActive,
    KamoPromptSubmitted,
    KamoPromptError,
    KamoPromptCancelled,
};

//  ┌ What is the name of your application? ───────────────────────┐
//  │ blog                                                         │
//  └──────────────────────────────────────────────────────────────┘
- (NSString *)promptFrame:(NSString *)label
                    lines:(NSArray<NSString *> *)lines
                    state:(KamoPromptState)state
                   footer:(NSString *)footer {
    NSUInteger inner = MAX((NSUInteger)60, label.length + 2);
    for (NSString *line in lines) inner = MAX(inner, KamoTerminalVisibleLength(line));
    if (self.width > 8) inner = MIN(inner, self.width - 6);

    NSString *borderCodes = state == KamoPromptError ? @"33" : state == KamoPromptCancelled ? @"31" : @"90";
    NSString *labelCodes = state == KamoPromptActive ? @"36" : borderCodes;
    NSString *h = [self box:@"─" ascii:@"-"];
    NSString *v = [self style:[self box:@"│" ascii:@"|"] codes:borderCodes];
    NSString *title = Truncate(label, inner - 1);

    NSMutableString *frame = [NSMutableString string];
    NSInteger fill = (NSInteger)inner - (NSInteger)title.length;
    [frame appendFormat:@" %@ %@ %@\n",
        [self style:[self box:@"┌" ascii:@"+"] codes:borderCodes],
        [self style:title codes:labelCodes],
        [self style:[Repeat(h, fill) stringByAppendingString:[self box:@"┐" ascii:@"+"]] codes:borderCodes]];
    for (NSString *line in lines) [frame appendFormat:@" %@ %@ %@\n", v, PadVisible(line, inner), v];
    [frame appendFormat:@" %@\n", [self style:[NSString stringWithFormat:@"%@%@%@", [self box:@"└" ascii:@"+"],
        Repeat(h, (NSInteger)inner + 2), [self box:@"┘" ascii:@"+"]] codes:borderCodes]];
    if (footer.length) [frame appendFormat:@"%@\n", footer];
    return frame;
}

- (void)renderFrame:(NSString *)frame previousLines:(NSUInteger *)previousLines {
    NSMutableString *text = [NSMutableString string];
    if (*previousLines) [text appendFormat:@"\033[%luA\r\033[J", (unsigned long)*previousLines];
    [text appendString:frame];
    self.output(text);
    [self track:text];
    *previousLines = [frame componentsSeparatedByString:@"\n"].count - 1;
}

- (void)beginPrompt {
    [self blankLineOn:NO];
    [self enterRawMode];
    self.output(@"\033[?25l");
}

- (void)endPrompt {
    self.output(@"\033[?25h");
    [self leaveRawMode];
    [self emit:@"\n" error:NO];
}

- (NSString *)cursorOn:(NSString *)character {
    return self.colors ? [self style:character codes:@"7"] : @"_";
}

- (NSString *)textLine:(NSString *)value placeholder:(NSString *)placeholder {
    if (value.length) return [value stringByAppendingString:[self cursorOn:@" "]];
    if (placeholder.length && self.colors) {
        NSRange first = [placeholder rangeOfComposedCharacterSequenceAtIndex:0];
        return [[self cursorOn:[placeholder substringWithRange:first]]
                stringByAppendingString:[self gray:[placeholder substringFromIndex:NSMaxRange(first)]]];
    }
    return [self cursorOn:@" "];
}

- (NSString *)footer:(KamoPromptState)state error:(NSString *)error hint:(NSString *)hint {
    NSString *warning = [self box:@"⚠" ascii:@"!"];
    if (state == KamoPromptCancelled) return [self red:[NSString stringWithFormat:@"  %@ Cancelled.", warning]];
    if (state == KamoPromptError) return [self yellow:[NSString stringWithFormat:@"  %@ %@", warning, error]];
    if (state == KamoPromptActive && hint.length) return [self gray:[@"  " stringByAppendingString:hint]];
    return nil;
}

- (NSString *)text:(NSString *)label
       placeholder:(NSString *)placeholder
      defaultValue:(NSString *)defaultValue
              hint:(NSString *)hint
          validate:(NSString *(^)(NSString *))validate {
    if (!self.interactive) return defaultValue;
    [self beginPrompt];
    NSMutableString *value = [NSMutableString stringWithString:defaultValue ?: @""];
    NSUInteger lines = 0;
    NSString *error = nil;
    KamoPromptState state = KamoPromptActive;
    NSString *result = nil;
    while (YES) {
        NSString *content = state == KamoPromptSubmitted ? [self gray:value]
                          : state == KamoPromptCancelled ? [self gray:value]
                          : [self textLine:value placeholder:placeholder];
        [self renderFrame:[self promptFrame:label lines:@[content] state:state footer:[self footer:state error:error hint:hint]]
            previousLines:&lines];
        if (state == KamoPromptSubmitted || state == KamoPromptCancelled) break;

        KamoKey *key = [self readKey];
        switch (key.type) {
            case KamoKeyCancel:
                state = KamoPromptCancelled;
                break;
            case KamoKeyEnter: {
                NSString *trimmed = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                error = validate ? validate(trimmed) : nil;
                if (error) {
                    state = KamoPromptError;
                } else {
                    [value setString:trimmed];
                    result = [trimmed copy];
                    state = KamoPromptSubmitted;
                }
                break;
            }
            case KamoKeyBackspace:
                if (value.length) [value deleteCharactersInRange:[value rangeOfComposedCharacterSequenceAtIndex:value.length - 1]];
                if (state == KamoPromptError) state = KamoPromptActive;
                break;
            case KamoKeyCharacter:
                [value appendString:key.character];
                if (state == KamoPromptError) state = KamoPromptActive;
                break;
            default:
                break;
        }
    }
    [self endPrompt];
    return result;
}

- (NSInteger)select:(NSString *)label options:(NSArray<NSString *> *)options defaultIndex:(NSUInteger)defaultIndex {
    if (!options.count) return -1;
    NSUInteger index = MIN(defaultIndex, options.count - 1);
    if (!self.interactive) return (NSInteger)index;
    [self beginPrompt];
    NSUInteger lines = 0;
    KamoPromptState state = KamoPromptActive;
    NSString *hint = [self box:@"↑/↓ to move, Enter to choose" ascii:@"Up/down to move, Enter to choose"];
    while (YES) {
        NSMutableArray<NSString *> *rows = [NSMutableArray array];
        if (state == KamoPromptActive) {
            for (NSUInteger i = 0; i < options.count; i++) {
                if (i == index) {
                    [rows addObject:[NSString stringWithFormat:@"%@ %@ %@", [self cyan:[self box:@"›" ascii:@">"]],
                                     [self cyan:[self box:@"●" ascii:@"(*)"]], options[i]]];
                } else {
                    [rows addObject:[NSString stringWithFormat:@"  %@ %@", [self gray:[self box:@"○" ascii:@"( )"]],
                                     [self gray:options[i]]]];
                }
            }
        } else {
            [rows addObject:[self gray:options[index]]];
        }
        [self renderFrame:[self promptFrame:label lines:rows state:state footer:[self footer:state error:nil hint:hint]]
            previousLines:&lines];
        if (state != KamoPromptActive) break;

        KamoKey *key = [self readKey];
        if (key.type == KamoKeyCancel) {
            state = KamoPromptCancelled;
        } else if (key.type == KamoKeyEnter) {
            state = KamoPromptSubmitted;
        } else if (key.type == KamoKeyUp || key.type == KamoKeyLeft || [key.character isEqualToString:@"k"]) {
            index = index == 0 ? options.count - 1 : index - 1;
        } else if (key.type == KamoKeyDown || key.type == KamoKeyRight || key.type == KamoKeyTab
                   || [key.character isEqualToString:@"j"]) {
            index = (index + 1) % options.count;
        }
    }
    [self endPrompt];
    return state == KamoPromptSubmitted ? (NSInteger)index : -1;
}

- (NSNumber *)confirm:(NSString *)label defaultValue:(BOOL)defaultValue hint:(NSString *)hint {
    if (!self.interactive) return @(defaultValue);
    [self beginPrompt];
    BOOL value = defaultValue;
    NSUInteger lines = 0;
    KamoPromptState state = KamoPromptActive;
    while (YES) {
        NSString *content;
        if (state == KamoPromptActive) {
            NSString *on = [self green:[self box:@"●" ascii:@"(*)"]];
            NSString *off = [self gray:[self box:@"○" ascii:@"( )"]];
            content = [NSString stringWithFormat:@"%@ %@ %@ %@ %@",
                       value ? on : off, value ? @"Yes" : [self gray:@"Yes"], [self gray:@"/"],
                       value ? off : on, value ? [self gray:@"No"] : @"No"];
        } else {
            content = [self gray:value ? @"Yes" : @"No"];
        }
        [self renderFrame:[self promptFrame:label lines:@[content] state:state footer:[self footer:state error:nil hint:hint]]
            previousLines:&lines];
        if (state != KamoPromptActive) break;

        KamoKey *key = [self readKey];
        NSString *c = key.character.lowercaseString;
        if (key.type == KamoKeyCancel) {
            state = KamoPromptCancelled;
        } else if (key.type == KamoKeyEnter) {
            state = KamoPromptSubmitted;
        } else if ([c isEqualToString:@"y"]) {
            value = YES;
            state = KamoPromptSubmitted;
        } else if ([c isEqualToString:@"n"]) {
            value = NO;
            state = KamoPromptSubmitted;
        } else if (key.type == KamoKeyLeft || key.type == KamoKeyRight || key.type == KamoKeyTab
                   || key.type == KamoKeyUp || key.type == KamoKeyDown
                   || [c isEqualToString:@"h"] || [c isEqualToString:@"l"]) {
            value = !value;
        }
    }
    [self endPrompt];
    return state == KamoPromptSubmitted ? @(value) : nil;
}

@end

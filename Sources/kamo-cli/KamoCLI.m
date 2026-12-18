#import "KamoCLI.h"
#import "KamoCLIBuild.h"
#import "KamoCLIGenerators.h"
#import "KamoCLINew.h"

#include <stdio.h>
#include <unistd.h>

#ifndef KAMO_CLI_VERSION
#define KAMO_CLI_VERSION "0.0.0"
#endif

NSString *KamoCLIVersion(void) {
    return @KAMO_CLI_VERSION;
}

@implementation KamoCLIContext {
    NSDate *_now;
}

- (instancetype)init {
    if ((self = [super init])) {
        _workingDirectory = [NSFileManager defaultManager].currentDirectoryPath;
        _standardOutput = ^(NSString *text) {
            fputs(text.UTF8String, stdout);
            fflush(stdout);
        };
        _standardError = ^(NSString *text) {
            fputs(text.UTF8String, stderr);
            fflush(stderr);
        };
    }
    return self;
}

+ (instancetype)processContext {
    KamoCLIContext *context = [self new];
    context.colors = isatty(STDOUT_FILENO) && !NSProcessInfo.processInfo.environment[@"NO_COLOR"];
    return context;
}

- (NSDate *)now {
    return _now ?: [NSDate date];
}

- (void)setNow:(NSDate *)now {
    _now = now;
}

- (void)print:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    self.standardOutput([text stringByAppendingString:@"\n"]);
}

- (void)printError:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    self.standardError([text stringByAppendingString:@"\n"]);
}

- (void)printStatus:(NSString *)verb path:(NSString *)path {
    NSString *code = @"32";
    if ([verb isEqualToString:@"exists"]) code = @"31";
    else if ([verb isEqualToString:@"overwrite"] || [verb isEqualToString:@"update"]) code = @"33";
    NSString *padded = [verb stringByPaddingToLength:MAX(verb.length, 9) withString:@" " startingAtIndex:0];
    [self print:@"  %@ %@", [self color:code text:padded], path];
}

- (NSString *)color:(NSString *)code text:(NSString *)text {
    return self.colors ? [NSString stringWithFormat:@"\033[%@m%@\033[0m", code, text] : text;
}

- (NSString *)resolvePath:(NSString *)path {
    NSString *expanded = path.stringByExpandingTildeInPath;
    if (!expanded.isAbsolutePath) expanded = [self.workingDirectory stringByAppendingPathComponent:expanded];
    expanded = expanded.stringByStandardizingPath;
    // GNUstep can keep a trailing slash ("/src/"); Apple's Foundation does not.
    while (expanded.length > 1 && [expanded hasSuffix:@"/"]) expanded = [expanded substringToIndex:expanded.length - 1];
    return expanded;
}

@end

@implementation KamoCLICommand

- (instancetype)init {
    if ((self = [super init])) {
        _name = @"";
        _group = @"";
        _summary = @"";
        _usage = @"";
        _options = @[];
        _handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) { return 0; };
    }
    return self;
}

@end

static KamoCLICommand *HelpCommand(void);
static KamoCLICommand *VersionCommand(void);

NSArray<KamoCLICommand *> *KamoCLIAllCommands(void) {
    static NSArray *commands;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *all = [NSMutableArray array];
        [all addObjectsFromArray:KamoCLIProjectCommands()];
        [all addObjectsFromArray:KamoCLIBuildCommands()];
        [all addObjectsFromArray:KamoCLIGeneratorCommands()];
        [all addObject:HelpCommand()];
        [all addObject:VersionCommand()];
        commands = all;
    });
    return commands;
}

KamoCLICommand *KamoCLICommandNamed(NSString *name) {
    for (KamoCLICommand *command in KamoCLIAllCommands()) {
        if ([command.name isEqualToString:name]) return command;
    }
    return nil;
}

#pragma mark Help

static NSString *Pad(NSString *text, NSUInteger width) {
    return [text stringByPaddingToLength:MAX(text.length, width) withString:@" " startingAtIndex:0];
}

static void PrintGlobalHelp(KamoCLIContext *context) {
    NSMutableString *help = [NSMutableString string];
    [help appendFormat:@"kamo %@ - the Kamo framework command line\n\n", KamoCLIVersion()];
    [help appendString:@"Usage:\n  kamo <command> [arguments] [options]\n  kamo help <command>\n"];

    NSMutableArray<NSString *> *groups = [NSMutableArray array];
    for (KamoCLICommand *command in KamoCLIAllCommands()) {
        if (command.group.length && ![groups containsObject:command.group]) [groups addObject:command.group];
    }
    for (NSString *group in groups) {
        [help appendFormat:@"\n%@:\n", group];
        for (KamoCLICommand *command in KamoCLIAllCommands()) {
            if (![command.group isEqualToString:group]) continue;
            [help appendFormat:@"  %@ %@\n", Pad(command.name, 20), command.summary];
        }
    }
    [help appendString:@"\nOther commands containing ':' are passed to the app binary (commands registered by the app).\n"];
    [help appendString:@"Options: -h, --help (also after any command), -v, --version"];
    [context print:@"%@", help];
}

static void PrintCommandHelp(KamoCLIContext *context, KamoCLICommand *command) {
    NSMutableString *help = [NSMutableString string];
    [help appendFormat:@"%@\n\nUsage:\n  kamo %@%@%@\n", command.summary, command.name,
                       command.usage.length ? @" " : @"", command.usage];
    if (command.options.count) {
        [help appendString:@"\nOptions:\n"];
        for (KamoCLIOption *option in command.options) {
            NSString *flags = option.shortName
                ? [NSString stringWithFormat:@"-%@, --%@", option.shortName, option.name]
                : [NSString stringWithFormat:@"    --%@", option.name];
            if (option.valueName) flags = [flags stringByAppendingFormat:@" <%@>", option.valueName];
            [help appendFormat:@"  %@ %@\n", Pad(flags, 24), option.summary];
        }
    }
    if (command.details.length) [help appendFormat:@"\n%@\n", command.details];
    [context print:@"%@", [help stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
}

static KamoCLICommand *HelpCommand(void) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = @"help";
    command.summary = @"Show help for kamo or for a command";
    command.usage = @"[command]";
    command.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        if (!arguments.positional.count) {
            PrintGlobalHelp(context);
            return 0;
        }
        KamoCLICommand *target = KamoCLICommandNamed(arguments.positional[0]);
        if (!target) {
            [context printError:@"Unknown command '%@'. Run `kamo help` to list commands.", arguments.positional[0]];
            return 2;
        }
        PrintCommandHelp(context, target);
        return 0;
    };
    return command;
}

static KamoCLICommand *VersionCommand(void) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = @"version";
    command.summary = @"Print the kamo version";
    command.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        [context print:@"kamo %@", KamoCLIVersion()];
        return 0;
    };
    return command;
}

#pragma mark Dispatch

// Closest command name, to suggest on typos (Levenshtein distance <= 2).
static NSString *Suggestion(NSString *name) {
    NSString *best = nil;
    NSUInteger bestDistance = 3;
    for (KamoCLICommand *command in KamoCLIAllCommands()) {
        NSString *candidate = command.name;
        NSUInteger n = name.length, m = candidate.length;
        NSUInteger *row = calloc(m + 1, sizeof(NSUInteger));
        for (NSUInteger j = 0; j <= m; j++) row[j] = j;
        for (NSUInteger i = 1; i <= n; i++) {
            NSUInteger previous = row[0];
            row[0] = i;
            for (NSUInteger j = 1; j <= m; j++) {
                NSUInteger saved = row[j];
                NSUInteger cost = [name characterAtIndex:i - 1] == [candidate characterAtIndex:j - 1] ? 0 : 1;
                row[j] = MIN(MIN(row[j] + 1, row[j - 1] + 1), previous + cost);
                previous = saved;
            }
        }
        NSUInteger distance = row[m];
        free(row);
        if (distance < bestDistance) {
            bestDistance = distance;
            best = candidate;
        }
    }
    return best;
}

static BOOL IsHelpFlag(NSString *arg) {
    return [arg isEqualToString:@"--help"] || [arg isEqualToString:@"-h"];
}

int KamoCLIMain(NSArray<NSString *> *arguments, KamoCLIContext *context) {
    if (!arguments.count || IsHelpFlag(arguments[0])) {
        PrintGlobalHelp(context);
        return arguments.count ? 0 : 2;
    }
    NSString *name = arguments[0];
    if ([name isEqualToString:@"--version"] || [name isEqualToString:@"-v"]) name = @"version";
    NSArray<NSString *> *rest = [arguments subarrayWithRange:NSMakeRange(1, arguments.count - 1)];

    KamoCLICommand *command = KamoCLICommandNamed(name);
    if (!command) {
        // Commands the app registers itself (e.g. "cache:clear") are run by the app.
        if ([name rangeOfString:@":"].location != NSNotFound && ![name hasPrefix:@"make:"] && ![name hasPrefix:@"key:"]) {
            return KamoCLIForwardToApp(context, arguments);
        }
        NSString *suggestion = Suggestion(name);
        [context printError:@"Unknown command '%@'.%@ Run `kamo help` to list commands.", name,
                            suggestion ? [NSString stringWithFormat:@" Did you mean `kamo %@`?", suggestion] : @""];
        return 2;
    }

    if (rest.count == 1 && IsHelpFlag(rest[0])) {
        PrintCommandHelp(context, command);
        return 0;
    }

    KamoCLIArguments *parsed;
    if (command.passthrough) {
        parsed = [KamoCLIArguments parse:[@[@"--"] arrayByAddingObjectsFromArray:rest] options:@[] error:NULL];
    } else {
        NSError *error = nil;
        for (NSString *arg in rest) {
            if (IsHelpFlag(arg)) {
                PrintCommandHelp(context, command);
                return 0;
            }
        }
        parsed = [KamoCLIArguments parse:rest options:command.options error:&error];
        if (!parsed) {
            [context printError:@"%@ See `kamo %@ --help`.", error.localizedDescription, command.name];
            return 2;
        }
    }
    return command.handler(context, parsed);
}

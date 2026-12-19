#import "KamoCLI.h"
#import "KamoCLIAbout.h"
#import "KamoCLIBuild.h"
#import "KamoCLIGenerators.h"
#import "KamoCLINew.h"
#import "KamoCLIProject.h"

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
        _terminal = [KamoTerminal new];
    }
    return self;
}

+ (instancetype)processContext {
    KamoCLIContext *context = [self new];
    context.terminal = [KamoTerminal processTerminal];
    return context;
}

- (void (^)(NSString *))standardOutput { return self.terminal.output; }
- (void)setStandardOutput:(void (^)(NSString *))standardOutput { self.terminal.output = standardOutput; }
- (void (^)(NSString *))standardError { return self.terminal.errorOutput; }
- (void)setStandardError:(void (^)(NSString *))standardError { self.terminal.errorOutput = standardError; }
- (BOOL)colors { return self.terminal.colors; }
- (void)setColors:(BOOL)colors { self.terminal.colors = colors; }
- (BOOL)interactive { return self.terminal.interactive; }
- (void)setInteractive:(BOOL)interactive { self.terminal.interactive = interactive; }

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
    [self.terminal line:text];
}

- (void)printError:(NSString *)format, ... {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    [self.terminal error:text];
}

- (void)printStatus:(NSString *)verb path:(NSString *)path {
    BOOL exists = [verb isEqualToString:@"exists"];
    [self.terminal action:exists ? @"create" : verb path:path
                   result:exists ? KamoTaskSkipped : KamoTaskDone
                   reason:exists ? @"already exists" : nil];
}

- (NSString *)color:(NSString *)code text:(NSString *)text {
    return [self.terminal style:text codes:code];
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
static KamoCLICommand *ListCommand(void);
static KamoCLICommand *VersionCommand(void);

NSArray<KamoCLICommand *> *KamoCLIAllCommands(void) {
    static NSArray *commands;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *all = [NSMutableArray array];
        [all addObjectsFromArray:KamoCLIProjectCommands()];
        [all addObjectsFromArray:KamoCLIBuildCommands()];
        [all addObjectsFromArray:KamoCLIGeneratorCommands()];
        [all addObject:KamoCLIAboutCommand()];
        [all addObject:HelpCommand()];
        [all addObject:ListCommand()];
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

NSArray<NSString *> *KamoCLISuggestions(NSString *name, NSArray<NSString *> *extraNames) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (KamoCLICommand *command in KamoCLIAllCommands()) {
        if (command.group.length) [names addObject:command.name];
    }
    for (NSString *extra in extraNames) {
        if (![names containsObject:extra]) [names addObject:extra];
    }
    return KamoTerminalSuggestions(name, names);
}

#pragma mark Help

// The options every command understands, as shown in help.
static NSArray<NSArray<NSString *> *> *GlobalOptionRows(void) {
    return @[
        @[@"-h, --help", @"Display help for the given command"],
        @[@"-q, --quiet", @"Only print errors"],
        @[@"-V, --version", @"Display the kamo version"],
        @[@"    --ansi|--no-ansi", @"Force (or disable --no-ansi) colored output"],
        @[@"-n, --no-interaction", @"Do not ask any interactive question"],
        @[@"-v|vv, --verbose", @"Increase the verbosity of messages"],
    ];
}

static NSString *Pad(NSString *text, NSUInteger width) {
    NSUInteger visible = KamoTerminalVisibleLength(text);
    if (visible >= width) return text;
    return [text stringByAppendingString:[@"" stringByPaddingToLength:width - visible withString:@" " startingAtIndex:0]];
}

static NSString *Namespace(NSString *name) {
    NSRange colon = [name rangeOfString:@":"];
    return colon.location == NSNotFound ? @"" : [name substringToIndex:colon.location];
}

static NSString *OptionFlags(KamoCLIOption *option) {
    NSString *flags = option.shortName
        ? [NSString stringWithFormat:@"-%@, --%@", option.shortName, option.name]
        : [NSString stringWithFormat:@"    --%@", option.name];
    if (option.valueName) flags = [flags stringByAppendingFormat:@"=<%@>", option.valueName];
    return flags;
}

static void AppendOptionRows(NSMutableString *help, KamoTerminal *t, NSArray<NSArray<NSString *> *> *rows, NSUInteger width) {
    for (NSArray<NSString *> *row in rows) {
        [help appendFormat:@"  %@  %@\n", Pad([t green:row[0]], width), row[1]];
    }
}

// `kamo list`: Artisan-style, commands grouped by namespace. App commands
// (from an existing build) are listed with the built-in ones.
static void PrintList(KamoCLIContext *context, NSString *onlyNamespace, BOOL raw) {
    KamoTerminal *t = context.terminal;
    NSMutableDictionary<NSString *, NSString *> *summaries = [NSMutableDictionary dictionary];
    for (KamoCLICommand *command in KamoCLIAllCommands()) {
        if (command.group.length) summaries[command.name] = command.summary;
    }
    NSString *root = KamoCLIFindProjectRoot(context.workingDirectory);
    if (root) {
        NSDictionary<NSString *, NSString *> *appCommands = KamoCLIAppCommands(root);
        for (NSString *name in appCommands) {
            if (!summaries[name]) summaries[name] = appCommands[name];
        }
    }

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *name in [summaries.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        if (!onlyNamespace.length || [Namespace(name) isEqualToString:onlyNamespace]) [names addObject:name];
    }

    if (raw) {
        for (NSString *name in names) [t line:[NSString stringWithFormat:@"%@\t%@", name, summaries[name]]];
        return;
    }

    NSUInteger width = 0;
    for (NSString *name in names) width = MAX(width, name.length);
    for (NSArray *row in GlobalOptionRows()) width = MAX(width, [row[0] length]);

    NSMutableString *help = [NSMutableString string];
    [help appendFormat:@"Kamo Framework %@\n\n", [t green:KamoCLIVersion()]];
    [help appendFormat:@"%@\n  kamo <command> [options] [arguments]\n\n", [t yellow:@"Usage:"]];
    [help appendFormat:@"%@\n", [t yellow:@"Options:"]];
    AppendOptionRows(help, t, GlobalOptionRows(), width);

    [help appendFormat:@"\n%@\n", [t yellow:onlyNamespace.length
        ? [NSString stringWithFormat:@"Available commands for the \"%@\" namespace:", onlyNamespace]
        : @"Available commands:"]];
    // Commands without a namespace first, then one block per namespace.
    NSMutableArray<NSString *> *namespaces = [NSMutableArray arrayWithObject:@""];
    for (NSString *name in names) {
        NSString *ns = Namespace(name);
        if (![namespaces containsObject:ns]) [namespaces addObject:ns];
    }
    for (NSString *ns in namespaces) {
        if (ns.length && !onlyNamespace.length) [help appendFormat:@" %@\n", [t yellow:ns]];
        for (NSString *name in names) {
            if (![Namespace(name) isEqualToString:ns]) continue;
            [help appendFormat:@"  %@  %@\n", Pad([t green:name], width), summaries[name]];
        }
    }
    [t write:help];
}

static void PrintCommandHelp(KamoCLIContext *context, KamoCLICommand *command) {
    KamoTerminal *t = context.terminal;
    NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
    for (KamoCLIOption *option in command.options) [rows addObject:@[OptionFlags(option), option.summary]];
    if (command.passthrough) {
        [rows addObject:@[@"-h, --help", @"Display help for the given command"]];
    } else {
        [rows addObjectsFromArray:GlobalOptionRows()];
    }
    NSUInteger width = 0;
    for (NSArray *row in rows) width = MAX(width, [row[0] length]);

    NSMutableString *help = [NSMutableString string];
    [help appendFormat:@"%@\n  %@\n\n", [t yellow:@"Description:"], command.summary];
    [help appendFormat:@"%@\n  kamo %@%@%@\n\n", [t yellow:@"Usage:"], command.name,
                       command.usage.length ? @" " : @"", command.usage];
    [help appendFormat:@"%@\n", [t yellow:@"Options:"]];
    AppendOptionRows(help, t, rows, width);
    NSString *details = command.details;
    if (command.passthrough) {
        details = [(details ?: @"") stringByAppendingString:
            @"\nGlobal options (-q, -v, --no-ansi...) go before the command name: kamo -q migration:run."];
    }
    if (details.length) {
        [help appendFormat:@"\n%@\n", [t yellow:@"Help:"]];
        for (NSString *line in [details componentsSeparatedByString:@"\n"]) [help appendFormat:@"  %@\n", line];
    }
    [t write:help];
}

// `kamo help <name>`: a built-in command, else one the app registers (as
// listed by its last build).
static int PrintHelpFor(KamoCLIContext *context, NSString *name) {
    KamoCLICommand *target = KamoCLICommandNamed(name);
    NSDictionary<NSString *, NSString *> *appCommands = @{};
    if (!target) {
        NSString *root = KamoCLIFindProjectRoot(context.workingDirectory);
        if (root) appCommands = KamoCLIAppCommands(root);
        if (appCommands[name]) target = KamoCLIAppCommand(name, appCommands[name]);
    }
    if (!target) {
        NSArray *suggestions = KamoCLISuggestions(name, appCommands.allKeys);
        [context.terminal error:[NSString stringWithFormat:@"Command \"%@\" is not defined.%@", name,
            suggestions.count ? [NSString stringWithFormat:@" Did you mean \"%@\"?", suggestions[0]]
                              : @" Run `kamo list` to see every command."]];
        return 2;
    }
    PrintCommandHelp(context, target);
    return 0;
}

static KamoCLICommand *HelpCommand(void) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = @"help";
    command.group = @"Other";
    command.summary = @"Display help for a command";
    command.usage = @"[command]";
    command.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        if (!arguments.positional.count) {
            PrintList(context, nil, NO);
            return 0;
        }
        return PrintHelpFor(context, arguments.positional[0]);
    };
    return command;
}

static KamoCLICommand *ListCommand(void) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = @"list";
    command.group = @"Other";
    command.summary = @"List commands";
    command.usage = @"[namespace] [--raw]";
    command.details = @"`kamo list make` shows the make:* commands only. Inside an application that was\n"
                      @"already built, the commands it registers are listed too.";
    command.options = @[[KamoCLIOption flag:@"raw" summary:@"One \"name<TAB>summary\" line per command, for scripts"]];
    command.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        if (arguments.positional.count > 1) {
            [context.terminal error:@"kamo list takes at most one namespace."];
            return 2;
        }
        PrintList(context, arguments.positional.firstObject, [arguments flag:@"raw"]);
        return 0;
    };
    return command;
}

static KamoCLICommand *VersionCommand(void) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = @"version";
    command.group = @"Other";
    command.summary = @"Print the kamo version";
    command.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        context.terminal.output([NSString stringWithFormat:@"kamo %@\n", KamoCLIVersion()]);
        return 0;
    };
    return command;
}

#pragma mark Dispatch

static BOOL IsHelpFlag(NSString *arg) {
    return [arg isEqualToString:@"--help"] || [arg isEqualToString:@"-h"];
}

static BOOL IsVersionFlag(NSString *arg) {
    return [arg isEqualToString:@"--version"] || [arg isEqualToString:@"-V"];
}

// -h / --help before `--`.
static BOOL AsksForHelp(NSArray<NSString *> *arguments) {
    for (NSString *arg in arguments) {
        if ([arg isEqualToString:@"--"]) return NO;
        if (IsHelpFlag(arg)) return YES;
    }
    return NO;
}

static int RunCommand(KamoCLIContext *context, KamoCLICommand *command, NSArray<NSString *> *rest) {
    if (command.passthrough && AsksForHelp(rest)) {
        PrintCommandHelp(context, command);
        return 0;
    }
    KamoCLIArguments *parsed;
    if (command.passthrough) {
        parsed = [KamoCLIArguments parse:[@[@"--"] arrayByAddingObjectsFromArray:rest] options:@[] error:NULL];
    } else {
        rest = [context.terminal applyGlobalOptions:rest];
        for (NSString *arg in rest) {
            if ([arg isEqualToString:@"--"]) break;
            if (IsHelpFlag(arg)) {
                PrintCommandHelp(context, command);
                return 0;
            }
        }
        NSError *error = nil;
        parsed = [KamoCLIArguments parse:rest options:command.options error:&error];
        if (!parsed) {
            [context printError:@"%@ See `kamo %@ --help`.", error.localizedDescription, command.name];
            return 2;
        }
    }
    return command.handler(context, parsed);
}

// An unknown name: offer close built-in commands (and run the chosen one when
// interactive), or hand it to the application, which may have registered it.
static int UnknownCommand(KamoCLIContext *context, NSString *name, NSArray<NSString *> *rest) {
    KamoTerminal *t = context.terminal;
    NSString *root = KamoCLIFindProjectRoot(context.workingDirectory);
    NSDictionary<NSString *, NSString *> *appCommands = root ? KamoCLIAppCommands(root) : @{};
    NSArray<NSString *> *arguments = [@[name] arrayByAddingObjectsFromArray:rest];
    if (appCommands[name]) {
        if (AsksForHelp(rest)) {
            PrintCommandHelp(context, KamoCLIAppCommand(name, appCommands[name]));
            return 0;
        }
        return KamoCLIForwardToApp(context, arguments);
    }

    NSArray<NSString *> *suggestions = KamoCLISuggestions(name, appCommands.allKeys);
    NSArray<NSString *> *builtinSuggestions = KamoCLISuggestions(name, @[]);
    // Commands the app registers itself (e.g. "cache:clear", or another
    // "db:" command) are run by the app, unless the name looks like a typo of
    // a built-in one ("migraton:run", "make:modle"). Inside an app, unknown
    // names without a colon go to the app too when nothing built-in is close.
    NSString *namespace = Namespace(name);
    BOOL forward;
    if (namespace.length) {
        BOOL knownNamespace = NO;
        for (KamoCLICommand *command in KamoCLIAllCommands()) {
            if ([Namespace(command.name) isEqualToString:namespace]) knownNamespace = YES;
        }
        BOOL cliOnly = [@[@"make", @"key"] containsObject:namespace];
        forward = !cliOnly && (knownNamespace || !builtinSuggestions.count);
    } else {
        forward = root && !builtinSuggestions.count;
    }
    if (forward) return KamoCLIForwardToApp(context, arguments);

    if (t.interactive && suggestions.count == 1) {
        NSNumber *run = [t confirm:[NSString stringWithFormat:@"Command \"%@\" is not defined. Run \"%@\" instead?", name, suggestions[0]]
                      defaultValue:NO hint:nil];
        if (run.boolValue) return KamoCLIMain([@[suggestions[0]] arrayByAddingObjectsFromArray:rest], context);
        return 2;
    }
    if (t.interactive && suggestions.count > 1) {
        NSInteger choice = [t select:[NSString stringWithFormat:@"Command \"%@\" is not defined. Did you mean one of these?", name]
                             options:suggestions defaultIndex:0];
        if (choice >= 0) return KamoCLIMain([@[suggestions[(NSUInteger)choice]] arrayByAddingObjectsFromArray:rest], context);
        return 2;
    }

    if (suggestions.count == 1) {
        [t error:[NSString stringWithFormat:@"Command \"%@\" is not defined. Did you mean \"%@\"?", name, suggestions[0]]];
    } else if (suggestions.count > 1) {
        NSMutableString *message = [NSMutableString stringWithFormat:@"Command \"%@\" is not defined. Did you mean one of these?\n", name];
        for (NSString *suggestion in suggestions) [message appendFormat:@"\n%@ %@", [t gray:t.unicode ? @"⇂" : @"-"], suggestion];
        [t error:message];
    } else {
        [t error:[NSString stringWithFormat:@"Command \"%@\" is not defined. Run `kamo list` to see every command.", name]];
    }
    return 2;
}

int KamoCLIMain(NSArray<NSString *> *arguments, KamoCLIContext *context) {
    KamoTerminal *t = context.terminal;
    // `kamo -v` alone has always printed the version; elsewhere -v is --verbose.
    if (arguments.count == 1 && [arguments[0] isEqualToString:@"-v"]) arguments = @[@"version"];

    // Options before the command name.
    NSUInteger index = 0;
    BOOL help = NO, version = NO;
    while (index < arguments.count && [arguments[index] hasPrefix:@"-"] && arguments[index].length > 1) {
        NSString *arg = arguments[index++];
        if (IsHelpFlag(arg)) help = YES;
        else if (IsVersionFlag(arg)) version = YES;
        else if ([t applyGlobalOptions:@[arg]].count) {
            [t error:[NSString stringWithFormat:@"Unknown option \"%@\". Run `kamo list` to see the global options.", arg]];
            return 2;
        }
    }
    NSString *name = index < arguments.count ? arguments[index] : nil;
    NSArray<NSString *> *rest = name ? [arguments subarrayWithRange:NSMakeRange(index + 1, arguments.count - index - 1)] : @[];

    if (version) return KamoCLIMain(@[@"version"], context);
    if (!name) {
        PrintList(context, nil, NO);
        return help ? 0 : 2;
    }
    KamoCLICommand *command = KamoCLICommandNamed(name);
    if (help) return PrintHelpFor(context, name);
    if (!command) return UnknownCommand(context, name, rest);
    return RunCommand(context, command, rest);
}

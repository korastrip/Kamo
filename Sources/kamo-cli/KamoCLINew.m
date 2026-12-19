#import "KamoCLINew.h"
#import "KamoCLIAbout.h"
#import "KamoCLIBuild.h"
#import "KamoCLIEnvFile.h"
#import "KamoCLIProcess.h"
#import "KamoCLIGenerators.h"
#import "KamoCLINames.h"
#import "KamoCLITemplates.h"

#include <unistd.h>

@implementation KamoCLINewOptions

- (instancetype)init {
    if ((self = [super init])) {
        _name = @"app";
        _kamoRef = @"main";
        _appKey = @"";
        _date = [NSDate date];
    }
    return self;
}

@end

BOOL KamoCLIIsValidAppName(NSString *name) {
    if (!name.length) return NO;
    NSCharacterSet *letters = [NSCharacterSet characterSetWithCharactersInString:
                               @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"];
    NSMutableCharacterSet *allowed = [letters mutableCopy];
    [allowed addCharactersInString:@"0123456789_-"];
    return [letters characterIsMember:[name characterAtIndex:0]]
        && [name rangeOfCharacterFromSet:allowed.invertedSet].location == NSNotFound;
}

// "my-blog" -> "My Blog".
static NSString *AppTitle(NSString *name) {
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *word in KamoCLIWords(name)) {
        [words addObject:[[[word substringToIndex:1] uppercaseString] stringByAppendingString:[word substringFromIndex:1]]];
    }
    return words.count ? [words componentsJoinedByString:@" "] : name;
}

// Template paths encode what a file system or the embedder would not keep:
// "dot-env.example" -> ".env.example", "TIMESTAMP" -> the migration timestamp.
static NSString *OutputPath(NSString *templatePath, NSString *timestamp) {
    NSString *file = templatePath.lastPathComponent;
    if ([file hasPrefix:@"dot-"]) file = [@"." stringByAppendingString:[file substringFromIndex:4]];
    file = [file stringByReplacingOccurrencesOfString:@"TIMESTAMP" withString:timestamp];
    NSString *dir = templatePath.stringByDeletingLastPathComponent;
    return dir.length ? [dir stringByAppendingPathComponent:file] : file;
}

NSArray<KamoCLIFile *> *KamoCLINewProjectFiles(KamoCLINewOptions *options) {
    NSString *timestamp = KamoCLIMigrationTimestamp(options.date);
    NSMutableDictionary<NSString *, NSString *> *values = [@{
        @"name": options.name,
        @"title": AppTitle(options.name),
        @"kamoPath": options.kamoPath ?: @"",
        @"kamoRef": options.kamoRef,
        @"timestamp": timestamp,
        @"appKey": @"",
    } mutableCopy];

    NSMutableArray<KamoCLIFile *> *files = [NSMutableArray array];
    for (NSString *name in KamoCLITemplateNames(@"new/")) {
        NSString *relative = [name substringFromIndex:4];
        NSString *contents = KamoCLIRenderTemplate(KamoCLITemplate(name), values);
        [files addObject:[KamoCLIFile fileWithPath:OutputPath(relative, timestamp) contents:contents]];
        if ([relative isEqualToString:@"dot-env.example"]) {
            values[@"appKey"] = options.appKey;
            NSString *env = KamoCLIRenderTemplate(KamoCLITemplate(name), values);
            env = [env stringByReplacingOccurrencesOfString:@"# Copy to .env and fill in. " withString:@"# "];
            values[@"appKey"] = @"";
            [files addObject:[KamoCLIFile fileWithPath:@".env" contents:env]];
        }
    }
    return files;
}

// Resolves "." and ".." without touching the file system:
// -stringByStandardizingPath drops "/private" from paths that exist on macOS,
// so an existing and a not-yet-created path under /private/tmp would differ.
static NSArray<NSString *> *KamoCLILexicalComponents(NSString *path) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in path.pathComponents) {
        if ([part isEqualToString:@"."] || (part.length > 1 && [part hasSuffix:@"/"])) continue;
        if ([part isEqualToString:@".."]) {
            if (parts.count > 1) [parts removeLastObject];
            continue;
        }
        [parts addObject:part];
    }
    return parts;
}

NSString *KamoCLIRelativePath(NSString *from, NSString *to) {
    NSArray<NSString *> *fromParts = KamoCLILexicalComponents(from);
    NSArray<NSString *> *toParts = KamoCLILexicalComponents(to);
    NSUInteger common = 0;
    while (common < fromParts.count && common < toParts.count
           && [fromParts[common] isEqualToString:toParts[common]]) {
        common++;
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSUInteger i = common; i < fromParts.count; i++) {
        if (![fromParts[i] isEqualToString:@"/"]) [parts addObject:@".."];
    }
    [parts addObjectsFromArray:[toParts subarrayWithRange:NSMakeRange(common, toParts.count - common)]];
    return parts.count ? [parts componentsJoinedByString:@"/"] : @".";
}

#pragma mark new

static void PrintLogo(KamoTerminal *t) {
    NSArray *logo = @[
        @" _",
        @"| | ____ _ _ __ ___   ___",
        @"| |/ / _` | '_ ` _ \\ / _ \\",
        @"|   < (_| | | | | | | (_) |",
        @"|_|\\_\\__,_|_| |_| |_|\\___/",
    ];
    [t newLine];
    for (NSString *line in logo) [t line:[@"  " stringByAppendingString:[t style:line codes:@"1;35"]]];
    [t line:[NSString stringWithFormat:@"  %@", [t gray:[NSString stringWithFormat:@"Objective-C web framework, v%@", KamoCLIVersion()]]]];
}

// --flag / --no-flag, or nil when neither is given.
static NSNumber *Toggle(KamoCLIArguments *arguments, NSString *name) {
    if ([arguments flag:name]) return @YES;
    if ([arguments flag:[@"no-" stringByAppendingString:name]]) return @NO;
    return nil;
}

// A quiet child process: output to a temporary log, returned on failure.
static int RunQuietly(NSArray<NSString *> *command, NSString *directory, NSString **output) {
    NSString *log = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"kamo-new-%d.log", (int)getpid()]];
    NSError *error = nil;
    int code = KamoCLIRun(command, directory, log, &error);
    if (output) {
        *output = code < 0 ? error.localizedDescription
                           : [NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:NULL];
    }
    [[NSFileManager defaultManager] removeItemAtPath:log error:NULL];
    return code;
}

static BOOL InitializeGit(KamoTerminal *t, NSString *target) {
    return [t task:@"Initializing a git repository" run:^BOOL(KamoTerminalTask *task) {
        NSString *output = nil;
        if (RunQuietly(@[@"git", @"rev-parse", @"--is-inside-work-tree"], target, NULL) == 0) {
            task.detail = @"already in a repository";
            return YES;
        }
        if (RunQuietly(@[@"git", @"init", @"-q"], target, &output) != 0
            || RunQuietly(@[@"git", @"add", @"-A"], target, &output) != 0) {
            [t errorLine:[output stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
            return NO;
        }
        if (RunQuietly(@[@"git", @"commit", @"-q", @"-m", @"Initial commit"], target, &output) != 0) {
            task.detail = @"not committed: no git identity";
        }
        return YES;
    }];
}

static BOOL MigrateNewApp(KamoCLIContext *context, NSString *target) {
    KamoTerminal *t = context.terminal;
    NSString *binary = KamoCLIBuildProject(context, target, NO, YES);
    if (!binary) return NO;
    __block NSString *output = nil;
    BOOL ok = [t task:@"Running migrations" run:^BOOL(KamoTerminalTask *task) {
        return RunQuietly(@[binary, @"migration:run", @"--no-ansi"], target, &output) == 0;
    }];
    if (!ok && output.length) [t errorLine:[output stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
    return ok;
}

static NSString *const NewOptionsUsage =
    @"[--kamo-path <dir>] [--kamo-ref <ref>] [--git|--no-git] [--migrate|--no-migrate] [-f|--force]";

static NSString *NewUsageError(NSString *problem) {
    return [NSString stringWithFormat:@"%@\nUsage: kamo new <name> %@\nSee `kamo new --help` for details.",
                                      problem, NewOptionsUsage];
}

NSString *KamoCLINewBuildHint(NSString *kamoPath, NSString *installedPrefix) {
    if (kamoPath) return [NSString stringWithFormat:@"The first build compiles Kamo from %@ too: about a minute.", kamoPath];
    if (installedPrefix) return nil;
    return @"The first build downloads and compiles Kamo too: about a minute.";
}

static int NewCommand(KamoCLIContext *context, KamoCLIArguments *arguments) {
    KamoTerminal *t = context.terminal;
    if (arguments.positional.count > 1) {
        [t error:NewUsageError(@"kamo new takes one application name.")];
        return 2;
    }
    NSString *given = arguments.positional.firstObject;
    if (t.interactive) PrintLogo(t);
    if (!given) {
        if (!t.interactive) {
            [t error:NewUsageError(@"The application name is missing (it is only asked for on a terminal, without -n).")];
            return 2;
        }
        given = [t text:@"What is the name of your application?"
            placeholder:@"E.g. blog"
           defaultValue:nil
                   hint:@"A directory with this name is created here."
               validate:^NSString *(NSString *value) {
                   if (!value.length) return @"The name is required.";
                   if (!KamoCLIIsValidAppName(value.lastPathComponent)) {
                       return @"Start with a letter, then use letters, digits, '_' or '-'.";
                   }
                   return nil;
               }];
        if (!given) return 1;
    }

    NSString *target = [context resolvePath:given];
    NSString *name = target.lastPathComponent;
    if (!KamoCLIIsValidAppName(name)) {
        [t error:[NSString stringWithFormat:@"Invalid application name '%@': start with a letter, then use letters, digits, '_' or '-'.", name]];
        return 2;
    }

    KamoCLINewOptions *options = [KamoCLINewOptions new];
    options.name = name;
    options.date = context.now;
    if ([arguments value:@"kamo-ref"]) options.kamoRef = [arguments value:@"kamo-ref"];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *kamoPath = [arguments value:@"kamo-path"];
    NSString *resolvedKamoPath = nil;
    if (kamoPath) {
        kamoPath = [context resolvePath:kamoPath];
        if (![fm fileExistsAtPath:[kamoPath stringByAppendingPathComponent:@"Sources/Kamo/Kamo.h"]]) {
            [t error:[NSString stringWithFormat:@"--kamo-path %@ is not a Kamo checkout (Sources/Kamo/Kamo.h is missing).", kamoPath]];
            return 2;
        }
        // A relative --kamo-path stays relative (to the app directory), so the
        // app keeps building from another clone of the same tree.
        NSString *givenPath = [arguments value:@"kamo-path"];
        if (!givenPath.stringByExpandingTildeInPath.isAbsolutePath) {
            NSString *app = given.stringByExpandingTildeInPath;
            if (!app.isAbsolutePath) app = [context.workingDirectory stringByAppendingPathComponent:app];
            options.kamoPath = KamoCLIRelativePath(app, [context.workingDirectory stringByAppendingPathComponent:givenPath]);
        } else {
            options.kamoPath = kamoPath;
        }
        resolvedKamoPath = kamoPath;
    }

    BOOL force = [arguments flag:@"force"];
    BOOL isDirectory = NO;
    if ([fm fileExistsAtPath:target isDirectory:&isDirectory]) {
        if (!isDirectory) {
            [t error:[NSString stringWithFormat:@"%@ exists and is not a directory.", target]];
            return 1;
        }
        NSArray *entries = [fm contentsOfDirectoryAtPath:target error:NULL];
        BOOL empty = entries.count == 0 || (entries.count == 1 && [entries[0] isEqualToString:@".DS_Store"]);
        if (!empty && !force && t.interactive) {
            NSNumber *write = [t confirm:[NSString stringWithFormat:@"%@ is not empty. Create the application in it anyway?", given]
                            defaultValue:NO
                                    hint:@"Files with the same names are overwritten."];
            if (!write) return 1;
            force = write.boolValue;
        }
        if (!empty && !force) {
            [t error:[NSString stringWithFormat:@"%@ already exists and is not empty. Use --force to write into it "
                                                @"(existing files with the same names are overwritten).", target]];
            return 1;
        }
    }

    BOOL hasGit = KamoCLIFindExecutable(@"git") != nil;
    BOOL hasCMake = KamoCLIFindExecutable(@"cmake") != nil;
    NSNumber *git = Toggle(arguments, @"git");
    if (git.boolValue && !hasGit) {
        [t error:@"--git needs git, which was not found in PATH."];
        return 2;
    }
    if (!git) {
        git = hasGit && t.interactive ? [t confirm:@"Initialize a git repository?" defaultValue:YES hint:nil] : @NO;
        if (!git) return 1;
    }
    NSNumber *migrate = Toggle(arguments, @"migrate");
    if (migrate.boolValue && !hasCMake) {
        [t error:@"--migrate needs cmake, which was not found in PATH."];
        return 2;
    }
    NSString *installed = KamoCLIInstalledKamoPrefix();
    if (!migrate) {
        NSString *hint = KamoCLINewBuildHint(resolvedKamoPath ? KamoCLIAbbreviatePath(resolvedKamoPath) : nil, installed);
        migrate = hasCMake && t.interactive ? [t confirm:@"Build the app and run the database migrations?" defaultValue:YES
                                   hint:hint] : @NO;
        if (!migrate) return 1;
    }

    [t newLine];
    __block NSError *error = nil;
    BOOL keyOK = [t task:@"Generating APP_KEY" run:^BOOL(KamoTerminalTask *task) {
        options.appKey = KamoCLIGenerateAppKey(&error);
        return options.appKey != nil;
    }];
    if (!keyOK) {
        [t error:error.localizedDescription];
        return 1;
    }

    // Re-running `new --force` over an app must not add a second users
    // migration under a new timestamp.
    NSMutableArray<KamoCLIFile *> *files = [NSMutableArray array];
    BOOL hasUsersMigration = KamoCLIExistingMigrations(target, @"CreateUsers").count > 0;
    for (KamoCLIFile *file in KamoCLINewProjectFiles(options)) {
        if (hasUsersMigration && [file.path hasPrefix:@"database/migrations/"] && [file.path hasSuffix:@"_CreateUsers.m"]) {
            continue;
        }
        [files addObject:file];
    }
    BOOL written = [t task:@"Creating the application files" run:^BOOL(KamoTerminalTask *task) {
        task.detail = [NSString stringWithFormat:@"%lu files", (unsigned long)files.count];
        return KamoCLIWriteFilesListing(files, target, force, context, t.verbosity >= KamoVerbosityVerbose);
    }];
    if (!written) return 1;

    BOOL ok = YES;
    if (git.boolValue) ok = InitializeGit(t, target);
    BOOL migrated = NO;
    if (ok && migrate.boolValue) {
        migrated = MigrateNewApp(context, target);
        ok = migrated;
    }

    NSString *source = resolvedKamoPath ? [NSString stringWithFormat:@"the checkout in %@", KamoCLIAbbreviatePath(resolvedKamoPath)]
                     : installed ? [NSString stringWithFormat:@"the copy installed in %@", KamoCLIAbbreviatePath(installed)]
                     : [NSString stringWithFormat:@"GitHub (%@), downloaded on the first build", options.kamoRef];
    if (!ok) {
        [t error:[NSString stringWithFormat:@"The application was created in %@, but the last step failed (see above).", given]];
        return 1;
    }

    NSString *prompt = t.unicode ? @"❯" : @">";
    NSMutableArray<NSString *> *steps = [NSMutableArray array];
    [steps addObject:[NSString stringWithFormat:@"%@ cd %@", [t gray:prompt], given]];
    if (!migrated) [steps addObject:[NSString stringWithFormat:@"%@ kamo migration:run", [t gray:prompt]]];
    [steps addObject:[NSString stringWithFormat:@"%@ kamo serve --watch", [t gray:prompt]]];
    [steps addObject:[NSString stringWithFormat:@"%@ Open %@", [t gray:prompt], [t cyan:@"http://localhost:3333"]]];
    [t newLine];
    [t sticker:steps title:[NSString stringWithFormat:@"Your Kamo application %@ is ready!", [t green:name]]];
    [t line:[NSString stringWithFormat:@"\n  %@", [t gray:[NSString stringWithFormat:@"Kamo comes from %@.", source]]]];
    [t newLine];
    return 0;
}

#pragma mark key:generate

static int KeyGenerateCommand(KamoCLIContext *context, KamoCLIArguments *arguments) {
    if (arguments.positional.count) {
        [context printError:@"kamo key:generate takes no arguments. See `kamo key:generate --help`."];
        return 2;
    }
    NSError *error = nil;
    NSString *key = KamoCLIGenerateAppKey(&error);
    if (!key) {
        [context printError:@"%@", error.localizedDescription];
        return 1;
    }
    if ([arguments flag:@"show"]) {
        context.terminal.output([key stringByAppendingString:@"\n"]);
        return 0;
    }

    NSString *root = KamoCLIRequireProjectRoot(context);
    if (!root) return 1;
    NSString *envPath = [root stringByAppendingPathComponent:@".env"];
    NSString *contents = [NSString stringWithContentsOfFile:envPath encoding:NSUTF8StringEncoding error:NULL];
    BOOL created = NO;
    if (!contents) {
        contents = [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@".env.example"]
                                             encoding:NSUTF8StringEncoding
                                                error:NULL] ?: @"";
        created = YES;
    }

    NSString *current = KamoCLIEnvValue(contents, @"APP_KEY");
    if (current.length && ![arguments flag:@"force"]) {
        [context.terminal error:@"APP_KEY is already set in .env. Replacing it logs everyone out and makes encrypted "
                                @"values unreadable; use --force to do it anyway."];
        return 1;
    }

    if (![KamoCLIEnvSetValue(contents, @"APP_KEY", key) writeToFile:envPath atomically:YES
                                                            encoding:NSUTF8StringEncoding error:&error]) {
        [context printError:@"Could not write .env: %@", error.localizedDescription];
        return 1;
    }
    [context printStatus:created ? @"create" : @"update" path:@".env"];
    [context.terminal info:@"Application key set successfully."];
    return 0;
}

NSArray<KamoCLICommand *> *KamoCLIProjectCommands(void) {
    KamoCLICommand *newCommand = [KamoCLICommand new];
    newCommand.name = @"new";
    newCommand.group = @"Project";
    newCommand.summary = @"Create a new application";
    newCommand.usage = [@"[<name>] " stringByAppendingString:NewOptionsUsage];
    newCommand.details = @"Creates <name>/ with routes, middleware, a controller, views, a KamoHTML page, a users\n"
                  @"migration, .env with a fresh APP_KEY, a Dockerfile and a Caddyfile. <name> may be a path;\n"
                  @"its last component names the app and its executable.\n\n"
                  @"On a terminal, kamo asks for the name when it is missing, whether to initialize a git\n"
                  @"repository and whether to build the app and run its migrations. The flags answer these\n"
                  @"questions; with -n (or without a terminal) nothing is asked: no git, no build.\n\n"
                  @"The generated CMakeLists.txt uses the --kamo-path checkout when one was given, else an\n"
                  @"installed Kamo (find_package), else fetches https://github.com/korastrip/Kamo at --kamo-ref.";
    newCommand.options = @[[KamoCLIOption option:@"kamo-path" value:@"dir" summary:@"Build against a local Kamo checkout"],
                    [KamoCLIOption option:@"kamo-ref" value:@"ref" summary:@"Git tag or branch to fetch (default: main)"],
                    [KamoCLIOption flag:@"git" summary:@"Initialize a git repository with a first commit"],
                    [KamoCLIOption flag:@"no-git" summary:@"Do not initialize a git repository"],
                    [KamoCLIOption flag:@"migrate" summary:@"Build the app and run its migrations"],
                    [KamoCLIOption flag:@"no-migrate" summary:@"Do not build the app"],
                    [KamoCLIOption flag:@"force" shortName:@"f" summary:@"Write into a non-empty directory, overwriting files"]];
    newCommand.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        return NewCommand(context, arguments);
    };

    KamoCLICommand *key = [KamoCLICommand new];
    key.name = @"key:generate";
    key.group = @"Project";
    key.summary = @"Generate APP_KEY and write it to .env";
    key.usage = @"[--show] [--force]";
    key.details = @"The key is \"base64:\" followed by 32 random bytes from /dev/urandom, base64-encoded.\n"
                  @"An existing key is kept unless --force is given. A missing .env is created from .env.example.";
    key.options = @[[KamoCLIOption flag:@"show" summary:@"Print a new key instead of writing .env"],
                    [KamoCLIOption flag:@"force" shortName:@"f" summary:@"Replace an existing APP_KEY"]];
    key.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        return KeyGenerateCommand(context, arguments);
    };

    return @[newCommand, key];
}

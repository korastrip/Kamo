#import "KamoCLINew.h"
#import "KamoCLIEnvFile.h"
#import "KamoCLIGenerators.h"
#import "KamoCLINames.h"
#import "KamoCLITemplates.h"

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

static int NewCommand(KamoCLIContext *context, KamoCLIArguments *arguments) {
    if (arguments.positional.count != 1) {
        [context printError:@"Usage: kamo new <name> [--kamo-path <dir>] [--kamo-ref <ref>] [--force]"];
        return 2;
    }
    NSString *target = [context resolvePath:arguments.positional[0]];
    NSString *name = target.lastPathComponent;
    if (!KamoCLIIsValidAppName(name)) {
        [context printError:@"Invalid application name '%@': start with a letter, then use letters, digits, '_' or '-'.", name];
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
            [context printError:@"--kamo-path %@ is not a Kamo checkout (Sources/Kamo/Kamo.h is missing).", kamoPath];
            return 2;
        }
        // A relative --kamo-path stays relative (to the app directory), so the
        // app keeps building from another clone of the same tree.
        NSString *given = [arguments value:@"kamo-path"];
        BOOL relative = !given.stringByExpandingTildeInPath.isAbsolutePath;
        if (relative) {
            NSString *app = arguments.positional[0].stringByExpandingTildeInPath;
            if (!app.isAbsolutePath) app = [context.workingDirectory stringByAppendingPathComponent:app];
            options.kamoPath = KamoCLIRelativePath(app, [context.workingDirectory stringByAppendingPathComponent:given]);
        } else {
            options.kamoPath = kamoPath;
        }
        resolvedKamoPath = kamoPath;
    }

    BOOL force = [arguments flag:@"force"];
    BOOL isDirectory = NO;
    if ([fm fileExistsAtPath:target isDirectory:&isDirectory]) {
        if (!isDirectory) {
            [context printError:@"%@ exists and is not a directory.", target];
            return 1;
        }
        NSArray *entries = [fm contentsOfDirectoryAtPath:target error:NULL];
        BOOL empty = entries.count == 0 || (entries.count == 1 && [entries[0] isEqualToString:@".DS_Store"]);
        if (!empty && !force) {
            [context printError:@"%@ already exists and is not empty. Use --force to write into it "
                                @"(existing files with the same names are overwritten).", target];
            return 1;
        }
    }

    NSError *error = nil;
    options.appKey = KamoCLIGenerateAppKey(&error);
    if (!options.appKey) {
        [context printError:@"%@", error.localizedDescription];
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

    [context print:@"Creating %@ in %@\n", name, target];
    if (!KamoCLIWriteFiles(files, target, force, context)) return 1;

    NSString *source = resolvedKamoPath
        ? [NSString stringWithFormat:@"the checkout in %@", resolvedKamoPath]
        : [NSString stringWithFormat:@"GitHub (%@) unless Kamo is installed", options.kamoRef];
    [context print:@"\n%@ Kamo comes from %@.\n\nNext steps:\n  cd %@\n  kamo migration:run\n  kamo serve --watch\n",
                   [context color:@"32" text:@"Done."], source, arguments.positional[0]];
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
        [context print:@"%@", key];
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
        [context printError:@"APP_KEY is already set in .env. Replacing it logs everyone out and makes encrypted "
                            @"values unreadable; use --force to do it anyway."];
        return 1;
    }

    if (![KamoCLIEnvSetValue(contents, @"APP_KEY", key) writeToFile:envPath atomically:YES
                                                            encoding:NSUTF8StringEncoding error:&error]) {
        [context printError:@"Could not write .env: %@", error.localizedDescription];
        return 1;
    }
    [context printStatus:created ? @"create" : @"update" path:@".env"];
    [context print:@"APP_KEY set."];
    return 0;
}

NSArray<KamoCLICommand *> *KamoCLIProjectCommands(void) {
    KamoCLICommand *newCommand = [KamoCLICommand new];
    newCommand.name = @"new";
    newCommand.group = @"Project";
    newCommand.summary = @"Create a new application";
    newCommand.usage = @"<name> [--kamo-path <dir>] [--kamo-ref <ref>] [--force]";
    newCommand.details = @"Creates <name>/ with routes, middleware, a controller, views, a KamoHTML page, a users\n"
                  @"migration, .env with a fresh APP_KEY, a Dockerfile and a Caddyfile. <name> may be a path;\n"
                  @"its last component names the app and its executable.\n\n"
                  @"The generated CMakeLists.txt uses an installed Kamo (find_package) if there is one, else the\n"
                  @"--kamo-path checkout, else fetches https://github.com/korastrip/Kamo at --kamo-ref.";
    newCommand.options = @[[KamoCLIOption option:@"kamo-path" value:@"dir" summary:@"Build against a local Kamo checkout"],
                    [KamoCLIOption option:@"kamo-ref" value:@"ref" summary:@"Git tag or branch to fetch (default: main)"],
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

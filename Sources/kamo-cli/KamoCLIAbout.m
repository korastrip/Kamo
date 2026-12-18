#import "KamoCLIAbout.h"
#import "KamoCLIBuild.h"
#import "KamoCLIEnvFile.h"
#import "KamoCLIProcess.h"
#import "KamoCLIProject.h"

#include <sys/utsname.h>
#include <unistd.h>

NSString *KamoCLIAbbreviatePath(NSString *path) {
    NSString *home = NSHomeDirectory();
    if (home.length > 1 && ([path isEqualToString:home] || [path hasPrefix:[home stringByAppendingString:@"/"]])) {
        return [@"~" stringByAppendingString:[path substringFromIndex:home.length]];
    }
    return path;
}

NSString *KamoCLIInstalledKamoPrefix(void) {
    NSDictionary<NSString *, NSString *> *env = NSProcessInfo.processInfo.environment;
    NSMutableArray<NSString *> *prefixes = [NSMutableArray array];
    for (NSString *entry in [env[@"CMAKE_PREFIX_PATH"] ?: @"" componentsSeparatedByString:@":"]) {
        if (entry.length) [prefixes addObject:entry];
    }
    for (NSString *entry in [env[@"PATH"] ?: @"" componentsSeparatedByString:@":"]) {
        NSString *dir = entry.stringByStandardizingPath;
        if ([dir.lastPathComponent isEqualToString:@"bin"] || [dir.lastPathComponent isEqualToString:@"sbin"]) {
            [prefixes addObject:dir.stringByDeletingLastPathComponent];
        }
    }
    [prefixes addObjectsFromArray:@[@"/usr/local", @"/usr"]];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *prefix in prefixes) {
        for (NSString *lib in @[@"lib", @"lib64"]) {
            NSString *config = [NSString pathWithComponents:@[prefix, lib, @"cmake", @"Kamo", @"KamoConfig.cmake"]];
            if ([fm fileExistsAtPath:config]) return prefix;
        }
    }
    return nil;
}

// First line printed by `<tool> --version`, without the tool's name.
static NSString *ToolVersion(NSString *tool) {
    if (!KamoCLIFindExecutable(tool)) return nil;
    NSString *log = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"kamo-about-%@-%d.txt", tool, (int)getpid()]];
    int code = KamoCLIRun(@[tool, @"--version"], NSTemporaryDirectory(), log, NULL);
    NSString *output = [NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:NULL];
    [[NSFileManager defaultManager] removeItemAtPath:log error:NULL];
    if (code != 0 || !output.length) return @"installed";
    NSString *line = [output componentsSeparatedByString:@"\n"].firstObject;
    NSRegularExpression *version = [NSRegularExpression regularExpressionWithPattern:@"[0-9]+(\\.[0-9]+)+[^ ]*" options:0 error:NULL];
    NSTextCheckingResult *match = [version firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
    return match ? [line substringWithRange:match.range] : line;
}

static NSString *PlatformName(void) {
    struct utsname name;
    NSString *machine = uname(&name) == 0 ? @(name.machine) : @"";
#ifdef __APPLE__
    NSOperatingSystemVersion v = NSProcessInfo.processInfo.operatingSystemVersion;
    return [NSString stringWithFormat:@"macOS %ld.%ld.%ld (%@)", (long)v.majorVersion, (long)v.minorVersion,
            (long)v.patchVersion, machine];
#else
    NSString *pretty = nil;
    NSString *osRelease = [NSString stringWithContentsOfFile:@"/etc/os-release" encoding:NSUTF8StringEncoding error:NULL];
    pretty = KamoCLIEnvValue(osRelease ?: @"", @"PRETTY_NAME");
    NSString *system = uname(&name) == 0 ? [NSString stringWithFormat:@"%s %s", name.sysname, name.release] : @"Linux";
    return [NSString stringWithFormat:@"%@ (%@)", pretty.length ? pretty : system, machine];
#endif
}

static NSString *FoundationName(void) {
#ifdef GNUSTEP_BASE_MAJOR_VERSION
    return [NSString stringWithFormat:@"GNUstep Base %d.%d.%d (libobjc2)", GNUSTEP_BASE_MAJOR_VERSION,
            GNUSTEP_BASE_MINOR_VERSION, GNUSTEP_BASE_SUBMINOR_VERSION];
#elif defined(GNUSTEP)
    return @"GNUstep Base";
#else
    return @"Apple Foundation";
#endif
}

static NSString *FileSize(unsigned long long bytes) {
    if (bytes < 1024) return [NSString stringWithFormat:@"%llu B", bytes];
    if (bytes < 1024 * 1024) return [NSString stringWithFormat:@"%.0f KB", bytes / 1024.0];
    return [NSString stringWithFormat:@"%.1f MB", bytes / (1024.0 * 1024.0)];
}

static NSString *Ago(NSDate *date) {
    NSTimeInterval seconds = -[date timeIntervalSinceNow];
    if (seconds < 60) return @"just now";
    if (seconds < 3600) return [NSString stringWithFormat:@"%.0f min ago", seconds / 60];
    if (seconds < 86400) return [NSString stringWithFormat:@"%.0f h ago", seconds / 3600];
    return [NSString stringWithFormat:@"%.0f days ago", seconds / 86400];
}

static NSUInteger CountFiles(NSString *root, NSString *dir, NSString *extension) {
    NSUInteger count = 0;
    for (NSString *path in [[NSFileManager defaultManager] enumeratorAtPath:[root stringByAppendingPathComponent:dir]]) {
        if ([path.pathExtension isEqualToString:extension]) count++;
    }
    return count;
}

// set(NAME "value" ...) in the app's CMakeLists.txt.
static NSString *CMakeSetting(NSString *cmake, NSString *name) {
    NSString *pattern = [NSString stringWithFormat:@"set\\(%@ \"([^\"]*)\"", name];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    NSTextCheckingResult *match = [regex firstMatchInString:cmake options:0 range:NSMakeRange(0, cmake.length)];
    return match ? [cmake substringWithRange:[match rangeAtIndex:1]] : nil;
}

NSArray<NSArray *> *KamoCLIAboutSections(KamoCLIContext *context) {
    NSString *installed = KamoCLIInstalledKamoPrefix();
    NSMutableArray *environment = [NSMutableArray array];
    [environment addObject:@[@"Kamo CLI", KamoCLIVersion()]];
    [environment addObject:@[@"Platform", PlatformName()]];
    [environment addObject:@[@"Foundation", FoundationName()]];
#ifdef __clang_version__
    [environment addObject:@[@"Compiler", [NSString stringWithFormat:@"clang %s", __clang_version__]]];
#endif
    for (NSString *tool in @[@"cmake", @"ninja", @"git"]) {
        NSString *version = ToolVersion(tool);
        NSString *label = [tool isEqualToString:@"cmake"] ? @"CMake" : [tool isEqualToString:@"ninja"] ? @"Ninja" : @"Git";
        [environment addObject:@[label, version ?: @"not found"]];
    }
    [environment addObject:@[@"Installed Kamo", installed ? KamoCLIAbbreviatePath(installed) : @"none (apps fetch it from GitHub)"]];
    NSMutableArray *sections = [NSMutableArray arrayWithObject:@[@"Environment", environment]];

    NSString *root = KamoCLIFindProjectRoot(context.workingDirectory);
    if (!root) return sections;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *env = [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@".env"]
                                              encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    NSString *cmake = [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@"CMakeLists.txt"]
                                                encoding:NSUTF8StringEncoding error:NULL] ?: @"";
    NSString *kamoPath = CMakeSetting(cmake, @"KAMO_PATH");
    NSString *source = kamoPath.length ? [NSString stringWithFormat:@"checkout %@", kamoPath]
                     : installed ? [NSString stringWithFormat:@"installed (%@)", KamoCLIAbbreviatePath(installed)]
                     : [NSString stringWithFormat:@"GitHub (%@)", CMakeSetting(cmake, @"KAMO_GIT_REF") ?: @"main"];

    NSString *kamoEnv = KamoCLIEnvValue(env, @"KAMO_ENV") ?: @"development";
    NSString *debug = KamoCLIEnvValue(env, @"APP_DEBUG");
    BOOL debugOn = debug ? ([debug isEqualToString:@"true"] || [debug isEqualToString:@"1"]) : ![kamoEnv isEqualToString:@"production"];
    NSString *host = KamoCLIEnvValue(env, @"HOST") ?: @"0.0.0.0";
    NSString *port = KamoCLIEnvValue(env, @"PORT") ?: @"3333";
    NSString *url = [NSString stringWithFormat:@"http://%@:%@", [host isEqualToString:@"0.0.0.0"] ? @"localhost" : host, port];

    NSString *dbPath = KamoCLIEnvValue(env, @"DB_PATH") ?: @"database/app.sqlite3";
    NSString *dbFile = dbPath.isAbsolutePath ? dbPath : [root stringByAppendingPathComponent:dbPath];
    NSDictionary *dbAttributes = [fm attributesOfItemAtPath:dbFile error:NULL];
    NSString *database = [dbPath isEqualToString:@":memory:"] ? @"in memory"
        : dbAttributes ? [NSString stringWithFormat:@"%@ (%@)", dbPath, FileSize(dbAttributes.fileSize)]
                       : [NSString stringWithFormat:@"%@ (not created yet)", dbPath];

    NSMutableArray *application = [NSMutableArray array];
    [application addObject:@[@"Name", KamoCLIProjectName(root)]];
    [application addObject:@[@"Root", KamoCLIAbbreviatePath(root)]];
    [application addObject:@[@"Kamo", source]];
    [application addObject:@[@"Environment", kamoEnv]];
    [application addObject:@[@"Debug", debugOn ? @"enabled" : @"off"]];
    [application addObject:@[@"APP_KEY", KamoCLIEnvValue(env, @"APP_KEY").length ? @"set" : @"not set"]];
    [application addObject:@[@"URL", url]];
    [application addObject:@[@"Database", database]];
    for (NSNumber *release in @[@NO, @YES]) {
        NSString *binary = KamoCLIBinaryPath(root, release.boolValue);
        NSDate *built = [fm attributesOfItemAtPath:binary error:NULL].fileModificationDate;
        NSString *label = release.boolValue ? @"Release build" : @"Debug build";
        [application addObject:@[label, built ? [NSString stringWithFormat:@"%@ (%@)",
            [binary substringFromIndex:root.length + 1], Ago(built)] : @"not built"]];
    }
    [sections addObject:@[@"Application", application]];

    NSString *migrations = [root stringByAppendingPathComponent:@"database/migrations"];
    NSUInteger migrationCount = 0;
    for (NSString *file in [fm contentsOfDirectoryAtPath:migrations error:NULL]) {
        if ([file hasPrefix:@"Migration_"] && [file.pathExtension isEqualToString:@"m"]) migrationCount++;
    }
    NSArray *files = @[
        @[@"Controllers", [NSString stringWithFormat:@"%lu", (unsigned long)CountFiles(root, @"app/Controllers", @"m")]],
        @[@"Models", [NSString stringWithFormat:@"%lu", (unsigned long)CountFiles(root, @"app/Models", @"m")]],
        @[@"Middleware", [NSString stringWithFormat:@"%lu", (unsigned long)CountFiles(root, @"app/Middleware", @"m")]],
        @[@"Migrations", [NSString stringWithFormat:@"%lu", (unsigned long)migrationCount]],
        @[@"Seeders", [NSString stringWithFormat:@"%lu", (unsigned long)CountFiles(root, @"database/seeders", @"m")]],
        @[@"Views", [NSString stringWithFormat:@"%lu", (unsigned long)CountFiles(root, @"resources/views", @"kamo")]],
    ];
    [sections addObject:@[@"Files", files]];
    return sections;
}

static NSString *JSONKey(NSString *label) {
    NSMutableString *key = [NSMutableString string];
    for (NSString *word in [label.lowercaseString componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]) {
        if (!word.length) continue;
        if (key.length) [key appendString:@"_"];
        [key appendString:word];
    }
    return key;
}

static int AboutCommand(KamoCLIContext *context, KamoCLIArguments *arguments) {
    if (arguments.positional.count) {
        [context.terminal error:@"kamo about takes no arguments. See `kamo about --help`."];
        return 2;
    }
    NSArray<NSArray *> *sections = KamoCLIAboutSections(context);
    NSString *only = [arguments value:@"only"].lowercaseString;
    if (only) {
        NSMutableArray *kept = [NSMutableArray array];
        for (NSArray *section in sections) {
            if ([[section[0] lowercaseString] isEqualToString:only]) [kept addObject:section];
        }
        if (!kept.count) {
            [context.terminal error:[NSString stringWithFormat:@"No section named \"%@\" (environment, application, files).",
                                     [arguments value:@"only"]]];
            return 2;
        }
        sections = kept;
    }

    if ([arguments flag:@"json"]) {
        NSMutableDictionary *json = [NSMutableDictionary dictionary];
        for (NSArray *section in sections) {
            NSMutableDictionary *values = [NSMutableDictionary dictionary];
            for (NSArray<NSString *> *row in section[1]) values[JSONKey(row[0])] = row[1];
            json[JSONKey(section[0])] = values;
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:json options:NSJSONWritingPrettyPrinted error:NULL];
        context.terminal.output([[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] stringByAppendingString:@"\n"]);
        return 0;
    }

    KamoTerminal *t = context.terminal;
    [t newLine];
    for (NSArray *section in sections) {
        [t section:section[0] detail:nil];
        for (NSArray<NSString *> *row in section[1]) {
            NSString *value = row[1];
            if ([value isEqualToString:@"not found"] || [value isEqualToString:@"not set"]) value = [t yellow:value];
            else if ([value isEqualToString:@"enabled"]) value = [t yellow:@"ENABLED"];
            else if ([value isEqualToString:@"off"]) value = [t green:@"OFF"];
            [t row:row[0] detail:value];
        }
        [t newLine];
    }
    return 0;
}

KamoCLICommand *KamoCLIAboutCommand(void) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = @"about";
    command.group = @"Other";
    command.summary = @"Display information about kamo, the toolchain and the application";
    command.usage = @"[--only=<section>] [--json]";
    command.details = @"Lists the kamo version, the platform, the toolchain (CMake, Ninja, Git) and the\n"
                      @"installed Kamo. Inside an application, also its name, where Kamo comes from,\n"
                      @"its .env settings, database, builds and file counts.";
    command.options = @[[KamoCLIOption option:@"only" value:@"section" summary:@"Only one section: environment, application or files"],
                        [KamoCLIOption flag:@"json" summary:@"Print the information as JSON"]];
    command.handler = ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
        return AboutCommand(context, arguments);
    };
    return command;
}

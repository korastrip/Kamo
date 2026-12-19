#import "KamoCLIGenerators.h"
#import "KamoCLINames.h"
#import "KamoCLIReservedNames.h"
#import "KamoCLITemplates.h"

static NSString *Render(NSString *templateName, NSDictionary<NSString *, NSString *> *values) {
    NSString *source = KamoCLITemplate([@"make/" stringByAppendingString:templateName]);
    NSCAssert(source != nil, @"missing embedded template make/%@", templateName);
    return KamoCLIRenderTemplate(source ?: @"", values);
}

static BOOL ValidateName(NSString *name, NSString *what, NSError **error) {
    if (KamoCLIIsValidName(name)) return YES;
    if (error) {
        *error = KamoCLIError([NSString stringWithFormat:
            @"Invalid %@ name '%@': use letters, digits, '_' or '-', starting with a letter (e.g. blog_post or BlogPost).",
            what, name]);
    }
    return NO;
}

// KamoHTML tags and helpers are C functions (Div, Button, P, Data...): a
// component with the same name would not link, and a class with the same name
// only gets a warning and is left without its superclass.
static NSSet<NSString *> *KamoHTMLFunctionNames(void) {
    static NSSet *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = [NSSet setWithArray:@[
            @"Html", @"Head", @"Body", @"Title", @"Script", @"StyleTag", @"Noscript", @"Template", @"Meta",
            @"Link", @"Main", @"Header", @"Footer", @"Nav", @"Section", @"Article", @"Aside", @"Address",
            @"H1", @"H2", @"H3", @"H4", @"H5", @"H6", @"Div", @"P", @"Pre", @"Blockquote", @"Figure",
            @"Figcaption", @"Ul", @"Ol", @"Li", @"Dl", @"Dt", @"Dd", @"Details", @"Summary", @"Dialog", @"Hr",
            @"A", @"Span", @"Strong", @"Em", @"Small", @"Mark", @"Code", @"Kbd", @"Abbr", @"Time", @"Sub",
            @"Sup", @"Del", @"Ins", @"Q", @"Cite", @"Br", @"Wbr", @"Form", @"Fieldset", @"Legend", @"Label",
            @"Button", @"Select", @"Option", @"Optgroup", @"Textarea", @"Output", @"Progress", @"Meter",
            @"Input", @"Table", @"Caption", @"Colgroup", @"Thead", @"Tbody", @"Tfoot", @"Tr", @"Th", @"Td",
            @"Col", @"Picture", @"Video", @"Audio", @"Iframe", @"Canvas", @"Img", @"Source", @"Svg", @"G",
            @"Path", @"Circle", @"SvgRect", @"Line", @"Polyline", @"Polygon",
            @"Doctype", @"Stylesheet", @"TailwindCDN", @"Text", @"Textf", @"Raw", @"Fragment", @"Child",
            @"Attr", @"Attrs", @"AddClass", @"Data", @"Aria", @"Tw", @"TwMerge",
        ]];
    });
    return names;
}

// A generated class (or component function) must not reuse a name the
// frameworks already have: `Comment` is a CoreServices struct on macOS.
// `original` is the name as typed: normalizing turns NSThing into NsThing, so
// the reserved prefixes are checked on both.
static BOOL ValidateGeneratedName(NSString *generated, NSString *original, NSString *kind, NSError **error) {
    NSString *reason = nil;
    if (KamoCLIHasReservedPrefix(generated) || KamoCLIHasReservedPrefix(original)) {
        NSString *name = KamoCLIHasReservedPrefix(generated) ? generated : original;
        reason = [NSString stringWithFormat:@"%@ starts with a prefix reserved for Kamo's and Foundation's own names.", name];
    } else if ([KamoHTMLFunctionNames() containsObject:generated]) {
        reason = [NSString stringWithFormat:@"%@ is already a KamoHTML function: a %@ with this name would not compile "
                                            @"or, as a class, would silently lose its superclass.", generated, kind];
    } else if (KamoCLIIsReservedName(generated)) {
        reason = [NSString stringWithFormat:@"%@ is already used by Foundation, the system headers or Kamo: a %@ with "
                                            @"this name would not compile or would clash at runtime.", generated, kind];
    }
    if (!reason) return YES;
    if (error) {
        *error = KamoCLIError([NSString stringWithFormat:
            @"%@\nPick another name, e.g. App%@, or a more specific one (PostComment rather than Comment).",
            reason, generated]);
    }
    return NO;
}

// "BlogPost" -> "Blog post", for titles in generated pages.
static NSString *HumanTitle(NSString *name) {
    NSString *sentence = [KamoCLIWords(name) componentsJoinedByString:@" "];
    if (!sentence.length) return sentence;
    return [[[sentence substringToIndex:1] uppercaseString] stringByAppendingString:[sentence substringFromIndex:1]];
}

NSArray<KamoCLIFile *> *KamoCLIControllerFiles(NSString *name, BOOL resource, NSError **error) {
    if (!ValidateName(name, @"controller", error)) return nil;
    NSString *className = KamoCLIControllerName(name);
    if (!ValidateGeneratedName(className, name, @"class", error)) return nil;
    NSString *base = KamoCLIStripSuffix(className, @"Controller");
    NSDictionary *values = @{
        @"className": className,
        @"resourcePath": KamoCLISnakeCase(base),
        @"resourceTitle": KamoCLISingularize(KamoCLIWords(base).lastObject ?: @"item"),
    };
    NSString *dir = @"app/Controllers";
    return @[
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"%@/%@.h", dir, className]
                         contents:Render(@"controller.h", values)],
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"%@/%@.m", dir, className]
                         contents:Render(resource ? @"controller-resource.m" : @"controller.m", values)],
    ];
}

NSArray<KamoCLIFile *> *KamoCLIModelFiles(NSString *name, NSError **error) {
    if (!ValidateName(name, @"model", error)) return nil;
    NSString *className = KamoCLIModelName(name);
    if (!ValidateGeneratedName(className, name, @"class", error)) return nil;
    NSDictionary *values = @{@"className": className, @"table": KamoCLITableName(className)};
    return @[
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"app/Models/%@.h", className]
                         contents:Render(@"model.h", values)],
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"app/Models/%@.m", className]
                         contents:Render(@"model.m", values)],
    ];
}

NSArray<KamoCLIFile *> *KamoCLIMigrationFiles(NSString *name, NSDate *date, NSError **error) {
    if (!ValidateName(name, @"migration", error)) return nil;
    NSString *migrationName = KamoCLIMigrationName(name);
    NSString *className = [NSString stringWithFormat:@"Migration_%@_%@", KamoCLIMigrationTimestamp(date), migrationName];
    NSString *table = KamoCLIMigrationCreatedTable(migrationName);
    NSString *contents = table
        ? Render(@"migration-create.m", @{@"className": className, @"table": table})
        : Render(@"migration.m", @{@"className": className});
    return @[[KamoCLIFile fileWithPath:[NSString stringWithFormat:@"database/migrations/%@.m", className]
                              contents:contents]];
}

NSArray<KamoCLIFile *> *KamoCLIMiddlewareFiles(NSString *name, NSError **error) {
    if (!ValidateName(name, @"middleware", error)) return nil;
    NSString *className = KamoCLIMiddlewareName(name);
    if (!ValidateGeneratedName(className, name, @"class", error)) return nil;
    NSDictionary *values = @{
        @"className": className,
        @"middlewareName": KamoCLICamelCase(KamoCLIStripSuffix(className, @"Middleware")),
    };
    return @[
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"app/Middleware/%@.h", className]
                         contents:Render(@"middleware.h", values)],
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"app/Middleware/%@.m", className]
                         contents:Render(@"middleware.m", values)],
    ];
}

NSArray<KamoCLIFile *> *KamoCLIViewFiles(NSString *name, NSError **error) {
    NSString *path = KamoCLIViewPath(name);
    if (!path) {
        if (error) *error = KamoCLIError([NSString stringWithFormat:
            @"Invalid view name '%@': use a path such as posts/index (no '..').", name]);
        return nil;
    }
    NSString *title = HumanTitle(path.lastPathComponent);
    return @[[KamoCLIFile fileWithPath:[NSString stringWithFormat:@"resources/views/%@.kamo", path]
                              contents:Render(@"view.kamo", @{@"title": title})]];
}

NSArray<KamoCLIFile *> *KamoCLIValidatorFiles(NSString *name, NSError **error) {
    if (!ValidateName(name, @"validator", error)) return nil;
    NSString *className = KamoCLIValidatorName(name);
    if (!ValidateGeneratedName(className, name, @"class", error)) return nil;
    NSDictionary *values = @{@"className": className};
    return @[
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"app/Validators/%@.h", className]
                         contents:Render(@"validator.h", values)],
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"app/Validators/%@.m", className]
                         contents:Render(@"validator.m", values)],
    ];
}

NSArray<KamoCLIFile *> *KamoCLISeederFiles(NSString *name, NSError **error) {
    if (!ValidateName(name, @"seeder", error)) return nil;
    NSString *className = KamoCLISeederName(name);
    if (!ValidateGeneratedName(className, name, @"class", error)) return nil;
    return @[[KamoCLIFile fileWithPath:[NSString stringWithFormat:@"database/seeders/%@.m", className]
                              contents:Render(@"seeder.m", @{@"className": className})]];
}

NSArray<KamoCLIFile *> *KamoCLIComponentFiles(NSString *name, NSError **error) {
    if (!ValidateName(name, @"component", error)) return nil;
    NSString *functionName = KamoCLIComponentName(name);
    if ([KamoHTMLFunctionNames() containsObject:functionName]) {
        if (error) *error = KamoCLIError([NSString stringWithFormat:
            @"'%@' is already a KamoHTML function. Pick a more specific name, e.g. Primary%@ or App%@.",
            functionName, functionName, functionName]);
        return nil;
    }
    if (!ValidateGeneratedName(functionName, name, @"function", error)) return nil;
    NSDictionary *values = @{@"className": functionName};
    return @[
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"app/Views/%@.h", functionName]
                         contents:Render(@"component.h", values)],
        [KamoCLIFile fileWithPath:[NSString stringWithFormat:@"app/Views/%@.m", functionName]
                         contents:Render(@"component.m", values)],
    ];
}

NSArray<NSString *> *KamoCLIExistingMigrations(NSString *root, NSString *migrationName) {
    NSString *dir = [root stringByAppendingPathComponent:@"database/migrations"];
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL] ?: @[];
    NSString *suffix = [NSString stringWithFormat:@"_%@.m", migrationName];
    NSMutableArray *matches = [NSMutableArray array];
    for (NSString *file in files) {
        if ([file hasPrefix:@"Migration_"] && [file hasSuffix:suffix]
            && file.length == @"Migration_".length + 14 + suffix.length) {
            [matches addObject:[@"database/migrations" stringByAppendingPathComponent:file]];
        }
    }
    [matches sortUsingSelector:@selector(compare:)];
    return matches;
}

NSDate *KamoCLINextMigrationDate(NSString *root, NSDate *now) {
    NSString *dir = [root stringByAppendingPathComponent:@"database/migrations"];
    NSString *newest = nil;
    for (NSString *file in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL]) {
        if (![file hasPrefix:@"Migration_"] || file.length < @"Migration_".length + 14) continue;
        NSString *timestamp = [file substringWithRange:NSMakeRange(@"Migration_".length, 14)];
        if (!newest || [timestamp compare:newest] == NSOrderedDescending) newest = timestamp;
    }
    if (!newest) return now;

    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyyMMddHHmmss";
    NSDate *newestDate = [formatter dateFromString:newest];
    if (newestDate && [KamoCLIMigrationTimestamp(now) compare:newest] != NSOrderedDescending) {
        return [newestDate dateByAddingTimeInterval:1];
    }
    return now;
}

#pragma mark Commands

// "Add to start/routes.m:\n    [router ...];" -> an INFO line with the code
// lines highlighted under it.
static void PrintHint(KamoCLIContext *context, NSString *hint) {
    if (!hint.length) return;
    KamoTerminal *t = context.terminal;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [hint componentsSeparatedByString:@"\n"]) {
        [lines addObject:[line hasPrefix:@"    "] ? [t cyan:[line substringFromIndex:4]] : line];
    }
    [t info:[lines componentsJoinedByString:@"\n"]];
}

typedef NSArray<KamoCLIFile *> *_Nullable (^KamoCLIFileBuilder)(NSString *name, KamoCLIArguments *arguments, NSError **error);

static int RunGenerator(KamoCLIContext *context, KamoCLIArguments *arguments, NSString *command,
                        KamoCLIFileBuilder builder, NSString *_Nullable (^hint)(NSArray<KamoCLIFile *> *files)) {
    if (arguments.positional.count != 1) {
        [context.terminal error:[NSString stringWithFormat:@"Usage: kamo %@ <name>. See `kamo %@ --help`.", command, command]];
        return 2;
    }
    NSString *root = KamoCLIRequireProjectRoot(context);
    if (!root) return 1;

    NSError *error = nil;
    NSArray<KamoCLIFile *> *files = builder(arguments.positional[0], arguments, &error);
    if (!files) {
        [context.terminal error:error.localizedDescription];
        return 2;
    }
    if (!KamoCLIWriteFiles(files, root, [arguments flag:@"force"], context)) return 1;
    PrintHint(context, hint ? hint(files) : nil);
    return 0;
}

static NSString *ClassNameOfFile(KamoCLIFile *file) {
    return file.path.lastPathComponent.stringByDeletingPathExtension;
}

static NSString *ControllerHint(NSString *className, BOOL resource) {
    NSString *path = KamoCLISnakeCase(KamoCLIStripSuffix(className, @"Controller"));
    return resource
        ? [NSString stringWithFormat:@"Add to start/routes.m:\n    [router resource:@\"%@\" controller:@\"%@\"];", path, className]
        : [NSString stringWithFormat:@"Add to start/routes.m:\n    [router get:@\"/%@\" action:@\"%@#index\"];", path, className];
}

static KamoCLIOption *ForceOption(void) {
    return [KamoCLIOption flag:@"force" shortName:@"f" summary:@"Overwrite files that already exist"];
}

static int WriteMigration(KamoCLIContext *context, NSString *root, NSString *name, BOOL force) {
    NSString *migrationName = KamoCLIMigrationName(name);
    NSArray *existing = KamoCLIExistingMigrations(root, migrationName);
    if (existing.count && !force) {
        for (NSString *path in existing) [context printStatus:@"exists" path:path];
        [context.terminal error:[NSString stringWithFormat:
            @"A migration named %@ already exists. Pick another name, or use --force to add one anyway.", migrationName]];
        return 1;
    }
    NSError *error = nil;
    NSArray *files = KamoCLIMigrationFiles(name, KamoCLINextMigrationDate(root, context.now), &error);
    if (!files) {
        [context printError:@"%@", error.localizedDescription];
        return 2;
    }
    return KamoCLIWriteFiles(files, root, force, context) ? 0 : 1;
}

static KamoCLICommand *Generator(NSString *name, NSString *summary, NSString *usage, NSString *details,
                                 NSArray<KamoCLIOption *> *extraOptions, KamoCLIHandler handler) {
    KamoCLICommand *command = [KamoCLICommand new];
    command.name = name;
    command.group = @"Generators";
    command.summary = summary;
    command.usage = [usage stringByAppendingString:@" [--force]"];
    command.details = details;
    command.options = [extraOptions arrayByAddingObject:ForceOption()];
    command.handler = handler;
    return command;
}

NSArray<KamoCLICommand *> *KamoCLIGeneratorCommands(void) {
    NSMutableArray<KamoCLICommand *> *commands = [NSMutableArray array];

    [commands addObject:Generator(@"make:controller", @"Create a controller in app/Controllers", @"<name> [--resource]",
        @"The name is pluralized and suffixed: post, Posts and posts_controller all give PostsController.",
        @[[KamoCLIOption flag:@"resource" shortName:@"r" summary:@"Add the 7 RESTful actions (index, create, store, show, edit, update, destroy)"]],
        ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
            BOOL resource = [arguments flag:@"resource"];
            return RunGenerator(context, arguments, @"make:controller",
                ^NSArray *(NSString *name, KamoCLIArguments *args, NSError **error) {
                    return KamoCLIControllerFiles(name, resource, error);
                },
                ^NSString *(NSArray<KamoCLIFile *> *files) {
                    return ControllerHint(ClassNameOfFile(files[0]), resource);
                });
        })];

    [commands addObject:Generator(@"make:model", @"Create a model in app/Models",
        @"<name> [--migration] [--controller] [--resource] [--seed] [--all]",
        @"The name is singularized: posts and Post both give Post (table posts); uncountable words\n"
        @"(Data, Media, News...) are kept. Names Foundation, the system headers, Kamo or KamoHTML\n"
        @"already use (Comment, Handle, Point, Article, P...) are refused.\n"
        @"--controller creates the controller for the model (PostsController), --resource a\n"
        @"resource controller, --seed a seeder (PostSeeder), --all all of them plus the migration.",
        @[[KamoCLIOption flag:@"migration" shortName:@"m" summary:@"Also create a migration for the model's table"],
          [KamoCLIOption flag:@"controller" shortName:@"c" summary:@"Also create a controller for the model"],
          [KamoCLIOption flag:@"resource" shortName:@"r" summary:@"Also create a resource controller for the model"],
          [KamoCLIOption flag:@"seed" shortName:@"s" summary:@"Also create a seeder for the model"],
          [KamoCLIOption flag:@"all" shortName:@"a" summary:@"Migration, seeder and resource controller"]],
        ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
            int status = RunGenerator(context, arguments, @"make:model",
                ^NSArray *(NSString *name, KamoCLIArguments *args, NSError **error) {
                    return KamoCLIModelFiles(name, error);
                }, nil);
            if (status != 0) return status;
            BOOL all = [arguments flag:@"all"];
            BOOL force = [arguments flag:@"force"];
            NSString *root = KamoCLIFindProjectRoot(context.workingDirectory);
            NSString *model = KamoCLIModelName(arguments.positional[0]);
            NSString *table = KamoCLITableName(model);
            if (all || [arguments flag:@"migration"]) {
                status = WriteMigration(context, root, [@"create_" stringByAppendingString:table], force);
                if (status != 0) return status;
            }
            if (all || [arguments flag:@"seed"]) {
                NSArray *files = KamoCLISeederFiles(model, NULL);
                if (!KamoCLIWriteFiles(files, root, force, context)) return 1;
            }
            BOOL resource = all || [arguments flag:@"resource"];
            if (resource || [arguments flag:@"controller"]) {
                NSArray<KamoCLIFile *> *files = KamoCLIControllerFiles(model, resource, NULL);
                if (!KamoCLIWriteFiles(files, root, force, context)) return 1;
                PrintHint(context, ControllerHint(ClassNameOfFile(files[0]), resource));
            }
            return 0;
        })];
    [commands addObject:Generator(@"make:migration", @"Create a timestamped migration in database/migrations", @"<name>",
        @"create_posts (or CreatePosts) generates a createTable/dropTable migration for the posts table;\n"
        @"any other name (add_slug_to_posts) generates an empty migration.\n"
        @"File and class: Migration_<YYYYMMDDHHMMSS>_<Name>, timestamp in UTC.",
        @[],
        ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
            if (arguments.positional.count != 1) {
                [context.terminal error:@"Usage: kamo make:migration <name>. See `kamo make:migration --help`."];
                return 2;
            }
            NSString *root = KamoCLIRequireProjectRoot(context);
            if (!root) return 1;
            return WriteMigration(context, root, arguments.positional[0], [arguments flag:@"force"]);
        })];

    [commands addObject:Generator(@"make:middleware", @"Create a middleware in app/Middleware", @"<name>",
        @"auth and AuthMiddleware both give AuthMiddleware.", @[],
        ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
            return RunGenerator(context, arguments, @"make:middleware",
                ^NSArray *(NSString *name, KamoCLIArguments *args, NSError **error) {
                    return KamoCLIMiddlewareFiles(name, error);
                },
                ^NSString *(NSArray<KamoCLIFile *> *files) {
                    NSString *className = ClassNameOfFile(files[0]);
                    NSString *alias = KamoCLICamelCase(KamoCLIStripSuffix(className, @"Middleware"));
                    return [NSString stringWithFormat:@"Register it in start/kernel.m (import \"app/Middleware/%@.h\"):\n"
                                                      @"    [app registerMiddleware:[%@ new] named:@\"%@\"];",
                                                      className, className, alias];
                });
        })];

    [commands addObject:Generator(@"make:view", @"Create a template in resources/views", @"<path>",
        @"posts/index (or posts.index) creates resources/views/posts/index.kamo using layouts/main.", @[],
        ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
            return RunGenerator(context, arguments, @"make:view",
                ^NSArray *(NSString *name, KamoCLIArguments *args, NSError **error) {
                    return KamoCLIViewFiles(name, error);
                },
                ^NSString *(NSArray<KamoCLIFile *> *files) {
                    NSString *view = [files[0].path substringFromIndex:@"resources/views/".length].stringByDeletingPathExtension;
                    return [NSString stringWithFormat:@"Render it with:\n    return [ctx view:@\"%@\" with:@{}];", view];
                });
        })];

    [commands addObject:Generator(@"make:validator", @"Create a validator in app/Validators", @"<name>",
        @"create_post gives CreatePostValidator, with a cached schema to pass to [ctx validate:].", @[],
        ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
            return RunGenerator(context, arguments, @"make:validator",
                ^NSArray *(NSString *name, KamoCLIArguments *args, NSError **error) {
                    return KamoCLIValidatorFiles(name, error);
                }, nil);
        })];

    [commands addObject:Generator(@"make:seeder", @"Create a seeder in database/seeders", @"<name>",
        @"user and UserSeeder both give UserSeeder. Run seeders with `kamo db:seed`.", @[],
        ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
            return RunGenerator(context, arguments, @"make:seeder",
                ^NSArray *(NSString *name, KamoCLIArguments *args, NSError **error) {
                    return KamoCLISeederFiles(name, error);
                }, nil);
        })];

    [commands addObject:Generator(@"make:component", @"Create a KamoHTML component in app/Views", @"<name>",
        @"user_card gives the function UserCard() in app/Views/UserCard.{h,m}.\n"
        @"Names of KamoHTML functions (Button, Header, P...) are refused.", @[],
        ^int(KamoCLIContext *context, KamoCLIArguments *arguments) {
            return RunGenerator(context, arguments, @"make:component",
                ^NSArray *(NSString *name, KamoCLIArguments *args, NSError **error) {
                    return KamoCLIComponentFiles(name, error);
                }, nil);
        })];

    return commands;
}

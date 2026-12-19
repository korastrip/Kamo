#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// How much a command prints. -q gives Quiet, -v Verbose, -vv VeryVerbose.
typedef NS_ENUM(NSInteger, KamoVerbosity) {
    KamoVerbosityQuiet = -1,
    KamoVerbosityNormal = 0,
    KamoVerbosityVerbose = 1,
    KamoVerbosityVeryVerbose = 2,
};

typedef NS_ENUM(NSInteger, KamoKeyType) {
    KamoKeyCharacter,
    KamoKeyEnter,
    KamoKeyBackspace,
    KamoKeyTab,
    KamoKeyUp,
    KamoKeyDown,
    KamoKeyLeft,
    KamoKeyRight,
    /// Ctrl-C, Ctrl-D or the end of the input.
    KamoKeyCancel,
    /// A sequence prompts ignore (unknown escape sequence).
    KamoKeyOther,
};

/// One key press read by a prompt.
@interface KamoKey : NSObject
@property (nonatomic, readonly) KamoKeyType type;
/// The typed text for KamoKeyCharacter, "" otherwise.
@property (nonatomic, copy, readonly) NSString *character;
+ (instancetype)key:(KamoKeyType)type;
+ (instancetype)character:(NSString *)character;
/// Decodes terminal input: "blog\r" -> b l o g Enter, "\033[B" -> Down,
/// "\x03" -> Cancel, "\x7f" -> Backspace. Used to script prompts in tests.
+ (NSArray<KamoKey *> *)keysFromString:(NSString *)input;
@end

/// What a task line ends with.
typedef NS_ENUM(NSInteger, KamoTaskResult) {
    KamoTaskDone,
    KamoTaskFailed,
    KamoTaskSkipped,
};

/// A running task, as returned by -[KamoTerminal beginTask:]. On a terminal a
/// spinner turns until it is finished; the task then becomes one line:
///     "  Building blog ........................................ 1.2s DONE"
@interface KamoTerminalTask : NSObject
@property (nonatomic, copy, readonly) NSString *title;
/// Shown before the duration ("21 files").
@property (nonatomic, copy, nullable) NSString *detail;
/// Replaces the text shown next to the spinner while the task runs.
- (void)update:(NSString *)message;
- (void)finish:(KamoTaskResult)result;
/// Ends the task without printing its line (nothing worth reporting).
- (void)discard;
@end

/// Terminal output shared by the `kamo` CLI and application commands:
/// colors, Artisan-style badges and dotted rows, Ace-style action lines,
/// tables, stickers, tasks with spinners, and interactive prompts.
///
///     KamoTerminal *t = app.terminal;
///     [t info:@"Running migrations."];
///     [t row:@"Migration_20261218120000_CreatePosts" detail:[t green:@"DONE"]];
///
/// Everything written to stdout respects the verbosity (nothing at Quiet);
/// errors and warnings go to stderr and are always written.
@interface KamoTerminal : NSObject

/// The process's stdout and stderr. Colors when stdout is a TTY, unless
/// NO_COLOR is set or TERM=dumb; FORCE_COLOR (not "0") forces them on.
/// Interactive when stdin and stdout are TTYs (and TERM is not dumb).
/// Animated (spinners) when stdout is a TTY. Width from the TTY, else
/// COLUMNS, else 80; at most 150. KAMO_VERBOSITY (-1 to 2) and
/// KAMO_NO_INTERACTION, which `kamo` sets for the commands it forwards to the
/// app, apply its -q/-v/-n.
+ (instancetype)processTerminal;

/// Writes through the given blocks: no colors, not interactive, not
/// animated, 80 columns. Tests flip what they need.
+ (instancetype)terminalWithOutput:(void (^)(NSString *text))output
                             error:(void (^)(NSString *text))error;

@property (nonatomic, copy) void (^output)(NSString *text);
@property (nonatomic, copy) void (^errorOutput)(NSString *text);
@property (nonatomic) BOOL colors;
/// Prompts ask; otherwise they return their default without asking.
@property (nonatomic) BOOL interactive;
/// Spinners and in-place redraws.
@property (nonatomic) BOOL animated;
/// Box-drawing characters and symbols; ASCII when NO (TERM=dumb).
@property (nonatomic) BOOL unicode;
@property (nonatomic) NSUInteger width;
@property (nonatomic) KamoVerbosity verbosity;
/// Where prompts read keys. nil: stdin in raw mode.
@property (nonatomic, copy, nullable) KamoKey *_Nonnull (^keyReader)(void);

/// Applies and removes --ansi / --no-ansi. Arguments after "--" are kept.
- (NSArray<NSString *> *)applyColorOptions:(NSArray<NSString *> *)arguments;
/// Applies and removes every global option: --ansi, --no-ansi, -q/--quiet,
/// -n/--no-interaction, -v/-vv/-vvv/--verbose.
- (NSArray<NSString *> *)applyGlobalOptions:(NSArray<NSString *> *)arguments;

#pragma mark Styles

/// Wraps text in an SGR sequence ("1;32") when colors are on.
- (NSString *)style:(NSString *)text codes:(NSString *)codes;
- (NSString *)bold:(NSString *)text;
- (NSString *)dim:(NSString *)text;
- (NSString *)red:(NSString *)text;
- (NSString *)green:(NSString *)text;
- (NSString *)yellow:(NSString *)text;
- (NSString *)blue:(NSString *)text;
- (NSString *)magenta:(NSString *)text;
- (NSString *)cyan:(NSString *)text;
- (NSString *)gray:(NSString *)text;

#pragma mark Output

/// Text as is on stdout (no newline added). Nothing at Quiet.
- (void)write:(NSString *)text;
- (void)line:(NSString *)text;
- (void)newLine;
/// A line shown only at -v and above.
- (void)verboseLine:(NSString *)text;
/// A line on stderr, whatever the verbosity.
- (void)errorLine:(NSString *)text;

/// Artisan-style badge lines, surrounded by blank lines:
///     "  INFO  Controller [app/Controllers/PostsController.m] created successfully."
/// info and success go to stdout; warn and error to stderr.
- (void)info:(NSString *)message;
- (void)success:(NSString *)message;
- (void)warn:(NSString *)message;
- (void)error:(NSString *)message;

/// Ace-style file action: "DONE:    create app/Models/Post.h". The label is
/// DONE (green) for done, SKIPPED (yellow) for skipped and ERROR (red, on
/// stderr) for failed; `reason` is appended dimmed in parentheses.
- (void)action:(NSString *)verb path:(NSString *)path result:(KamoTaskResult)result reason:(nullable NSString *)reason;

/// "  left ......................................................... right"
/// filling the terminal width (Artisan's two-column detail).
- (NSString *)rowString:(NSString *)left detail:(nullable NSString *)right;
- (void)row:(NSString *)left detail:(nullable NSString *)right;
/// A section title row ("  Environment ...........") in bold green.
- (void)section:(NSString *)title detail:(nullable NSString *)right;

/// A boxed table with a header row.
- (void)table:(NSArray<NSString *> *)headers rows:(NSArray<NSArray<NSString *> *> *)rows;

/// A rounded box ("sticker"), for next steps. `title` is bold, with a rule
/// under it.
- (void)sticker:(NSArray<NSString *> *)lines title:(nullable NSString *)title;

#pragma mark Tasks

/// Starts a task: a spinner line when animated, nothing otherwise. Finish it
/// with -finish:. Output written meanwhile clears the spinner first.
- (KamoTerminalTask *)beginTask:(NSString *)title;
/// Runs `block` as a task and prints its line with the duration and DONE or
/// FAIL. Returns the block's result.
- (BOOL)task:(NSString *)title run:(NS_NOESCAPE BOOL (^)(KamoTerminalTask *task))block;

#pragma mark Prompts

/// Asks for a line of text. Not interactive: returns `defaultValue`. Returns
/// nil when cancelled (Ctrl-C). `validate` returns an error message or nil.
- (nullable NSString *)text:(NSString *)label
                placeholder:(nullable NSString *)placeholder
               defaultValue:(nullable NSString *)defaultValue
                       hint:(nullable NSString *)hint
                   validate:(NSString *_Nullable (^_Nullable)(NSString *value))validate;

/// Up/down (or j/k) then Enter. Returns the chosen index, `defaultIndex` when
/// not interactive, or -1 when cancelled.
- (NSInteger)select:(NSString *)label options:(NSArray<NSString *> *)options defaultIndex:(NSUInteger)defaultIndex;

/// Yes / No (left/right, y/n). Returns @YES/@NO, `defaultValue` when not
/// interactive, or nil when cancelled.
- (nullable NSNumber *)confirm:(NSString *)label defaultValue:(BOOL)defaultValue hint:(nullable NSString *)hint;

@end

/// Characters shown on screen, ignoring ANSI escape sequences.
NSUInteger KamoTerminalVisibleLength(NSString *text);

/// Removes ANSI escape sequences.
NSString *KamoTerminalStripStyles(NSString *text);

/// "850ms", "1.2s", "2m 05s".
NSString *KamoTerminalFormatDuration(NSTimeInterval seconds);

/// Candidates close to a mistyped `name`, best first (at most 5): small edit
/// distance, a shared prefix, or a namespace close to `name` ("migrate").
/// When `name` is a namespace ("make" or "make:"), every candidate in it,
/// sorted, however many.
NSArray<NSString *> *KamoTerminalSuggestions(NSString *name, NSArray<NSString *> *candidates);

/// Pretty-printed JSON (2-space indent, then a newline) with sorted keys and
/// unescaped slashes, the same on every platform. Dictionaries, arrays,
/// strings, numbers and NSNull; anything else is written as its description.
NSString *KamoTerminalJSON(id object);

NS_ASSUME_NONNULL_END

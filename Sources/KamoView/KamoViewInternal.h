// Private to KamoView: template compiler, expression evaluator and value
// semantics shared by the engine and the built-in helpers. Not part of the
// umbrella header.

#import <Foundation/Foundation.h>
#import <KamoView/KamoViewEngine.h>

NS_ASSUME_NONNULL_BEGIN

@class KVRenderState;

#pragma mark Errors

/// Raised while compiling or rendering; converted to NSError by the engine.
@interface KVException : NSException
@property (nonatomic, readonly) KamoViewErrorCode code;
@property (nonatomic, copy, readonly) NSString *file;
@property (nonatomic, readonly) NSUInteger line;
@property (nonatomic, copy, readonly) NSString *message;
/// "in layouts/main.kamo:4" entries, innermost first.
@property (nonatomic, strong, readonly) NSMutableArray<NSString *> *trace;
- (NSError *)errorValue;
@end

void KVRaise(KamoViewErrorCode code, NSString *file, NSUInteger line, NSString *format, ...)
    NS_FORMAT_FUNCTION(4, 5) __attribute__((noreturn));

#pragma mark Values

BOOL KVTruthy(id _Nullable value);
/// Boxes a C condition as a real boolean (@(a == b) would box an int).
#define KVBool(condition) ((condition) ? @YES : @NO)
/// nil and NSNull -> nil.
id _Nullable KVUnwrap(id _Nullable value);
/// nil -> NSNull.
id KVWrap(id _Nullable value);
BOOL KVIsBoolNumber(NSNumber *number);
BOOL KVIsIntegralNumber(NSNumber *number);
NSString *KVFormatNumber(NSNumber *number);
/// Display form used by {{ }} before escaping. Renderables give -renderHTML.
NSString *KVStringify(id _Nullable value, KVRenderState *_Nullable state);
NSString *KVEscapeHTML(NSString *string);
/// Member access (`a.b`). Never raises for missing keys; exceptions raised by
/// getters themselves propagate.
id _Nullable KVMember(id _Nullable object, NSString *key);
/// Index access (`a[b]`).
id _Nullable KVIndex(id _Nullable object, id _Nullable index);
/// Walks "a.b.0.c" through dictionaries, arrays and objects.
id _Nullable KVPath(id _Nullable object, NSString *dottedPath);
BOOL KVLooseEquals(id _Nullable a, id _Nullable b);
BOOL KVStrictEquals(id _Nullable a, id _Nullable b);
/// nil/NSNull -> 0, NSNumber, numeric NSString. NO if not convertible.
NSNumber *_Nullable KVToNumber(id _Nullable value);
/// Items and keys (indices for ordered collections). NO if not iterable.
BOOL KVIterate(id _Nullable value, NSArray *_Nonnull *_Nonnull items, NSArray *_Nonnull *_Nonnull keys);
/// Count of a collection or string; -1 if the value has no length.
NSInteger KVLength(id _Nullable value);
/// Short type name for error messages ("string", "number", "Post").
NSString *KVTypeName(id _Nullable value);

#pragma mark Expressions

@interface KVExpr : NSObject
@property (nonatomic) NSUInteger line;
- (nullable id)evaluate:(KVRenderState *)state;
@end

@interface KVLiteralExpr : KVExpr
@property (nonatomic, strong, nullable) id value;
@end

@interface KVVariableExpr : KVExpr
@property (nonatomic, copy) NSString *name;
@end

/// Parses expressions out of a substring of a template.
@interface KVExprParser : NSObject
- (instancetype)initWithSource:(NSString *)source file:(NSString *)file line:(NSUInteger)line;
/// One expression that must consume the whole source.
- (KVExpr *)parseSingle;
/// Comma-separated expressions consuming the whole source (may be empty).
- (NSArray<KVExpr *> *)parseList;
/// `item in expr` or `(value, key) in expr`.
- (KVExpr *)parseEachHeaderItem:(NSString *_Nonnull *_Nonnull)item key:(NSString *_Nullable *_Nonnull)key;
@end

#pragma mark Rendering

@interface KVRenderState : NSObject
- (instancetype)initWithEngine:(KamoViewEngine *)engine data:(nullable NSDictionary *)data;
@property (nonatomic, strong, readonly) KamoViewEngine *engine; // strong: a state lives for one render
@property (nonatomic, copy, readonly) NSDictionary<NSString *, KamoViewHelper> *helpers;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *globals;
/// Scope frames, innermost last. frames[0] is the render data.
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *frames;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *sections;
/// Display name of the file being rendered ("posts/index.kamo").
@property (nonatomic, copy) NSString *file;
@property (nonatomic, copy) NSString *templateName;
@property (nonatomic) NSUInteger depth;

- (nullable id)lookup:(NSString *)name;
/// @set semantics: update where defined, else define in the innermost frame.
- (void)assign:(nullable id)value to:(NSString *)name;
- (NSString *)formatDate:(NSDate *)date format:(nullable NSString *)format;
@end

@interface KVTemplate : NSObject
/// Raises KVException (KamoViewErrorSyntax) on invalid source.
+ (instancetype)compileSource:(NSString *)source name:(NSString *)name file:(NSString *)file;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *file;
/// Renders the template, following its @layout chain.
- (void)renderInto:(NSMutableString *)output state:(KVRenderState *)state;
/// Renders the body only (includes and components).
- (void)renderBodyInto:(NSMutableString *)output state:(KVRenderState *)state;
@end

@interface KamoViewEngine ()
/// Loads a compiled template; raises KVException (not found / syntax).
/// `file`/`line` locate the tag that asked for it, for error messages.
- (KVTemplate *)templateNamed:(NSString *)name file:(nullable NSString *)file line:(NSUInteger)line;
@property (atomic, copy, readonly) NSDictionary<NSString *, KamoViewHelper> *helpersSnapshot;
/// Thread-safe NSDateFormatter output in engine.timeZone (nil format = default).
- (NSString *)formatDate:(NSDate *)date format:(nullable NSString *)format;
@end

/// Validation messages for a field: flash.errors[field], then errors[field].
NSArray<NSString *> *KVValidationMessages(KVRenderState *state, NSString *field);
/// Previous input: dotted path into flash.old, then into the `old` variable.
id _Nullable KVOldInput(KVRenderState *state, NSString *field);

@interface KamoViewHelperContext ()
- (instancetype)initWithState:(KVRenderState *)state;
@property (nonatomic, strong, readonly) KVRenderState *state;
@end

void KVRegisterBuiltinHelpers(KamoViewEngine *engine);

NS_ASSUME_NONNULL_END

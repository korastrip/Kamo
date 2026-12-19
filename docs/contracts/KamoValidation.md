# KamoValidation

VineJS-style validation: build a schema once, validate untrusted input with
it from any thread, get back coerced data containing only the declared keys,
or a list of `{field, rule, message}` errors.

```objc
#import <KamoValidation/KamoValidation.h>   // or <Kamo/Kamo.h>
```

Depends on KamoSecurity (session flash) and KamoCore.

## Schemas

`KamoV` is the factory. Every modifier returns a new immutable schema, so a
schema can be stored in a `static` and shared between requests.

```objc
KamoObjectSchema *schema = KamoV.object(@{
    @"email":    KamoV.string.trim.toLowerCase.email.maxLength(255),
    @"password": KamoV.string.minLength(8).confirmed,
    @"age":      KamoV.number.integer.min(18).optional,
    @"role":     KamoV.enumOf(@[@"admin", @"editor"]).defaultTo(@"editor"),
    @"terms":    KamoV.boolean.accepted,
    @"tags":     KamoV.array(KamoV.string.trim.maxLength(20)).distinct.optional,
    @"address":  KamoV.object(@{
        @"city": KamoV.string.trim,
        @"zip":  KamoV.string.regex(@"^[0-9]{5}$"),
    }),
});
```

`[KamoSchema object:@{...}]` is the same as `KamoV.object(@{...})`.

| Type | Accepts | Output |
|------|---------|--------|
| `KamoV.string` | NSString | NSString |
| `KamoV.number` | NSNumber (not booleans), numeric strings `"42"`, `"-3.5"`, `"1e3"` | NSNumber (integer when integral) |
| `KamoV.boolean` | NSNumber, `"true" "1" "on" "yes"` / `"false" "0" "off" "no"` (any case) | `@YES` / `@NO` |
| `KamoV.date` | NSDate, ISO-8601 (`2026-12-18`, `2026-12-18T10:30:00Z`, `...T10:30:00.250+01:00`, `2026-12-18 10:30`); no zone = UTC. `.format(@"dd/MM/yyyy")` switches to strict NSDateFormatter patterns (chain to accept several) | NSDate |
| `KamoV.enumOf(@[...])` | one of the choices; `"2"` matches `@2` | the matching choice |
| `KamoV.array(itemSchema)` | NSArray; `{"0":..,"1":..}` dicts; a lone scalar is wrapped | NSArray of validated items |
| `KamoV.object(@{...})` | NSDictionary | NSDictionary with declared keys only (`.allowUnknown` keeps the rest) |
| `KamoV.file` | KamoUploadedFile | the file |
| `KamoV.any` | anything | unchanged |

### Presence

- A value is **missing** when it is absent, `NSNull` or `""` (whitespace-only
  too once `.trim` is applied). Fields are **required** unless marked:
- `.optional`: missing -> key left out of the output.
- `.nullable`: missing -> `NSNull` in the output.
- `.defaultTo(value)`: missing -> `value` (not validated).

### Rules and transforms

Rules and transforms run in the order they are written; a field stops at its
first failing rule. Rule names (used in errors and message keys) in brackets.

- **Common**: `.rule(@"name", ^NSString *(id value, KamoField *f) {...})` custom
  rule, return nil if valid, a message otherwise (`@""` = use the message
  table for "name"); `.transform(^id(id value, KamoField *f) {...})`;
  `.unique(^BOOL(id value, KamoField *f) {...})` [unique] and
  `.exists(^BOOL(...))` [exists] for database lookups (return YES when OK).
- **string**: `.trim .toLowerCase .toUpperCase .escape` (HTML) ·
  `.minLength(n) .maxLength(n) .fixedLength(n)` (characters, not UTF-16 units) ·
  `.email .url` (http, https, ftp, ftps with a host) `.uuid .alpha .alphaNumeric` · `.regex(@"pattern")` (ICU,
  matches anywhere: anchor with `^...$`) · `.startsWith(s) .endsWith(s)` ·
  `.confirmed` (sibling `<field>_confirmation` must match) ·
  `.sameAs(@"other") .notSameAs(@"other")` · `.in(@[...]) .notIn(@[...])`.
- **number**: `.min(x) .max(x) .between(a, b) .positive .negative .integer` ·
  `.decimal(places)` (at most) · `.confirmed .sameAs .notSameAs .in .notIn`.
- **boolean**: `.accepted` (must be true; missing fails with [accepted]).
- **date**: `.after(d) .before(d) .afterOrEqual(d) .beforeOrEqual(d)`.
- **array**: `.minLength(n) .maxLength(n) .fixedLength(n) .notEmpty .distinct`.
- **object**: `.allowUnknown`, `.extend(@{...})`, `.pick(@[...])`,
  `.messages(@{...})`, `.fieldNames(@{...})`.
- **file**: `.maxSize(bytes)`, `.extensions(@[@"png", @"jpg"])`.

Type errors use the type as rule: [string] [number] [boolean] [date] [enum]
[array] [object] [file]. Missing values: [required].

Custom rules get a `KamoField`: `name`, dotted `path`, raw `parent`
container, raw `root` data, `meta` (passed to the validator) and
`-sibling:@"key"`.

```objc
@"email": KamoV.string.trim.email.unique(^BOOL(id value, KamoField *f) {
    return [[[User query] where:@"email" equals:value] first] == nil;
}),
@"slug": KamoV.string.rule(@"slug", ^NSString *(NSString *value, KamoField *f) {
    return [value containsString:@" "] ? @"The {{ field }} must not contain spaces" : nil;
}),
```

Exceptions raised inside your blocks propagate (they become a 500 in a
request). Nothing else raises at validation time; schema construction raises
`NSInvalidArgumentException` for programmer errors (bad regex, non-schema
values in `KamoV.object`).

## Validating

```objc
// No exceptions:
NSError *error;
NSDictionary *data = [KamoValidator validate:input schema:schema error:&error];
if (!data) {
    KamoValidationErrors *errors = error.userInfo[KamoValidationErrorsKey];
}
// With metadata for custom rules (f.meta[@"userId"]):
[KamoValidator validate:input schema:schema meta:@{@"userId": @7} error:&error];

// A single value against any schema, reported under the given field name:
KamoValidationErrors *errors;
NSNumber *n = [KamoValidator validateValue:@"42" schema:KamoV.number.min(1) field:@"qty" errors:&errors];

// In a handler/controller: raises KamoValidationException on failure.
NSDictionary *data = [ctx validate:schema];
[ctx validate:schema meta:@{@"userId": user.id}];
```

`-[KamoContext validate:]` validates `request.all` (query + body) plus uploaded
files under their field name (`"photos[]"` -> `photos` array).
`ctx.validationInput` returns that merged dictionary.

Rules attached to the root object itself (`KamoV.object(...).rule(...)`) run
after every field passed, on the validated output, and report with field `""`.

### Errors

`KamoValidationErrors`: `all` (array of `KamoValidationError` with `field`,
`rule`, `message`, in field order: alphabetical per object, depth first),
`dictionary` (field -> [messages]), `messagesForField:`, `firstMessageForField:`,
`hasErrorForField:`, `JSONRepresentation`. Nested fields use dotted paths:
`address.city`, `tags.0`, `items.2.name`.

### Messages

Resolution order for a failure of `rule` on `path`:
1. the message returned by a custom rule;
2. the root schema's `.messages(@{...})`: `"<path>.<rule>"`, then
   `"<wildcard path>.<rule>"` (`"tags.*.maxLength"`), then `"<rule>"`;
3. the global table `[KamoValidator setMessages:@{...}]` (same keys);
4. the built-in English default.

Placeholders: `{{ field }}` (path, or `.fieldNames(@{@"email": @"email address"})`),
plus rule arguments: `{{ min }}`, `{{ max }}`, `{{ length }}`, `{{ places }}`,
`{{ otherField }}`, `{{ choices }}`, `{{ substring }}`, `{{ date }}`,
`{{ size }}`, `{{ extensions }}`.

```objc
KamoObjectSchema *schema = KamoV.object(@{...})
    .messages(@{@"email.required": @"We need your email",
                @"minLength": @"{{ field }} is too short (min {{ min }})"})
    .fieldNames(@{@"email": @"email address"});
```

## Failure responses (`KamoValidationException`)

`KamoValidationException` (an NSException adopting `KamoSelfRenderingException`,
`statusCode` 422) renders itself:

- **JSON** (request `wantsJSON`/`wantsPlist`, or a JSON body without
  `text/html` in Accept): `422 {"errors":[{"field":"email","rule":"email","message":"..."}]}`
  (plist if asked).
- **HTML forms**: redirect back (Referer, fallback `/`) and flash on
  `ctx.session`:
  - `errors` (`KamoSessionErrorsKey`): `{ "email": ["msg", ...], "address.city": [...] }`
    with flat dotted keys;
  - `old` (`KamoSessionOldInputKey`): the submitted input as sent (nested),
    without keys containing `password` (any case, any depth), `_csrf`,
    `_method` and uploaded files.
- No session middleware: 422 HTML page listing the messages.

`+[KamoValidationException inputSafeToFlash:]` is the filter used for `old`.
To raise it yourself (e.g. after a custom check in a controller):
`@throw [KamoValidationException exceptionWithErrors:errors];`

## Templates (with KamoView and KamoSecurity)

The session middleware exposes the previous request's flash as `flash` /
`flashMessages` and `old` in view data. KamoView helpers:

```
<input name="email" value="{{ old('email') }}">
@error('email') <p class="text-red-600">{{ $message }}</p> @end
{{ error('address.city') }}  {{ hasError('email') }}  {{ errors('tags.0') }}
```

`old('address.city')` resolves dotted paths into the nested old input.
If you render a form view yourself with errors, put
`errors.dictionary` in `ctx.locals[@"errors"]`.

## Validator files (`kamo make:validator CreatePost`)

```objc
// app/Validators/CreatePostValidator.h
#import <Kamo/Kamo.h>
NS_ASSUME_NONNULL_BEGIN
@interface CreatePostValidator : NSObject
+ (KamoObjectSchema *)schema;
@end
NS_ASSUME_NONNULL_END

// app/Validators/CreatePostValidator.m
#import "CreatePostValidator.h"
@implementation CreatePostValidator
+ (KamoObjectSchema *)schema {
    static KamoObjectSchema *schema;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        schema = KamoV.object(@{
            @"title": KamoV.string.trim.minLength(3).maxLength(255),
            @"body":  KamoV.string.trim.optional,
        });
    });
    return schema;
}
@end

// Controller
- (id)store:(KamoContext *)ctx {
    NSDictionary *data = [ctx validate:[CreatePostValidator schema]];
    ...
}
```

## Thread safety

Schemas are immutable once built; build them once (static / `dispatch_once`)
and validate from any number of threads. The global message table is
lock-protected; set it at boot.

## Known limits

- Object fields are validated (and errors reported) in alphabetical key order.
- `.messages`/`.fieldNames` are read from the schema passed to the validator
  only (use full paths for nested fields).
- Uploaded files are merged by their raw field name; bracketed nested names
  (`user[avatar]`) are not expanded.

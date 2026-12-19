# KamoView contract

Edge-like templates for Kamo. Files live in `<rootPath>/resources/views`, use
the `.kamo` extension and are named by their path without extension:
`posts/index` is `resources/views/posts/index.kamo`.

```objc
#import <KamoView/KamoView.h>
```

## Setup

```objc
// main.m, after creating the app and setting app.rootPath / app.debug
KamoViewEngine *views = [app useViews];   // <rootPath>/resources/views
[views setGlobal:@"My App" forKey:@"appName"];
[views registerHelper:@"money" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
    return [NSString stringWithFormat:@"%.2f EUR", [args.firstObject doubleValue]];
}];
```

`-useViews` creates a `KamoViewEngine` on `app.rootPath/resources/views`,
turns caching on unless `app.debug` (in debug every render checks the file's
modification time and recompiles changed templates), connects the `route()`
helper to `app.router` and sets `app.viewRenderer`. `-useViewsAtPath:` takes a
custom directory (relative paths are resolved against `app.rootPath`).
`app.viewEngine` returns the engine afterwards. Configure helpers and globals
before the server starts.

Rendering from a handler (data = app.viewGlobals + ctx.locals + data):

```objc
[router get:@"/posts" handler:^id(KamoContext *ctx) {
    return [ctx view:@"posts/index" with:@{@"posts": [Post all]}];
}];
```

Standalone:

```objc
KamoViewEngine *engine = [[KamoViewEngine alloc] initWithViewsPath:@"/path/to/views"];
NSError *error;
NSString *html = [engine renderView:@"posts/index" withData:@{@"posts": posts} error:&error];
NSString *s = [engine renderString:@"Hi {{ name }}" withData:@{@"name": @"Ana"} error:&error];
```

## Syntax

| Syntax | Meaning |
|---|---|
| `{{ expr }}` | Output, HTML-escaped (`& < > " '`). `KamoRenderable` values (KamoHTML nodes, `KamoViewSafeString`, `csrfField`) print raw. |
| `{{{ expr }}}` | Raw output, no escaping. |
| `@{{ text }}` | Printed literally as `{{ text }}` (for client-side templates). `@@if` prints `@if`. |
| `{{-- comment --}}` | Removed from the output. |
| `@if(expr)` ... `@elseif(expr)` ... `@else` ... `@end` | Conditionals. |
| `@unless(expr)` ... `@else` ... `@end` | Inverse `@if`. |
| `@each(item in items)` ... `@else` ... `@end` | Loop; `@else` renders when the collection is empty or nil. |
| `@each((value, key) in dict)` | Second name is the key (dictionaries) or the index (arrays). |
| `@set('name', expr)` | Assigns a variable. Updates the variable where it is defined if it exists (so counters work across loops), else defines it in the current scope. |
| `@include('partials/nav')` | Renders another view with the current variables. Optional second argument: extra variables, `@include('row', { post })`. |
| `@layout('layouts/main')` | This view fills a layout. Only `@section` and `@set` at the top level matter; other top-level content is ignored. Layouts can have layouts. |
| `@section('content')` ... `@end` | Defines a section (in a child) or a section with default content (in a layout: replaced by the child's section when there is one). |
| `@yield('content')` / `@yield('title', 'Default')` | Prints a section, or the (escaped) default. |
| `@component('components/card', { title: post.title })` ... `@end` | Renders a component view. Props become variables; the body is `$slot` (raw). |
| `@slot('footer')` ... `@end` | Named slot, directly inside a `@component` body: `$slots.footer` in the component (`$slots.main` is `$slot`). |
| `@!component('components/badge', { label: 'New' })` | Component without a body. `@!` works for `component`, `section` and `slot`. |
| `@error('email')` ... `@else` ... `@end` | Renders when field `email` has validation errors: `$message` (first), `$messages` (all). |
| `@flashMessage('notification')` ... `@else` ... `@end` | Renders when `flash.notification` is set (dotted paths allowed): `$message`. |

Tags may have spaces before the parentheses (`@if (x)`) and arguments may
span several lines. `@end` closes any block; `@endif`, `@endeach`,
`@endunless`, `@endsection`, `@endcomponent`, `@endslot`, `@enderror` are
accepted aliases. Tags work anywhere, including right after text
(`@if(x)yes@else no@end`). `@word` that is not a tag (`@media`, `@import`,
`me@example.com`, and a tag name glued to a word and followed by `.x` or
`-x`, as in `bob@else.org`) is plain text, and so is a tag that needs arguments but has
no `(` after it (`@section of the page`). Write `@@if` to print `@if`.

### Whitespace

A line that contains only one tag or one `{{-- comment --}}` (plus spaces or
tabs) is removed entirely, including its newline, so tags do not leave blank
lines. This also applies to `@include`, `@yield` and `@!component`: their
output replaces the line without its indentation; a partial's own trailing
newline ends the line. Tags written inside a line keep the surrounding text
as is.

### `$loop`

Inside `@each`: `$loop.index` (0-based), `$loop.first`, `$loop.last`,
`$loop.length` (alias `$loop.total`), `$loop.isOdd` / `$loop.isEven` (1-based
position: the first row is odd), `$loop.parent` (the enclosing loop's
`$loop`, or nil).

Iterable values: arrays, ordered sets, sets, dictionaries (keys sorted when
they are all strings) and anything conforming to `NSFastEnumeration`. nil and
NSNull count as empty. Anything else is a render error.

### Scopes

- The data dictionary is the top scope, over engine globals.
- `@each` adds a scope for its item, key and `$loop`.
- `@include` shares the caller's scope.
- Components are isolated: they see engine globals, their props, `$props`
  (the props dictionary), `$slot` and `$slots`.

## Expressions

- Literals: `'str'`, `"str"` (escapes `\n \t \\ \' \" \uXXXX`), `12`, `1.5`,
  `true`, `false`, `null` (`nil`, `undefined` also), arrays `[1, 2]`,
  dictionaries `{ title: 'x', 'data-id': 3, post }` (shorthand `post` means
  `post: post`).
- Variables and paths: `post.title`, `post.author.name`, `items[0]`,
  `user['name']`, `post?.title` (same as `.`). Lookups never raise: a missing
  key, nil receiver or out-of-range index gives nil. Dictionaries use
  `objectForKey:`, other objects KVC (`valueForKey:`); `length`/`count` work
  on arrays, sets, dictionaries and strings. Keys from the memory-management
  families (`init...`, `copy...`, `new...`, `release`, `dealloc`...) are
  refused.
- Operators by increasing precedence: `? :`, `??` (nil-coalescing), `||` /
  `or`, `&&` / `and`, `== != === !==`, `< > <= >=`, `+ -`, `* / %`, unary
  `! not - +`, then member access / index / call.
- `&&` and `||` return one of their operands like JavaScript:
  `{{ title || 'Untitled' }}`.
- `==` is loose: `5 == '5'` is true, nil equals NSNull. `===` uses `isEqual:`.
- `+` concatenates when either side is a string; otherwise numbers. nil and
  NSNull count as 0 in arithmetic; numeric strings are converted; other
  values are a render error. Integer arithmetic stays integral; `7 / 2` is
  `3.5`; division by zero is a render error.
- Calls: `name(args...)` calls a registered helper (unknown helper = render
  error). Methods on objects cannot be called; zero-argument getters are
  reachable through paths (`user.fullName`).
- Truthiness: nil, NSNull, `NO`, `0`, empty strings and empty collections are
  false; everything else is true.

### Value formatting

nil/NSNull print nothing; integers print without a decimal point, doubles
with the shortest form that reads back exactly (`0.5`, `3`, `0.1 + 0.2` is
`0.30000000000000004`); booleans (including BOOL properties read through
KVC) print `true`/`false`;
NSDate prints `yyyy-MM-dd HH:mm:ss` in `engine.timeZone`; arrays print their
items joined with `,`; `KamoRenderable` prints `-renderHTML` raw; everything
else prints `-description`.

## Helpers

| Helper | Result |
|---|---|
| `upper(s)`, `lower(s)` | Case conversion. |
| `capitalize(s)` | First letter uppercased. |
| `truncate(s, n, suffix = '...')` | First `n` characters + suffix when longer. |
| `json(value)` | JSON text; sorted keys; `<`, `>`, `&`, `'` escaped as `\u00XX`, so `{{{ json(x) }}}` is safe inside `<script>`. |
| `default(value, fallback)` | `fallback` when value is nil, NSNull or `''` (`0` and `false` are kept). |
| `length(value)` | Count of a collection or string, 0 for nil. |
| `join(array, sep = ', ')` | Items formatted and joined. |
| `nl2br(s)` | Escapes `s` and turns newlines into `<br>` (returns safe HTML). |
| `date(value, format = 'yyyy-MM-dd HH:mm:ss')` | NSDate, Unix timestamp or ISO-8601 string, formatted with an `NSDateFormatter` pattern (en_US_POSIX, `engine.timeZone`). |
| `route(name, params)` | `-[KamoRouter urlFor:params:]` on `engine.router` (set by `useViews`). |
| `asset(path)` | `/path` (files in `public/`). |
| `safe(value)` / `raw(value)` | Marks a string as HTML so `{{ }}` does not escape it. |
| `range(start, end)` | Integers from start to end inclusive: `@each(i in range(1, 3))`. |
| `old(field, default = '')` | Previous input after a failed validation. `field` is a dotted path into `flash.old` (then the `old` variable): `old('address.city')`, `old('tags.0')`. |
| `hasError(field)`, `error(field)`, `errors(field)` | Validation errors for a flat dotted key (`'address.city'`): `flash.errors[field]`, then the `errors` variable. `error` gives the first message, `errors` all of them. |
| `csrfField()` | `<input type="hidden" name="_csrf" value="...">` from the `csrfToken` variable (KamoSecurity also exposes a ready-made `csrfField` variable). |

Custom helpers receive their arguments as an array (nil becomes `NSNull`)
and a `KamoViewHelperContext` that can read template variables:

```objc
[engine registerHelper:@"greet" block:^id(NSArray *args, KamoViewHelperContext *ctx) {
    return [NSString stringWithFormat:@"Hello %@ from %@", args[0], [ctx valueForVariable:@"appName"]];
}];
```

Return a `KamoViewSafeString` (or any `KamoRenderable`) to output HTML
unescaped. An exception raised by a helper becomes a render error at the
calling line.

## Data shared with other modules

| Variable | Set by | Content |
|---|---|---|
| `csrfToken` | KamoSecurity (ctx.locals) | The CSRF token (NSString). |
| `csrfField` | KamoSecurity (ctx.locals) | `KamoRenderable` hidden input; `{{ csrfField }}`. |
| `flash` (alias `flashMessages`) | KamoSecurity (ctx.locals) | Flash messages from the previous request (NSDictionary, empty if none). |
| `flash.errors` | KamoValidation | NSDictionary<flat dotted field, NSArray<NSString *>>. |
| `flash.old` | KamoValidation | Submitted input, nested as submitted (passwords and `_csrf` removed). |
| `old` | KamoSecurity (ctx.locals) | `flash.old`, or an empty dictionary. |
| `errors` | the app (ctx.locals, when rendering a form directly) | Same shape as `flash.errors` (`-[KamoValidationErrors dictionary]`). |
| `session`, `auth`, `user` | KamoSecurity (ctx.locals) | `KamoSession`, `KamoAuth`, the logged-in user (absent when logged out). |

## Errors

Rendering methods return nil and fill `NSError` (domain
`KamoViewErrorDomain`):

| Code | When |
|---|---|
| `KamoViewErrorNotFound` | The view file does not exist (or the name contains `..`). |
| `KamoViewErrorSyntax` | Template or expression syntax error. |
| `KamoViewErrorRender` | Runtime error: unknown helper, helper exception, bad iterable, division by zero, include recursion deeper than 64. |

The description starts with `file:line:` (`posts/index.kamo:12: unknown
helper 'foo'`), followed by `  in layouts/main.kamo:4` lines for each
include, component or layout it went through. `KamoViewErrorFileKey` and
`KamoViewErrorLineKey` hold the innermost location.

## Thread safety

An engine can render from any number of threads at once. Compiled templates
are immutable and cached behind a lock. Register helpers and globals at boot.

## Example

`resources/views/layouts/main.kamo`

```html
<!doctype html>
<html>
  <head>
    <title>@yield('title', 'Kamo')</title>
  </head>
  <body>
    @include('partials/nav')
    @flashMessage('notification')
      <p class="notice">{{ $message }}</p>
    @end
    @yield('content')
  </body>
</html>
```

`resources/views/posts/index.kamo`

```html
@layout('layouts/main')

@section('title')Posts@end

@section('content')
  <h1>Posts</h1>
  @each(post in posts)
    @!component('components/post_card', { post, number: $loop.index + 1 })
  @else
    <p>No posts yet.</p>
  @end

  <form method="POST" action="{{ route('posts.store') }}">
    {{ csrfField }}
    <input name="title" value="{{ old('title') }}">
    @error('title')
      <p class="error">{{ $message }}</p>
    @end
    <button>Create</button>
  </form>
@end
```

`resources/views/components/post_card.kamo`

```html
<article>
  <h2>{{ number }}. {{ post.title }}</h2>
  {{{ post.bodyHTML }}}
</article>
```

`kamo make:view posts/show` should create
`resources/views/posts/show.kamo`:

```html
@layout('layouts/main')

@section('title')Show@end

@section('content')
  <h1>Show</h1>
@end
```

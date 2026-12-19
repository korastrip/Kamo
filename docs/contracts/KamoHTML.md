# KamoHTML

Write HTML in Objective-C, with Tailwind classes as the first argument and
children in a block. Depends only on KamoHTTP (`KamoRenderable`).

```objc
#import <KamoHTML/KamoHTML.h>      // or <Kamo/Kamo.h>

[router get:@"/posts" handler:^id(KamoContext *ctx) {
    NSArray<Post *> *posts = [Post all];
    return Div(@"min-h-screen bg-gray-50 p-8", ^{
        H1(@"text-3xl font-bold", @"Hello Kamo");
        Ul(@"mt-4 space-y-2", ^{
            for (Post *post in posts) Li(@"text-gray-700", post.title);
        });
        A(@"text-blue-600 underline", @{@"href": @"/posts/new"}, @"New post");
    });
}];
```

The handler returns a `KamoNode`, which adopts `KamoRenderable`, so it is sent
as `text/html`. `[ctx.response html:node]` works too.

## Tags

One Capitalized function per tag (lowercase would collide with C's `div()` and
`main()`). Every tag accepts these shapes:

| Call                                         | Output |
|----------------------------------------------|--------|
| `Div()`                                      | `<div></div>` |
| `Div(@"p-4")`                                | `<div class="p-4"></div>` |
| `P(@"text-sm", @"Hi & bye")`                 | `<p class="text-sm">Hi &amp; bye</p>` |
| `Div(@"flex gap-2", ^{ ... })`               | children built by the block |
| `A(@"underline", @{@"href": @"/x"})`         | `<a class="underline" href="/x"></a>` |
| `A(@"underline", @{@"href": @"/x"}, @"Go")`  | `<a class="underline" href="/x">Go</a>` |
| `Form(@"space-y-4", @{@"method": @"post"}, ^{ ... })` | attributes and children |
| `Section(^{ ... })`                          | no classes |

Classes and text may be `nil`. Void elements (`Img`, `Input`, `Br`, `Hr`,
`Meta`, `Link`, `Source`, `Wbr`, `Col`) only take classes and attributes.

Available: `Html Head Body Title Script StyleTag Noscript Template Meta Link`,
`Main Header Footer Nav Section Article Aside Address H1..H6`,
`Div P Pre Blockquote Figure Figcaption Ul Ol Li Dl Dt Dd Details Summary Dialog Hr`,
`A Span Strong Em Small Mark Code Kbd Abbr Time Sub Sup Del Ins Q Cite Br Wbr`,
`Form Fieldset Legend Label Button Select Option Optgroup Textarea Output Progress Meter Input`,
`Table Caption Colgroup Thead Tbody Tfoot Tr Th Td Col`,
`Picture Video Audio Iframe Canvas Img Source`,
`Svg G Path Circle SvgRect Line Polyline Polygon`.
Anything else: `Element(@"my-widget", @"block", ^{ ... })`, same shapes.

Renamed: `<style>` is `StyleTag`, SVG `<rect>` is `SvgRect` (macOS headers
define `Style` and `Rect`). There is no `B`/`I`/`S`/`U` (`I` is a macro in
`<complex.h>`): use `Strong`, `Em`, `Del`, `Ins` or `Element(@"b", ...)`.

## How building works

A tag function creates a node, appends it to the element whose block is
running, runs its own children block with itself as the current element, and
returns the node. The current element is per thread, so pages are built
concurrently on GCD threads without locks. Blocks run synchronously: a node
created in a `dispatch_async` inside a block is not attached.

Plain Objective-C does the control flow:

```objc
Ul(@"divide-y", ^{
    for (Post *post in posts) {
        if (post.isDraft) continue;
        Li(@"py-2", ^{
            A(@"font-medium hover:underline", @{@"href": post.url}, post.title);
            Small(@"ml-2 text-gray-500", post.author.name);
        });
    }
});
```

Content helpers:

| Function | |
|----------|-|
| `Text(str)` | escaped text node |
| `Textf(@"%lu comments", n)` | escaped, with a format |
| `Raw(html)` | **unescaped**, trusted markup only (an SVG icon from your sources) |
| `Fragment(^{ ... })` | groups nodes without a wrapper |
| `KamoBuild(^{ ... })` | builds a fragment that is *not* attached (to reuse or pass around) |
| `Child(node)` | appends an existing node to the current element |

## Attributes

From a dictionary (written after `class`, in sorted key order, so output is
deterministic), or with helpers that act on the current element inside its
block:

```objc
Input(@"rounded border px-3 py-2", @{@"type": @"email", @"name": @"email", @"required": @YES});

Button(@"btn", ^{
    Attr(@"type", @"submit");
    Attr(@"disabled", form.isSubmitting);     // boolean attribute: present or absent
    Attr(@"tabindex", 0);                     // numbers: tabindex="0"
    Data(@"post-id", post.identifier);        // data-post-id="..."
    Aria(@"label", @"Save post");             // aria-label="..."
    AddClass(form.isSubmitting ? @"opacity-50" : nil);
    Text(@"Save");
});
```

`Attr` takes an `NSString`, a `BOOL` (boolean attribute), or a number
(`NSInteger`, `NSUInteger`, `double`, or an int constant such as `3`). An int
that is not a constant is a condition (C types `a == b` and `!flag` as int),
so cast an `int` variable holding a number to `NSInteger`.

Dictionary values: `NSString`; `@YES`/`NSNull` for a boolean attribute; `@NO`
removes it; other `NSNumber` use `stringValue`; `NSArray` is joined with
spaces. A `class` entry is added to the classes argument. Attribute names may
contain letters, digits, `- _ . : @` (Alpine's `@click`, `x-on:keyup` work);
anything else raises.

## Escaping

Text and every attribute value (including classes) are escaped (`& < > " '`).
`Raw()` is the only way to emit markup as-is. `KamoHTMLEscape(str)` is public.

Text inside `Script` and `StyleTag` is the exception: browsers do not decode
entities there, so it is written as is (`a && b`, `a > b`, quotes). Only what
would close the element early is changed: `</script` (any case) becomes
`<\/script` (`</style` in a style, `<\/style`) and `<!--` in a script becomes
`<\!--`, which mean the same inside JavaScript strings and CSS. Never put
untrusted input in a script: pass data through a `data-` attribute instead.

## Components

A component is a plain function (or method) returning a `KamoNode *`. Props are
parameters; children are a `KamoChildren` block; caller classes are merged
with `TwMerge` so they override the defaults. Call it inside any block and it
attaches itself like a tag.

```objc
// app/Views/Card.h
KamoNode *Card(NSString *title, NSString *_Nullable classes, KamoChildren body);

// app/Views/Card.m
KamoNode *Card(NSString *title, NSString *_Nullable classes, KamoChildren body) {
    return Article(TwMerge(@"rounded-xl bg-white p-6 shadow-sm", classes), ^{
        H2(@"text-lg font-semibold text-gray-900", title);
        Div(@"mt-2 text-gray-600", body);
    });
}

// anywhere
Main(@"mx-auto grid max-w-4xl gap-6 p-8 md:grid-cols-2", ^{
    Card(@"Posts", nil, ^{ Textf(@"%lu published", (unsigned long)posts.count); });
    Card(@"Drafts", @"bg-amber-50 shadow-none", ^{ Text(@"Nothing yet"); });
});
```

Do not name a component like a tag (`Button`, `Header`, `Label`...): use
`PrimaryButton`, `PageHeader`, etc.

## Documents and layouts

```objc
KamoNode *Layout(NSString *title, KamoChildren content) {
    return Document(title, ^{
        TailwindCDN();                       // production: Stylesheet(@"/css/app.css")
    }, ^{
        AddClass(@"min-h-full bg-gray-50 text-gray-900 antialiased");   // on <body>
        Nav(@"border-b bg-white px-6 py-3", ^{ A(@"font-bold", @{@"href": @"/"}, @"Kamo"); });
        Main(@"mx-auto max-w-3xl p-6", content);
    });
}
```

`Document(title, body)`, `Document(title, head, body)` and
`Document(@{@"lang": @"fr", @"class": @"h-full"}, title, head, body)` emit the
doctype, `<html lang="en">`, a head with charset, viewport and title, then
`<body>`. `Doctype()` and the `Html/Head/Body` tags are there for full control.

## Tailwind helpers

### `Tw(...)`: combine classes (clsx)

No terminator; `nil` arguments are skipped, so conditionals work inline.

```objc
Button(Tw(@"rounded px-4 py-2",
          primary ? @"bg-blue-600 text-white" : @"bg-gray-100 text-gray-900",
          @{@"opacity-50 cursor-not-allowed": @(disabled)}), @"Save");
```

Arguments: `NSString` (whitespace normalized), `nil`/`NSNull` (skipped),
`NSDictionary` of class -> condition, `NSArray` (flattened). Duplicates are
removed. `Tw` does not resolve conflicts.

### `TwMerge(...)` / `+[KamoTailwind mergeClasses:]`: resolve conflicts

Like tailwind-merge: the last class of a group wins.

```objc
TwMerge(@"px-4 py-2 bg-blue-600 hover:bg-blue-700", @"px-6 bg-red-600")
// "py-2 hover:bg-blue-700 px-6 bg-red-600"
[KamoTailwind mergeClasses:@"p-4 px-2"]   // "p-4 px-2"  (px refines p)
[KamoTailwind mergeClasses:@"px-2 p-4"]   // "p-4"
```

Understands variants (`hover:`, `md:`, `dark:`, `[&>*]:`; order-insensitive),
important (`!p-4`, `p-4!`), negatives (`-mt-2`), arbitrary values (`p-[3px]`,
`text-[14px]` vs `text-[#333]`), CSS variable shorthand (`bg-(--brand)`),
arbitrary properties (`[mask-type:alpha]`), opacity modifiers
(`bg-black/50`) and `text-lg/7`.

Covered groups: display, position, visibility, isolation, box sizing, float,
clear, overflow (+x/y), z-index, inset and top/right/bottom/left/start/end,
padding and margin (every side and axis), space-x/y, width, height, size,
min/max width and height, flex direction/wrap, flex, grow, shrink, basis,
order, grid columns/rows, col/row spans and start/end, grid flow, auto
cols/rows, gap (+x/y), justify content/items/self, align items/content/self,
place content/items/self, font size, weight and family, font style, letter
spacing, line height, text align, color, decoration line/style/color/thickness,
transform, overflow and wrap, whitespace, word break, vertical align, list
style, background color/image/size/position/repeat/attachment/clip/origin,
border width and color (every side), border style, radius (every side and
corner), outline width/style/color/offset, ring width/color/offset, shadow
size and color, drop/inset shadow, opacity, blend modes, cursor, pointer
events, select, resize, transition, duration, easing, delay, animation, scale,
rotate, translate, skew, object fit/position, aspect ratio, columns, line
clamp, fill, stroke, blur, accent, caret.

Not covered (both classes are kept): divide, gradients stops (`from-*`,
`via-*`, `to-*`), filters other than blur, scroll margin/padding, touch,
snap, tables' border spacing, `truncate` vs text-overflow, and custom
utilities. `text-lg` does not remove `leading-*` (in Tailwind v4 `leading-*`
wins anyway).

### `KamoVariants`: cva-like component variants

```objc
static KamoVariants *ButtonStyles(void) {
    static KamoVariants *styles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        styles = [KamoVariants base:@"inline-flex items-center justify-center rounded-md font-medium transition-colors"
                           variants:@{
            @"intent": @{@"primary":   @"bg-blue-600 text-white hover:bg-blue-700",
                         @"secondary": @"bg-gray-100 text-gray-900 hover:bg-gray-200",
                         @"danger":    @"bg-red-600 text-white hover:bg-red-700"},
            @"size":   @{@"sm": @"h-8 px-3 text-sm", @"md": @"h-10 px-4", @"lg": @"h-12 px-6 text-lg"},
            @"block":  @{@"true": @"w-full"},
        }
                          compounds:@[@{@"intent": @"danger", @"size": @"lg", @"class": @"font-bold"}]
                           defaults:@{@"intent": @"primary", @"size": @"md"}];
    });
    return styles;
}

KamoNode *PrimaryButton(NSString *label, NSDictionary *variant, NSString *_Nullable classes) {
    return Button([ButtonStyles() classes:variant extra:classes], @{@"type": @"submit"}, label);
}

PrimaryButton(@"Delete", @{@"intent": @"danger", @"block": @YES}, @"mt-4");
```

Variants apply in sorted name order, then compounds, then `extra`, and the
result goes through `mergeClasses:`. `@YES`/`@NO` select the `"true"`/`"false"`
entries; `NSNull` clears a default. Instances are immutable and thread-safe.

## Tailwind setup

**Development**: `TailwindCDN()` adds the Tailwind v4 browser build
(`<script src="https://cdn.jsdelivr.net/npm/@tailwindcss/browser@4">`), which
compiles classes in the browser. Not for production.

**Production**: build a stylesheet with the
[Tailwind v4 standalone CLI](https://tailwindcss.com/docs/installation/tailwind-cli)
(single binary, no Node needed) scanning the Objective-C sources.

`resources/css/app.css`:

```css
@import "tailwindcss";
@source "../../app";
```

```sh
tailwindcss -i resources/css/app.css -o public/css/app.css --minify   # build
tailwindcss -i resources/css/app.css -o public/css/app.css --watch    # dev
```

and in the layout: `Stylesheet(@"/css/app.css")`. Tailwind finds classes by
scanning source text, so **classes must appear as complete string literals**:
`@"bg-red-600"` works, `[NSString stringWithFormat:@"bg-%@-600", color]` does
not. Keep variant tables (`KamoVariants`, dictionaries) with full class names.
Add `@source` lines for other folders that contain classes (e.g.
`@source "../views";` for `.kamo` templates).

## Debugging

`-renderPrettyHTML` indents the tree (whitespace between inline elements is not
preserved; `pre`, `textarea`, `script` and `style` are printed as-is).
`-description` returns the compact HTML.

## Gotchas

- An argument typed `id` (e.g. `dict[@"title"]`) makes the call ambiguous:
  cast it, `Li(nil, (NSString *)item[@"title"])`.
- A literal `nil` as the second argument is ambiguous (`P(@"x", nil)`); use
  `P(@"x")`. A `nil` *variable* typed `NSString *` is fine.
- `Attr(name, BOOL)` is for boolean attributes; numbers go as strings or in
  the attributes dictionary (`@{@"rows": @3}`).
- Attribute helpers (`Attr`, `AddClass`, ...) raise outside a children block.
- A built tree is read-only in practice: render it from any thread, cache it,
  `Child()` it into several pages. Do not mutate a node another thread renders.

## API summary

| Header | Contents |
|--------|----------|
| `KamoNode.h` | `KamoNode` (`renderHTML`, `renderPrettyHTML`, `renderHTMLInto:`, attributes, children), `KamoHTMLEscape` |
| `KamoBuilder.h` | `Text`, `Textf`, `Raw`, `Fragment`, `KamoBuild`, `Child`, `Element`, `KamoMakeElement`, `Attr`, `Attrs`, `AddClass`, `Data`, `Aria`, `KamoCurrentElement`, `KamoChildren` |
| `KamoTags.h` | tag functions, `Doctype`, `Document`, `Stylesheet` |
| `KamoTailwind.h` | `Tw`, `TwMerge`, `KamoTailwind`, `TailwindCDN`, `KamoTailwindCDNURL` |
| `KamoVariants.h` | `KamoVariants` |

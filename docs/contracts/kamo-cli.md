# kamo CLI

The `kamo` command line tool: creates applications, runs them in development,
generates files and forwards database commands to the app binary. It only
needs Foundation (it does not link the framework). Project templates are
embedded in the binary, so an installed `kamo` works from any directory.

```sh
cmake -S . -B build -G Ninja && cmake --build build --target kamo
sudo cmake --install build          # installs bin/kamo (and the framework)
```

Every command accepts `-h` / `--help`. `kamo help <command>` does the same.
Exit codes: `0` success, `1` failure, `2` usage error (also `kamo` alone).

Commands that act on an application (everything except `new`, `help`,
`list`, `version`, `about` outside an app and `key:generate --show`) look for
it in the current directory and its parents: the first directory holding both
`CMakeLists.txt` and `start/routes.m`.

## Global options

Accepted anywhere for built-in commands (before `--`), and before the command
name for commands forwarded to the app (`kamo -q migration:run`; arguments
after a forwarded command's name reach the app unchanged, except `-h` /
`--help` before `--`, which print the command's help instead of running it,
for the forwarded commands below and for the app's own).

| Option | |
|---|---|
| `-h, --help` | Help for the command (`kamo --help` alone: the command list) |
| `-V, --version` | Print `kamo <version>`. `kamo -v` alone, `kamo --version` and `kamo version` do the same |
| `-q, --quiet` | Print nothing but errors; implies `-n` |
| `-v`, `-vv`, `--verbose` | More output: `new` lists every file, `build`/`serve`/forwarded commands show the CMake output, `routes` shows middleware |
| `-n, --no-interaction` | Never prompt: every question takes its non-interactive default |
| `--ansi` / `--no-ansi` | Force colors on / off |

## Terminal output

Output comes from `KamoTerminal` (`Sources/KamoCore/KamoTerminal.{h,m}`,
Foundation only), compiled into the CLI and also used by application commands
(`app.terminal`), so both look the same:

- Colors when stdout is a TTY, unless `NO_COLOR` is set or `TERM=dumb`;
  `FORCE_COLOR` (anything but `0`) forces them; `--ansi`/`--no-ansi` win.
- Prompts only when stdin and stdout are TTYs (and not `-n`/`-q`); spinners
  only when stdout is a TTY. Width: the TTY's, else `COLUMNS`, else 80, at
  most 150. ASCII boxes when `TERM=dumb`.
- Badges (Artisan style), with a blank line around them; `INFO`/`DONE` on
  stdout, `WARN`/`ERROR` on stderr: `  INFO  Application key set successfully.`
- File actions (Ace style): `  DONE:    create app/Models/Post.h`,
  `  SKIPPED: create app/Models/Post.m (already exists)`.
- Task rows with dotted leaders and timing:
  `  Building blog ........................................ 1.2s DONE` (or
  `FAIL`, `SKIPPED`). On a TTY a spinner turns while the task runs.
- Prompts (Laravel Prompts style boxes): text (validated, Backspace edits),
  select (↑/↓ or j/k, Enter), confirm (←/→, y/n, Enter). Ctrl-C cancels:
  the command exits with 1.

When `kamo` runs the app (forwarded commands, `serve`), it passes its settings
through the environment: `FORCE_COLOR=1` or `NO_COLOR=1`, `KAMO_VERBOSITY`
(-1 quiet to 2), `KAMO_NO_INTERACTION=1` and `KAMO_CLI=1` (the app then
writes `kamo <command>` in its help and errors).

## Project

### `kamo new [<name>] [--kamo-path <dir>] [--kamo-ref <ref>] [--git|--no-git] [--migrate|--no-migrate] [-f|--force]`

Creates `<name>/` (a path is accepted; its last component names the app, the
CMake project and the executable: a letter, then letters, digits, `_` or `-`).
Refuses a non-empty directory unless `--force`, which writes into it and
overwrites files with the same names.

On a terminal (`-n` turns this off) it shows the kamo logo and asks, for what
the flags do not already answer:

1. "What is the name of your application?" when `<name>` is missing
   (validated as above). Without a terminal (or with `-n`) a missing name is
   a usage error (2): `ERROR  The application name is missing (it is only
   asked for on a terminal, without -n).`, then `Usage: kamo new <name>
   [--kamo-path <dir>] [--kamo-ref <ref>] [--git|--no-git]
   [--migrate|--no-migrate] [-f|--force]` and ``See `kamo new --help` for
   details.`` (two names: `kamo new takes one application name.`, same lines).
2. "<name> is not empty. Create the application in it anyway?" (default no)
   instead of failing when the directory is not empty and `--force` is absent.
3. "Initialize a git repository?" (default yes; only when `git` is in PATH).
4. "Build the app and run the database migrations?" (default yes; only when
   `cmake` is in PATH). Its hint says the first build compiles Kamo too
   ("about a minute") when it will: with `--kamo-path`, or when no installed
   Kamo is found (fetched from GitHub); with an installed Kamo there is none.

Without a terminal nothing is asked: no git repository, no build (the
behaviour of earlier versions). Then it runs, as task rows:
`Generating APP_KEY`, `Creating the application files` (`N files`; `-v`
lists each file), `Initializing a git repository` (`git init`, `git add -A`,
`git commit -m "Initial commit"`; skipped inside an existing work tree; if
the commit fails for lack of a git identity, the files stay staged and the row says `not committed: no git identity`), and
with `--migrate` `Configuring/Building <name>` (build/debug) and `Running
migrations`. It ends with a sticker of next steps (`cd <name>`,
`kamo migration:run` unless it ran, `kamo serve --watch`, the URL) and where
Kamo comes from. A failed git or build step exits 1 (the files stay).

| Option | |
|---|---|
| `--kamo-path <dir>` | Build against a local Kamo checkout (must contain `Sources/Kamo/Kamo.h`). Stored as the default of the `KAMO_PATH` cache variable: absolute if given absolute, otherwise relative to the app directory (`kamo new blog --kamo-path ..` run from `Examples/` stores `../..`), which the generated `CMakeLists.txt` resolves against itself. |
| `--kamo-ref <ref>` | Git tag or branch fetched from GitHub when needed (default `main`). |
| `--git` / `--no-git` | Initialize a git repository (needs `git`) / don't. |
| `--migrate` / `--no-migrate` | Build the app and run its migrations (needs `cmake`) / don't. |
| `-f, --force` | Write into a non-empty directory. |

The generated `CMakeLists.txt` (CMake 3.24+) finds Kamo in this order:
`add_subdirectory(KAMO_PATH)` when `KAMO_PATH` is set (configuring fails if it
is not a Kamo checkout), else `find_package(Kamo CONFIG)` (installed), else
`FetchContent` of https://github.com/korastrip/Kamo at `KAMO_GIT_REF`.
`-DKAMO_PATH=` switches an app made with `--kamo-path` back to the last two.
Every `.m` under `main.m`, `start/`, `app/` and `database/` is compiled into
one executable linked with `Kamo::Kamo`, with the project root on the include
path (`#import "app/Models/User.h"`).

Editor support (clangd: Zed, VS Code...): the build exports
`compile_commands.json` (`CMAKE_EXPORT_COMPILE_COMMANDS`), and a Debug
configure whose build directory is inside the project (`build/debug`, what
`kamo serve`/`build` use) makes `<root>/compile_commands.json` a relative
symlink to it, refreshed at each configure, on macOS and Linux. A regular file
with that name is left alone; failing to create the link never fails the
build. `.gitignore` ignores the link, and `.clangd` (`CompileFlags:
CompilationDatabase: build/debug`) points clangd at the build even without it.
So editors see Kamo's headers and flags once the app has been built once.

Generated files:

```
CMakeLists.txt  main.m  README.md  Dockerfile  Caddyfile
.env  .env.example  .gitignore  .dockerignore  .clangd
start/routes.m                     GET / (HomeController#index, "home"), GET /html ("html"), GET /health
start/kernel.m                     logger, static files, method spoofing, shield, session, CSRF, auth + named "auth"/"guest"
app/Controllers/HomeController.{h,m}
app/Models/User.{h,m}              KamoModel + KamoAuthenticatable, hashes `password` in -beforeSave
app/Views/WelcomePage.{h,m}        KamoHTML document (Tailwind CDN in dev, /css/tailwind.css in production)
app/Views/FeatureCard.{h,m}        KamoHTML component
app/Middleware/  app/Validators/  database/seeders/   (empty, .gitkeep)
database/migrations/Migration_<timestamp>_CreateUsers.m
resources/views/layouts/main.kamo  resources/views/partials/nav.kamo  resources/views/home.kamo
resources/css/app.css              Tailwind entry (optional)
public/css/app.css  public/favicon.svg  public/robots.txt
```

`main.m` returns `KamoApplicationMain(argc, argv, boot)`; the boot block calls
`[app useViews]` (global `appName`), `[KamoORM
registerCommandsWithApplication:app]`, `KamoRegisterMiddleware(app)` and
`KamoRegisterRoutes(app.router)`. An exception while booting prints `error:
<name>: <reason>` and exits 1.

`.env` gets a fresh `APP_KEY`; `.env.example` has it empty. Both list
`KAMO_ENV`, `HOST` (127.0.0.1 in development), `PORT`, `APP_KEY`, `APP_DEBUG`,
`LOG_LEVEL`, `DB_PATH`, `SESSION_DRIVER`.

The `Dockerfile` is multi-stage: a toolchain stage with the same recipe as
`docker/toolchain.Dockerfile` (skip it with
`--build-arg KAMO_TOOLCHAIN=kamo-toolchain`), a build stage (Kamo fetched from
GitHub, or `--build-arg KAMO_PATH=/src/vendor/Kamo` for a copy inside the
build context), and a `debian:trixie-slim` runtime with `/app/<name>`,
`resources/`, `public/`, `KAMO_ENV=production`, `DB_PATH=/data/app.sqlite3`
and a `/data` volume, running as a non-root user. Secrets come from
`--env-file .env.production` (ignored by git and docker). The `Caddyfile`
reverse-proxies a domain to `127.0.0.1:3333`.

Running `kamo new <dir> --force` over an existing app does not add a second
users migration.

### `kamo key:generate [--show] [--force]`

Writes `APP_KEY=base64:<base64 of 32 bytes from /dev/urandom>` to `.env`,
replacing the existing line in place (other lines, comments and `export`
prefixes are kept) or appending it. A missing `.env` is created from
`.env.example`. An existing non-empty key is kept unless `--force`.
`--show` prints a new key alone on stdout (even with `-q`) and writes nothing
(works outside an app).

## Development

### `kamo serve [--watch] [--port N] [--host H]`

Configures `build/debug` with CMake the first time (`-G Ninja` when `ninja` is
in PATH, `CMAKE_BUILD_TYPE=Debug`), builds the app target, then runs
`build/debug/<name> serve [--host H] [--port N]` from the project root (so
`.env`, `resources/` and `public/` resolve). Build output goes to
`build/debug/kamo-build.log` and is printed only when the build fails (`-v`
shows it); the steps are task rows (`Configuring blog (debug)`, `Building
blog`), and an up-to-date build prints nothing.
SIGINT/SIGTERM/SIGHUP are forwarded to the app; Ctrl-C exits with 0.

`--watch` polls every 0.4 s the modification dates of `.m`, `.h` and `.c`
files under `app/`, `start/`, `database/`, plus `main.m` and every
`CMakeLists.txt` there. On a change (added, removed or modified, debounced) it
stops the server (SIGTERM, SIGKILL after 5 s), rebuilds and restarts it. A
failed build keeps watching; an app that exits on its own is reported and
restarted on the next change. Templates in `resources/views` are reloaded by
the view engine in debug mode and need no restart.

### `kamo build [--release]`

Configures (first time) and builds `build/debug`, or `build/release` with
`--release` (`CMAKE_BUILD_TYPE=Release`). Full build output is shown (`-q`:
only on failure), then `INFO  Built [build/debug/blog] in 3.4s.`. Delete
`build/` to reconfigure from scratch.

## Forwarded commands

These build the app (debug, quietly; `build/release` when the environment
has `KAMO_BUILD=release`, e.g. on a server) and run `build/<config>/<name>
<command> [arguments...]` from the project root; arguments are passed
unchanged and the app's exit code is returned.

| Command | Provided by |
|---|---|
| `kamo routes [-v\|--verbose] [--json]` | KamoCore |
| `kamo migration:run` | KamoORM |
| `kamo migration:rollback [--force]` | KamoORM |
| `kamo migration:status` | KamoORM |
| `kamo migration:reset [--force]` | KamoORM |
| `kamo migration:fresh [--seed] [--force]` | KamoORM |
| `kamo db:seed [<SeederClass>...] [--force]` | KamoORM |

Their help (`kamo routes --help`, `kamo help routes`) lists these options
(`--force`: run it even with `KAMO_ENV=production`); the app parses them.

Their output (see the KamoCore and KamoORM contracts) follows Artisan:
`INFO  Running migrations.` then one dotted row per migration with its
duration and `DONE`/`FAIL`; `migration:status` rows end with `[batch] Ran`,
`Pending` or `[batch] Missing`; `routes` prints colored methods, the pattern
with `:params` highlighted, `name › Controller#action` and
`Showing [N] routes`.

Unknown command names are resolved in this order:

1. A command the app registers (`registerCommand:summary:handler:`), as listed
   by an existing build (`<binary> help --raw`): forwarded (with `-h`/`--help`:
   its help, usage `kamo <name> [arguments...]`, without building).
2. A name with a colon whose namespace is not `make`/`key`: forwarded when
   the namespace is one kamo knows (`db:wipe`) or when no built-in command is
   close (`cache:clear`); a typo of a built-in (`migraton:run`) is not.
3. Inside an app, a name without a colon that no built-in command resembles:
   forwarded. An app that does not know it either answers like kamo:
   `ERROR  Command "foo" is not defined.` with its "Did you mean" or
   ``Run `kamo list` to see every command.``, exit 2.
4. Otherwise: `ERROR  Command "serv" is not defined. Did you mean "serve"?`
   (or a `⇂` list: up to 5 close names by edit distance or prefix, or every
   command of a namespace when the name is one, such as `make`), exit 2. On a terminal kamo asks
   instead: "Run "serve" instead?" (default no) for one candidate, a select
   for several, and runs the choice with the same arguments.

## Generators

All take one name, accept `-f, --force` (every usage line ends with
`[--force]`), and refuse to write anything when a
target file exists (every conflict is listed as `SKIPPED: create <path>
(already exists)`, then an ERROR). Each written file is a `DONE:    create
<path>` line (`overwrite` with `--force`); a follow-up hint (the route to add,
the middleware registration, how to render a view) is an `INFO` badge with the
code highlighted. Names may be written
`blog_post`, `blog-post`, `blogPost` or `BlogPost`; they must start with a
letter and contain only letters, digits, `_`, `-`.

The class (or component function) a generator would create must not reuse a
name `<Kamo/Kamo.h>` already brings in, on either platform: CoreServices types
on macOS (`Comment`, `Handle`, `Point`, `Rect`, `Size`, `Style`...), libobjc2
on Linux (`Method`, `Ivar`), `Class`, `Protocol`, `Object`, KamoHTML
functions (`Article`, `Video`, `P`, `H1`, `Text`, `Data`...: a model with such
a name compiles with a warning but is not a KamoModel), and classes the
runtime already has. Names starting with `Kamo` or `NS` plus a capital are
refused too, checked on the name as typed as well (`NSThing` would otherwise
become `NsThing`). The list (`Sources/kamo-cli/KamoCLIReservedNames.m`) is
generated by `scripts/reserved-names.sh [linux]`, which compiles a model and a
component for every candidate; the KamoHTML function names are also listed in
`KamoCLIGenerators.m`, so one-letter tags (`P`, `A`, `Q`, `G`) and headings
are covered. Such a name is a usage error (2), nothing is written:

```
  ERROR  Comment is already used by Foundation, the system headers or Kamo: a class with this name would not compile or would clash at runtime.
         Pick another name, e.g. AppComment, or a more specific one (PostComment rather than Comment).
```

| Command | Files | Naming |
|---|---|---|
| `make:controller <name> [-r, --resource]` | `app/Controllers/<X>Controller.{h,m}` | pluralized: `post`, `Posts`, `posts_controller` -> `PostsController`. Plain: an `index:` action. `--resource`: `index create store show edit update destroy`. Prints the route line to add. |
| `make:model <name> [-m] [-c] [-r] [-s] [-a]` | `app/Models/<X>.{h,m}` | singularized: `posts` -> `Post` (uncountable words stay as typed: `Data`, `Media`, `News`, `Feedback`...); `+tableName` returns the pluralized snake case (`BlogPost` -> `blog_posts`). `-m, --migration` also runs `make:migration create_<table>`; `-c, --controller` creates `<Xs>Controller` (plain), `-r, --resource` a resource controller; `-s, --seed` creates `<X>Seeder`; `-a, --all` = migration + seeder + resource controller. |
| `make:migration <name>` | `database/migrations/Migration_<YYYYMMDDHHMMSS>_<Name>.m` | `create_posts` / `CreatePostsTable` -> `CreatePosts` with `createTable:@"posts"` / `dropTable:`; other names -> empty `up:` / `down:`. UTC timestamp, always later than the newest existing migration (so order is kept within one second). Refuses a second migration with the same name part. |
| `make:middleware <name>` | `app/Middleware/<X>Middleware.{h,m}` | `auth` -> `AuthMiddleware`. Prints the `registerMiddleware:named:` line. |
| `make:view <path>` | `resources/views/<path>.kamo` | `posts/index` or `posts.index`; segments snake_cased; `..` refused. Uses `@layout('layouts/main')`. |
| `make:validator <name>` | `app/Validators/<X>Validator.{h,m}` | `create_post` -> `CreatePostValidator` with a cached `+schema` (`KamoV.object`). |
| `make:seeder <name>` | `database/seeders/<X>Seeder.m` | `users` -> `UserSeeder` (`- (void)run:(KamoDatabase *)db`). |
| `make:component <name>` | `app/Views/<X>.{h,m}` | `user_card` -> `KamoNode *UserCard(NSString *title, NSString *classes, KamoChildren body)`. Names of KamoHTML functions (`Button`, `Header`, `P`...) are refused (with their own message), and reserved names as above. |

## Other

### `kamo list [<namespace>] [--raw]`

Artisan-style: `Kamo Framework <version>`, usage, the global options, then
the commands without a namespace followed by one block per namespace
(`db`, `key`, `make`, `migration`, and those of the app). Inside an app that
was built already, the commands it registers are listed too. `kamo list make`
shows one namespace; `--raw` prints `name<TAB>summary` lines only. `kamo`
alone and `kamo help` print the same list (`kamo` alone exits 2).

### `kamo help [<command>]`, `kamo <command> --help`

Description, usage, options (the command's, then the global ones; forwarded
commands only take `-h`) and details. A command the app registers (listed by
its last build, as for `kamo list`) gets the same page from its summary:
usage `kamo <name> [arguments...]`, "Registered by the application". An
unknown name: `ERROR  Command "x" is not defined.` with a "Did you mean"
(app commands included) or ``Run `kamo list` to see every command.``, exit 2.

### `kamo about [--only=<section>] [--json]`

Rows with dotted leaders, in sections:

- Environment: kamo CLI version, platform, Foundation (Apple / GNUstep Base),
  compiler, CMake, Ninja, Git versions (or `not found`), the installed Kamo
  prefix (the `CMAKE_PREFIX_PATH` entry or `bin/`-parent of a PATH entry that
  holds `lib/cmake/Kamo/KamoConfig.cmake`, what `find_package` finds).
- Application (inside an app): name, root, where Kamo comes from (`KAMO_PATH`
  checkout, installed, or GitHub at `KAMO_GIT_REF`), `KAMO_ENV`, debug,
  APP_KEY set or not, URL (HOST/PORT), database file and size, debug and
  release builds with their age.
- Files: number of controllers, models, middleware, migrations, seeders, views.

`--only=environment|application|files` keeps one section; `--json` prints
`{"application": {...}, "environment": {"kamo_cli": ...}, "files": {...}}`
(keys are the labels in snake case, sorted; 2-space indent; slashes are not
escaped).

### `kamo version`

Prints `kamo <version>`.

## Source layout (for contributors)

`Sources/kamo-cli/`: `main.m` (entry), `KamoCLI` (context, dispatch, help),
`KamoCLIArguments` (option parsing), `KamoCLIAbout` (`about`, installed Kamo
detection), `KamoCLINames` (inflection, naming),
`KamoCLIEnvFile` (`.env` editing, APP_KEY), `KamoCLITemplates` + generated
`KamoCLITemplateData.c` (embedded `templates/**/*.tpl`, `%{placeholder}`
substitution; `dot-x` file names become `.x`, `TIMESTAMP` in a path becomes
the migration timestamp), `KamoCLIProject` (project root, safe writes),
`KamoCLIGenerators` (`make:*`), `KamoCLINew` (`new`, `key:generate`),
`KamoCLIBuild` (`build`, `serve`, forwarding, watch snapshots),
`KamoCLIProcess` (fork/exec, wait, signal forwarding), plus
`Sources/KamoCore/KamoTerminal.m` (output, tasks, prompts). Tests:
`Tests/kamo-cli/`, target `KamoCLITests`.

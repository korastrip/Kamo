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
Exit codes: `0` success, `1` failure, `2` usage error. Output is colored when
stdout is a terminal and `NO_COLOR` is unset.

Commands that act on an application (everything except `new`, `help`,
`--version` and `key:generate --show`) look for it in the current directory
and its parents: the first directory holding both `CMakeLists.txt` and
`start/routes.m`.

## Project

### `kamo new <name> [--kamo-path <dir>] [--kamo-ref <ref>] [--force]`

Creates `<name>/` (a path is accepted; its last component names the app, the
CMake project and the executable: a letter, then letters, digits, `_` or `-`).
Refuses a non-empty directory unless `--force`, which writes into it and
overwrites files with the same names.

| Option | |
|---|---|
| `--kamo-path <dir>` | Build against a local Kamo checkout (must contain `Sources/Kamo/Kamo.h`). Stored as the default of the `KAMO_PATH` cache variable: absolute if given absolute, otherwise relative to the app directory (`kamo new blog --kamo-path ..` run from `Examples/` stores `../..`), which the generated `CMakeLists.txt` resolves against itself. |
| `--kamo-ref <ref>` | Git tag or branch fetched from GitHub when needed (default `main`). |
| `-f, --force` | Write into a non-empty directory. |

The generated `CMakeLists.txt` (CMake 3.24+) finds Kamo in this order:
`add_subdirectory(KAMO_PATH)` when `KAMO_PATH` is set (configuring fails if it
is not a Kamo checkout), else `find_package(Kamo CONFIG)` (installed), else
`FetchContent` of https://github.com/korastrip/Kamo at `KAMO_GIT_REF`.
`-DKAMO_PATH=` switches an app made with `--kamo-path` back to the last two.
Every `.m` under `main.m`, `start/`, `app/` and `database/` is compiled into
one executable linked with `Kamo::Kamo`, with the project root on the include
path (`#import "app/Models/User.h"`).

Generated files:

```
CMakeLists.txt  main.m  README.md  Dockerfile  Caddyfile
.env  .env.example  .gitignore  .dockerignore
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
`--show` prints a new key and writes nothing (works outside an app).

## Development

### `kamo serve [--watch] [--port N] [--host H]`

Configures `build/debug` with CMake the first time (`-G Ninja` when `ninja` is
in PATH, `CMAKE_BUILD_TYPE=Debug`), builds the app target, then runs
`build/debug/<name> serve [--host H] [--port N]` from the project root (so
`.env`, `resources/` and `public/` resolve). Build output goes to
`build/debug/kamo-build.log` and is printed only when the build fails.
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
`--release` (`CMAKE_BUILD_TYPE=Release`). Full build output is shown. Delete
`build/` to reconfigure from scratch.

## Forwarded commands

These build the app (debug, quietly) and run `build/debug/<name> <command>
[arguments...]` from the project root; arguments are passed unchanged and the
app's exit code is returned.

| Command | Provided by |
|---|---|
| `kamo routes` | KamoCore |
| `kamo migration:run` | KamoORM |
| `kamo migration:rollback` | KamoORM |
| `kamo migration:status` | KamoORM |
| `kamo migration:reset` | KamoORM |
| `kamo migration:fresh [--seed]` | KamoORM |
| `kamo db:seed [SeederClass...]` | KamoORM |

Any other command containing `:` that is not `make:*` / `key:*` is forwarded
the same way, so commands an app registers with
`registerCommand:summary:handler:` work as `kamo <name>`.

## Generators

All take one name, accept `-f, --force`, and refuse to write anything when a
target file exists (every conflict is listed). Names may be written
`blog_post`, `blog-post`, `blogPost` or `BlogPost`; they must start with a
letter and contain only letters, digits, `_`, `-`.

| Command | Files | Naming |
|---|---|---|
| `make:controller <name> [-r, --resource]` | `app/Controllers/<X>Controller.{h,m}` | pluralized: `post`, `Posts`, `posts_controller` -> `PostsController`. Plain: an `index:` action. `--resource`: `index create store show edit update destroy`. Prints the route line to add. |
| `make:model <name> [-m, --migration]` | `app/Models/<X>.{h,m}` | singularized: `posts` -> `Post`; `+tableName` returns the pluralized snake case (`BlogPost` -> `blog_posts`). `--migration` also runs `make:migration create_<table>`. |
| `make:migration <name>` | `database/migrations/Migration_<YYYYMMDDHHMMSS>_<Name>.m` | `create_posts` / `CreatePostsTable` -> `CreatePosts` with `createTable:@"posts"` / `dropTable:`; other names -> empty `up:` / `down:`. UTC timestamp, always later than the newest existing migration (so order is kept within one second). Refuses a second migration with the same name part. |
| `make:middleware <name>` | `app/Middleware/<X>Middleware.{h,m}` | `auth` -> `AuthMiddleware`. Prints the `registerMiddleware:named:` line. |
| `make:view <path>` | `resources/views/<path>.kamo` | `posts/index` or `posts.index`; segments snake_cased; `..` refused. Uses `@layout('layouts/main')`. |
| `make:validator <name>` | `app/Validators/<X>Validator.{h,m}` | `create_post` -> `CreatePostValidator` with a cached `+schema` (`KamoV.object`). |
| `make:seeder <name>` | `database/seeders/<X>Seeder.m` | `users` -> `UserSeeder` (`- (void)run:(KamoDatabase *)db`). |
| `make:component <name>` | `app/Views/<X>.{h,m}` | `user_card` -> `KamoNode *UserCard(NSString *title, NSString *classes, KamoChildren body)`. Names of KamoHTML tag functions (`Button`, `Header`...) are refused. |

## Other

`kamo help [command]`, `kamo --help`, `kamo <command> --help`,
`kamo --version` / `-v` / `version`. Unknown commands suggest the closest
name.

## Source layout (for contributors)

`Sources/kamo-cli/`: `main.m` (entry), `KamoCLI` (context, dispatch, help),
`KamoCLIArguments` (option parsing), `KamoCLINames` (inflection, naming),
`KamoCLIEnvFile` (`.env` editing, APP_KEY), `KamoCLITemplates` + generated
`KamoCLITemplateData.c` (embedded `templates/**/*.tpl`, `%{placeholder}`
substitution; `dot-x` file names become `.x`, `TIMESTAMP` in a path becomes
the migration timestamp), `KamoCLIProject` (project root, safe writes),
`KamoCLIGenerators` (`make:*`), `KamoCLINew` (`new`, `key:generate`),
`KamoCLIBuild` (`build`, `serve`, forwarding, watch snapshots),
`KamoCLIProcess` (fork/exec, wait, signal forwarding). Tests:
`Tests/kamo-cli/`, target `KamoCLITests`.

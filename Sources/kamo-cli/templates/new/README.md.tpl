# %{title}

A web application built with [Kamo](https://github.com/korastrip/Kamo), an
Adonis-inspired framework written in Objective-C.

## Development

```sh
kamo serve --watch          # http://127.0.0.1:3333, rebuilds and restarts on change
kamo migration:run          # create database/app.sqlite3 and run migrations
kamo routes                 # list routes
```

`kamo serve` configures and builds the app with CMake (Ninja when available)
into `build/debug`, then runs it from the project root. Views in
`resources/views` are reloaded on every request in development, no rebuild
needed.

## Layout

| Path | What |
|---|---|
| `main.m` | creates the application, sets up views and the ORM, runs it |
| `start/routes.m` | routes |
| `start/kernel.m` | middleware (logger, static files, sessions, CSRF, auth...) |
| `app/Controllers/` | controllers (`kamo make:controller`) |
| `app/Models/` | models (`kamo make:model`) |
| `app/Middleware/` | middleware (`kamo make:middleware`) |
| `app/Validators/` | validators (`kamo make:validator`) |
| `app/Views/` | KamoHTML pages and components (`kamo make:component`) |
| `database/migrations/` | migrations (`kamo make:migration`) |
| `database/seeders/` | seeders (`kamo make:seeder`) |
| `resources/views/` | templates (`kamo make:view`) |
| `public/` | static files served as-is |
| `.env` | configuration (`.env.example` lists every variable) |

## Configuration

| Variable | Default | |
|---|---|---|
| `KAMO_ENV` | `development` | `production`, `development` or `test` |
| `HOST` / `PORT` | `0.0.0.0` / `3333` | where the server listens |
| `APP_KEY` | | signs and encrypts sessions and CSRF tokens; `kamo key:generate` |
| `APP_DEBUG` | `true` unless production | detailed error pages |
| `LOG_LEVEL` | `info` | `debug`, `info`, `warn`, `error`, `silent` |
| `DB_PATH` | `database/app.sqlite3` | SQLite database file |
| `SESSION_DRIVER` | `cookie` | `cookie`, `memory` or `file` |

## Production

Build a release binary and run it from the project root (it reads `.env`,
`resources/` and `public/` from the current directory):

```sh
kamo build --release
KAMO_ENV=production ./build/release/%{name} migration:run
KAMO_ENV=production ./build/release/%{name}
```

Or with Docker (the image only contains the binary, `resources/` and `public/`;
the database lives in the `/data` volume):

```sh
echo "APP_KEY=$(kamo key:generate --show)" > .env.production    # keep it out of git
docker build -t %{name} .
docker run --rm --env-file .env.production -v %{name}-data:/data %{name} /app/%{name} migration:run
docker run -d --env-file .env.production -p 127.0.0.1:3333:3333 -v %{name}-data:/data %{name}
```

`APP_KEY` is required in production; keep the same key across deployments
(changing it logs everyone out).

Put a reverse proxy in front for HTTPS: see the `Caddyfile` example.

The KamoHTML page (`app/Views/WelcomePage.m`) loads Tailwind from its CDN in
development and `/css/tailwind.css` in production. Build that file with the
[Tailwind standalone CLI](https://tailwindcss.com/docs/installation/tailwind-cli)
before deploying (add `--watch` while developing):

```sh
tailwindcss -i resources/css/app.css -o public/css/tailwind.css --minify
```

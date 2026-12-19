# Blog

A small blog built with Kamo, and a tour of the framework. It has accounts,
posts, server-rendered pages and a JSON/plist API:

| Feature | Where |
|---|---|
| Register, log in, log out (KamoAuth, KamoHash, sessions, CSRF) | `app/Controllers/AuthController.m`, `start/kernel.m` |
| Validation, with errors and old input shown in the forms | `app/Validators/`, `resources/views/components/field.kamo` |
| Models, migrations, `User hasMany Post`, preloading, pagination | `app/Models/`, `database/migrations/` |
| Posts CRUD; only the author can edit or delete | `app/Controllers/PostsController.m` |
| Templates: layout, partials, components | `resources/views/` |
| A page written in Objective-C with KamoHTML and Tailwind, with a `KamoVariants` component (authors and their post counts) | `app/Views/AboutPage.m`, `app/Views/StatCard.m` |
| JSON or plist API, bearer tokens | `app/Controllers/Api*.m` |
| Rate limits: API throttle, login brute-force lockout | `start/kernel.m`, `app/Middleware/Limiters.m`, `AuthController.m` |
| Seeder | `database/seeders/DemoSeeder.m` |

## Running it

You need the Kamo toolchain: Xcode command line tools, CMake 3.24+, Ninja and
OpenSSL on macOS, or GNUstep with libobjc2 and libdispatch on Linux (see the
[main README](../../README.md#requirements)). The app builds Kamo from this
checkout: `KAMO_PATH` is `../..` in `CMakeLists.txt`, and it wins over an
installed Kamo.

With the `kamo` CLI (`cmake --build build --target kamo` at the repository
root, or `cmake --install`):

```sh
cd Examples/blog
kamo key:generate        # creates .env with a fresh APP_KEY
kamo migration:run       # creates database/app.sqlite3
kamo db:seed             # demo@example.com / password123 and three posts
kamo serve --watch       # http://127.0.0.1:3333
```

Without the CLI, these are the same steps with CMake and the app binary:

```sh
cd Examples/blog
cp .env.example .env     # then set APP_KEY (a missing key is replaced by a random one in development)
cmake -S . -B build/debug -G Ninja
cmake --build build/debug
./build/debug/blog migration:run
./build/debug/blog db:seed
./build/debug/blog serve
```

The commands are the same on macOS and Linux. On Linux, run them in a shell
where the GNUstep environment is loaded (`. /usr/local/share/GNUstep/Makefiles/GNUstep.sh`
if your setup needs it), or in the `kamo-toolchain` Docker image with the
repository mounted at `/src`:

```sh
docker run --rm -it -p 3333:3333 -v "$PWD":/src -w /src/Examples/blog kamo-toolchain \
  sh -c 'cmake -S . -B build/linux -G Ninja && cmake --build build/linux \
         && ./build/linux/blog migration:run && ./build/linux/blog db:seed \
         && HOST=0.0.0.0 ./build/linux/blog serve'
```

## Routes

`kamo routes` prints this table:

| Method | Path | Name | |
|---|---|---|---|
| GET | `/` | `home` | latest posts, 5 per page (`?page=2`) |
| GET | `/about` | `about` | KamoHTML + Tailwind page |
| GET | `/register` | `register` | sign-up form (guests only) |
| POST | `/register` | `register.store` | create the account and log in |
| GET | `/login` | `login` | login form (guests only) |
| POST | `/login` | `login.store` | log in |
| POST | `/logout` | `logout` | log out |
| GET | `/posts/:id` | `posts.show` | a post |
| GET | `/posts/create` | `posts.create` | new post form (logged in) |
| POST | `/posts` | `posts.store` | publish |
| GET | `/posts/:id/edit` | `posts.edit` | edit form (author only) |
| PUT/PATCH | `/posts/:id` | `posts.update` | save (forms send `_method=PUT`) |
| DELETE | `/posts/:id` | `posts.destroy` | delete (forms send `_method=DELETE`) |
| GET | `/api/posts` | `api.posts.index` | every post with its author |
| GET | `/api/posts/:id` | `api.posts.show` | one post |
| POST | `/api/posts` | `api.posts.store` | create a post (bearer token) |
| POST | `/api/tokens` | `api.tokens.store` | trade email and password for a token |

Pages that need an account redirect to `/login`, then back to where you were.
Forms carry a CSRF token: a POST without one gets a 403.

## Rate limits

| What | Limit | Where |
|---|---|---|
| `/api/*` | 60 requests a minute per token owner, else per IP (`throttle`) | `start/kernel.m` |
| `POST /login`, `POST /register`, `POST /api/tokens` | 10 a minute per IP, then 5 minutes off (`throttle.auth`) | `start/kernel.m` |
| Failed logins (form and `/api/tokens`) | 5 a minute per IP and email, then 20 minutes off; a success clears the count | `app/Middleware/Limiters.m` |

Past a limit the API answers 429 with `Retry-After`; the login form shows
"Too many failed attempts. Try again in N minutes." Every response under a
throttle carries `X-RateLimit-Limit` and `X-RateLimit-Remaining`.

## The API

Responses are JSON, or an XML property list when the client asks for one with
`Accept: application/x-plist`. Users' emails and password hashes are never
included (`+hidden` in `User.m`).

```sh
curl http://127.0.0.1:3333/api/posts
curl -H 'Accept: application/x-plist' http://127.0.0.1:3333/api/posts

# A token, valid for 30 days. Only its hash is stored, in access_tokens.
curl -H 'Content-Type: application/json' \
     -d '{"email":"demo@example.com","password":"password123"}' \
     http://127.0.0.1:3333/api/tokens
# {"type":"bearer","token":"kamo_...","expires_at":"..."}

curl -H 'Authorization: Bearer kamo_...' -H 'Content-Type: application/json' \
     -d '{"title":"From the API","body":"Posted with a bearer token."}' \
     http://127.0.0.1:3333/api/posts
# 201 with the post; 401 without a valid token; 422 with the errors if invalid
```

Requests with a bearer token skip the CSRF check. The other `/api` routes are
exempt as well (`exceptPaths` in `start/kernel.m`), since API clients have no
form to carry a token. That is safe because no `/api` route accepts the
session cookie: `POST /api/posts` uses the `api.auth` middleware, which only
takes a bearer token, so a cross-site form posting there with a logged-in
visitor's cookie is turned away (401 for JSON clients, a redirect to /login
otherwise).

## Tailwind

Only `/about` uses Tailwind; the templates use the small stylesheet in
`public/css/app.css`. In development the page loads Tailwind from its CDN. With
`KAMO_ENV=production` it links `/css/tailwind.css` instead, which you build
with the [Tailwind standalone CLI](https://tailwindcss.com/docs/installation/tailwind-cli):

```sh
tailwindcss -i resources/css/app.css -o public/css/tailwind.css --minify
```

## Deploying

`Dockerfile` and `Caddyfile` are the ones `kamo new` generates. A Docker build
of this directory alone downloads Kamo from GitHub, since `../..` is outside
the build context.

# Copy to .env and fill in. Real environment variables win over this file.
KAMO_ENV=development
HOST=127.0.0.1
PORT=3333
# Generate one with `kamo key:generate`. Required in production.
APP_KEY=%{appKey}
APP_DEBUG=true
LOG_LEVEL=info
DB_PATH=database/app.sqlite3
SESSION_DRIVER=cookie

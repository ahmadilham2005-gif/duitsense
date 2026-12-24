#!/bin/bash
# Local developer launcher. Never consumes an existing DATABASE_URL.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/development/flutter/bin:$PATH"
export PYTHON_DOTENV_DISABLED=1
unset DATABASE_URL PROFILE_TEST_DATABASE_URL RESEARCH_DATABASE_URL GOOGLE_APPLICATION_CREDENTIALS PGHOSTADDR PGSERVICE PGOPTIONS
if [[ "${1:-}" != --server-only ]]; then
  command -v flutter >/dev/null || { echo 'Install Flutter 3.50+ and add flutter/bin to PATH.'; exit 1; }
  devices=$(xcrun simctl list devices available -j) || { echo 'Open Xcode > Settings > Components. Install iOS Simulator and complete Xcode setup.'; exit 1; }
  device=$(echo "$devices" | python3 -c 'import json,sys
devices=[d for k,v in json.load(sys.stdin)["devices"].items() if ".iOS-" in k for d in v if d["name"].startswith("iPhone")]
if not devices: sys.exit("Create an iPhone in Xcode > Devices and Simulators.")
print(next((d for d in devices if d["state"]=="Booted"),devices[-1])["udid"])')
  xcrun simctl bootstatus "$device" -b
  open -a DeviceHub || open -a Simulator || echo 'Open Device Hub from Xcode > Open Developer Tool.'
fi
tmp=$(mktemp -d /tmp/duitsense.XXXXXXXX)
cleanup() {
  if [[ -n "${api:-}" ]]; then kill "$api" 2>/dev/null || true; fi
  if [[ -n "${db:-}" ]]; then kill "$db" 2>/dev/null || true; wait "$db" 2>/dev/null || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 130' INT TERM
if [[ -n "${DUITSENSE_PYTHON:-}" ]]; then
  py="$DUITSENSE_PYTHON"
elif command -v uv >/dev/null; then
  uv venv --python 3.12 "$tmp/env"
  py="$tmp/env/bin/python"
  uv pip install --python "$py" -r backend/requirements.txt
else
  python3.12 -m venv "$tmp/env"
  py="$tmp/env/bin/python"
  "$py" -m pip install -r backend/requirements.txt
fi
export DATABASE_URL="postgresql://postgres@/postgres?host=$tmp&port=19453"
export DUITSENSE_DATA_KEY=$("$py" -c 'from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())')
export JWT_SECRET=$("$py" -c 'import secrets; print(secrets.token_hex(48))')
if command -v initdb >/dev/null && command -v postgres >/dev/null; then
  initdb -U postgres -D "$tmp/data" --locale=C -E UTF8 > "$tmp/init.log"
  postgres -D "$tmp/data" -h '' -k "$tmp" -p 19453 &
else
  echo 'Using temporary PGlite (PostgreSQL WASM). No shared database.'
  if ! command -v pglite-server >/dev/null; then
    npm install --prefix "$tmp" --ignore-scripts @electric-sql/pglite@0.6.3 @electric-sql/pglite-socket@0.3.4
    export PATH="$tmp/node_modules/.bin:$PATH"
  fi
  pglite-server -u "$tmp/.s.PGSQL.19453" >"$tmp/socket.log" 2>&1 &
fi
db=$!
for i in {1..100}; do
  if "$py" -c 'import os,psycopg; psycopg.connect(os.environ["DATABASE_URL"]).close()' 2>/dev/null; then break; fi
  sleep .2
done
(cd backend && "$py" -c 'from bootstrap_local import install; install()')
port=$("$py" -c 'import os,socket; s=socket.socket(); s.bind(("127.0.0.1",int(os.getenv("DUITSENSE_LOCAL_PORT","0")))); print(s.getsockname()[1])')
(cd backend && exec "$py" -m uvicorn main:app --host 127.0.0.1 --port "$port") &
api=$!
for i in {1..60}; do
  kill -0 "$api"
  if curl -fs "http://127.0.0.1:$port/" >/dev/null; then break; fi
  sleep .25
done
curl -fsS "http://127.0.0.1:$port/"
echo " Local API http://127.0.0.1:$port/api/v1 — disposable accounts only"
if [[ "${1:-}" == --server-only ]]; then wait "$api"; exit; fi
cd "$ROOT/mobile"
flutter pub get
flutter run -d "$device" --dart-define="DUITSENSE_API_URL=http://127.0.0.1:$port/api/v1" \
  --dart-define="DUITSENSE_PUSH=${DUITSENSE_PUSH:-false}"

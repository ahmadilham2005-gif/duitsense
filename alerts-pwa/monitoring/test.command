#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export DISPOSABLE_PG=$(mktemp -d /tmp/duit-fin-test.XXXXXXXX)
initdb -D "$DISPOSABLE_PG/data" -U postgres --locale=C -E UTF8 >/dev/null
pg_ctl -D "$DISPOSABLE_PG/data" -o "-h '' -k $DISPOSABLE_PG" -l "$DISPOSABLE_PG/log" start
trap 'pg_ctl -D "$DISPOSABLE_PG/data" stop' EXIT
node monitoring/test.js

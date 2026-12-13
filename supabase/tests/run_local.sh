#!/usr/bin/env bash
# Spins up a throwaway Postgres, loads a Supabase stub, the migration and the
# seed, then runs the RLS/trigger tests. Usage: bash supabase/tests/run_local.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1)"
DATA="$(mktemp -d)"
PORT=54329
SOCK="$DATA"
RUN=()
if [ "$(id -u)" = "0" ]; then
  chown -R postgres "$DATA"
  RUN=(runuser -u postgres --)
fi

cleanup() { "${RUN[@]}" "$BIN/pg_ctl" -D "$DATA" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$DATA"; }
trap cleanup EXIT

"${RUN[@]}" "$BIN/initdb" -D "$DATA" -U postgres --auth=trust >/dev/null
"${RUN[@]}" "$BIN/pg_ctl" -D "$DATA" -o "-p $PORT -k $SOCK -c listen_addresses=''" -w start >/dev/null

PSQL=("${RUN[@]}" psql -h "$SOCK" -p "$PORT" -U postgres -d postgres -X -q -v ON_ERROR_STOP=1)
"${PSQL[@]}" -f "$ROOT/supabase/tests/supabase_stub.sql"
"${PSQL[@]}" -f "$ROOT/supabase/migrations/20261213000000_prompt_catalog.sql"
"${PSQL[@]}" -f "$ROOT/supabase/seed.sql"
"${PSQL[@]}" -f "$ROOT/supabase/seed.sql"   # seed must be idempotent
"${PSQL[@]}" -f "$ROOT/supabase/tests/rls_test.sql"

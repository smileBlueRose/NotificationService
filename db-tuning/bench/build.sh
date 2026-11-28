#!/usr/bin/env bash
# Usage: bench/build.sh v1           fresh `notifications` DB for a run
#        RESEED=1 bench/build.sh v1  also recreate the golden copy (after changing sql/)
#
# golden_v0 = sql/v0/schema.sql + sql/seed.sql (~5 min). Every other version is derived from a clone of golden_v0,
# so all versions hold the same rows: sql/<v>/before.sql, sql/<v>/schema.sql, sql/<v>/after.sql.
# A version without sql/<v>/schema.sql (v3, v4) has the v0 schema and runs on golden_v0 itself.
# Every run gets `notifications` as a clone of the golden DB: file_copy_method = clone uses XFS reflinks,
# so the copy shares disk blocks with the golden DB and writes almost nothing to the SSD.
# Ends with CHECKPOINT, so the DB is ready for bench/run.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
VER=${1:?version, e.g. v0}

psql_db() { podman exec -i sis3-postgres psql -U ns_user -d "$1" -v ON_ERROR_STOP=1 -q "${@:2}"; }
exists() { [ "$(psql_db postgres -Atc "SELECT count(*) FROM pg_database WHERE datname = '$1'")" = 1 ]; }
clone() { psql_db postgres -c "SET file_copy_method = clone" -c "CREATE DATABASE $2 TEMPLATE $1 STRATEGY FILE_COPY"; }

# With default max_wal_size bulk loading checkpoints every ~0.5 GB of WAL, and after each checkpoint every touched
# index page goes to WAL again as a full 8 KB image: ~130 GB written per seed. Rare checkpoints only while
# building a golden DB; the defaults are restored before any benchmark runs.
restore() { psql_db postgres -c "ALTER SYSTEM RESET max_wal_size" -c "ALTER SYSTEM RESET checkpoint_timeout" -c "SELECT pg_reload_conf()" > /dev/null; }
bulk_mode() {
  trap restore EXIT
  psql_db postgres -c "ALTER SYSTEM SET max_wal_size = '40GB'" -c "ALTER SYSTEM SET checkpoint_timeout = '1h'" -c "SELECT pg_reload_conf()" > /dev/null
}

if [ "$VER" = v0 ] || [ -f "sql/$VER/schema.sql" ]; then GOLDEN="golden_$VER"; else GOLDEN=golden_v0; fi

if ! exists golden_v0 || { [ "${RESEED:-0}" = 1 ] && [ "$GOLDEN" = golden_v0 ]; }; then
  bulk_mode
  psql_db postgres -c "DROP DATABASE IF EXISTS golden_v0"
  psql_db postgres -c "CREATE DATABASE golden_v0"
  psql_db golden_v0 < sql/v0/schema.sql
  psql_db golden_v0 < sql/seed.sql
  restore; trap - EXIT
fi

if [ "$GOLDEN" != golden_v0 ] && { [ "${RESEED:-0}" = 1 ] || ! exists "$GOLDEN"; }; then
  bulk_mode
  psql_db postgres -c "DROP DATABASE IF EXISTS $GOLDEN"
  clone golden_v0 "$GOLDEN"
  for f in before schema after; do
    [ -f "sql/$VER/$f.sql" ] && psql_db "$GOLDEN" < "sql/$VER/$f.sql"
  done
  restore; trap - EXIT
fi

psql_db postgres -c "DROP DATABASE IF EXISTS notifications WITH (FORCE)"
clone "$GOLDEN" notifications
psql_db notifications -c "CHECKPOINT"

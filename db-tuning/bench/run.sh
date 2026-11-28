#!/usr/bin/env bash
# Usage: VER=v0 OUT=results/v0_closed CLIENTS=32 DUR=60 bench/run.sh
#   HOST/PORT -> where pgbench connects (v4: HOST=sis3-pgbouncer PORT=6432); stats are always read from PostgreSQL
#   bench/scripts/<v>/pgoptions, if present, is passed as PGOPTIONS (session settings of every connection)
#   RATE=0  -> closed loop: each client sends the next transaction right after the answer (max throughput)
#   RATE=N  -> open loop: N transactions/s on schedule, latency includes waiting in the queue
# Workload: 1 api_accept + 1 process_deliver per event (one event = both scripts).
set -euo pipefail
cd "$(dirname "$0")/.."
: "${VER:?}" "${OUT:?}"
CLIENTS=${CLIENTS:-32}; THREADS=${THREADS:-4}; DUR=${DUR:-60}; WARM=${WARM:-20}; RATE=${RATE:-0}
HOST=${HOST:-sis3-postgres}; PORT=${PORT:-5432}
PGOPTIONS_FILE="bench/scripts/$VER/pgoptions"; PGOPTIONS=""; [ -f "$PGOPTIONS_FILE" ] && PGOPTIONS=$(cat "$PGOPTIONS_FILE")

PSQL="podman exec sis3-postgres psql -U ns_user -d notifications -Atq"
PGBENCH="podman run --rm --network sis3_default -e PGPASSWORD=password -e PGOPTIONS=$PGOPTIONS -v ./bench:/bench:ro -v ./results:/results
  docker.io/library/postgres:18.6-bookworm pgbench -h $HOST -p $PORT -U ns_user -n -M prepared
  -c $CLIENTS -j $THREADS -f /bench/scripts/$VER/api_accept.sql@1 -f /bench/scripts/$VER/process_deliver.sql@1"
RATE_ARG=""; [ "$RATE" != 0 ] && RATE_ARG="-R $RATE"

rm -rf "$OUT"; mkdir -p "$OUT"

# Start from a clean state: dirty pages of the previous run are flushed here, not billed to this one.
$PSQL -c "CHECKPOINT"
[ "$WARM" != 0 ] && $PGBENCH $RATE_ARG -T "$WARM" notifications > /dev/null

$PSQL -c "SELECT pg_stat_statements_reset()" > /dev/null
WAL0=$($PSQL -c "SELECT pg_current_wal_lsn()")
CP0=$($PSQL -c "SELECT num_timed || ' ' || num_requested FROM pg_stat_checkpointer")

$PGBENCH $RATE_ARG -T "$DUR" -l --log-prefix="/$OUT/log" -r notifications > "$OUT/pgbench.out"

$PSQL -c "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), '$WAL0')" > "$OUT/wal_bytes.txt"
CP1=$($PSQL -c "SELECT num_timed || ' ' || num_requested FROM pg_stat_checkpointer")
echo "timed/requested before: $CP0, after: $CP1" > "$OUT/checkpoints.txt"
$PSQL -F $'\t' -c "SELECT calls, round(mean_exec_time::numeric, 3), round(max_exec_time::numeric, 3), left(regexp_replace(query, '\s+', ' ', 'g'), 120)
  FROM pg_stat_statements WHERE dbid = (SELECT oid FROM pg_database WHERE datname = 'notifications')
  ORDER BY total_exec_time DESC LIMIT 15" > "$OUT/statements.tsv"
echo "{\"ver\": \"$VER\", \"host\": \"$HOST\", \"clients\": $CLIENTS, \"rate\": $RATE, \"duration\": $DUR}" > "$OUT/meta.json"

python3 bench/analyze.py "$OUT"

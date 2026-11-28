#!/usr/bin/env bash
# Usage: READ_HOST=sis3-replica EVENTS=3000 bench/replica.sh results/v5_rate3000
# Two pgbench at once for the same events/s, both open loop, on a fresh clone of golden_v0:
#   writer -> primary: api_accept + deliver (2 transactions per event, 32 clients)
#   reader -> READ_HOST: read = recipient + devices of the event (1 transaction per event, 16 clients)
# READ_HOST=sis3-postgres is the v0 comparison, READ_HOST=sis3-replica is v5.
# NO_REPLICA=1: the replica is stopped (v0 on one primary with 4 CPU, compose.4cpu.yml), lag is not measured.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:?output dir}; : "${READ_HOST:?}" "${EVENTS:?}"; DUR=${DUR:-60}; WARM=${WARM:-20}
PRIMARY="podman exec sis3-postgres psql -U ns_user -d notifications -Atq"
REPLICA="podman exec sis3-replica psql -U ns_user -d postgres -Atq"
S=/bench/scripts/v5
pgbench() {  # pgbench <host> <clients> <rate> <duration> <log dir or -> <scripts...>
  local host=$1 clients=$2 rate=$3 dur=$4 log=$5; shift 5
  local log_args=(); [ "$log" != - ] && log_args=(-l "--log-prefix=/$log/log")
  podman run --rm --network sis3_default -e PGPASSWORD=password -v ./bench:/bench:ro -v ./results:/results \
    docker.io/library/postgres:18.6-bookworm pgbench -h "$host" -U ns_user -n -M prepared -c "$clients" -j 4 \
    -R "$rate" -T "$dur" ${log_args[@]+"${log_args[@]}"} "$@" notifications
}

bench/build.sh v0 > /dev/null
# the replica replays the new database (and everything else) before the run starts
[ "${NO_REPLICA:-0}" = 1 ] || until [ "$($REPLICA -c "SELECT count(*) FROM pg_database WHERE datname = 'notifications'")" = 1 ] &&
      [ "$($PRIMARY -c "SELECT max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)) = 0 FROM pg_stat_replication")" = t ]; do
  sleep 1
done
[ "${NO_REPLICA:-0}" = 1 ] || $REPLICA -c "CHECKPOINT"

rm -rf "$OUT"; mkdir -p "$OUT/writer" "$OUT/reader"
pgbench sis3-postgres 32 $((EVENTS * 2)) "$WARM" - -f $S/api_accept.sql@1 -f $S/deliver.sql@1 > /dev/null &
pgbench "$READ_HOST" 16 "$EVENTS" "$WARM" - -f $S/read.sql > /dev/null &
wait

WAL0=$($PRIMARY -c "SELECT pg_current_wal_lsn()")
pgbench sis3-postgres 32 $((EVENTS * 2)) "$DUR" "$OUT/writer" -r -f $S/api_accept.sql@1 -f $S/deliver.sql@1 > "$OUT/writer/pgbench.out" 2>&1 &
W=$!
pgbench "$READ_HOST" 16 "$EVENTS" "$DUR" "$OUT/reader" -r -f $S/read.sql > "$OUT/reader/pgbench.out" 2>&1 &
R=$!
# replication lag once a second while the run lasts
for _ in $(seq 1 "$DUR"); do
  [ "${NO_REPLICA:-0}" = 1 ] && break
  $PRIMARY -c "SELECT round(extract(epoch FROM coalesce(replay_lag, '0')) * 1000, 1), pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) FROM pg_stat_replication" >> "$OUT/lag.txt"
  sleep 1
done
wait $W $R
$PRIMARY -c "SELECT pg_wal_lsn_diff(pg_current_wal_lsn(), '$WAL0')" > "$OUT/writer/wal_bytes.txt"

echo "{\"read_host\": \"$READ_HOST\", \"events\": $EVENTS, \"duration\": $DUR, \"scripts\": [\"api_accept\", \"deliver\"]}" > "$OUT/writer/meta.json"
echo "{\"read_host\": \"$READ_HOST\", \"events\": $EVENTS, \"duration\": $DUR, \"scripts\": [\"read\"]}" > "$OUT/reader/meta.json"
python3 bench/analyze.py "$OUT/writer"
python3 bench/analyze.py "$OUT/reader"
[ "${NO_REPLICA:-0}" = 1 ] || python3 -c "
import json, sys
rows = [l.split('|') for l in open('$OUT/lag.txt').read().split() if l]
ms = [float(r[0]) for r in rows]; behind = [int(float(r[1])) for r in rows]
json.dump({'lag_ms_max': max(ms), 'lag_ms_avg': round(sum(ms) / len(ms), 1), 'behind_bytes_max': max(behind)}, open('$OUT/lag.json', 'w'))
print('replication lag: max', max(ms), 'ms, avg', round(sum(ms) / len(ms), 1), 'ms, max behind', max(behind), 'B')"

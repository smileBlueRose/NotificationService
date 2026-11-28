#!/usr/bin/env bash
# Usage: bench/suite.sh   all runs of the report; every run starts on a fresh clone of its golden DB (bench/build.sh).
# Each version differs from v0 in exactly one thing: v1 partitions, v2 query + covering index,
# v3 synchronous_commit, v4 PgBouncer, v5 read replica.
set -euo pipefail
cd "$(dirname "$0")/.."

run() {  # run <version> <name> [ENV=value ...]
  local ver=$1 name=$2; shift 2
  bench/build.sh "$ver" > /dev/null
  env VER="$ver" OUT="results/$name" "$@" bench/run.sh
}
retention() {  # retention <version>
  bench/build.sh "$1" > /dev/null
  bench/retention.sh "$1" "results/$1_retention"
}

for ver in v0 v1 v2; do
  bench/build.sh "$ver" > /dev/null && bench/explain.sh "$ver"
done

for ver in v0 v1 v2 v3; do
  run "$ver" "${ver}_closed" CLIENTS=32
  run "$ver" "${ver}_rate3000" CLIENTS=32 RATE=6000
done

retention v0
retention v1

# Connection pooling: many application connections, as with dozens of SIS #1 instances with a pool each.
# Direct connections are capped by max_connections = 200, so 400 clients are possible only through PgBouncer.
# One pgbench thread per client: pgbench prepares statements with a blocking call, so with several clients per
# thread a client waiting for a pooled connection would stall the clients of its thread that hold one (deadlock).
run v0 v0_closed_c180 CLIENTS=180 THREADS=180
run v0 v0_rate3000_c180 CLIENTS=180 THREADS=180 RATE=6000
run v4 v4_closed_c180 CLIENTS=180 THREADS=180 HOST=sis3-pgbouncer PORT=6432
run v4 v4_rate3000_c180 CLIENTS=180 THREADS=180 RATE=6000 HOST=sis3-pgbouncer PORT=6432
run v4 v4_closed_c400 CLIENTS=400 THREADS=400 HOST=sis3-pgbouncer PORT=6432
run v4 v4_rate3000_c400 CLIENTS=400 THREADS=400 RATE=6000 HOST=sis3-pgbouncer PORT=6432

# Read replica: recipient reads of every event on the primary (v0) or on the async replica (v5), same load.
for events in 3000 4500; do
  READ_HOST=sis3-postgres EVENTS=$events bench/replica.sh "results/v0_split_rate$events"
  READ_HOST=sis3-replica EVENTS=$events bench/replica.sh "results/v5_rate$events"
done

# Fair baseline for v5: one primary with the resources of primary + replica (4 CPU, 8 GB), no replica.
podman stop sis3-replica
podman-compose -f compose.yml -f compose.4cpu.yml up -d --force-recreate postgres
until podman exec sis3-postgres pg_isready -U ns_user -d postgres > /dev/null 2>&1; do sleep 2; done
for events in 3000 4500; do
  NO_REPLICA=1 READ_HOST=sis3-postgres EVENTS=$events bench/replica.sh "results/v0_4cpu_rate$events"
done
podman-compose up -d --force-recreate postgres
until podman exec sis3-postgres pg_isready -U ns_user -d postgres > /dev/null 2>&1; do sleep 2; done
podman-compose up -d replica pgbouncer

python3 bench/make_tables.py

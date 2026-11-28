#!/usr/bin/env bash
# Usage: bench/retention.sh v0 results/v0_retention   (on a fresh bench/build.sh)
# 3 000 events/s for 120 s; 30 s into the measurement the oldest full day is deleted (v0: DELETE, v1: DROP PARTITION).
set -euo pipefail
cd "$(dirname "$0")/.."
VER=${1:?version}; OUT=${2:?output dir}
DAY=$(date -u -v-29d +%Y-%m-%d)
PSQL="podman exec sis3-postgres psql -U ns_user -d notifications -Atq"

VER=$VER OUT=$OUT CLIENTS=32 RATE=6000 DUR=120 bench/run.sh > /dev/null &
LOAD=$!
sleep 50   # 20 s warm-up + 30 s of measurement

ROWS=$($PSQL -c "SELECT (SELECT count(*) FROM notifications WHERE created_at >= '$DAY' AND created_at < '$DAY'::date + 1)
  + (SELECT count(*) FROM accepted_events WHERE accepted_at >= '$DAY' AND accepted_at < '$DAY'::date + 1)")
START=$(python3 -c 'import time; print(time.time())')
podman exec -i sis3-postgres psql -U ns_user -d notifications -q -v day="$DAY" -v part="${DAY//-/}" \
  < "sql/$VER/retention.sql" > "$OUT/retention_sql.txt" 2>&1
END=$(python3 -c 'import time; print(time.time())')
DEAD=$($PSQL -c "SELECT coalesce(sum(n_dead_tup), 0) FROM pg_stat_user_tables WHERE relname LIKE 'notifications%' OR relname LIKE 'accepted_events%'")
wait $LOAD

# v0 leaves dead rows behind: the deletion is finished only after VACUUM.
VACUUM_S=0
if [ "$VER" = v0 ]; then
  V0=$(python3 -c 'import time; print(time.time())')
  $PSQL -c "VACUUM notifications" -c "VACUUM accepted_events"
  VACUUM_S=$(python3 -c "import time; print(round(time.time() - $V0, 1))")
fi
echo "{\"day\": \"$DAY\", \"rows\": $ROWS, \"start\": $START, \"end\": $END, \"dead_tuples\": $DEAD, \"vacuum_s\": $VACUUM_S}" > "$OUT/retention.json"
python3 bench/analyze.py "$OUT"

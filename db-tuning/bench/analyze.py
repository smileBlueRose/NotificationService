"""p50/p95/p99 per script from pgbench per-transaction logs. Usage: python3 bench/analyze.py results/<run>"""

import json
import sys
from pathlib import Path

SCRIPTS = ["api_accept", "process_deliver"]


def percentile(values: list[float], p: float) -> float:
    return values[min(len(values) - 1, int(len(values) * p / 100))]


def main() -> None:
    run = Path(sys.argv[1])
    meta = json.loads((run / "meta.json").read_text())
    scripts = meta.get("scripts", SCRIPTS)
    retention_file = run / "retention.json"
    retention = json.loads(retention_file.read_text()) if retention_file.exists() else None
    latencies: dict[int, list[float]] = {i: [] for i in range(len(scripts))}
    during: dict[int, list[float]] = {i: [] for i in range(len(scripts))}
    for log in run.glob("log.*"):
        for line in log.read_text().splitlines():
            # client_id transaction_no time_us script_no epoch epoch_us [schedule_lag_us]
            fields = line.split()
            script, latency = int(fields[3]), int(fields[2]) / 1000
            latencies[script].append(latency)
            finished = int(fields[4]) + int(fields[5]) / 1e6
            if retention and retention["start"] <= finished <= retention["end"]:
                during[script].append(latency)

    summary = {}
    for i, name in enumerate(scripts):
        values = sorted(latencies[i])
        summary[name] = {
            "tps": round(len(values) / meta["duration"], 1),
            "p50": round(percentile(values, 50), 2),
            "p95": round(percentile(values, 95), 2),
            "p99": round(percentile(values, 99), 2),
            "max": round(values[-1], 2),
        }
    # one event = one run of the last script (process_deliver, or the reader's read)
    summary["events_per_s"] = summary[scripts[-1]]["tps"]
    wal_file = run / "wal_bytes.txt"
    if wal_file.exists():
        summary["wal_bytes_per_event"] = round(int(wal_file.read_text()) / len(latencies[len(scripts) - 1]))
    if retention:
        summary["retention"] = dict(retention, duration_s=round(retention["end"] - retention["start"], 2))
        for i, name in enumerate(scripts):
            values = sorted(during[i])
            summary["retention"][name] = {
                "p95": round(percentile(values, 95), 2) if values else None,
                "p99": round(percentile(values, 99), 2) if values else None,
            }
    (run / "summary.json").write_text(json.dumps(summary, indent=2))

    print(f"{run.name}: {summary['events_per_s']} events/s, WAL {summary.get('wal_bytes_per_event', '-')} B/event")
    print(f"{'script':<16}{'tps':>9}{'p50':>9}{'p95':>9}{'p99':>9}{'max':>9}  (ms)")
    for name in scripts:
        s = summary[name]
        print(f"{name:<16}{s['tps']:>9}{s['p50']:>9}{s['p95']:>9}{s['p99']:>9}{s['max']:>9}")
    if retention:
        r = summary["retention"]
        print(f"retention: {r['rows']} rows in {r['duration_s']} s, dead tuples {r['dead_tuples']}, VACUUM {r['vacuum_s']} s")
        for name in scripts:
            print(f"  during deletion {name:<16} p95 {r[name]['p95']}  p99 {r[name]['p99']} ms")


if __name__ == "__main__":
    main()

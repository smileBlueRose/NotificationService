"""Builds results/TABLES.md from results/*/summary.json. Usage: python3 bench/make_tables.py"""

import json
from pathlib import Path

RESULTS = Path(__file__).resolve().parent.parent / "results"
VERSIONS = {
    "v0": "v0 baseline (SIS #2 schema)",
    "v1": "v1 daily partitions",
    "v2": "v2 one recipient query + covering index",
    "v3": "v3 synchronous_commit = off",
}


def load(name: str) -> dict | None:
    path = RESULTS / name / "summary.json"
    return json.loads(path.read_text()) if path.exists() else None


def checkpoints(name: str) -> str:
    # "timed/requested before: T R, after: T R"
    text = (RESULTS / name / "checkpoints.txt").read_text()
    before, after = text.split("before: ")[1].split(", after: ")
    return str(sum(map(int, after.split())) - sum(map(int, before.split())))


def row(label: str, name: str) -> str:
    s = load(name)
    if s is None:
        return f"| {label} | – | – | – | – | – |"
    a, p = s["api_accept"], s["process_deliver"]
    return (
        f"| {label} | {s['events_per_s']:.0f} | {a['p95']} / {a['p99']} | {p['p95']} / {p['p99']} "
        f"| {s['wal_bytes_per_event']} | {checkpoints(name)} |"
    )


def main() -> None:
    header = "| | events/s | api_accept p95 / p99, ms | process_deliver p95 / p99, ms | WAL B/event | checkpoints |\n|---|---|---|---|---|---|"
    out = ["# Results", ""]
    for mode, title in [("closed", "Max throughput (closed loop, 32 clients)"), ("rate3000", "3 000 events/s (open loop, 32 clients)")]:
        out += [f"## {title}", "", header]
        out += [row(label, f"{ver}_{mode}") for ver, label in VERSIONS.items()]
        out.append("")

    out += ["## Retention: delete the oldest day under 3 000 events/s", "",
            "| | rows | duration, s | dead tuples | VACUUM, s | api_accept p95 / p99 during, ms | process_deliver p95 / p99 during, ms | p99 whole run, ms |",
            "|---|---|---|---|---|---|---|---|"]
    for ver, how in [("v0", "DELETE"), ("v1", "DETACH + DROP PARTITION")]:
        s = load(f"{ver}_retention")
        if s is None:
            continue
        r = s["retention"]
        out.append(
            f"| {ver} {how} | {r['rows']} | {r['duration_s']} | {r['dead_tuples']} | {r['vacuum_s']} "
            f"| {r['api_accept']['p95']} / {r['api_accept']['p99']} | {r['process_deliver']['p95']} / {r['process_deliver']['p99']} "
            f"| {s['api_accept']['p99']} / {s['process_deliver']['p99']} |"
        )
    out.append("")

    out += ["## Connection pooling (v0 schema)", ""]
    for mode, title in [("closed", "Max throughput"), ("rate3000", "3 000 events/s")]:
        out += [f"### {title}", "", header]
        out.append(row("180 clients, direct", f"v0_{mode}_c180"))
        out.append(row("180 clients, PgBouncer", f"v4_{mode}_c180"))
        out.append(row("400 clients, PgBouncer (direct impossible: max_connections 200)", f"v4_{mode}_c400"))
        out.append("")

    out += ["## Read replica: recipient reads on the primary (v0) or on the async replica (v5)", "",
            "| | events/s | writer api_accept p95 / p99, ms | writer deliver p95 / p99, ms | read p95 / p99, ms | replication lag max, ms |",
            "|---|---|---|---|---|---|"]
    for events in (3000, 4500):
        for ver, label in [("v0_split", "reads on primary (2 CPU)"), ("v5", "reads on replica (2 + 2 CPU)"),
                           ("v0_4cpu", "one primary with 4 CPU / 8 GB, no replica")]:
            w, r = load(f"{ver}_rate{events}/writer"), load(f"{ver}_rate{events}/reader")
            if w is None or r is None:
                continue
            lag_file = RESULTS / f"{ver}_rate{events}" / "lag.json"
            lag = json.loads(lag_file.read_text()) if lag_file.exists() else {"lag_ms_max": "–"}
            out.append(
                f"| {events}/s, {label} | {w['events_per_s']:.0f} | {w['api_accept']['p95']} / {w['api_accept']['p99']} "
                f"| {w['deliver']['p95']} / {w['deliver']['p99']} | {r['read']['p95']} / {r['read']['p99']} | {lag['lag_ms_max']} |"
            )
    out.append("")

    (RESULTS / "TABLES.md").write_text("\n".join(out))
    print("\n".join(out))


if __name__ == "__main__":
    main()

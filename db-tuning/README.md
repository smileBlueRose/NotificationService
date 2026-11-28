# Notification Service: Database Tuning

Backend for High-Loaded Environments, SIS #3: tuning of the PostgreSQL database of the Notification Service from SIS #2.

Target from SIS #1: 3 000 events/s, at-least-once delivery, delivery p99 < 5 s. Detailed report (RU): [REPORT.md](REPORT.md).

## Test setup

```mermaid
flowchart LR
    bench["pgbench<br/>SIS #2 queries"]
    bouncer["PgBouncer<br/>transaction pool, 20"]
    primary[("PostgreSQL 18 primary<br/>2 CPU, 4 GB")]
    replica[("async replica<br/>2 CPU, 4 GB")]

    bench -->|v0-v3, v5| primary
    bench -->|v4| bouncer --> primary
    bench -.->|v5: recipient reads| replica
    primary -->|WAL streaming| replica
```

- **Data:** 1:500 of SIS #1, 30 days of retention: 1.29 M recipients, 1.55 M devices, 15.6 M events, 26.4 M notifications (fan-out 1.7). 8.2 GB, 2× the DB memory.
- **Workload:** pgbench scripts with the exact SQL of SIS #2 for one event (no Redis, as in SIS #2):
  - `api_accept`: duplicate check + save `event_id`;
  - `process_deliver`: recipient + devices, insert ~1.7 notifications, then worker `SELECT status` → `UPDATE SENT` for each (5 % retry once).
- **Modes:** max throughput (closed loop, 32 clients) and 3 000 events/s (open loop, latency includes queueing). 20 s warm-up, 60 s measured.
- **Fairness:** every run starts on a fresh copy of the same data; each version differs from v0 in **one** change.

## Database schema (SIS #2, v0)

```mermaid
erDiagram
    recipients ||--o{ recipient_devices : has
    accepted_events ||--o{ notifications : "1 event → 1.7"
    recipients {
        bigint recipient_id PK
        text email
        bool email_enabled
        bool push_enabled
        text locale
    }
    recipient_devices {
        text device_token PK
        bigint recipient_id "index"
        text platform
    }
    accepted_events {
        uuid event_id PK
        timestamptz accepted_at
    }
    notifications {
        uuid notification_id PK "uuid5(event_id, channel:target)"
        uuid event_id
        text channel
        text target
        text status
        int attempts
        timestamptz created_at
        timestamptz sent_at
    }
```

`EXPLAIN ANALYZE` of v0 (`explain/v0.txt`): every query already uses an index (no Seq Scan), reads take 0.004–0.015 ms. The bottleneck is elsewhere: active connections spend **59 %** of their time waiting for the WAL flush on commit and 22 % on client round trips.

## Versions

| | change vs v0 | schema / query |
|---|---|---|
| v0 | SIS #2 as is | — |
| v1 | daily partitions | `notifications`, `accepted_events` `PARTITION BY RANGE` by day, PK `(id, created_at)`, lookups carry `created_at` |
| v2 | one recipient query + covering index | `recipients LEFT JOIN recipient_devices`, index `(recipient_id) INCLUDE (device_token, platform)` |
| v3 | async commit | `synchronous_commit = off` for status updates and `accepted_events`; notification inserts stay synchronous |
| v4 | connection pooling | PgBouncer 1.25, `pool_mode = transaction` |
| v5 | read replica | async streaming replica, recipient reads go to it |

## Results

### Throughput and latency (v0–v3)

![Throughput](docs/images/throughput.png)

![p99 at 3000 events/s](docs/images/p99_3000.png)

| | max events/s | p95 / p99 at 3 000/s, api_accept, ms | p95 / p99 at 3 000/s, process_deliver, ms |
|---|---|---|---|
| v0 baseline | 4 593 | 0.72 / 1.62 | 2.32 / 3.83 |
| v1 partitions | 3 096 (−33 %) | 31.4 / 117 | 37.4 / 123 |
| v2 query + index | 5 009 (+9 %) | 0.65 / 0.89 | 2.04 / 2.70 |
| v3 async commit | **5 598 (+22 %)** | **0.42 / 0.64** | **1.46 / 1.84** |

- **v3:** commits no longer wait for the disk. Losing ~0.6 s of these writes on a crash only causes duplicates, which at-least-once allows: a lost `SENT` → resend, a lost `event_id` → same `uuid5` id → `ON CONFLICT` drops it.
- **v2:** one round trip fewer per event; devices come from the index only (`Index Only Scan`, 7 buffers instead of 4 + 4).
- **v1:** each prepared query locks all 33 partitions and their indexes before pruning: **69 locks instead of 3**. The extra CPU per query costs a third of the throughput.

### Retention: delete the oldest day (1.4 M rows) under 3 000 events/s

![Retention](docs/images/retention.png)

| | time | dead tuples | VACUUM | p99 of live traffic while deleting |
|---|---|---|---|---|
| v0 `DELETE` | 24.9 s | 1.41 M | 61.6 s | 25 577 ms |
| v1 `DETACH PARTITION CONCURRENTLY` + `DROP` | **0.3 s** | 0 | not needed | 431 ms |

`DELETE` writes every row to WAL (17× more WAL, 9 checkpoints) and blocks commits of live traffic; `DROP` removes whole files. This is the reason for partitions (SIS #1: 30-day TTL).

### Connection pooling (v4)

![Pooling](docs/images/pooling.png)

| 3 000 events/s | p95 / p99 api_accept, ms | p95 / p99 process_deliver, ms |
|---|---|---|
| 180 clients, direct | 1.16 / 82.2 | 2.81 / 121 |
| 180 clients, PgBouncer | 3.06 / **25.4** | 6.98 / **47.0** |
| 400 clients, PgBouncer | 4.38 / 32.2 | 12.5 / 70.1 |

180 backends fight for 2 CPU; PgBouncer keeps 20 and queues the rest cheaply: p99 2.6–3.2× lower. 400 clients are possible only through it (`max_connections = 200`). Cost: one more hop (higher p95) and −6 % max throughput.

### Read replica (v5)

![Replica](docs/images/replica.png)

| 4 500 events/s | events/s | p99 writes, ms | p99 recipient reads, ms |
|---|---|---|---|
| primary 2 CPU, no replica | 4 291 (not sustained) | 2 787 | 17.3 |
| primary 2 CPU + replica 2 CPU | **4 487** | **159** | **1.0** |
| one primary with 4 CPU (same total resources) | 4 481 | 23 | 0.65 |

The replica takes ~9 000 reads/s off the primary, so the primary keeps up (p99 of writes 18× lower; replication lag ≤ 3.5 ms). But one database with the same 4 CPU is faster still: the gain comes from extra hardware. A replica is the tool when one machine cannot grow further, and for failover.

## Conclusion

| change | result | why |
|---|---|---|
| v1 partitions | delete a day: 25 s → 0.3 s; hot path −33 % | files are dropped whole; generic plans lock all 33 partitions |
| v2 query + index | +9 %, p99 −30…−45 % | one round trip fewer, index-only scan |
| v3 async commit | **+22 %, p99 −52…−60 %** | 59 % of the time was waiting for the WAL flush |
| v4 PgBouncer | p99 −61…−69 % with 180 clients | 20 active backends instead of 180 |
| v5 replica | 4 500 events/s sustained, p99 writes 18× lower | reads leave the primary (one 4-CPU DB is better still) |

For SIS #1: async commit where at-least-once allows duplicates and a pooler in front of the database give the most. Daily partitions are needed for the TTL, but keep their number small (e.g. weekly).

Limits: 2 vCPU in a VM on a Mac, so compare ratios, not absolute numbers; one run per cell (v1 repeated, reproducible); differences under ~10 % are noise.

## How to run

Requirements: Podman with compose, Python 3, `uv` (charts).

```bash
podman-compose up -d postgres pgbouncer
infra/create_replica.sh                      # once
bench/suite.sh                               # all runs, ~50 min
uv run --no-project --with matplotlib python bench/plot_results.py
```

```
sql/          v0–v2 schemas, seed.sql (test data), EXPLAIN and retention SQL
bench/        pgbench scripts per version, build/run/retention/replica/suite scripts, analyze and tables
explain/      EXPLAIN (ANALYZE, BUFFERS) for v0, v1, v2
results/      summary.json per run, TABLES.md with all numbers
docs/images/  charts
```

Each run gets a fresh DB as a reflink clone of a golden copy (`file_copy_method = clone`): seconds and almost no SSD writes.

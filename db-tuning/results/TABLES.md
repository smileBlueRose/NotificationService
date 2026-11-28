# Results

## Max throughput (closed loop, 32 clients)

| | events/s | api_accept p95 / p99, ms | process_deliver p95 / p99, ms | WAL B/event | checkpoints |
|---|---|---|---|---|---|
| v0 baseline (SIS #2 schema) | 4593 | 2.3 / 23.26 | 22.75 / 33.8 | 2329 | 1 |
| v1 daily partitions | 3096 | 7.97 / 30.95 | 31.96 / 40.93 | 1256 | 0 |
| v2 one recipient query + covering index | 5009 | 1.83 / 24.07 | 21.93 / 34.38 | 2271 | 1 |
| v3 synchronous_commit = off | 5598 | 1.0 / 10.35 | 24.77 / 35.61 | 2211 | 1 |

## 3 000 events/s (open loop, 32 clients)

| | events/s | api_accept p95 / p99, ms | process_deliver p95 / p99, ms | WAL B/event | checkpoints |
|---|---|---|---|---|---|
| v0 baseline (SIS #2 schema) | 3009 | 0.72 / 1.62 | 2.32 / 3.83 | 1245 | 0 |
| v1 daily partitions | 3000 | 31.42 / 117.34 | 37.41 / 123.38 | 1254 | 0 |
| v2 one recipient query + covering index | 2997 | 0.65 / 0.89 | 2.04 / 2.7 | 1246 | 0 |
| v3 synchronous_commit = off | 3008 | 0.42 / 0.64 | 1.46 / 1.84 | 1244 | 0 |

## Retention: delete the oldest day under 3 000 events/s

| | rows | duration, s | dead tuples | VACUUM, s | api_accept p95 / p99 during, ms | process_deliver p95 / p99 during, ms | p99 whole run, ms |
|---|---|---|---|---|---|---|---|
| v0 DELETE | 1399282 | 24.94 | 1412481 | 61.6 | 23834.27 / 25603.98 | 23599.54 / 25577.04 | 27749.74 / 27749.16 |
| v1 DETACH + DROP PARTITION | 1399282 | 0.3 | 10644 | 0 | 418.71 / 425.53 | 426.56 / 431.16 | 406.3 / 410.33 |

## Connection pooling (v0 schema)

### Max throughput

| | events/s | api_accept p95 / p99, ms | process_deliver p95 / p99, ms | WAL B/event | checkpoints |
|---|---|---|---|---|---|
| 180 clients, direct | 3837 | 44.8 / 52.44 | 69.0 / 84.69 | 1282 | 0 |
| 180 clients, PgBouncer | 3604 | 13.38 / 15.72 | 51.12 / 61.59 | 1255 | 0 |
| 400 clients, PgBouncer (direct impossible: max_connections 200) | 3211 | 31.83 / 33.54 | 126.28 / 143.06 | 1301 | 0 |

### 3 000 events/s

| | events/s | api_accept p95 / p99, ms | process_deliver p95 / p99, ms | WAL B/event | checkpoints |
|---|---|---|---|---|---|
| 180 clients, direct | 2957 | 1.16 / 82.23 | 2.81 / 120.92 | 1308 | 0 |
| 180 clients, PgBouncer | 2954 | 3.06 / 25.4 | 6.98 / 46.97 | 1255 | 0 |
| 400 clients, PgBouncer (direct impossible: max_connections 200) | 2881 | 4.38 / 32.22 | 12.47 / 70.11 | 1264 | 0 |

## Read replica: recipient reads on the primary (v0) or on the async replica (v5)

| | events/s | writer api_accept p95 / p99, ms | writer deliver p95 / p99, ms | read p95 / p99, ms | replication lag max, ms |
|---|---|---|---|---|---|
| 3000/s, reads on primary (2 CPU) | 2990 | 1.28 / 5.26 | 3.54 / 9.75 | 0.43 / 0.77 | 3.5 |
| 3000/s, reads on replica (2 + 2 CPU) | 3000 | 0.99 / 2.8 | 2.87 / 6.52 | 0.4 / 0.6 | 1.7 |
| 3000/s, one primary with 4 CPU / 8 GB, no replica | 2988 | 0.71 / 1.08 | 2.1 / 2.9 | 0.35 / 0.46 | – |
| 4500/s, reads on primary (2 CPU) | 4291 | 2524.41 / 2786.65 | 2525.04 / 2787.18 | 9.89 / 17.27 | 1.4 |
| 4500/s, reads on replica (2 + 2 CPU) | 4487 | 37.44 / 154.71 | 40.98 / 159.13 | 0.44 / 1.02 | 2.4 |
| 4500/s, one primary with 4 CPU / 8 GB, no replica | 4481 | 2.72 / 20.12 | 5.17 / 23.16 | 0.42 / 0.65 | – |

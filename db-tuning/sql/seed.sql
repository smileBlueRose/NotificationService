-- Test data at 1:500 of SIS #1 numbers (sis-1.excalidraw):
--   users = MAU * 3 = 215 M * 3 = 645 M          -> 1 290 000 recipients
--   email enabled 50 %, push enabled 80 %, 1.5 devices per push user
--   3 000 events/s * 86 400 * 30 days retention  -> 15 552 000 events (6 events/s for 30 days)
--   fan-out 0.5 * 1 + 0.8 * 1.5 = 1.7            -> ~26.4 M notifications
-- Same rules as the SIS #2 processor: notification_id = uuid5(event_id, 'channel:target').
\set ON_ERROR_STOP on
\timing on

-- Fewer SSD writes while generating, for this session only (the benchmark itself runs with defaults):
-- compressed full-page images in WAL, and hash joins in memory instead of temp files.
SET wal_compression = lz4;
SET work_mem = '1GB';

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

TRUNCATE notifications, accepted_events, recipient_devices, recipients;

SELECT setseed(0.42);

INSERT INTO recipients (recipient_id, email, email_enabled, push_enabled, locale)
SELECT
    n,
    'user' || n || '@example.com',
    n % 2 = 0,
    n % 5 <> 0,
    (ARRAY['en', 'ru', 'kk'])[1 + n % 3]
FROM generate_series(1, 1290000) AS n;

-- Push users get 1 or 2 devices (1.5 on average). Token length like real ones: APNs 64 hex, FCM ~152 chars.
INSERT INTO recipient_devices (device_token, recipient_id, platform)
SELECT
    CASE WHEN platform = 'ios'
        THEN md5(n || ':' || d) || md5(d || ':' || n)
        ELSE substr(repeat(md5(n || ':' || d), 5), 1, 152)
    END,
    n,
    platform
FROM (
    SELECT n, d, CASE WHEN (n + d) % 3 = 0 THEN 'ios' ELSE 'android' END AS platform
    FROM generate_series(1, 1290000) AS n
    CROSS JOIN generate_series(1, 2) AS d
    WHERE n % 5 <> 0 AND (d = 1 OR n % 2 = 1)
) AS devices;

-- Events spread uniformly over the last 30 days, random recipient.
CREATE TEMP TABLE seed_events AS
SELECT
    gen_random_uuid() AS event_id,
    1 + floor(random() * 1290000)::bigint AS recipient_id,
    now() - random() * interval '30 days' AS created_at
FROM generate_series(1, 15552000);

INSERT INTO accepted_events (event_id, accepted_at)
SELECT event_id, created_at FROM seed_events;

-- One notification per channel and target, as in ns_processor.
-- Older than 10 minutes: delivered (SENT, 5 % needed a retry) or FAILED (0.5 %).
-- Last 10 minutes: still in flight (PENDING / RETRYING).
INSERT INTO notifications (notification_id, event_id, channel, target, status, attempts, last_error, created_at, sent_at)
SELECT
    uuid_generate_v5(t.event_id, t.channel || ':' || t.target),
    t.event_id,
    t.channel,
    t.target,
    s.status,
    CASE s.status WHEN 'PENDING' THEN 0 WHEN 'FAILED' THEN 4 WHEN 'RETRYING' THEN 1
        ELSE CASE WHEN t.r < 0.05 THEN 2 ELSE 1 END END,
    CASE WHEN s.status IN ('FAILED', 'RETRYING') THEN 'provider returned 500' END,
    t.created_at,
    CASE WHEN s.status = 'SENT' THEN t.created_at + (0.2 + t.r * 3) * interval '1 second' END
FROM (
    SELECT e.event_id, e.created_at, 'email' AS channel, r.email AS target, random() AS r
    FROM seed_events AS e
    JOIN recipients AS r USING (recipient_id)
    WHERE r.email_enabled
    UNION ALL
    SELECT e.event_id, e.created_at, 'push', d.device_token, random()
    FROM seed_events AS e
    JOIN recipients AS r USING (recipient_id)
    JOIN recipient_devices AS d USING (recipient_id)
    WHERE r.push_enabled
) AS t
CROSS JOIN LATERAL (
    SELECT CASE
        WHEN t.created_at > now() - interval '10 minutes' THEN CASE WHEN t.r < 0.9 THEN 'PENDING' ELSE 'RETRYING' END
        WHEN t.r < 0.005 THEN 'FAILED'
        ELSE 'SENT'
    END AS status
) AS s;

VACUUM ANALYZE;

SELECT relname, n_live_tup, pg_size_pretty(pg_total_relation_size(relid)) AS total_size
FROM pg_stat_user_tables
ORDER BY pg_total_relation_size(relid) DESC;
